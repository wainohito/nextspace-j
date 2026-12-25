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

#import "Date.h"

@interface Date () <NSTextFieldDelegate>
- (void)_arrangeTimeZoneViews;
- (void)_fillTimeZonePopUp;
- (void)_updateNTPStatus;
- (void)_findManualSetButtons;
- (void)_setManualEnabled:(BOOL)flag;
- (void)_showNow;
- (void)_showCalendarDate:(NSCalendarDate *)date;
@end

@implementation Date

- (id)init
{
  NSString *imagePath;
  NSBundle *bundle;

  self = [super init];

  bundle = [NSBundle bundleForClass:[self class]];
  imagePath = [bundle pathForResource:@"Date" ofType:@"tiff"];
  image = [[NSImage alloc] initWithContentsOfFile:imagePath];

  defaults = [OSEDefaults globalUserDefaults];

  return self;
}

- (void)dealloc
{
  NSLog(@"Date -dealloc");
  [image release];

  if (view) {
    [view release];
  }
  [ntpTimer invalidate];
  [clockTimer invalidate];

  [super dealloc];
}

- (void)awakeFromNib
{
  NSDictionary *cvdisplayRects;
  NSCalendarDate *nowDate = [NSCalendarDate now];

  [view retain];
  [window release];

  // Clock view
  cvdisplayRects = @{
    @"DayOfWeek" : NSStringFromRect(NSMakeRect(14, 33, 33, 6)),
    @"Day" : NSStringFromRect(NSMakeRect(14, 15, 33, 17)),
    @"Month" : NSStringFromRect(NSMakeRect(14, 9, 31, 6)),
    @"Time" : NSStringFromRect(NSMakeRect(5, 46, 53, 11))
  };
  [clockView setTileImage:[NSImage imageNamed:@"ClockViewTile"]];
  [clockView setDisplayRects:cvdisplayRects];
  [clockView setYearVisible:NO];
  [clockView setCalendarDate:nowDate];

  [hour24Button setIntValue:[clockView is24HourFormat] ? 1 : 0];

  [timeField
      setStringValue:[NSString stringWithFormat:@"%02lu:%02lu:%02lu", nowDate.hourOfDay,
                                                nowDate.minuteOfHour, nowDate.secondOfMinute]];
  /* NEXTSPACE-J: the nib's Times lacks the Japanese month names ("12月"):
     a CJK serif of the same size */
  {
    NSFont *font = [NSFont fontWithName:@"NotoSerifCJKjp-Regular"
                                   size:[[monthField font] pointSize]];
    if (font == nil) {
      font = [NSFont systemFontOfSize:[[monthField font] pointSize]];
    }
    [monthField setFont:font];
    [yearField setFont:font];
  }
  [monthField setStringValue:[nowDate descriptionWithCalendarFormat:@"%B"]];
  [yearField setStringValue:[nowDate descriptionWithCalendarFormat:@"%Y"]];

  [calendarView setDate:nowDate];
  [calendarView setTarget:self];
  [calendarView setAction:@selector(calendarClicked:)];

  [self _arrangeTimeZoneViews];
  [self _fillTimeZonePopUp];
  [self _findManualSetButtons];
  [self _updateNTPStatus];
  clockTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                target:self
                                              selector:@selector(_clockTimerFired:)
                                              userInfo:nil
                                               repeats:YES];
  ntpTimer = [NSTimer scheduledTimerWithTimeInterval:5.0
                                              target:self
                                            selector:@selector(_ntpTimerFired:)
                                            userInfo:nil
                                             repeats:YES];
}

/* NEXTSPACE-J: the nib had the map 1:1 in a scroll view that showed a third
   of the world and did nothing.  Show the whole map (a click picks a time
   zone) and, under it, the time synchronization (NTP).  Done here, not in
   the nib: Japanese.lproj/Date.gorm is generated from the English one. */
