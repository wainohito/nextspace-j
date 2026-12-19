/*
  Aquarium - an InnerSpace module (NEXTSPACE-J)
  Fish (drawn shapes) swim through a tank with water plants, sand and rising
  bubbles.  Written after the idea of the BackSpace module of the same name;
  no code or pictures of it are used.
*/

#import <AppKit/AppKit.h>
#include "../ISFlush.h"
#include <math.h>
#include <stdlib.h>
#include <time.h>

#define FISH 11
#define BUBBLES 18
#define PLANTS 9

typedef struct {
  NSPoint p;
  CGFloat size, speed, phase, baseY;
  int dir;                     /* 1: to the right */
  float hue, stripe;
  NSRect drawn;
} Fish;

typedef struct { NSPoint p; CGFloat r, speed, phase; NSRect drawn; } Bubble;

typedef struct { CGFloat x, h, w, phase; float hue; } Plant;

@interface AquariumView : NSView
{
  Fish fish[FISH];
  Bubble bubble[BUBBLES];
  Plant plant[PLANTS];
  NSGradient *water;
  NSImage *tank;                 /* the tank drawn once */
  CGFloat t;
}
@end

@implementation AquariumView

- (BOOL) useBufferedWindow { return YES; }
- (BOOL) flushesItself { return YES; }
- (NSTimeInterval) animationDelayTime { return 1.0 / 20.0; }

static CGFloat rnd(void) { return (CGFloat)random() / RAND_MAX; }

- (void) newFish: (Fish *)f anywhere: (BOOL)anywhere
{
  NSRect b = [self bounds];
  f->size = NSHeight(b) * (0.035 + rnd() * rnd() * 0.07);
  f->dir = rnd() < 0.5 ? 1 : -1;
  f->speed = NSHeight(b) / 900.0 * (0.6 + rnd() * 1.4) * (0.06 / (f->size / NSHeight(b) + 0.03));
  f->baseY = NSMinY(b) + NSHeight(b) * (0.18 + rnd() * 0.72);
  f->phase = rnd() * 6.28;
  f->p.x = anywhere ? NSMinX(b) + rnd() * NSWidth(b)
                    : (f->dir > 0 ? NSMinX(b) - f->size * 2 : NSMaxX(b) + f->size * 2);
  f->p.y = f->baseY;
  f->hue = rnd();
  f->stripe = rnd();
  f->drawn = NSZeroRect;
}

- (void) newBubble: (Bubble *)u anywhere: (BOOL)anywhere
{
  NSRect b = [self bounds];
  u->r = NSHeight(b) * (0.004 + rnd() * 0.008);
  u->p = NSMakePoint(NSMinX(b) + NSWidth(b) * (rnd() < 0.6 ? 0.12 + rnd() * 0.04 : rnd()),
                     anywhere ? NSMinY(b) + rnd() * NSHeight(b) : NSMinY(b) + NSHeight(b) * 0.06);
  u->speed = NSHeight(b) / 700.0 * (0.7 + rnd());
  u->phase = rnd() * 6.28;
  u->drawn = NSZeroRect;
}

- (void) reset
{
  NSRect b = [self bounds];
  srandom((unsigned)time(NULL));
  water = [[NSGradient alloc] initWithStartingColor:
                                [NSColor colorWithCalibratedRed:0.02 green:0.10 blue:0.22 alpha:1]
                                        endingColor:
                                [NSColor colorWithCalibratedRed:0.10 green:0.38 blue:0.55 alpha:1]];
  for (int i = 0; i < FISH; i++) [self newFish:&fish[i] anywhere:YES];
  for (int i = 0; i < BUBBLES; i++) [self newBubble:&bubble[i] anywhere:YES];
  for (int i = 0; i < PLANTS; i++) {
    plant[i].x = NSMinX(b) + NSWidth(b) * (i + rnd() * 0.8) / PLANTS;
    plant[i].h = NSHeight(b) * (0.15 + rnd() * 0.3);
    plant[i].w = NSHeight(b) * (0.008 + rnd() * 0.006);
    plant[i].phase = rnd() * 6.28;
    plant[i].hue = 0.25 + rnd() * 0.12;
  }
  t = 0;
  tank = nil;
}

- (id) initWithFrame: (NSRect)r
{
  if ((self = [super initWithFrame:r])) [self reset];
  return self;
}

- (void) willEnterScreenSaverMode { [self reset]; }

