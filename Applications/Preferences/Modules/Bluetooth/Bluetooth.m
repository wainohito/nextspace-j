/* -*- mode: objc -*- */
//
// Project: Preferences
//
// NEXTSPACE-J: Bluetooth - the adapter and the devices.
//
// BlueZ does the work, through nextspace-bluetooth (Python, D-Bus): the
// state of the adapter and its devices (status, JSON), turning Bluetooth
// on and off, looking for devices, pairing (its dialogs ask for PIN codes
// and passkeys), connecting, disconnecting and forgetting a device.  The
// tray icon (nextspace-bluetooth tray) opens this module.
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//

#import "Bluetooth.h"

#undef _
#define _(s) [[NSBundle bundleForClass:[BluetoothPrefs class]] localizedStringForKey:(s) value:(s) table:nil]

// how long a search lasts (Scan: the button stops it earlier)
static const int kScanSeconds = 30;
// The state is read again at every tick while finding devices (so that a
// device appears as soon as it is heard), at every kIdleTicks-th otherwise
static const NSTimeInterval kTickSeconds = 0.75;
static const int kIdleTicks = 3;

static NSString *helperPath(void)
{
  NSArray *paths = @[ @"/usr/NextSpace/bin/nextspace-bluetooth",
                      @"/usr/local/bin/nextspace-bluetooth",
                      [NSHomeDirectory() stringByAppendingPathComponent:
                                             @".local/bin/nextspace-bluetooth"] ];
  NSFileManager *fm = [NSFileManager defaultManager];

  for (NSString *p in paths) {
    if ([fm isExecutableFileAtPath:p])
      return p;
  }
  return nil;
}

