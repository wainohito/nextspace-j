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
#import <SystemKit/OSEPower.h>

#import "Power.h"

#undef _
#define _(s) [[NSBundle bundleForClass:[Power class]] localizedStringForKey:(s) value:(s) table:nil]

// Minutes without input before sleeping; 0 = never
static const int sleepMinutes[] = {0, 1, 2, 3, 5, 10, 15, 20, 30, 45, 60, 90, 120, 180};

@implementation Power

- (id)init
{
  NSBundle *bundle;

  self = [super init];
  bundle = [NSBundle bundleForClass:[self class]];
  image = [[NSImage alloc] initWithContentsOfFile:[bundle pathForResource:@"Power" ofType:@"tiff"]];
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
  return @"Power Management Preferences";
}

- (NSImage *)buttonImage
{
  return image;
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

- (NSPopUpButton *)sleepPopUpWithFrame:(NSRect)frame
{
  NSPopUpButton *popUp = [[[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO] autorelease];
  NSString *title;
  int minutes;

  for (unsigned i = 0; i < sizeof(sleepMinutes) / sizeof(sleepMinutes[0]); i++) {
    minutes = sleepMinutes[i];
    if (minutes == 0) {
      title = _(@"Never");
    } else if (minutes < 60) {
      title = [NSString stringWithFormat:_(@"%d min"), minutes];
    } else if (minutes % 60 == 0) {
      title = [NSString stringWithFormat:_(@"%d hr"), minutes / 60];
    } else {
      title = [NSString stringWithFormat:_(@"%.1f hr"), minutes / 60.0];
    }
    [popUp addItemWithTitle:title];
    [[popUp lastItem] setTag:minutes];
  }
  [popUp setTarget:self];
  [popUp setAction:@selector(settingChanged:)];
  [popUp setRefusesFirstResponder:YES];
  return popUp;
}

- (NSButton *)checkBoxWithFrame:(NSRect)frame
{
  NSButton *button = [[[NSButton alloc] initWithFrame:frame] autorelease];

  [button setButtonType:NSSwitchButton];
  [button setTitle:@""];
  [button setTarget:self];
  [button setAction:@selector(settingChanged:)];
  [button setRefusesFirstResponder:YES];
  return button;
}

- (NSView *)view
{
  NSBox *box;
  NSView *content;
  NSTextField *field, *idleLabel, *lidLabel, *note;
  NSString *noteText;
  NSFont *font = [NSFont systemFontOfSize:12];
  NSFont *boldFont = [NSFont boldSystemFontOfSize:12];
  NSDictionary *attrs = [NSDictionary dictionaryWithObject:font forKey:NSFontAttributeName];
  CGFloat contentWidth, labelWidth, colWidth, colAC, colBattery;
  BOOL hasLid;

  if (frameView != nil)
    return frameView;

  view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 388, 210)];

  box = [[[NSBox alloc] initWithFrame:NSMakeRect(8, 62, 372, 140)] autorelease];
  [box setTitle:_(@"Sleep")];
  [box setTitleFont:boldFont];  // as the boxes made with Gorm
  [box setTitlePosition:NSAtTop];
  [box setBorderType:NSGrooveBorder];
  [view addSubview:box];
  content = [box contentView];
  contentWidth = NSWidth([content frame]);

  // Row titles on the left (as wide as the longest), two columns after them
  idleLabel = [self label:_(@"Sleep when idle for:") frame:NSZeroRect];
  lidLabel = [self label:_(@"Sleep when the lid is closed:") frame:NSZeroRect];
  [idleLabel setFont:font];
  [lidLabel setFont:font];
  labelWidth = ceil(MAX([[idleLabel stringValue] sizeWithAttributes:attrs].width,
                        [[lidLabel stringValue] sizeWithAttributes:attrs].width)) + 6;
  colWidth = floor((contentWidth - 8 - labelWidth - 8 - 6 - 8) / 2);
  colAC = 8 + labelWidth + 8;
  colBattery = colAC + colWidth + 6;

  // Column titles
  field = [self label:_(@"AC Power") frame:NSMakeRect(colAC, 86, colWidth, 18)];
  [field setAlignment:NSCenterTextAlignment];
  [field setFont:boldFont];
  [content addSubview:field];
  field = [self label:_(@"Battery") frame:NSMakeRect(colBattery, 86, colWidth, 18)];
  [field setAlignment:NSCenterTextAlignment];
  [field setFont:boldFont];
  [content addSubview:field];

  // Idle
  [idleLabel setFrame:NSMakeRect(8, 52, labelWidth, 20)];
  [content addSubview:idleLabel];
  sleepAfterAC = [self sleepPopUpWithFrame:NSMakeRect(colAC, 52, colWidth, 22)];
  [content addSubview:sleepAfterAC];
  sleepAfterBattery = [self sleepPopUpWithFrame:NSMakeRect(colBattery, 52, colWidth, 22)];
  [content addSubview:sleepAfterBattery];

  // Lid
  [lidLabel setFrame:NSMakeRect(8, 18, labelWidth, 20)];
  [content addSubview:lidLabel];
  lidCloseAC = [self checkBoxWithFrame:NSMakeRect(colAC + colWidth / 2 - 9, 20, 18, 18)];
  [content addSubview:lidCloseAC];
  lidCloseBattery = [self checkBoxWithFrame:NSMakeRect(colBattery + colWidth / 2 - 9, 20, 18, 18)];
  [content addSubview:lidCloseBattery];

  hasLid = [[OSEPower sharedPower] isLidPresent];
  if (!hasLid) {
    [lidLabel setTextColor:[NSColor disabledControlTextColor]];
    [lidCloseAC setEnabled:NO];
    [lidCloseBattery setEnabled:NO];
  }

  if (hasLid) {
    noteText = _(@"The computer does not sleep while sound is playing, nor when the lid is closed with an external display in use.");
  } else {
    noteText = _(@"The computer does not sleep while sound is playing.");
  }
  note = [self label:noteText frame:NSMakeRect(12, 14, 364, 40)];
  [note setFont:font];
  [[note cell] setWraps:YES];
  [view addSubview:note];

  [self loadSettings];

  // The window gives the module the width of its box (wider than the view):
  // the view stays in the middle of it, as the modules made with Gorm
  frameView = [[NSView alloc] initWithFrame:[view frame]];
  [frameView setAutoresizesSubviews:YES];
  [view setAutoresizingMask:(NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin |
                             NSViewMaxYMargin)];
  [frameView addSubview:view];
  return frameView;
}

