/*
  MLToolButton.m
  Mail: the large buttons of the mailbox window. The pictures are drawn
  on a grid of 32 x 32 (y up) scaled to the button.
*/

#import "MLToolButton.h"

static NSRect gridRect;   // where the 32 x 32 grid is drawn
static BOOL gridEnabled;

static NSPoint P(CGFloat x, CGFloat y)
{
  return NSMakePoint(NSMinX(gridRect) + x * NSWidth(gridRect) / 32.0,
                     NSMinY(gridRect) + y * NSHeight(gridRect) / 32.0);
}

static CGFloat U(CGFloat v)
{
  return v * NSWidth(gridRect) / 32.0;
}

static NSColor *ink(void)
{
  return gridEnabled ? [NSColor colorWithCalibratedWhite:0.10 alpha:1.0]
                     : [NSColor colorWithCalibratedWhite:0.45 alpha:1.0];
}

static NSColor *paper(void)
{
  return gridEnabled ? [NSColor whiteColor] : [NSColor colorWithCalibratedWhite:0.85 alpha:1.0];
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

static void fillStroke(NSBezierPath *p, NSColor *fill)
{
  if (fill) {
    [fill set];
    [p fill];
  }
  [ink() set];
  [p setLineWidth:MAX(1.0, U(1.2))];
  [p setLineJoinStyle:NSRoundLineJoinStyle];
  [p stroke];
}

static void line(CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1, CGFloat width)
{
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p moveToPoint:P(x0, y0)];
  [p lineToPoint:P(x1, y1)];
  [p setLineWidth:MAX(1.0, U(width))];
  [p setLineCapStyle:NSRoundLineCapStyle];
  [ink() set];
  [p stroke];
}

// an envelope in the grid rectangle x, y, w, h
static void envelope(CGFloat x, CGFloat y, CGFloat w, CGFloat h)
{
  CGFloat r[] = {x, y, x + w, y, x + w, y + h, x, y + h};
  fillStroke(polygon(4, r), paper());
  NSBezierPath *flap = [NSBezierPath bezierPath];
  [flap moveToPoint:P(x, y + h)];
  [flap lineToPoint:P(x + w / 2, y + h * 0.42)];
  [flap lineToPoint:P(x + w, y + h)];
  [flap setLineWidth:MAX(1.0, U(1.0))];
  [ink() set];
  [flap stroke];
}

// a filled arrow: tail at (x0, y0), head at (x1, y1)
static void arrow(CGFloat x0, CGFloat y0, CGFloat x1, CGFloat y1, CGFloat width)
{
  CGFloat dx = x1 - x0, dy = y1 - y0, len = sqrt(dx * dx + dy * dy);
  CGFloat ux = dx / len, uy = dy / len, nx = -uy, ny = ux;
  CGFloat head = width * 2.2, hw = width * 1.6, sw = width / 2;
  CGFloat bx = x1 - ux * head, by = y1 - uy * head;
  CGFloat pts[] = {
    x0 + nx * sw, y0 + ny * sw,
    bx + nx * sw, by + ny * sw,
    bx + nx * hw, by + ny * hw,
    x1, y1,
    bx - nx * hw, by - ny * hw,
    bx - nx * sw, by - ny * sw,
    x0 - nx * sw, y0 - ny * sw
  };
  NSBezierPath *p = polygon(7, pts);
  [ink() set];
  [p fill];
}

// a bent arrow (reply): from the right, along the top, down to the left
static void bentArrow(CGFloat y, BOOL left, CGFloat offset)
{
  CGFloat s = left ? -1 : 1, c = 16;
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p moveToPoint:P(c - s * 9 + offset * s, y - 6)];
  [p curveToPoint:P(c + s * 1 + offset * s, y + 1)
    controlPoint1:P(c - s * 9 + offset * s, y + 1)
    controlPoint2:P(c - s * 4 + offset * s, y + 1)];
  [p setLineWidth:MAX(1.5, U(2.6))];
  [p setLineCapStyle:NSRoundLineCapStyle];
  [ink() set];
  [p stroke];
  CGFloat hx = c + s * 1 + offset * s;
  CGFloat h[] = {hx, y + 5.5, hx + s * 6, y + 1, hx, y - 3.5};
  [polygon(3, h) fill];
}

@implementation MLToolButton

