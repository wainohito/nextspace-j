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
#import <AppKit/NSView.h>
#import <AppKit/NSBox.h>
#import <AppKit/NSImage.h>
#import <AppKit/NSPopUpButton.h>
#import <AppKit/NSBrowser.h>
#import <AppKit/NSBrowserCell.h>
#import <AppKit/NSMatrix.h>
#import <AppKit/NSSlider.h>

#import <SystemKit/OSEDefaults.h>
#import <DesktopKit/NXTNumericField.h>
#import <DesktopKit/NXTCountdownAlert.h>

#import <SystemKit/OSEScreen.h>
#import <SystemKit/OSEDisplay.h>

#import <dispatch/dispatch.h>
#include <math.h>

#import "AppController.h"
#import "Display.h"

@implementation DisplayPrefs

//
#pragma mark - Init & protocol
//

- (id)init
{
  NSBundle *bundle;
  NSString *imagePath;

  self = [super init];

  bundle = [NSBundle bundleForClass:[self class]];
  imagePath = [bundle pathForResource:@"Monitor" ofType:@"tiff"];
  image = [[NSImage alloc] initWithContentsOfFile:imagePath];

  lastGoodResolution = [NSMutableDictionary new];

  return self;
}

- (void)dealloc
{
  NSLog(@"DisplayPrefs -dealloc");

  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [[NSDistributedNotificationCenter notificationCenterForType:GSPublicNotificationCenterType] removeObserver:self];

  [image release];

  [backlightTimer invalidate];
  [backlightTimer release];
  if (backlightQueue) {
    dispatch_release(backlightQueue);
  }

  [view release];
  [systemScreen release];
  [selectedDisplayName release];
  if (saveConfigTimer) {
    [saveConfigTimer release];
  }
  [lastGoodResolution release];
  [super dealloc];
}

- (void)awakeFromNib
{
  [view retain];
  [window release];

  systemScreen = [OSEScreen sharedScreen];
  [systemScreen retain];
  [systemScreen setUseAutosave:YES];

  // Setup NXNumericField float constraints
  [gammaField setMinimumValue:0.1];
  [gammaField setMaximumValue:2.0];
  [[gammaField formatter] setMinimumIntegerDigits:1];
  [[gammaField formatter] setMinimumFractionDigits:2];

  // Setup NXNumericField integer constraints
  [brightnessField setMinimumValue:0.5];
  [brightnessField setMaximumValue:100.0];

  // Rotation and reflection: item tags are RandR rotation bits
  [rotationBtn removeAllItems];
  [rotationBtn addItemWithTitle:NSLocalizedString(@"Standard", @"")];
  [[rotationBtn lastItem] setTag:RR_Rotate_0];
  [rotationBtn addItemWithTitle:NSLocalizedString(@"Rotate 90", @"")];
  [[rotationBtn lastItem] setTag:RR_Rotate_90];
  [rotationBtn addItemWithTitle:NSLocalizedString(@"Rotate 180", @"")];
  [[rotationBtn lastItem] setTag:RR_Rotate_180];
  [rotationBtn addItemWithTitle:NSLocalizedString(@"Rotate 270", @"")];
  [[rotationBtn lastItem] setTag:RR_Rotate_270];
  [rotationBtn setTarget:self];
  [rotationBtn setAction:@selector(rotationClicked:)];

  [reflectionBtn removeAllItems];
  [reflectionBtn addItemWithTitle:NSLocalizedString(@"Standard", @"")];
  [[reflectionBtn lastItem] setTag:0];
  [reflectionBtn addItemWithTitle:NSLocalizedString(@"Reflect X", @"")];
  [[reflectionBtn lastItem] setTag:RR_Reflect_X];
  [reflectionBtn addItemWithTitle:NSLocalizedString(@"Reflect Y", @"")];
  [[reflectionBtn lastItem] setTag:RR_Reflect_Y];
  [reflectionBtn setTarget:self];
  [reflectionBtn setAction:@selector(rotationClicked:)];

  backlightQueue = dispatch_queue_create("ns.preferences.display.backlight", DISPATCH_QUEUE_SERIAL);

  [monitorsList loadColumnZero];
  [self selectFirstEnabledMonitor];

  // Follow backlight changes made with the brightness keys
  backlightTimer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                    target:self
                                                  selector:@selector(updateBacklightSlider)
                                                  userInfo:nil
                                                   repeats:YES];
  [backlightTimer retain];

  // Desktop background
  CGFloat red, green, blue;
  if ([systemScreen backgroundColorRed:&red green:&green blue:&blue] == YES) {
    desktopBackground = [NSColor colorWithDeviceRed:red green:green blue:blue alpha:1.0];
    [colorBtn setColor:desktopBackground];
    [systemScreen setBackgroundColorRed:red green:green blue:blue];
  }

  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(screenDidUpdate:)
                                               name:OSEScreenDidUpdateNotification
                                             object:systemScreen];
  [[NSDistributedNotificationCenter notificationCenterForType:GSPublicNotificationCenterType]
      addObserver:self
         selector:@selector(screenDidChange:)
             name:OSEScreenDidChangeNotification
           object:nil];
}

