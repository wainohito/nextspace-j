/* -*- mode: objc -*- */
//
// Project: NEXTSPACE - Login application
//
// Copyright (C) 2014-2019 Sergii Stoian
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

#include <dirent.h>
#include <unistd.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <dispatch/dispatch.h>

#include <X11/Xlib.h>
#include <X11/cursorfont.h>
#include <X11/Xcursor/Xcursor.h>
#include <X11/extensions/Xrandr.h>

#import <AppKit/NSApplication.h>
#import <SystemKit/OSEDefaults.h>
#import <SystemKit/OSEScreen.h>
#import <SystemKit/OSEDisplay.h>
#import <SystemKit/OSEPower.h>

#import "Controller.h"

static NSTask *xorgTask = nil;
static OSEDefaults *loginDefaults = nil;

//-----------------------------------------------------------------------------
// --- Plymouth
//-----------------------------------------------------------------------------
BOOL isPlymouthRunning()
{
  int res = system("/usr/bin/plymouth --ping");

  return (res == 0) ? YES : NO;
}

void plymouthDeactivate()
{
  if (isPlymouthRunning() == YES) {
    system("/usr/bin/plymouth deactivate");
  }
}

void plymouthQuit(BOOL withTransition)
{
  if (isPlymouthRunning() == NO)
    return;

  if (withTransition)
    system("/usr/bin/plymouth quit --retain-splash");
  else
    system("/usr/bin/plymouth quit");
}

// NEXTSPACE-J: not with the boot screen (nextspace-j-bootsplash: "bootsplash"
// on the kernel command line draws "Shutting down...") nor with plymouth
// turned off (plymouth.enable=0): plymouthd started here then wrote the
// shutdown's messages over the screen, in text.
static BOOL plymouthWanted(void)
{
  char line[4096] = "";
  FILE *f = fopen("/proc/cmdline", "r");

  if (f) {
    if (!fgets(line, sizeof line, f)) {
      line[0] = 0;
    }
    fclose(f);
  }
  for (char *w = strtok(line, " \n"); w; w = strtok(NULL, " \n")) {
    if (strcmp(w, "bootsplash") == 0 || strcmp(w, "plymouth.enable=0") == 0) {
      return NO;
    }
  }
  return YES;
}

void plymouthStart(int mode)
{
  if (plymouthWanted() == NO) {
    return;
  }
  system("/usr/sbin/plymouthd");
  if (isPlymouthRunning() == YES) {
    system("/usr/bin/plymouth show-splash");
    system("/usr/bin/plymouth change-mode --shutdown");
  }
}

//-----------------------------------------------------------------------------
// --- X11 ---
//-----------------------------------------------------------------------------
int startWindowServer()
{
  NSMutableArray *serverArgs;
  NSString *server;
  Display *xDisplay;
  Window xRootWindow;

  setenv("DISPLAY", ":0.0", 0);
  setenv("HOME", "/root", 1);
  setenv("USER", "root", 0);

  if ((xDisplay = XOpenDisplay(NULL)) == NULL) {
    serverArgs = [[loginDefaults objectForKey:@"WindowServerCommand"] mutableCopy];
    server = [serverArgs objectAtIndex:0];
    [serverArgs removeObjectAtIndex:0];

    // Launch Xorg
    xorgTask = [[NSTask alloc] init];
    [xorgTask setLaunchPath:server];
    [xorgTask setArguments:serverArgs];
    [xorgTask setCurrentDirectoryPath:@"/"];

    NSLog(@"============> Xorg is coming up <==============");
    @try {
      [xorgTask launch];
    } @catch (NSException *e) {
      NSLog(@"Failed to start Window Server: %@", [e reason]);
      [xorgTask release];
      return 1;
    } @finally {
      [serverArgs release];
    }

    // Wait for X server connection.
    // NEXTSPACE-J: not in a busy loop: on a single core (VAIO P, Atom) it
    // took the CPU from the X server it was waiting for.
    while (xDisplay == NULL) {
      xDisplay = XOpenDisplay(NULL);  // NULL == getenv("DISPLAY")
      if (xDisplay == NULL) {
        if ([xorgTask isRunning] == NO) {
          return 1;
        }
        usleep(20000);
      }
    }

    // X11 Resources
    // NEXTSPACE-J: -nocpp: the file has no preprocessor lines, and cpp
    // (cc1 of gcc, 36 MB) took 0.66 s to start cold, before the login window.
    system("xrdb -nocpp -merge /etc/X11/Xresources.nextspace");
    // Root window and it's background
    xRootWindow = RootWindow(xDisplay, DefaultScreen(xDisplay));

    XSetWindowBackground(xDisplay, xRootWindow, 5460853L);
    XClearWindow(xDisplay, xRootWindow);
    XSync(xDisplay, false);

    NSLog(@"==============> Xorg is ready <================");
    XCloseDisplay(xDisplay);
  }

  return 0;
}

