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

#import <AppKit/NSApplication.h>
#import <AppKit/NSNibLoading.h>
#import <AppKit/NSScrollView.h>
#import <AppKit/NSScroller.h>
#import <AppKit/NSAffineTransform.h>
#import <AppKit/NSButton.h>
#import <AppKit/NSEvent.h>
#import <AppKit/NSPopUpButton.h>

#import <SystemKit/OSEMouse.h>
#import <SystemKit/OSEDefaults.h>
#import <DesktopKit/NXTNumericField.h>

#import "Mouse.h"

#import <X11/Xlib.h>
#import <X11/Xcursor/Xcursor.h>

#undef _
#define _(s) [[NSBundle bundleForClass:[Mouse class]] localizedStringForKey:(s) value:(s) table:nil]

static NSBundle                 *bundle = nil;
static NSUserDefaults           *defaults = nil;
static NSMutableDictionary      *domain = nil;

@implementation Mouse

- (id)init
{
  self = [super init];
  
  defaults = [NSUserDefaults standardUserDefaults];
  domain = [[defaults persistentDomainForName:NSGlobalDomain] mutableCopy];

  bundle = [NSBundle bundleForClass:[self class]];
  NSString *imagePath = [bundle pathForResource:@"Mouse" ofType:@"tiff"];
  image = [[NSImage alloc] initWithContentsOfFile:imagePath];

  mouse = [OSEMouse new];

  return self;
}

- (void)dealloc
{
  NSLog(@"Mouse -dealloc");

  [domain release];
  [image release];
  [mouse release];

  if (view) {
    [view release];
    [handImage release];
  }
  
  [super dealloc];
}

- (void)awakeFromNib
{
  [view retain];
  [window release];

  for (id c in [speedMtrx cells])
    [c setRefusesFirstResponder:YES];
  for (id c in [doubleClickMtrx cells])
    [c setRefusesFirstResponder:YES];

  // NSLog(@"[Mouse] current acceleration = %li times, threshold = %li pixels",
  //       [mouse acceleration], [mouse accelerationThreshold]);

  // Mouse speed (the nib has no action for the matrix)
  [speedMtrx setTarget:self];
  [speedMtrx setAction:@selector(speedMtrxClicked:)];
  [speedMtrx selectCellWithTag:[mouse acceleration]];

  // Double-Click Delay
  [doubleClickMtrx selectCellWithTag:[mouse doubleClickTime]];

  // Threshold
  [tresholdSlider setIntegerValue:[mouse accelerationThreshold]];
  [tresholdField setMinimumValue:1];
  [tresholdField setMaximumValue:7];
  [tresholdField setIntegerValue:[mouse accelerationThreshold]];

  // Mouse Wheel Scrolls
  [wheelScrollField setMinimumValue:1];
  [wheelScrollField setIntegerValue:[mouse wheelScrollLines]];
  [wheelControlScrollField setMinimumValue:1];
  [wheelControlScrollField setIntegerValue:[mouse wheelControlScrollLines]];

  // Menu Button
  for (id c in [menuMtrx cells])
    [c setRefusesFirstResponder:YES];
  handImage = [[handImageView image] copy];
  
  [menuMtrx selectCellWithTag:[mouse isMenuButtonEnabled]];
  if ([mouse menuButton] == NSLeftMouseDown)
    [self setMenuButtonHand:menuLeftBtn];
  else
    [self setMenuButtonHand:menuRightBtn];

  // Cursors
  [self _fillCursorThemes];
}

- (NSView *)view
{
  if (view == nil)
    {
      if (![NSBundle loadNibNamed:@"Mouse" owner:self])
        {
          NSLog (@"Mouse.preferences: Could not load NIB, aborting.");
          return nil;
        }
    }
  
  return view;
}

- (NSString *)buttonCaption
{
  return @"Mouse Preferences";
}

- (NSImage *)buttonImage
{
  return image;
}

//
// Action methods
//
- (void)speedMtrxClicked:(id)sender
{
  // (0: the threshold is kept)
  [mouse setAcceleration:[[sender selectedCell] tag] threshold:0];
  [mouse saveToDefaults];
}
- (void)doubleClickMtrxClicked:(id)sender
{
  [mouse setDoubleClickTime:[[doubleClickMtrx selectedCell] tag]];
  [mouse saveToDefaults];
}
- (void)setTreshold:(id)sender
{
  if (sender == tresholdSlider)
    {
      [tresholdField setIntValue:[tresholdSlider integerValue]];
    }
  else if (sender == tresholdField)
    {
      [tresholdSlider setIntValue:[tresholdField integerValue]];
      [tresholdField setIntValue:[tresholdSlider integerValue]];
    }
  
  // (0: the acceleration is kept)
  [mouse setAcceleration:0 threshold:[tresholdField integerValue]];
  [mouse saveToDefaults];
}
- (void)setWheelScroll:(id)sender
{
  [mouse setWheelScrollLines:[wheelScrollField integerValue]];
  [mouse setWheelControlScrollLines:[wheelControlScrollField integerValue]];
  [mouse saveToDefaults];
}