- (NSView *)view
{
  if (view == nil) {
    if (![NSBundle loadNibNamed:@"Display" owner:self]) {
      NSLog(@"Display.preferences: Could not load NIB, aborting.");
      return nil;
    }
  }

  return view;
}

- (NSString *)buttonCaption
{
  return @"Display Preferences";
}

- (NSImage *)buttonImage
{
  return image;
}

//
#pragma mark - Helper methods
//
- (void)fillRateButton
{
  NSString *resBtnTitle;
  NSString *rateTitle;
  NSString *resolutionTitle;
  NSDictionary *res;
  double rateValue = 0.0;
  NSString *rateFormat = @"%.2f Hz";

  [rateBtn removeAllItems];

  // Fill the buttion with items
  resBtnTitle = [resolutionBtn titleOfSelectedItem];
  for (res in [selectedDisplay allResolutions]) {
    resolutionTitle = [res objectForKey:OSEDisplayResolutionNameKey];
    if ([resolutionTitle isEqualToString:resBtnTitle]) {
      rateValue = [[res objectForKey:OSEDisplayResolutionRateKey] doubleValue];
      rateTitle = [NSString stringWithFormat:rateFormat, rateValue];
      [rateBtn addItemWithTitle:rateTitle];
      [[rateBtn itemWithTitle:rateTitle] setRepresentedObject:res];
    }
  }
}

- (void)updateRateButton
{
  NSString *rateTitle;

  if ([[rateBtn itemArray] count] == 1) {
    [rateBtn setEnabled:NO];
  } else {
    rateTitle = [NSString stringWithFormat:@"%.2f Hz", selectedDisplay.activeRate];
    [rateBtn selectItemWithTitle:rateTitle];
    [rateBtn setEnabled:YES];
  }  
}

- (void)setResolution
{
  NSDictionary *activeResolution;
  // NSString *resolutionTitle;
  NSDictionary *targetResolution = [[rateBtn selectedCell] representedObject];
  NSString *targetResolutionTitle = nil;
  NSString *lastGoodResolutionTitle = nil;

  if (targetResolution == nil) {
    NSLog(@"%s - resolution dictionary is nil! Resolution button is %@", __func__,
          [resolutionBtn title]);
    return;
  }

  // Nothing to do if the display already uses this resolution and rate
  activeResolution = [selectedDisplay activeResolution];
  targetResolutionTitle = [targetResolution objectForKey:OSEDisplayResolutionNameKey];
  lastGoodResolutionTitle = [activeResolution objectForKey:OSEDisplayResolutionNameKey];
  if ([lastGoodResolutionTitle isEqualToString:targetResolutionTitle] &&
      fabs([[activeResolution objectForKey:OSEDisplayResolutionRateKey] doubleValue] -
           [[targetResolution objectForKey:OSEDisplayResolutionRateKey] doubleValue]) < 0.005) {
    return;
  }

  // Save current resolution
  // activeResolution = [selectedDisplay activeResolution];
  // NSLog(@"%s: saving last good resolution - %@", __func__,
  //       [activeResolution objectForKey:OSEDisplayResolutionNameKey]);
  // [lastGoodResolution setObject:[selectedDisplay activeResolution]
  //                        forKey:[selectedDisplay outputName]];

  // Set resolution only to active display.
  // Display activating implemented in 'Screen' Preferences' module.
  if ([selectedDisplay isActive]) {
    // NSLog(@"%s - %@", __func__, [[rateBtn selectedCell] representedObject]);
    [systemScreen setDisplay:selectedDisplay resolution:[[rateBtn selectedCell] representedObject]];
  }
}

- (void)selectFirstEnabledMonitor
{
  NSArray *cells = [[monitorsList matrixInColumn:0] cells];

  for (int i = 0; i < [cells count]; i++) {
    if ([[cells objectAtIndex:i] isEnabled] == YES) {
      [monitorsList selectRow:i inColumn:0];
      break;
    }
  }

  [self monitorsListClicked:monitorsList];
}

