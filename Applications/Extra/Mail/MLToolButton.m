/*
  MLToolButton.m
  Mail: the large buttons of the mailbox window. The pictures are drawn
  on a grid of 32 x 32 (y up) scaled to the button, in the way of NeXT's
  icons: light from the top left, gradients, a dark outline, a shadow to
  the bottom right.
*/

#import "MLToolButton.h"

static NSRect gridRect;   // where the 32 x 32 grid is drawn

static NSPoint P(CGFloat x, CGFloat y)
{
  return NSMakePoint(NSMinX(gridRect) + x * NSWidth(gridRect) / 32.0,
                     NSMinY(gridRect) + y * NSHeight(gridRect) / 32.0);
}

static CGFloat U(CGFloat v)
{
  return v * NSWidth(gridRect) / 32.0;
}

static NSColor *gray(CGFloat w)
{
  return [NSColor colorWithCalibratedWhite:w alpha:1.0];
}

static NSColor *rgb(CGFloat r, CGFloat g, CGFloat b)
{
  return [NSColor colorWithCalibratedRed:r green:g blue:b alpha:1.0];
}

static NSColor *outline(void)
{
  return gray(0.08);
}

// a closed path through points (x0, y0, x1, y1, ...; n points)
static NSBezierPath *polygon(int n, const CGFloat *xy)
{
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p moveToPoint:P(xy[0], xy[1])];
  for (int i = 1; i < n; i++) [p lineToPoint:P(xy[2 * i], xy[2 * i + 1])];
  [p closePath];
  return p;
}

static NSBezierPath *rect(CGFloat x, CGFloat y, CGFloat w, CGFloat h)
{
  CGFloat r[] = {x, y, x + w, y, x + w, y + h, x, y + h};
  return polygon(4, r);
}

// the shadow of a shape (to the bottom right)
static void shadow(NSBezierPath *p)
{
  NSBezierPath *s = [p copy];
  NSAffineTransform *t = [NSAffineTransform transform];
  [t translateXBy:U(1.3) yBy:-U(1.3)];
  [s transformUsingAffineTransform:t];
  [[NSColor colorWithCalibratedWhite:0.0 alpha:0.35] set];
  [s fill];
}

// filled with a gradient from `from' to `to' at angle (90: bottom to top),
// outlined
static void shade(NSBezierPath *p, NSColor *from, NSColor *to, CGFloat angle, CGFloat lineWidth)
{
  NSGradient *g = [[NSGradient alloc] initWithStartingColor:from endingColor:to];
  [g drawInBezierPath:p angle:angle];
  if (lineWidth > 0) {
    [outline() set];
    [p setLineWidth:MAX(1.0, U(lineWidth))];
    [p setLineJoinStyle:NSRoundLineJoinStyle];
    [p stroke];
  }
}

static void line(CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1, CGFloat width, NSColor *c)
{
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p moveToPoint:P(x0, y0)];
  [p lineToPoint:P(x1, y1)];
  [p setLineWidth:MAX(0.8, U(width))];
  [p setLineCapStyle:NSRoundLineCapStyle];
  [c set];
  [p stroke];
}

// a path stroked as a tube: dark edge, body, light streak
static void tube(NSBezierPath *p, CGFloat width, NSColor *body, NSColor *light)
{
  [p setLineCapStyle:NSRoundLineCapStyle];
  [p setLineJoinStyle:NSRoundLineJoinStyle];
  [p setLineWidth:MAX(1.5, U(width + 1.4))];
  [outline() set];
  [p stroke];
  [p setLineWidth:MAX(1.0, U(width))];
  [body set];
  [p stroke];
  NSBezierPath *h = [p copy];
  NSAffineTransform *t = [NSAffineTransform transform];
  [t translateXBy:-U(width * 0.18) yBy:U(width * 0.18)];
  [h transformUsingAffineTransform:t];
  [h setLineWidth:MAX(0.6, U(width * 0.28))];
  [light set];
  [h stroke];
}

