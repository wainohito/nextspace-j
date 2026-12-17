/* -*- mode: objc -*- */
//
// Project: Preferences
//
// Copyright (C) 2014-2019 Sergii Stoian
// Copyright (C) 2022-2023 Andres Morales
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

#import "Calendar.h"

@implementation Calendar

- (void)dealloc
{
  [imageWeeks release];
  [imageWeeksMonday release];
  [imageDays release];
  [imageDaysH release];

  [super dealloc];
}

- (instancetype)initWithFrame:(NSRect)frameRect
{
  [super initWithFrame:frameRect];
  [self setDate:[NSCalendarDate now]];
  NSLog(@"First weekday: %lu", [[NSCalendar currentCalendar] firstWeekday]);
  return self;
}

- (NSInteger)_startWeekdayOfMonth
{
  NSCalendarDate *monthDate = [NSCalendarDate dateWithYear:[currentDate yearOfCommonEra]
                                                     month:[currentDate monthOfYear]
                                                       day:1
                                                      hour:0
                                                    minute:0
                                                    second:1
                                                  timeZone:[NSTimeZone localTimeZone]];
  NSInteger dayOfWeek = [monthDate dayOfWeek] + 1;

  if ([[NSCalendar currentCalendar] firstWeekday] == 2) { // Monday
    if (dayOfWeek == 1) {
      dayOfWeek = 7;
    } else {
      dayOfWeek -= 1;
    }
  }

  return dayOfWeek;
}

- (void)drawRect:(NSRect)rect
{
  NSBundle *bundle = [NSBundle bundleForClass:[self class]];

  // NEXTSPACE-J: loaded once (they were loaded again at every redraw)
  if (imageWeeks == nil) {
    imageWeeks = [[NSImage alloc] initWithContentsOfFile:[bundle pathForResource:@"weeks"
                                                                          ofType:@"tiff"]];
    imageWeeksMonday = [[NSImage alloc] initWithContentsOfFile:[bundle pathForResource:@"weeksMonday"
                                                                                ofType:@"tiff"]];
    imageDays = [[NSImage alloc] initWithContentsOfFile:[bundle pathForResource:@"days"
                                                                         ofType:@"tiff"]];
    imageDaysH = [[NSImage alloc] initWithContentsOfFile:[bundle pathForResource:@"daysH"
                                                                          ofType:@"tiff"]];
  }

  if (imageWeeks) {
    NSInteger first = [self _startWeekdayOfMonth] - 1;

    [imageWeeks compositeToPoint:NSMakePoint(0, 0) operation:NSCompositeSourceOver];
    if ([[NSCalendar currentCalendar] firstWeekday] == 2) {
      [imageWeeksMonday
          compositeToPoint:NSMakePoint(0, imageWeeks.size.height - imageWeeksMonday.size.height)
                 operation:NSCompositeSourceOver];
    }

    /* NEXTSPACE-J: every day of the month (the old loop left out the last
       day when it began a row: January 2027 had no 31st).  The day
       images hold 1-31 in rows of 7 cells of 17x13 pixels; on screen a
       day is 18 pixels wide and a week 16 pixels high. */
    for (NSUInteger day = 1; day <= numberOfDaysInMonth; day++) {
      NSInteger idx = first + (day - 1);
      NSRect from = NSMakeRect(((day - 1) % 7) * 17, 91 - ((day - 1) / 7) * 13, 17, 13);
      NSPoint to = NSMakePoint((idx % 7) * 18 + 1, 82 - (idx / 7) * 16);

      [([currentDate dayOfMonth] == day) ? imageDaysH : imageDays drawAtPoint:to
                                                                       fromRect:from
                                                                      operation:NSCompositeSourceOver
                                                                       fraction:1.0];
    }
  } else {
    [[NSColor redColor] set];
    NSLog(@"Image not found");
  }
}

- (void)setDate:(NSCalendarDate *)date
{
  ASSIGN(currentDate, date);
  numberOfDaysInMonth = [date lastDayOfGregorianMonth:[date monthOfYear] year:[date yearOfCommonEra]];
  [self setNeedsDisplay:YES];
}

- (NSCalendarDate *)date
{
  return currentDate;
}

- (void)setTarget:(id)anObject
{
  target = anObject;
}

- (void)setAction:(SEL)aSelector
{
  action = aSelector;
}

- (void)setEnabled:(BOOL)flag
{
  enabled = flag;
}

- (BOOL)isEnabled
{
  return enabled;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
  return YES;
}

// The day under the point: the same places as -drawRect: draws them
- (NSInteger)_dayAtPoint:(NSPoint)p
{
  NSInteger first = [self _startWeekdayOfMonth] - 1;

  for (NSUInteger day = 1; day <= numberOfDaysInMonth; day++) {
    NSInteger idx = first + (day - 1);
    NSRect cell = NSMakeRect((idx % 7) * 18 + 1, 82 - (idx / 7) * 16, 17, 13);
    if (NSPointInRect(p, NSInsetRect(cell, -0.5, -1.5))) {
      return day;
    }
  }
  return 0;
}

- (void)mouseDown:(NSEvent *)event
{
  NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
  NSInteger day;

  if (!enabled) {
    return;
  }
  day = [self _dayAtPoint:p];
  if (day < 1 || day == (NSInteger)[currentDate dayOfMonth]) {
    return;
  }
  [self setDate:[NSCalendarDate dateWithYear:[currentDate yearOfCommonEra]
                                       month:[currentDate monthOfYear]
                                         day:day
                                        hour:[currentDate hourOfDay]
                                      minute:[currentDate minuteOfHour]
                                      second:[currentDate secondOfMinute]
                                    timeZone:[currentDate timeZone]]];
  if (target && action) {
    [NSApp sendAction:action to:target from:self];
  }
}

@end