- (void)saveDisplayConfig
{
  NSLog(@"Display: save current Display.confg");
  [systemScreen saveCurrentDisplayLayout];
}

//
#pragma mark - Action methods
//
- (IBAction)monitorsListClicked:(id)sender
{
  // Check if really new selection was made
  selectedDisplay = [[sender selectedCell] representedObject];
  if (selectedDisplayName &&
      [selectedDisplayName isEqualToString:[selectedDisplay outputName]] != NO) {
    return;
  }
  ASSIGNCOPY(selectedDisplayName, [selectedDisplay outputName]);
  [self updateControls];
}

- (void)updateControls
{
  NSString *resolutionTitle;
  NSDictionary *activeResolution;
  Rotation rotation, supported;

  if (selectedDisplay == nil) {
    return;
  }
  // if (selectedDisplay == nil) {
  //   selectedDisplay = [[sender selectedCell] representedObject];
  //   selectedDisplayName = [selectedDisplay outputName];
  //   [lastGoodResolution setObject:[selectedDisplay activeResolution] forKey:selectedDisplayName];
  // } else {
  //   selectedDisplay = [[sender selectedCell] representedObject];
  //   if ([selectedDisplayName isEqualToString:[selectedDisplay outputName]] == NO) {
  //     selectedDisplayName = [selectedDisplay outputName];
  //     [lastGoodResolution setObject:[selectedDisplay activeResolution] forKey:selectedDisplayName];
  //   }
  // }
  NSLog(@"%s: selected monitor with title: %@", __func__, [selectedDisplay outputName]);

  // Resolution
  [resolutionBtn removeAllItems];
  for (NSDictionary *res in [selectedDisplay allResolutions]) {
    resolutionTitle = [res objectForKey:OSEDisplayResolutionNameKey];
    [resolutionBtn addItemWithTitle:resolutionTitle];
  }
  activeResolution = [selectedDisplay activeResolution];
  resolutionTitle = [activeResolution objectForKey:OSEDisplayResolutionNameKey];
  [resolutionBtn selectItemWithTitle:resolutionTitle];
  [lastGoodResolution setObject:activeResolution forKey:selectedDisplayName];
  NSLog(@"%s: last good reolution: %@", __func__, resolutionTitle);

  // Rate button filled here. Items tagged with resolution description object
  [self fillRateButton];
  [self updateRateButton];

  // Rotation and reflection
  supported = [selectedDisplay supportedRotations];
  rotation = [selectedDisplay rotation];
  [rotationBtn selectItemWithTag:(rotation & 0x0f)];
  [reflectionBtn selectItemWithTag:(rotation & (RR_Reflect_X | RR_Reflect_Y))];
  for (NSMenuItem *item in [rotationBtn itemArray]) {
    [item setEnabled:([item tag] & supported) ? YES : NO];
  }
  for (NSMenuItem *item in [reflectionBtn itemArray]) {
    [item setEnabled:([item tag] == 0 || ([item tag] & supported)) ? YES : NO];
  }
  [rotationBtn setEnabled:([selectedDisplay isActive] &&
                           (supported & (RR_Rotate_90 | RR_Rotate_180 | RR_Rotate_270)))];
  [reflectionBtn setEnabled:([selectedDisplay isActive] &&
                             (supported & (RR_Reflect_X | RR_Reflect_Y)))];

  if ([selectedDisplay isGammaSupported] == YES) {
    [gammaSlider setEnabled:YES];
    [gammaField setEnabled:YES];
    // Contrast
    NSString *gammaString = [NSString stringWithFormat:@"%.2f", [selectedDisplay gamma]];
    [gammaSlider setFloatValue:[gammaString floatValue]];
    [gammaField setStringValue:gammaString];
  } else {
    [gammaSlider setEnabled:NO];
    [gammaField setEnabled:NO];
  }

  // Brightness: backlight of builtin panels, gamma brightness of others
  if ([selectedDisplay hasBacklight] || [selectedDisplay isGammaSupported]) {
    CGFloat brightness = [selectedDisplay hasBacklight] ? [selectedDisplay backlightBrightness]
                                                         : [selectedDisplay gammaBrightness];
    [brightnessSlider setEnabled:YES];
    [brightnessField setEnabled:YES];
    [brightnessSlider setFloatValue:brightness * 100];
    [brightnessField setStringValue:[NSString stringWithFormat:@"%.0f", brightness * 100]];
  } else {
    [brightnessSlider setEnabled:NO];
    [brightnessField setEnabled:NO];
  }
}

