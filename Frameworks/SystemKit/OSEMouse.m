/* -*- mode: objc -*- */
//
// Project: NEXTSPACE - SystemKit framework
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

#import "OSEDefaults.h"
#import "OSEMouse.h"

#import <X11/Xlib.h>
#import <X11/Xcursor/Xcursor.h>

NSString *OSEMouseAcceleration = @"MouseAcceleration";
NSString *OSEMouseThreshold = @"MouseThreshold";
NSString *OSEMouseDoubleClickTime = @"MouseDoubleClickTime";
NSString *OSEMouseWheelScroll = @"MouseWheelScroll";
NSString *OSEMouseWheelControlScroll = @"MouseWheelControlScroll";
NSString *OSEMouseMenuButtonEnabled = @"MenuButtonEnabled";
NSString *OSEMouseMenuButtonHand = @"MenuButtonHand";
NSString *OSEMouseCursorTheme = @"MouseCursorTheme";

@implementation OSEMouse

- (id)init
{
  NSString *wmdFormat;
  
  self = [super init];
  
  gsDefaults = [NSUserDefaults standardUserDefaults];
  nxDefaults = [OSEDefaults globalUserDefaults];
  
  wmdFormat = @"%@/Library/Preferences/.WindowMaker/WindowMaker";
  wmDefaultsPath = [[NSString alloc] initWithFormat:wmdFormat,
                                     NSHomeDirectory()];
  wmDefaults = [[NSMutableDictionary alloc]
                 initWithContentsOfFile:wmDefaultsPath];
  
  acceleration = [self acceleration];
  threshold = [self accelerationThreshold];
  doubleClickTime = [self doubleClickTime];
  wheelScrollLines = [self wheelScrollLines];
  wheelControlScrollLines = [self wheelControlScrollLines];
  isMenuButtonEnabled = [self isMenuButtonEnabled];
  menuButtonEvent = [self menuButton];

  // NEXTSPACE-J: nothing is written here.  It saved the values just read
  // (the X server's acceleration and threshold among them) at every
  // [OSEMouse new] -- Workspace, alert panels, Preferences at login --
  // over the saved settings before they could be applied.

  return self;
}

- (void)dealloc
{
  [wmDefaultsPath release];
  [wmDefaults release];
  [super dealloc];
}

// Acceleration
- (NSInteger)acceleration
{
  Display    *dpy;
  int        accel_numerator, accel_denominator, accel_threshold;
  NSInteger  accel;

  dpy = XOpenDisplay(NULL);
  if (dpy == NULL) // NEXTSPACE-J: no X server: the X defaults
    return 2;
  XGetPointerControl(dpy, &accel_numerator, &accel_denominator,
                     &accel_threshold);
  XCloseDisplay(dpy);

  accel = accel_numerator/accel_denominator;

  return accel;
}
- (NSInteger)accelerationThreshold
{
  Display    *dpy;
  int        accel_numerator, accel_denominator, accel_threshold;
  OSEDefaults *defs = [OSEDefaults globalUserDefaults];

  dpy = XOpenDisplay(NULL);
  if (dpy == NULL) // NEXTSPACE-J: no X server: the X default
    return 4;
  XGetPointerControl(dpy, &accel_numerator, &accel_denominator,
                     &accel_threshold);
  XCloseDisplay(dpy);

  return accel_threshold;
}
- (void)setAcceleration:(NSInteger)speed threshold:(NSInteger)pixels
{
  Display    *dpy = XOpenDisplay(NULL);
  BOOL       changeAcceleration = (speed > 0) ? YES : NO;
  BOOL       changeTreshold = (pixels > 0) ? YES : NO;
  OSEDefaults *defs = [OSEDefaults globalUserDefaults];

  if (dpy != NULL) { // NEXTSPACE-J: the defaults are saved without X too
    XChangePointerControl(dpy, changeAcceleration, changeTreshold,
                          speed, 1, pixels);
    XCloseDisplay(dpy);
  }

  // NEXTSPACE-J: save only what was changed (0 = keep: 0 was saved for it,
  // and GSMouseMoveThreshold became 0), and keep the instance up to date
  // (-saveToDefaults wrote the old values back)
  if (changeAcceleration) {
    acceleration = speed;
    [defs setInteger:speed forKey:OSEMouseAcceleration];
  }
  if (changeTreshold) {
    threshold = pixels;
    [defs setInteger:pixels forKey:OSEMouseThreshold];
  }
  [defs synchronize];
  if (changeTreshold && pixels != [gsDefaults integerForKey:@"GSMouseMoveThreshold"]) {
    [self _setGSDefaultsObject:[NSNumber numberWithInteger:pixels]
                        forKey:@"GSMouseMoveThreshold"];
    [[NSDistributedNotificationCenter defaultCenter]
        postNotificationName:@"GSMouseOptionsDidChangeNotification"
                      object:nil];
  }
}