- (void)_arrangeTimeZoneViews
{
  NSPopUpButton *popup = timeZoneRegionSelectorPopUpButton;
  NSScrollView *scrollView = nil;
  NSRect frame;
  CGFloat left = NSMinX([popup frame]);
  CGFloat width = NSWidth([view bounds]) - 4 - left;
  CGFloat mapHeight;

  for (NSView *v in [view subviews]) {
    if ([v isKindOfClass:[NSScrollView class]]) {
      scrollView = (NSScrollView *)v;
    }
  }

  // Pop-up: as wide as there is room for
  frame = [popup frame];
  frame.size.width = width;
  [popup setFrame:frame];

  // The whole world, scaled to the column (+2 pixels of bezel on each side)
  mapHeight = floor((width - 4) * 117.0 / 256.0) + 4;
  frame = NSMakeRect(left, NSMinY([popup frame]) - 5 - mapHeight, width, mapHeight);
  mapView = [[TimeView alloc] initWithFrame:frame];
  [scrollView removeFromSuperview];
  [view addSubview:mapView];
  [mapView release];
  [mapView setTarget:self];
  [mapView setAction:@selector(mapClicked:)];

  // Time synchronization: a switch and three lines of status
  frame = NSMakeRect(left, NSMinY([mapView frame]) - 22, width, 18);
  ntpButton = [[NSButton alloc] initWithFrame:frame];
  [ntpButton setButtonType:NSSwitchButton];
  [ntpButton setTitle:NSLocalizedString(@"Set Time Automatically (NTP)", @"")];
  [ntpButton setFont:[NSFont systemFontOfSize:12]];
  [ntpButton setTarget:self];
  [ntpButton setAction:@selector(changeNTP:)];
  [view addSubview:ntpButton];
  [ntpButton release];

  frame = NSMakeRect(left, 4, width, NSMinY([ntpButton frame]) - 6);
  ntpStatusField = [[NSTextField alloc] initWithFrame:frame];
  [ntpStatusField setEditable:NO];
  [ntpStatusField setSelectable:NO];
  [ntpStatusField setBezeled:NO];
  [ntpStatusField setBordered:NO];
  [ntpStatusField setDrawsBackground:NO];
  [ntpStatusField setFont:[NSFont systemFontOfSize:11]];
  [[ntpStatusField cell] setWraps:YES];
  [[ntpStatusField cell] setLineBreakMode:NSLineBreakByTruncatingTail];
  [view addSubview:ntpStatusField];
  [ntpStatusField release];
}

