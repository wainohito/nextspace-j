/*
  FCChart.m
*/

#import "FCChart.h"
#import "FCDocument.h"

/* the colours of the series: muted, with black edges as NeXT drew them */
static NSColor *seriesColor(NSUInteger i)
{
  static const CGFloat c[][3] = {
    {0.30, 0.42, 0.68}, {0.78, 0.36, 0.26}, {0.40, 0.62, 0.36}, {0.86, 0.70, 0.28},
    {0.52, 0.38, 0.62}, {0.32, 0.62, 0.66}, {0.55, 0.55, 0.55}, {0.62, 0.45, 0.30},
  };
  NSUInteger k = i % (sizeof(c) / sizeof(c[0]));
  return [NSColor colorWithCalibratedRed:c[k][0] green:c[k][1] blue:c[k][2] alpha:1];
}

static NSColor *shade(NSColor *c, CGFloat f)
{
  NSColor *r = [c colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
  return [NSColor colorWithCalibratedRed:MIN(1, [r redComponent] * f) green:MIN(1, [r greenComponent] * f)
                                    blue:MIN(1, [r blueComponent] * f) alpha:1];
}

/* the chart's window: its title follows the document's */
@interface FCChartController : NSWindowController
{
@public
  __unsafe_unretained FCChart *chart;
}
@end

@implementation FCChartController
- (NSString *) windowTitleForDocumentDisplayName: (NSString *)name
{
  return [NSString stringWithFormat:@"%@ — %@", name, [chart title]];
}
@end

@implementation FCChart

+ (NSArray *) typeNames
{
  return [NSArray arrayWithObjects:_(@"Vertical Bars"), _(@"Horizontal Bars"), _(@"Stacked Bars"),
                  _(@"3-D Bars"), _(@"Lines"), _(@"Areas"), _(@"Pie"), _(@"Scatter (XY)"),
                  _(@"High-Low-Close"), nil];
}

static NSArray *mutableEntries(NSArray *a)
{
  NSMutableArray *m = [NSMutableArray array];
  for (NSArray *e in a)
    if ([e isKindOfClass:[NSArray class]])
      [m addObject:[NSArray arrayWithArray:e]];
  return m;
}

- (id) initWithDocument: (FCDocument *)d number: (NSUInteger)n
                 series: (NSArray *)s points: (NSArray *)p base: (NSArray *)b
{
  self = [super init];
  doc = d;
  number = n;
  type = FCChartBars;
  series = [mutableEntries(s) mutableCopy];
  points = [mutableEntries(p) mutableCopy];
  base = b ? [b copy] : [NSArray array];
  shapes = [NSMutableArray array];
  return self;
}

- (id) initWithDocument: (FCDocument *)d propertyList: (NSDictionary *)pl
{
  self = [self initWithDocument:d number:[[pl objectForKey:@"number"] unsignedIntegerValue]
                         series:[pl objectForKey:@"series"] points:[pl objectForKey:@"points"]
                           base:[pl objectForKey:@"base"]];
  type = [[pl objectForKey:@"type"] intValue];
  if (type < 0 || type >= FCChartTypeCount)
    type = FCChartBars;
  title = [[pl objectForKey:@"title"] copy];
  frame = [[pl objectForKey:@"frame"] copy];
  for (NSDictionary *d in [pl objectForKey:@"shapes"])
    if ([d isKindOfClass:[NSDictionary class]] && [d objectForKey:@"kind"])
      [shapes addObject:[d mutableCopy]];
  return self;
}

- (NSDictionary *) propertyList
{
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  [d setObject:[NSNumber numberWithUnsignedInteger:number] forKey:@"number"];
  [d setObject:[NSNumber numberWithInt:type] forKey:@"type"];
  [d setObject:series forKey:@"series"];
  [d setObject:points forKey:@"points"];
  [d setObject:base forKey:@"base"];
  if ([title length])
    [d setObject:title forKey:@"title"];
  if ([shapes count])
    [d setObject:shapes forKey:@"shapes"];
  if (window)
    [d setObject:[window stringWithSavedFrame] forKey:@"frame"];
  else if (frame)
    [d setObject:frame forKey:@"frame"];
  return d;
}

- (NSUInteger) number { return number; }
- (NSMutableArray *) shapes { return shapes; }
- (int) tool { return tool; }

- (void) setTool: (int)t
{
  tool = t;
  [toolMatrix selectCellAtRow:t column:0];
  NSInteger k;
  for (k = 0; k < FCToolCount; k++)
    [[toolMatrix cellAtRow:k column:0] setState:k == t ? NSOnState : NSOffState];
  [toolMatrix setNeedsDisplay:YES];
}

- (void) toolChosen: (id)sender
{
  [self setTool:(int)[toolMatrix selectedRow]];
  [window makeFirstResponder:view];
}

- (void) shapesChanged
{
  [doc updateChangeCount:NSChangeDone];
  [view setNeedsDisplay:YES];
}

/* the pictures of the tools, drawn here (22 x 22) */
static NSImage *toolImage(int t)
{
  NSImage *im = [[NSImage alloc] initWithSize:NSMakeSize(22, 22)];
  [im lockFocus];
  [[NSColor blackColor] set];
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p setLineWidth:1.5];
  switch (t) {
  case FCToolSelect:   /* the pointer */
    [p moveToPoint:NSMakePoint(7, 19)];
    [p lineToPoint:NSMakePoint(7, 4)];
    [p lineToPoint:NSMakePoint(10.5, 8)];
    [p lineToPoint:NSMakePoint(13.5, 2.5)];
    [p lineToPoint:NSMakePoint(15.5, 3.5)];
    [p lineToPoint:NSMakePoint(12.5, 9)];
    [p lineToPoint:NSMakePoint(17, 9.5)];
    [p closePath];
    [p fill];
    break;
  case FCToolText:
    [@"A" drawAtPoint:NSMakePoint(5, 1) withAttributes:
                [NSDictionary dictionaryWithObject:[NSFont boldSystemFontOfSize:17] forKey:NSFontAttributeName]];
    break;
  case FCToolLine:
  case FCToolArrow:
    [p moveToPoint:NSMakePoint(3, 3)];
    [p lineToPoint:NSMakePoint(19, 19)];
    [p stroke];
    if (t == FCToolArrow) {
      NSBezierPath *h = [NSBezierPath bezierPath];
      [h moveToPoint:NSMakePoint(19, 19)];
      [h lineToPoint:NSMakePoint(11, 17)];
      [h lineToPoint:NSMakePoint(17, 11)];
      [h closePath];
      [h fill];
    }
    break;
  case FCToolRect:
    [p appendBezierPathWithRect:NSMakeRect(3.5, 5.5, 15, 11)];
    [p stroke];
    break;
  case FCToolOval:
    [p appendBezierPathWithOvalInRect:NSMakeRect(2.5, 5.5, 17, 11)];
    [p stroke];
    break;
  }
  [im unlockFocus];
  return im;
}
- (int) type { return type; }
- (NSWindow *) window { return window; }