#pragma mark - Settings

- (void)selectMinutes:(NSInteger)minutes inPopUp:(NSPopUpButton *)popUp
{
  if (![popUp selectItemWithTag:minutes]) {
    [popUp selectItemWithTag:0];
  }
}

- (void)loadSettings
{
  OSEDefaults *defs = [[OSEDefaults globalUserDefaults] reload];

  // Defaults (nothing saved yet): never sleep when idle, sleep on lid close
  [self selectMinutes:[defs integerForKey:OSEPowerSleepAfterOnACKey] inPopUp:sleepAfterAC];
  [self selectMinutes:[defs integerForKey:OSEPowerSleepAfterOnBatteryKey] inPopUp:sleepAfterBattery];
  [lidCloseAC setState:([defs objectForKey:OSEPowerSleepOnLidCloseOnACKey] == nil ||
                        [defs boolForKey:OSEPowerSleepOnLidCloseOnACKey])];
  [lidCloseBattery setState:([defs objectForKey:OSEPowerSleepOnLidCloseOnBatteryKey] == nil ||
                             [defs boolForKey:OSEPowerSleepOnLidCloseOnBatteryKey])];
}

- (void)settingChanged:(id)sender
{
  OSEDefaults *defs = [OSEDefaults globalUserDefaults];

  if (sender == sleepAfterAC) {
    [defs setInteger:[[sleepAfterAC selectedItem] tag] forKey:OSEPowerSleepAfterOnACKey];
  } else if (sender == sleepAfterBattery) {
    [defs setInteger:[[sleepAfterBattery selectedItem] tag] forKey:OSEPowerSleepAfterOnBatteryKey];
  } else if (sender == lidCloseAC) {
    [defs setBool:([lidCloseAC state] == NSOnState) forKey:OSEPowerSleepOnLidCloseOnACKey];
  } else if (sender == lidCloseBattery) {
    [defs setBool:([lidCloseBattery state] == NSOnState) forKey:OSEPowerSleepOnLidCloseOnBatteryKey];
  }
  [defs synchronize];
}

@end
