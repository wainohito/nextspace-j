/* -*- mode: objc -*- */
//
// Project: NEXTSPACE - Login application
//
// Description: Module for Preferences application.
//
// Copyright (C) 2011-2019 Sergii Stoian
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

#include <math.h>
#include <sys/types.h>
#include <grp.h>

#import <Foundation/NSValue.h>
#import <Foundation/NSDistributedNotificationCenter.h>
#import <Foundation/NSFileManager.h>

#import <AppKit/NSPopUpButton.h>
#import <AppKit/NSButton.h>
#import <AppKit/NSTextField.h>
#import <AppKit/NSTextView.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSFontPanel.h>
#import <AppKit/NSNibLoading.h>
#import <AppKit/NSOpenPanel.h>
#import <AppKit/NSImage.h>
#import <AppKit/NSSlider.h>
#import <AppKit/NSApplication.h>
#import <AppKit/NSWorkspace.h>

#import <DesktopKit/NXTAlert.h>
#import <DesktopKit/NXTOpenPanel.h>

#import "Login.h"

#define M_(s) [[NSBundle bundleForClass:[Login class]] localizedStringForKey:(s) value:(s) table:nil]

// NEXTSPACE-J: the screen saver, a setting of each user (the global user
// defaults): Workspace starts InnerSpace with the module after the delay
// without input.
static NSString *SaverDelayKey = @"NXScreenSaverDelay";    // minutes, 0: off
static NSString *SaverModuleKey = @"NXScreenSaverModule";  // InnerSpace module
static const int saverMinutes[] = {0, 1, 2, 3, 5, 10, 15, 20, 30, 45, 60};
#define SAVER_STEPS ((int)(sizeof(saverMinutes) / sizeof(saverMinutes[0])))

@interface Login (Private)
- (BOOL)_hookIsValid:(NSString *)hookPath;
@end
@implementation Login (Private)
- (BOOL)_hookIsValid:(NSString *)hookPath
{
  NSFileManager *fm = [NSFileManager defaultManager];

  if (hookPath == nil) {
    return NO;
  }

  // Empty string is valid. It's used to clear hooks.
  if ([hookPath isEqualToString:@""]) {
    return YES;
  }
  
  // Check if file exist and is executable
  if ([fm isExecutableFileAtPath:hookPath] == NO) {
    NXTRunAlertPanel(@"Set Login Hook",
                     @"File `%@` does not exist.\n"
                     "Please specifiy existing program or script.",
                     @"Understood", nil, nil, hookPath);
    return NO;
  }
  else if ([fm isExecutableFileAtPath:hookPath] == NO) {
    NXTRunAlertPanel(@"Set Login Hook",
                     @"File `%@` is not executable.\n"
                     "Please specifiy another or fix permissions.",
                     @"Understood", nil, nil, hookPath);
    return NO;
  }

  return YES;
}
@end

@implementation Login

- (void)dealloc
{
  NSDebugLLog(@"Memory", @"Login -dealloc");
  
  [image release];
  [defaults release];
  [super dealloc];
}

- (id)init
{
  NSBundle *bundle;
  NSString *imagePath;
      
  self = [super init];
      
  defaults = [[OSEDefaults alloc] initDefaultsWithPath:NSUserDomainMask
                                                domain:@"Login"];

  bundle = [NSBundle bundleForClass:[self class]];
  imagePath = [bundle pathForResource:@"Loginwindow" ofType:@"tiff"];
  image = [[NSImage alloc] initWithContentsOfFile:imagePath];
  view = nil;
      
  return self;
}

- (BOOL)_isAdminUser
{
  struct group *grp;
  int i = 0;
  BOOL isAdmin = NO;

  // NEXTSPACE-J: Debian's administrators are the "sudo" group (the
  // login window settings are changed through sudo: nextspace-login-setting)
  grp = getgrnam("sudo");
  if (grp == NULL) {
    grp = getgrnam("wheel");
  }
  if (grp == NULL) {
    grp = getgrnam("adm");
  }
  while (grp && grp->gr_mem[i] != NULL) {
    printf("[Login] wheel member: %s\n", grp->gr_mem[i]);
    if (!strcmp(grp->gr_mem[i], [NSUserName() cString])) {
      isAdmin = YES;
      break;
    }
    i++;
  }

  return isAdmin;
}

