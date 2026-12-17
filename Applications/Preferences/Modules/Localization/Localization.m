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

#import <Foundation/Foundation.h>

#import <AppKit/NSApplication.h>
#import <AppKit/NSNibLoading.h>
#import <AppKit/NSScrollView.h>
#import <AppKit/NSScroller.h>
#import <AppKit/NSTableView.h>
#import <AppKit/NSTableColumn.h>
#import <AppKit/NSPasteboard.h>

#import "Localization.h"

@implementation Localization

static NSBundle                 *bundle = nil;
static NSUserDefaults           *defaults = nil;
static NSMutableDictionary      *domain = nil;

- (id)init
{
  self = [super init];
  
  defaults = [NSUserDefaults standardUserDefaults];
  domain = [[defaults persistentDomainForName:NSGlobalDomain] mutableCopy];

  bundle = [NSBundle bundleForClass:[self class]];
  NSString *imagePath = [bundle pathForResource:@"Localization" ofType:@"tiff"];
  image = [[NSImage alloc] initWithContentsOfFile:imagePath];

  [self readUserDefaults];

  return self;
}

- (void)dealloc
{
  NSLog(@"Localization - dealloc");
  [domain dealloc];
  [image release];
  if (view) [view release];
  
  [super dealloc];
}

// Languages = NSLanguages = (English, Esperanto, ...)
// Text Encoding = GNUSTEP_STRING_ENCODING = NSUTF8StringEncoding
// Measurement Unit = NSMeasurementUnit (Centimeters, Inches, Points, Picas)
- (void)readUserDefaults
{
  id value = nil;
  BOOL isSyncDomain = NO;

  languages = [domain objectForKey:@"NSLanguages"];
  if (!languages
      || ![languages isKindOfClass:[NSArray class]]
      || [languages count] < 1)
    {
      NSString *lPath = [bundle pathForResource:@"languages" ofType:@"list"];
      
      languages = [[NSArray alloc] initWithContentsOfFile:lPath];
      [domain setObject:languages forKey:@"NSLanguages"];
      isSyncDomain = YES;
    }

  value = [domain objectForKey:@"NSMeasurementUnit"];
  if (!value || ![value isKindOfClass:[NSString class]])
    {
      [domain setObject:@"Centimeters" forKey:@"NSMeasurementUnit"];
      isSyncDomain = YES;
    }

  if (isSyncDomain == YES)
    {
      [defaults setPersistentDomain:domain forName:@"NSGlobalDomain"];
      [defaults synchronize];
    }
}

/* NEXTSPACE-J: the Text Encoding pop-up did nothing (NEXTSPACE-J runs in
   UTF-8 only, GNUSTEP_STRING_ENCODING is not a user default): hide its box
   and let the Language box (above it) take the room. */
static NSBox *enclosingBox(NSView *v)
{
  while (v != nil && ![v isKindOfClass:[NSBox class]]) {
    v = [v superview];
  }
  return (NSBox *)v;
}

- (void)_hideTextEncoding
{
  NSBox *encBox = enclosingBox(encodingBtn);
  NSBox *langBox = enclosingBox(languageScrollView);
  NSRect frame;
  CGFloat delta;

  if (encBox == nil || langBox == nil || encBox == langBox) {
    [encodingBtn setHidden:YES];
    return;
  }
  [encBox setHidden:YES];

  delta = NSMinY([langBox frame]) - NSMinY([encBox frame]);
  if (delta <= 0) {
    return;
  }
  // The list grows, the hint under it stays at the bottom
  for (NSView *v in [[langBox contentView] subviews]) {
    if (v == languageScrollView) {
      [v setAutoresizingMask:NSViewHeightSizable];
    } else if (NSMinY([v frame]) < NSMinY([languageScrollView frame])) {
      [v setAutoresizingMask:NSViewMaxYMargin];
    } else {
      [v setAutoresizingMask:NSViewMinYMargin];
    }
  }
  [[langBox contentView] setAutoresizesSubviews:YES];
  frame = [langBox frame];
  frame.origin.y -= delta;
  frame.size.height += delta;
  [langBox setFrame:frame];
}