// Double click
- (NSInteger)doubleClickTime
{
  NSInteger time;

  time = [gsDefaults integerForKey:@"GSDoubleClickTime"];
  if (time == 0)
    {
      time = [nxDefaults integerForKey:OSEMouseDoubleClickTime];
      if (time ==0 || time == -1)
        time = 300;
    }

  return time;
}
- (void)setDoubleClickTime:(NSUInteger)miliseconds
{
  doubleClickTime = miliseconds;
}

// Scroll wheel
- (NSInteger)wheelScrollLines
{
  NSInteger  lines;
  
  lines = [gsDefaults integerForKey:@"GSMouseScrollMultiplier"];
  if (lines == 0)
    {
      lines = [nxDefaults integerForKey:OSEMouseWheelScroll];
      if (lines == 0 || lines == -1)
        lines = 3;
    }
  
  return lines;
}
- (void)setWheelScrollLines:(NSInteger)lines
{
  wheelScrollLines = lines;
}
- (NSInteger)wheelControlScrollLines
{
  NSInteger  lines;
  
  lines = [nxDefaults integerForKey:OSEMouseWheelControlScroll];
  if (lines == 0 || lines == -1)
    lines = 1;
  
  return lines;
}
- (void)setWheelControlScrollLines:(NSInteger)lines
{
  wheelControlScrollLines = lines;
}

// Menu button
- (BOOL)isMenuButtonEnabled
{
  BOOL     enabled = YES;
  NSString *s;

  s = [gsDefaults objectForKey:@"GSMenuButtonEnabled"];
  if (s != nil)
    {
      enabled = [s isEqualToString:@"YES"];
    }
  else
    {
      s = [nxDefaults objectForKey:OSEMouseMenuButtonEnabled];
      if (s != nil)
        enabled = [s isEqualToString:@"YES"];
    }
 
  return enabled;
}
- (NSUInteger)menuButton
{
  NSInteger event;
  
  // NEXTSPACE-J: GSMenuButtonEvent (it read GSMouseScrollMultiplier, the
  // wheel's lines, and MouseWheelScroll), else MenuButtonHand; the right
  // button if neither is a mouse down event
  event = [gsDefaults integerForKey:@"GSMenuButtonEvent"];
  // (NSLeftMouseDown = 1, NSRightMouseDown = 3: AppKit isn't imported)
  if (event != 1 && event != 3)
    {
      event = [nxDefaults integerForKey:OSEMouseMenuButtonHand];
      if (event != 1 && event != 3)
        event = 3;
    }

  return event;
}
- (void)setMenuButtonEnabled:(BOOL)enabled
                  menuButton:(NSUInteger)eventType
{
  isMenuButtonEnabled = enabled;
  menuButtonEvent = eventType;
}

- (NSPoint)locationOnScreen
{
  Display	*dpy;
  Window	root_window, rwindow, cwindow;
  int		root_x, root_y, win_x, win_y;
  unsigned int	mask;
    
  dpy = XOpenDisplay(NULL);
  if (dpy == NULL) // NEXTSPACE-J
    return NSZeroPoint;

  root_window = RootWindow(dpy, DefaultScreen(dpy));
  XQueryPointer(dpy, root_window, &rwindow, &cwindow,
                &root_x, &root_y, &win_x, &win_y, &mask);
  
  XCloseDisplay(dpy);

  return NSMakePoint((CGFloat)root_x, (CGFloat)root_y);
}

// TODO
- (NSArray *)availableCursorThemes
{
  // NSArray 		*themePaths;
  // NSFileManager		*fm = [NSFileManager defaultManager];
  // NSEnumerator		*e;
  // NSMutableArray	*themes;

  // themePaths = [NSArray arrayWithObjects:@"/usr/share/icons", @"~/.icons"];

  return [NSArray arrayWithObjects:@"default", @"Adwaita", @"Bluecurve",
                  @"Bluecurve-inverse", @"LBluecurve", @"LBluecurve-inverse",
                  nil];
}

