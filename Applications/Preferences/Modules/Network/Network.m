/* -*- mode: objc -*- */
//
// Project: Preferences
//
// NEXTSPACE-J: Network - wired and wireless connections.
//
// NetworkManager does the work (nmcli): the state of the wired and wireless
// devices, the addresses of a wired connection (automatic or manual), the
// wireless networks around (connect with a password, disconnect, forget).
// The tray icon (nextspace-network-tray) opens this module.
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//

#import "Network.h"

#undef _
#define _(s) [[NSBundle bundleForClass:[NetworkPrefs class]] localizedStringForKey:(s) value:(s) table:nil]

static NSString *const kNmcli = @"/usr/bin/nmcli";

// nmcli runs on the main thread (inMain) now: -[NSTask waitUntilExit] runs
// the run loop while it waits, and the timer must not replace the lists
// under the code waiting for it
static int inMain = 0;

#pragma mark - nmcli

// Runs nmcli; returns its output (stdout, and stderr when it fails).  With
// parse, in the C locale (the states and fields are read), else in the
// user's (its messages are shown).
static NSString *runNmcli(NSArray *args, NSString *input, BOOL parse, int *status)
{
  NSTask *task = [[NSTask new] autorelease];
  NSPipe *outPipe = [NSPipe pipe];
  NSPipe *errPipe = [NSPipe pipe];
  NSPipe *inPipe = [NSPipe pipe];
  NSMutableDictionary *env = [[[[NSProcessInfo processInfo] environment] mutableCopy] autorelease];
  NSData *outData, *errData;
  NSString *out;

  if ([[NSFileManager defaultManager] isExecutableFileAtPath:kNmcli] == NO) {
    if (status)
      *status = 127;
    return @"";
  }
  if (parse)
    [env setObject:@"C" forKey:@"LC_ALL"];
  [task setLaunchPath:kNmcli];
  [task setArguments:args];
  [task setEnvironment:env];
  [task setStandardOutput:outPipe];
  [task setStandardError:errPipe];
  [task setStandardInput:inPipe];
  NS_DURING
    [task launch];
  NS_HANDLER
    if (status)
      *status = 127;
    return @"";
  NS_ENDHANDLER
  if (input != nil) {
    [[inPipe fileHandleForWriting] writeData:[input dataUsingEncoding:NSUTF8StringEncoding]];
  }
  [[inPipe fileHandleForWriting] closeFile];
  outData = [[outPipe fileHandleForReading] readDataToEndOfFile];
  errData = [[errPipe fileHandleForReading] readDataToEndOfFile];
  if ([NSThread isMainThread])
    inMain++;
  [task waitUntilExit];
  if ([NSThread isMainThread])
    inMain--;
  if (status)
    *status = [task terminationStatus];
  out = [[[NSString alloc] initWithData:outData encoding:NSUTF8StringEncoding] autorelease];
  if ([task terminationStatus] != 0) {
    NSString *err = [[[NSString alloc] initWithData:errData
                                           encoding:NSUTF8StringEncoding] autorelease];
    out = [NSString stringWithFormat:@"%@%@", out ? out : @"", err ? err : @""];
  }
  return out ? out : @"";
}

// A line of nmcli's terse output: fields separated by ':' ('\:' and '\\'
// escaped)
static NSArray *terseFields(NSString *line)
{
  NSMutableArray *fields = [NSMutableArray array];
  NSMutableString *field = [NSMutableString string];
  NSUInteger i, n = [line length];

  for (i = 0; i < n; i++) {
    unichar c = [line characterAtIndex:i];
    if (c == '\\' && i + 1 < n) {
      i++;
      [field appendFormat:@"%C", [line characterAtIndex:i]];
    } else if (c == ':') {
      [fields addObject:[[field copy] autorelease]];
      [field setString:@""];
    } else {
      [field appendFormat:@"%C", c];
    }
  }
  [fields addObject:field];
  return fields;
}

static NSArray *terseLines(NSString *output)
{
  NSMutableArray *lines = [NSMutableArray array];

  for (NSString *l in [output componentsSeparatedByString:@"\n"]) {
    if ([l length] > 0)
      [lines addObject:terseFields(l)];
  }
  return lines;
}

