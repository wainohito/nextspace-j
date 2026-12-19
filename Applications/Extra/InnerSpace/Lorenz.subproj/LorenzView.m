/*
  Lorenz - an InnerSpace module (NEXTSPACE-J)
  Three trails on the Lorenz attractor, slowly fading, seen from a turning
  point of view.  Written for NEXTSPACE-J after the idea of the BackSpace
  module of the same name; no code of it is used.
*/

#import <AppKit/AppKit.h>
#include <math.h>
#include <stdlib.h>
#include <time.h>

#define TRAILS 3
#define STEPS 12            /* integration steps per frame (each a segment) */

@interface LorenzView : NSView
{
  double x[TRAILS], y[TRAILS], z[TRAILS];
  NSPoint last[TRAILS];
  BOOL started[TRAILS];
  float hue[TRAILS];
  double angle;             /* view around the z axis */
  unsigned long frame;
}
@end

@implementation LorenzView

- (BOOL) useBufferedWindow { return YES; }
- (NSTimeInterval) animationDelayTime { return 1.0 / 30.0; }

- (void) reset
{
  srandom((unsigned)time(NULL));
  for (int i = 0; i < TRAILS; i++) {
    x[i] = (random() % 200) / 10.0 - 10;
    y[i] = (random() % 200) / 10.0 - 10;
    z[i] = 20 + (random() % 100) / 10.0;
    started[i] = NO;
    hue[i] = (random() % 1000) / 1000.0;
  }
  angle = (random() % 628) / 100.0;
  frame = 0;
}

- (id) initWithFrame: (NSRect)r
{
  if ((self = [super initWithFrame:r])) [self reset];
  return self;
}

- (void) willEnterScreenSaverMode { [self reset]; }

- (void) drawRect: (NSRect)r
{
  [[NSColor blackColor] set];
  NSRectFill(r);
  for (int i = 0; i < TRAILS; i++) started[i] = NO;
}

/* the screen point of a point of the attractor */
- (NSPoint) project: (double)px : (double)py : (double)pz
{
  NSRect b = [self bounds];
  double s = MIN(NSWidth(b), NSHeight(b)) / 60.0;
  double u = px * cos(angle) - py * sin(angle);
  return NSMakePoint(NSMidX(b) + u * s, NSMinY(b) + NSHeight(b) * 0.08 + pz * s * 0.95);
}

- (void) oneStep
{
  const double sigma = 10, rho = 28, beta = 8.0 / 3.0, dt = 0.006;
  NSRect b = [self bounds];

  frame++;
  /* the old trails fade away */
  if (frame % 3 == 0) {
    [[NSColor colorWithCalibratedWhite:0 alpha:0.06] set];
    NSRectFillUsingOperation(b, NSCompositeSourceOver);
  }
  angle += 0.0015;

  for (int i = 0; i < TRAILS; i++) {
    NSBezierPath *p = [NSBezierPath bezierPath];
    [p setLineWidth:1.5];
    [p setLineCapStyle:NSRoundLineCapStyle];
    NSPoint q = started[i] ? last[i] : [self project:x[i] :y[i] :z[i]];
    [p moveToPoint:q];
    for (int k = 0; k < STEPS; k++) {
      double dx = sigma * (y[i] - x[i]);
      double dy = x[i] * (rho - z[i]) - y[i];
      double dz = x[i] * y[i] - beta * z[i];
      x[i] += dx * dt; y[i] += dy * dt; z[i] += dz * dt;
      q = [self project:x[i] :y[i] :z[i]];
      [p lineToPoint:q];
    }
    hue[i] += 0.0007;
    if (hue[i] > 1) hue[i] -= 1;
    [[NSColor colorWithCalibratedHue:hue[i] saturation:0.8 brightness:1 alpha:1] set];
    [p stroke];
    last[i] = q;
    started[i] = YES;
  }
}
@end
