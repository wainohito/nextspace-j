/*
  Clock - an InnerSpace module (NEXTSPACE-J)
  A clock face with the date, drifting slowly over the screen so that
  nothing stays in one place.  Written after the idea of the BackSpace clock
  modules; no code of them is used.
*/

#import <AppKit/AppKit.h>
#include "../ISFlush.h"
#include <math.h>
#include <stdlib.h>
#include <time.h>

@interface ClockView : NSView
{
  NSPoint centre, speed;
  CGFloat radius;
  NSRect drawn;
  NSDateFormatter *dateFormat, *timeFormat;
}
@end

@implementation ClockView

- (BOOL) useBufferedWindow { return YES; }
- (BOOL) flushesItself { return YES; }
- (NSTimeInterval) animationDelayTime { return 1.0 / 20.0; }

static float rnd(void) { return (float)((double)random() / RAND_MAX); }

- (NSString *) text: (NSString *)key default: (NSString *)value
{
  return [[NSBundle bundleForClass:[self class]] localizedStringForKey:key value:value table:@"Module"];
}

- (void) reset
{
  NSRect b = [self bounds];
  srandom((unsigned)time(NULL));
  radius = NSHeight(b) * 0.16;
  centre = NSMakePoint(NSMinX(b) + radius * 1.3 + rnd() * (NSWidth(b) - radius * 2.6),
                       NSMinY(b) + radius * 1.8 + rnd() * (NSHeight(b) - radius * 3.2));
  CGFloat s = NSHeight(b) / 1800.0;
  speed = NSMakePoint(s * (rnd() < 0.5 ? -1 : 1), s * 0.7 * (rnd() < 0.5 ? -1 : 1));
  drawn = NSZeroRect;
  dateFormat = [[NSDateFormatter alloc] init];
  [dateFormat setLocale:[[NSLocale alloc] initWithLocaleIdentifier:[self text:@"Locale" default:@"en_US"]]];
  [dateFormat setDateFormat:[self text:@"DateFormat" default:@"EEEE, MMMM d"]];
  timeFormat = [[NSDateFormatter alloc] init];
  [timeFormat setDateFormat:@"HH:mm:ss"];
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

static void hand(NSPoint c, double angle, CGFloat length, CGFloat width, NSColor *colour)
{
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p setLineWidth:width];
  [p setLineCapStyle:NSRoundLineCapStyle];
  [p moveToPoint:NSMakePoint(c.x - sin(angle) * length * 0.15, c.y - cos(angle) * length * 0.15)];
  [p lineToPoint:NSMakePoint(c.x + sin(angle) * length, c.y + cos(angle) * length)];
  [colour set];
  [p stroke];
}

- (void) drawText: (NSString *)s size: (CGFloat)size at: (CGFloat)y colour: (NSColor *)c
{
  NSFont *f = [NSFont systemFontOfSize:size];
  NSDictionary *a = @{NSFontAttributeName: f, NSForegroundColorAttributeName: c};
  NSSize z = [s sizeWithAttributes:a];
  [s drawAtPoint:NSMakePoint(centre.x - z.width / 2, y) withAttributes:a];
}

- (void) oneStep
{
  NSRect b = [self bounds];
  NSRect old = drawn;
  CGFloat r = radius;

  centre.x += speed.x; centre.y += speed.y;
  if (centre.x - r * 1.3 < NSMinX(b) || centre.x + r * 1.3 > NSMaxX(b)) speed.x = -speed.x;
  if (centre.y - r * 1.7 < NSMinY(b) || centre.y + r * 1.15 > NSMaxY(b)) speed.y = -speed.y;

  if (!NSIsEmptyRect(old)) {
    [[NSColor blackColor] set];
    NSRectFill(old);
  }

  NSDate *now = [NSDate date];
  NSCalendar *cal = [NSCalendar currentCalendar];
  NSDateComponents *t = [cal components:NSHourCalendarUnit | NSMinuteCalendarUnit | NSSecondCalendarUnit
                                 fromDate:now];
  double frac = fmod([now timeIntervalSinceReferenceDate], 1.0);
  double sec = [t second] + frac, min = [t minute] + sec / 60, hour = ([t hour] % 12) + min / 60;

  /* the face */
  NSColor *rim = [NSColor colorWithCalibratedWhite:0.75 alpha:1];
  NSBezierPath *face = [NSBezierPath bezierPathWithOvalInRect:
                                       NSMakeRect(centre.x - r, centre.y - r, 2 * r, 2 * r)];
  [[NSColor colorWithCalibratedWhite:0.12 alpha:1] set];
  [face fill];
  [face setLineWidth:r * 0.03];
  [rim set];
  [face stroke];
  for (int i = 0; i < 60; i++) {
    double a = i * M_PI / 30;
    CGFloat in = i % 5 ? 0.9 : 0.8;
    NSBezierPath *tick = [NSBezierPath bezierPath];
    [tick setLineWidth:i % 5 ? r * 0.01 : r * 0.03];
    [tick moveToPoint:NSMakePoint(centre.x + sin(a) * r * in, centre.y + cos(a) * r * in)];
    [tick lineToPoint:NSMakePoint(centre.x + sin(a) * r * 0.95, centre.y + cos(a) * r * 0.95)];
    [rim set];
    [tick stroke];
  }
  hand(centre, hour * M_PI / 6, r * 0.5, r * 0.06, [NSColor whiteColor]);
  hand(centre, min * M_PI / 30, r * 0.78, r * 0.04, [NSColor whiteColor]);
  hand(centre, floor(sec) * M_PI / 30, r * 0.85, r * 0.015,
       [NSColor colorWithCalibratedRed:0.9 green:0.25 blue:0.2 alpha:1]);
  [[NSColor whiteColor] set];
  [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(centre.x - r * 0.04, centre.y - r * 0.04,
                                                     r * 0.08, r * 0.08)] fill];

  /* the date and the time below */
  [self drawText:[dateFormat stringFromDate:now] size:r * 0.16 at:centre.y - r * 1.32
          colour:[NSColor colorWithCalibratedWhite:0.85 alpha:1]];
  [self drawText:[timeFormat stringFromDate:now] size:r * 0.2 at:centre.y - r * 1.68
          colour:[NSColor colorWithCalibratedWhite:0.6 alpha:1]];

  drawn = NSMakeRect(centre.x - r * 1.3, centre.y - r * 1.72, r * 2.6, r * 2.8);
  drawn = NSInsetRect(drawn, -2, -2);
  ISFlushRect(self, NSIsEmptyRect(old) ? drawn : NSUnionRect(old, drawn));
}
@end