void setupDisplays()
{
  NSLog(@"setupDisplays() - START");
  OSEScreen *screen;
  OSEDisplay *mainDisplay = nil;
  // NSArray *layout;
  Display *xDisplay;
  Window xRootWindow;
  NSArray *displays;

  screen = [OSEScreen new];

  // Get layout with monitors aligned horizontally
  // layout = [screen defaultLayout:YES];
  // [screen applyDisplayLayout:layout];

  displays = [screen activeDisplays];
  for (OSEDisplay *display in displays) {
    if (display.isBuiltin) {
      if ([screen isLidClosed] == NO && [displays count] > 1) {
        [screen setMainDisplay:display];
        mainDisplay = display;
      }
    } else if (mainDisplay == nil) {
      mainDisplay = display;
    }
  }
  // NEXTSPACE-J: a laptop's built-in display alone (no other display) was
  // left out above: the login panel had no main display (and no scale factor)
  if (mainDisplay == nil && [displays count] > 0) {
    mainDisplay = [displays objectAtIndex:0];
  }
  [screen setMainDisplay:mainDisplay];

  // NEXTSPACE-J: the login panel at the scale factor for the main display's
  // resolution (96 dpi is 1.0; 1.25 to 2.0 in quarters), as a new user's
  // session starts (nextspace-autostart). Registered, so a GSScaleFactor
  // in root's defaults wins.
  if (mainDisplay != nil && mainDisplay.physicalSize.width >= 100 &&
      NSWidth(mainDisplay.frame) > 0) {
    CGFloat dpi = NSWidth(mainDisplay.frame) / (mainDisplay.physicalSize.width / 25.4);
    CGFloat scale = floor(dpi / 96 * 4 + 0.5) / 4;
    if (scale > 2.0)
      scale = 2.0;
    if (scale > 1.0) {
      NSLog(@"setupDisplays() - %.0f dpi: scale factor %.2f", dpi, scale);
      [[NSUserDefaults standardUserDefaults]
          registerDefaults:@{@"GSScaleFactor" : [NSNumber numberWithFloat:scale]}];
    }
  }

  xDisplay = XOpenDisplay(NULL);
  xRootWindow = RootWindow(xDisplay, DefaultScreen(xDisplay));
  XWarpPointer(xDisplay, None, xRootWindow, 0, 0, 0, 0, (int)mainDisplay.frame.origin.x + 50,
               (int)mainDisplay.frame.origin.y + 50);
  XCloseDisplay(xDisplay);
  
  [screen release];
  NSLog(@"setupDisplays() - END");
}