// Runs the helper and waits; returns its output (stdout, and stderr when it
// fails).  status 127: no helper.
static NSString *runHelper(NSArray *args, int *status)
{
  NSString *helper = helperPath();
  NSTask *task;
  NSPipe *outPipe, *errPipe;
  NSData *outData, *errData;
  NSString *out;

  if (helper == nil) {
    if (status)
      *status = 127;
    return @"";
  }
  task = [[NSTask new] autorelease];
  outPipe = [NSPipe pipe];
  errPipe = [NSPipe pipe];
  [task setLaunchPath:helper];
  [task setArguments:args];
  [task setStandardOutput:outPipe];
  [task setStandardError:errPipe];
  [task setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [task launch];
  NS_HANDLER
    if (status)
      *status = 127;
    return @"";
  NS_ENDHANDLER
  outData = [[outPipe fileHandleForReading] readDataToEndOfFile];
  errData = [[errPipe fileHandleForReading] readDataToEndOfFile];
  [task waitUntilExit];
  if (status)
    *status = [task terminationStatus];
  out = [[[NSString alloc] initWithData:outData encoding:NSUTF8StringEncoding] autorelease];
  if ([task terminationStatus] != 0 || [errData length] > 0) {
    NSString *err = [[[NSString alloc] initWithData:errData
                                           encoding:NSUTF8StringEncoding] autorelease];
    if ([task terminationStatus] != 0)
      out = [NSString stringWithFormat:@"%@%@", out ? out : @"", err ? err : @""];
    else if ([err length])
      out = err;  // a warning (paired, not connected)
  }
  return out ? out : @"";
}

static NSString *lastLine(NSString *s)
{
  NSArray *lines = [[s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
      componentsSeparatedByString:@"\n"];
  NSString *l = [lines lastObject];
  return l ? l : @"";
}

static BOOL flag(NSDictionary *d, NSString *key)
{
  id v = [d objectForKey:key];
  return [v respondsToSelector:@selector(boolValue)] && [v boolValue];
}

static NSColor *rgb(CGFloat r, CGFloat g, CGFloat b)
{
  return [NSColor colorWithCalibratedRed:r green:g blue:b alpha:1];
}

#pragma mark - Gauge

// As the tray icon: blue when on and connected, gray when on, yellow while
// looking for devices, red when off.
@interface BluetoothGauge : NSView
{
  NSColor *color;
  NSString *text;
}
- (void)setColor:(NSColor *)c text:(NSString *)t;
@end

@implementation BluetoothGauge
- (void)dealloc
{
  [color release];
  [text release];
  [super dealloc];
}
- (void)setColor:(NSColor *)c text:(NSString *)t
{
  if ([c isEqual:color] && [t isEqualToString:text])
    return;
  ASSIGN(color, c);
  ASSIGN(text, t);
  [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)r
{
  NSRect b = [self bounds];

  [[NSColor darkGrayColor] set];
  [[NSBezierPath bezierPathWithRoundedRect:b xRadius:3 yRadius:3] fill];
  [(color ? color : [NSColor grayColor]) set];
  [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 2, 2) xRadius:2 yRadius:2] fill];

  if ([text length]) {
    NSFont *font = [NSFont boldSystemFontOfSize:12];
    NSMutableDictionary *attrs = [NSMutableDictionary dictionaryWithObject:font
                                                                    forKey:NSFontAttributeName];
    NSSize size = [text sizeWithAttributes:attrs];
    NSPoint p = NSMakePoint(NSMidX(b) - size.width / 2, NSMidY(b) - size.height / 2);

    [attrs setObject:[NSColor colorWithCalibratedWhite:0 alpha:0.6]
              forKey:NSForegroundColorAttributeName];
    [text drawAtPoint:NSMakePoint(p.x + 1, p.y - 1) withAttributes:attrs];
    [attrs setObject:[NSColor whiteColor] forKey:NSForegroundColorAttributeName];
    [text drawAtPoint:p withAttributes:attrs];
  }
}
@end

#pragma mark - Module

@implementation BluetoothPrefs

- (id)init
{
  NSBundle *bundle;

  self = [super init];
  bundle = [NSBundle bundleForClass:[self class]];
  image = [[NSImage alloc] initWithContentsOfFile:[bundle pathForResource:@"Bluetooth"
                                                                   ofType:@"tiff"]];
  devices = [NSArray new];
  return self;
}

- (void)dealloc
{
  [timer invalidate];
  if ([scanTask isRunning])
    [scanTask terminate];
  [scanTask release];
  [image release];
  [view release];
  [frameView release];
  [devicesBox release];
  [adapter release];
  [devices release];
  [selectedAddress release];
  [serviceError release];
  [super dealloc];
}

- (NSString *)buttonCaption
{
  return @"Bluetooth Preferences";
}

- (NSImage *)buttonImage
{
  return image;
}

#pragma mark - Views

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

- (NSButton *)button:(NSString *)title frame:(NSRect)frame action:(SEL)action
{
  NSButton *b = [[[NSButton alloc] initWithFrame:frame] autorelease];
  [b setTitle:title];
  [b setTarget:self];
  [b setAction:action];
  [b setRefusesFirstResponder:YES];
  return b;
}

- (NSButton *)switchButton:(NSString *)title frame:(NSRect)frame action:(SEL)action
{
  NSButton *b = [self button:title frame:frame action:action];
  [b setButtonType:NSSwitchButton];
  return b;
}

- (CGFloat)widthOf:(NSArray *)texts font:(NSFont *)font
{
  NSDictionary *attrs = [NSDictionary dictionaryWithObject:font forKey:NSFontAttributeName];
  CGFloat w = 0;

  for (NSString *t in texts) {
    w = fmax(w, [t sizeWithAttributes:attrs].width);
  }
  return ceil(w);
}

// The devices fill the box; the buttons in a column at the right, the
// "visible" switch at its foot; the same margin all around (as Network's
// wireless box)
- (void)makeDevicesBox
{
  NSView *c;
  NSSize cs;
  NSScrollView *sv;
  NSTableColumn *col;
  struct { NSString *ident; NSString *title; CGFloat width; } cols[] = {
    {@"connected", @"", 22},
    {@"name", _(@"Device"), 120},
    {@"state", _(@"Status"), 86},
  };
  CGFloat m = 6, bh = 24, bw, tableW;
  NSFont *font = [NSFont systemFontOfSize:12];
  int i;

  devicesBox = [[NSBox alloc] initWithFrame:NSMakeRect(8, 22, 372, 156)];
  [devicesBox setTitle:_(@"Devices")];
  [devicesBox setTitleFont:[NSFont boldSystemFontOfSize:12]];
  [devicesBox setTitlePosition:NSAtTop];
  [devicesBox setBorderType:NSGrooveBorder];
  c = [devicesBox contentView];
  cs = [c frame].size;

  bw = fmax(84, [self widthOf:@[ _(@"Find"), _(@"Stop"), _(@"Pair"), _(@"Connect"),
                                 _(@"Disconnect"), _(@"Forget") ] font:font] + 24);
  bw = fmax(bw, [self widthOf:@[ _(@"Visible") ] font:font] + 22);
  tableW = cs.width - 2 * m - 8 - bw;
  // the status column as wide as its longest text
  cols[2].width = fmax([self widthOf:@[ _(@"Status"), _(@"Paired"),
                                        [NSString stringWithFormat:@"%@ 100%%", _(@"Connected")] ]
                                font:font] + 10,
                       60);

  sv = [[[NSScrollView alloc] initWithFrame:NSMakeRect(m, m, tableW, cs.height - 2 * m)] autorelease];
  [sv setHasVerticalScroller:YES];
  [sv setBorderType:NSBezelBorder];
  table = [[[NSTableView alloc] initWithFrame:[[sv contentView] bounds]] autorelease];
  for (i = 0; i < 3; i++) {
    col = [[[NSTableColumn alloc] initWithIdentifier:cols[i].ident] autorelease];
    [[col headerCell] setStringValue:cols[i].title];
    [col setWidth:cols[i].width];
    [col setEditable:NO];
    [col setResizable:(i == 1)];
    // the mark of a connected device in the middle (left aligned, the
    // glyph of the Japanese font is cut at its left edge)
    if (i == 0)
      [[col dataCell] setAlignment:NSCenterTextAlignment];
    [table addTableColumn:col];
  }
  [table setDataSource:self];
  [table setDelegate:self];
  [table setTarget:self];
  [table setDoubleAction:@selector(deviceAction:)];
  [table setAllowsEmptySelection:YES];
  [table setAllowsMultipleSelection:NO];
  [sv setDocumentView:table];
  [c addSubview:sv];

  scanButton = [self button:_(@"Find")
                      frame:NSMakeRect(cs.width - m - bw, cs.height - m - bh, bw, bh)
                     action:@selector(scan:)];
  [c addSubview:scanButton];
  actionButton = [self button:_(@"Connect")
                        frame:NSMakeRect(cs.width - m - bw, cs.height - m - 2 * bh - 6, bw, bh)
                       action:@selector(deviceAction:)];
  [c addSubview:actionButton];
  forgetButton = [self button:_(@"Forget")
                        frame:NSMakeRect(cs.width - m - bw, cs.height - m - 3 * bh - 12, bw, bh)
                       action:@selector(forget:)];
  [c addSubview:forgetButton];

  visibleSwitch = [self switchButton:_(@"Visible")
                               frame:NSMakeRect(cs.width - m - bw, m, bw, 20)
                              action:@selector(visibleChanged:)];
  [visibleSwitch setToolTip:_(@"Other devices can find this computer (for 3 minutes)")];
  [c addSubview:visibleSwitch];
}

- (void)fitColumns
{
  NSTableColumn *name = [table tableColumnWithIdentifier:@"name"];
  CGFloat width = NSWidth([[[table enclosingScrollView] contentView] bounds]);

  for (NSTableColumn *col in [table tableColumns]) {
    if (col != name)
      width -= [col width];
  }
  width -= 1;
  if (width > 40 && fabs(width - [name width]) >= 1) {
    [name setWidth:floor(width)];
    [table tile];
  }
}

- (NSView *)view
{
  if (frameView != nil)
    return frameView;

  view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 388, 210)];
  {
    NSFont *font = [NSFont systemFontOfSize:12];
    CGFloat sw = [self widthOf:@[ _(@"Use Bluetooth") ] font:font] + 26;

    powerSwitch = [self switchButton:_(@"Use Bluetooth")
                               frame:NSMakeRect(8, 185, sw, 20)
                              action:@selector(powerChanged:)];
    [view addSubview:powerSwitch];
    gauge = [[[BluetoothGauge alloc] initWithFrame:NSMakeRect(8 + sw + 8, 184,
                                                              380 - (8 + sw + 8), 22)]
        autorelease];
    [view addSubview:gauge];
  }

  [self makeDevicesBox];
  [view addSubview:devicesBox];

  infoField = [self label:@"" frame:NSMakeRect(6, 2, 376, 18)];
  [infoField setFont:[NSFont systemFontOfSize:11]];
  [view addSubview:infoField];
  messageField = [self label:@"" frame:NSMakeRect(6, 2, 376, 18)];
  [messageField setFont:[NSFont systemFontOfSize:11]];
  [view addSubview:messageField];

  [self showState];
  [self refresh];
  timer = [NSTimer scheduledTimerWithTimeInterval:kTickSeconds
                                           target:self
                                         selector:@selector(tick:)
                                         userInfo:nil
                                          repeats:YES];

  frameView = [[NSView alloc] initWithFrame:[view frame]];
  [frameView setAutoresizesSubviews:YES];
  [view setAutoresizingMask:(NSViewMinXMargin | NSViewMaxXMargin |
                             NSViewMinYMargin | NSViewMaxYMargin)];
  [frameView addSubview:view];
  return frameView;
}