/* the title: given, or "Graph n" */
- (NSString *) title
{
  if ([title length])
    return title;
  return [NSString stringWithFormat:_(@"Graph %lu"), (unsigned long)number];
}

- (void) setType: (int)t
{
  type = t;
  [typePopup selectItemAtIndex:t];
  [self refresh];
}

- (void) setSeries: (NSArray *)s points: (NSArray *)p base: (NSArray *)b
{
  series = [mutableEntries(s) mutableCopy];
  points = [mutableEntries(p) mutableCopy];
  base = b ? [b copy] : [NSArray array];
  [doc updateChangeCount:NSChangeDone];
  [self refresh];
}

- (void) addSeries: (NSArray *)s
{
  for (NSArray *e in mutableEntries(s))
    if (![series containsObject:e])
      [series addObject:e];
  [doc updateChangeCount:NSChangeDone];
  [self refresh];
}

- (void) swap: (id)sender
{
  NSMutableArray *t = series;
  series = points;
  points = t;
  [doc updateChangeCount:NSChangeDone];
  [self refresh];
}

/* ------------------------------------------------------------- the data */

- (void) resolve
{
  itemsById = [NSMutableDictionary dictionary];
  for (MXCategory *c in [[doc sheet] categories])
    for (MXItem *i in [c items])
      [itemsById setObject:i forKey:[NSNumber numberWithUnsignedInteger:[i uid]]];
}

/* the entries whose items are all still there */
- (NSArray *) live: (NSArray *)entries
{
  NSMutableArray *a = [NSMutableArray array];
  for (NSArray *e in entries) {
    BOOL ok = [e count] > 0;
    for (NSNumber *u in e)
      if (![itemsById objectForKey:u])
        ok = NO;
    if (ok)
      [a addObject:e];
  }
  return a;
}

/* names of entries: the names of their items, less those all of them share */
- (NSArray *) namesOf: (NSArray *)entries
{
  NSMutableArray *names = [NSMutableArray array];
  NSCountedSet *count = [NSCountedSet set];
  for (NSArray *e in entries)
    for (NSNumber *u in e)
      [count addObject:u];
  for (NSArray *e in entries) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSNumber *u in e)
      if ([entries count] < 2 || [count countForObject:u] < [entries count])
        [parts addObject:[[itemsById objectForKey:u] name]];
    if ([parts count] == 0)
      for (NSNumber *u in e)
        [parts addObject:[[itemsById objectForKey:u] name]];
    [names addObject:[parts componentsJoinedByString:@":"]];
  }
  return names;
}

- (NSArray *) seriesNames
{
  [self resolve];
  return [self namesOf:[self live:series]];
}

- (NSArray *) pointNames
{
  [self resolve];
  return [self namesOf:[self live:points]];
}

/* the cell of a series and a point: their items, the base, else the
   item the worksheet shows */
- (MXCell *) cellOf: (NSArray *)s and: (NSArray *)p
{
  NSMutableSet *ids = [NSMutableSet setWithArray:s];
  [ids addObjectsFromArray:p];
  NSMutableArray *cell = [NSMutableArray array];
  for (MXCategory *c in [[doc sheet] categories]) {
    MXItem *found = nil;
    for (NSArray *src in [NSArray arrayWithObjects:s, p, base, nil])
      for (NSNumber *u in src) {
        MXItem *i = [itemsById objectForKey:u];
        if (!found && [i category] == c)
          found = i;
      }
    [cell addObject:found ? found : [doc pageItemOf:c]];
  }
  return cell;
}

- (NSNumber *) valueOfSeries: (NSUInteger)si point: (NSUInteger)pi
{
  NSArray *ls = [self live:series], *lp = [self live:points];
  if (si >= [ls count] || pi >= [lp count])
    return nil;
  id v = [[doc sheet] valueOfCell:[self cellOf:[ls objectAtIndex:si] and:[lp objectAtIndex:pi]]];
  return [v isKindOfClass:[NSNumber class]] ? v : nil;
}

- (NSDictionary *) format
{
  NSArray *ls = [self live:series], *lp = [self live:points];
  if ([ls count] == 0 || [lp count] == 0)
    return nil;
  return [doc formatOfCell:[self cellOf:[ls objectAtIndex:0] and:[lp objectAtIndex:0]]];
}

- (NSString *) string: (double)v
{
  return [FCFormat string:[NSNumber numberWithDouble:v] format:[self format]];
}

/* ------------------------------------------------------------ the window */

