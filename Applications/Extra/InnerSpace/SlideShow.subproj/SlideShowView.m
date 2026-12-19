/*
  SlideShow - an InnerSpace module (NEXTSPACE-J)
  The pictures of ~/Pictures (and ~/Images), one at a time at a random
  place, fading in and out.  Written after the idea of the BackSpace module
  of the same name; no code of it is used.
*/

#import <AppKit/AppKit.h>
#include "../ISFlush.h"
#include <stdlib.h>
#include <time.h>

#define FADE 25          /* frames */
#define SHOW 150

@interface SlideShowView : NSView
{
  NSMutableArray *files;
  NSUInteger next;
  NSImage *image;
  NSRect place;
  int frame;
}
@end

@implementation SlideShowView

- (BOOL) useBufferedWindow { return YES; }
- (BOOL) flushesItself { return YES; }
- (NSTimeInterval) animationDelayTime { return 1.0 / 25.0; }

static CGFloat rnd(void) { return (CGFloat)random() / RAND_MAX; }

- (NSString *) text: (NSString *)key default: (NSString *)value
{
  return [[NSBundle bundleForClass:[self class]] localizedStringForKey:key value:value table:@"Module"];
}

/* the pictures, two folders deep, in a random order */
- (void) findPictures
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSArray *types = [NSImage imageFileTypes];
  files = [NSMutableArray array];
  for (NSString *dir in @[@"Pictures", @"Images"]) {
    NSString *top = [NSHomeDirectory() stringByAppendingPathComponent:dir];
    NSDirectoryEnumerator *e = [fm enumeratorAtPath:top];
    NSString *f;
    while ((f = [e nextObject]) != nil && [files count] < 5000) {
      if ([[f pathComponents] count] > 3 || [[f lastPathComponent] hasPrefix:@"."]) {
        if ([[[e fileAttributes] fileType] isEqualToString:NSFileTypeDirectory]) [e skipDescendents];
        continue;
      }
      if ([types containsObject:[[f pathExtension] lowercaseString]])
        [files addObject:[top stringByAppendingPathComponent:f]];
    }
  }
  for (NSUInteger i = [files count]; i > 1; i--)
    [files exchangeObjectAtIndex:i - 1 withObjectAtIndex:random() % i];
  next = 0;
}

- (void) reset
{
  srandom((unsigned)time(NULL));
  [self findPictures];
  image = nil;
  frame = 0;
  place = NSZeroRect;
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
}

/* the next picture and where it goes; NO: none */
- (BOOL) nextPicture
{
  NSRect b = [self bounds];
  image = nil;
  for (NSUInteger tries = 0; tries < [files count] && image == nil; tries++) {
    NSString *f = [files objectAtIndex:next];
    next = (next + 1) % [files count];
    NSImage *i = [[NSImage alloc] initWithContentsOfFile:f];
    if (i && [i isValid] && [i size].width > 0 && [i size].height > 0) image = i;
  }
  if (image == nil) return NO;
  NSSize s = [image size];
  CGFloat k = MIN(NSWidth(b) * (0.55 + rnd() * 0.25) / s.width, NSHeight(b) * (0.55 + rnd() * 0.25) / s.height);
  s = NSMakeSize(floor(s.width * k), floor(s.height * k));
  place = NSMakeRect(NSMinX(b) + floor(rnd() * (NSWidth(b) - s.width)),
                     NSMinY(b) + floor(rnd() * (NSHeight(b) - s.height)), s.width, s.height);
  return YES;
}

/* no pictures: a line saying where to put them, at a new place now and then */
- (void) showHint
{
  NSRect b = [self bounds];
  NSString *s = [self text:@"NoPictures" default:@"Put pictures in ~/Pictures"];
  NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize:NSHeight(b) / 40],
                      NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:0.6 alpha:1]};
  NSSize z = [s sizeWithAttributes:a];
  [[NSColor blackColor] set];
  NSRectFill(place);
  NSRect old = place;
  place = NSMakeRect(NSMinX(b) + rnd() * (NSWidth(b) - z.width), NSMinY(b) + rnd() * (NSHeight(b) - z.height),
                     z.width, z.height);
  [s drawAtPoint:place.origin withAttributes:a];
  ISFlushRect(self, old);
  ISFlushRect(self, place);
}

- (void) oneStep
{
  if ([files count] == 0) {
    if (frame++ % (SHOW / 2) == 0) [self showHint];
    return;
  }
  if (frame == 0 && ![self nextPicture]) {
    [files removeAllObjects];
    return;
  }
  if (frame < FADE) {
    /* in: the picture over what is there, more each time */
    [image drawInRect:place fromRect:NSZeroRect operation:NSCompositeSourceOver
             fraction:(frame + 1.0) / FADE * 0.35];
    if (frame == FADE - 1)
      [image drawInRect:place fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1];
    ISFlushRect(self, place);
  } else if (frame >= FADE + SHOW && frame < FADE * 2 + SHOW) {
    /* out: black over it */
    [[NSColor colorWithCalibratedWhite:0 alpha:frame == FADE * 2 + SHOW - 1 ? 1 : 0.2] set];
    NSRectFillUsingOperation(place, NSCompositeSourceOver);
    ISFlushRect(self, place);
  }
  if (++frame >= FADE * 2 + SHOW) frame = 0;
}
@end