// an envelope in the grid rectangle x, y, w, h
static void envelope(CGFloat x, CGFloat y, CGFloat w, CGFloat h)
{
  NSBezierPath *body = rect(x, y, w, h);
  shadow(body);
  shade(body, gray(0.80), gray(1.0), 90, 0);
  // the back flaps (folds from the bottom corners)
  NSBezierPath *fold = [NSBezierPath bezierPath];
  [fold moveToPoint:P(x, y)];
  [fold lineToPoint:P(x + w * 0.42, y + h * 0.48)];
  [fold moveToPoint:P(x + w, y)];
  [fold lineToPoint:P(x + w * 0.58, y + h * 0.48)];
  [fold setLineWidth:MAX(0.6, U(0.6))];
  [gray(0.55) set];
  [fold stroke];
  // the top flap, a little darker, with a light edge
  CGFloat f[] = {x, y + h, x + w / 2, y + h * 0.40, x + w, y + h};
  NSBezierPath *flap = polygon(3, f);
  shade(flap, gray(0.74), gray(0.93), 90, 0);
  line(x + U(0) + 0.6, y + h - 0.6, x + w / 2, y + h * 0.40 + 0.7, 0.5, gray(1.0));
  [outline() set];
  [flap setLineWidth:MAX(0.8, U(0.8))];
  [flap stroke];
  [body setLineWidth:MAX(1.0, U(1.1))];
  [body stroke];
}

// a filled arrow: tail at (x0, y0), head at (x1, y1)
static void arrow(CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1, CGFloat width)
{
  CGFloat dx = x1 - x0, dy = y1 - y0, len = sqrt(dx * dx + dy * dy);
  CGFloat ux = dx / len, uy = dy / len, nx = -uy, ny = ux;
  CGFloat head = width * 2.0, hw = width * 1.7, sw = width / 2;
  CGFloat bx = x1 - ux * head, by = y1 - uy * head;
  CGFloat pts[] = {
    x0 + nx * sw, y0 + ny * sw, bx + nx * sw, by + ny * sw, bx + nx * hw, by + ny * hw,
    x1, y1,
    bx - nx * hw, by - ny * hw, bx - nx * sw, by - ny * sw, x0 - nx * sw, y0 - ny * sw
  };
  NSBezierPath *p = polygon(7, pts);
  shadow(p);
  shade(p, gray(0.05), gray(0.55), dy != 0 ? 0 : 90, 0.9);
}

// a bent arrow (reply, forward): from below, up and over to the side
static void bentArrow(CGFloat y, BOOL left, CGFloat offset)
{
  CGFloat s = left ? -1 : 1, c = 16 + offset * s;
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p moveToPoint:P(c - s * 8, y - 7)];
  [p curveToPoint:P(c + s * 1, y + 1)
    controlPoint1:P(c - s * 8, y + 1)
    controlPoint2:P(c - s * 4, y + 1)];
  tube(p, 2.6, gray(0.25), gray(0.70));
  CGFloat hx = c + s * 1;
  CGFloat h[] = {hx, y + 5.5, hx + s * 6.5, y + 1, hx, y - 3.5};
  NSBezierPath *hp = polygon(3, h);
  shade(hp, gray(0.10), gray(0.50), 90, 0.9);
}

// a drawer front with a handle and a label
static void drawer(CGFloat x, CGFloat y, CGFloat w, CGFloat h)
{
  NSBezierPath *d = rect(x, y, w, h);
  shade(d, rgb(0.55, 0.52, 0.47), rgb(0.80, 0.77, 0.71), 90, 0.8);
  line(x + 0.6, y + h - 0.6, x + w - 0.6, y + h - 0.6, 0.6, gray(0.95));
  line(x + 0.6, y + 0.6, x + 0.6, y + h - 0.6, 0.6, gray(0.95));
  NSBezierPath *label = rect(x + w / 2 - 5, y + h * 0.55, 10, h * 0.3);
  shade(label, gray(0.88), gray(1.0), 90, 0.5);
  NSBezierPath *handle = rect(x + w / 2 - 3.5, y + h * 0.18, 7, h * 0.22);
  shade(handle, gray(0.30), gray(0.85), 90, 0.5);
}

@implementation MLToolButton

+ (void) drawEnvelopeInRect: (NSRect)r
{
  NSRect saved = gridRect;
  gridRect = r;
  envelope(1, 6, 30, 20);
  gridRect = saved;
}