- (void) show
{
  if (window) {
    [window makeKeyAndOrderFront:nil];
    return;
  }
  NSRect r = NSMakeRect(180 + 24 * (number % 6), 140 - 20 * (number % 6), 560, 400);
  window = [[NSWindow alloc] initWithContentRect:r
                                       styleMask:NSTitledWindowMask | NSClosableWindowMask
                                                 | NSMiniaturizableWindowMask | NSResizableWindowMask
                                         backing:NSBackingStoreBuffered defer:NO];
  [window setMinSize:NSMakeSize(360, 260)];
  [window setReleasedWhenClosed:NO];
  if (frame)
    [window setFrameFromString:frame];
  NSView *content = [window contentView];
  NSRect b = [content bounds];

  /* the bar of controls: the type, Swap, the title */
  typePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(8, b.size.height - 32, 150, 24) pullsDown:NO];
  [typePopup addItemsWithTitles:[FCChart typeNames]];
  [typePopup selectItemAtIndex:type];
  [typePopup setTarget:self];
  [typePopup setAction:@selector(typeChosen:)];
  [typePopup setAutoresizingMask:NSViewMinYMargin];
  [content addSubview:typePopup];
  NSButton *sw = [[NSButton alloc] initWithFrame:NSMakeRect(164, b.size.height - 32, 120, 24)];
  [sw setTitle:_(@"Swap Series")];
  [sw setTarget:self];
  [sw setAction:@selector(swap:)];
  [sw setAutoresizingMask:NSViewMinYMargin];
  [content addSubview:sw];
  titleField = [[NSTextField alloc] initWithFrame:NSMakeRect(292, b.size.height - 32, b.size.width - 300, 24)];
  [titleField setStringValue:[self title]];
  [titleField setTarget:self];
  [titleField setAction:@selector(titleChanged:)];
  [titleField setDelegate:(id)self];
  [titleField setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  [content addSubview:titleField];

  /* the palette of tools, on the left */
  NSButtonCell *proto = [[NSButtonCell alloc] init];
  [proto setButtonType:NSPushOnPushOffButton];
  [proto setImagePosition:NSImageOnly];
  toolMatrix = [[NSMatrix alloc] initWithFrame:NSMakeRect(4, b.size.height - 44 - FCToolCount * 30, 30, FCToolCount * 30)
                                          mode:NSRadioModeMatrix prototype:proto
                                  numberOfRows:FCToolCount numberOfColumns:1];
  [toolMatrix setCellSize:NSMakeSize(30, 30)];
  [toolMatrix setIntercellSpacing:NSMakeSize(0, 0)];
  NSArray *tips = [NSArray arrayWithObjects:_(@"Select and move"), _(@"Text"), _(@"Line"), _(@"Arrow"),
                           _(@"Rectangle"), _(@"Oval"), nil];
  int k;
  for (k = 0; k < FCToolCount; k++) {
    NSButtonCell *c = [toolMatrix cellAtRow:k column:0];
    [c setImage:toolImage(k)];
    [toolMatrix setToolTip:[tips objectAtIndex:k] forCell:c];
  }
  [toolMatrix setTarget:self];
  [toolMatrix setAction:@selector(toolChosen:)];
  [toolMatrix setAutoresizingMask:NSViewMinYMargin];
  [content addSubview:toolMatrix];

  view = [[FCChartView alloc] initWithFrame:NSMakeRect(38, 0, b.size.width - 38, b.size.height - 40) chart:self];
  [view setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [content addSubview:view];

  FCChartController *wc = [[FCChartController alloc] initWithWindow:window];
  wc->chart = self;
  [wc setShouldCloseDocument:NO];
  [doc addWindowController:wc];
  [window setDelegate:(id)self];
  [window makeFirstResponder:view];
  [self setTool:FCToolSelect];
  [wc synchronizeWindowTitleWithDocumentName];
  [window makeKeyAndOrderFront:nil];
}

- (void) typeChosen: (id)sender
{
  type = (int)[typePopup indexOfSelectedItem];
  [doc updateChangeCount:NSChangeDone];
  [self refresh];
}

- (void) titleChanged: (id)sender
{
  NSString *t = [[titleField stringValue] stringByTrimmingCharactersInSet:
                                            [NSCharacterSet whitespaceCharacterSet]];
  NSString *old = [self title];
  title = [t length] ? [t copy] : nil;
  if (![old isEqualToString:[self title]])
    [doc updateChangeCount:NSChangeDone];
  [[window windowController] synchronizeWindowTitleWithDocumentName];
  [view setNeedsDisplay:YES];
  [window makeFirstResponder:view];
}

- (void) controlTextDidEndEditing: (NSNotification *)n
{
  [self titleChanged:nil];
}

- (void) refresh
{
  [view setNeedsDisplay:YES];
}

- (void) windowDidBecomeKey: (NSNotification *)n
{
  [doc chartBecameKey:self];
}

/* closing the window takes the graph away (the user is asked first) */
- (BOOL) windowShouldClose: (id)sender
{
  if (!window || [doc isClosing])
    return YES;
  return NSRunAlertPanel(_(@"Close Graph"), _(@"Closing the window deletes %@ from the worksheet."),
                         _(@"Delete"), _(@"Cancel"), nil, [self title]) == NSAlertDefaultReturn;
}

- (void) windowWillClose: (NSNotification *)n
{
  NSWindow *w = window;
  window = nil;
  [w setDelegate:nil];
  [doc chartClosed:self];
}

- (void) close
{
  [window close];
}

- (NSData *) picture
{
  return [view picture];
}
@end

/* -------------------------------------------------------------- drawing */

@implementation FCChartView

- (id) initWithFrame: (NSRect)r chart: (FCChart *)c
{
  self = [super initWithFrame:r];
  chart = c;
  return self;
}

- (BOOL) acceptsFirstResponder { return YES; }

static NSDictionary *attrs(CGFloat size, BOOL bold, NSColor *color)
{
  return [NSDictionary dictionaryWithObjectsAndKeys:
                         bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size],
                       NSFontAttributeName, color ? color : [NSColor blackColor],
                       NSForegroundColorAttributeName, nil];
}

/* text centred at x, with its top at y (non flipped: y is the top) */
static void text(NSString *s, NSPoint p, int align, NSDictionary *a)
{
  NSSize sz = [s sizeWithAttributes:a];
  CGFloat x = align < 0 ? p.x : align > 0 ? p.x - sz.width : p.x - sz.width / 2;
  [s drawAtPoint:NSMakePoint(x, p.y - sz.height) withAttributes:a];
}

/* a step for about n ticks over a range: 1, 2, 2.5, 5 x 10^k */
static double niceStep(double range, int n)
{
  if (range <= 0)
    return 1;
  double raw = range / n, mag = pow(10, floor(log10(raw)));
  double f = raw / mag;
  double nf = f <= 1 ? 1 : f <= 2 ? 2 : f <= 2.5 ? 2.5 : f <= 5 ? 5 : 10;
  return nf * mag;
}

static void frameRect(NSRect r)
{
  [[NSColor blackColor] set];
  NSFrameRectWithWidth(r, 1);
}

- (void) drawRect: (NSRect)dirty
{
  [self drawChart];
  [self drawShapes];
}