//
// Time synchronization (timedatectl, systemd-timesyncd)
//
// Runs a command and returns its output, nil if it failed.  Times in the
// output are in UTC (TZ=UTC), messages in English (LC_ALL=C).
- (NSString *)_outputOf:(NSString *)path arguments:(NSArray *)args
{
  NSTask *task = [NSTask new];
  NSPipe *pipe = [NSPipe pipe];
  NSMutableDictionary *env =
      [[[[NSProcessInfo processInfo] environment] mutableCopy] autorelease];
  NSData *data = nil;
  int status = -1;

  [env setObject:@"UTC" forKey:@"TZ"];
  [env setObject:@"C" forKey:@"LC_ALL"];
  [task setLaunchPath:path];
  [task setArguments:args];
  [task setEnvironment:env];
  [task setStandardOutput:pipe];
  [task setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [task launch];
    data = [[pipe fileHandleForReading] readDataToEndOfFile];
    [task waitUntilExit];
    status = [task terminationStatus];
  NS_HANDLER
    status = -1;
  NS_ENDHANDLER
  [task release];

  if (status != 0 || data == nil) {
    return nil;
  }
  return [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
}

// "Key=Value" lines -> dictionary
- (void)_addProperties:(NSString *)text to:(NSMutableDictionary *)props
{
  for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
    NSRange r = [line rangeOfString:@"="];
    if (r.location != NSNotFound && r.location > 0) {
      [props setObject:[line substringFromIndex:NSMaxRange(r)]
                forKey:[line substringToIndex:r.location]];
    }
  }
}

// When the last NTP answer arrived: NTPMessage={ ..., ReceiveTimestamp=Thu
// 2026-12-17 08:37:21 UTC, ... } (PacketCount=0: none yet)
- (NSCalendarDate *)_lastSyncDateFrom:(NSString *)message
{
  NSRange r = [message rangeOfString:@"ReceiveTimestamp="];
  NSArray *parts;
  NSCalendarDate *date;

  if (r.location == NSNotFound || [message rangeOfString:@"PacketCount=0,"].location != NSNotFound) {
    return nil;
  }
  message = [message substringFromIndex:NSMaxRange(r)];
  r = [message rangeOfString:@","];
  if (r.location != NSNotFound) {
    message = [message substringToIndex:r.location];
  }
  parts = [message componentsSeparatedByString:@" "];
  if ([parts count] < 4 || ![parts[3] isEqualToString:@"UTC"]) {
    return nil;
  }
  date = [NSCalendarDate
      dateWithString:[NSString stringWithFormat:@"%@ %@ +0000", parts[1], parts[2]]
      calendarFormat:@"%Y-%m-%d %H:%M:%S %z"];
  [date setTimeZone:[NSTimeZone defaultTimeZone]];
  return date;
}

- (void)_updateNTPStatus
{
  NSMutableDictionary *props = [NSMutableDictionary dictionary];
  NSMutableArray *lines = [NSMutableArray array];
  NSString *out;
  BOOL canNTP, ntpOn, synced;

  out = [self _outputOf:@"/usr/bin/timedatectl" arguments:@[ @"show" ]];
  if (out == nil) {
    [self _setManualEnabled:NO];
    [ntpButton setEnabled:NO];
    [ntpButton setState:NSOffState];
    [ntpStatusField setStringValue:NSLocalizedString(@"Time synchronization status is not available.", @"")];
    [view setNeedsDisplayInRect:[ntpStatusField frame]];
    return;
  }
  [self _addProperties:out to:props];
  canNTP = [props[@"CanNTP"] isEqualToString:@"yes"];
  ntpOn = [props[@"NTP"] isEqualToString:@"yes"];
  synced = [props[@"NTPSynchronized"] isEqualToString:@"yes"];

  [ntpButton setEnabled:canNTP];
  [ntpButton setState:(canNTP && ntpOn) ? NSOnState : NSOffState];
  // The time and date can be set by hand while NTP is off, and while it is
  // on but has not reached a server yet (no network, or a network that
  // wants a login first, where a wrong clock makes its page fail): the
  // helper turns NTP off for the change and on again.
  [self _setManualEnabled:!(canNTP && ntpOn && synced)];

  if (!canNTP) {
    [lines addObject:NSLocalizedString(@"No NTP service is installed.", @"")];
  } else if (!ntpOn) {
    [lines addObject:NSLocalizedString(@"Off: set the time by hand", @"")];
  } else if (synced) {
    [lines addObject:NSLocalizedString(@"Set by NTP (synchronized)", @"")];
  } else {
    [lines addObject:NSLocalizedString(@"Set by NTP (not synchronized yet)", @"")];
    [lines addObject:NSLocalizedString(@"Until then, the time can be set by hand.", @"")];
  }

  if (canNTP && ntpOn) {
    out = [self _outputOf:@"/usr/bin/timedatectl" arguments:@[ @"show-timesync" ]];
    if (out) {
      NSString *server;
      NSCalendarDate *last;

      [self _addProperties:out to:props];
      server = props[@"ServerName"];
      if ([server length] == 0) {
        server = props[@"ServerAddress"];
      }
      if ([server length] > 0) {
        [lines addObject:[NSString stringWithFormat:NSLocalizedString(@"Server: %@", @""), server]];
      }
      last = [self _lastSyncDateFrom:props[@"NTPMessage"]];
      if (last) {
        NSCalendarDate *now = [NSCalendarDate calendarDate];
        NSString *format = @"%H:%M:%S";
        [now setTimeZone:[NSTimeZone defaultTimeZone]];
        if ([last dayOfCommonEra] != [now dayOfCommonEra]) {
          format = @"%m/%d %H:%M";
        }
        [lines addObject:[NSString
                             stringWithFormat:NSLocalizedString(@"Last sync: %@", @""),
                                              [last descriptionWithCalendarFormat:format]]];
      }
    }
  }
  [ntpStatusField setStringValue:[lines componentsJoinedByString:@"\n"]];
  // No background: let the box behind wipe the old text (fewer lines)
  [view setNeedsDisplayInRect:[ntpStatusField frame]];
}

- (void)_ntpTimerFired:(NSTimer *)timer
{
  if ([view window] != nil) {
    [self _updateNTPStatus];
  }
}

// Same way as the time zone: timedated if polkit allows it, else the helper
// a passwordless sudo rule allows (Packaging/Sources/extra/).
- (void)changeNTP:(id)sender
{
  BOOL on = ([sender state] == NSOnState);
  NSArray *attempts = @[
    @[ @"/usr/bin/timedatectl",
       @[ @"--no-ask-password", @"set-ntp", on ? @"true" : @"false" ] ],
    @[ @"/usr/bin/sudo",
       @[ @"-n", @"/usr/NextSpace/bin/nextspace-timezone-helper", @"--ntp", on ? @"on" : @"off" ] ]
  ];
  BOOL done = NO;

  for (NSArray *cmd in attempts) {
    if ([self _outputOf:cmd[0] arguments:cmd[1]] != nil) {
      done = YES;
      break;
    }
  }
  if (!done) {
    NSRunAlertPanel(NSLocalizedString(@"Time Synchronization", @""),
                    on ? NSLocalizedString(@"Could not turn on time synchronization.", @"")
                       : NSLocalizedString(@"Could not turn off time synchronization.", @""),
                    NSLocalizedString(@"OK", @""), nil, nil);
  }
  [self _updateNTPStatus];
}

//
// Time zone
//
// GNUstep pop-up menus don't scroll, so offer one well-known zone per UTC
// offset (plus the current system zone) instead of the full tz database:
// the list and the cities' places on the map are in TimeView.m.

- (NSString *)_currentTimeZoneName
{
  NSString *link = [[NSFileManager defaultManager]
      pathContentOfSymbolicLinkAtPath:@"/etc/localtime"];
  NSRange r = [link rangeOfString:@"zoneinfo/"];

  if (r.location != NSNotFound) {
    return [link substringFromIndex:NSMaxRange(r)];
  }
  return [[NSTimeZone systemTimeZone] name];
}

- (NSString *)_titleForTimeZoneName:(NSString *)name
{
  NSTimeZone *tz = [NSTimeZone timeZoneWithName:name];
  NSInteger secs = [tz secondsFromGMT];
  NSInteger mins = labs(secs) / 60;

  // The city only (the pop-up must stay narrow): Asia/Tokyo -> Tokyo
  NSString *city = [[name lastPathComponent] stringByReplacingOccurrencesOfString:@"_"
                                                                        withString:@" "];

  return [NSString stringWithFormat:@"UTC%c%02ld:%02ld  %@", (secs < 0) ? '-' : '+',
                                    (long)(mins / 60), (long)(mins % 60), city];
}

- (void)_fillTimeZonePopUp
{
  NSPopUpButton *popup = timeZoneRegionSelectorPopUpButton;
  NSMutableArray *names = [NSMutableArray array];
  NSString *current = [self _currentTimeZoneName];

  if (popup == nil) {
    return;
  }
  for (NSString *name in [TimeView zoneNames]) {
    if ([NSTimeZone timeZoneWithName:name] != nil) {
      [names addObject:name];
    }
  }
  if (current && ![names containsObject:current] && [NSTimeZone timeZoneWithName:current]) {
    [names addObject:current];
  }
  [names sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
    NSInteger oa = [[NSTimeZone timeZoneWithName:a] secondsFromGMT];
    NSInteger ob = [[NSTimeZone timeZoneWithName:b] secondsFromGMT];
    if (oa != ob) {
      return (oa < ob) ? NSOrderedAscending : NSOrderedDescending;
    }
    return [a compare:b];
  }];

  [popup removeAllItems];
  for (NSString *name in names) {
    [popup addItemWithTitle:[self _titleForTimeZoneName:name]];
    [[popup lastItem] setRepresentedObject:name];
  }
  if (current) {
    NSInteger idx = [popup indexOfItemWithRepresentedObject:current];
    if (idx >= 0) {
      [popup selectItemAtIndex:idx];
    }
  }
  [popup setTarget:self];
  [popup setAction:@selector(selectRegionAction:)];
  [popup setToolTip:current];
  [mapView setSelectedZoneName:current];

  /* A readable size.  Preferences shrinks the font of a control whose
     text doesn't fit (the widest item counts for a pop-up): it had made
     this one 8 points.  Fit it here, at most down to 10 points. */
  {
    CGFloat size = 13;
    [popup setFont:[NSFont systemFontOfSize:size]];
    while ([[popup cell] cellSize].width > NSWidth([popup bounds]) && size > 10) {
      size -= 1;
      [popup setFont:[NSFont systemFontOfSize:size]];
    }
  }
}

