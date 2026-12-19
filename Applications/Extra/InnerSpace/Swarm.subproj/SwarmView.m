/*
  Swarm - an InnerSpace module (NEXTSPACE-J)
  A swarm of bees chasing a wandering wasp.  Written after the idea of the
  BackSpace module of the same name (and the old X screen hack); no code of
  it is used.
*/

#import <AppKit/AppKit.h>
#include "../ISFlush.h"
#include <math.h>
#include <stdlib.h>
#include <time.h>

#define BEES 80

typedef struct { NSPoint p, v, seg[2]; BOOL drawn; } Bee;

@interface SwarmView : NSView
{
  Bee bee[BEES];
  Bee wasp;
  float unit;
  float hue;
}
@end

@implementation SwarmView

- (BOOL) useBufferedWindow { return YES; }
- (BOOL) flushesItself { return YES; }
- (NSTimeInterval) animationDelayTime { return 1.0 / 30.0; }

static float rnd(void) { return (float)((double)random() / RAND_MAX); }

- (void) reset
{
  NSRect b = [self bounds];
  srandom((unsigned)time(NULL));
  unit = NSHeight(b) / 400.0;
  wasp.p = NSMakePoint(NSMidX(b), NSMidY(b));
  wasp.v = NSZeroPoint;
  wasp.drawn = NO;
  for (int i = 0; i < BEES; i++) {
    bee[i].p = NSMakePoint(NSMinX(b) + rnd() * NSWidth(b), NSMinY(b) + rnd() * NSHeight(b));
    bee[i].v = NSMakePoint((rnd() - 0.5) * unit * 4, (rnd() - 0.5) * unit * 4);
    bee[i].drawn = NO;
  }
  hue = rnd();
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
  for (int i = 0; i < BEES; i++) bee[i].drawn = NO;
  wasp.drawn = NO;
}

static void segment(NSBezierPath *path, Bee *b)
{
  [path moveToPoint:b->seg[0]];
  [path lineToPoint:b->seg[1]];
}

static float limit(float v, float m) { return v > m ? m : (v < -m ? -m : v); }

- (void) oneStep
{
  NSRect b = [self bounds];
  NSBezierPath *erase = [NSBezierPath bezierPath], *draw = [NSBezierPath bezierPath];
  [erase setLineWidth:4.5 * MAX(unit / 2, 1)];
  [draw setLineWidth:2 * MAX(unit / 2, 1)];
  [draw setLineCapStyle:NSRoundLineCapStyle];
  [erase setLineCapStyle:NSRoundLineCapStyle];

  /* the wasp wanders, turning back from the edges */
  wasp.v.x = limit(wasp.v.x + (rnd() - 0.5) * unit * 1.6, unit * 7);
  wasp.v.y = limit(wasp.v.y + (rnd() - 0.5) * unit * 1.6, unit * 7);
  if (wasp.p.x < NSMinX(b) + NSWidth(b) * 0.1) wasp.v.x += unit * 0.5;
  if (wasp.p.x > NSMaxX(b) - NSWidth(b) * 0.1) wasp.v.x -= unit * 0.5;
  if (wasp.p.y < NSMinY(b) + NSHeight(b) * 0.1) wasp.v.y += unit * 0.5;
  if (wasp.p.y > NSMaxY(b) - NSHeight(b) * 0.1) wasp.v.y -= unit * 0.5;

  Bee *all[BEES + 1];
  for (int i = 0; i < BEES; i++) all[i] = &bee[i];
  all[BEES] = &wasp;

  NSRect dirty = NSZeroRect;
  for (int i = 0; i <= BEES; i++) {
    Bee *e = all[i];
    if (e->drawn) {
      segment(erase, e);
      dirty = NSUnionRect(dirty, ISBoundsOfPoints(e->seg, 2));
    }
    if (e != &wasp) {
      e->v.x = limit(e->v.x + (wasp.p.x - e->p.x) * 0.012 + (rnd() - 0.5) * unit, unit * 9);
      e->v.y = limit(e->v.y + (wasp.p.y - e->p.y) * 0.012 + (rnd() - 0.5) * unit, unit * 9);
    }
    e->p.x += e->v.x;
    e->p.y += e->v.y;
    /* a streak behind it, as long as it is fast */
    e->seg[0] = NSMakePoint(e->p.x - e->v.x * 2.5, e->p.y - e->v.y * 2.5);
    e->seg[1] = e->p;
    e->drawn = YES;
    dirty = NSUnionRect(dirty, ISBoundsOfPoints(e->seg, 2));
  }
  [[NSColor blackColor] set];
  [erase stroke];

  for (int i = 0; i < BEES; i++) segment(draw, &bee[i]);
  hue += 0.001;
  if (hue > 1) hue -= 1;
  [[NSColor colorWithCalibratedHue:hue saturation:0.7 brightness:1 alpha:1] set];
  [draw stroke];
  NSBezierPath *w = [NSBezierPath bezierPath];
  [w setLineWidth:2.5 * MAX(unit / 2, 1)];
  segment(w, &wasp);
  [[NSColor whiteColor] set];
  [w stroke];
  ISFlushRect(self, NSInsetRect(dirty, -6, -6));
}
@end
