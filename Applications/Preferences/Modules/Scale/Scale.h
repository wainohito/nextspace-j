/* -*- mode: objc -*- */
//
// Project: Preferences
//
// NEXTSPACE-J: the scale factor (GSScaleFactor) for high resolution screens.
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//

#import <AppKit/AppKit.h>
#import <Preferences.h>

@interface ScalePrefs : NSObject <PrefsModule>
{
  NSView *view;
  NSView *frameView;  // the module's area in the window: view in its centre
  NSImage *image;
  NSSlider *slider;
  NSTextField *valueField;
  NSTextField *suggestionField;
  NSButton *suggestionButton;
  NSTextField *noteField;
  CGFloat suggested;
  CGFloat sessionScale;
}
@end