- (void) drawChart
{
  NSRect b = [self bounds];
  [[NSColor colorWithCalibratedWhite:0.85 alpha:1] set];
  NSRectFill(b);

  NSArray *sn = [chart seriesNames], *pn = [chart pointNames];
  int type = [chart type];
  NSDictionary *small = attrs(10, NO, nil), *label = attrs(11, NO, nil);

  /* the title */
  text([chart title], NSMakePoint(NSMidX(b), NSMaxY(b) - 8), 0, attrs(14, YES, nil));
  NSRect area = NSMakeRect(b.origin.x + 12, b.origin.y + 10, b.size.width - 24, b.size.height - 44);

  if ([sn count] == 0 || [pn count] == 0) {
    text(_(@"No data: select cells or items in the worksheet and choose Graph > Replace Graph"),
         NSMakePoint(NSMidX(b), NSMidY(b)), 0, label);
    return;
  }

  /* the legend, on the right: the series (the points for a pie) */
  NSArray *legend = type == FCChartPie ? ([pn count] > 1 ? pn : sn)
                  : type == FCChartScatter ? [sn subarrayWithRange:NSMakeRange([sn count] > 1 ? 1 : 0,
                                                                         [sn count] > 1 ? [sn count] - 1 : 1)]
                  : type == FCChartStock ? [NSArray array] : sn;
  if ([legend count]) {
    CGFloat lw = 0;
    for (NSString *s in legend)
      lw = MAX(lw, [s sizeWithAttributes:small].width);
    lw = MIN(lw + 30, area.size.width * 0.35);
    CGFloat lh = MIN([legend count], 20) * 16 + 10;
    NSRect lr = NSMakeRect(NSMaxX(area) - lw, NSMidY(area) - lh / 2, lw, lh);
    [[NSColor whiteColor] set];
    NSRectFill(lr);
    frameRect(lr);
    NSUInteger i;
    for (i = 0; i < [legend count] && i < 20; i++) {
      CGFloat y = NSMaxY(lr) - 8 - i * 16;
      NSRect sw = NSMakeRect(lr.origin.x + 6, y - 11, 12, 10);
      [seriesColor(i) set];
      NSRectFill(sw);
      frameRect(sw);
      [NSGraphicsContext saveGraphicsState];
      NSRectClip(NSMakeRect(lr.origin.x, lr.origin.y, lr.size.width - 4, lr.size.height));
      text([legend objectAtIndex:i], NSMakePoint(lr.origin.x + 24, y), -1, small);
      [NSGraphicsContext restoreGraphicsState];
    }
    area.size.width -= lw + 12;
  }

  if (type == FCChartPie) {
    [self drawPieIn:area series:sn points:pn];
    return;
  }
  [self drawAxesChartIn:area series:sn points:pn type:type label:small];
}

/* ------------------------------------------------------------------ pie */

- (void) drawPieIn: (NSRect)area series: (NSArray *)sn points: (NSArray *)pn
{
  /* one series over the points, or (one point) the series */
  BOOL bySeries = [pn count] == 1 && [sn count] > 1;
  NSUInteger n = bySeries ? [sn count] : [pn count], i;
  double total = 0, v[n];
  for (i = 0; i < n; i++) {
    NSNumber *x = bySeries ? [chart valueOfSeries:i point:0] : [chart valueOfSeries:0 point:i];
    v[i] = x ? MAX(0, [x doubleValue]) : 0;
    total += v[i];
  }
  if (total <= 0)
    return;
  CGFloat r = MIN(area.size.width, area.size.height) / 2 - 24;
  NSPoint c = NSMakePoint(NSMidX(area), NSMidY(area));
  NSDictionary *small = attrs(10, NO, nil);
  /* a shadow, then the slices from the top, clockwise */
  NSBezierPath *sh = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(c.x - r + 4, c.y - r - 4, 2 * r, 2 * r)];
  [[NSColor colorWithCalibratedWhite:0.55 alpha:1] set];
  [sh fill];
  double a = 90;
  for (i = 0; i < n; i++) {
    double sweep = 360 * v[i] / total;
    if (sweep <= 0)
      continue;
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p moveToPoint:c];
    [p appendBezierPathWithArcWithCenter:c radius:r startAngle:a endAngle:a - sweep clockwise:YES];
    [p closePath];
    [seriesColor(i) set];
    [p fill];
    [[NSColor blackColor] set];
    [p setLineWidth:1];
    [p stroke];
    /* the share, outside the middle of the slice */
    double mid = (a - sweep / 2) * M_PI / 180;
    NSString *pct = [NSString stringWithFormat:@"%.0f%%", 100 * v[i] / total];
    text(pct, NSMakePoint(c.x + (r + 12) * cos(mid), c.y + (r + 12) * sin(mid) + 6), 0, small);
    a -= sweep;
  }
}

/* ---------------------------------------------------------- with axes */