//-----------------------------------------------------------------------------
// --- Misc ---
//-----------------------------------------------------------------------------
// Returns PID of running command if `wait` == NO
// Returns exit status of child process if `wait` == YES
int runCommand(NSString *command, BOOL wait)
{
  NSArray *commandArgs;
  const char **argv;
  int argc, pid = 0, child_status;

  commandArgs = [command componentsSeparatedByString:@" "];
  argc = [commandArgs count];
  if (argc == 0) {
    return 1;
  }
  argv = malloc((argc + 1) * sizeof(char *));

  for (int i = 0; i < argc; i++) {
    argv[i] = [[commandArgs objectAtIndex:i] cString];
  }
  argv[argc] = NULL;

  pid = fork();
  switch (pid) {
    case 0:
      execv(argv[0], (char **)argv);
      abort();
      break;
    default:
      free(argv);
      if (wait != NO)
        waitpid(pid, &child_status, 0);
      break;
  }
  return (wait == NO) ? pid : child_status;
}

static void handleSignal(int sig)
{
  fprintf(stderr, "[Login] got signal %i\n", sig);
  [NSApp stop:nil];
}

OSEDefaults *getDefaults(NSString *appPath)
{
  OSEDefaults *systemDefaults;
  id serverCommand;
  NSString *defaultsPath;
  NSDictionary *defaults;
  NSString *bundlePath;

  if (loginDefaults != nil) {
    return loginDefaults;
  }

  systemDefaults = [OSEDefaults systemDefaults];
  serverCommand = [systemDefaults objectForKey:@"WindowServerCommand"];

  // User defaults is not correct
  if (serverCommand == nil || [serverCommand isKindOfClass:[NSArray class]] == NO) {
    bundlePath = [appPath stringByDeletingLastPathComponent];
    defaultsPath = [bundlePath stringByAppendingPathComponent:@"Resources/Login"];
    defaults = [NSDictionary dictionaryWithContentsOfFile:defaultsPath];
    for (NSString *key in [defaults allKeys]) {
      [systemDefaults setObject:[defaults objectForKey:key] forKey:key];
    }
    [systemDefaults synchronize];
  }

  return systemDefaults;
}

// NEXTSPACE-J: whether a process of this name (its comm) runs as this
// user (Login: root).  Those of the people logged in do not count.
BOOL isProgramRunning(const char *name)
{
  DIR *proc = opendir("/proc");
  struct dirent *e;
  BOOL found = NO;

  if (proc == NULL) {
    return NO;
  }
  while (found == NO && (e = readdir(proc)) != NULL) {
    char path[64], comm[64];
    FILE *f;

    if (e->d_name[0] < '1' || e->d_name[0] > '9') {
      continue;
    }
    struct stat st;

    snprintf(path, sizeof(path), "/proc/%s", e->d_name);
    if (stat(path, &st) != 0 || st.st_uid != getuid()) {
      continue;
    }
    snprintf(path, sizeof(path), "/proc/%s/comm", e->d_name);
    if ((f = fopen(path, "r")) == NULL) {
      continue;
    }
    if (fgets(comm, sizeof(comm), f) != NULL) {
      comm[strcspn(comm, "\n")] = '\0';
      found = (strcmp(comm, name) == 0);
    }
    fclose(f);
  }
  closedir(proc);
  return found;
}

NSString *commandForExitCode(int exitCode)
{
  NSString *shutdownHook;
  NSString *exitCommand;

  switch (exitCode) {
    case QuitExitCode:
      NSLog(@"`quit` command: Just finish Login execution.");
      exitCommand = @"";
      break;
    case RebootExitCode:
      exitCommand = [loginDefaults objectForKey:@"RebootCommand"];
      if (exitCommand == nil || [exitCommand isEqualToString:@""]) {
        exitCommand = @"shutdown -r now";
      }
      NSLog(@"Reboot system with command: %@", exitCommand);
      break;
    case ShutdownExitCode:
      // ShutownHook defined only system defaults (root user or app bundle)
      shutdownHook = [loginDefaults objectForKey:@"ShutdownHook"];
      if ([shutdownHook isEqualToString:@""] == NO) {
        runCommand(shutdownHook, YES);
      }

      exitCommand = [loginDefaults objectForKey:@"ShutdownCommand"];
      if (exitCommand == nil || [exitCommand isEqualToString:@""]) {
        exitCommand = @"shutdown -h now";
      }
      NSLog(@"Shutdown system with command: %@", exitCommand);
      break;
    case UpdateExitCode:
      exitCommand = @"yum -y update";
      NSLog(@"TODO: System update will be performed. Show panel with progress.");
      break;
    default:
      NSLog(@"Unknown panel exit code received: %i", panelExitCode);
      exitCommand = @"";
  }

  return exitCommand;
}

