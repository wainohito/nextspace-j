//
// Project: Workspace
//
// Copyright (C) 2014-2021 Sergii Stoian
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//
// This application is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Library General Public License for more details.
//
// You should have received a copy of the GNU General Public
// License along with this library; if not, write to the Free
// Software Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111 USA.
//

#import <errno.h>
#import <string.h>
#import <sys/utsname.h>

#import <GNUstepGUI/GSDisplayServer.h>
#import <X11/Xlib.h>

#include <core/log_utils.h>
#include <core/string_utils.h>

#import <DesktopKit/DesktopKit.h>
#import <DesktopKit/NXTHelpPanel.h>

#import <SystemKit/OSEDisplay.h>
#import <SystemKit/OSEFileSystemMonitor.h>
#import <SystemKit/OSEKeyboard.h>
#import <SystemKit/OSEMediaManager.h>
#import <SystemKit/OSEPower.h>
#import <SystemKit/OSEScreen.h>
#import <SystemKit/OSESystemInfo.h>

#include "CoreFoundationBridge.h"
#import "Workspace+WM.h"

#import "Application.h"
#import "Controller+NSWorkspace.h"
#import "Controller.h"

#import "DiskInitializer.h"
#import "Finder.h"
#import "Launcher.h"
#import "Preferences.h"
#import "Recycler.h"
#import "Viewers/FileViewer.h"

#import "ModuleLoader.h"
#import "WSPowerManager.h"

#import "WMNotificationCenter.h"

#import <Operations/Mounter.h>
#import <Processes/ProcessManager.h>
#import <Processes/Processes.h>

static NSString *WorkspaceVersion = @"0.8";

// Inspector notifications
#import "Workspace.h"
NSString *WMFolderSortMethodDidChangeNotification = @"WMFolderSortMethodDidChangeNotification";
NSString *WMFilePermissionsDidChangeNotification = @"WMFilePermissionsDidChangeNotification";
NSString *WMFileOwnerDidChangeNotification = @"WMFileOwnerDidChangeNotification";

// Workspace Notifications
static NSString *WMSessionShouldFinishNotification = @"WMSessionShouldFinishNotification";
static NSString *WMComputerShouldGoDownNotification = @"WMComputerShouldGoDownNotification";

@interface Controller (Private)

- (void)_loadViewMenu:(id)viewMenu;
- (void)_loadInpectors;

- (NSString *)_windowServerVersion;
- (void)fillInfoPanelWithSystemInfo;
- (void)_saveWindowsStateAndClose;
- (void)_startSavedApplications;

- (NSString *)_stateForWindow:(NSWindow *)nsWindow;
- (NSArray *)_undockedApplicationsList;
- (BOOL)_isApplicationRunning:(NSString *)appName;
- (pid_t)_executeCommand:(NSString *)command;
@end

@implementation Controller (Private)

- (void)_loadViewMenu:(id)viewMenu
{
  NSDictionary *viewerTypes = [[ModuleLoader shared] menuViewerInfo];

  for (NSString *viewerType in [viewerTypes allKeys]) {
    // Title is localized for display; the viewer type identifier is kept
    // in representedObject.
    id<NSMenuItem> item = [viewMenu insertItemWithTitle:_(viewerType)
                                              action:@selector(setViewerType:)
                                       keyEquivalent:[viewerTypes objectForKey:viewerType]
                                             atIndex:0];
    [item setRepresentedObject:viewerType];
  }
}

- (void)_loadInpectors
{
  NSString *inspectorsPath;
  NSBundle *inspectorsBundle;

  inspectorsPath =
      [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"Inspectors.bundle"];

  // NSDebugLLog(@"Controller", @"[Controller] Inspectors: %@", inspectorsPath);

  inspectorsBundle = [[NSBundle alloc] initWithPath:inspectorsPath];

  // NSDebugLLog(@"Controller", @"[Controller] Inspectors Class: %@",
  //             [inspectorsBundle principalClass]);
  inspector = [[[inspectorsBundle principalClass] alloc] init];
}

// TODO: Move to SystemKit framework and enhance
- (NSString *)_windowServerVersion
{
  Display *xDisplay = [GSCurrentServer() serverDevice];
  int vendrel = VendorRelease(xDisplay);

  return [NSString stringWithFormat:@"%s %d.%d.%d", ServerVendor(xDisplay), vendrel / 10000000,
                                    (vendrel / 100000) % 100, (vendrel / 1000) % 100];
}