- (void) drawAxesChartIn: (NSRect)area series: (NSArray *)sn points: (NSArray *)pn
                    type: (int)type label: (NSDictionary *)small
{
  NSUInteger ns = [sn count], np = [pn count], s, p;
  BOOL horizontal = type == FCChartHorizontalBars;
  BOOL scatter = type == FCChartScatter;
  BOOL stacked = type == FCChartStackedBars || type == FCChartAreas;
  BOOL bars = type == FCChartBars || type == FCChartHorizontalBars || type == FCChartStackedBars
              || type == FCChart3DBars;

  /* the range of the values */
  double lo = 0, hi = 0, xlo = 0, xhi = 0;
  BOOL any = NO, anyX = NO;
  for (p = 0; p < np; p++) {
    double pos = 0, neg = 0;
    for (s = (scatter && ns > 1) ? 1 : 0; s < ns; s++) {
      NSNumber *x = [chart valueOfSeries:s point:p];
      if (!x)
        continue;
      double d = [x doubleValue];
      if (stacked) {
        if (d >= 0) pos += d; else neg += d;
        d = d >= 0 ? pos : neg;
      }
      if (!any || d < lo) lo = d;
      if (!any || d > hi) hi = d;
      any = YES;
    }
    if (scatter && ns > 1) {
      NSNumber *x = [chart valueOfSeries:0 point:p];
      if (x) {
        double d = [x doubleValue];
        if (!anyX || d < xlo) xlo = d;
        if (!anyX || d > xhi) xhi = d;
        anyX = YES;
      }
    }
  }
  if (!any) {
    text(_(@"The cells of the graph hold no numbers"), NSMakePoint(NSMidX(area), NSMidY(area)), 0, small);
    return;
  }
  if (bars || type == FCChartAreas) {   /* bars and areas stand on 0 */
    lo = MIN(lo, 0);
    hi = MAX(hi, 0);
  }
  if (hi == lo) {
    hi += 1;
    lo -= (lo == 0 ? 0 : 1);
  }
  double step = niceStep(hi - lo, 5);
  lo = floor(lo / step) * step;
  hi = ceil(hi / step) * step;
  if (scatter && anyX) {
    if (xhi == xlo) { xhi += 1; xlo -= 1; }
    double xs = niceStep(xhi - xlo, 5);
    xlo = floor(xlo / xs) * xs;
    xhi = ceil(xhi / xs) * xs;
  }

  /* the plot: room for the value labels on the left (below, horizontal),
     the point names below (left, horizontal) */
  CGFloat valueW = 0, nameW = 0;
  double t;
  for (t = lo; t <= hi + step / 2; t += step)
    valueW = MAX(valueW, [[chart string:t] sizeWithAttributes:small].width);
  for (NSString *n in pn)
    nameW = MAX(nameW, [n sizeWithAttributes:small].width);
  CGFloat depth = type == FCChart3DBars ? 10 : 0;
  NSRect plot;
  if (horizontal) {
    CGFloat left = MIN(nameW, area.size.width * 0.3) + 10;
    plot = NSMakeRect(area.origin.x + left, area.origin.y + 22, area.size.width - left - valueW / 2 - 4,
                      area.size.height - 30);
  } else {
    CGFloat below = scatter ? 34 : 24;
    plot = NSMakeRect(area.origin.x + valueW + 10, area.origin.y + below, area.size.width - valueW - 14 - depth,
                      area.size.height - below - 10 - depth);
  }
  if (plot.size.width < 40 || plot.size.height < 40)
    return;

  /* the plot's ground, the grid and the value labels */
  [[NSColor whiteColor] set];
  NSRectFill(plot);
  NSColor *grid = [NSColor colorWithCalibratedWhite:0.78 alpha:1];
  double span = hi - lo;
#define VY(v) (plot.origin.y + ((v) - lo) / span * plot.size.height)
#define VX(v) (plot.origin.x + ((v) - lo) / span * plot.size.width)
  for (t = lo; t <= hi + step / 2; t += step) {
    [grid set];
    if (horizontal) {
      NSRectFill(NSMakeRect(VX(t), plot.origin.y, 1, plot.size.height));
      text([chart string:t], NSMakePoint(VX(t), plot.origin.y - 4), 0, small);
    } else {
      NSRectFill(NSMakeRect(plot.origin.x, VY(t), plot.size.width, 1));
      text([chart string:t], NSMakePoint(plot.origin.x - 6, VY(t) + 6), 1, small);
    }
  }
  frameRect(plot);
  /* the zero line */
  if (lo < 0 && hi > 0) {
    [[NSColor blackColor] set];
    if (horizontal)
      NSRectFill(NSMakeRect(VX(0), plot.origin.y, 1, plot.size.height));
    else
      NSRectFill(NSMakeRect(plot.origin.x, VY(0), plot.size.width, 1));
  }

  /* the point names (every k-th when they do not fit) */
  CGFloat slot = (horizontal ? plot.size.height : plot.size.width) / np;
  if (!scatter) {
    CGFloat need = horizontal ? 14 : nameW + 6;
    NSUInteger k = MAX(1, (NSUInteger)ceil(need / MAX(slot, 1)));
    for (p = 0; p < np; p += k) {
      NSString *n = [pn objectAtIndex:p];
      [NSGraphicsContext saveGraphicsState];
      if (horizontal) {
        CGFloat y = NSMaxY(plot) - (p + 0.5) * slot;
        NSRectClip(NSMakeRect(area.origin.x, y - 8, plot.origin.x - area.origin.x - 4, 16));
        text(n, NSMakePoint(plot.origin.x - 6, y + 7), 1, small);
      } else {
        CGFloat x = plot.origin.x + (p + 0.5) * slot;
        text(n, NSMakePoint(x, plot.origin.y - 4), 0, small);
      }
      [NSGraphicsContext restoreGraphicsState];
    }
  } else {
    double xs = niceStep(xhi - xlo, 5);
    for (t = xlo; t <= xhi + xs / 2; t += xs) {
      CGFloat x = plot.origin.x + (t - xlo) / (xhi - xlo) * plot.size.width;
      [grid set];
      NSRectFill(NSMakeRect(x, plot.origin.y, 1, plot.size.height));
      text([FCFormat string:[NSNumber numberWithDouble:t] format:nil], NSMakePoint(x, plot.origin.y - 4), 0, small);
    }
    /* what x is: the first series */
    if (ns > 1)
      text([NSString stringWithFormat:@"%@ →", [sn objectAtIndex:0]],
           NSMakePoint(NSMaxX(plot), plot.origin.y - 16), 1, attrs(10, YES, nil));
  }

  /* the data */
  if (bars) {
    BOOL each = type != FCChartStackedBars;
    CGFloat inner = slot * 0.75, bw = each ? inner / ns : inner;
    for (p = 0; p < np; p++) {
      double pos = 0, neg = 0;
      for (s = 0; s < ns; s++) {
        NSNumber *x = [chart valueOfSeries:s point:p];
        if (!x)
          continue;
        double d = [x doubleValue], from = 0, to = d;
        if (!each) {
          from = d >= 0 ? pos : neg;
          to = from + d;
          if (d >= 0) pos = to; else neg = to;
        }
        CGFloat off = (slot - inner) / 2 + (each ? s * bw : 0);
        NSRect r;
        if (horizontal) {
          CGFloat y = NSMaxY(plot) - p * slot - off - bw;
          r = NSMakeRect(VX(MIN(from, to)), y, fabs(VX(to) - VX(from)), bw);
        } else {
          CGFloat x = plot.origin.x + p * slot + off;
          r = NSMakeRect(x, VY(MIN(from, to)), bw, fabs(VY(to) - VY(from)));
        }
        NSColor *c = seriesColor(s);
        if (type == FCChart3DBars) {
          /* the top and the side, then the front */
          CGFloat dd = MIN(depth, bw * 0.6);
          NSBezierPath *top = [NSBezierPath bezierPath];
          [top moveToPoint:NSMakePoint(NSMinX(r), NSMaxY(r))];
          [top lineToPoint:NSMakePoint(NSMinX(r) + dd, NSMaxY(r) + dd)];
          [top lineToPoint:NSMakePoint(NSMaxX(r) + dd, NSMaxY(r) + dd)];
          [top lineToPoint:NSMakePoint(NSMaxX(r), NSMaxY(r))];
          [top closePath];
          [shade(c, 1.35) set];
          [top fill];
          NSBezierPath *side = [NSBezierPath bezierPath];
          [side moveToPoint:NSMakePoint(NSMaxX(r), NSMinY(r))];
          [side lineToPoint:NSMakePoint(NSMaxX(r) + dd, NSMinY(r) + dd)];
          [side lineToPoint:NSMakePoint(NSMaxX(r) + dd, NSMaxY(r) + dd)];
          [side lineToPoint:NSMakePoint(NSMaxX(r), NSMaxY(r))];
          [side closePath];
          [shade(c, 0.65) set];
          [side fill];
          [[NSColor blackColor] set];
          [top setLineWidth:1];
          [top stroke];
          [side setLineWidth:1];
          [side stroke];
        }
        [c set];
        NSRectFill(r);
        frameRect(r);
      }
    }
  } else if (type == FCChartLines || type == FCChartAreas) {
    double base[np];
    for (p = 0; p < np; p++)
      base[p] = 0;
    for (s = 0; s < ns; s++) {
      NSBezierPath *line = [NSBezierPath bezierPath];
      BOOL started = NO;
      double top[np];
      for (p = 0; p < np; p++) {
        NSNumber *x = [chart valueOfSeries:s point:p];
        double d = x ? [x doubleValue] : 0;
        top[p] = type == FCChartAreas ? base[p] + d : d;
        if (!x && type == FCChartLines) {
          started = NO;   /* a gap */
          continue;
        }
        NSPoint pt = NSMakePoint(plot.origin.x + (p + 0.5) * slot, VY(top[p]));
        if (!started)
          [line moveToPoint:pt];
        else
          [line lineToPoint:pt];
        started = YES;
      }
      if (type == FCChartAreas) {
        NSBezierPath *fill = [line copy];
        for (p = np; p-- > 0;)
          [fill lineToPoint:NSMakePoint(plot.origin.x + (p + 0.5) * slot, VY(base[p]))];
        [fill closePath];
        [seriesColor(s) set];
        [fill fill];
        [[NSColor blackColor] set];
        [fill setLineWidth:1];
        [fill stroke];
        for (p = 0; p < np; p++)
          base[p] = top[p];
      } else {
        [seriesColor(s) set];
        [line setLineWidth:2.5];
        [line stroke];
        /* a mark on each point */
        for (p = 0; p < np; p++) {
          NSNumber *x = [chart valueOfSeries:s point:p];
          if (!x)
            continue;
          NSRect m = NSMakeRect(plot.origin.x + (p + 0.5) * slot - 3.5, VY([x doubleValue]) - 3.5, 7, 7);
          [seriesColor(s) set];
          NSRectFill(m);
          frameRect(m);
        }
      }
    }
  } else if (scatter) {
    NSUInteger first = ns > 1 ? 1 : 0;
    for (s = first; s < ns; s++)
      for (p = 0; p < np; p++) {
        NSNumber *y = [chart valueOfSeries:s point:p];
        NSNumber *x = ns > 1 ? [chart valueOfSeries:0 point:p] : [NSNumber numberWithDouble:p + 1];
        if (!x || !y)
          continue;
        CGFloat px = ns > 1 ? plot.origin.x + ([x doubleValue] - xlo) / (xhi - xlo) * plot.size.width
                            : plot.origin.x + (p + 0.5) * slot;
        NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(px - 4, VY([y doubleValue]) - 4, 8, 8)];
        [seriesColor(s - first) set];
        [dot fill];
        [[NSColor blackColor] set];
        [dot stroke];
      }
  } else if (type == FCChartStock) {
    if (ns < 2) {
      text(_(@"High-Low-Close takes two or three series: high, low (and close)"),
           NSMakePoint(NSMidX(plot), NSMidY(plot)), 0, small);
    }
    for (p = 0; ns >= 2 && p < np; p++) {
      NSNumber *h = [chart valueOfSeries:0 point:p], *l = [chart valueOfSeries:1 point:p];
      NSNumber *c = ns > 2 ? [chart valueOfSeries:2 point:p] : nil;
      CGFloat x = plot.origin.x + (p + 0.5) * slot;
      [[NSColor blackColor] set];
      if (h && l)
        NSRectFill(NSMakeRect(x - 1, VY(MIN([h doubleValue], [l doubleValue])), 2,
                              fabs(VY([h doubleValue]) - VY([l doubleValue]))));
      if (c)
        NSRectFill(NSMakeRect(x, VY([c doubleValue]) - 1, MAX(4, slot * 0.25), 2));
    }
  }
