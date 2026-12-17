/* 
   Project: SystemManager

   Author: Ondrej Florian

   Created: 2024-01-19 23:40:24 +0100 by oflorian
   
   Application Controller
*/

#import "AppController.h"
#import "STScriptingSupport.h"

@implementation AppController

+ (void) initialize {
  NSMutableDictionary *defaults = [NSMutableDictionary dictionary];

  [[NSUserDefaults standardUserDefaults] registerDefaults: defaults];
  [[NSUserDefaults standardUserDefaults] synchronize];
}

- (id) init {
  if ((self = [super init])) {
    systemWindow = [[SystemWindow alloc] init];
    consoleController = [[ConsoleController alloc] init];
  }
  return self;
}

- (void) dealloc {
  RELEASE(systemWindow);
  [super dealloc];
}

- (void) awakeFromNib {
}

// Remove the menu items that do nothing on NEXTSPACE: the user session
// startup panel (the only window opened directly from the menu) edits
// ~/.gsderc and ~/Library/Startup, which are read only by gs-desktop,
// "/etc as root" opens an admin:// URL (GNOME gvfs) and Preferences is empty.
- (void) removeUnusedMenuItems:(NSMenu*) menu {
  NSInteger i;

  for (i = [menu numberOfItems] - 1; i >= 0; i--) {
    NSMenuItem* item = (NSMenuItem*)[menu itemAtIndex:i];
    SEL action = [item action];

    if ([item hasSubmenu]) {
      [self removeUnusedMenuItems:[item submenu]];
      if ([[item submenu] numberOfItems] == 0) {
        [menu removeItemAtIndex:i];
      }
    }
    else if (sel_isEqual(action, @selector(editStartup:)) ||
             (sel_isEqual(action, @selector(makeKeyAndOrderFront:)) &&
              [[item target] isKindOfClass:[NSWindow class]]) ||
             sel_isEqual(action, @selector(showPrefPanel:)) ||
             (sel_isEqual(action, @selector(openDirectory:)) && [item tag] == 2)) {
      [menu removeItemAtIndex:i];
    }
  }
}

- (void) applicationDidFinishLaunching:(NSNotification*)aNotif {
  if([NSApp isScriptingSupported]) {
    [NSApp initializeApplicationScripting];
  }
  else {
    [NSApp removeScriptsMenuItemIfUnsupported];
  }
  [self removeUnusedMenuItems:[NSApp mainMenu]];
}

- (BOOL) applicationShouldTerminate:(id)sender {
  return YES;
}

- (void) applicationWillTerminate:(NSNotification*)aNotif {
}

- (BOOL) application:(NSApplication*)application
	    openFile:(NSString*)fileName {
  return NO;
}

- (void) editStartup: (id)sender {
  NSFileManager* fm = [NSFileManager defaultManager];
  NSWorkspace* ws = [NSWorkspace sharedWorkspace];

  if ([sender tag] == 1) {
    NSString* gsde_file = [@"~/.gsderc" stringByExpandingTildeInPath];

    if (![fm fileExistsAtPath:gsde_file]) {
      [@"# exec before UI\n" writeToFile:gsde_file atomically:NO];
    }
    [ws openFile:gsde_file withApplication:@"TextEdit"];
  }
  else if ([sender tag] == 2) {
    BOOL isdir = NO;
    NSString* start_dir = [@"~/Library/Startup" stringByExpandingTildeInPath];

    if (![fm fileExistsAtPath:start_dir isDirectory:&isdir]) {
      [fm createDirectoryAtPath:start_dir attributes:nil]; 
    }
    [ws selectFile:@"." inFileViewerRootedAtPath:start_dir];
  }
}

- (void) openDirectory:(id)sender {
  NSWorkspace* ws = [NSWorkspace sharedWorkspace];
 
  if ([sender tag] == 1) {
    NSString* dir = [[[NSBundle mainBundle] resourcePath] 
	    stringByAppendingPathComponent:@"Tasks"];

    [ws selectFile:@"." inFileViewerRootedAtPath:dir];
  }
  else if ([sender tag] == 2) {
    NSURL* url = [NSURL URLWithString:@"admin:///etc"];
    [ws openURL:url];
  }
}

- (void) control:(id)sender {
  NSWindow* panel = [consoleController  panel];
  NSString* exec = [[[[NSBundle mainBundle] resourcePath] 
    stringByAppendingPathComponent:@"commands"]
    stringByAppendingPathComponent:@"system_control"];

  NSString* type = nil;
  NSString* title = nil;
  NSString* message = nil;
  if ([sender tag] == 1) {
    type = @"shutdown";
    title = _(@"Power Off");
    message = _(@"Do you really want to power off the computer?");
  }
  if ([sender tag] == 2) {
    type = @"sleep";
    title = _(@"Sleep");
    message = _(@"Do you really want to put the computer to sleep?");
  }
  if ([sender tag] == 3) {
    type = @"emergency";
    title = _(@"Emergency Mode");
    message = _(@"Do you really want to switch the system to emergency (rescue) mode? "
                @"All applications are stopped and only a text console remains. "
                @"The administrator password is required.");
  }
  if ([sender tag] == 4) {
    type = @"reboot";
    title = _(@"Restart");
    message = _(@"Do you really want to restart the computer?");
  }

  // Ask before doing anything: the buttons act without any other warning.
  if (type && NSRunAlertPanel(title, @"%@", title, _(@"Cancel"), nil, message)
      != NSAlertDefaultReturn) {
    type = nil;
  }

  if (type) {
    [self executeConsoleCommand:exec withArguments:[NSArray arrayWithObject:type]];
    [panel makeKeyAndOrderFront:self];
    [panel center];
  }
}

- (void) showSystemProcesses:(id)sender {
  [systemWindow showWindow];
  [systemWindow refresh:sender];
}

- (void) showSystemControl:(id)sender {
  [controlPanel center];
  [controlPanel makeKeyAndOrderFront:sender];
}

- (NSWindow*) executeConsoleCommand:(NSString*) exec withArguments:args{
  NSWindow* panel = [consoleController  panel];

  [consoleController execCommand:exec withArguments:args];
  [panel makeKeyAndOrderFront:self];
  [panel center];

  return panel;
}

- (void) showPrefPanel:(id)sender {
}

@end