+ (void) drawEnvelopeInRect: (NSRect)r
{
  NSRect saved = gridRect;
  BOOL savedEnabled = gridEnabled;
  gridRect = r;
  gridEnabled = YES;
  envelope(1, 6, 30, 20);
  gridRect = saved;
  gridEnabled = savedEnabled;
}

+ (void) drawIcon: (MLIcon)icon inRect: (NSRect)rect enabled: (BOOL)enabled
{
  gridRect = rect;
  gridEnabled = enabled;

  switch (icon) {
  case MLIconDelete: {
    // a waste basket
    CGFloat body[] = {9, 3, 23, 3, 25, 23, 7, 23};
    fillStroke(polygon(4, body), paper());
    line(12.5, 6, 12, 20, 1.0);
    line(16, 6, 16, 20, 1.0);
    line(19.5, 6, 20, 20, 1.0);
    CGFloat lid[] = {5, 23, 27, 23, 27, 26, 5, 26};
    fillStroke(polygon(4, lid), paper());
    CGFloat handle[] = {12, 26, 20, 26, 20, 29, 12, 29};
    fillStroke(polygon(4, handle), nil);
    break;
  }
  case MLIconNext:
    envelope(4, 17, 24, 13);
    arrow(16, 16, 16, 2, 4);
    break;
  case MLIconPrevious:
    envelope(4, 2, 24, 13);
    arrow(16, 16, 16, 30, 4);
    break;
  case MLIconCompose: {
    // a page and a pencil
    CGFloat page[] = {6, 2, 22, 2, 22, 29, 6, 29};
    fillStroke(polygon(4, page), paper());
    for (int i = 0; i < 5; i++) line(9, 24 - i * 4, 19, 24 - i * 4, 0.8);
    CGFloat pencil[] = {14, 6, 27, 22, 30, 19.5, 17, 3.5};
    fillStroke(polygon(4, pencil), [NSColor colorWithCalibratedRed:0.95 green:0.80 blue:0.30 alpha:1.0]);
    CGFloat tip[] = {14, 6, 17, 3.5, 13, 2};
    fillStroke(polygon(3, tip), paper());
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
  case MLIconMailboxes:
    for (int i = 0; i < 3; i++) {
      CGFloat y = 2 + i * 9.5;
      CGFloat tray[] = {4, y, 28, y, 28, y + 8, 4, y + 8};
      fillStroke(polygon(4, tray), [NSColor colorWithCalibratedWhite:gridEnabled ? 0.78 : 0.88 alpha:1.0]);
      CGFloat slot[] = {12, y + 3, 20, y + 3, 20, y + 5, 12, y + 5};
      fillStroke(polygon(4, slot), paper());
    }
    break;
  case MLIconGetMail: {
    // a letter going down into a tray
    CGFloat tray[] = {2, 2, 30, 2, 30, 9, 25, 9, 23, 6, 9, 6, 7, 9, 2, 9};
    fillStroke(polygon(8, tray), [NSColor colorWithCalibratedWhite:gridEnabled ? 0.78 : 0.88 alpha:1.0]);
    envelope(7, 16, 18, 12);
    arrow(16, 16.5, 16, 7.5, 3);
    break;
  }
  case MLIconFind: {
    NSBezierPath *c = [NSBezierPath bezierPathWithOvalInRect:
                         NSMakeRect(P(4, 11).x, P(4, 11).y, U(16), U(16))];
    fillStroke(c, paper());
    line(17.5, 13, 28, 3, 3.6);
    break;
  }
  case MLIconDeliver:
    envelope(8, 7, 22, 16);
    line(1, 19, 6, 19, 1.4);
    line(3, 15, 6, 15, 1.4);
    line(0.5, 11, 6, 11, 1.4);
    break;
  case MLIconAttach: {
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p moveToPoint:P(20, 9)];
    [p lineToPoint:P(20, 25)];
    [p curveToPoint:P(12, 25) controlPoint1:P(20, 30) controlPoint2:P(12, 30)];
    [p lineToPoint:P(12, 6)];
    [p curveToPoint:P(24, 6) controlPoint1:P(12, 0) controlPoint2:P(24, 0)];
    [p lineToPoint:P(24, 24)];
    [p setLineWidth:MAX(1.0, U(1.8))];
    [p setLineCapStyle:NSRoundLineCapStyle];
    [ink() set];
    [p stroke];
    break;
  }
  }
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
