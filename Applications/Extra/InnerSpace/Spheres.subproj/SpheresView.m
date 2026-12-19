/*
  Spheres - an InnerSpace module (NEXTSPACE-J)
  Shaded spheres pile up on the screen, lit from the upper left; the screen
  is cleared now and then.  Written after the idea of the BackSpace module
  of the same name; no code of it is used.
*/

#import <AppKit/AppKit.h>
#include "../ISFlush.h"
#include <stdlib.h>
#include <time.h>

#define PER_PICTURE 250

@interface SpheresView : NSView
{
  int count;
}
@end

@implementation SpheresView

- (BOOL) useBufferedWindow { return YES; }
- (BOOL) flushesItself { return YES; }
- (NSTimeInterval) animationDelayTime { return 1.0 / 8.0; }

static float rnd(void) { return (float)((double)random() / RAND_MAX); }

- (id) initWithFrame: (NSRect)r
{
  if ((self = [super initWithFrame:r])) srandom((unsigned)time(NULL));
  return self;
}

- (void) willEnterScreenSaverMode { count = 0; }

- (void) drawRect: (NSRect)r
{
  [[NSColor blackColor] set];
  NSRectFill(r);
  count = 0;
}

- (void) oneStep
{
  NSRect b = [self bounds];
  if (count++ >= PER_PICTURE) {
    [[NSColor blackColor] set];
    NSRectFill(b);
    count = 1;
    ISFlushRect(self, b);
  }
  float r = NSHeight(b) * (0.02 + rnd() * rnd() * 0.12);
  NSRect s = NSMakeRect(NSMinX(b) + rnd() * NSWidth(b) - r, NSMinY(b) + rnd() * NSHeight(b) - r,
                        2 * r, 2 * r);
  float h = rnd();
  NSColor *light = [NSColor colorWithCalibratedHue:h saturation:0.15 brightness:1 alpha:1];
  NSColor *body = [NSColor colorWithCalibratedHue:h saturation:0.8 brightness:0.85 alpha:1];
  NSColor *dark = [NSColor colorWithCalibratedHue:h saturation:0.9 brightness:0.12 alpha:1];
  NSGradient *g = [[NSGradient alloc] initWithColorsAndLocations:
                     light, 0.0, body, 0.45, dark, 1.0, nil];
  /* lit from the upper left: the light spot off the centre */
  NSPoint c = NSMakePoint(NSMidX(s), NSMidY(s));
  NSPoint spot = NSMakePoint(c.x - r * 0.4, c.y + r * 0.4);
  [NSGraphicsContext saveGraphicsState];
  [[NSBezierPath bezierPathWithOvalInRect:s] addClip];
  [g drawFromCenter:spot radius:0 toCenter:c radius:r options:NSGradientDrawsAfterEndingLocation];
  [NSGraphicsContext restoreGraphicsState];
  ISFlushRect(self, s);
}
@end