#pragma mark - State

// the devices shown: paired ones, and the others that have a name or say
// what they are (a mouse or a keyboard that sends no name in its
// advertising is shown as its kind, with its address)
- (NSArray *)shownDevices:(NSArray *)all
{
  NSMutableArray *list = [NSMutableArray array];

  for (NSDictionary *d in all) {
    id icon = [d objectForKey:@"icon"];
    if (flag(d, @"paired") || flag(d, @"connected") || flag(d, @"named") ||
        ([icon isKindOfClass:[NSString class]] && [icon length] > 0))
      [list addObject:d];
  }
  return list;
}

- (NSDictionary *)selectedDevice
{
  NSInteger row = [table selectedRow];

  if (row >= 0 && row < (NSInteger)[devices count])
    return [devices objectAtIndex:row];
  return nil;
}

// status in a thread: the helper starts Python (a moment)
- (void)refresh
{
  if (reading)
    return;
  reading = YES;
  [NSThread detachNewThreadSelector:@selector(readThread:) toTarget:self withObject:nil];
}

- (void)readThread:(id)arg
{
  NSAutoreleasePool *pool = [NSAutoreleasePool new];
  int st = 0;
  NSString *out = runHelper(@[ @"status" ], &st);

  [self performSelectorOnMainThread:@selector(readDone:)
                         withObject:@{ @"status" : [NSNumber numberWithInt:st], @"output" : out }
                      waitUntilDone:NO];
  [pool release];
}