#undef VY
#undef VX
}

/* ------------------------------------------------- text and shapes */

static double num(NSDictionary *d, NSString *k, double def)
{
  id v = [d objectForKey:k];
  return v ? [v doubleValue] : def;
}

static NSColor *colorOf(NSDictionary *s)
{
  NSArray *c = [[s objectForKey:@"color"] componentsSeparatedByString:@" "];
  if ([c count] == 3)
    return [NSColor colorWithCalibratedRed:[[c objectAtIndex:0] doubleValue]
                                     green:[[c objectAtIndex:1] doubleValue]
                                      blue:[[c objectAtIndex:2] doubleValue] alpha:1];
  return [NSColor blackColor];
}

/* the shape's two points in the view */
- (NSPoint) point: (int)k of: (NSDictionary *)s
{
  NSRect b = [self bounds];
  return NSMakePoint(b.origin.x + num(s, k == 1 ? @"x1" : @"x2", 0) * b.size.width,
                     b.origin.y + num(s, k == 1 ? @"y1" : @"y2", 0) * b.size.height);
}

- (void) setPoint: (int)k of: (NSMutableDictionary *)s to: (NSPoint)p
{
  NSRect b = [self bounds];
  double x = (p.x - b.origin.x) / b.size.width, y = (p.y - b.origin.y) / b.size.height;
  [s setObject:[NSNumber numberWithDouble:MAX(0, MIN(1, x))] forKey:k == 1 ? @"x1" : @"x2"];
  [s setObject:[NSNumber numberWithDouble:MAX(0, MIN(1, y))] forKey:k == 1 ? @"y1" : @"y2"];
}

- (NSDictionary *) textAttributes: (NSDictionary *)s
{
  return [NSDictionary dictionaryWithObjectsAndKeys:
                         [NSFont systemFontOfSize:num(s, @"size", 14)], NSFontAttributeName,
                       colorOf(s), NSForegroundColorAttributeName, nil];
}

/* the rectangle a shape takes (a text: its lines, the first point at the top left) */
- (NSRect) rectOf: (NSDictionary *)s
{
  NSPoint a = [self point:1 of:s];
  if ([[s objectForKey:@"kind"] isEqual:@"text"]) {
    NSString *t = [s objectForKey:@"text"];
    NSSize sz = [([t length] ? t : @" ") sizeWithAttributes:[self textAttributes:s]];
    return NSMakeRect(a.x, a.y - sz.height, MAX(sz.width, 8), sz.height);
  }
  NSPoint c = [self point:2 of:s];
  return NSMakeRect(MIN(a.x, c.x), MIN(a.y, c.y), fabs(c.x - a.x), fabs(c.y - a.y));
}

