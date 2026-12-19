/*
  MLToolButton.m
  Mail: the large buttons of the mailbox window. The pictures are
  Images/Mail*.tiff, made from NeXTSpirit (Galgot) by
  Icons/make-mail-icons.py.
*/

#import "MLToolButton.h"

@implementation MLToolButton

+ (void) drawIcon: (MLIcon)icon inRect: (NSRect)r enabled: (BOOL)enabled
{
  static NSString *names[] = {
    @"MailDelete", @"MailNext", @"MailPrevious", @"MailCompose", @"MailReply",
    @"MailReplyAll", @"MailForward", @"MailMailboxes", @"MailGetMail", @"MailFind",
    @"MailDeliver", @"MailAttach"
  };
  if (icon < 0 || icon >= (MLIcon)(sizeof(names) / sizeof(names[0]))) return;
  NSImage *image = [NSImage imageNamed:names[icon]];
  [image drawInRect:r fromRect:NSZeroRect operation:NSCompositeSourceOver
           fraction:enabled ? 1.0 : 0.35];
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

- (void) setBusy: (BOOL)busy
{
  if (busy == _busy) return;
  _busy = busy;
  [_timer invalidate];
  _timer = nil;
  _phase = 0;
  if (busy) {
    _timer = [NSTimer scheduledTimerWithTimeInterval:0.12 target:self selector:@selector(tick:)
                                            userInfo:nil repeats:YES];
  }
  [self setNeedsDisplay:YES];
}

- (void) tick: (NSTimer *)t
{
  if ([self window] == nil) { [self setBusy:NO]; return; }
  _phase = (_phase + 1) % 8;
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
  if (_busy) {
    // down and back up again, as mail coming in
    static const CGFloat drop[] = {0, 1, 2, 3, 4, 3, 2, 1};
    iconRect.origin.y -= drop[_phase];
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSMakeRect(2, textHeight + 2, NSWidth(b) - 4, NSHeight(b) - textHeight - 4));
    [MLToolButton drawIcon:_icon inRect:iconRect enabled:enabled];
    [NSGraphicsContext restoreGraphicsState];
  } else {
    [MLToolButton drawIcon:_icon inRect:iconRect enabled:enabled];
  }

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