- (NSImage *)_flipImage:(NSImage *)sourceImage
{
  NSBitmapImageRep  *rep;
  NSImage           *img;
  NSAffineTransform *transform = [NSAffineTransform transform];

  rep = [NSBitmapImageRep
          imageRepWithData:[sourceImage TIFFRepresentation]];
  img = [[NSImage alloc]
          initWithSize:NSMakeSize(rep.pixelsWide, rep.pixelsHigh)];
  
  [img lockFocus];
  [transform translateXBy:rep.pixelsWide yBy:0];
  [transform scaleXBy:-1 yBy:1];
  [transform concat];
  [rep drawInRect:NSMakeRect(0, 0, rep.pixelsWide, rep.pixelsHigh)];
  [img unlockFocus];

  return [img autorelease];
}
- (void)setMenuButtonHand:(id)sender
{
  NSEventType button;
  NSLog(@"Button sender state %li", [sender state]);
  if (sender == menuRightBtn && [sender state] == NSOnState)
    {
      [handImageView setImage:handImage];
    }
  if (sender == menuLeftBtn && [sender state] == NSOnState)
    {
      [handImageView setImage:[self _flipImage:[handImageView image]]];
    }
  [sender setState:NSOnState];
  [(sender == menuLeftBtn) ? menuRightBtn : menuLeftBtn setState:NSOffState];

  button = (sender == menuLeftBtn) ? NSLeftMouseDown : NSRightMouseDown;
  [mouse setMenuButtonEnabled:YES menuButton:button];
  [mouse saveToDefaults];
}
- (void)setMenuButtonEnabled:(id)sender
{
  NSInteger  state = [[sender selectedCell] tag];
  NSUInteger button;
  BOOL       isEnabled;

  [handImageView setEnabled:state];
  [menuRightBtn setEnabled:state];
  [menuLeftBtn setEnabled:state];

  button = [menuLeftBtn state] ? NSLeftMouseDown : NSRightMouseDown;
  isEnabled = [[sender selectedCell] tag] ? YES : NO;
  
  [mouse setMenuButtonEnabled:isEnabled menuButton:button];  
  [mouse saveToDefaults];
}

//
// Cursor theme (NEXTSPACE-J)
//
// The X cursor themes are directories with a "cursors" directory in the
// icon directories libXcursor searches.  The choice is MouseCursorTheme of
// NXGlobalDomain; it is given to the other programs as the X resource
// Xcursor.theme (here at once, and by nextspace-autostart at every login)
// and as gtk-cursor-theme-name (GTK reads ~/.config/gtk-3.0/settings.ini).
// Programs take the theme when they start: Workspace and the running
// applications keep theirs until the next login.

static BOOL isValidThemeName(NSString *name)
{
  NSCharacterSet *bad = [[NSCharacterSet
      characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz"
                                         @"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.+"] invertedSet];

  return ([name length] > 0 && [name length] < 128 && ![name hasPrefix:@"."] &&
          [name rangeOfCharacterFromSet:bad].location == NSNotFound);
}

- (NSArray *)_cursorThemeNames
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *home = NSHomeDirectory();
  NSArray *dirs = @[ [home stringByAppendingPathComponent:@".local/share/icons"],
                     [home stringByAppendingPathComponent:@".icons"], @"/usr/share/icons",
                     @"/usr/local/share/icons" ];
  NSMutableSet *names = [NSMutableSet set];
  BOOL isDir;

  for (NSString *dir in dirs) {
    for (NSString *name in [fm directoryContentsAtPath:dir]) {
      NSString *cursors = [[dir stringByAppendingPathComponent:name]
          stringByAppendingPathComponent:@"cursors"];
      if (isValidThemeName(name) && [fm fileExistsAtPath:cursors isDirectory:&isDir] && isDir) {
        [names addObject:name];
      }
    }
  }
  return [[names allObjects] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
}

// The saved theme, else the one the X server has (Xcursor.theme: Login
// sets NextSpace)
- (NSString *)_currentCursorTheme
{
  NSString *name = [[OSEDefaults globalUserDefaults] objectForKey:OSEMouseCursorTheme];

  if (![name isKindOfClass:[NSString class]] || !isValidThemeName(name)) {
    Display *dpy = XOpenDisplay(NULL);
    const char *theme = dpy ? XcursorGetTheme(dpy) : NULL;

    name = theme ? [NSString stringWithUTF8String:theme] : nil;
    if (dpy)
      XCloseDisplay(dpy);
  }
  if (name == nil) {
    name = @"NextSpace"; // /etc/X11/Xresources.nextspace
  }
  return name;
}