// Brightness keys change the backlight behind our back: follow them.
- (void)updateBacklightSlider
{
  CGFloat brightness;
  NSEvent *event;

  if (selectedDisplay == nil || [[view window] isVisible] == NO ||
      [selectedDisplay hasBacklight] == NO) {
    return;
  }
  // Don't fight the user dragging the slider
  event = [NSApp currentEvent];
  if (event && ([event type] == NSLeftMouseDragged || [event type] == NSLeftMouseDown)) {
    return;
  }
  brightness = [selectedDisplay backlightBrightness] * 100;
  if (brightness >= 0 && fabs(brightness - [brightnessSlider floatValue]) >= 0.5) {
    [brightnessSlider setFloatValue:brightness];
    [brightnessField setStringValue:[NSString stringWithFormat:@"%.0f", brightness]];
  }
}

- (void)setBrightness:(CGFloat)value
{
  OSEDisplay *display = selectedDisplay;

  if ([display hasBacklight]) {
    // Serial queue: quick slider moves arrive in order
    dispatch_async(backlightQueue, ^{
      [display setBacklightBrightness:value];
    });
  } else {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
      [display setGammaBrightness:value];
    });
  }
}

- (IBAction)resolutionClicked:(id)sender
{
  [self fillRateButton];
  [self setResolution];
  [self updateRateButton];
}

- (IBAction)rateClicked:(id)sender
{
  [self setResolution];
}

- (IBAction)sliderMoved:(id)sender
{
  CGFloat value = [sender floatValue];

  if (saveConfigTimer && [saveConfigTimer isValid]) {
    [saveConfigTimer invalidate];
  }
  saveConfigTimer = [NSTimer scheduledTimerWithTimeInterval:2
                                                     target:self
                                                   selector:@selector(saveDisplayConfig)
                                                   userInfo:nil
                                                    repeats:NO];
  [saveConfigTimer retain];

  if (sender == gammaSlider) {
    // NSLog(@"Gamma slider moved");
    [gammaField setStringValue:[NSString stringWithFormat:@"%.2f", value]];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
      [selectedDisplay setGamma:value];
    });
  } else if (sender == brightnessSlider) {
    [brightnessField setIntValue:[sender intValue]];
    [self setBrightness:value / 100];
  } else {
    NSLog(@"Unknown slider moved");
  }
}

- (IBAction)rotationClicked:(id)sender
{
  Rotation oldRotation = [selectedDisplay rotation];
  Rotation newRotation = [[rotationBtn selectedItem] tag] | [[reflectionBtn selectedItem] tag];
  NXTCountdownAlert *alert;

  if (selectedDisplay == nil || newRotation == oldRotation) {
    return;
  }
  [systemScreen setDisplay:selectedDisplay rotation:newRotation];

  alert = [[NXTCountdownAlert alloc]
        initWithTitle:NSLocalizedString(@"Display rotation", @"")
              message:NSLocalizedString(@"Do you want to keep the current display rotation?\n"
                                         "It will be reverted in %i seconds.", @"")
        defaultButton:NSLocalizedString(@"Revert", @"")
      alternateButton:NSLocalizedString(@"Keep", @"")
          otherButton:nil];
  [alert setCountDownPeriod:10];
  if ([alert runModal] == NSAlertDefaultReturn) {
    // The screen resources were reloaded: find the display again
    OSEDisplay *display = [systemScreen displayWithName:selectedDisplayName];
    [systemScreen setDisplay:display rotation:oldRotation];
  }
  [alert release];

  selectedDisplay = [systemScreen displayWithName:selectedDisplayName];
  [self updateControls];
}

- (IBAction)backgroundChanged:(id)sender
{
  NSColor *color = [sender color];
  NSColor *rgbColor = [color colorUsingColorSpaceName:NSDeviceRGBColorSpace];

  // NSLog(@"Display: backgroundChanged: %@", [sender className]);
  if ([systemScreen setBackgroundColorRed:[rgbColor redComponent]
                                    green:[rgbColor greenComponent]
                                     blue:[rgbColor blueComponent]] == YES) {
    OSEDefaults *defs = [OSEDefaults globalUserDefaults];
    NSDictionary *dBack;

    dBack = @{
      @"Red" : [NSNumber numberWithFloat:[color redComponent]],
      @"Green" : [NSNumber numberWithFloat:[color greenComponent]],
      @"Blue" : [NSNumber numberWithFloat:[color blueComponent]],
      @"Alpha" : [NSNumber numberWithFloat:1.0]
    };
    [defs setObject:dBack forKey:OSEDesktopBackgroundColor];
  }
}

