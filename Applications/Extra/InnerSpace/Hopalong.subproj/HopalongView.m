/*
  Hopalong - an InnerSpace module (NEXTSPACE-J)
  Barry Martin's "hopalong" orbits: x' = y - sign(x) sqrt|bx - c|, y' = a - x,
  thousands of points a frame in changing colours; new numbers every half
  minute.  Written after the idea of the BackSpace "MartinView"; no code of
  it is used.
*/

#import <AppKit/AppKit.h>
#include <math.h>
#include <stdlib.h>
#include <time.h>

#define POINTS 1500        /* a frame */
#define BATCH 300          /* points of one colour */
#define FRAMES 900         /* frames of one picture */

@interface HopalongView : NSView
{
  double a, b, c, x, y, scale;
  float hue;
  unsigned long frame;
  BOOL clear;
}
@end

@implementation HopalongView

- (BOOL) useBufferedWindow { return YES; }
- (NSTimeInterval) animationDelayTime { return 1.0 / 20.0; }

static double rnd(void) { return (double)random() / RAND_MAX; }

- (void) newPicture
{
  a = (rnd() - 0.5) * 200;
  b = (rnd() - 0.5) * 2;
  c = (rnd() - 0.5) * 200;
  x = y = 0;
  /* the size: from the first points */
  double m = 1, px = 0, py = 0;
  for (int i = 0; i < 4000; i++) {
    double nx = py - (px < 0 ? -1 : 1) * sqrt(fabs(b * px - c));
    py = a - px; px = nx;
    if (i > 100) m = MAX(m, MAX(fabs(px), fabs(py)));
  }
  NSRect r = [self bounds];
  scale = MIN(NSWidth(r), NSHeight(r)) * 0.47 / m;
  hue = rnd();
  frame = 0;
  clear = YES;
}

- (id) initWithFrame: (NSRect)r
{
  if ((self = [super initWithFrame:r])) { srandom((unsigned)time(NULL)); [self newPicture]; }
  return self;
}

- (void) willEnterScreenSaverMode { [self newPicture]; }

- (void) drawRect: (NSRect)r
{
  [[NSColor blackColor] set];
  NSRectFill(r);
}

- (void) oneStep
{
  NSRect bounds = [self bounds];
  NSRect rects[BATCH];
  double cx = NSMidX(bounds), cy = NSMidY(bounds);
  float d = 1.0;

  if (clear || frame >= FRAMES) {
    if (frame >= FRAMES) [self newPicture];
    [[NSColor blackColor] set];
    NSRectFill(bounds);
    clear = NO;
  }
  frame++;
  for (int n = 0; n < POINTS / BATCH; n++) {
    for (int i = 0; i < BATCH; i++) {
      double nx = y - (x < 0 ? -1 : 1) * sqrt(fabs(b * x - c));
      y = a - x; x = nx;
      rects[i] = NSMakeRect(cx + x * scale, cy + y * scale, d, d);
    }
    hue += 0.0004;
    if (hue > 1) hue -= 1;
    [[NSColor colorWithCalibratedHue:hue saturation:0.75 brightness:1 alpha:1] set];
    NSRectFillList(rects, BATCH);
  }
}
@end