- (void)_fillCursorThemes
{
  NSArray *names = [self _cursorThemeNames];
  NSString *current = [self _currentCursorTheme];

  if (cursorsBtn == nil)
    return;

  [cursorsBtn removeAllItems];
  if ([names count] == 0) {
    [cursorsBtn addItemWithTitle:_(@"Xorg default")];
    [cursorsBtn setEnabled:NO];
    return;
  }
  [cursorsBtn addItemsWithTitles:names];
  if (current && [names containsObject:current]) {
    [cursorsBtn selectItemWithTitle:current];
  } else if (current) {
    [cursorsBtn insertItemWithTitle:current atIndex:0];
    [cursorsBtn selectItemAtIndex:0];
  }
  [cursorsBtn setTarget:self];
  [cursorsBtn setAction:@selector(setCursorTheme:)];
  [cursorsBtn setRefusesFirstResponder:YES];
  [cursorsBtn setToolTip:_(@"Applications started from now on use the new theme. Workspace and running applications use it from the next login.")];
}

// Xcursor.theme for the programs started from now on
- (BOOL)_mergeXResource:(NSString *)name
{
  NSTask *task = [NSTask new];
  NSPipe *pipe = [NSPipe pipe];
  int status = -1;

  [task setLaunchPath:@"/usr/bin/xrdb"];
  [task setArguments:@[ @"-nocpp", @"-merge" ]];
  [task setStandardInput:pipe];
  [task setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [task launch];
    [[pipe fileHandleForWriting]
        writeData:[[NSString stringWithFormat:@"Xcursor.theme: %@\n", name]
                      dataUsingEncoding:NSUTF8StringEncoding]];
    [[pipe fileHandleForWriting] closeFile];
    [task waitUntilExit];
    status = [task terminationStatus];
  NS_HANDLER
    status = -1;
  NS_ENDHANDLER
  [task release];
  return (status == 0);
}

// gtk-cursor-theme-name in the [Settings] of GTK's settings.ini (GTK 3,
// and GTK 4 if the person has its file)
- (void)_setGTKCursorTheme:(NSString *)name
{
  NSString *home = NSHomeDirectory();
  NSFileManager *fm = [NSFileManager defaultManager];

  for (NSString *v in @[ @"gtk-3.0", @"gtk-4.0" ]) {
    NSString *dir = [[home stringByAppendingPathComponent:@".config"]
        stringByAppendingPathComponent:v];
    NSString *path = [dir stringByAppendingPathComponent:@"settings.ini"];
    NSString *text = [NSString stringWithContentsOfFile:path];
    NSMutableArray *lines;
    NSString *entry = [NSString stringWithFormat:@"gtk-cursor-theme-name = %@", name];
    BOOL done = NO;
    NSInteger settingsLine = -1;

    if (text == nil) {
      if ([v isEqualToString:@"gtk-4.0"])
        continue;
      [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
      text = @"[Settings]\n";
    }
    lines = [[[text componentsSeparatedByString:@"\n"] mutableCopy] autorelease];
    for (NSUInteger i = 0; i < [lines count]; i++) {
      NSString *l = [lines[i] stringByTrimmingCharactersInSet:
                                  [NSCharacterSet whitespaceCharacterSet]];
      if ([l isEqualToString:@"[Settings]"]) {
        settingsLine = i;
      } else if ([l hasPrefix:@"gtk-cursor-theme-name"]) {
        lines[i] = entry;
        done = YES;
      }
    }
    if (!done) {
      if (settingsLine < 0) {
        [lines insertObject:@"[Settings]" atIndex:0];
        settingsLine = 0;
      }
      [lines insertObject:entry atIndex:settingsLine + 1];
    }
    [[lines componentsJoinedByString:@"\n"] writeToFile:path atomically:YES];
  }
}

- (void)setCursorTheme:(id)sender
{
  NSString *name = [cursorsBtn titleOfSelectedItem];
  OSEDefaults *defs = [OSEDefaults globalUserDefaults];

  if (!isValidThemeName(name) || [name isEqualToString:[defs objectForKey:OSEMouseCursorTheme]])
    return;

  [defs setObject:name forKey:OSEMouseCursorTheme];
  [defs synchronize];
  [self _mergeXResource:name];
  [self _setGTKCursorTheme:name];

  NSRunAlertPanel(_(@"Cursor Theme"),
                  _(@"Applications started from now on use the new theme. Workspace and running applications use it from the next login."),
                  _(@"OK"), nil, nil);
}

@end
