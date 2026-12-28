/* -*- mode: objc -*- */
//
// Project: Preferences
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

#import <SystemKit/OSEDefaults.h>
#import <SystemKit/OSEKeyboard.h>
#import <SystemKit/OSEMouse.h>
#import <SystemKit/OSEScreen.h>
#import <DesktopKit/NXTAlert.h>
#import <DesktopKit/NXTClockView.h>

#import "AppController.h"

@implementation AppController

- (id)init
{
  if (!(self = [super init])) {
    return nil;
  }

  prefsController = nil;
  return self;
}

- (void)awakeFromNib
{
  NSDictionary *cvDisplayRects;

  if (clockView)
    return;

  cvDisplayRects = @{@"DayOfWeek":NSStringFromRect(NSMakeRect(14, 33, 33, 6)),
                     @"Day":NSStringFromRect(NSMakeRect(14, 15, 33, 17)),
                     @"Month":NSStringFromRect(NSMakeRect(14,  9, 31, 6)),
                     @"Time":NSStringFromRect(NSMakeRect( 5, 46, 53, 11))};

  clockView = [[NXTClockView alloc]
                initWithFrame:NSMakeRect(0, 0, 64, 64)
                         tile:[NSImage imageNamed:@"ClockViewTile"]
                 displayRects:cvDisplayRects];
  [clockView setYearVisible:NO];
  [clockView setCalendarDate:[NSCalendarDate calendarDate]];
  [clockView setAlive:YES];
  [clockView setTarget:self];
  [clockView setDoubleAction:@selector(showPreferencesWindow)];
  [[NSApp iconWindow] setContentView:clockView];
  [clockView release];
}

- (void)applicationWillFinishLaunching:(NSNotification *)notify {}

- (void)applicationDidFinishLaunching:(NSNotification *)aNotif
{
  // Here will be applied various preferences to desktop/system:
  // keyboard, mouse, sound, power management.
  // Display preferences are applied in Workspace Manager because displays must
  // be configured before start of window management task.

  // Apply preferences only if we're autolaunched.
  // NSApplication removed arguments (-NXAutoLaunch YES) to omit flickering.
  // We've just finished launching and not active == we've autolaunched
  if ([NSApp isActive] == NO) {
    OSEDefaults *defs = [OSEDefaults globalUserDefaults];

    // NSLog(@"Configuring Keyboard...");
    [OSEKeyboard configureWithDefaults:defs];

    // NSLog(@"Configuring Mouse...");
    // NEXTSPACE-J: read the saved values first: -[OSEMouse init] writes
    // the X server's current ones (2 and 4 after login) over them
    {
      NSInteger accel = [defs integerForKey:OSEMouseAcceleration];
      NSInteger thresh = [defs integerForKey:OSEMouseThreshold];
      OSEMouse *mouse;

      if (accel < 1)
        accel = 2;
      if (thresh < 1)
        thresh = 4;
      mouse = [OSEMouse new];
      [mouse setAcceleration:accel threshold:thresh];
      [mouse release];
      // and keep them (the -init above wrote the old ones)
      [defs setInteger:accel forKey:OSEMouseAcceleration];
      [defs setInteger:thresh forKey:OSEMouseThreshold];
      [defs synchronize];
    }

    // NSLog(@"Configuring Desktop background...");
    OSEScreen *screen = [OSEScreen new];
    CGFloat red, green, blue;
    if ([screen savedBackgroundColorRed:&red green:&green blue:&blue] == YES) {
      [screen setBackgroundColorRed:red green:green blue:blue];
    }
    [screen release];
  } else {
    [self showPreferencesWindow];
  }
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender
{
  return YES;
}

- (void)applicationWillTerminate:(NSNotification *)aNotif
{
  [[OSEDefaults globalUserDefaults] synchronize];
  [prefsController release];
  [clockView removeFromSuperviewWithoutNeedingDisplay];
}

- (void)applicationDidBecomeActive:(NSNotification*)aNotification
{
  [self showPreferencesWindow];
}

// NEXTSPACE-J: "Network.preferences" (gopen -a Preferences Network.preferences,
// the network tray icon) shows that module
- (BOOL)application:(NSApplication *)application openFile:(NSString *)fileName
{
  NSString *name = [[fileName lastPathComponent] stringByDeletingPathExtension];

  if ([[fileName lastPathComponent] isEqualToString:@"Security.notice"]) {
    [self performSelector:@selector(showSecurityNotice) withObject:nil afterDelay:0];
    return YES;
  }
  [self showPreferencesWindow];
  if ([[fileName pathExtension] isEqualToString:@"preferences"])
    return [prefsController showModuleNamed:name];
  return YES;
}

// NEXTSPACE-J: "gopen -a Preferences Security.notice", from the first login on
// a new system (nextspace-autostart): where the security programs are set up
- (void)showSecurityNotice
{
  [NSApp activateIgnoringOtherApps:YES];
  if (NXTRunAlertPanel(
          _(@"Set up security"),
          _(@"Set up WhiteGate, Inspectan and ClamAV in the Security panel of "
            @"Preferences.\n\nFor now, connections from outside are stopped, and the virus "
            @"scanner is off."),
          _(@"Open Security"), _(@"Later"), nil) == NSAlertDefaultReturn) {
    [self showPreferencesWindow];
    [prefsController showModuleNamed:@"Security"];
  }
}

- (void)showPreferencesWindow
{
  if (prefsController == nil) {
    if ([NSBundle loadNibNamed:@"PrefsWindow" owner:self] == NO) {
      NSLog(@"Error loading NIB PrefsWindow");
      return;
    }
  }

  [NSApp activateIgnoringOtherApps:YES];
  [[prefsController window] makeKeyAndOrderFront:self];
}

- (void)showInfoPanel:(id)sender
{
  if (!infoPanel) {
    if (![NSBundle loadNibNamed:@"InfoPanel" owner:self]) {
      NSLog (@"Failed to load InfoPanel.nib");
      return;
    }
   [infoPanel center];
  }
 [infoPanel makeKeyAndOrderFront:nil];
}

@end