static NSString *firstLine(NSString *s)
{
  NSArray *lines = [[s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
      componentsSeparatedByString:@"\n"];
  NSString *l = [lines lastObject];  // the error is on the last line
  return l ? l : @"";
}

#pragma mark - Gauge

// Green when connected (wireless: as long as the signal is strong), yellow
// while connecting, red when disconnected: as the tray icon.
@interface NetworkGauge : NSView
{
  NSColor *color;
  CGFloat level;
  NSString *text;
}
- (void)setColor:(NSColor *)c level:(CGFloat)l text:(NSString *)t;
@end

@implementation NetworkGauge
- (void)dealloc
{
  [color release];
  [text release];
  [super dealloc];
}
- (void)setColor:(NSColor *)c level:(CGFloat)l text:(NSString *)t
{
  ASSIGN(color, c);
  ASSIGN(text, t);
  level = l < 0.08 ? 0.08 : (l > 1 ? 1 : l);
  [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)r
{
  NSRect b = [self bounds];
  NSRect fill = NSInsetRect(b, 2, 2);

  [[NSColor darkGrayColor] set];
  [[NSBezierPath bezierPathWithRoundedRect:b xRadius:3 yRadius:3] fill];
  fill.size.width *= level;
  [(color ? color : [NSColor grayColor]) set];
  [[NSBezierPath bezierPathWithRoundedRect:fill xRadius:2 yRadius:2] fill];

  // the state, on the bar (a shadow keeps it legible on every colour)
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

@implementation NetworkPrefs

- (id)init
{
  NSBundle *bundle;

  self = [super init];
  bundle = [NSBundle bundleForClass:[self class]];
  image = [[NSImage alloc] initWithContentsOfFile:[bundle pathForResource:@"Network"
                                                                   ofType:@"tiff"]];
  devices = [NSArray new];
  networks = [NSArray new];
  return self;
}

- (void)dealloc
{
  [timer invalidate];
  [image release];
  [view release];
  [frameView release];
  [wiredBox release];
  [wifiBox release];
  [devices release];
  [networks release];
  [wiredUUID release];
  [currentDevice release];
  [super dealloc];
}

- (NSString *)buttonCaption
{
  return @"Network Preferences";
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

- (NSTextField *)rightLabel:(NSString *)text frame:(NSRect)frame
{
  NSTextField *f = [self label:text frame:frame];
  [f setAlignment:NSRightTextAlignment];
  return f;
}

- (NSTextField *)entry:(NSRect)frame
{
  NSTextField *field = [[[NSTextField alloc] initWithFrame:frame] autorelease];
  [field setEditable:YES];
  [field setBezeled:YES];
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

- (NSBox *)box:(NSString *)title
{
  NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(8, 22, 372, 156)];
  [box setTitle:title];
  [box setTitleFont:[NSFont boldSystemFontOfSize:12]];  // as the boxes made with Gorm
  [box setTitlePosition:NSAtTop];
  [box setBorderType:NSGrooveBorder];
  return box;
}

// The width of the widest text (labels and buttons are sized to it)
- (CGFloat)widthOf:(NSArray *)texts font:(NSFont *)font
{
  NSDictionary *attrs = [NSDictionary dictionaryWithObject:font forKey:NSFontAttributeName];
  CGFloat w = 0;

  for (NSString *t in texts) {
    w = fmax(w, [t sizeWithAttributes:attrs].width);
  }
  return ceil(w);
}

// The rows of the wired settings, label and field, centred as a whole in the
// box (and the Apply button beside the last row)
- (void)makeWiredBox
{
  NSView *c;
  NSSize cs;
  NSArray *labels = @[ _(@"Addresses:"), _(@"IP Address:"), _(@"Gateway:"), _(@"DNS:") ];
  CGFloat labelW, fieldW = 172, applyW, gap = 6, rowH = 22, rowGap = 8;
  CGFloat groupW, groupH, x, y, fx;
  NSTextField *l;
  int row;

  wiredBox = [self box:_(@"Wired")];
  c = [wiredBox contentView];
  cs = [c frame].size;

  labelW = [self widthOf:labels font:[NSFont systemFontOfSize:12]] + 4;
  applyW = fmax(64, [self widthOf:@[ _(@"Apply") ] font:[NSFont systemFontOfSize:12]] + 24);
  groupW = labelW + gap + fieldW + 10 + applyW;
  groupH = 4 * rowH + 3 * rowGap;
  // (the labels' text starts after the field's inset and slack: what is seen
  // is centred, not the frames)
  x = floor((cs.width - groupW) / 2) - 4;
  y = floor((cs.height - groupH) / 2);
  fx = x + labelW + gap;

  for (row = 0; row < 4; row++) {
    CGFloat ry = y + (3 - row) * (rowH + rowGap);
    l = [self rightLabel:[labels objectAtIndex:row] frame:NSMakeRect(x, ry + 2, labelW, 18)];
    [c addSubview:l];
  }

  methodPopUp = [[[NSPopUpButton alloc]
      initWithFrame:NSMakeRect(fx, y + 3 * (rowH + rowGap), fieldW, rowH)] autorelease];
  [methodPopUp addItemWithTitle:_(@"Automatic (DHCP)")];
  [methodPopUp addItemWithTitle:_(@"Manual")];
  [methodPopUp setTarget:self];
  [methodPopUp setAction:@selector(methodChanged:)];
  [methodPopUp setRefusesFirstResponder:YES];
  [c addSubview:methodPopUp];

  ipField = [self entry:NSMakeRect(fx, y + 2 * (rowH + rowGap), fieldW - 50, rowH)];
  [c addSubview:ipField];
  [c addSubview:[self label:@"/" frame:NSMakeRect(fx + fieldW - 48, y + 2 * (rowH + rowGap) + 2, 10, 18)]];
  prefixField = [self entry:NSMakeRect(fx + fieldW - 36, y + 2 * (rowH + rowGap), 36, rowH)];
  [c addSubview:prefixField];

  gatewayField = [self entry:NSMakeRect(fx, y + rowH + rowGap, fieldW, rowH)];
  [c addSubview:gatewayField];

  dnsField = [self entry:NSMakeRect(fx, y, fieldW, rowH)];
  [c addSubview:dnsField];

  applyButton = [self button:_(@"Apply")
                       frame:NSMakeRect(x + groupW - applyW, y - 1, applyW, rowH + 2)
                      action:@selector(applyWired:)];
  [c addSubview:applyButton];

  [ipField setNextKeyView:prefixField];
  [prefixField setNextKeyView:gatewayField];
  [gatewayField setNextKeyView:dnsField];
  [dnsField setNextKeyView:ipField];
}

// The networks fill the box; the buttons in a column at the right, the
// wireless switch at its foot; the same margin all around
- (void)makeWifiBox
{
  NSView *c;
  NSSize cs;
  NSScrollView *sv;
  NSTableColumn *col;
  struct { NSString *ident; NSString *title; CGFloat width; } cols[] = {
    {@"inuse", @"", 16},
    {@"ssid", _(@"Network"), 100},
    {@"signal", _(@"Signal"), 42},
    {@"security", _(@"Security"), 58},
  };
  CGFloat m = 6, gap = 8, bh = 24, bw, tableW;
  NSFont *font = [NSFont systemFontOfSize:12];
  int i;

  wifiBox = [self box:_(@"Wireless")];
  c = [wifiBox contentView];
  cs = [c frame].size;

  bw = fmax(84, [self widthOf:@[ _(@"Scan"), _(@"Connect..."), _(@"Forget") ] font:font] + 24);
  bw = fmax(bw, [self widthOf:@[ _(@"Use wireless") ] font:font] + 22);
  tableW = cs.width - 2 * m - gap - bw;

  sv = [[[NSScrollView alloc] initWithFrame:NSMakeRect(m, m, tableW, cs.height - 2 * m)] autorelease];
  [sv setHasVerticalScroller:YES];
  [sv setBorderType:NSBezelBorder];
  wifiTable = [[[NSTableView alloc] initWithFrame:[[sv contentView] bounds]] autorelease];
  for (i = 0; i < 4; i++) {
    col = [[[NSTableColumn alloc] initWithIdentifier:cols[i].ident] autorelease];
    [[col headerCell] setStringValue:cols[i].title];
    [col setWidth:cols[i].width];
    [col setEditable:NO];
    [col setResizable:(i == 1)];
    [wifiTable addTableColumn:col];
  }
  [wifiTable setDataSource:self];
  [wifiTable setDelegate:self];
  [wifiTable setTarget:self];
  [wifiTable setDoubleAction:@selector(join:)];
  [wifiTable setAllowsEmptySelection:YES];
  [wifiTable setAllowsMultipleSelection:NO];
  [sv setDocumentView:wifiTable];
  [c addSubview:sv];
  scanButton = [self button:_(@"Scan")
                      frame:NSMakeRect(cs.width - m - bw, cs.height - m - bh, bw, bh)
                     action:@selector(scan:)];
  [c addSubview:scanButton];
  joinButton = [self button:_(@"Connect...")
                      frame:NSMakeRect(cs.width - m - bw, cs.height - m - 2 * bh - 6, bw, bh)
                     action:@selector(join:)];
  [c addSubview:joinButton];
  forgetButton = [self button:_(@"Forget")
                        frame:NSMakeRect(cs.width - m - bw, cs.height - m - 3 * bh - 12, bw, bh)
                       action:@selector(forget:)];
  [c addSubview:forgetButton];

  radioSwitch = [[[NSButton alloc] initWithFrame:NSMakeRect(cs.width - m - bw, m, bw, 20)] autorelease];
  [radioSwitch setButtonType:NSSwitchButton];
  [radioSwitch setTitle:_(@"Use wireless")];
  [radioSwitch setTarget:self];
  [radioSwitch setAction:@selector(radioChanged:)];
  [radioSwitch setRefusesFirstResponder:YES];
  [c addSubview:radioSwitch];
}

// The name column takes what the others leave (once the table is on screen:
// before, its visible width is not settled)
- (void)fitNetworkColumns
{
  NSTableColumn *name = [wifiTable tableColumnWithIdentifier:@"ssid"];
  CGFloat width = NSWidth([[[wifiTable enclosingScrollView] contentView] bounds]);

  for (NSTableColumn *col in [wifiTable tableColumns]) {
    if (col != name)
      width -= [col width];  // (the spacing is inside the widths)
  }
  width -= 1;
  if (width > 40 && fabs(width - [name width]) >= 1) {
    [name setWidth:floor(width)];
    [wifiTable tile];
  }
}

- (NSView *)view
{
  if (frameView != nil)
    return frameView;

  view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 388, 210)];

  // the width of the modules made with Gorm (the window's box); the top row
  // spans the box below: from its left edge to its right one
  {
    CGFloat lw = [self widthOf:@[ _(@"Device:") ] font:[NSFont systemFontOfSize:12]] + 4;
    CGFloat bw = fmax(74, [self widthOf:@[ _(@"Connect"), _(@"Disconnect") ]
                                  font:[NSFont systemFontOfSize:12]] + 24);
    CGFloat px = 8 + lw + 4, gx;

    [view addSubview:[self label:_(@"Device:") frame:NSMakeRect(6, 186, lw + 4, 18)]];
    devicePopUp = [[[NSPopUpButton alloc] initWithFrame:NSMakeRect(px, 184, 140, 22)] autorelease];
    gx = px + 140 + 8;
    gauge = [[[NetworkGauge alloc] initWithFrame:NSMakeRect(gx, 184, 380 - bw - 8 - gx, 22)]
        autorelease];
    connectButton = [self button:_(@"Connect") frame:NSMakeRect(380 - bw, 183, bw, 24)
                          action:@selector(toggleConnection:)];
  }
  [devicePopUp setTarget:self];
  [devicePopUp setAction:@selector(deviceChanged:)];
  [devicePopUp setRefusesFirstResponder:YES];
  [view addSubview:devicePopUp];

  [view addSubview:gauge];
  [view addSubview:connectButton];

  [self makeWiredBox];
  [self makeWifiBox];

  // the bottom line: the address, or a message in its place
  addressField = [self label:@"" frame:NSMakeRect(6, 2, 376, 18)];
  [addressField setFont:[NSFont systemFontOfSize:11]];
  [view addSubview:addressField];
  messageField = [self label:@"" frame:NSMakeRect(6, 2, 376, 18)];
  [messageField setFont:[NSFont systemFontOfSize:11]];
  [view addSubview:messageField];

  [self refreshDevices];
  timer = [NSTimer scheduledTimerWithTimeInterval:3.0
                                           target:self
                                         selector:@selector(tick:)
                                         userInfo:nil
                                          repeats:YES];
  // The window gives the module the width of its box (wider than the view):
  // the view stays in the middle of it, as the modules made with Gorm
  frameView = [[NSView alloc] initWithFrame:[view frame]];
  [frameView setAutoresizesSubviews:YES];
  [view setAutoresizingMask:(NSViewMinXMargin | NSViewMaxXMargin |
                             NSViewMinYMargin | NSViewMaxYMargin)];
  [frameView addSubview:view];
  return frameView;
}

#pragma mark - State

- (NSDictionary *)selectedDevice
{
  for (NSDictionary *d in devices) {
    if ([[d objectForKey:@"device"] isEqualToString:currentDevice])
      return d;
  }
  return nil;
}

- (BOOL)isWifi:(NSDictionary *)d
{
  return [[d objectForKey:@"type"] isEqualToString:@"wifi"];
}

- (NSString *)titleForDevice:(NSDictionary *)d
{
  return [NSString stringWithFormat:@"%@ %@", [self isWifi:d] ? _(@"Wireless") : _(@"Wired"),
                                    [d objectForKey:@"device"]];
}

// wired and wireless devices (not unmanaged ones: loopback, virtual)
- (void)refreshDevices
{
  int st;
  NSString *out = runNmcli(@[ @"-t", @"-f", @"DEVICE,TYPE,STATE,CONNECTION", @"device" ], nil, YES, &st);
  NSMutableArray *list = [NSMutableArray array];
  NSString *selected = [self selectedDevice] ? currentDevice : nil;
  NSMutableArray *titles = [NSMutableArray array];
  NSInteger i;

  for (NSArray *f in terseLines(out)) {
    if ([f count] < 4)
      continue;
    if (![[f objectAtIndex:1] isEqualToString:@"ethernet"] &&
        ![[f objectAtIndex:1] isEqualToString:@"wifi"])
      continue;
    if ([[f objectAtIndex:2] isEqualToString:@"unmanaged"])
      continue;
    [list addObject:@{
      @"device" : [f objectAtIndex:0],
      @"type" : [f objectAtIndex:1],
      @"state" : [f objectAtIndex:2],
      @"connection" : [f objectAtIndex:3]
    }];
  }
  ASSIGN(devices, list);

  if (selected == nil) {
    // first time: the connected device, else the first one
    for (NSDictionary *d in devices) {
      if ([[d objectForKey:@"state"] hasPrefix:@"connected"]) {
        selected = [d objectForKey:@"device"];
        break;
      }
    }
  }
  if (selected == nil && [devices count] > 0)
    selected = [[devices objectAtIndex:0] objectForKey:@"device"];
  ASSIGN(currentDevice, selected);

  // the items are rebuilt only when they change (an open menu is redrawn
  // otherwise)
  for (NSDictionary *d in devices) {
    [titles addObject:[self titleForDevice:d]];
  }
  if ([devices count] == 0)
    [titles addObject:(st == 127) ? _(@"(NetworkManager missing)") : _(@"(none)")];
  if (![[devicePopUp itemTitles] isEqualToArray:titles]) {
    [devicePopUp removeAllItems];
    [devicePopUp addItemsWithTitles:titles];
  }
  [devicePopUp setEnabled:[devices count] > 0];
  for (i = 0; i < (NSInteger)[devices count]; i++) {
    if ([[[devices objectAtIndex:i] objectForKey:@"device"] isEqualToString:selected]) {
      if ([devicePopUp indexOfSelectedItem] != i)
        [devicePopUp selectItemAtIndex:i];
      break;
    }
  }
  [self showDevice:YES];
}

// Updates the state of the selected device; with all, its settings too
- (void)showDevice:(BOOL)all
{
  NSDictionary *d = [[[self selectedDevice] retain] autorelease];
  NSString *state = [d objectForKey:@"state"];
  NSView *box;
  NSColor *color;
  CGFloat level = 1.0;
  NSString *text;

  box = (d && [self isWifi:d]) ? wifiBox : wiredBox;
  if ([box superview] != view) {
    [wiredBox removeFromSuperview];
    [wifiBox removeFromSuperview];
    [view addSubview:box];
    if (box == wifiBox)
      [self fitNetworkColumns];
  }

  if (d == nil) {
    [gauge setColor:[NSColor colorWithCalibratedRed:0.86 green:0.16 blue:0.14 alpha:1]
              level:1.0
               text:_(@"No device")];
    [addressField setStringValue:@""];
    [connectButton setEnabled:NO];
    [self setWiredEnabled:NO];
    return;
  }

  if ([state hasPrefix:@"connected"]) {
    color = [NSColor colorWithCalibratedRed:0.16 green:0.70 blue:0.22 alpha:1];
    text = _(@"Connected");
  } else if ([state hasPrefix:@"connecting"] || [state hasPrefix:@"deactivating"]) {
    color = [NSColor colorWithCalibratedRed:0.93 green:0.72 blue:0.10 alpha:1];
    text = _(@"Connecting...");
  } else {
    color = [NSColor colorWithCalibratedRed:0.86 green:0.16 blue:0.14 alpha:1];
    if ([state isEqualToString:@"unavailable"])
      text = [self isWifi:d] ? _(@"Off") : _(@"No cable");
    else
      text = _(@"Disconnected");
  }
  [gauge setColor:color level:level text:text];

  [connectButton setTitle:[state hasPrefix:@"connected"] || [state hasPrefix:@"connecting"]
                              ? _(@"Disconnect") : _(@"Connect")];
  [connectButton setEnabled:!busy && ![state isEqualToString:@"unavailable"]];

  [self showAddress:d];

  if ([self isWifi:d]) {
    if (all)
      [self loadNetworks:NO];
    [self showRadio];
  } else if (all) {
    [self loadWired:d];
  }
}

- (void)showAddress:(NSDictionary *)d
{
  NSString *out = runNmcli(@[ @"-t", @"-f", @"IP4.ADDRESS", @"device", @"show",
                              [d objectForKey:@"device"] ], nil, YES, NULL);
  NSString *addr = nil;

  for (NSArray *f in terseLines(out)) {
    if ([f count] < 2)
      continue;
    if ([[f objectAtIndex:0] hasPrefix:@"IP4.ADDRESS"] && addr == nil)
      addr = [f objectAtIndex:1];
  }
  if (addr && [[d objectForKey:@"state"] hasPrefix:@"connected"]) {
    // (the gateway is in the box below: the line is short)
    NSString *s = [NSString stringWithFormat:@"%@ %@", _(@"Address:"), addr];
    if ([self isWifi:d] && [[d objectForKey:@"connection"] length])
      s = [NSString stringWithFormat:@"%@   %@", [d objectForKey:@"connection"], s];
    [addressField setStringValue:s];
  } else {
    [addressField setStringValue:@""];
  }
}

- (void)tick:(NSTimer *)t
{
  int st;
  NSString *out;

  if (busy || inMain > 0 || [[view window] isVisible] == NO || [view superview] == nil ||
      [NSApp modalWindow] != nil)
    return;
  // devices come and go (USB adapters, rfkill)
  out = runNmcli(@[ @"-t", @"-f", @"DEVICE,TYPE,STATE,CONNECTION", @"device" ], nil, YES, &st);
  {
    NSMutableArray *list = [NSMutableArray array];
    BOOL same = YES;
    for (NSArray *f in terseLines(out)) {
      if ([f count] < 4 || [[f objectAtIndex:2] isEqualToString:@"unmanaged"] ||
          !([[f objectAtIndex:1] isEqualToString:@"ethernet"] ||
            [[f objectAtIndex:1] isEqualToString:@"wifi"]))
        continue;
      [list addObject:@{
        @"device" : [f objectAtIndex:0],
        @"type" : [f objectAtIndex:1],
        @"state" : [f objectAtIndex:2],
        @"connection" : [f objectAtIndex:3]
      }];
    }
    if ([list count] != [devices count]) {
      same = NO;
    } else {
      NSUInteger i;
      for (i = 0; i < [list count]; i++) {
        if (![[[list objectAtIndex:i] objectForKey:@"device"]
                isEqualToString:[[devices objectAtIndex:i] objectForKey:@"device"]])
          same = NO;
      }
    }
    if (!same) {
      [self refreshDevices];
      return;
    }
    ASSIGN(devices, list);
  }
  if ([self isWifi:[self selectedDevice]])
    [self loadNetworks:NO];
  [self showDevice:NO];
}

- (void)deviceChanged:(id)sender
{
  NSInteger i = [devicePopUp indexOfSelectedItem];

  if (i >= 0 && i < (NSInteger)[devices count])
    ASSIGN(currentDevice, [[devices objectAtIndex:i] objectForKey:@"device"]);
  [self setMessage:@""];
  // after the menu has closed: reading the device's settings takes a moment
  [self performSelector:@selector(showDeviceAll) withObject:nil afterDelay:0.05];
}

- (void)showDeviceAll
{
  if (inMain > 0) {  // (in the middle of another nmcli: later)
    [self performSelector:@selector(showDeviceAll) withObject:nil afterDelay:0.2];
    return;
  }
  [view displayIfNeeded];
  [self showDevice:YES];
}

- (void)setMessage:(NSString *)msg
{
  [messageField setStringValue:msg ? msg : @""];
  [addressField setHidden:[msg length] > 0];
}

#pragma mark - Background actions

// nmcli in a thread; then the message (its output on failure) and a refresh
- (void)run:(NSArray *)args input:(NSString *)input message:(NSString *)msg
{
  busy = YES;
  [self setMessage:msg];
  [connectButton setEnabled:NO];
  [applyButton setEnabled:NO];
  [joinButton setEnabled:NO];
  [scanButton setEnabled:NO];
  [NSThread detachNewThreadSelector:@selector(runThread:)
                           toTarget:self
                         withObject:@{ @"args" : args, @"input" : input ? input : [NSNull null] }];
}

- (void)runThread:(NSDictionary *)job
{
  NSAutoreleasePool *pool = [NSAutoreleasePool new];
  int st = 0;
  id input = [job objectForKey:@"input"];
  NSString *out = runNmcli([job objectForKey:@"args"], (input == [NSNull null]) ? nil : input, NO, &st);

  [self performSelectorOnMainThread:@selector(runDone:)
                         withObject:@{ @"status" : [NSNumber numberWithInt:st], @"output" : out }
                      waitUntilDone:NO];
  [pool release];
}

- (void)runDone:(NSDictionary *)result
{
  int st = [[result objectForKey:@"status"] intValue];

  busy = NO;
  [applyButton setEnabled:YES];
  [joinButton setEnabled:YES];
  [scanButton setEnabled:YES];
  if (st == 0) {
    [self setMessage:@""];
  } else {
    NSString *err = firstLine([result objectForKey:@"output"]);
    if ([err length] == 0)
      err = [NSString stringWithFormat:_(@"Failed (%d)."), st];
    [self setMessage:err];
  }
  [self refreshDevices];
}

- (void)toggleConnection:(id)sender
{
  NSDictionary *d = [[[self selectedDevice] retain] autorelease];
  NSString *state = [d objectForKey:@"state"];
  NSString *dev = [d objectForKey:@"device"];

  if (d == nil || busy)
    return;
  if ([state hasPrefix:@"connected"] || [state hasPrefix:@"connecting"]) {
    [self run:@[ @"device", @"disconnect", dev ] input:nil message:_(@"Disconnecting...")];
  } else {
    [self run:@[ @"device", @"connect", dev ] input:nil message:_(@"Connecting...")];
  }
}

#pragma mark - Wired

- (void)setWiredEnabled:(BOOL)on
{
  BOOL manual = on && [methodPopUp indexOfSelectedItem] == 1;

  [methodPopUp setEnabled:on];
  [ipField setEnabled:manual];
  [prefixField setEnabled:manual];
  [gatewayField setEnabled:manual];
  [dnsField setEnabled:manual];
  [applyButton setEnabled:on];
}

// The connection of the wired device: the active one, else one bound to the
// device, else (none yet) the fields show automatic.
- (void)loadWired:(NSDictionary *)d
{
  NSString *dev = [d objectForKey:@"device"];
  NSString *uuid = nil;
  NSString *out;

  out = runNmcli(@[ @"-t", @"-f", @"UUID,TYPE,DEVICE,ACTIVE", @"connection", @"show" ], nil, YES, NULL);
  for (NSArray *f in terseLines(out)) {
    if ([f count] >= 4 && [[f objectAtIndex:1] isEqualToString:@"802-3-ethernet"] &&
        [[f objectAtIndex:2] isEqualToString:dev]) {
      uuid = [f objectAtIndex:0];
      break;
    }
  }
  if (uuid == nil) {
    for (NSArray *f in terseLines(out)) {
      if ([f count] < 2 || ![[f objectAtIndex:1] isEqualToString:@"802-3-ethernet"])
        continue;
      NSString *ifn = runNmcli(@[ @"-g", @"connection.interface-name", @"connection", @"show",
                                  [f objectAtIndex:0] ], nil, YES, NULL);
      ifn = [ifn stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
      if ([ifn isEqualToString:dev] || [ifn length] == 0) {
        uuid = [f objectAtIndex:0];
        break;
      }
    }
  }
  ASSIGN(wiredUUID, uuid);

  [methodPopUp selectItemAtIndex:0];
  [ipField setStringValue:@""];
  [prefixField setStringValue:@""];
  [gatewayField setStringValue:@""];
  [dnsField setStringValue:@""];
  if (uuid != nil) {
    out = runNmcli(@[ @"-t", @"-f", @"ipv4.method,ipv4.addresses,ipv4.gateway,ipv4.dns",
                      @"connection", @"show", uuid ], nil, YES, NULL);
    for (NSArray *f in terseLines(out)) {
      NSString *k, *v;
      if ([f count] < 2)
        continue;
      k = [f objectAtIndex:0];
      v = [f objectAtIndex:1];
      if ([v isEqualToString:@"--"])
        v = @"";
      if ([k isEqualToString:@"ipv4.method"]) {
        [methodPopUp selectItemAtIndex:[v isEqualToString:@"manual"] ? 1 : 0];
      } else if ([k isEqualToString:@"ipv4.addresses"] && [v length]) {
        NSString *a = [[v componentsSeparatedByString:@","] objectAtIndex:0];
        NSArray *p = [a componentsSeparatedByString:@"/"];
        [ipField setStringValue:[p objectAtIndex:0]];
        if ([p count] > 1)
          [prefixField setStringValue:[p objectAtIndex:1]];
      } else if ([k isEqualToString:@"ipv4.gateway"]) {
        [gatewayField setStringValue:v];
      } else if ([k isEqualToString:@"ipv4.dns"]) {
        [dnsField setStringValue:[v stringByReplacingOccurrencesOfString:@"," withString:@" "]];
      }
    }
  }
  // automatic: show what the DHCP server gave (greyed)
  if ([methodPopUp indexOfSelectedItem] == 0) {
    out = runNmcli(@[ @"-t", @"-f", @"IP4.ADDRESS,IP4.GATEWAY,IP4.DNS", @"device", @"show", dev ],
                   nil, YES, NULL);
    NSMutableArray *dns = [NSMutableArray array];
    for (NSArray *f in terseLines(out)) {
      if ([f count] < 2)
        continue;
      NSString *k = [f objectAtIndex:0], *v = [f objectAtIndex:1];
      if ([k hasPrefix:@"IP4.ADDRESS"] && [[ipField stringValue] length] == 0) {
        NSArray *p = [v componentsSeparatedByString:@"/"];
        [ipField setStringValue:[p objectAtIndex:0]];
        if ([p count] > 1)
          [prefixField setStringValue:[p objectAtIndex:1]];
      } else if ([k isEqualToString:@"IP4.GATEWAY"]) {
        [gatewayField setStringValue:v];
      } else if ([k hasPrefix:@"IP4.DNS"]) {
        [dns addObject:v];
      }
    }
    [dnsField setStringValue:[dns componentsJoinedByString:@" "]];
  }
  [self setWiredEnabled:YES];
}

- (void)methodChanged:(id)sender
{
  [self setWiredEnabled:YES];
}

static BOOL validIPv4(NSString *s)
{
  NSArray *p = [s componentsSeparatedByString:@"."];
  if ([p count] != 4)
    return NO;
  for (NSString *x in p) {
    if ([x length] == 0 || [x length] > 3 ||
        [x rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location !=
            NSNotFound || [x intValue] > 255)
      return NO;
  }
  return YES;
}

- (void)applyWired:(id)sender
{
  NSDictionary *d = [[[self selectedDevice] retain] autorelease];
  NSString *dev = [d objectForKey:@"device"];
  NSMutableArray *args;
  NSString *uuid = wiredUUID;
  NSString *ip, *gw, *dns;
  int prefix;

  if (d == nil || busy)
    return;
  [[view window] makeFirstResponder:nil];

  if (uuid == nil) {
    // no connection for this device yet: make one
    int st;
    NSString *name = [NSString stringWithFormat:@"%@ %@", _(@"Wired"), dev];
    NSString *out = runNmcli(@[ @"connection", @"add", @"type", @"ethernet", @"ifname", dev,
                                @"con-name", name ], nil, NO, &st);
    if (st != 0) {
      [self setMessage:firstLine(out)];
      return;
    }
    [self loadWired:d];
    uuid = wiredUUID;
    if (uuid == nil)
      return;
  }

  args = [NSMutableArray arrayWithObjects:@"connection", @"modify", uuid, nil];
  if ([methodPopUp indexOfSelectedItem] == 0) {
    [args addObjectsFromArray:@[ @"ipv4.method", @"auto", @"ipv4.addresses", @"",
                                 @"ipv4.gateway", @"", @"ipv4.dns", @"" ]];
  } else {
    ip = [[ipField stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    gw = [[gatewayField stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    dns = [[dnsField stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    prefix = [[prefixField stringValue] length] ? [prefixField intValue] : 24;
    if (!validIPv4(ip) || prefix < 1 || prefix > 32) {
      [self setMessage:_(@"Check the IP address.")];
      return;
    }
    if ([gw length] && !validIPv4(gw)) {
      [self setMessage:_(@"Check the gateway.")];
      return;
    }
    for (NSString *x in [dns componentsSeparatedByCharactersInSet:
                                 [NSCharacterSet characterSetWithCharactersInString:@" ,"]]) {
      if ([x length] && !validIPv4(x)) {
        [self setMessage:_(@"Check the DNS servers.")];
        return;
      }
    }
    dns = [[[dns componentsSeparatedByCharactersInSet:
                     [NSCharacterSet characterSetWithCharactersInString:@" ,"]]
        filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]]
        componentsJoinedByString:@","];
    [args addObjectsFromArray:@[ @"ipv4.method", @"manual",
                                 @"ipv4.addresses", [NSString stringWithFormat:@"%@/%d", ip, prefix],
                                 @"ipv4.gateway", gw, @"ipv4.dns", dns ]];
  }
  {
    int st;
    NSString *out = runNmcli(args, nil, NO, &st);
    if (st != 0) {
      [self setMessage:firstLine(out)];
      return;
    }
  }
  // the new settings take effect when the connection comes up again
  [self run:@[ @"connection", @"up", uuid, @"ifname", dev ] input:nil message:_(@"Applying...")];
}

#pragma mark - Wireless

- (void)showRadio
{
  NSString *out = runNmcli(@[ @"radio", @"wifi" ], nil, YES, NULL);
  BOOL on = [out hasPrefix:@"enabled"];

  [radioSwitch setState:on ? NSOnState : NSOffState];
  [scanButton setEnabled:on && !busy];
  [joinButton setEnabled:on && !busy && [wifiTable selectedRow] >= 0];
  [forgetButton setEnabled:[self savedConnectionForSelected] != nil];
}

- (void)radioChanged:(id)sender
{
  [self run:@[ @"radio", @"wifi", ([radioSwitch state] == NSOnState) ? @"on" : @"off" ]
       input:nil
     message:@""];
}

// the networks seen (strongest first, one row per name); rescan asks the
// device to look again (a few seconds)
static NSInteger compareNetworks(id a, id b, void *context)
{
  BOOL ua = [[a objectForKey:@"inuse"] boolValue], ub = [[b objectForKey:@"inuse"] boolValue];
  if (ua != ub)
    return ua ? NSOrderedAscending : NSOrderedDescending;
  return [[a objectForKey:@"ssid"] localizedCaseInsensitiveCompare:[b objectForKey:@"ssid"]];
}

- (void)loadNetworks:(BOOL)rescan
{
  NSDictionary *d = [[[self selectedDevice] retain] autorelease];
  NSString *out;
  NSMutableArray *list = [NSMutableArray array];
  NSMutableSet *seen = [NSMutableSet set];
  NSString *selected = nil;
  NSInteger row = [wifiTable selectedRow];

  if (d == nil || ![self isWifi:d])
    return;
  if (row >= 0 && row < (NSInteger)[networks count])
    // (kept: the old list is released below)
    selected = [[[[networks objectAtIndex:row] objectForKey:@"ssid"] copy] autorelease];
  out = runNmcli(@[ @"-t", @"-f", @"IN-USE,SSID,SIGNAL,SECURITY", @"device", @"wifi", @"list",
                    @"ifname", [d objectForKey:@"device"], @"--rescan", rescan ? @"yes" : @"no" ],
                 nil, YES, NULL);
  for (NSArray *f in terseLines(out)) {
    if ([f count] < 4 || [[f objectAtIndex:1] length] == 0)
      continue;  // hidden networks have no name
    if ([seen containsObject:[f objectAtIndex:1]]) {
      if ([[f objectAtIndex:0] isEqualToString:@"*"]) {
        // the one in use wins over a stronger one of the same name
        for (NSUInteger i = 0; i < [list count]; i++) {
          if ([[[list objectAtIndex:i] objectForKey:@"ssid"] isEqualToString:[f objectAtIndex:1]]) {
            NSMutableDictionary *m = [[[list objectAtIndex:i] mutableCopy] autorelease];
            [m setObject:@YES forKey:@"inuse"];
            [list replaceObjectAtIndex:i withObject:m];
          }
        }
      }
      continue;
    }
    [seen addObject:[f objectAtIndex:1]];
    [list addObject:@{
      @"inuse" : [NSNumber numberWithBool:[[f objectAtIndex:0] isEqualToString:@"*"]],
      @"ssid" : [f objectAtIndex:1],
      @"signal" : [NSNumber numberWithInt:[[f objectAtIndex:2] intValue]],
      @"security" : [f objectAtIndex:3]
    }];
  }
  // a steady order (the signal changes all the time): the one in use, then
  // by name
  [list sortUsingFunction:compareNetworks context:NULL];
  ASSIGN(networks, list);
  [wifiTable reloadData];
  [wifiTable deselectAll:nil];
  if (selected) {
    for (NSUInteger i = 0; i < [networks count]; i++) {
      if ([[[networks objectAtIndex:i] objectForKey:@"ssid"] isEqualToString:selected]) {
        [wifiTable selectRow:i byExtendingSelection:NO];
        break;
      }
    }
  }
}

- (void)scan:(id)sender
{
  [self setMessage:_(@"Looking for networks...")];
  [view display];
  [self loadNetworks:YES];
  [self setMessage:[networks count] ? @"" : _(@"No networks found.")];
  [self showRadio];
}

- (NSDictionary *)selectedNetwork
{
  NSInteger row = [wifiTable selectedRow];
  if (row < 0 || row >= (NSInteger)[networks count])
    return nil;
  return [networks objectAtIndex:row];
}

// a saved connection for the selected network (its name is the network's)
- (NSString *)savedConnectionForSelected
{
  NSDictionary *n = [[[self selectedNetwork] retain] autorelease];
  NSString *out;

  if (n == nil)
    return nil;
  out = runNmcli(@[ @"-t", @"-f", @"NAME,UUID,TYPE", @"connection", @"show" ], nil, YES, NULL);
  for (NSArray *f in terseLines(out)) {
    if ([f count] >= 3 && [[f objectAtIndex:2] isEqualToString:@"802-11-wireless"] &&
        [[f objectAtIndex:0] isEqualToString:[n objectForKey:@"ssid"]])
      return [f objectAtIndex:1];
  }
  return nil;
}

- (NSString *)askPasswordFor:(NSString *)ssid
{
  NSPanel *panel;
  NSView *c;
  NSTextField *label;
  NSSecureTextField *field;
  NSButton *ok, *cancel;
  NSInteger result;
  NSString *password = nil;

  panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 320, 110)
                                     styleMask:NSTitledWindowMask
                                       backing:NSBackingStoreBuffered
                                         defer:YES];
  [panel setTitle:_(@"Wireless Network")];
  c = [panel contentView];
  label = [self label:[NSString stringWithFormat:_(@"Password for \"%@\":"), ssid]
                frame:NSMakeRect(12, 76, 296, 20)];
  [c addSubview:label];
  field = [[[NSSecureTextField alloc] initWithFrame:NSMakeRect(12, 48, 296, 22)] autorelease];
  [c addSubview:field];
  cancel = [[[NSButton alloc] initWithFrame:NSMakeRect(140, 10, 80, 24)] autorelease];
  [cancel setTitle:_(@"Cancel")];
  [cancel setTarget:NSApp];
  [cancel setAction:@selector(abortModal)];
  [cancel setKeyEquivalent:@"\e"];
  [c addSubview:cancel];
  ok = [[[NSButton alloc] initWithFrame:NSMakeRect(228, 10, 80, 24)] autorelease];
  [ok setTitle:_(@"Connect")];
  [ok setTarget:NSApp];
  [ok setAction:@selector(stopModal)];
  [ok setKeyEquivalent:@"\r"];
  [c addSubview:ok];
  [field setTarget:NSApp];
  [field setAction:@selector(stopModal)];
  [panel center];
  [panel setInitialFirstResponder:field];
  [panel makeKeyAndOrderFront:nil];
  [panel makeFirstResponder:field];
  result = [NSApp runModalForWindow:panel];
  if (result == NSRunStoppedResponse)
    password = [[[field stringValue] copy] autorelease];
  [panel orderOut:nil];
  [panel release];
  return password;
}

- (void)join:(id)sender
{
  NSDictionary *d = [[[self selectedDevice] retain] autorelease];
  NSDictionary *n = [[[self selectedNetwork] retain] autorelease];
  NSString *ssid = [n objectForKey:@"ssid"];
  NSString *saved;
  NSString *password = nil;
  NSString *sec;
  NSString *dev;

  if (d == nil || n == nil || busy)
    return;
  saved = [self savedConnectionForSelected];
  if (saved != nil) {
    [self run:@[ @"connection", @"up", saved, @"ifname", [d objectForKey:@"device"] ]
         input:nil
       message:[NSString stringWithFormat:_(@"Connecting to \"%@\"..."), ssid]];
    return;
  }
  sec = [n objectForKey:@"security"];
  // the lists are replaced (the timer) while the password panel is up: keep
  // the names
  ssid = [[ssid copy] autorelease];
  dev = [[[d objectForKey:@"device"] copy] autorelease];
  if ([sec length] && ![sec isEqualToString:@"--"]) {
    password = [self askPasswordFor:ssid];
    if (password == nil)
      return;
  }
  // the password goes to nmcli's standard input (--ask), not its arguments
  [self run:@[ @"--ask", @"device", @"wifi", @"connect", ssid, @"ifname", dev ]
       input:password ? [password stringByAppendingString:@"\n"] : @"\n"
     message:[NSString stringWithFormat:_(@"Connecting to \"%@\"..."), ssid]];
}

- (void)forget:(id)sender
{
  NSString *saved = [self savedConnectionForSelected];
  NSDictionary *n = [[[self selectedNetwork] retain] autorelease];

  if (saved == nil || busy)
    return;
  if (NSRunAlertPanel(_(@"Wireless"),
                      [NSString stringWithFormat:_(@"Forget \"%@\" and its password?"),
                                                 [n objectForKey:@"ssid"]],
                      _(@"Forget"), _(@"Cancel"), nil) != NSAlertDefaultReturn)
    return;
  [self run:@[ @"connection", @"delete", saved ] input:nil message:@""];
}

#pragma mark - Table

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tv
{
  return [networks count];
}

- (id)tableView:(NSTableView *)tv objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row
{
  NSDictionary *n = [networks objectAtIndex:row];
  NSString *ident = [col identifier];

  if ([ident isEqualToString:@"inuse"])
    return [[n objectForKey:@"inuse"] boolValue] ? @"✓" : @"";
  if ([ident isEqualToString:@"ssid"])
    return [n objectForKey:@"ssid"];
  if ([ident isEqualToString:@"signal"])
    return [NSString stringWithFormat:@"%@%%", [n objectForKey:@"signal"]];
  if ([ident isEqualToString:@"security"]) {
    NSString *s = [n objectForKey:@"security"];
    return ([s length] && ![s isEqualToString:@"--"]) ? s : _(@"None");
  }
  return @"";
}

- (void)tableViewSelectionDidChange:(NSNotification *)n
{
  [joinButton setEnabled:!busy && [wifiTable selectedRow] >= 0 && [radioSwitch state] == NSOnState];
  [forgetButton setEnabled:[self savedConnectionForSelected] != nil];
}

@end