// A click on the map: the zone of the nearest city
- (void)mapClicked:(id)sender
{
  NSString *name = [sender clickedZoneName];
  NSInteger idx = [timeZoneRegionSelectorPopUpButton indexOfItemWithRepresentedObject:name];

  if (idx < 0) {
    return;
  }
  [timeZoneRegionSelectorPopUpButton selectItemAtIndex:idx];
  [self selectRegionAction:timeZoneRegionSelectorPopUpButton];
}

- (NSView *)view
{
  if (view == nil) {
    if (![NSBundle loadNibNamed:@"Date" owner:self]) {
      NSLog(@"Date.preferences: Could not load NIB, aborting.");
      return nil;
    }
  }
  return view;
}

- (NSString *)buttonCaption
{
  return @"Date & Time Preferences";
}

- (NSImage *)buttonImage
{
  return image;
}

- (void)change24Hour:(id)sender
{
  BOOL flag = [sender integerValue] ? YES : NO;

  [defaults setBool:flag forKey:NXTClockView24HourFormat];
}

// The month and year arrows over the calendar (tags 0: month back, 1: year
// back, 2: month forward, 3: year forward).  The day is kept (the last
// day of a shorter month).
- (void)changeCalendarDate:(id)sender
{
  NSCalendarDate *now = [calendarView date];
  NSInteger year = [now yearOfCommonEra];
  NSInteger month = [now monthOfYear];
  NSInteger day = [now dayOfMonth];
  NSInteger last;
  NSCalendarDate *then;

  switch ([sender tag]) {
    case 0: month -= 1; break;
    case 1: year -= 1; break;
    case 2: month += 1; break;
    case 3: year += 1; break;
  }
  if (month < 1) {
    month = 12;
    year -= 1;
  } else if (month > 12) {
    month = 1;
    year += 1;
  }
  if (year < 1970 || year > 2099) {
    return;
  }
  last = [now lastDayOfGregorianMonth:month year:year];
  if (day > last) {
    day = last;
  }
  then = [NSCalendarDate dateWithYear:year month:month day:day
                                 hour:[now hourOfDay] minute:[now minuteOfHour]
                               second:[now secondOfMinute] timeZone:[now timeZone]];

  [self _showCalendarDate:then];
  if (manualEnabled) {
    manualEdited = YES;
  } else {
    calendarBrowsed = YES;
  }
}

