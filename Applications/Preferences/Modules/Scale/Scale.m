/* -*- mode: objc -*- */
//
// Project: Preferences
//
// NEXTSPACE-J: the scale factor (GSScaleFactor) for high resolution screens.
//
// GNUstep applications and Workspace (its window manager) read
// GSScaleFactor of NSGlobalDomain when they start; nextspace-autostart sets
// Xft.dpi and Xcursor.size from it at login for the other programs. So a
// change takes effect at the next login.
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//

#import <SystemKit/OSEScreen.h>
#import <SystemKit/OSEDisplay.h>

#import "Scale.h"

#undef _
#define _(s) [[NSBundle bundleForClass:[ScalePrefs class]] localizedStringForKey:(s) value:(s) table:nil]

static NSString *const kScaleKey = @"GSScaleFactor";

#define MIN_SCALE 1.0
#define MAX_SCALE 2.0

// 5% steps, and the quarters (125%, 150%, 175%) catch the knob near them
static CGFloat snapScale(CGFloat v)
{
  CGFloat q;

  if (v < MIN_SCALE)
    v = MIN_SCALE;
  if (v > MAX_SCALE)
    v = MAX_SCALE;
  q = floor(v * 4 + 0.5) / 4;
  if (fabs(v - q) < 0.04)
    return q;
  return floor(v * 20 + 0.5) / 20;
}

static NSString *percentString(CGFloat v)
{
  return [NSString stringWithFormat:@"%d%%", (int)floor(v * 100 + 0.5)];
}

@implementation ScalePrefs

- (id)init
{
  NSBundle *bundle;

  self = [super init];
  bundle = [NSBundle bundleForClass:[self class]];
  image = [[NSImage alloc] initWithContentsOfFile:[bundle pathForResource:@"Scale" ofType:@"tiff"]];
  suggested = 0;
  // the scale of this session: NSScreen reads the defaults again each time
  sessionScale = [[NSScreen mainScreen] userSpaceScaleFactor];
  if (sessionScale <= 0)
    sessionScale = 1.0;
  return self;
}

- (void)dealloc
{
  [image release];
  [view release];
  [frameView release];
  [super dealloc];
}

- (NSString *)buttonCaption
{
  return @"Scale Preferences";
}

- (NSImage *)buttonImage
{
  return image;
}

#pragma mark - Defaults

- (CGFloat)savedScale
{
  NSDictionary *global = [[NSUserDefaults standardUserDefaults] persistentDomainForName:NSGlobalDomain];
  id value = [global objectForKey:kScaleKey];
  CGFloat v = [value respondsToSelector:@selector(floatValue)] ? [value floatValue] : 1.0;

  return (v > 0) ? v : 1.0;
}

- (void)saveScale:(CGFloat)v
{
  NSUserDefaults *defs = [NSUserDefaults standardUserDefaults];
  NSMutableDictionary *global;

  global = [[[defs persistentDomainForName:NSGlobalDomain] mutableCopy] autorelease];
  if (global == nil)
    global = [NSMutableDictionary dictionary];
  if (v == 1.0)
    [global removeObjectForKey:kScaleKey];
  else
    [global setObject:[NSString stringWithFormat:@"%.2f", v] forKey:kScaleKey];
  [defs setPersistentDomain:global forName:NSGlobalDomain];
  [defs synchronize];
}

// The factor for the main display's resolution: 96 dpi is 100%
- (CGFloat)suggestedScale
{
  OSEDisplay *display = [[OSEScreen sharedScreen] mainDisplay];
  NSSize mm = [display physicalSize];
  NSRect frame = [display frame];
  CGFloat dpi;

  if (display == nil || mm.width < 50 || NSWidth(frame) < 1)
    return 0;
  dpi = NSWidth(frame) / (mm.width / 25.4);
  return snapScale(floor(dpi / 96 * 4 + 0.5) / 4);
}

#pragma mark - View

- (NSTextField *)label:(NSString *)text frame:(NSRect)frame
{
  NSTextField *field = [[[NSTextField alloc] initWithFrame:frame] autorelease];

  [field setStringValue:text];
  [field setEditable:NO];
  [field setSelectable:NO];
  [field setBezeled:NO];
  [field setBordered:NO];
  [field setDrawsBackground:NO];
  return field;
}

- (void)updateNote
{
  if (fabs(sessionScale - [slider floatValue]) < 0.001)
    [noteField setStringValue:_(@"Text, icons and windows are shown at this scale.")];
  else
    [noteField setStringValue:_(@"The new scale takes effect when you log in next time.")];
}