- (void)readDone:(NSDictionary *)result
{
  int st = [[result objectForKey:@"status"] intValue];
  NSData *data = [[result objectForKey:@"output"] dataUsingEncoding:NSUTF8StringEncoding];
  NSDictionary *s = nil;
  id a;

  reading = NO;
  if (st == 0 && data) {
    s = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![s isKindOfClass:[NSDictionary class]])
      s = nil;
  }
  if (s == nil) {
    available = NO;
    ASSIGN(serviceError, (st == 127) ? _(@"nextspace-bluetooth is missing.")
                                     : _(@"Could not read the Bluetooth state."));
    DESTROY(adapter);
    ASSIGN(devices, [NSArray array]);
  } else {
    available = flag(s, @"available");
    a = [s objectForKey:@"adapter"];
    ASSIGN(adapter, [a isKindOfClass:[NSDictionary class]] ? a : nil);
    if (!flag(s, @"service"))
      ASSIGN(serviceError, _(@"The Bluetooth service (bluetoothd) is not running."));
    else if (adapter == nil)
      ASSIGN(serviceError, _(@"No Bluetooth adapter."));
    else
      DESTROY(serviceError);
    a = [s objectForKey:@"devices"];
    ASSIGN(devices, [self shownDevices:[a isKindOfClass:[NSArray class]] ? a : @[]]);
  }
  // the selection follows the device (the rows move)
  {
    NSString *keep = [[selectedAddress retain] autorelease];
    NSInteger i, row = -1;

    reloading = YES;
    [table reloadData];
    for (i = 0; keep && i < (NSInteger)[devices count]; i++) {
      if ([[[devices objectAtIndex:i] objectForKey:@"address"] isEqualToString:keep]) {
        row = i;
        break;
      }
    }
    if (row >= 0) {
      if ([table selectedRow] != row)
        [table selectRow:row byExtendingSelection:NO];
    } else if ([table selectedRow] >= 0) {
      [table deselectAll:nil];
    }
    reloading = NO;
    ASSIGN(selectedAddress, row >= 0 ? keep : nil);
  }
  [self showState];
}