- (void) drawShape: (NSDictionary *)s
{
  NSString *k = [s objectForKey:@"kind"];
  NSColor *c = colorOf(s);
  CGFloat w = num(s, @"width", 2);
  if ([k isEqual:@"text"]) {
    if (s == editing)
      return;
    NSRect r = [self rectOf:s];
    [[s objectForKey:@"text"] drawAtPoint:r.origin withAttributes:[self textAttributes:s]];
    return;
  }
  NSPoint a = [self point:1 of:s], b = [self point:2 of:s];
  if ([k isEqual:@"line"] || [k isEqual:@"arrow"]) {
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p moveToPoint:a];
    [p lineToPoint:b];
    [p setLineWidth:w];
    [p setLineCapStyle:NSRoundLineCapStyle];
    [c set];
    [p stroke];
    if ([k isEqual:@"arrow"] && (a.x != b.x || a.y != b.y)) {
      double ang = atan2(b.y - a.y, b.x - a.x), len = 10 + 3 * w;
      NSBezierPath *h = [NSBezierPath bezierPath];
      [h moveToPoint:b];
      [h lineToPoint:NSMakePoint(b.x - len * cos(ang - 0.4), b.y - len * sin(ang - 0.4))];
      [h lineToPoint:NSMakePoint(b.x - len * cos(ang + 0.4), b.y - len * sin(ang + 0.4))];
      [h closePath];
      [h fill];
    }
    return;
  }
  NSRect r = [self rectOf:s];
  NSBezierPath *p = [k isEqual:@"oval"] ? [NSBezierPath bezierPathWithOvalInRect:r]
                                        : [NSBezierPath bezierPathWithRect:r];
  if ([[s objectForKey:@"filled"] boolValue]) {
    [[NSColor whiteColor] set];
    [p fill];
  }
  [p setLineWidth:w];
  [c set];
  [p stroke];
}

- (void) drawShapes
{
  for (NSDictionary *s in [chart shapes])
    [self drawShape:s];
  if (selected && [NSGraphicsContext currentContextDrawingToScreen]) {
    /* the handles: the two points (a text: its frame) */
    [[NSColor blackColor] set];
    if ([[selected objectForKey:@"kind"] isEqual:@"text"]) {
      NSFrameRectWithWidth(NSInsetRect([self rectOf:selected], -3, -3), 1);
    } else {
      int k;
      for (k = 1; k <= 2; k++) {
        NSPoint p = [self point:k of:selected];
        NSRectFill(NSMakeRect(p.x - 3, p.y - 3, 6, 6));
      }
    }
  }
}

static double distToSegment(NSPoint p, NSPoint a, NSPoint b)
{
  double dx = b.x - a.x, dy = b.y - a.y, l = dx * dx + dy * dy;
  double t = l > 0 ? ((p.x - a.x) * dx + (p.y - a.y) * dy) / l : 0;
  t = MAX(0, MIN(1, t));
  return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy));
}

/* the shape at a point (the top one) */
- (NSMutableDictionary *) shapeAt: (NSPoint)p
{
  for (NSMutableDictionary *s in [[chart shapes] reverseObjectEnumerator]) {
    NSString *k = [s objectForKey:@"kind"];
    if ([k isEqual:@"line"] || [k isEqual:@"arrow"]) {
      if (distToSegment(p, [self point:1 of:s], [self point:2 of:s]) <= 5)
        return s;
    } else if ([k isEqual:@"text"] || [[s objectForKey:@"filled"] boolValue]) {
      if (NSPointInRect(p, NSInsetRect([self rectOf:s], -3, -3)))
        return s;
    } else {
      /* an empty rectangle or oval: near its outline or inside */
      if (NSPointInRect(p, NSInsetRect([self rectOf:s], -4, -4)))
        return s;
    }
  }
  return nil;
}

- (void) mouseDown: (NSEvent *)e
{
  NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
  [self endEditing];
  [[self window] makeFirstResponder:self];
  dragMode = 0;
  int tool = [chart tool];
  if (tool == FCToolSelect) {
    /* a handle of the selected shape, a shape, or nothing */
    if (selected && ![[selected objectForKey:@"kind"] isEqual:@"text"]) {
      int k;
      for (k = 1; k <= 2; k++) {
        NSPoint h = [self point:k of:selected];
        if (fabs(p.x - h.x) <= 5 && fabs(p.y - h.y) <= 5) {
          dragMode = k + 1;
          before = [selected copy];
          dragFrom = p;
          return;
        }
      }
    }
    selected = [self shapeAt:p];
    if (selected && [e clickCount] == 2 && [[selected objectForKey:@"kind"] isEqual:@"text"]) {
      [self editText:selected];
      return;
    }
    if (selected) {
      dragMode = 1;
      before = [selected copy];
      dragFrom = p;
    }
    [self setNeedsDisplay:YES];
    return;
  }
  NSString *kinds[] = {@"", @"text", @"line", @"arrow", @"rect", @"oval"};
  NSMutableDictionary *s = [NSMutableDictionary dictionaryWithObject:kinds[tool] forKey:@"kind"];
  [self setPoint:1 of:s to:p];
  [self setPoint:2 of:s to:p];
  if (tool == FCToolText)
    [s setObject:@"" forKey:@"text"];
  [[chart shapes] addObject:s];
  selected = s;
  if (tool == FCToolText) {
    [chart setTool:FCToolSelect];
    [self editText:s];
    return;
  }
  dragMode = 4;
  dragFrom = p;
  [self setNeedsDisplay:YES];
}

- (void) mouseDragged: (NSEvent *)e
{
  if (!selected || dragMode == 0)
    return;
  NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
  if (dragMode == 1) {
    /* move: both points by the same distance */
    NSRect b = [self bounds];
    double dx = (p.x - dragFrom.x) / b.size.width, dy = (p.y - dragFrom.y) / b.size.height;
    for (NSString *k in @[@"x1", @"x2"])
      [selected setObject:[NSNumber numberWithDouble:num(before, k, 0) + dx] forKey:k];
    for (NSString *k in @[@"y1", @"y2"])
      [selected setObject:[NSNumber numberWithDouble:num(before, k, 0) + dy] forKey:k];
  } else {
    [self setPoint:dragMode == 2 ? 1 : 2 of:selected to:p];
  }
  [self setNeedsDisplay:YES];
}