- (void)_showCalendarDate:(NSCalendarDate *)date
{
  [monthField setStringValue:[date descriptionWithCalendarFormat:@"%B"]];
  [yearField setStringValue:[date descriptionWithCalendarFormat:@"%Y"]];
  [calendarView setDate:date];
}

//
// Setting the date and time by hand (NEXTSPACE-J)
//
// While NTP is on, the time field shows the time and the controls are
// grayed.  When it is off, the time field, its arrows (one step of the
// hour, minute or second the insertion point is in; minutes when the field
// isn't being edited) and a click on a day of the calendar choose the date
// and time, and Set sets the system clock (timedatectl set-time).

static void collectButtons(NSView *v, NSMutableArray *out)
{
  for (NSView *s in [v subviews]) {
    if ([s isKindOfClass:[NSButton class]]) {
      [out addObject:s];
    }
    collectButtons(s, out);
  }
}

- (void)_findManualSetButtons
{
  NSMutableArray *buttons = [NSMutableArray array];
  NSMutableArray *arrows = [NSMutableArray array];
  NSRect tf = [timeField convertRect:[timeField bounds] toView:nil];

  collectButtons(view, buttons);
  for (NSButton *b in buttons) {
    NSRect f;
    if (b == hour24Button || b == ntpButton || [b action] != NULL) {
      continue;
    }
    f = [b convertRect:[b bounds] toView:nil];
    // Under the time field, in its column
    if (NSMaxY(f) > NSMinY(tf) || NSMidX(f) < NSMinX(tf) - 10 || NSMidX(f) > NSMaxX(tf) + 10) {
      continue;
    }
    if ([[b title] length] > 0) {
      setButton = b;
    } else {
      [arrows addObject:b];
    }
  }
  [arrows sortUsingComparator:^NSComparisonResult(NSButton *a, NSButton *b) {
    return (NSMinX([a frame]) < NSMinX([b frame])) ? NSOrderedAscending : NSOrderedDescending;
  }];
  if ([arrows count] == 2) {
    timeDownButton = arrows[0];
    timeUpButton = arrows[1];
  }
  for (NSButton *b in @[ timeDownButton ?: (id)[NSNull null], timeUpButton ?: (id)[NSNull null] ]) {
    if ([b isKindOfClass:[NSButton class]]) {
      [b setTarget:self];
      [b setAction:@selector(stepTime:)];
      [b setRefusesFirstResponder:YES];
      [b setContinuous:YES];
      [b setPeriodicDelay:0.4 interval:0.1];
    }
  }
  [timeDownButton setToolTip:NSLocalizedString(@"Earlier (the hour, minute or second the cursor is in)", @"")];
  [timeUpButton setToolTip:NSLocalizedString(@"Later (the hour, minute or second the cursor is in)", @"")];
  [setButton setTarget:self];
  [setButton setAction:@selector(setDateAndTime:)];
  [setButton setRefusesFirstResponder:YES];
  [timeField setDelegate:self];
  timeComponent = 1;
}