- (void)showState
{
  BOOL powered = flag(adapter, @"powered");
  BOOL discovering = flag(adapter, @"discovering") || [scanTask isRunning];
  NSDictionary *d = [self selectedDevice];
  NSUInteger connected = 0;

  if ([devicesBox superview] == view)
    [self fitColumns];
  for (NSDictionary *x in devices) {
    if (flag(x, @"connected"))
      connected++;
  }

  if (adapter == nil) {
    [gauge setColor:rgb(0.55, 0.55, 0.55)
               text:serviceError ? _(@"Not available") : @""];
  } else if (!powered) {
    [gauge setColor:rgb(0.86, 0.16, 0.14) text:_(@"Off")];
  } else if (discovering) {
    [gauge setColor:rgb(0.93, 0.72, 0.10) text:_(@"Looking for devices...")];
  } else if (connected > 0) {
    [gauge setColor:rgb(0.10, 0.40, 0.85)
               text:connected == 1 ? _(@"On: 1 device connected")
                                   : [NSString stringWithFormat:_(@"On: %lu devices connected"),
                                                                (unsigned long)connected]];
  } else {
    [gauge setColor:rgb(0.45, 0.45, 0.45) text:_(@"On")];
  }

  [powerSwitch setEnabled:adapter != nil && !busy];
  [powerSwitch setState:powered ? NSOnState : NSOffState];
  [visibleSwitch setEnabled:powered && !busy];
  [visibleSwitch setState:flag(adapter, @"discoverable") ? NSOnState : NSOffState];
  [scanButton setTitle:[scanTask isRunning] ? _(@"Stop") : _(@"Find")];
  [scanButton setEnabled:powered && (!busy || [scanTask isRunning])];

  if (d == nil) {
    [actionButton setTitle:_(@"Connect")];
    [actionButton setEnabled:NO];
    [forgetButton setEnabled:NO];
  } else {
    if (!flag(d, @"paired"))
      [actionButton setTitle:_(@"Pair")];
    else if (flag(d, @"connected"))
      [actionButton setTitle:_(@"Disconnect")];
    else
      [actionButton setTitle:_(@"Connect")];
    [actionButton setEnabled:powered && !busy];
    [forgetButton setEnabled:!busy && (flag(d, @"paired") || flag(d, @"trusted"))];
  }

  if (adapter != nil)
    [infoField setStringValue:[NSString stringWithFormat:@"%@ %@ (%@)", _(@"This computer:"),
                                        [adapter objectForKey:@"name"],
                                        [adapter objectForKey:@"address"]]];
  else
    [infoField setStringValue:serviceError ? serviceError : @""];
}