- (void)awakeFromNib
{
  systemDefaults = [[OSEDefaults alloc]
                     initDefaultsWithPath:NSSystemDomainMask
                                   domain:@"Login"];

  if (systemDefaults != nil) {
    [displayHostname
      setState:[[systemDefaults objectForKey:@"DisplayHostName"]
                 integerValue]];
  }
  if (systemDefaults != nil) {
    [saveLastLoggedIn
      setState:[[systemDefaults objectForKey:@"RememberLastLoggedInUser"]
                 integerValue]];
  }

  isAdminUser = [self _isAdminUser];
  // the screen saver is the user's own setting: for everyone
  [self _setupScreenSaver];
  if (isAdminUser == NO) {
    [customUITitle setEnabled:NO];
    [customUIField setEnabled:NO];
    [customUIButton setEnabled:NO];
    
    [displayHostname setEnabled:NO];
    [saveLastLoggedIn setEnabled:NO];
  }
  
  [loginHookField setStringValue:[defaults objectForKey:@"LoginHook"]];
  [logoutHookField setStringValue:[defaults objectForKey:@"LogoutHook"]];

  [view retain];
}

- (NSView *)view
{
  if (view == nil) {
    if (![NSBundle loadNibNamed:@"Login" owner:self]) {
      return nil;
    }      
  }
  return view;
}

- (NSString *)buttonCaption
{
  return @"Login Window Preferences";
}

- (NSImage *)buttonImage
{
  return image;
}

//
// Screen saver (NEXTSPACE-J)
//
- (NSString *)_innerSpacePath
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSArray *paths = @[ @"/Applications/InnerSpace.app", @"/usr/NextSpace/Apps/InnerSpace.app",
                      [NSHomeDirectory() stringByAppendingPathComponent:@"Applications/InnerSpace.app"] ];

  for (NSString *p in paths) {
    if ([fm fileExistsAtPath:p]) {
      return p;
    }
  }
  return [[NSWorkspace sharedWorkspace] fullPathForApplication:@"InnerSpace"];
}

// The name shown for an InnerSpace module: "Name" in its Module.strings, in
// the user's language (else the bundle's name), as InnerSpace shows it
- (NSString *)_saverDisplayName:(NSString *)module path:(NSString *)path
{
  NSBundle *b = [NSBundle bundleWithPath:path];
  NSString *name = [b localizedStringForKey:@"Name" value:nil table:@"Module"];

  if (name == nil || [name isEqualToString:@"Name"]) {
    return module;
  }
  return name;
}

// The names of the InnerSpace modules (NAME.InnerSpace), where InnerSpace
// looks for them, in the order of the names shown; their shown names go
// into "shown" (module -> name)
- (NSArray *)_saverModules:(NSMutableDictionary *)shown
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSMutableArray *dirs = [NSMutableArray array];
  NSMutableSet *names = [NSMutableSet set];
  NSString *app = [self _innerSpacePath];

  if (app == nil) {
    return @[];
  }
  [dirs addObject:[app stringByAppendingPathComponent:@"Resources"]];
  [dirs addObject:@"/Library/Bundles"];
  [dirs addObject:@"/Library/InnerSpace"];
  [dirs addObject:[NSHomeDirectory() stringByAppendingPathComponent:@"GNUstep/Library/InnerSpace"]];
  [dirs addObject:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/InnerSpace"]];
  for (NSString *dir in dirs) {
    for (NSString *item in [fm directoryContentsAtPath:dir]) {
      if ([[item pathExtension] isEqualToString:@"InnerSpace"]) {
        NSString *module = [item stringByDeletingPathExtension];
        if (![names containsObject:module]) {
          [names addObject:module];
          [shown setObject:[self _saverDisplayName:module
                                               path:[dir stringByAppendingPathComponent:item]]
                    forKey:module];
        }
      }
    }
  }
  return [[names allObjects] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
      return [[shown objectForKey:a] compare:[shown objectForKey:b] options:NSCaseInsensitiveSearch];
    }];
}

- (void)_showSaverStep:(int)step
{
  if (saverMinutes[step] == 0) {
    [screenSaverField setStringValue:M_(@"Off")];
  } else {
    [screenSaverField setStringValue:[NSString stringWithFormat:M_(@"%d min"), saverMinutes[step]]];
  }
}

