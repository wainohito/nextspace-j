/*
  Fireworks - an InnerSpace module (NEXTSPACE-J)
  Rockets rise from the bottom and burst into sparks that fall and fade.
  Written after the idea of the BackSpace module of the same name; no code
  of it is used.
*/

#import <AppKit/AppKit.h>
#include "../ISFlush.h"
#include <math.h>
#include <stdlib.h>
#include <time.h>

#define MAXP 1200
#define TAIL 5

typedef struct {
  NSPoint h[TAIL];       /* the last positions, h[0] the newest */
  NSPoint v;
  int n;                 /* positions known */
  float hue, life;       /* life 1 → 0 */
  BOOL rocket, live;
} Spark;

@interface FireworksView : NSView
{
  Spark s[MAXP];
  float unit;
  int wait;
}
@end

@implementation FireworksView

- (BOOL) useBufferedWindow { return YES; }
- (BOOL) flushesItself { return YES; }
- (NSTimeInterval) animationDelayTime { return 1.0 / 30.0; }

static float rnd(void) { return (float)((double)random() / RAND_MAX); }

- (void) reset
{
  srandom((unsigned)time(NULL));
  unit = NSHeight([self bounds]) / 500.0;
  for (int i = 0; i < MAXP; i++) s[i].live = NO;
  wait = 0;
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
  for (int i = 0; i < MAXP; i++) s[i].n = 0;
}

- (Spark *) freeSpark
{
  for (int i = 0; i < MAXP; i++)
    if (!s[i].live) return &s[i];
  return NULL;
}

- (void) launch
{
  NSRect b = [self bounds];
  Spark *r = [self freeSpark];
  if (!r) return;
  memset(r, 0, sizeof *r);
  r->h[0] = NSMakePoint(NSMinX(b) + NSWidth(b) * (0.15 + rnd() * 0.7), NSMinY(b));
  r->n = 1;
  r->v = NSMakePoint((rnd() - 0.5) * unit * 3, unit * (11 + rnd() * 4));
  r->hue = rnd();
  r->life = 1;
  r->rocket = r->live = YES;
}

- (void) burst: (Spark *)r
{
  int count = 80 + random() % 90;
  float speed = unit * (3 + rnd() * 4);
  BOOL two = rnd() < 0.3;
  for (int i = 0; i < count; i++) {
    Spark *p = [self freeSpark];
    if (!p) return;
    float a = rnd() * 2 * M_PI, v = speed * (0.4 + 0.6 * sqrt(rnd()));
    memset(p, 0, sizeof *p);
    p->h[0] = r->h[0];
    p->n = 1;
    p->v = NSMakePoint(cos(a) * v + r->v.x * 0.3, sin(a) * v + r->v.y * 0.3);
    p->hue = two && (i & 1) ? fmodf(r->hue + 0.5, 1) : r->hue;
    p->life = 0.8 + rnd() * 0.2;
    p->live = YES;
  }
}

- (void) oneStep
{
  NSRect b = [self bounds];
  NSRect dirty = NSZeroRect;
  NSBezierPath *erase = [NSBezierPath bezierPath];
  float w = MAX(1.5, unit * 1.2);

  if (--wait <= 0) {
    [self launch];
    wait = 10 + random() % 35;
  }

  /* the oldest piece of each tail goes */
  [erase setLineWidth:w + 2.5];
  [erase setLineCapStyle:NSRoundLineCapStyle];
  for (int i = 0; i < MAXP; i++) {
    Spark *p = &s[i];
    if (p->n < 2) continue;
    if (p->n == TAIL || !p->live) {
      int k = p->n - 1;
      [erase moveToPoint:p->h[k]];
      [erase lineToPoint:p->h[k - 1]];
      dirty = NSUnionRect(dirty, ISBoundsOfPoints(&p->h[k - 1], 2));
    }
  }
  [[NSColor blackColor] set];
  [erase stroke];

  for (int i = 0; i < MAXP; i++) {
    Spark *p = &s[i];
    if (!p->live) {        /* the tail (its oldest piece erased above) shrinks away */
      if (p->n > 0) p->n--;
      continue;
    }
    memmove(&p->h[1], &p->h[0], sizeof(NSPoint) * (TAIL - 1));
    p->h[0].x += p->v.x;
    p->h[0].y += p->v.y;
    if (p->n < TAIL) p->n++;
    p->v.y -= unit * (p->rocket ? 0.22 : 0.09);
    p->v.x *= 0.985;
    p->v.y *= p->rocket ? 1 : 0.985;
    if (p->rocket) {
      if (p->v.y <= unit * 1.5) { p->live = NO; [self burst:p]; }
    } else {
      p->life -= 0.012 + rnd() * 0.008;
      if (p->life <= 0 || p->h[0].y < NSMinY(b)) p->live = NO;
    }
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path setLineWidth:w];
    [path setLineCapStyle:NSRoundLineCapStyle];
    [path moveToPoint:p->h[1]];
    [path lineToPoint:p->h[0]];
    float bright = p->rocket ? 1 : MAX(p->life, 0);
    [[NSColor colorWithCalibratedHue:p->hue saturation:p->rocket ? 0.2 : 0.75 brightness:bright alpha:1] set];
    [path stroke];
    dirty = NSUnionRect(dirty, ISBoundsOfPoints(p->h, 2));
  }
  if (!NSIsEmptyRect(dirty))
    ISFlushRect(self, NSInsetRect(dirty, -w * 2, -w * 2));
}
@end
