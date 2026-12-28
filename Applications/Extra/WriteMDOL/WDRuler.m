/*
  WDRuler.m
  WriteMDOL: the ruler.  See WDRuler.h.
*/

#import "WDRuler.h"
#import "WDDocument.h"
#import "WDText.h"

static const CGFloat CM = 72 / 2.54;
enum { NOTHING, FIRST, LEFT, RIGHT, TAB };

@implementation WDRuler
{
  CGFloat first, left, right;      /* right: from the right side of the text */
  NSMutableArray *tabs;            /* NSNumber */
  int drag;
  NSUInteger dragged;
}

- (BOOL) isFlipped { return YES; }
- (BOOL) isOpaque { return YES; }
- (BOOL) acceptsFirstMouse: (NSEvent *)e { return YES; }

+ (NSArray *) tabsOf: (NSParagraphStyle *)p
{
  NSArray *t = [p tabStops], *u = [[NSParagraphStyle defaultParagraphStyle] tabStops];
  NSMutableArray *a = [NSMutableArray array];
  BOOL same = [t count] == [u count];
  for (NSUInteger i = 0; i < [t count]; i++) {
    CGFloat x = [t[i] location];
    if (same && fabs(x - [u[i] location]) > 0.6) same = NO;
    [a addObject:@(x)];
  }
  return same ? @[] : a;
}

- (void) take
{
  NSParagraphStyle *p = [_document here][NSParagraphStyleAttributeName];
  first = [p firstLineHeadIndent];
  left = [p headIndent];
  CGFloat t = [p tailIndent], x, w, z;
  [_document ruler:self origin:&x width:&w zoom:&z];
  right = t > 0 ? MAX(0, w - t) : -t;
  tabs = [[WDRuler tabsOf:p] mutableCopy];
}

static void triangle(CGFloat x, CGFloat y, CGFloat h)
{
  NSBezierPath *b = [NSBezierPath bezierPath];
  [b moveToPoint:NSMakePoint(x - 5, y)];
  [b lineToPoint:NSMakePoint(x + 5, y)];
  [b lineToPoint:NSMakePoint(x, y + h)];
  [b closePath];
  [b fill];
}

- (void) drawRect: (NSRect)r
{
  CGFloat x0, w, z, W = [self bounds].size.width;
  if (drag == NOTHING) [self take];
  [[NSColor controlBackgroundColor] set];
  NSRectFill(r);
  if (![_document ruler:self origin:&x0 width:&w zoom:&z]) return;
  [[NSColor whiteColor] set];
  NSRectFill(NSMakeRect(x0, 2, w * z, 15));
  [[NSColor blackColor] set];
  NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize:9]};
  CGFloat step = CM * z;
  for (int mm = -200; ; mm += z < 0.7 ? 10 : 5) {
    CGFloat x = rint(x0 + mm * step / 10);
    if (x > W) break;
    if (x < 0) continue;
    BOOL in = mm >= 0 && x <= x0 + w * z;
    [(in ? [NSColor blackColor] : [NSColor darkGrayColor]) set];
    NSRectFill(NSMakeRect(x, mm % 10 ? 13 : 9, 1, mm % 10 ? 4 : 8));
    if (in && mm % 10 == 0 && mm) [[NSString stringWithFormat:@"%d", mm / 10] drawAtPoint:NSMakePoint(x + 2, 1) withAttributes:a];
  }
  [[NSColor darkGrayColor] set];
  NSRectFill(NSMakeRect(0, 17, W, 1));
  NSRectFill(NSMakeRect(0, WDRulerHeight - 1, W, 1));
  [[NSColor blackColor] set];
  triangle(x0 + first * z, 19, 7);
  triangle(x0 + left * z, 34, -7);
  triangle(x0 + (w - right) * z, 34, -10);
  for (NSUInteger i = 0; i < [tabs count]; i++) {
    CGFloat x = rint(x0 + [tabs[i] doubleValue] * z);
    if (drag == TAB && i == dragged) [[NSColor whiteColor] set]; else [[NSColor blackColor] set];
    NSRectFill(NSMakeRect(x, 20, 2, 11));
    NSRectFill(NSMakeRect(x, 29, 9, 2));
    [[NSColor blackColor] set];
  }
}