- (void)_setupScreenSaver
{
  OSEDefaults *g = [OSEDefaults globalUserDefaults];
  NSMutableDictionary *shown = [NSMutableDictionary dictionary];
  NSArray *names = [self _saverModules:shown];
  NSString *current = [g objectForKey:SaverModuleKey];
  NSInteger minutes = [g objectForKey:SaverDelayKey] ? [g integerForKey:SaverDelayKey] : 0;
  NSRect frame = [customSaverField frame];
  int step = 0;

  // the slider: steps of saverMinutes[] (the nearest one to the setting)
  for (int i = 0; i < SAVER_STEPS; i++) {
    if (abs(saverMinutes[i] - (int)minutes) < abs(saverMinutes[step] - (int)minutes)) {
      step = i;
    }
  }
  [screenSaverSlider setMinValue:0];
  [screenSaverSlider setMaxValue:SAVER_STEPS - 1];
  [screenSaverSlider setContinuous:YES];
  [screenSaverSlider setTarget:self];
  [screenSaverSlider setAction:@selector(setScreenSaver:)];
  [screenSaverSlider setIntValue:step];
  [screenSaverSlider setEnabled:YES];
  [screenSaverField setEditable:NO];
  [screenSaverField setSelectable:NO];
  [screenSaverField setEnabled:YES];
  [self _showSaverStep:step];

  // the module: a pop-up list in place of the text field
  frame.origin.y -= (22 - NSHeight(frame)) / 2;
  frame.size.height = 22;
  saverPopup = [[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO];
  [saverPopup setAutoresizingMask:[customSaverField autoresizingMask]];
  [[customSaverField superview] addSubview:saverPopup];
  [saverPopup release];
  [customSaverField setHidden:YES];
  [customSaverTitle setEnabled:YES];

  if ([names count] == 0) {
    [saverPopup addItemWithTitle:M_(@"None")];
    [saverPopup setEnabled:NO];
    [screenSaverSlider setEnabled:NO];
  } else {
    // the names shown; the module's own name is kept with each item
    for (NSString *module in names) {
      [saverPopup addItemWithTitle:[shown objectForKey:module]];
      [[saverPopup lastItem] setRepresentedObject:module];
    }
    if (current == nil || ![names containsObject:current]) {
      // the default: FlyingDocks (NEXTSPACE-J), else Black
      if ([names containsObject:@"FlyingDocks"])
        current = @"FlyingDocks";
      else
        current = [names containsObject:@"Black"] ? @"Black" : [names objectAtIndex:0];
      [g setObject:current forKey:SaverModuleKey];
      [g synchronize];
    }
    [saverPopup selectItemAtIndex:[saverPopup indexOfItemWithRepresentedObject:current]];
    [saverPopup setTarget:self];
    [saverPopup setAction:@selector(setSaverModule:)];
  }

  // "Set..." opens InnerSpace: the module's own settings and a preview
  [customSaverButton setTarget:self];
  [customSaverButton setAction:@selector(openInnerSpace:)];
  [customSaverButton setEnabled:([self _innerSpacePath] != nil)];
}

- (IBAction)setScreenSaver:(id)sender
{
  OSEDefaults *g = [OSEDefaults globalUserDefaults];
  int step = (int)lround([screenSaverSlider doubleValue]);

  if (step < 0) step = 0;
  if (step >= SAVER_STEPS) step = SAVER_STEPS - 1;
  [self _showSaverStep:step];
  if ([g objectForKey:SaverDelayKey] == nil || [g integerForKey:SaverDelayKey] != saverMinutes[step]) {
    [g setInteger:saverMinutes[step] forKey:SaverDelayKey];
    [g synchronize];
  }
}

- (IBAction)setSaverModule:(id)sender
{
  OSEDefaults *g = [OSEDefaults globalUserDefaults];

  [g setObject:[[saverPopup selectedItem] representedObject] forKey:SaverModuleKey];
  [g synchronize];
}

- (IBAction)openInnerSpace:(id)sender
{
  NSString *app = [self _innerSpacePath];

  if (app != nil) {
    [[NSWorkspace sharedWorkspace] launchApplication:app];
  }
}

//
// Action methods
//
- (IBAction)setLoginHook:(id)sender
{
  NSString *hookPath = nil;
  
  NSLog(@"Set LogIn Hook: %@", [sender className]);
  if ([sender isKindOfClass:[NSTextField class]] != NO) {
    hookPath = [sender stringValue];
  } else if ([sender isKindOfClass:[NSButton class]] != NO) {
    NXTOpenPanel *panel = [NXTOpenPanel openPanel];

    [panel setCanChooseDirectories:NO];
    [panel setAllowsMultipleSelection:NO];
    [panel setTitle:@"Set Login Hook"];
    [panel setShowsHiddenFiles:NO];

    if ([panel runModalForDirectory:NSHomeDirectory() file:@"" types:nil] == NSOKButton) {
      hookPath = [panel filename];
    }
  }

  // Clear textfield with wrong
  if ([self _hookIsValid:hookPath] == NO) {
    if ([sender isKindOfClass:[NSTextField class]] != NO) {
      [loginHookField setStringValue:@""];
    }
  } else {
    if ([sender isKindOfClass:[NSTextField class]] == NO) {
      [loginHookField setStringValue:hookPath];
    }
    [defaults setObject:hookPath forKey:@"LoginHook"];
    [[sender window] makeFirstResponder:[loginHookField nextKeyView]];
  }
}
- (IBAction)setLogoutHook:(id)sender
{
  NSString *hookPath = nil;

  NSLog(@"Set LogOut Hook: %@", [sender className]);

  if ([sender isKindOfClass:[NSTextField class]] != NO) {
    hookPath = [sender stringValue];
  } else if ([sender isKindOfClass:[NSButton class]] != NO) {
    NXTOpenPanel *panel = [NXTOpenPanel openPanel];

    [panel setCanChooseDirectories:NO];
    [panel setAllowsMultipleSelection:NO];
    [panel setTitle:@"Set Logout Hook"];
    [panel setShowsHiddenFiles:NO];

    if ([panel runModalForDirectory:NSHomeDirectory() file:@"" types:nil] == NSOKButton) {
      hookPath = [panel filename];
    }
  }

  // Clear textfield with wrong
  if ([self _hookIsValid:hookPath] == NO) {
    if ([sender isKindOfClass:[NSTextField class]] != NO) {
      [logoutHookField setStringValue:@""];
    }
  } else {
    if ([sender isKindOfClass:[NSTextField class]] == NO) {
      [logoutHookField setStringValue:hookPath];
    }
    [defaults setObject:hookPath forKey:@"LogoutHook"];
    if ([(NSControl *)[logoutHookField nextKeyView] isEnabled] != NO)
      [[sender window] makeFirstResponder:[logoutHookField nextKeyView]];
    else
      [[sender window] makeFirstResponder:loginHookField];
  }
}
// NEXTSPACE-J: /usr/NextSpace/Preferences/Login is root's (it holds the
// commands Login executes): its settings are changed by a helper that
// administrators run with sudo.  On failure the switch goes back.
- (BOOL)_setLoginSetting:(NSString *)key fromSwitch:(id)sender
{
  NSTask *task = [NSTask new];
  int status = -1;

  [task setLaunchPath:@"/usr/bin/sudo"];
  [task setArguments:@[ @"-n", @"/usr/NextSpace/bin/nextspace-login-setting", key,
                        [sender state] == NSOnState ? @"1" : @"0" ]];
  [task setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [task launch];
    [task waitUntilExit];
    status = [task terminationStatus];
  NS_HANDLER
    status = -1;
  NS_ENDHANDLER
  [task release];

  if (status != 0) {
    [sender setState:([sender state] == NSOnState) ? NSOffState : NSOnState];
    return NO;
  }
  [systemDefaults reload];
  return YES;
}

- (IBAction)setLastLoggedIn:(id)sender
{
  // NSLog(@"[Login] setLastLoggedIn: %@", [sender className]);

  if ([self _setLoginSetting:@"RememberLastLoggedInUser" fromSwitch:sender] == NO) {
    return;
  }

  [[NSDistributedNotificationCenter notificationCenterForType:GSPublicNotificationCenterType]
      postNotificationName:@"LoginDefaultsDidChangeNotification"
                    object:@"Preferences"
                  userInfo:nil
        deliverImmediately:YES];
}
- (IBAction)setDisplayHostName:(id)sender
{
  // NSLog(@"[Login] setDisplayHostName: %@", [sender className]);

  if ([self _setLoginSetting:@"DisplayHostName" fromSwitch:sender] == NO) {
    return;
  }

  [[NSDistributedNotificationCenter notificationCenterForType:GSPublicNotificationCenterType]
      postNotificationName:@"LoginDefaultsDidChangeNotification"
                    object:@"Preferences"
                  userInfo:nil
        deliverImmediately:YES];
}

@end