// Nothing to do when the slider is at the suggested scale already
- (void)updateSuggestionButton
{
  [suggestionButton setEnabled:(suggested > 0 && fabs(suggested - [slider floatValue]) > 0.001)];
}

- (NSView *)view
{
  NSBox *box;
  NSTextField *tick;
  int i;

  if (frameView != nil)
    return frameView;

  view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 388, 210)];

  box = [[[NSBox alloc] initWithFrame:NSMakeRect(8, 62, 372, 140)] autorelease];
  [box setTitle:_(@"Scale")];
  [box setTitleFont:[NSFont boldSystemFontOfSize:12]];  // as the boxes made with Gorm
  [box setTitlePosition:NSAtTop];
  [box setBorderType:NSGrooveBorder];
  [view addSubview:box];

  slider = [[[NSSlider alloc] initWithFrame:NSMakeRect(16, 62, 252, 22)] autorelease];
  [slider setMinValue:MIN_SCALE];
  [slider setMaxValue:MAX_SCALE];
  [slider setNumberOfTickMarks:5];
  [slider setContinuous:YES];
  [slider setTarget:self];
  [slider setAction:@selector(sliderMoved:)];
  [slider setRefusesFirstResponder:YES];
  [[box contentView] addSubview:slider];

  valueField = [self label:@"" frame:NSMakeRect(278, 62, 64, 22)];
  [valueField setFont:[NSFont boldSystemFontOfSize:16]];
  [valueField setAlignment:NSRightTextAlignment];
  [[box contentView] addSubview:valueField];

  // 100% ... 200% under the tick marks (the knob is 21 points wide)
  for (i = 0; i < 5; i++) {
    CGFloat x = NSMinX([slider frame]) + 10.5 + i * (NSWidth([slider frame]) - 21) / 4;
    tick = [self label:percentString(1.0 + i * 0.25) frame:NSMakeRect(x - 24, 40, 48, 16)];
    [tick setFont:[NSFont systemFontOfSize:10]];
    [tick setAlignment:NSCenterTextAlignment];
    [[box contentView] addSubview:tick];
  }

  suggestionField = [self label:@"" frame:NSMakeRect(16, 8, 210, 22)];
  [[box contentView] addSubview:suggestionField];
  suggestionButton = [[[NSButton alloc] initWithFrame:NSMakeRect(232, 6, 110, 24)] autorelease];
  [suggestionButton setTitle:_(@"Use Suggested")];
  [suggestionButton setTarget:self];
  [suggestionButton setAction:@selector(useSuggestion:)];
  [suggestionButton setRefusesFirstResponder:YES];
  [[box contentView] addSubview:suggestionButton];

  noteField = [self label:@"" frame:NSMakeRect(12, 8, 364, 48)];
  [noteField setFont:[NSFont systemFontOfSize:11]];
  [[noteField cell] setWraps:YES];
  [view addSubview:noteField];

  [slider setFloatValue:snapScale([self savedScale])];
  [valueField setStringValue:percentString([slider floatValue])];

  suggested = [self suggestedScale];
  if (suggested > 0) {
    [suggestionField setStringValue:[NSString stringWithFormat:_(@"Suggested for this screen: %@"),
                                                               percentString(suggested)]];
  } else {
    [suggestionField setStringValue:_(@"The screen's size is not known.")];
    [suggestionButton setEnabled:NO];
  }
  [self updateNote];
  [self updateSuggestionButton];

  // The window gives the module the width of its box (wider than the view):
  // the view stays in the middle of it, as the modules made with Gorm
  frameView = [[NSView alloc] initWithFrame:[view frame]];
  [frameView setAutoresizesSubviews:YES];
  [view setAutoresizingMask:(NSViewMinXMargin | NSViewMaxXMargin |
                             NSViewMinYMargin | NSViewMaxYMargin)];
  [frameView addSubview:view];
  return frameView;
}

#pragma mark - Actions

- (void)sliderMoved:(id)sender
{
  CGFloat v = snapScale([slider floatValue]);

  [slider setFloatValue:v];
  [valueField setStringValue:percentString(v)];
  [self saveScale:v];
  [self updateNote];
  [self updateSuggestionButton];
}

- (void)useSuggestion:(id)sender
{
  if (suggested > 0) {
    [slider setFloatValue:suggested];
    [self sliderMoved:slider];
  }
}

@end