- (void)_setManualEnabled:(BOOL)flag
{
  NSString *tip = nil;

  if (manualStateKnown && flag == manualEnabled) {
    return;
  }
  manualStateKnown = YES;
  manualEnabled = flag;
  // Back to today: a month looked at while NTP was on is not a choice
  calendarBrowsed = NO;

  if (!flag) {
    [timeField abortEditing];
    manualEdited = NO;
    tip = NSLocalizedString(@"The time is set automatically by NTP. Turn NTP off to set it by hand.", @"");
  }
  [timeField setEditable:flag];
  [timeField setSelectable:flag];
  [timeField setEnabled:flag];
  [timeDownButton setEnabled:flag];
  [timeUpButton setEnabled:flag];
  [setButton setEnabled:flag];
  [calendarView setEnabled:flag];
  [timeField setToolTip:tip];
  [setButton setToolTip:flag ? NSLocalizedString(@"Sets the system clock to this date and time", @"") : tip];
  [calendarView setToolTip:flag ? NSLocalizedString(@"Click a day to choose the date", @"") : nil];
  [self _showNow];
}

// The time field (and the calendar, unless another month is being looked
// at) follow the clock until the person changes them
- (void)_showNow
{
  NSCalendarDate *now = [NSCalendarDate calendarDate];

  [now setTimeZone:[NSTimeZone defaultTimeZone]];
  if (manualEdited) {
    return;
  }
  if ([timeField currentEditor] == nil) {
    [timeField setStringValue:[now descriptionWithCalendarFormat:@"%H:%M:%S"]];
  }
  if (!calendarBrowsed &&
      ([[calendarView date] dayOfCommonEra] != [now dayOfCommonEra] ||
       [[calendarView date] yearOfCommonEra] != [now yearOfCommonEra])) {
    [self _showCalendarDate:now];
  }
}

- (void)_clockTimerFired:(NSTimer *)timer
{
  if ([view window] != nil) {
    [self _showNow];
  }
}

- (void)controlTextDidBeginEditing:(NSNotification *)note
{
  if ([note object] == timeField) {
    manualEdited = YES;
  }
}