//-----------------------------------------------------------------------------
// --- NSApplication
//-----------------------------------------------------------------------------

@interface LoginApplication : NSApplication
@end

@implementation LoginApplication
- (void)_appIconInit
{
  // Do nothing
}
@end

//-----------------------------------------------------------------------------
// --- main()
//-----------------------------------------------------------------------------
int main(int argc, const char **argv)
{
  NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
  NSString *startupHook;
  NSString *exitCommand;
  int gpbs_pid = 0;

  panelExitCode = 0;

  // NEXTSPACE-J: files Login (root) makes are not writable by any group
  // (/usr/NextSpace/Preferences/Login holds commands root executes)
  umask(022);

  // SIGQUIT will be received from systemd on `systemctl stop loginwindow`
  signal(SIGQUIT, handleSignal);

  // Defaults
  loginDefaults = getDefaults([NSString stringWithCString:argv[0]]);

  plymouthDeactivate();
  XInitThreads();
  // Start Window Server
  if (startWindowServer() == 0) {
    // Setup layout and gamma.
    setupDisplays();

    // NEXTSPACE-J: not when one runs already (gpbs.service): the second
    // one loaded its libraries only to find the first and quit, 1 s of a
    // VAIO P (Atom) taken before the login window.
    if (isProgramRunning("gpbs") == NO) {
      gpbs_pid = runCommand(@"/Library/bin/gpbs --daemon", NO);
    }
    // NEXTSPACE-J: keeping the splash is only safe when we started Xorg (it
    // sets the mode and takes over the display). A reused Xorg does not, so
    // a retained splash would stay on the screen.
    plymouthQuit(xorgTask != nil ? YES : NO);

    //--- StartupHook -----------------------------------------------------------
    // StartupHook defined only system defaults (root user or app bundle)
    startupHook = [loginDefaults objectForKey:@"StartupHook"];
    if ([startupHook isEqualToString:@""] == NO) {
      if (runCommand(startupHook, YES) != 0) {
        NSLog(@"Warning: StartupHook run is not successful.");
      }
    }
    //---------------------------------------------------------------------------

    //--- AppKit application ----------------------------------------------------
    // Since there is no window manager running yet, we'll want to
    // do window decorations ourselves
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"GSX11HandlesWindowDecorations"];
    // Start our application without appicon
    [LoginApplication sharedApplication];
    NSApplicationMain(argc, argv);
    //---------------------------------------------------------------------------

    NSLog(@"Application has quit RunLoop");

    // Stop Window Server
    if (xorgTask != nil) {
      NSLog(@"Terminating window server...");
      [xorgTask terminate];
    }

    // Stop Pasteboard Service
    if (gpbs_pid) {
      kill(gpbs_pid, SIGQUIT);
    }

    // Show shutdown Plymouth splash screen
    // NEXTSPACE-J: only when the system is really going down. On `systemctl
    // stop/restart loginwindow` (SIGQUIT, exit code 0) plymouthd was started
    // and kept the display: the next Login reuses the running Xorg, which
    // never sets the mode again, so the screen stayed black.
    if (panelExitCode == ShutdownExitCode || panelExitCode == RebootExitCode) {
      plymouthStart(1);
    }

    // Panel stopped it's execution - check exit code
    exitCommand = commandForExitCode(panelExitCode);
    if (exitCommand && [exitCommand isEqualToString:@""] == NO) {
      runCommand(exitCommand, NO);
    }
  } else {  // Xorg server start failed - cleanup
    NSLog(@"Unable to start Login Panel: no Window Server available.");
    plymouthQuit(YES);
    return 1;
  }

  NSLog(@"Exiting...");

  [pool release];

  return 0;
}