//
#pragma mark - Browser delegate (monitors list)
//
- (NSString *)browser:(NSBrowser *)sender titleOfColumn:(NSInteger)column
{
  if (column > 0)
    return @"";

  return NSLocalizedString(@"Monitors", @"");
}

- (void)browser:(NSBrowser *)sender
    createRowsForColumn:(NSInteger)column
               inMatrix:(NSMatrix *)matrix
{
  NSBrowserCell *bc;

  if (column > 0)
    return;

  for (OSEDisplay *d in [systemScreen connectedDisplays]) {
    [matrix addRow];
    bc = [matrix cellAtRow:[matrix numberOfRows] - 1 column:0];
    [bc setTitle:[d outputName]];
    [bc setRepresentedObject:d];
    [bc setLeaf:YES];
    [bc setRefusesFirstResponder:YES];
    [bc setEnabled:[d isActive]];
  }
}

//
#pragma mark - TextField Delegate
//
- (void)controlTextDidEndEditing:(NSNotification *)aNotification
{
  id tf = [aNotification object];
  CGFloat value = [tf floatValue];

  NSLog(@"Display set gamma: %f", value);

  if (tf == gammaField) {
    [gammaSlider setFloatValue:value];
    [selectedDisplay setGamma:value];
    [tf setFloatValue:value];
  } else if (tf == brightnessField) {
    if ([selectedDisplay hasBacklight]) {
      if (value < 1) value = 1;
      if (value > 100) value = 100;
      [self setBrightness:value / 100];
    } else {
      [selectedDisplay setGammaBrightness:value / 100];
      value = [selectedDisplay gammaBrightness] * 100;
    }
    [brightnessSlider setFloatValue:value];
    // [tf setIntValue:[strVal intValue]];
    [tf setFloatValue:value];
  }

  // Changes to gamma is not generate XRRScreenChangeNotify event.
  // That's why saving display configuration is here.
  [systemScreen saveCurrentDisplayLayout];
}

// Notifications
- (void)screenDidUpdate:(NSNotification *)aNotif
{
  NSLog(@"%s: XRandR screen resources was updated, refreshing...", __func__);
  [monitorsList reloadColumn:0];
  // Display objects were recreated: refresh the controls of the same monitor
  [selectedDisplayName release];
  selectedDisplayName = nil;
  [self selectFirstEnabledMonitor];
}

- (void)screenDidChange:(NSNotification *)aNotif
{
  NXTCountdownAlert *alert;
  NSDictionary *oldResolution = [lastGoodResolution objectForKey:[selectedDisplay outputName]];
  NSDictionary *activeResolution = [selectedDisplay activeResolution];

  NSLog(@"%s: Received ScreenDidChange notification", __func__);

  if ([[activeResolution objectForKey:OSEDisplayResolutionNameKey]
          isEqualToString:[oldResolution objectForKey:OSEDisplayResolutionNameKey]] != NO) {
    NSLog(@"%s: Resolution has been reverted to last good. Keep it!", __func__);
    return;
  }

    alert = [[NXTCountdownAlert alloc]
          initWithTitle:NSLocalizedString(@"Display resolution", @"")
                message:NSLocalizedString(@"Do you want to keep current display resolution?\n"
                                           "Resolution will be reverted in %i seconds.", @"")
          defaultButton:NSLocalizedString(@"Revert", @"")
        alternateButton:NSLocalizedString(@"Keep", @"")
            otherButton:nil];
  [alert setCountDownPeriod:5];

  if ([alert runModal] == NSAlertDefaultReturn) {
    NSDictionary *goodResolution = [lastGoodResolution objectForKey:[selectedDisplay outputName]];
    NSLog(@"%s: %@ goodResolution: %@", __func__, [selectedDisplay outputName], lastGoodResolution);
    if (goodResolution) {
      NSLog(@"Revert resoltuion to previous - %@.", goodResolution);
      [systemScreen setDisplay:selectedDisplay resolution:goodResolution];
    } else {
      NSLog(@"%s: PROBLEM: can't revert to previous resolution - it's nil", __func__);
    }
  } else {
    NSLog(@"Keep current resoltuion.");
  }
  [alert release];
}


@end