- (void) mouseUp: (NSEvent *)e
{
  if (dragMode == 4 && selected) {
    /* a click without a drag: a shape of a usual size */
    NSPoint a = [self point:1 of:selected], b = [self point:2 of:selected];
    if (fabs(b.x - a.x) < 4 && fabs(b.y - a.y) < 4)
      [self setPoint:2 of:selected to:NSMakePoint(a.x + 90, a.y - ([[selected objectForKey:@"kind"] hasPrefix:@"l"]
                                                                   || [[selected objectForKey:@"kind"] isEqual:@"arrow"] ? 0 : 50))];
    [chart setTool:FCToolSelect];
  }
  if (dragMode && selected && (dragMode == 4 || ![before isEqual:selected]))
    [chart shapesChanged];
  dragMode = 0;
  before = nil;
  [self setNeedsDisplay:YES];
}

/* ------------------------------------------------------- writing text */

- (void) editText: (NSMutableDictionary *)s
{
  selected = s;
  editing = s;
  NSRect r = [self rectOf:s];
  r.size.width = MAX(r.size.width + 40, 160);
  r.size.height = MAX(r.size.height, num(s, @"size", 14) + 8);
  editor = [[NSTextField alloc] initWithFrame:NSInsetRect(r, -3, -3)];
  [editor setFont:[NSFont systemFontOfSize:num(s, @"size", 14)]];
  [editor setStringValue:[s objectForKey:@"text"] ? [s objectForKey:@"text"] : @""];
  [editor setDelegate:(id)self];
  [self addSubview:editor];
  [[self window] makeFirstResponder:editor];
  [self setNeedsDisplay:YES];
}

- (void) endEditing
{
  if (!editor)
    return;
  NSTextField *ed = editor;
  NSMutableDictionary *s = editing;
  editor = nil;
  editing = nil;
  NSString *t = [ed stringValue];
  [ed removeFromSuperview];
  if ([[t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0) {
    [[chart shapes] removeObjectIdenticalTo:s];   /* an empty text goes */
    if (selected == s)
      selected = nil;
  } else {
    [s setObject:t forKey:@"text"];
  }
  [chart shapesChanged];
  [[self window] makeFirstResponder:self];
}

- (void) controlTextDidEndEditing: (NSNotification *)n
{
  [self endEditing];
}

/* --------------------------------------------------- keys, Format menu */

- (void) keyDown: (NSEvent *)e
{
  NSString *c = [e characters];
  unichar k = [c length] ? [c characterAtIndex:0] : 0;
  if (selected && (k == NSDeleteCharacter || k == NSBackspaceCharacter || k == NSDeleteFunctionKey)) {
    [self deleteSelection:nil];
    return;
  }
  if (selected && (k == NSCarriageReturnCharacter || k == NSEnterCharacter)
      && [[selected objectForKey:@"kind"] isEqual:@"text"]) {
    [self editText:selected];
    return;
  }
  if (k == 0x1b) {   /* Esc: back to the pointer */
    [chart setTool:FCToolSelect];
    selected = nil;
    [self setNeedsDisplay:YES];
    return;
  }
  [super keyDown:e];
}

- (void) deleteSelection: (id)sender
{
  if (!selected)
    return;
  [[chart shapes] removeObjectIdenticalTo:selected];
  selected = nil;
  [chart shapesChanged];
}

/* Larger, Smaller: the size of a text, the width of a line */
- (void) resize: (double)f
{
  if (!selected)
    return;
  if ([[selected objectForKey:@"kind"] isEqual:@"text"]) {
    double s = MAX(8, MIN(96, round(num(selected, @"size", 14) * f)));
    [selected setObject:[NSNumber numberWithDouble:s] forKey:@"size"];
  } else {
    double w = num(selected, @"width", 2) + (f > 1 ? 1 : -1);
    [selected setObject:[NSNumber numberWithDouble:MAX(1, MIN(12, w))] forKey:@"width"];
  }
  [chart shapesChanged];
}

- (void) biggerShape: (id)sender { [self resize:1.25]; }
- (void) smallerShape: (id)sender { [self resize:0.8]; }

- (void) fillShape: (id)sender
{
  if (!selected)
    return;
  [selected setObject:[NSNumber numberWithBool:![[selected objectForKey:@"filled"] boolValue]] forKey:@"filled"];
  [chart shapesChanged];
}

/* the colour panel: the selected shape's colour */
- (void) changeColor: (id)sender
{
  if (!selected)
    return;
  NSColor *c = [[sender color] colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
  if (!c)
    return;
  [selected setObject:[NSString stringWithFormat:@"%.3f %.3f %.3f", [c redComponent], [c greenComponent],
                                [c blueComponent]] forKey:@"color"];
  [chart shapesChanged];
}

/* ------------------------------------------------------ print, copy */

- (void) printDocument: (id)sender
{
  NSPrintOperation *op = [NSPrintOperation printOperationWithView:self];
  [op runOperation];
}

- (void) print: (id)sender
{
  [self printDocument:sender];
}

- (NSData *) picture
{
  [self endEditing];
  selected = nil;
  [self display];
  [self lockFocus];
  NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithFocusedViewRect:[self bounds]];
  [self unlockFocus];
  return [rep TIFFRepresentation];
}

/* Copy: the graph as a picture (TIFF) */
- (void) copy: (id)sender
{
  NSData *tiff = [self picture];
  if (!tiff) {
    NSBeep();
    return;
  }
  NSPasteboard *pb = [NSPasteboard generalPasteboard];
  [pb declareTypes:[NSArray arrayWithObject:NSTIFFPboardType] owner:nil];
  [pb setData:tiff forType:NSTIFFPboardType];
}

- (BOOL) validateMenuItem: (NSMenuItem *)m
{
  SEL a = [m action];
  if (a == @selector(cut:) || a == @selector(paste:) || a == @selector(selectAll:))
    return NO;
  if (a == @selector(deleteSelection:) || a == @selector(biggerShape:) || a == @selector(smallerShape:))
    return selected != nil;
  if (a == @selector(fillShape:)) {
    NSString *k = [selected objectForKey:@"kind"];
    [m setState:[[selected objectForKey:@"filled"] boolValue] ? NSOnState : NSOffState];
    return [k isEqual:@"rect"] || [k isEqual:@"oval"];
  }
  return YES;
}
@end
