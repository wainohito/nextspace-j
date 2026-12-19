/*
  Polyhedra - an InnerSpace module (NEXTSPACE-J)
  The five regular solids turning and drifting over the screen, the far
  edges darker.  Written after the idea of the BackSpace module of the same
  name; no code of it is used.
*/

#import <AppKit/AppKit.h>
#include "../ISFlush.h"
#include <math.h>
#include <stdlib.h>
#include <time.h>

#define MAXV 20
#define MAXE 30
#define FRAMES_EACH 600

@interface PolyhedraView : NSView
{
  double v[MAXV][3];
  int edges[MAXE][2];
  int nv, ne, solid;
  double ax, ay, az;               /* turning */
  NSPoint centre, speed;
  double radius;
  NSRect drawn;                    /* to be erased */
  unsigned long frame;
  float hue;
}
@end

@implementation PolyhedraView

- (BOOL) useBufferedWindow { return YES; }
- (BOOL) flushesItself { return YES; }
- (NSTimeInterval) animationDelayTime { return 1.0 / 30.0; }

static double rnd(void) { return (double)random() / RAND_MAX; }

- (void) addVertex: (double)x : (double)y : (double)z
{
  v[nv][0] = x; v[nv][1] = y; v[nv][2] = z; nv++;
}

/* the vertices of a solid; the edges join the nearest ones */
- (void) makeSolid: (int)n
{
  const double f = (1 + sqrt(5)) / 2, g = 1 / f;
  nv = ne = 0;
  switch (n) {
  case 0:   /* tetrahedron */
    [self addVertex:1 :1 :1]; [self addVertex:1 :-1 :-1];
    [self addVertex:-1 :1 :-1]; [self addVertex:-1 :-1 :1];
    break;
  case 1:   /* cube */
    for (int i = 0; i < 8; i++)
      [self addVertex:(i & 1 ? 1 : -1) :(i & 2 ? 1 : -1) :(i & 4 ? 1 : -1)];
    break;
  case 2:   /* octahedron */
    for (int s = -1; s <= 1; s += 2) {
      [self addVertex:s :0 :0]; [self addVertex:0 :s :0]; [self addVertex:0 :0 :s];
    }
    break;
  case 3:   /* dodecahedron */
    for (int i = 0; i < 8; i++)
      [self addVertex:(i & 1 ? 1 : -1) :(i & 2 ? 1 : -1) :(i & 4 ? 1 : -1)];
    for (int i = 0; i < 4; i++) {
      double a = i & 1 ? g : -g, b = i & 2 ? f : -f;
      [self addVertex:0 :a :b]; [self addVertex:a :b :0]; [self addVertex:b :0 :a];
    }
    break;
  default:  /* icosahedron */
    for (int i = 0; i < 4; i++) {
      double a = i & 1 ? 1 : -1, b = i & 2 ? f : -f;
      [self addVertex:0 :a :b]; [self addVertex:a :b :0]; [self addVertex:b :0 :a];
    }
    break;
  }
  double best = 1e9;
  for (int i = 0; i < nv; i++)
    for (int j = i + 1; j < nv; j++) {
      double d = 0;
      for (int k = 0; k < 3; k++) d += (v[i][k] - v[j][k]) * (v[i][k] - v[j][k]);
      if (d < best) best = d;
    }
  for (int i = 0; i < nv; i++)
    for (int j = i + 1; j < nv && ne < MAXE; j++) {
      double d = 0;
      for (int k = 0; k < 3; k++) d += (v[i][k] - v[j][k]) * (v[i][k] - v[j][k]);
      if (fabs(d - best) < 1e-6) { edges[ne][0] = i; edges[ne][1] = j; ne++; }
    }
  double r = sqrt(v[0][0] * v[0][0] + v[0][1] * v[0][1] + v[0][2] * v[0][2]);
  for (int i = 0; i < nv; i++)
    for (int k = 0; k < 3; k++) v[i][k] /= r;
  solid = n;
}

- (void) reset
{
  NSRect b = [self bounds];
  srandom((unsigned)time(NULL));
  radius = NSHeight(b) * 0.22;
  centre = NSMakePoint(NSMidX(b), NSMidY(b));
  double s = NSHeight(b) / 500.0;
  speed = NSMakePoint((rnd() + 0.5) * s * (rnd() < 0.5 ? -1 : 1), (rnd() + 0.5) * s * (rnd() < 0.5 ? -1 : 1));
  [self makeSolid:random() % 5];
  frame = 0;
  hue = rnd();
  drawn = NSZeroRect;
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
  drawn = NSZeroRect;
}

- (void) oneStep
{
  NSRect b = [self bounds];
  double p[MAXV][3];

  if (++frame % FRAMES_EACH == 0) {
    [self makeSolid:(solid + 1 + random() % 4) % 5];
    hue = rnd();
  }
  ax += 0.011; ay += 0.017; az += 0.007;
  centre.x += speed.x; centre.y += speed.y;
  if (centre.x - radius < NSMinX(b) || centre.x + radius > NSMaxX(b)) speed.x = -speed.x;
  if (centre.y - radius < NSMinY(b) || centre.y + radius > NSMaxY(b)) speed.y = -speed.y;

  for (int i = 0; i < nv; i++) {
    double x = v[i][0], y = v[i][1], z = v[i][2], t;
    t = y * cos(ax) - z * sin(ax); z = y * sin(ax) + z * cos(ax); y = t;
    t = x * cos(ay) + z * sin(ay); z = -x * sin(ay) + z * cos(ay); x = t;
    t = x * cos(az) - y * sin(az); y = x * sin(az) + y * cos(az); x = t;
    double persp = 3.0 / (3.6 - z);
    p[i][0] = centre.x + x * radius * persp;
    p[i][1] = centre.y + y * radius * persp;
    p[i][2] = z;
  }

  NSRect old = drawn;
  if (!NSIsEmptyRect(drawn)) {
    [[NSColor blackColor] set];
    NSRectFill(drawn);
  }
  /* far edges first, darker */
  int order[MAXE];
  double depth[MAXE];
  for (int e = 0; e < ne; e++) {
    order[e] = e;
    depth[e] = (p[edges[e][0]][2] + p[edges[e][1]][2]) / 2;
  }
  for (int i = 1; i < ne; i++)
    for (int j = i; j > 0 && depth[order[j]] < depth[order[j - 1]]; j--) {
      int t = order[j]; order[j] = order[j - 1]; order[j - 1] = t;
    }
  float w = MAX(1.5, NSHeight(b) / 400.0);
  for (int i = 0; i < ne; i++) {
    int e = order[i];
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path setLineWidth:w];
    [path setLineCapStyle:NSRoundLineCapStyle];
    [path moveToPoint:NSMakePoint(p[edges[e][0]][0], p[edges[e][0]][1])];
    [path lineToPoint:NSMakePoint(p[edges[e][1]][0], p[edges[e][1]][1])];
    float bright = 0.35 + 0.65 * (depth[e] + 1) / 2;
    [[NSColor colorWithCalibratedHue:hue saturation:0.7 brightness:bright alpha:1] set];
    [path stroke];
  }
  double m = radius * 3.0 / 2.6 + w + 2;
  drawn = NSMakeRect(centre.x - m, centre.y - m, 2 * m, 2 * m);
  ISFlushRect(self, NSIsEmptyRect(old) ? drawn : NSUnionRect(old, drawn));
}
@end