// NEXTSPACE-J: the version in use, nextspace-j's package version without
// the Debian suffix (20261202.0031+gcf1fe85c); nil when NEXTSPACE-J isn't
// installed as a package (built from source with install.sh).
static NSString *installedNextSpaceVersion(void)
{
  NSTask *task = [NSTask new];
  NSPipe *pipe = [NSPipe pipe];
  NSString *version = nil;

  [task setLaunchPath:@"/usr/bin/dpkg-query"];
  [task setArguments:@[ @"-W", @"-f", @"${db:Status-Abbrev}${Version}", @"nextspace-j" ]];
  [task setStandardOutput:pipe];
  [task setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [task launch];
    NSData *d = [[pipe fileHandleForReading] readDataToEndOfFile];
    [task waitUntilExit];
    NSString *out = [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease];
    if ([task terminationStatus] == 0 && [out hasPrefix:@"ii "]) {
      version = [[out substringFromIndex:3]
          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
      NSRange r = [version rangeOfString:@"~deb"];
      if (r.location != NSNotFound) {
        version = [version substringToIndex:r.location];
      }
    }
  NS_HANDLER
    version = nil;
  NS_ENDHANDLER
  [task release];
  return [version length] > 0 ? version : nil;
}

// NEXTSPACE-J: one more row under "Application Kit" in the Info panel's box
// (the panel grows by a row): "NEXTSPACE-J: <version>".
- (void)_addNextSpaceVersionRow
{
  NSView *rows = [guiVersion superview];
  NSBox *box = (NSBox *)[rows superview];
  NSView *content = [infoPanel contentView];
  NSTextField *title = nil, *value;
  NSRect guiFrame = [guiVersion frame];
  CGFloat step = 20;
  NSString *version = installedNextSpaceVersion();

  if (![box isKindOfClass:[NSBox class]]) {
    return;
  }
  // The title on the left of "Application Kit"'s value
  for (NSView *v in [rows subviews]) {
    if (v != guiVersion && [v isKindOfClass:[NSTextField class]] &&
        fabs(NSMidY([v frame]) - NSMidY(guiFrame)) < 4 && NSMaxX([v frame]) <= NSMinX(guiFrame)) {
      title = (NSTextField *)v;
    }
  }
  if (title == nil) {
    return;
  }

  // A row taller: the window, the box (everything above it moves up), and
  // the rows in the box (they move up, the new one goes at the bottom).
  [content setAutoresizesSubviews:NO];
  [rows setAutoresizesSubviews:NO];
  NSSize size = [content frame].size;
  CGFloat boxTop = NSMaxY([box frame]);  // before the box grows
  [infoPanel setContentSize:NSMakeSize(size.width, size.height + step)];
  for (NSView *v in [content subviews]) {
    NSRect f = [v frame];
    if (v == box) {
      f.size.height += step;
    } else if (NSMinY(f) >= boxTop - 4) {
      f.origin.y += step;
    }
    [v setFrame:f];
  }
  [rows setFrameSize:NSMakeSize([rows frame].size.width, [rows frame].size.height + step)];
  for (NSView *v in [rows subviews]) {
    [v setFrameOrigin:NSMakePoint(NSMinX([v frame]), NSMinY([v frame]) + step)];
  }

  NSTextField *newTitle = [[NSTextField alloc] initWithFrame:[title frame]];
  [newTitle setFont:[title font]];
  [newTitle setAlignment:[title alignment]];
  [newTitle setBezeled:NO];
  [newTitle setDrawsBackground:NO];
  [newTitle setEditable:NO];
  [newTitle setSelectable:NO];
  [newTitle setStringValue:@"NEXTSPACE-J:"];
  [newTitle setFrameOrigin:NSMakePoint(NSMinX([title frame]), NSMinY([title frame]) - step)];
  [rows addSubview:newTitle];
  [newTitle release];

  value = [[NSTextField alloc] initWithFrame:[guiVersion frame]];
  [value setFont:[guiVersion font]];
  [value setAlignment:[guiVersion alignment]];
  [value setBezeled:NO];
  [value setDrawsBackground:NO];
  [value setEditable:NO];
  [value setSelectable:YES];  // to copy it into a question or a report
  [value setStringValue:version != nil ? version : _(@"built from source")];
  [value setFrameOrigin:NSMakePoint(NSMinX([guiVersion frame]), NSMinY([guiVersion frame]) - step)];
  [rows addSubview:value];
  [value release];

  [content setNeedsDisplay:YES];
}

- (void)fillInfoPanelWithSystemInfo
{
  NSString *osVersion;
  NSString *processorType;
  NSString *memorySize;
  NSString *backendContext;

  [infoPanelImage setImage:[NSApp applicationIconImage]];

  [hostName setStringValue:[OSESystemInfo hostName]];

  // Processor:
  // (no clock speed on some ARM systems and virtual machines: name only)
  if ([OSESystemInfo cpuMHzSpeed] > 0) {
    processorType = [NSString stringWithFormat:@"%@ @ %@", [OSESystemInfo tidyCPUName],
                                               [OSESystemInfo humanReadableCPUSpeed]];
  } else {
    processorType = [OSESystemInfo tidyCPUName];
  }
  [cpuType setStringValue:processorType];

  // Memory:
  [memory setStringValue:[NSString stringWithFormat:@"%llu MB",
                                                    [OSESystemInfo realMemory] / 1024 / 1024]];

  // Operating System:
  [osType setStringValue:[OSESystemInfo operatingSystemRelease]];

  // Window Server:
  [wsVersion setStringValue:[NSString stringWithFormat:@"%@", [self _windowServerVersion]]];

  // Foundation Kit and AppKit
  [baseVersion setStringValue:[NSString stringWithFormat:@"%s", STRINGIFY(GNUSTEP_BASE_VERSION)]];
  backendContext = [[[[NSApp mainWindow] graphicsContext] className]
      stringByReplacingOccurrencesOfString:@"Context"
                                withString:@""];
  [guiVersion setStringValue:[NSString stringWithFormat:@"%s (%@)", STRINGIFY(GNUSTEP_GUI_VERSION),
                                                        backendContext]];

  [self _addNextSpaceVersionRow];
}

#define X_WINDOW(win) (Window)[GSCurrentServer() windowDevice:[(win) windowNumber]]

- (void)_saveWindowsStateAndClose
{
  NSMutableArray *windows = [[NSMutableArray alloc] init];
  NSArray *_fvs = [NSArray arrayWithArray:fileViewers];
  NSDictionary *winInfo;
  NSString *winState, *type;
  FileViewer *_rootFileViewer;

  // Console
  if (console) {
    winState = [self _stateForWindow:[console window]];
    if (winState) {
      winInfo = @{@"Type" : @"Console", @"State" : winState};
      [windows addObject:winInfo];
      if ([winState isEqualToString:@"Shaded"]) {
        wUnshadeWindow(wWindowFor(X_WINDOW([console window])));
      }
      [console deactivate];
    }
    [console release];
  }

  // Inspector
  if (inspector && [[inspector window] isVisible]) {
    [inspector deactivateInspector:self];
    [inspector release];
  }

  // Processes Panel & Process Manager
  TEST_RELEASE(procManager);
  TEST_RELEASE(procPanel);

  // Preferences
  TEST_RELEASE(preferences);

  // Finder
  if (finder) {
    winState = [self _stateForWindow:[finder window]];
    if (winState) {
      winInfo = @{@"Type" : @"Finder", @"State" : winState};
      [windows addObject:winInfo];
      if ([winState isEqualToString:@"Shaded"]) {
        wUnshadeWindow(wWindowFor(X_WINDOW([finder window])));
      }
      [finder deactivate];
    }
    [finder release];
  }

  // Info
  if (infoPanel) {
    [infoPanel close];
    [infoPanel release];
  }

  // Legal
  if (legalPanel) {
    [legalPanel close];
    [legalPanel release];
  }

  // Launcher
  if (launcher) {
    [launcher deactivate];
    [launcher release];
  }

  // Viewers
  for (FileViewer *fv in _fvs) {
    winState = [self _stateForWindow:[fv window]];
    if (winState) {
      if ([fv isRootViewer] != NO) {
        type = @"RootViewer";
      } else {
        type = @"FolderViewer";
      }
      winInfo = @{
        @"Type" : type,
        @"ViewerType" : [[[fv viewer] class] viewerType],
        @"State" : winState,
        @"RootPath" : [fv rootPath],
        @"Path" : [fv displayedPath],
        @"Selection" : ([fv selection]) ? [fv selection] : @[]
      };
      [windows addObject:winInfo];
      [winInfo release];

      if ([winState isEqualToString:@"Shaded"]) {
        wUnshadeWindow(wWindowFor(X_WINDOW([fv window])));
      }
      [[fv window] close];
    }
  }

  [[OSEDefaults userDefaults] setObject:windows forKey:@"SavedWindows"];

  [windows release];
  [fileViewers release];

  NSDebugLLog(@"Memory", @"_closeAllFileViewers shared FS monitor RC: %lu",
              [fileSystemMonitor retainCount]);
}

- (void)_restoreWindows
{
  OSEDefaults *df = [OSEDefaults userDefaults];
  NSArray *savedWindows = [df objectForKey:@"SavedWindows"];
  NSMutableArray *winViews = [NSMutableArray new];
  NSMutableDictionary *winViewInfo;
  NSString *winType;
  FileViewer *fv;
  NSWindow *window;
  NSWindow *rootViewerWindow = nil;
  BOOL showFinder = NO;

  // Restore saved windows
  for (NSDictionary *winInfo in savedWindows) {
    winType = [winInfo objectForKey:@"Type"];

    if ([winType isEqualToString:@"FolderViewer"] || [winType isEqualToString:@"RootViewer"]) {
      if ([winType isEqualToString:@"RootViewer"]) {
        fv = [self newViewerRootedAt:@"/" viewer:[winInfo objectForKey:@"ViewerType"] isRoot:YES];
        rootViewerWindow = [fv window];
        rootViewer = fv;
      } else {
        fv = [self newViewerRootedAt:[winInfo objectForKey:@"RootPath"]
                              viewer:[winInfo objectForKey:@"ViewerType"]
                              isRoot:NO];
      }

      if (fv != nil) {
        [fv displayPath:[winInfo objectForKey:@"Path"]
              selection:[winInfo objectForKey:@"Selection"]
                 sender:self];
      }
      [[fv window] makeKeyAndOrderFront:nil];

      winViewInfo = [NSMutableDictionary dictionaryWithDictionary:winInfo];
      [winViewInfo setObject:[fv window] forKey:@"Window"];
      [winViews addObject:winViewInfo];
      [winViewInfo release];
    } else if ([winType isEqualToString:@"Console"]) {
      [self showConsole:self];
      winViewInfo = [NSMutableDictionary dictionaryWithDictionary:winInfo];
      [winViewInfo setObject:[console window] forKey:@"Window"];
      [winViews addObject:winViewInfo];
      [winViewInfo release];
    } else if ([winType isEqualToString:@"Finder"]) {
      [self finder];
      winViewInfo = [NSMutableDictionary dictionaryWithDictionary:winInfo];
      [winViewInfo setObject:[finder window] forKey:@"Window"];
      [winViews addObject:winViewInfo];
      [winViewInfo release];
      showFinder = YES;
    }
  }

  if (rootViewerWindow == nil) {
    OSEDefaults *df = [OSEDefaults userDefaults];
    NSString *preferredViewer = [df objectForKey:@"PreferredViewer"];

    if (!preferredViewer) {
      preferredViewer = @"Browser";
    }

    WMLogWarning("No saved root FileViewer window. Open default with viewer type: %@",
                 convertNStoCF(preferredViewer));

    fv = [self newViewerRootedAt:@"/" viewer:preferredViewer isRoot:YES];
    [fv displayPath:NSHomeDirectory() selection:nil sender:self];
    rootViewerWindow = [fv window];
    rootViewer = fv;
    [[fv window] makeKeyAndOrderFront:self];
  }

  // Restore state of windows
  for (NSDictionary *winInfo in winViews) {
    window = [winInfo objectForKey:@"Window"];

    if ([[winInfo objectForKey:@"State"] isEqualToString:@"Miniaturized"]) {
      [window miniaturize:self];
    } else if ([[winInfo objectForKey:@"State"] isEqualToString:@"Shaded"]) {
      wShadeWindow(wWindowFor(X_WINDOW(window)));
    }
  }

  if ([rootViewerWindow isMiniaturized] == NO) {
    if (showFinder != NO && [[finder window] isMiniaturized] == NO) {
      [finder setFileViewer:rootViewer];
      [finder activateWithString:@""];
    }
  }
}

- (void)_saveRunningApplications
{
  [[OSEDefaults userDefaults] setObject:[self _undockedApplicationsList]
                                 forKey:@"SavedApplications"];
}

- (void)_startSavedApplications
{
  NSArray *savedApps;
  NSString *appName;
  NSString *command;
  savedApps = [[OSEDefaults userDefaults] objectForKey:@"SavedApplications"];

  for (NSDictionary *appInfo in savedApps) {
    appName = [appInfo objectForKey:@"Name"];
    if (appName && [self _isApplicationRunning:appName] == NO) {
      command = appInfo[@"Command"];
      if ([command isAbsolutePath] != NO) {
        [self _executeCommand:command];
      }
    }
  }
}

- (void)_finishTerminateProcess
{
  // Hide Dock
  wDockHideIcons(wDefaultScreen()->dock);
  if (recycler) {
    [[recycler appIcon] close];
    [recycler release];
  }
  [workspaceBadge release];

  // Remove monitored paths and associated data (NSWorkspace)
  for (NSString *dirPath in _appDirs) {
    [fileSystemMonitor removePath:dirPath];
  }
  TEST_RELEASE(_appDirs);
  [fileSystemMonitor removePath:_extPreferencesPath];
  TEST_RELEASE(_extPreferencesPath);
  _extPreferencesPath = nil;
  TEST_RELEASE(_extPreferences);
  _extPreferences = nil;
  [fileSystemMonitor removePath:_appListPath];
  TEST_RELEASE(_appListPath);
  _appListPath = nil;
  TEST_RELEASE(_appList);
  _appList = nil;

  // Filesystem monitor
  if (fileSystemMonitor) {
    [fileSystemMonitor pause];
    [fileSystemMonitor terminate];
  }

  // Media and media manager
  // NSDebugLLog(@"Controller", @"OSEMediaManager RC:%lu", [mediaManager retainCount]);
  [mediaAdaptor ejectAllRemovables];
  [mediaManager release];  //  mediaAdaptor released also
  [mediaOperations release];

  // We don't need to handle events on quit.
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  // Not need to remove observers explicitely for NSWorkspaceCenter.
  [_windowManagerCenter release];

  // Close and save file viewers, close panels.
  [self _saveWindowsStateAndClose];

  // Quit Window Manager - stop runloop and make cleanup
  // wShutdown(WMExitMode);

  // NXTSystem objects declared in Workspace+WM.h
  // [systemPower stopEventsMonitor];
  // [systemPower release];

  // Give the lid back to logind
  [[WSPowerManager sharedManager] stop];

  // System Beep
  if (bellSound) {
    [bellSound stop];
    [bellSound release];
  }

  // Controller (NSWorkspace) objects
  TEST_RELEASE(_wrappers);
  TEST_RELEASE(_iconMap);
  TEST_RELEASE(_launched);
  
  [[OSEDefaults userDefaults] synchronize];

  // Quit NSApplication runloop
  [NSApp stop:self];
}

- (NSString *)_stateForWindow:(NSWindow *)nsWindow
{
  WWindow *wWin = wWindowFor(X_WINDOW(nsWindow));

  if (!wWin)
    return nil;

  if (wWin->flags.miniaturized) {
    return @"Miniaturized";
  } else if (wWin->flags.shaded) {
    return @"Shaded";
  } else if (wWin->flags.hidden) {
    return @"Hidden";
  } else {
    return @"Normal";
  }
}
- (NSArray *)_undockedApplicationsList
{
  NSMutableArray *appList = [[NSMutableArray alloc] init];
  NSString *appName;
  NSString *appCommand;
  WAppIcon *appIcon;
  char *command = NULL;

  appIcon = wDefaultScreen()->app_icon_list;
  while (appIcon->next) {
    if (!strcmp(appIcon->wm_class, "GNUstep") && !strcmp(appIcon->wm_instance, "Login")) {
      appIcon = appIcon->next;
      continue;
    }
    if (!appIcon->flags.docked) {
      if (appIcon->command && appIcon->command != NULL) {
        command = wstrdup(appIcon->command);
      }
      if (command == NULL && appIcon->icon->owner != NULL) {
        command = wGetCommandForWindow(appIcon->icon->owner->client_win);
      }
      if (command != NULL) {
        appName =
            [[NSString alloc] initWithFormat:@"%s.%s", appIcon->wm_instance, appIcon->wm_class];
        appCommand = [[NSString alloc] initWithCString:command];
        [appList addObject:@{@"Name" : appName, @"Command" : appCommand}];
        [appName release];
        [appCommand release];
        wfree(command);
        command = NULL;
      } else {
        NSLog(@"Application `%s.%s` was not saved. No application command found.",
              appIcon->wm_instance, appIcon->wm_class);
      }
    }
    appIcon = appIcon->next;
  }

  return [appList autorelease];
}
- (BOOL)_isApplicationRunning:(NSString *)appName
{
  NSArray *nameComps = [appName componentsSeparatedByString:@"."];
  char *app_instance = (char *)[[nameComps objectAtIndex:0] cString];
  char *app_class = (char *)[[nameComps objectAtIndex:1] cString];
  BOOL isAppFound = NO;
  WAppIcon *appIcon;

  appIcon = wDefaultScreen()->app_icon_list;
  while (appIcon->next) {
    if (!strcmp(app_instance, appIcon->wm_instance) && !strcmp(app_class, appIcon->wm_class)) {
      isAppFound = YES;
      break;
    }
    appIcon = appIcon->next;
  }

  return isAppFound;
}

- (pid_t)_executeCommand:(NSString *)command
{
  WScreen *scr = wDefaultScreen();
  pid_t pid;
  char **argv;
  int argc;

  wtokensplit((char *)[command cString], &argv, &argc);

  if (!argc) {
    return 0;
  }

  pid = fork();
  if (pid == 0) {
    char **args;
    int i;

    args = malloc(sizeof(char *) * (argc + 1));
    if (!args)
      exit(111);
    for (i = 0; i < argc; i++) {
      args[i] = argv[i];
    }

    sigset_t sigs;
    sigfillset(&sigs);
    sigprocmask(SIG_UNBLOCK, &sigs, NULL);

    args[argc] = NULL;
    execvp(argv[0], args);
    exit(111);
  }
  while (argc > 0) {
    wfree(argv[--argc]);
  }
  wfree(argv);

  return pid;
}

@end

@implementation Controller

//============================================================================
#pragma mark - Creation
//============================================================================
- (FileViewer *)newViewerRootedAt:(NSString *)path viewer:(NSString *)viewerType isRoot:(BOOL)root
{
  NSFileManager *fm = [NSFileManager defaultManager];
  BOOL isDir;
  FileViewer *fv;

  if ([fm fileExistsAtPath:path isDirectory:&isDir] && isDir) {
    fv = [[FileViewer alloc] initRootedAtPath:path viewer:viewerType isRoot:root];
    [fileViewers addObject:fv];
    [fv release];
  } else {
    NXTRunAlertPanel(_(@"Open as Folder"), _(@"%@ is not a folder."), nil, nil, nil, path);
    return nil;
  }

  if (inspector != nil) {
    [inspector revert:fv];
  }

  return fv;
}

- (FileViewer *)openNewViewerIfNotExistRootedAt:(NSString *)path
{
  FileViewer *fv;
  OSEDefaults *df = [OSEDefaults userDefaults];

  for (fv in fileViewers) {
    if ([[fv rootPath] isEqualToString:path]) {
      [[fv window] makeKeyAndOrderFront:self];
      return fv;
    }
  }

  fv = [self newViewerRootedAt:path viewer:[df objectForKey:@"PreferredViewer"] isRoot:NO];
  [fv displayPath:path selection:nil sender:self];
  [[fv window] makeKeyAndOrderFront:self];

  return fv;
}

//============================================================================
#pragma mark - NSApplication delegate
//============================================================================

- (BOOL)application:(NSApplication *)app openFile:(NSString *)filename
{
  FileViewer *fv;
  OSEDefaults *df = [OSEDefaults userDefaults];

  fv = [self newViewerRootedAt:filename viewer:[df objectForKey:@"PreferredViewer"] isRoot:NO];

  if (fv == nil) {
    return NO;
  }

  [[fv window] makeKeyAndOrderFront:self];
  return YES;
}

- (void)applicationWillFinishLaunching:(NSNotification *)notif
{
  // Update Workspace application icon (main Dock icon)
  [self createWorkspaceBadge];
  [self updateKeyboardBadge:nil];

  // Workspace Notification Central
  _windowManagerCenter = [WMNotificationCenter defaultCenter];

  // Window Manager events
  [_windowManagerCenter addObserver:self
                       selector:@selector(updateWorkspaceBadge:)
                           name:CF_NOTIFICATION(WMDidChangeDesktopNotification)
                         object:nil];
  [_windowManagerCenter addObserver:self
                       selector:@selector(updateKeyboardBadge:)
                           name:CF_NOTIFICATION(WMDidChangeKeyboardLayoutNotification)
                         object:nil];

  // Update Services
  // NSUpdateDynamicServices();

  // Detect lid close/open events
  // systemPower = [OSEPower sharedPower];
  // [systemPower startEventsMonitor];
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  [nc addObserver:self
         selector:@selector(lidDidChange:)
             name:OSEPowerLidDidChangeNotification
           object:systemPower];

  [nc addObserver:self
         selector:@selector(applicationDidChangeScreenParameters:)
             name:NSApplicationDidChangeScreenParametersNotification
           object:NSApp];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notif
{
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  NSUserDefaults *df = [NSUserDefaults standardUserDefaults];

  // Sleep when idle / when the lid is closed (Preferences > Power)
  [[WSPowerManager sharedManager] start];

  // Services
  [NSApp setServicesProvider:self];

  // Initialize private NSWorkspace implementation
  [self initNSWorkspace];

  // ProcessManager must be ready to register automatically started applications.
  procManager = [ProcessManager shared];

  // Init Workspace's tools
  mediaOperations = [[NSMutableDictionary alloc] init];
  [self mediaManager];
  fileSystemMonitor = nil;
  console = nil;
  procPanel = nil;
  inspector = nil;

  // Fill menu 'View' with file viewers
  [self _loadViewMenu:[viewMenuItem submenu]];

  // Edit > Delete has no action in WorkspaceManager.gorm
  [self _connectEditMenu];

  // File Viewers and Console
  fileViewers = [[NSMutableArray alloc] init];

  // Now we are ready to show windows and menu
  WAppIcon *appicon = wDockAppiconAtSlot(wDefaultScreen()->dock, 0);
  if (appicon && appicon->flags.auto_launch == 1) {
    [self _restoreWindows];
    [[NSApp mainMenu] display];
  } else {
    [nc addObserver:self
           selector:@selector(activateApplication:)
               name:NSApplicationWillBecomeActiveNotification
             object:NSApp];
  }

  // OSEMediaManager
  // For future use
  [nc addObserver:self
         selector:@selector(diskDidAdd:)
             name:OSEMediaDriveDidRemoveNotification
           object:mediaAdaptor];
  [nc addObserver:self
         selector:@selector(diskDidEject:)
             name:OSEMediaDriveDidRemoveNotification
           object:mediaAdaptor];
  // Operations
  [nc addObserver:self
         selector:@selector(mediaOperationDidStart:)
             name:OSEMediaOperationDidStartNotification
           object:mediaAdaptor];
  [nc addObserver:self
         selector:@selector(mediaOperationDidEnd:)
             name:OSEMediaOperationDidEndNotification
           object:mediaAdaptor];

  [mediaAdaptor checkForRemovableMedia];

  // Recycler
  recycler = [[Recycler alloc] initWithDock:wDefaultScreen()->dock];
  [[recycler appIcon] orderFrontRegardless];

  // Show Dock
  wDockShowIcons(wDefaultScreen()->dock);

  [recycler updateIconImage];

  // Start docked applications with `AutoLaunch = Yes`
  wDockDoAutoLaunch(wDefaultScreen()->dock, 0);

  // WM startup completed
  wDefaultScreen()->flags.startup2 = 0;

  fprintf(stderr, "=== Workspace is ready. Welcome to the NeXT world! ===\n");

  // Start last session active not-docked applications
  [self _startSavedApplications];

  // NEXTSPACE-J System Update: Info menu item, updates badge
  [self setupSystemUpdate];

  // NEXTSPACE-J: Restart... after Log Out
  [self setupRestartMenuItem];
}

- (void)activateApplication:(NSNotification *)aNotification
{
  [[NSNotificationCenter defaultCenter] removeObserver:self
                                                  name:NSApplicationWillBecomeActiveNotification
                                                object:NSApp];
  [self _restoreWindows];
  [[NSApp mainMenu] display];
}

// Log Out -
// close all running applications, close all windows and panels, unmount all
// removable media.
// Power Off - all of the above + tell Login to start power off process after
// Workspace quit.
// Log Out and Power Off terminate quitting when some application won't stop,
// some removable media won't unmount/eject (optional: think).
#define LogOut NSAlertDefaultReturn
#define PowerOff NSAlertAlternateReturn

// NEXTSPACE-J: Restart... and Power Off... in the main menu, after Log Out.
// Asked here, then Workspace quits like for Log Out and tells Login with its
// exit code to restart or power off, without showing the login window
// again first.
static WorkspaceExitCode requestedQuitCode = WSLogoutOnQuit;  // none: ask

- (void)setupRestartMenuItem
{
  NSMenu *menu = [NSApp mainMenu];
  NSInteger i = -1;

  for (NSInteger k = 0; k < [menu numberOfItems]; k++) {
    if (sel_isEqual([[menu itemAtIndex:k] action], @selector(terminate:))) {
      i = k;
      break;
    }
  }
  if (i < 0) {
    return;
  }

  NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:_(@"Restart...")
                                                 action:@selector(restartComputer:)
                                          keyEquivalent:@""] autorelease];
  [item setTarget:self];
  [menu insertItem:item atIndex:i + 1];
  item = [[[NSMenuItem alloc] initWithTitle:_(@"Power Off...")
                                     action:@selector(powerOffComputer:)
                              keyEquivalent:@""] autorelease];
  [item setTarget:self];
  [menu insertItem:item atIndex:i + 2];
}

- (void)_quitWithCode:(WorkspaceExitCode)code
{
  requestedQuitCode = code;
  [NSApp terminate:self];
  // Still here: quitting was cancelled (an application refused)
  requestedQuitCode = WSLogoutOnQuit;
}

- (void)restartComputer:(id)sender
{
  if (NXTRunAlertPanel(_(@"Restart"), _(@"Do you really want to restart the computer?"),
                       _(@"Restart"), _(@"Cancel"), nil) == NSAlertDefaultReturn) {
    [self _quitWithCode:WSRebootOnQuit];
  }
}

- (void)powerOffComputer:(id)sender
{
  if (NXTRunAlertPanel(_(@"Power Off"), _(@"Do you really want to turn off the computer?"),
                       _(@"Power off"), _(@"Cancel"), nil) == NSAlertDefaultReturn) {
    [self _quitWithCode:WSPowerOffOnQuit];
  }
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender
{
  NSApplicationTerminateReply terminateReply;
  NSString *terminateMode;

  wDefaultScreen()->flags.ignore_focus_events = 1;

  switch (requestedQuitCode != WSLogoutOnQuit ? requestedQuitCode :
          NXTRunAlertPanel(_(@"Log Out"), _(@"Do you really want to log out?"), _(@"Log out"),
                           _(@"Power off"), _(@"Cancel"))) {
    case WSRebootOnQuit:    // Restart... (already asked)
    case WSPowerOffOnQuit:  // Power Off... (already asked)
        terminateReply = NSTerminateNow;
        ws_quit_code = requestedQuitCode;
      break;
    case LogOut:
        terminateReply = NSTerminateNow;
        ws_quit_code = WSLogoutOnQuit;
      break;
    case PowerOff:
        terminateReply = NSTerminateNow;
        ws_quit_code = WSPowerOffOnQuit;
      break;
    default:
      terminateReply = NSTerminateCancel;
      break;
  }

  if (terminateReply == NSTerminateNow) {
    terminateMode = (ws_quit_code == WSPowerOffOnQuit) ? @"Power Off" :
                    (ws_quit_code == WSRebootOnQuit) ? @"Restart" : @"Log Out";

    // NSDebugLLog(@"Controller", @"Controller: sending NSWorkspaceWillPowerOffNotification");
    // Give a chance to apps to ask for more time before quit
    // Notice that this notification also will be sent by GSServiceManager with forwardInvocation:
    // of terminate: method.
    [[[NSWorkspace sharedWorkspace] notificationCenter]
        postNotificationName:NSWorkspaceWillPowerOffNotification
                      object:nil];
    // Wait for [[NSWorkspace sharedWorkspace] extendPowerOffBy:] call from apps.
    [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.1]];

    if (powerOffTimer && [powerOffTimer isValid]) {
      NSLog(@"Waiting for %i seconds", (powerOffTimeout / 1000));
      [[NSRunLoop currentRunLoop] runMode:NSModalPanelRunLoopMode beforeDate:[NSDate distantFuture]];
      // NSTimeInterval timeInterval = (powerOffTimeout / 1000.0);
      // NSInteger result;
      // result = NXTRunAlertPanel(terminateMode, @"%@ will be completed in %i seconds...", @"Cancel",
      //                           nil, nil, terminateMode, timeInterval, terminateMode);
      // if (result == NSAlertDefaultReturn) {
      //   powerOffTimeout = 0;
      //   [powerOffTimer invalidate];
      //   powerOffTimer = nil;
      //   terminateReply = NSTerminateCancel;
      // }
    }

    if (terminateReply != NSTerminateCancel) {
      _isQuitting = [procManager terminateAllBGOperations];
      if (_isQuitting != NO) {
        // Save running applications
        [self _saveRunningApplications];
        _isQuitting = [procManager terminateAllApps];
        if (_isQuitting == NO) {
          NXTRunAlertPanel(terminateMode, _(@"'%@' application requested to cancel %@."), _(@"Dismiss"),
                           nil, nil, [self activeApplication][@"NSApplicationName"], terminateMode);
          terminateReply = NSTerminateCancel;
        } else {
          // Close Workspace windows, hide Dock, quit WM
          [[NSApp mainMenu] close];
          [self _finishTerminateProcess];
        }
      } else {
        terminateReply = NSTerminateCancel;
      }
    }
  }

  [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];

  if (terminateReply == NSTerminateCancel) {
    [[NSApp mainMenu] display];
    // FIXME: restore Workspace focus. It's not correct from user POV - managed application
    // may want to have focus to review unsaved data. For now it's better not to have two app
    // menus visible with focus mess. Currently WM info about focused window differs from
    // GNUstep app.
    [[NSApp mainWindow] makeKeyAndOrderFront:self];
    NSDebugLLog(@"Workspace", @"Active application: %@", [self activeApplication][@"NSApplicationName"]);
  }

  wDefaultScreen()->flags.ignore_focus_events = 0;

  return terminateReply;
}

- (void)activate
{
  if (_isQuitting != NO)
    return;

  // NSDebugLLog(@"Controller", @"Activating Workspace from Controller!");
  [NSApp activateIgnoringOtherApps:YES];
}

- (void)applicationDidChangeScreenParameters:(NSNotification *)aNotification
{
  WSUpdateScreenParameters();
}

- (void)openFileViewerService:(NSPasteboard *)pboard
                     userData:(NSString *)userData
                        error:(NSString **)error
{
  NSString *path = [[pboard stringForType:NSStringPboardType]
      stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\n\r"]];
  path = [path stringByStandardizingPath];

  if ([self openFile:path]) {
    *error = NULL;
  } else {
    *error = [NSString stringWithFormat:@"path \"%@\" does not exist", path];
  }
}

//============================================================================
#pragma mark - NSApp related
// Access to Workspace data via NSApp
//============================================================================
- (FileViewer *)rootViewer
{
  return rootViewer;
}

- (FileViewer *)fileViewerForWindow:(NSWindow *)window
{
  FileViewer *viewer;

  if (!fileViewers || ![fileViewers isKindOfClass:[NSArray class]])
    return nil;

  for (viewer in fileViewers) {
    if ([viewer window] == window) {
      break;
    }
  }

  return viewer;
}

- (Inspector *)inspectorPanel
{
  if (_isQuitting != NO) {
    return nil;
  }
  return inspector;
}

// First viewer which will call this method bring monitor to life.
// fileSystemMonitor will be released on application termination.
- (OSEFileSystemMonitor *)fileSystemMonitor
{
  if (_isQuitting != NO) {
    return nil;
  }
  if (!fileSystemMonitor) {
    // Must be released in -dealloc.
    fileSystemMonitor = [OSEFileSystemMonitor sharedMonitor];

    NSDebugLLog(@"Memory", @"[Controller] fileSystemMonitor RC: %lu",
                [fileSystemMonitor retainCount]);

    while ([fileSystemMonitor monitorThread] == nil) {  // wait for event monitor
      [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode
                               beforeDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
    }
    // - Start filesystem event monitor
    [fileSystemMonitor start];
  }

  return fileSystemMonitor;
}

- (id<MediaManager>)mediaManager
{
  if (_isQuitting != NO) {
    return nil;
  }
  if (!mediaManager) {
    mediaManager = [[OSEMediaManager alloc] init];
    mediaAdaptor = [mediaManager adaptor];
  }
  return mediaAdaptor;
}

- (Processes *)processesPanel
{
  if (_isQuitting != NO) {
    return nil;
  }
  return procPanel;
}

- (Recycler *)recycler
{
  if (_isQuitting != NO) {
    return nil;
  }
  return recycler;
}

- (Finder *)finder
{
  if (_isQuitting != NO) {
    return nil;
  }
  if (finder == nil) {
    finder = [[Finder alloc] initWithFileViewer:rootViewer];
  }
  return finder;
}

//============================================================================
#pragma mark - Appicon badges
//============================================================================
- (void)createWorkspaceBadge
{
  NSString *currentWorkspace;

  if ([[OSEDefaults userDefaults] boolForKey:@"ShowWorkspaceInDock"] == NO) {
    return;
  }

  workspaceBadge = [[NXTIconBadge alloc] initWithPoint:NSMakePoint(5, 48)
                                                  text:@"0"
                                                  font:[NSFont systemFontOfSize:9]
                                             textColor:[NSColor blackColor]
                                           shadowColor:[NSColor whiteColor]];
  [[[NSApp iconWindow] contentView] addSubview:workspaceBadge];
  [workspaceBadge release];

  currentWorkspace = [NSString stringWithFormat:@"%i", wDefaultScreen()->current_desktop + 1];
  [workspaceBadge setStringValue:currentWorkspace];
}

- (void)destroyWorkspaceBadge
{
  if (workspaceBadge) {
    [workspaceBadge removeFromSuperview];
    workspaceBadge = nil;
  }
}

- (void)updateWorkspaceBadge:(NSNotification *)aNotification
{
  NSDictionary *info = [aNotification userInfo];
  NSString *currentWorkspace;

  if ([[OSEDefaults userDefaults] boolForKey:@"ShowWorkspaceInDock"] != NO) {
    if (!workspaceBadge) {
      [self createWorkspaceBadge];
    } else {
      currentWorkspace =
          [NSString stringWithFormat:@"%i", [[info objectForKey:@"workspace"] intValue] + 1];
      [workspaceBadge setStringValue:currentWorkspace];
    }
  }
}

- (void)createKeyboardBadge
{
  NSColor *textColor = [NSColor colorWithCalibratedRed:(100.0 / 255.0)
                                                 green:0.0
                                                  blue:0.0
                                                 alpha:1.0];
  keyboardBadge = [[NXTIconBadge alloc] initWithPoint:NSMakePoint(5, 2)
                                                 text:@"us"
                                                 font:[NSFont systemFontOfSize:9]
                                            textColor:[NSColor blackColor]
                                          shadowColor:[NSColor lightGrayColor]];
  [[[NSApp iconWindow] contentView] addSubview:keyboardBadge];
  [keyboardBadge release];
}

- (void)updateKeyboardBadge:(NSNotification *)aNotification
{
  OSEKeyboard *keyboard = [OSEKeyboard new];
  NSString *layout;
  int group;

  if (aNotification == nil) {
    group = 0;
  } else {
    group = [[[aNotification userInfo] objectForKey:@"XkbGroup"] integerValue];
  }

  if ([[keyboard layouts] count] <= 1) {
    layout = @"";
  } else {
    layout = [[keyboard layouts] objectAtIndex:group];
  }
  [keyboard release];

  if (!keyboardBadge) {
    [self createKeyboardBadge];
  }
  [keyboardBadge setStringValue:[layout uppercaseString]];
}

//============================================================================
#pragma mark - Application menu
//============================================================================

- (void)hideOtherApplications:(id)sender
{
  [self hideOtherApplications];
}

// Info
- (void)showInfoPanel:(id)sender
{
  if (infoPanel == nil) {
    [NSBundle loadNibNamed:@"InfoPanel" owner:self];
    [self fillInfoPanelWithSystemInfo];
  }

  [infoPanel center];
  [infoPanel makeKeyAndOrderFront:nil];
}

- (void)showLegalPanel:(id)sender
{
  if (legalPanel == nil) {
    NSScrollView *sv;
    NSData *text;
    NSString *textPath;

    [NSBundle loadNibNamed:@"LegalPanel" owner:self];
    [legalPanel center];

    textPath = [[NSBundle mainBundle] pathForResource:@"LegalInformation" ofType:@"rtf"];
    text = [NSData dataWithContentsOfFile:textPath];
    [legalText replaceCharactersInRange:NSMakeRange(0, 0) withRTF:text];
  }

  [legalPanel makeKeyAndOrderFront:nil];
}

// TODO
- (void)saveLegalToFile:(id)sender
{
  NSSavePanel *sp = [NXTSavePanel savePanel];

  [sp setRequiredFileType:@"rtf"];
  [sp setTitle:_(@"Save Legal Information to File")];

  if ([sp runModal] == NSOKButton) {
    if ([[legalText RTFFromRange:NSMakeRange(0, [[legalText string] length])]
            writeToFile:[sp filename]
             atomically:NO] == NO) {
      NXTRunAlertPanel(_(@"Failed to write legal text to file `%@`"), nil, nil, nil, [sp filename]);
    }
  }
}

- (void)showPrefsPanel:(id)sender
{
  if (!preferences) {
    preferences = [Preferences shared];
  }
  [preferences activate];
}

// File
- (void)closeViewer:(id)viewer
{
  NSDebugLLog(@"Memory", @"Controller: closeViewer[%lu] (%@)", [viewer retainCount],
              [viewer rootPath]);
  if ([fileViewers count] > 0) {
    [fileViewers removeObject:viewer];
  }
}

- (void)emptyRecycler:(id)sender
{
  [recycler empty];
}

// Help
// Context help (F1 or Help key, see WSApplication -sendEvent:): show Help
// panel article about the key window.
// Articles are relative to Workspace's Help directory.
- (NSString *)_helpArticleForWindow:(NSWindow *)window
{
  FileViewer *fv;

  if (window == nil) {
    return nil;
  }
  if ((fv = [self fileViewerForWindow:window]) != nil) {
    return [fv isRootViewer] ? @"Objects/Panels/FileViewer.rtfd"
                             : @"Objects/Panels/FolderWindow.rtfd";
  }
  if ([window isKindOfClass:[NXTHelpPanel class]]) {
    return @"Tasks/GettingStarted/IntroGetStart.rtfd";
  }

  // Window -> article table. Panels are created on first use (nil before).
  struct {
    id window;
    NSString *article;
  } table[] = {
    {[inspector window], @"Objects/Panels/InspectorPanel.rtfd"},
    {[finder window], @"Objects/Panels/FinderPanel.rtfd"},
    {[procPanel window], @"Objects/Panels/ProcessesPanel.rtfd"},
    {[preferences window], @"Objects/Panels/PreferencesPanel.rtfd"},
    {[console window], @"Objects/Panels/ConsoleWindow.rtfd"},
    {infoPanel, @"Objects/Panels/InfoPanel.rtfd"},
    {legalPanel, @"Objects/Panels/LegalPanel.rtfd"},
    {[launcher window], @"Objects/Menus/Main/ToolsMenu.rtfd"},
    {[recycler panel], @"Tasks/WorkingWithFiles/RetrievingFiles.rtfd"},
  };
  for (unsigned i = 0; i < sizeof(table) / sizeof(table[0]); i++) {
    if (table[i].window != nil && table[i].window == window) {
      return table[i].article;
    }
  }
  return nil;
}

// Edit > Delete -> First Responder's delete: (FileViewer moves the selection
// to the Recycler, text fields delete text).
- (void)_connectEditMenu
{
  for (NSMenuItem *menuItem in [[NSApp mainMenu] itemArray]) {
    NSMenu *submenu = [menuItem submenu];
    BOOL isEditMenu = NO;

    for (NSMenuItem *item in [submenu itemArray]) {
      if (sel_isEqual([item action], @selector(paste:))) {
        isEditMenu = YES;
        break;
      }
    }
    if (isEditMenu) {
      NSMenuItem *deleteItem = (NSMenuItem *)[submenu itemWithTitle:_(@"Delete")];

      if (deleteItem == nil) {
        // The only item without action (Cut, Copy, Paste, Select All have one)
        for (NSMenuItem *item in [submenu itemArray]) {
          if ([item action] == NULL && ![item isSeparatorItem] && ![item hasSubmenu]) {
            deleteItem = item;
            break;
          }
        }
      }
      NSDebugLLog(@"Workspace", @"Edit menu: connecting '%@' (action %@) to delete:",
                  [deleteItem title], NSStringFromSelector([deleteItem action]));
      if (deleteItem && [deleteItem action] == NULL) {
        [deleteItem setTarget:nil];
        [deleteItem setAction:@selector(delete:)];
      }
      return;
    }
  }
}

// Workspace window under the mouse pointer (menus excluded) or nil
- (NSWindow *)_windowUnderPointer
{
  NSPoint location = [NSEvent mouseLocation];
  Class menuPanelClass = NSClassFromString(@"NSMenuPanel");
  NSWindow *keyWindow = [NSApp keyWindow];

  // GSOrderedWindows() doesn't always follow the stacking of panels: the
  // window that has the keyboard wins when the pointer is over it.
  if (keyWindow && [keyWindow isVisible] && NSPointInRect(location, [keyWindow frame])) {
    return keyWindow;
  }
  for (NSWindow *window in GSOrderedWindows()) {
    if ([window isVisible] && NSPointInRect(location, [window frame])) {
      if (menuPanelClass && [window isKindOfClass:menuPanelClass]) {
        return nil;
      }
      return window;
    }
  }
  return nil;
}

// The window the user asks about: the one under the mouse pointer (panels
// like Inspector don't become key), then the key and the main window.
- (void)showContextHelp:(id)sender
{
  NSArray *candidates;
  NXTHelpPanel *helpPanel;
  NSString *article;
  NSWindow *window;

  if ((helpPanel = [NXTHelpPanel sharedHelpPanel]) == nil) {
    return;  // no help - panel has shown alert
  }
  candidates = [NSArray arrayWithObjects:[self _windowUnderPointer] ?: [NSNull null],
                                         [NSApp keyWindow] ?: [NSNull null],
                                         [NSApp mainWindow] ?: [NSNull null], nil];
  for (window in candidates) {
    if ((id)window == [NSNull null]) {
      continue;
    }
    // Help attached by the panel itself (e.g. Disk > Initialize...)
    if ([helpPanel showHelpAttachedTo:window]) {
      return;
    }
    if ((article = [self _helpArticleForWindow:window]) != nil) {
      [helpPanel showFile:article atMarker:nil];
      break;
    }
  }
  [helpPanel makeKeyAndOrderFront:self];
}

// Disk
- (void)initializeDisk:(id)sender
{
  [[DiskInitializer sharedInitializer] showPanel];
}

- (void)checkForDisks:(id)sender
{
  [mediaAdaptor checkForRemovableMedia];
}

// View
- (void)setViewerType:(id)sender
{
  [[self fileViewerForWindow:[NSApp keyWindow]] setViewerType:sender];
}

- (void)newViewer:(id)sender
{
  FileViewer *fv;
  OSEDefaults *df = [OSEDefaults userDefaults];

  fv = [self newViewerRootedAt:@"/" viewer:[df objectForKey:@"PreferredViewer"] isRoot:NO];
  [[fv window] makeKeyAndOrderFront:self];
}

- (void)updateViewers:(id)sender
{
  id viewer;
  NSEnumerator *e = [fileViewers objectEnumerator];

  while ((viewer = [e nextObject])) {
    [viewer displayPath:nil selection:nil sender:self];
  }
}

// Tools -> Inspector
- (void)showAttributesInspector:(id)sender
{
  if (!inspector) {
    [self _loadInpectors];
  }
  [inspector showAttributesInspector:self];
}

- (void)showContentsInspector:(id)sender
{
  if (!inspector) {
    [self _loadInpectors];
  }
  [inspector showContentsInspector:self];
}

- (void)showToolsInspector:(id)sender
{
  if (!inspector) {
    [self _loadInpectors];
  }
  [inspector showToolsInspector:self];
}

- (void)showPermissionsInspector:(id)sender
{
  if (!inspector) {
    [self _loadInpectors];
  }
  [inspector showPermissionsInspector:self];
}

// Tools
- (void)showFinder:(id)sender
{
  [[self finder] activateWithString:@""];
}

- (void)showProcesses:(id)sender
{
  if (!procPanel) {
    // NSString *path;
    // NSBundle *bundle;

    // path = [[[NSBundle mainBundle] resourcePath]
    //                    stringByAppendingPathComponent:@"Processes.bundle"];

    // bundle = [[NSBundle alloc] initWithPath:path];
    // processesPanel = [[[bundle principalClass] alloc] initWithManager:self];
    procPanel = [[Processes alloc] initWithManager:procManager];
  }

  [procPanel show];
}

- (void)showConsole:(id)sender
{
  if (console == nil) {
    console = [[Console alloc] init];
  }
  [console activate];
}

- (void)showLauncher:(id)sender
{
  if (launcher == nil) {
    launcher = [[Launcher alloc] init];
  }
  [launcher activate];
}

// Dock
- (void)setDockVisibility:(id)sender
{
  WScreen *scr = wDefaultScreen();

  if ([[sender title] isEqualToString:_(@"Hide")]) {
    wDockHideIcons(scr->dock);
    wScreenUpdateUsableArea(scr);
    if (!scr->dock->mapped) {
      [sender setTitle:_(@"Show")];
    }
  } else {
    wDockShowIcons(scr->dock);
    [recycler updateIconImage];
    wScreenUpdateUsableArea(scr);
    if (scr->dock->mapped) {
      [sender setTitle:_(@"Hide")];
    }
  }
}
- (void)setDockCollapse:(id)sender
{
  WScreen *scr = wDefaultScreen();

  if ([[sender title] isEqualToString:_(@"Collapse")]) {
    wDockCollapse(scr->dock);
    if (scr->dock->collapsed) {
      [sender setTitle:_(@"Uncollapse")];
    }
  } else {
    wDockUncollapse(scr->dock);
    [recycler updateIconImage];
    if (!scr->dock->collapsed) {
      [sender setTitle:_(@"Collapse")];
    }
  }
}

// Icon Yard
- (void)setIconYardVisibility:(id)sender
{
  WScreen *scr = wDefaultScreen();

  if ([[sender title] isEqualToString:_(@"Hide")]) {
    wIconYardHideIcons(scr);
    // wScreenUpdateUsableArea(scr);
    // if (!scr->dock->mapped)
    [sender setTitle:_(@"Show")];
  } else {
    wIconYardShowIcons(scr);
    // wScreenUpdateUsableArea(scr);
    // if (scr->dock->mapped)
    [sender setTitle:_(@"Hide")];
  }
}

//--- Validation
// FileViewer-related validation processed in FileViewer.m
- (BOOL)validateMenuItem:(id<NSMenuItem>)menuItem
{
  NSString *menuTitle = [[menuItem menu] title];
  FileViewer *fileViewer;

  if (_isQuitting != NO)
    return NO;

  fileViewer = [self fileViewerForWindow:[NSApp keyWindow]];

  if ([menuTitle isEqualToString:_(@"File")]) {
    if ([[menuItem title] isEqualToString:_(@"Empty Recycler")]) {
      if (!recycler || [recycler itemsCount] == 0) {
        return NO;
      }
    }
  } else if ([menuTitle isEqualToString:_(@"Dock")]) {
    if ([[menuItem title] isEqualToString:_(@"Collapse")] ||
        [[menuItem title] isEqualToString:_(@"Uncollapse")]) {
      if (wDefaultScreen()->dock->collapsed) {
        [menuItem setTitle:_(@"Uncollapse")];
      } else {
        [menuItem setTitle:_(@"Collapse")];
      }
      if (!wDefaultScreen()->dock->mapped) {
        return NO;
      }
    }
    if ([[menuItem title] isEqualToString:_(@"Hide")] || [[menuItem title] isEqualToString:_(@"Show")]) {
      if (wDefaultScreen()->dock->mapped) {
        [menuItem setTitle:_(@"Hide")];
      } else {
        [menuItem setTitle:_(@"Show")];
      }
    }
  } else if ([menuTitle isEqualToString:_(@"Icon Yard")]) {
    if ([[menuItem title] isEqualToString:_(@"Hide")] && !wDefaultScreen()->flags.icon_yard_mapped) {
      [menuItem setTitle:_(@"Show")];
    }
  } else if ([menuTitle isEqualToString:_(@"Disk")]) {
    if ([[menuItem title] isEqualToString:_(@"Check for Disks")] && !mediaAdaptor)
      return NO;
  } else if ([menuTitle isEqualToString:_(@"View")]) {
    if ([[menuItem representedObject] isEqual:[[[fileViewer viewer] class] viewerType]]) {
      return NO;
    }
  } else if ([menuTitle isEqualToString:_(@"Inspector")]) {
    if (!fileViewer) {
      if ([[menuItem title] isEqualToString:_(@"Attributes")])
        return NO;
      if ([[menuItem title] isEqualToString:_(@"Contents")])
        return NO;
      if ([[menuItem title] isEqualToString:_(@"Tools")])
        return NO;
      if ([[menuItem title] isEqualToString:_(@"Permissions")])
        return NO;
    }
  }

  return YES;
}

//============================================================================
#pragma mark - OSEMediaManager events
// alert panels, Processes-Background updates
//============================================================================
- (void)diskDidAdd:(NSNotification *)notif
{
  // Placeholder for actions to show devices
}

- (void)diskDidEject:(NSNotification *)notif
{
  // Placeholder for actions to hide devices
}

- (void)mediaOperationDidStart:(NSNotification *)notif
{
  NSDictionary *info = [notif userInfo];

  if ([[info objectForKey:@"Success"] isEqualToString:@"false"]) {
    [NSApp activateIgnoringOtherApps:YES];
    NXTRunAlertPanel([info objectForKey:@"Title"], [info objectForKey:@"Message"], nil, nil, nil);
  } else {
    Mounter *bgop = [[Mounter alloc] initWithInfo:info];
    NSString *operationKey = [NSString stringWithFormat:@"%@-%@", info[@"Operation"], info[@"ID"]];

    [mediaOperations setObject:bgop forKey:operationKey];
    [bgop release];

    NSDebugLLog(@"Controller", @"[Contoller media-start] <%@> %@ [%@]", [info objectForKey:@"Title"],
          [info objectForKey:@"Message"], [bgop source]);
  }
}

- (void)mediaOperationDidEnd:(NSNotification *)notif
{
  NSDictionary *info = [notif userInfo];
  NSString *source = [info objectForKey:@"UNIXDevice"];
  NSString *operation = info[@"Operation"];
  NSString *operationKey = [NSString stringWithFormat:@"%@-%@", operation, info[@"ID"]];
  Mounter *bgop = [mediaOperations objectForKey:operationKey];

  NSLog(@"[Controller] media operation completed successfuly. INFO: %@", info);
  if (bgop) {
    if ([[info objectForKey:@"Success"] isEqualToString:@"false"]) {
      [bgop destroyOperation:info];
    } else {
      if (_isQuitting) {
        [bgop destroyOperation:info];
      } else {
        [bgop finishOperation:info];
      }
    }
    [mediaOperations removeObjectForKey:operationKey];
  } else {
    [NSApp activateIgnoringOtherApps:YES];
    NXTRunAlertPanel([info objectForKey:@"Title"], [info objectForKey:@"Message"], nil, nil, nil);
  }

  NSDebugLLog(@"Controller", @"[Contoller media-end] <%@> %@ [%@]", [info objectForKey:@"Title"],
        [info objectForKey:@"Message"], source);
}

//============================================================================
// OSEScreen events
//============================================================================
- (void)lidDidChange:(NSNotification *)aNotif
{
  OSEDisplay *builtinDisplay = nil;
  OSEScreen *screen = [[OSEScreen sharedScreen] retain];

  for (OSEDisplay *d in [screen connectedDisplays]) {
    if ([d isBuiltin]) {
      builtinDisplay = d;
      break;
    }
  }

  if (builtinDisplay) {
    if (![systemPower isLidClosed] && ![builtinDisplay isActive]) {
      NSDebugLLog(@"Controller", @"Workspace: activating display %@", [builtinDisplay outputName]);
      [screen activateDisplay:builtinDisplay];
    } else if ([systemPower isLidClosed] && [builtinDisplay isActive]) {
      NSDebugLLog(@"Controller", @"Workspace: DEactivating display %@", [builtinDisplay outputName]);
      [screen deactivateDisplay:builtinDisplay];
    }
  }
  [screen release];
}

//============================================================================
// WM events
//============================================================================
- (void)showWMAlert:(NSMutableDictionary *)alertInfo
{
  NSInteger result;

  // NSDebugLLog(@"Controller", @"WMShowAlertPanel thread: %@ (main: %@) mode: %@",
  //             [NSThread currentThread], [NSThread mainThread],
  //             [[NSRunLoop currentRunLoop] currentMode]);

  result = NXTRunAlertPanel([alertInfo objectForKey:@"Title"], [alertInfo objectForKey:@"Message"],
                            [alertInfo objectForKey:@"DefaultButton"],
                            [alertInfo objectForKey:@"AlternateButton"],
                            [alertInfo objectForKey:@"OtherButton"]);
  [alertInfo setObject:[NSNumber numberWithInt:result] forKey:@"Result"];
}

//============================================================================
// Sounds
//============================================================================
// static NSTimer  *soundTimer = nil;
- (void)ringBell
{
  if (bellSound == nil) {
    OSEDefaults *defs = [OSEDefaults globalUserDefaults];
    NSString *bellPath = [defs objectForKey:@"NXSystemBeep"];
    if (bellPath == nil || [[NSFileManager defaultManager] fileExistsAtPath:bellPath] == NO) {
      bellPath = @"/usr/NextSpace/Sounds/Bonk.snd";
    }
    bellSound = [[NXTSound alloc] initWithContentsOfFile:bellPath
                                             byReference:YES
                                              streamType:SNDEventType];
  }

  [bellSound play];
}

@end