- (void) tell
{
  NSString *s = nil;
  CGFloat v = 0;
  if (drag == FIRST) { s = @"First line: %.1f cm"; v = first; }
  if (drag == LEFT) { s = @"Left margin: %.1f cm"; v = left; }
  if (drag == RIGHT) { s = @"Right margin: %.1f cm"; v = right; }
  if (drag == TAB) {
    if (dragged >= [tabs count]) { [_document say:_(@"The tab goes away")]; return; }
    s = @"Tab: %.1f cm";
    v = [tabs[dragged] doubleValue];
  }
  if (s) [_document say:[NSString stringWithFormat:_(s), v / CM]];
}

- (void) mouseDown: (NSEvent *)e
{
  CGFloat x0, w, z;
  if (![_document ruler:self origin:&x0 width:&w zoom:&z]) return;
  [self take];
  NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
  CGFloat u = (p.x - x0) / z, near = 7 / z, d0 = left - first;
  drag = NOTHING;
  if (p.y >= 18) {
    if (fabs(u - first) < near && p.y < 27) drag = FIRST;
    else if (fabs(u - left) < near && p.y >= 26) drag = LEFT;
    else if (fabs(u - (w - right)) < near) drag = RIGHT;
    for (NSUInteger i = 0; drag == NOTHING && i < [tabs count]; i++)
      if (u > [tabs[i] doubleValue] - 4 / z && u < [tabs[i] doubleValue] + 11 / z) { drag = TAB; dragged = i; }
  }
  BOOL new = NO;
  if (drag == NOTHING) {
    if (u < 0 || u > w) return;
    drag = TAB;
    dragged = [tabs count];
    [tabs addObject:@(rint(u / CM * 10) * CM / 10)];
    new = YES;
  }
  CGFloat grab = new ? 0 : drag == FIRST ? u - first : drag == LEFT ? u - left : drag == RIGHT ? u - (w - right) : u - [tabs[dragged] doubleValue];
  NSNumber *held = drag == TAB ? tabs[dragged] : nil;
  BOOL moved = new;
  [self tell];
  [self setNeedsDisplay:YES];
  while ((e = [[self window] nextEventMatchingMask:NSLeftMouseDraggedMask | NSLeftMouseUpMask])) {
    if ([e type] == NSLeftMouseUp) break;
    p = [self convertPoint:[e locationInWindow] fromView:nil];
    /* by millimetres; with Alternate as fine as it goes */
    u = (p.x - x0) / z - grab;
    if (!([e modifierFlags] & NSAlternateKeyMask)) u = rint(u / CM * 10) * CM / 10;
    u = MAX(0, MIN(w, u));
    moved = YES;
    if (drag == FIRST) first = MIN(u, w - right - 20);
    else if (drag == LEFT) {
      /* the first line goes along */
      left = MIN(u, w - right - 20);
      first = MAX(0, left - d0);
    } else if (drag == RIGHT) right = w - MAX(u, MAX(left, first) + 20);
    else {
      BOOL away = p.y < -20 || p.y > WDRulerHeight + 20;
      if (away && dragged < [tabs count]) { [tabs removeObjectAtIndex:dragged]; dragged = NSNotFound; }
      else if (!away) {
        if (dragged == NSNotFound) { dragged = [tabs count]; [tabs addObject:held]; }
        tabs[dragged] = @(u);
      }
    }
    [self tell];
    [self setNeedsDisplay:YES];
    [self displayIfNeeded];
  }
  if (moved) {
    CGFloat f = first, l = left, t = right;
    NSArray *ts = [tabs sortedArrayUsingSelector:@selector(compare:)];
    int what = drag;
    [_document rulers:^(NSMutableParagraphStyle *q, NSFont *font) {
      if (what == FIRST || what == LEFT) { [q setFirstLineHeadIndent:f]; [q setHeadIndent:l]; }
      if (what == RIGHT) [q setTailIndent:-t];
      if (what == TAB) {
        NSMutableArray *a = [NSMutableArray array];
        CGFloat last = -1;
        for (NSNumber *n in ts) {
          if ([n doubleValue] - last < 1) continue;
          last = [n doubleValue];
          [a addObject:[[NSTextTab alloc] initWithType:NSLeftTabStopType location:last]];
        }
        [q setTabStops:[a count] ? a : [[NSParagraphStyle defaultParagraphStyle] tabStops]];
      }
    } name:what == TAB ? @"Tab" : @"Margin"];
  }
  drag = NOTHING;
  [_document say:nil];
  [self setNeedsDisplay:YES];
}
@end