// TODO
- (NSString *)cursorTheme
{
  Display 	*dpy = XOpenDisplay(NULL);
  NSString	*themeName = nil;
  
  // XcursorSetTheme(dpy, "Blecurve");
  // NEXTSPACE-J: no display or no Xcursor.theme gives NULL
  if (dpy != NULL) {
    const char *theme = XcursorGetTheme(dpy);
    if (theme != NULL)
      themeName = [NSString stringWithUTF8String:theme];
    XCloseDisplay(dpy);
  }

  return themeName;
}


- (void)_setGSDefaultsObject:(id)object forKey:(NSString *)key
{
  NSMutableDictionary *globalDomain;
  
  globalDomain = [[gsDefaults persistentDomainForName:NSGlobalDomain]
                   mutableCopy];
  
  [globalDomain setObject:object forKey:key];
  [gsDefaults setPersistentDomain:globalDomain forName:NSGlobalDomain];
  [gsDefaults synchronize];
  
  [globalDomain release];
}

- (void)saveToDefaults
{
  BOOL sendNotification = NO;
  
  // NEXTSPACE-J: the acceleration and the threshold are saved by
  // -setAcceleration:threshold: when they change (here they were written
  // back from what -init read)

  if (doubleClickTime != [gsDefaults integerForKey:@"GSDoubleClickTime"])
    {
      [self _setGSDefaultsObject:[NSNumber numberWithInteger:doubleClickTime]
                          forKey:@"GSDoubleClickTime"];
      sendNotification = YES;
    }
  if (doubleClickTime !=
      [[wmDefaults objectForKey:@"DoubleClickTime"] integerValue])
    {
      [wmDefaults setObject:[NSString stringWithFormat:@"%li",doubleClickTime]
                     forKey:@"DoubleClickTime"];
      [wmDefaults writeToFile:wmDefaultsPath atomically:YES];
    }
  if (doubleClickTime != [nxDefaults integerForKey:OSEMouseDoubleClickTime])
    {
      [nxDefaults setInteger:doubleClickTime forKey:OSEMouseDoubleClickTime];
    }

  // Mouse Wheel Scrolls
  if (wheelScrollLines != [gsDefaults integerForKey:@"GSMouseScrollMultiplier"])
    {
      [self _setGSDefaultsObject:[NSNumber numberWithInteger:wheelScrollLines]
                          forKey:@"GSMouseScrollMultiplier"];
      sendNotification = YES;
    }
  if (wheelScrollLines != [nxDefaults integerForKey:OSEMouseWheelScroll])
    {
      [nxDefaults setInteger:wheelScrollLines forKey:OSEMouseWheelScroll];
    }
  if (wheelControlScrollLines != [nxDefaults integerForKey:OSEMouseWheelControlScroll])
    {
      [nxDefaults setInteger:wheelControlScrollLines forKey:OSEMouseWheelControlScroll];
    }

  // Menu Button
  NSString *s = isMenuButtonEnabled ? @"YES" : @"NO";
  if (![[gsDefaults objectForKey:@"GSMenuButtonEnabled"] isEqualToString:s])
    {
      [self _setGSDefaultsObject:s forKey:@"GSMenuButtonEnabled"];
      sendNotification = YES;
    }
  if (menuButtonEvent != [gsDefaults integerForKey:@"GSMenuButtonEvent"])
    {
      [self _setGSDefaultsObject:[NSNumber numberWithInteger:menuButtonEvent]
                          forKey:@"GSMenuButtonEvent"];
      sendNotification = YES;
    }
  s = isMenuButtonEnabled ? @"NO" : @"YES";
  if (![[wmDefaults objectForKey:@"DisableWSMouseActions"] isEqualToString:s])
    {
      [wmDefaults setObject:s forKey:@"DisableWSMouseActions"];
      [wmDefaults writeToFile:wmDefaultsPath atomically:YES];
    }
  if (menuButtonEvent != [nxDefaults integerForKey:OSEMouseMenuButtonHand])
    {
      [nxDefaults setInteger:menuButtonEvent forKey:OSEMouseMenuButtonHand];
    }
  if (isMenuButtonEnabled != [nxDefaults boolForKey:OSEMouseMenuButtonEnabled])
    {
      [nxDefaults setBool:isMenuButtonEnabled forKey:OSEMouseMenuButtonEnabled];
    }

  // Notify GNUstep backend about mouse preferences change
  if (sendNotification == YES)
    {
      [[NSDistributedNotificationCenter defaultCenter]
               postNotificationName:@"GSMouseOptionsDidChangeNotification"
                             object:nil];
    }
}

@end