/* the tank without the fish and bubbles (the plants stand still) */
- (void) paintTank
{
  NSRect b = [self bounds];
  [NSGraphicsContext saveGraphicsState];
  [water drawInRect:b angle:90];
  for (int i = 0; i < PLANTS; i++) {
    Plant *p = &plant[i];
    NSBezierPath *path = [NSBezierPath bezierPath];
    CGFloat base = NSMinY(b) + NSHeight(b) * 0.05;
    [path moveToPoint:NSMakePoint(p->x - p->w, base)];
    [path curveToPoint:NSMakePoint(p->x + sin(p->phase) * p->w * 4, base + p->h)
         controlPoint1:NSMakePoint(p->x + p->w * 5, base + p->h * 0.35)
         controlPoint2:NSMakePoint(p->x - p->w * 5, base + p->h * 0.7)];
    [path curveToPoint:NSMakePoint(p->x + p->w, base)
         controlPoint1:NSMakePoint(p->x - p->w * 3, base + p->h * 0.7)
         controlPoint2:NSMakePoint(p->x + p->w * 7, base + p->h * 0.35)];
    [path closePath];
    [[NSColor colorWithCalibratedHue:p->hue saturation:0.7 brightness:0.45 alpha:1] set];
    [path fill];
  }
  /* sand */
  NSRect sand = NSMakeRect(NSMinX(b), NSMinY(b), NSWidth(b), NSHeight(b) * 0.06);
  [[NSColor colorWithCalibratedRed:0.55 green:0.48 blue:0.33 alpha:1] set];
  NSRectFill(sand);
  [NSGraphicsContext restoreGraphicsState];
}

/* the tank: painted once on the screen and read back (in its pixels), then
   copied where something moved */
- (void) drawTankIn: (NSRect)r
{
  if (tank == nil) {
    NSRect b = [self bounds];
    [self paintTank];
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithFocusedViewRect:b];
    if (rep != nil) {
      [rep setSize:b.size];
      tank = [[NSImage alloc] initWithSize:b.size];
      [tank addRepresentation:rep];
    }
    if (tank == nil) return;
  }
  [tank drawInRect:r fromRect:r operation:NSCompositeCopy fraction:1];
}

- (void) drawRect: (NSRect)r
{
  [self drawTankIn:r];
}

- (NSRect) rectOfFish: (Fish *)f
{
  CGFloat s = f->size;
  return NSMakeRect(f->p.x - s * 1.6, f->p.y - s * 0.75, s * 3.2, s * 1.5);
}

- (void) drawFish: (Fish *)f
{
  CGFloat s = f->size, d = f->dir;
  NSPoint c = f->p;
  CGFloat wag = sin(t * 9 + f->phase) * s * 0.18;
  NSColor *body = [NSColor colorWithCalibratedHue:f->hue saturation:0.75 brightness:0.95 alpha:1];
  NSColor *fin = [NSColor colorWithCalibratedHue:f->hue saturation:0.85 brightness:0.7 alpha:1];

  /* the tail */
  NSBezierPath *tail = [NSBezierPath bezierPath];
  [tail moveToPoint:NSMakePoint(c.x - d * s * 0.8, c.y)];
  [tail lineToPoint:NSMakePoint(c.x - d * s * 1.45, c.y + s * 0.5 + wag)];
  [tail lineToPoint:NSMakePoint(c.x - d * s * 1.3, c.y + wag * 0.5)];
  [tail lineToPoint:NSMakePoint(c.x - d * s * 1.45, c.y - s * 0.5 + wag)];
  [tail closePath];
  [fin set];
  [tail fill];
  /* the fin on the back */
  NSBezierPath *top = [NSBezierPath bezierPath];
  [top moveToPoint:NSMakePoint(c.x - d * s * 0.3, c.y + s * 0.38)];
  [top lineToPoint:NSMakePoint(c.x - d * s * 0.05, c.y + s * 0.68)];
  [top lineToPoint:NSMakePoint(c.x + d * s * 0.3, c.y + s * 0.36)];
  [top closePath];
  [top fill];
  /* the body: two arcs */
  NSBezierPath *bodyPath = [NSBezierPath bezierPath];
  [bodyPath moveToPoint:NSMakePoint(c.x + d * s, c.y)];
  [bodyPath curveToPoint:NSMakePoint(c.x - d * s * 0.9, c.y)
           controlPoint1:NSMakePoint(c.x + d * s * 0.6, c.y + s * 0.6)
           controlPoint2:NSMakePoint(c.x - d * s * 0.4, c.y + s * 0.5)];
  [bodyPath curveToPoint:NSMakePoint(c.x + d * s, c.y)
           controlPoint1:NSMakePoint(c.x - d * s * 0.4, c.y - s * 0.45)
           controlPoint2:NSMakePoint(c.x + d * s * 0.6, c.y - s * 0.55)];
  [body set];
  [bodyPath fill];
  /* a stripe */
  if (f->stripe < 0.6) {
    [NSGraphicsContext saveGraphicsState];
    [bodyPath addClip];
    [[NSColor colorWithCalibratedWhite:1 alpha:0.75] set];
    NSRectFill(NSMakeRect(c.x - s * 0.12 + d * s * 0.1, c.y - s, s * 0.18, s * 2));
    [NSGraphicsContext restoreGraphicsState];
  }
  /* the eye */
  NSPoint e = NSMakePoint(c.x + d * s * 0.6, c.y + s * 0.12);
  [[NSColor whiteColor] set];
  [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(e.x - s * 0.11, e.y - s * 0.11, s * 0.22, s * 0.22)] fill];
  [[NSColor blackColor] set];
  [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(e.x - s * 0.05 + d * s * 0.03, e.y - s * 0.05,
                                                     s * 0.1, s * 0.1)] fill];
}

