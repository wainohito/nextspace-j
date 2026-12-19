// Mail's icons, drawn with lines: an envelope with an airmail border and
// a stamp (the application), the same smaller for a message. 96 and 48 px
// in one TIFF. Usage: mkicon Mail.tiff
#import <AppKit/AppKit.h>
#import "MLToolButton.h"

static NSBitmapImageRep *draw(int px)
{
  NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(px, px)];
  [image lockFocus];
  [[NSColor clearColor] set];
  NSRectFillUsingOperation(NSMakeRect(0, 0, px, px), NSCompositeCopy);
  CGFloat s = px / 96.0;
  // the shadow, the letter
  NSRect env = NSMakeRect(8 * s, 20 * s, 80 * s, 54 * s);
  [[NSColor colorWithCalibratedWhite:0 alpha:0.35] set];
  NSRectFill(NSOffsetRect(env, 3 * s, -3 * s));
  [[NSColor whiteColor] set];
  NSRectFill(env);
  // the airmail border: red and blue
  NSBezierPath *clip = [NSBezierPath bezierPathWithRect:env];
  [NSGraphicsContext saveGraphicsState];
  [clip addClip];
  for (int i = -12; i < 24; i++) {
    NSBezierPath *p = [NSBezierPath bezierPath];
    CGFloat x = env.origin.x + i * 8 * s;
    [p moveToPoint:NSMakePoint(x, env.origin.y)];
    [p lineToPoint:NSMakePoint(x + 4 * s, env.origin.y)];
    [p lineToPoint:NSMakePoint(x + 4 * s + 54 * s, NSMaxY(env))];
    [p lineToPoint:NSMakePoint(x + 54 * s, NSMaxY(env))];
    [p closePath];
    [(i % 2 ? [NSColor colorWithCalibratedRed:0.80 green:0.12 blue:0.12 alpha:1]
            : [NSColor colorWithCalibratedRed:0.12 green:0.25 blue:0.65 alpha:1]) set];
    [p fill];
  }
  [[NSColor whiteColor] set];
  NSRectFill(NSInsetRect(env, 5 * s, 5 * s));
  [NSGraphicsContext restoreGraphicsState];
  // the flap
  NSBezierPath *flap = [NSBezierPath bezierPath];
  [flap moveToPoint:NSMakePoint(NSMinX(env) + 5 * s, NSMaxY(env) - 5 * s)];
  [flap lineToPoint:NSMakePoint(NSMidX(env), NSMinY(env) + 22 * s)];
  [flap lineToPoint:NSMakePoint(NSMaxX(env) - 5 * s, NSMaxY(env) - 5 * s)];
  [flap setLineWidth:MAX(1, 1.6 * s)];
  [[NSColor colorWithCalibratedWhite:0.25 alpha:1] set];
  [flap stroke];
  // the stamp
  NSRect st = NSMakeRect(66 * s, 52 * s, 16 * s, 18 * s);
  [[NSColor colorWithCalibratedRed:0.95 green:0.85 blue:0.55 alpha:1] set];
  NSRectFill(st);
  [[NSColor colorWithCalibratedRed:0.55 green:0.30 blue:0.10 alpha:1] set];
  NSFrameRectWithWidth(NSInsetRect(st, 1.5 * s, 1.5 * s), MAX(1, s));
  NSBezierPath *frame = [NSBezierPath bezierPathWithRect:env];
  [frame setLineWidth:MAX(1, 1.4 * s)];
  [[NSColor colorWithCalibratedWhite:0.15 alpha:1] set];
  [frame stroke];
  NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithFocusedViewRect:NSMakeRect(0, 0, px, px)];
  [image unlockFocus];
  return rep;
}

int main(int argc, char **argv)
{
  @autoreleasepool {
    [NSApplication sharedApplication];
    if (argc < 2) return 1;
    NSArray *reps = @[draw(96), draw(48)];
    NSData *d = [NSBitmapImageRep TIFFRepresentationOfImageRepsInArray:reps
                                                      usingCompression:NSTIFFCompressionLZW factor:0];
    [d writeToFile:[NSString stringWithUTF8String:argv[1]] atomically:YES];
  }
  return 0;
}