- (void)awakeFromNib
{
  [view retain];
  [window release];

  /* Language */
  {
    [languageScrollView setHasVerticalScroller:YES];
    [languageScrollView setBorderType:NSBezelBorder];
  
    NSRect lsvFrame = [languageScrollView frame];
    languageList = [[LanguageList alloc] initWithFrame:NSMakeRect(0,0,100,100)];
    [languageList loadRowsFromArray:languages];
    [languageList setCellSize:NSMakeSize(lsvFrame.size.width-24, 17)];
    [languageList setScrollView:languageScrollView];
    [languageList setTarget:self];
    [languageList setAction:@selector(languageListChanged)];
  
    [languageScrollView setDocumentView:languageList];
    [languageScrollView setLineScroll:17.0];
    [languageList release];
  }

  [self _hideTextEncoding];

  /* NEXTSPACE-J: the nib gives the examples Helvetica, which lacks the
     Japanese of the formats (年, 月, 曜日, the currency): the system font */
  for (NSTextField *field in @[ dateExample, shortDateExample, timeExample, timeDateExample,
                                shortTimeDateExample, numbersExample ]) {
    [field setFont:[NSFont systemFontOfSize:[[field font] pointSize]]];
  }

  /* Date & Time examples*/
  NSCalendarDate  *cDate = [NSCalendarDate date];
  NSString        *format;

  format = [defaults objectForKey:NSDateFormatString];
  [dateExample setStringValue:[cDate descriptionWithCalendarFormat:format]];
  
  format = [defaults objectForKey:NSShortDateFormatString];
  [shortDateExample setStringValue:[cDate descriptionWithCalendarFormat:format]];

  format = [defaults objectForKey:NSTimeFormatString];
  [timeExample setStringValue:[cDate descriptionWithCalendarFormat:format]];

  format = [defaults objectForKey:NSTimeDateFormatString];
  [timeDateExample setStringValue:[cDate descriptionWithCalendarFormat:format]];
  
  format = [defaults objectForKey:NSShortTimeDateFormatString];
  [shortTimeDateExample
    setStringValue:[cDate descriptionWithCalendarFormat:format]];

  /* Numbers & Currency example*/
  format = [defaults objectForKey:@"NSPositiveCurrencyFormatString"];
  [numbersExample setStringValue:format];

  /* Measurement Units: the item titles are the defaults values, shown
     translated */
  for (NSMenuItem *item in [unitsBtn itemArray]) {
    [item setRepresentedObject:[item title]];
    [item setTitle:[[NSBundle mainBundle] localizedStringForKey:[item title]
                                                          value:nil
                                                          table:nil]];
  }
  {
    NSInteger idx = [unitsBtn indexOfItemWithRepresentedObject:
                                  [domain objectForKey:@"NSMeasurementUnit"]];
    if (idx >= 0) {
      [unitsBtn selectItemAtIndex:idx];
    }
  }
}

- (NSView *)view
{
  if (view == nil)
    {
      if (![NSBundle loadNibNamed:@"Localization" owner:self])
        {
          NSLog (@"Localization.preferences: Could not load nib, aborting.");
          return nil;
        }
    }
  
  return view;
}

- (NSString *)buttonCaption
{
  return @"Localization Preferences";
}

- (NSImage *)buttonImage
{
  return image;
}

// Actions
- (void)updateFormatExamples
{
  /* Date & Time examples*/
  NSCalendarDate  *cDate = [NSCalendarDate date];
  NSString        *format;

  [NSUserDefaults resetStandardUserDefaults];
  defaults = [NSUserDefaults standardUserDefaults];

  format = [defaults objectForKey:NSDateFormatString];
  [dateExample setStringValue:[cDate descriptionWithCalendarFormat:format]];
  
  format = [defaults objectForKey:NSShortDateFormatString];
  [shortDateExample setStringValue:[cDate descriptionWithCalendarFormat:format]];

  format = [defaults objectForKey:NSTimeFormatString];
  [timeExample setStringValue:[cDate descriptionWithCalendarFormat:format]];

  format = [defaults objectForKey:NSTimeDateFormatString];
  [timeDateExample setStringValue:[cDate descriptionWithCalendarFormat:format]];
  
  format = [defaults objectForKey:NSShortTimeDateFormatString];
  [shortTimeDateExample
    setStringValue:[cDate descriptionWithCalendarFormat:format]];

  /* Numbers & Currency example*/
  format = [defaults objectForKey:@"NSPositiveCurrencyFormatString"];
  [numbersExample setStringValue:format];
}

- (void)languageListChanged
{
  // NSLog(@"Localization-languageListChanged: %@", [languageList arrayFromRows]);
  languages = [languageList arrayFromRows];
  [domain setObject:languages forKey:@"NSLanguages"];
  [defaults setPersistentDomain:domain forName:@"NSGlobalDomain"];
  [defaults synchronize];
  [self updateFormatExamples];
}

- (void)measurementUnitChanged:(id)sender
{
  [domain setObject:[[unitsBtn selectedItem] representedObject] forKey:@"NSMeasurementUnit"];
  [defaults setPersistentDomain:domain forName:@"NSGlobalDomain"];
  [defaults synchronize];
}

@end