+ (void) drawIcon: (MLIcon)icon inRect: (NSRect)r enabled: (BOOL)enabled
{
  gridRect = r;
  [NSGraphicsContext saveGraphicsState];

  switch (icon) {
  case MLIconDelete: {
    // a metal waste basket: a cylinder, light from the left
    CGFloat body[] = {8.5, 2, 23.5, 2, 26, 25, 6, 25};
    NSBezierPath *b = polygon(4, body);
    shadow(b);
    shade(b, gray(0.92), gray(0.38), 0, 1.0);
    for (int i = 0; i < 5; i++) {
      CGFloat t = 0.2 + i * 0.15;
      line(8.5 + 15 * t, 3, 6 + 20 * t, 24, 0.7, gray(0.25));
      line(8.5 + 15 * t + 0.7, 3, 6 + 20 * t + 0.7, 24, 0.5, gray(0.95));
    }
    NSBezierPath *rim = [NSBezierPath bezierPathWithOvalInRect:
                           NSMakeRect(P(5, 22.5).x, P(5, 22.5).y, U(22), U(6))];
    shade(rim, gray(0.55), gray(0.98), 0, 1.0);
    NSBezierPath *hole = [NSBezierPath bezierPathWithOvalInRect:
                            NSMakeRect(P(7, 23.6).x, P(7, 23.6).y, U(18), U(3.8))];
    shade(hole, gray(0.05), gray(0.35), 90, 0);
    break;
  }
  case MLIconNext:
    envelope(4, 17, 24, 13);
    arrow(16, 16.5, 16, 2, 4.2);
    break;
  case MLIconPrevious:
    envelope(4, 2, 24, 13);
    arrow(16, 15.5, 16, 30, 4.2);
    break;
  case MLIconCompose: {
    // a sheet with writing and a yellow pencil
    CGFloat page[] = {5, 2, 23, 2, 23, 25, 18, 30, 5, 30};
    NSBezierPath *pg = polygon(5, page);
    shadow(pg);
    shade(pg, gray(0.82), gray(1.0), 90, 1.0);
    CGFloat corner[] = {18, 30, 18, 25, 23, 25};
    shade(polygon(3, corner), gray(0.65), gray(0.95), 45, 0.8);
    for (int i = 0; i < 5; i++) line(8, 22 - i * 4, 16 + (i % 2) * 3, 22 - i * 4, 0.9, gray(0.35));
    // the pencil, from its point (bottom left) up to the eraser
    NSAffineTransform *t = [NSAffineTransform transform];
    [t translateXBy:P(15, 5).x yBy:P(15, 5).y];
    [t rotateByDegrees:50];
    [t concat];
    NSRect saved = gridRect;
    gridRect = NSMakeRect(0, 0, NSWidth(saved), NSHeight(saved));
    CGFloat wood[] = {0, 0, 4, -1.6, 4, 1.6};
    shade(polygon(3, wood), rgb(0.80, 0.62, 0.40), rgb(0.95, 0.82, 0.62), 90, 0.6);
    CGFloat lead[] = {0, 0, 1.4, -0.56, 1.4, 0.56};
    [gray(0.15) set];
    [polygon(3, lead) fill];
    shade(rect(4, -1.6, 15, 3.2), rgb(0.80, 0.55, 0.05), rgb(1.0, 0.90, 0.35), 90, 0.6);
    line(4.3, 0, 18.7, 0, 0.35, rgb(0.70, 0.45, 0.02));
    shade(rect(19, -1.6, 2.6, 3.2), gray(0.45), gray(0.95), 90, 0.6);
    shade(rect(21.6, -1.6, 2.6, 3.2), rgb(0.80, 0.40, 0.45), rgb(1.0, 0.70, 0.72), 90, 0.6);
    gridRect = saved;
    break;
  }
  case MLIconReply:
    envelope(6, 2, 24, 15);
    bentArrow(24, YES, 0);
    break;
  case MLIconReplyAll:
    envelope(6, 2, 24, 15);
    bentArrow(25, YES, -3);
    bentArrow(25, YES, 5);
    break;
  case MLIconForward:
    envelope(2, 2, 24, 15);
    bentArrow(24, NO, 0);
    break;
  case MLIconMailboxes: {
    // a cabinet of drawers
    NSBezierPath *cab = rect(4, 1.5, 24, 29);
    shadow(cab);
    shade(cab, rgb(0.35, 0.33, 0.30), rgb(0.60, 0.57, 0.52), 0, 1.0);
    for (int i = 0; i < 3; i++) drawer(5.5, 3 + i * 9, 21, 8);
    break;
  }
  case MLIconGetMail: {
    // a letter going down into a tray
    CGFloat tray[] = {1.5, 1.5, 30.5, 1.5, 30.5, 10, 25, 10, 23, 6.5, 9, 6.5, 7, 10, 1.5, 10};
    NSBezierPath *tp = polygon(8, tray);
    shadow(tp);
    shade(tp, gray(0.45), gray(0.85), 90, 1.0);
    line(2.3, 9.3, 6.7, 9.3, 0.6, gray(0.98));
    envelope(7, 17, 18, 12);
    arrow(16, 17, 16, 7.5, 3.2);
    break;
  }
  case MLIconFind: {
    // a magnifying glass: a metal ring, glass, a black handle
    NSBezierPath *handle = [NSBezierPath bezierPath];
    [handle moveToPoint:P(18.5, 12.5)];
    [handle lineToPoint:P(28, 3)];
    tube(handle, 4.2, gray(0.15), gray(0.55));
    NSRect ring = NSMakeRect(P(2.5, 10).x, P(2.5, 10).y, U(19), U(19));
    NSBezierPath *rp = [NSBezierPath bezierPathWithOvalInRect:ring];
    shadow(rp);
    shade(rp, gray(0.35), gray(0.95), 45, 1.0);
    NSBezierPath *glass = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(ring, U(2.6), U(2.6))];
    shade(glass, rgb(0.55, 0.68, 0.80), rgb(0.88, 0.94, 1.0), 45, 0.8);
    NSBezierPath *gleam = [NSBezierPath bezierPath];
    [gleam appendBezierPathWithArcWithCenter:P(12, 19.5) radius:U(5.2) startAngle:110 endAngle:170];
    [gleam setLineWidth:MAX(1.0, U(1.3))];
    [gleam setLineCapStyle:NSRoundLineCapStyle];
    [gray(1.0) set];
    [gleam stroke];
    break;
  }
  case MLIconDeliver: {
    envelope(9, 7, 21, 15);
    NSBezierPath *stamp = rect(24.5, 17, 3.6, 3.6);
    shade(stamp, rgb(0.75, 0.15, 0.12), rgb(0.95, 0.45, 0.35), 90, 0.5);
    line(1, 19, 6.5, 19, 1.4, gray(0.15));
    line(3, 14.5, 6.5, 14.5, 1.4, gray(0.15));
    line(0.5, 10, 6.5, 10, 1.4, gray(0.15));
    break;
  }
  case MLIconAttach: {
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p moveToPoint:P(20, 9)];
    [p lineToPoint:P(20, 25)];
    [p curveToPoint:P(12, 25) controlPoint1:P(20, 30.5) controlPoint2:P(12, 30.5)];
    [p lineToPoint:P(12, 6)];
    [p curveToPoint:P(24, 6) controlPoint1:P(12, -0.5) controlPoint2:P(24, -0.5)];
    [p lineToPoint:P(24, 24)];
    tube(p, 1.9, gray(0.62), gray(0.98));
    break;
  }
  }

  if (!enabled) {
    // faded into the button
    [[NSColor colorWithCalibratedWhite:0.667 alpha:0.6] set];
    NSRectFillUsingOperation(NSInsetRect(r, -U(2), -U(2)), NSCompositeSourceOver);
  }
  [NSGraphicsContext restoreGraphicsState];
}