// "H:MM[:SS]" -> hour, minute, second; NO if it isn't a time
- (BOOL)_parseTime:(NSString *)text hour:(NSInteger *)h minute:(NSInteger *)m second:(NSInteger *)s
{
  NSArray *parts = [[text stringByTrimmingCharactersInSet:
                              [NSCharacterSet whitespaceCharacterSet]]
      componentsSeparatedByString:@":"];
  NSInteger v[3] = {0, 0, 0};
  NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];

  if ([parts count] < 2 || [parts count] > 3) {
    return NO;
  }
  for (NSUInteger i = 0; i < [parts count]; i++) {
    NSString *p = parts[i];
    if ([p length] < 1 || [p length] > 2 || [p rangeOfCharacterFromSet:nonDigits].location != NSNotFound) {
      return NO;
    }
    v[i] = [p integerValue];
  }
  if (v[0] > 23 || v[1] > 59 || v[2] > 59) {
    return NO;
  }
  *h = v[0];
  *m = v[1];
  *s = v[2];
  return YES;
}

- (void)stepTime:(id)sender
{
  NSText *editor = [timeField currentEditor];
  NSInteger t[3];
  NSInteger step = (sender == timeDownButton) ? -1 : 1;
  NSInteger mod[3] = {24, 60, 60};

  if (!manualEnabled) {
    return;
  }
  if (editor) {
    NSUInteger loc = [editor selectedRange].location;
    timeComponent = (loc < 3) ? 0 : (loc < 6) ? 1 : 2;
  }
  if (![self _parseTime:[timeField stringValue] hour:&t[0] minute:&t[1] second:&t[2]]) {
    NSCalendarDate *now = [NSCalendarDate calendarDate];
    [now setTimeZone:[NSTimeZone defaultTimeZone]];
    t[0] = [now hourOfDay];
    t[1] = [now minuteOfHour];
    t[2] = [now secondOfMinute];
  }
  t[timeComponent] = (t[timeComponent] + step + mod[timeComponent]) % mod[timeComponent];
  manualEdited = YES;
  [timeField setStringValue:[NSString stringWithFormat:@"%02ld:%02ld:%02ld", (long)t[0],
                                                        (long)t[1], (long)t[2]]];
  editor = [timeField currentEditor];
  if (editor) {
    [editor setSelectedRange:NSMakeRange(timeComponent * 3, 2)];
  }
}

- (void)calendarClicked:(id)sender
{
  manualEdited = YES;
  [monthField setStringValue:[[calendarView date] descriptionWithCalendarFormat:@"%B"]];
  [yearField setStringValue:[[calendarView date] descriptionWithCalendarFormat:@"%Y"]];
}

