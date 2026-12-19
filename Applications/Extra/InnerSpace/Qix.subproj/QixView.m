/*
  Qix - an InnerSpace module (NEXTSPACE-J)
  Two lines whose ends bounce off the edges of the screen, leaving a trail
  of the last positions in changing colours.  Written after the idea of the
  BackSpace module of the same name; no code of it is used.
*/

#import <AppKit/AppKit.h>
#include "../ISFlush.h"
#include <math.h>
#include <stdlib.h>
#include <time.h>

#define QIXES 2
#define TRAIL 40

typedef struct { NSPoint p[2], v[2]; NSPoint old[TRAIL][2]; int head, count; float hue; } Qix;

@interface QixView : NSView
{
  Qix q[QIXES];
}
@end

@implementation QixView

- (BOOL) useBufferedWindow { return YES; }
- (BOOL) flushesItself { return YES; }
- (NSTimeInterval) animationDelayTime { return 1.0 / 30.0; }

static float rnd(void) { return (float)((double)random() / RAND_MAX); }

- (void) reset
{
  NSRect b = [self bounds];
  srandom((unsigned)time(NULL));
  for (int k = 0; k < QIXES; k++) {
    for (int e = 0; e < 2; e++) {
      q[k].p[e] = NSMakePoint(NSMinX(b) + rnd() * NSWidth(b), NSMinY(b) + rnd() * NSHeight(b));
      float s = NSHeight(b) / 160.0;
      q[k].v[e] = NSMakePoint((rnd() * 2 + 1) * s * (rnd() < 0.5 ? -1 : 1),
                              (rnd() * 2 + 1) * s * (rnd() < 0.5 ? -1 : 1));
    }
    q[k].head = q[k].count = 0;
    q[k].hue = rnd();
  }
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
  for (int k = 0; k < QIXES; k++) q[k].count = 0;
}

static void line(NSPoint a, NSPoint b, float w)
{
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p setLineWidth:w];
  [p moveToPoint:a];
  [p lineToPoint:b];
  [p stroke];
}

- (void) oneStep
{
  NSRect b = [self bounds];
  NSRect dirty[QIXES * 2];
  int nd = 0;

  for (int k = 0; k < QIXES; k++) {
    Qix *x = &q[k];
    /* the oldest line goes */
    if (x->count == TRAIL) {
      int t = x->head;
      [[NSColor blackColor] set];
      line(x->old[t][0], x->old[t][1], 3.5);
      dirty[nd++] = ISBoundsOfPoints(x->old[t], 2);
      x->count--;
    }
    for (int e = 0; e < 2; e++) {
      x->p[e].x += x->v[e].x;
      x->p[e].y += x->v[e].y;
      if (x->p[e].x < NSMinX(b) || x->p[e].x > NSMaxX(b)) {
        x->v[e].x = -x->v[e].x;
        x->p[e].x = MAX(NSMinX(b), MIN(NSMaxX(b), x->p[e].x));
      }
      if (x->p[e].y < NSMinY(b) || x->p[e].y > NSMaxY(b)) {
        x->v[e].y = -x->v[e].y;
        x->p[e].y = MAX(NSMinY(b), MIN(NSMaxY(b), x->p[e].y));
      }
    }
    x->hue += 0.002;
    if (x->hue > 1) x->hue -= 1;
    [[NSColor colorWithCalibratedHue:x->hue saturation:0.9 brightness:1 alpha:1] set];
    line(x->p[0], x->p[1], 1.5);
    dirty[nd++] = ISBoundsOfPoints(x->p, 2);
    x->old[x->head][0] = x->p[0];
    x->old[x->head][1] = x->p[1];
    x->head = (x->head + 1) % TRAIL;
    x->count++;
  }
  ISFlushRects(self, dirty, nd);
}
@end