- (instancetype) initWithFrame: (NSRect)frame icon: (MLIcon)icon title: (NSString *)title
{
  self = [super initWithFrame:frame];
  if (self) {
    _icon = icon;
    _title = [title copy];
    _enabled = YES;
  }
  return self;
}

// no cell: the target, the action and the state are kept here
- (void) setTarget: (id)t { _target = t; }
- (id) target { return _target; }
- (void) setAction: (SEL)a { _action = a; }
- (SEL) action { return _action; }
- (void) setEnabled: (BOOL)e
{
  if (e != _enabled) {
    _enabled = e;
    [self setNeedsDisplay:YES];
  }
}
- (BOOL) isEnabled { return _enabled; }

- (BOOL) acceptsFirstMouse: (NSEvent *)e
{
  return YES;
}

- (void) setBadge: (NSInteger)n
{
  _badge = n;
  [self setNeedsDisplay:YES];
}

- (void) drawRect: (NSRect)dirty
{
  NSRect b = [self bounds];
  BOOL enabled = [self isEnabled];

  // the bezel of NeXT's buttons: light from the top left
  [[NSColor colorWithCalibratedWhite:_pressed ? 1.0 : 0.667 alpha:1.0] set];
  NSRectFill(b);
  [[NSColor whiteColor] set];
  NSRectFill(NSMakeRect(0, NSMaxY(b) - 1, NSWidth(b), 1));
  NSRectFill(NSMakeRect(0, 0, 1, NSHeight(b)));
  [[NSColor blackColor] set];
  NSRectFill(NSMakeRect(0, 0, NSWidth(b), 1));
  NSRectFill(NSMakeRect(NSMaxX(b) - 1, 0, 1, NSHeight(b)));
  [[NSColor colorWithCalibratedWhite:0.333 alpha:1.0] set];
  NSRectFill(NSMakeRect(1, 1, NSWidth(b) - 2, 1));
  NSRectFill(NSMakeRect(NSMaxX(b) - 2, 1, 1, NSHeight(b) - 2));

  NSFont *font = [NSFont systemFontOfSize:10];
  CGFloat textHeight = [font defaultLineHeightForFont];
  CGFloat side = MIN(NSWidth(b) - 12, NSHeight(b) - textHeight - 8);
  NSRect iconRect = NSMakeRect(floor((NSWidth(b) - side) / 2), textHeight + 4, side, side);
  [MLToolButton drawIcon:_icon inRect:iconRect enabled:enabled];

  if (_badge > 0) {
    NSString *s = _badge > 99 ? @"99+" : [NSString stringWithFormat:@"%ld", (long)_badge];
    NSDictionary *a = @{NSFontAttributeName: [NSFont boldSystemFontOfSize:9],
                        NSForegroundColorAttributeName: [NSColor whiteColor]};
    NSSize sz = [s sizeWithAttributes:a];
    CGFloat d = MAX(sz.width + 6, sz.height + 2);
    NSRect r = NSMakeRect(NSMaxX(b) - d - 3, NSMaxY(b) - sz.height - 5, d, sz.height + 2);
    [[NSColor colorWithCalibratedRed:0.80 green:0.10 blue:0.10 alpha:1.0] set];
    [[NSBezierPath bezierPathWithOvalInRect:r] fill];
    [s drawAtPoint:NSMakePoint(NSMidX(r) - sz.width / 2, NSMinY(r) + 1) withAttributes:a];
  }

  // a long name in a smaller font
  for (CGFloat size = 10; size > 7; size -= 0.5) {
    font = [NSFont systemFontOfSize:size];
    if ([_title sizeWithAttributes:@{NSFontAttributeName: font}].width <= NSWidth(b) - 4) break;
  }
  NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
  [ps setAlignment:NSCenterTextAlignment];
  NSDictionary *attrs = @{NSFontAttributeName: font, NSParagraphStyleAttributeName: ps,
                          NSForegroundColorAttributeName: enabled ? [NSColor blackColor]
                                                                  : [NSColor darkGrayColor]};
  [_title drawInRect:NSMakeRect(2, 3, NSWidth(b) - 4, textHeight) withAttributes:attrs];
}

- (void) mouseDown: (NSEvent *)e
{
  if (![self isEnabled]) return;
  _pressed = YES;
  [self setNeedsDisplay:YES];
  for (;;) {
    NSEvent *ev = [[self window] nextEventMatchingMask:NSLeftMouseUpMask | NSLeftMouseDraggedMask];
    NSPoint p = [self convertPoint:[ev locationInWindow] fromView:nil];
    BOOL inside = NSPointInRect(p, [self bounds]);
    if (inside != _pressed) {
      _pressed = inside;
      [self setNeedsDisplay:YES];
    }
    if ([ev type] == NSLeftMouseUp) break;
  }
  if (_pressed) {
    _pressed = NO;
    [self setNeedsDisplay:YES];
    [self sendAction:[self action] to:[self target]];
  }
}

@end