// Runs a command (in the system's time zone: no TZ); YES if it succeeded
- (BOOL)_run:(NSString *)path arguments:(NSArray *)args
{
  NSTask *task = [NSTask new];
  NSMutableDictionary *env =
      [[[[NSProcessInfo processInfo] environment] mutableCopy] autorelease];
  int status = -1;

  [env removeObjectForKey:@"TZ"];
  [task setLaunchPath:path];
  [task setArguments:args];
  [task setEnvironment:env];
  [task setStandardOutput:[NSFileHandle fileHandleWithNullDevice]];
  [task setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [task launch];
    [task waitUntilExit];
    status = [task terminationStatus];
  NS_HANDLER
    status = -1;
  NS_ENDHANDLER
  [task release];
  return (status == 0);
}

// Same way as the time zone: timedated if polkit allows it, else the helper
// a passwordless sudo rule allows (it accepts "YYYY-MM-DD HH:MM:SS" only).
// timedated refuses while NTP is on (not synchronized yet): the helper
// turns it off for the change and on again.
- (void)setDateAndTime:(id)sender
{
  NSCalendarDate *day = [calendarView date];
  NSInteger h, m, s;
  NSString *when;
  NSArray *attempts;
  BOOL done = NO;

  if (!manualEnabled) {
    return;
  }
  if (![self _parseTime:[timeField stringValue] hour:&h minute:&m second:&s]) {
    NSRunAlertPanel(NSLocalizedString(@"Date & Time", @""),
                    NSLocalizedString(@"Type the time as hours:minutes:seconds (for example 09:30:00).", @""),
                    NSLocalizedString(@"OK", @""), nil, nil);
    return;
  }
  when = [NSString stringWithFormat:@"%04ld-%02ld-%02ld %02ld:%02ld:%02ld",
                                    (long)[day yearOfCommonEra], (long)[day monthOfYear],
                                    (long)[day dayOfMonth], (long)h, (long)m, (long)s];
  attempts = @[
    @[ @"/usr/bin/timedatectl", @[ @"--no-ask-password", @"set-time", @"--", when ] ],
    @[ @"/usr/bin/sudo",
       @[ @"-n", @"/usr/NextSpace/bin/nextspace-timezone-helper", @"--set-time", when ] ]
  ];
  for (NSArray *cmd in attempts) {
    if ([self _run:cmd[0] arguments:cmd[1]]) {
      done = YES;
      break;
    }
  }
  if (!done) {
    NSRunAlertPanel(NSLocalizedString(@"Date & Time", @""),
                    NSLocalizedString(@"Could not set the date and time.", @""),
                    NSLocalizedString(@"OK", @""), nil, nil);
    return;
  }
  [timeField abortEditing];
  manualEdited = NO;
  calendarBrowsed = NO;
  [clockView setCalendarDate:[NSCalendarDate now]];
  [self _showNow];
  {
    NSCalendarDate *now = [NSCalendarDate calendarDate];
    [now setTimeZone:[NSTimeZone defaultTimeZone]];
    [self _showCalendarDate:now];
  }
}

- (void)selectRegionAction:(id)sender
{
  NSString *name = [[timeZoneRegionSelectorPopUpButton selectedItem] representedObject];
  NSString *current = [self _currentTimeZoneName];
  NSTask *task;
  int status = -1;

  if (name == nil || [name isEqualToString:current]) {
    return;
  }

  // Try timedated directly (works if polkit allows it), then the helper a
  // passwordless sudo rule allows (it accepts an existing zone name only:
  // Packaging/Sources/extra/nextspace-timezone.sudoers).
  NSArray *attempts = @[
    @[ @"/usr/bin/timedatectl", @[ @"--no-ask-password", @"set-timezone", @"--", name ] ],
    @[ @"/usr/bin/sudo", @[ @"-n", @"/usr/NextSpace/bin/nextspace-timezone-helper", name ] ]
  ];
  for (NSArray *cmd in attempts) {
    task = [NSTask new];
    [task setLaunchPath:cmd[0]];
    [task setArguments:cmd[1]];
    [task setStandardError:[NSFileHandle fileHandleWithNullDevice]];
    NS_DURING
      [task launch];
      [task waitUntilExit];
      status = [task terminationStatus];
    NS_HANDLER
      status = -1;
    NS_ENDHANDLER
    [task release];
    if (status == 0)
      break;
  }

  if (status != 0) {
    NSRunAlertPanel(NSLocalizedString(@"Time Zone", @""),
                    NSLocalizedString(@"Could not change the time zone to %@.", @""),
                    NSLocalizedString(@"OK", @""), nil, nil, name);
    [self _fillTimeZonePopUp];
    return;
  }

  /* GNUstep takes the "Local Time Zone" default before /etc/localtime:
     if one is set, keep it the same as the system's or the clock stays in
     the old zone. */
  {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *global =
        [[[ud persistentDomainForName:NSGlobalDomain] mutableCopy] autorelease];
    if ([global objectForKey:@"Local Time Zone"] != nil) {
      [global setObject:name forKey:@"Local Time Zone"];
      [ud setPersistentDomain:global forName:NSGlobalDomain];
      [ud synchronize];
    }
  }
  [NSTimeZone resetSystemTimeZone];
  [NSTimeZone setDefaultTimeZone:[NSTimeZone timeZoneWithName:name]];
  [clockView setCalendarDate:[NSCalendarDate now]];
  [timeZoneRegionSelectorPopUpButton setToolTip:name];
  [mapView setSelectedZoneName:name];
  {
    NSCalendarDate *now = [NSCalendarDate calendarDate];
    [now setTimeZone:[NSTimeZone defaultTimeZone]];
    [timeField setStringValue:[now descriptionWithCalendarFormat:@"%H:%M:%S"]];
  }
  [self _updateNTPStatus];
}

@end