- (NSRect) rectOfBubble: (Bubble *)u
{
  return NSMakeRect(u->p.x - u->r - 1, u->p.y - u->r - 1, u->r * 2 + 2, u->r * 2 + 2);
}

- (void) drawBubble: (Bubble *)u
{
  NSBezierPath *o = [NSBezierPath bezierPathWithOvalInRect:
                                    NSMakeRect(u->p.x - u->r, u->p.y - u->r, u->r * 2, u->r * 2)];
  [[NSColor colorWithCalibratedRed:0.7 green:0.9 blue:1 alpha:0.25] set];
  [o fill];
  [o setLineWidth:MAX(1, u->r * 0.18)];
  [[NSColor colorWithCalibratedRed:0.8 green:0.95 blue:1 alpha:0.8] set];
  [o stroke];
}

- (void) oneStep
{
  NSRect b = [self bounds];
  NSRect dirty[FISH + BUBBLES];
  int nd = 0;

  t += 1.0 / 20.0;
  for (int i = 0; i < FISH; i++) {
    Fish *f = &fish[i];
    f->p.x += f->dir * f->speed;
    f->p.y = f->baseY + sin(t * 0.7 + f->phase) * f->size * 0.6;
    if ((f->dir > 0 && f->p.x - f->size * 2 > NSMaxX(b)) || (f->dir < 0 && f->p.x + f->size * 2 < NSMinX(b))) {
      NSRect gone = f->drawn;
      [self newFish:f anywhere:NO];
      f->drawn = gone;
    }
    NSRect now = [self rectOfFish:f];
    dirty[nd++] = NSIsEmptyRect(f->drawn) ? now : NSUnionRect(f->drawn, now);
    f->drawn = now;
  }
  for (int i = 0; i < BUBBLES; i++) {
    Bubble *u = &bubble[i];
    u->p.y += u->speed;
    u->p.x += sin(t * 3 + u->phase) * u->r * 0.15;
    if (u->p.y - u->r > NSMaxY(b)) {
      NSRect gone = u->drawn;
      [self newBubble:u anywhere:NO];
      u->drawn = gone;
    }
    NSRect now = [self rectOfBubble:u];
    dirty[nd++] = NSIsEmptyRect(u->drawn) ? now : NSUnionRect(u->drawn, now);
    u->drawn = now;
  }

  /* each changed part: the tank, then what is in it, always in the same order */
  for (int k = 0; k < nd; k++) {
    NSRect r = NSInsetRect(dirty[k], -2, -2);
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(r);
    [self drawTankIn:r];
    for (int i = 0; i < FISH; i++)
      if (NSIntersectsRect(r, fish[i].drawn)) [self drawFish:&fish[i]];
    for (int i = 0; i < BUBBLES; i++)
      if (NSIntersectsRect(r, bubble[i].drawn)) [self drawBubble:&bubble[i]];
    [NSGraphicsContext restoreGraphicsState];
  }
  ISFlushRects(self, dirty, nd);
}
@end