- (void)tick:(NSTimer *)t
{
  if ([[view window] isVisible] == NO || [view superview] == nil)
    return;
  if (scanTask && ![scanTask isRunning]) {
    [scanTask release];
    scanTask = nil;
    idleTicks = kIdleTicks;  // the state at once when it ends
  }
  if (busy)
    return;
  if (scanTask || ++idleTicks >= kIdleTicks) {
    idleTicks = 0;
    [self refresh];
  }
}

- (void)setMessage:(NSString *)msg
{
  [messageField setStringValue:msg ? msg : @""];
  [infoField setHidden:[msg length] > 0];
}

#pragma mark - Actions

// the helper in a thread; then the message (its error on failure) and a
// refresh
- (void)run:(NSArray *)args message:(NSString *)msg
{
  busy = YES;
  [self setMessage:msg];
  [self showState];
  [NSThread detachNewThreadSelector:@selector(runThread:) toTarget:self withObject:args];
}

- (void)runThread:(NSArray *)args
{
  NSAutoreleasePool *pool = [NSAutoreleasePool new];
  int st = 0;
  NSString *out = runHelper(args, &st);

  [self performSelectorOnMainThread:@selector(runDone:)
                         withObject:@{ @"status" : [NSNumber numberWithInt:st], @"output" : out }
                      waitUntilDone:NO];
  [pool release];
}

- (void)runDone:(NSDictionary *)result
{
  int st = [[result objectForKey:@"status"] intValue];
  NSString *out = lastLine([result objectForKey:@"output"]);

  busy = NO;
  if (st == 0) {
    [self setMessage:out];  // (a warning, or nothing)
  } else if (st == 127) {
    [self setMessage:_(@"nextspace-bluetooth is missing.")];
  } else {
    [self setMessage:[out length] ? out : [NSString stringWithFormat:_(@"Failed (%d)."), st]];
  }
  [self showState];
  [self refresh];
}

- (void)powerChanged:(id)sender
{
  BOOL on = ([powerSwitch state] == NSOnState);

  if (busy)
    return;
  if (!on && [scanTask isRunning])
    [scanTask terminate];
  [self run:@[ @"power", on ? @"on" : @"off" ]
      message:on ? _(@"Turning Bluetooth on...") : _(@"Turning Bluetooth off...")];
}

- (void)visibleChanged:(id)sender
{
  BOOL on = ([visibleSwitch state] == NSOnState);

  if (busy)
    return;
  [self run:@[ @"discoverable", on ? @"on" : @"off" ] message:@""];
}

