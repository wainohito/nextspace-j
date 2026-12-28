/* TempView: reads the sensors and draws them.  What does not change is not
   drawn again: of a row whose number has changed, only the bar and the
   numbers, directly and with one flush for all rows. */
#import "TempView.h"

#undef _
#define _(s) NSLocalizedString(s, nil)

#define ROW 18.0
#define TITLE 22.0
#define NAME_W 176.0
#define NUM_W 48.0
#define SLOW_TICKS 5          /* the slow sensors: every 5th time */
#define BAR_MIN 20
#define BAR_MAX 100

@implementation TempView

- (id) initWithFrame: (NSRect)f
{
  if ((self = [super initWithFrame: f]) != nil) {
    NSMutableParagraphStyle *right = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    NSArray *langs = [NSUserDefaults userLanguages];

    [right setAlignment: NSRightTextAlignment];
    japanese = [langs count] > 0 && [[langs objectAtIndex: 0] isEqualToString: @"Japanese"];
    nameAttr = @{NSFontAttributeName: [NSFont systemFontOfSize: 12],
                 NSForegroundColorAttributeName: [NSColor controlTextColor]};
    titleAttr = @{NSFontAttributeName: [NSFont boldSystemFontOfSize: 12],
                  NSForegroundColorAttributeName: [NSColor controlTextColor]};
    numberAttr = @{NSFontAttributeName: [NSFont boldSystemFontOfSize: 12],
                   NSForegroundColorAttributeName: [NSColor controlTextColor],
                   NSParagraphStyleAttributeName: right};
    maxAttr = @{NSFontAttributeName: [NSFont systemFontOfSize: 11],
                NSForegroundColorAttributeName: [NSColor darkGrayColor],
                NSParagraphStyleAttributeName: right};
    [self scan];
  }
  return self;
}

- (void) dealloc
{
  sensors_free(sensors, count);
  free(shown);
  free(maximum);
  free(top);
}

- (BOOL) isFlipped { return YES; }
- (BOOL) isOpaque { return YES; }

- (void) scan
{
  CGFloat y = 4;
  int group = -1;

  sensors_free(sensors, count);
  free(shown);
  free(maximum);
  free(top);
  count = sensors_scan(&sensors);
  shown = calloc(count + 1, sizeof(*shown));
  maximum = calloc(count + 1, sizeof(*maximum));
  top = calloc(count + 1, sizeof(*top));
  for (int g = 0; g < NSENSORGROUPS; g++)
    header[g] = -1;
  for (int i = 0; i < count; i++) {
    if (sensors[i].group != group) {
      group = sensors[i].group;
      if (i > 0)
        y += 6;
      header[group] = y;
      y += TITLE;
    }
    top[i] = y;
    y += ROW;
    shown[i] = maximum[i] = TEMP_NONE;
  }
  if (count == 0)
    y += TITLE;
  [self setFrameSize: NSMakeSize([self frame].size.width, y + 4)];
  [self setNeedsDisplay: YES];
}

/* ---- reading ---- */

/* the bar and the numbers of a row */
- (NSRect) valueRect: (int)i
{
  return NSMakeRect(NAME_W, top[i], [self bounds].size.width - NAME_W, ROW);
}

- (void) update: (BOOL)all
{
  BOOL changed = NO;

  all = all || ticks % SLOW_TICKS == 0;
  ticks++;
  for (int i = 0; i < count; i++) {
    int t;

    if (sensors[i].slow && !all)
      continue;
    t = sensor_read(&sensors[i], shown[i]);
    if (t == TEMP_GONE) {        /* its driver was loaded again */
      if (changed)
        [[self window] enableFlushWindow];
      [self scan];
      ticks = 0;                 /* all of them next time */
      return;
    }
    if (t == shown[i])
      continue;
    shown[i] = t;
    if (t > maximum[i])
      maximum[i] = t;
    if (!changed) {
      changed = YES;
      [[self window] disableFlushWindow];
    }
    [self displayRect: [self valueRect: i]];
  }
  if (changed) {
    [[self window] enableFlushWindow];
    [[self window] flushWindow];
  }
}

- (void) resetMaximum
{
  for (int i = 0; i < count; i++)
    maximum[i] = shown[i];
  [self setNeedsDisplay: YES];
}

/* ---- drawing ---- */

- (void) drawValue: (int)i
{
  const Sensor *s = &sensors[i];
  int t = shown[i];
  CGFloat w = [self bounds].size.width, y = top[i];
  NSRect bar = NSMakeRect(NAME_W, y + 4, w - NAME_W - 2 * NUM_W - 12, ROW - 8);
  NSRect number = NSMakeRect(w - 2 * NUM_W - 8, y + 1, NUM_W, ROW - 2);

  if (bar.size.width > 10) {
    [[NSColor darkGrayColor] set];
    NSRectFill(bar);
    bar = NSInsetRect(bar, 1, 1);
    [[NSColor whiteColor] set];
    NSRectFill(bar);
    if (t != TEMP_NONE) {
      double part = (double)(t - BAR_MIN) / (BAR_MAX - BAR_MIN);

      bar.size.width *= MAX(0.0, MIN(1.0, part));
      if (t >= s->hot)
        [[NSColor colorWithCalibratedRed: 0.80 green: 0.16 blue: 0.12 alpha: 1] set];
      else if (t >= s->warm)
        [[NSColor colorWithCalibratedRed: 0.90 green: 0.66 blue: 0.10 alpha: 1] set];
      else
        [[NSColor colorWithCalibratedRed: 0.25 green: 0.45 blue: 0.70 alpha: 1] set];
      NSRectFill(bar);
    }
  }
  [(t == TEMP_NONE ? @"--" : [NSString stringWithFormat: @"%d℃", t])
      drawInRect: number withAttributes: numberAttr];
  if (maximum[i] != TEMP_NONE) {
    number.origin.x += NUM_W;
    [[NSString stringWithFormat: @"%d℃", maximum[i]] drawInRect: number withAttributes: maxAttr];
  }
}

- (void) drawRect: (NSRect)r
{
  NSString *titles[NSENSORGROUPS] = {_(@"Processor"), _(@"Board and disk"), _(@"Case"), _(@"Other")};
  CGFloat w = [self bounds].size.width;
  BOOL first = YES;

  [[NSColor controlBackgroundColor] set];
  NSRectFill(r);
  if (count == 0) {
    [_(@"No temperature sensors found.") drawAtPoint: NSMakePoint(8, 6) withAttributes: nameAttr];
    return;
  }
  for (int g = 0; g < NSENSORGROUPS; g++) {
    if (header[g] < 0)
      continue;
    if (header[g] < NSMaxY(r) && header[g] + TITLE > NSMinY(r)) {
      [titles[g] drawAtPoint: NSMakePoint(8, header[g] + 2) withAttributes: titleAttr];
      if (first)
        [_(@"Max.") drawInRect: NSMakeRect(w - NUM_W - 8, header[g] + 3, NUM_W, ROW)
                withAttributes: maxAttr];
      [[NSColor darkGrayColor] set];
      NSRectFill(NSMakeRect(8, header[g] + TITLE - 3, w - 16, 1));
    }
    first = NO;
  }
  for (int i = 0; i < count; i++) {
    if (top[i] >= NSMaxY(r) || top[i] + ROW <= NSMinY(r))
      continue;
    if (NSMinX(r) < NAME_W)
      [[NSString stringWithUTF8String: japanese ? sensors[i].ja : sensors[i].en]
          drawInRect: NSMakeRect(16, top[i] + 1, NAME_W - 20, ROW - 2) withAttributes: nameAttr];
    [self drawValue: i];
  }
}

@end