- (void)scan:(id)sender
{
  NSString *helper = helperPath();

  if ([scanTask isRunning]) {
    [scanTask terminate];
    [self setMessage:@""];
    [self performSelector:@selector(showState) withObject:nil afterDelay:0.3];
    return;
  }
  if (helper == nil) {
    [self setMessage:_(@"nextspace-bluetooth is missing.")];
    return;
  }
  [scanTask release];
  scanTask = [NSTask new];
  [scanTask setLaunchPath:helper];
  [scanTask setArguments:@[ @"scan", [NSString stringWithFormat:@"%d", kScanSeconds] ]];
  [scanTask setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
  [scanTask setStandardOutput:[NSFileHandle fileHandleWithNullDevice]];
  [scanTask setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [scanTask launch];
  NS_HANDLER
    [scanTask release];
    scanTask = nil;
  NS_ENDHANDLER
  [self setMessage:scanTask ? _(@"Put the device in pairing mode; it appears in the list.") : @""];
  [self showState];
}

- (void)deviceAction:(id)sender
{
  NSDictionary *d = [[[self selectedDevice] retain] autorelease];
  NSString *addr = [d objectForKey:@"address"];
  NSString *name = [d objectForKey:@"name"];

  if (d == nil || busy || !flag(adapter, @"powered"))
    return;
  if (!flag(d, @"paired")) {
    // the search disturbs pairing on some adapters: stop it
    if ([scanTask isRunning])
      [scanTask terminate];
    [self run:@[ @"pair", addr ]
        message:[NSString stringWithFormat:_(@"Pairing with \"%@\"..."), name]];
  } else if (flag(d, @"connected")) {
    [self run:@[ @"disconnect", addr ]
        message:[NSString stringWithFormat:_(@"Disconnecting \"%@\"..."), name]];
  } else {
    [self run:@[ @"connect", addr ]
        message:[NSString stringWithFormat:_(@"Connecting to \"%@\"..."), name]];
  }
}

- (void)forget:(id)sender
{
  NSDictionary *d = [[[self selectedDevice] retain] autorelease];

  if (d == nil || busy)
    return;
  if (NSRunAlertPanel(_(@"Forget Device"),
                      [NSString stringWithFormat:_(@"Forget \"%@\"? To use it again, pair it again."),
                                                 [d objectForKey:@"name"]],
                      _(@"Forget"), _(@"Cancel"), nil) != NSAlertDefaultReturn)
    return;
  [self run:@[ @"remove", [d objectForKey:@"address"] ] message:@""];
}

#pragma mark - Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv
{
  return [devices count];
}

- (NSString *)kindOf:(NSDictionary *)d
{
  NSString *icon = [d objectForKey:@"icon"];

  if (![icon isKindOfClass:[NSString class]] || [icon length] == 0)
    return nil;
  if ([icon hasPrefix:@"audio-headphones"] || [icon hasPrefix:@"audio-headset"])
    return _(@"Headphones");
  if ([icon hasPrefix:@"audio"] || [icon hasPrefix:@"multimedia"])
    return _(@"Audio Device");
  if ([icon isEqualToString:@"input-keyboard"])
    return _(@"Keyboard");
  if ([icon isEqualToString:@"input-mouse"])
    return _(@"Mouse");
  if ([icon isEqualToString:@"input-tablet"])
    return _(@"Tablet");
  if ([icon isEqualToString:@"input-gaming"])
    return _(@"Game Controller");
  if ([icon hasPrefix:@"phone"])
    return _(@"Phone");
  if ([icon hasPrefix:@"computer"])
    return _(@"Computer");
  if ([icon hasPrefix:@"printer"])
    return _(@"Printer");
  return nil;
}

- (id)tableView:(NSTableView *)tv objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row
{
  NSDictionary *d;
  NSString *ident = [col identifier];

  if (row < 0 || row >= (NSInteger)[devices count])
    return @"";
  d = [devices objectAtIndex:row];
  if ([ident isEqualToString:@"connected"])
    return flag(d, @"connected") ? @"\u25CF" : @"";
  if ([ident isEqualToString:@"name"]) {
    // the kind only for a device without a name (its address is shown):
    // the name is enough for the others, and the column is narrow
    NSString *kind = [self kindOf:d];
    return (kind && !flag(d, @"named"))
             ? [NSString stringWithFormat:@"%@ (%@)", [d objectForKey:@"name"], kind]
             : [d objectForKey:@"name"];
  }
  if (flag(d, @"connected")) {
    id b = [d objectForKey:@"battery"];
    if ([b isKindOfClass:[NSNumber class]])
      return [NSString stringWithFormat:@"%@ %@%%", _(@"Connected"), b];
    return _(@"Connected");
  }
  if (flag(d, @"paired"))
    return _(@"Paired");
  return @"";
}

- (void)tableViewSelectionDidChange:(NSNotification *)n
{
  NSDictionary *d = [self selectedDevice];

  if (reloading)
    return;
  ASSIGN(selectedAddress, [d objectForKey:@"address"]);
  [self showState];
}

@end
