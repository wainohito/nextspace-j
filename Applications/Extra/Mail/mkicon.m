// Mail's icon, drawn with lines in the way of NeXT's icons: an airmail
// envelope with a stamp and a postmark, light from the top left, a shadow
// to the bottom right. 96 and 48 px in one TIFF. Usage: mkicon Mail.tiff
#import <AppKit/AppKit.h>

static NSColor *rgb(CGFloat r, CGFloat g, CGFloat b)
{
  return [NSColor colorWithCalibratedRed:r green:g blue:b alpha:1];
}

static void gradient(NSBezierPath *p, NSColor *a, NSColor *b, CGFloat angle)
{
  [[[NSGradient alloc] initWithStartingColor:a endingColor:b] drawInBezierPath:p angle:angle];
}

static NSBitmapImageRep *draw(int px)
{
  NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(px, px)];
  [image lockFocus];
  [[NSColor clearColor] set];
  NSRectFillUsingOperation(NSMakeRect(0, 0, px, px), NSCompositeCopy);
  CGFloat s = px / 96.0;

  // the envelope, a little turned
  NSAffineTransform *t = [NSAffineTransform transform];
  [t translateXBy:48 * s yBy:48 * s];
  [t rotateByDegrees:8];
  [t translateXBy:-48 * s yBy:-48 * s];
  [t concat];

  NSRect env = NSMakeRect(8 * s, 22 * s, 80 * s, 52 * s);
  NSBezierPath *body = [NSBezierPath bezierPathWithRect:env];
  // shadow
  NSBezierPath *sh = [NSBezierPath bezierPathWithRect:NSOffsetRect(env, 3.5 * s, -3.5 * s)];
  [[NSColor colorWithCalibratedWhite:0 alpha:0.45] set];
  [sh fill];
  gradient(body, [NSColor colorWithCalibratedWhite:0.82 alpha:1], [NSColor whiteColor], 70);

  // the airmail border
  [NSGraphicsContext saveGraphicsState];
  [body addClip];
  for (int i = -12; i < 24; i++) {
    NSBezierPath *p = [NSBezierPath bezierPath];
    CGFloat x = env.origin.x + i * 9 * s;
    [p moveToPoint:NSMakePoint(x, env.origin.y)];
    [p lineToPoint:NSMakePoint(x + 4.5 * s, env.origin.y)];
    [p lineToPoint:NSMakePoint(x + 4.5 * s + 52 * s, NSMaxY(env))];
    [p lineToPoint:NSMakePoint(x + 52 * s, NSMaxY(env))];
    [p closePath];
    [(i % 2 ? rgb(0.78, 0.12, 0.12) : rgb(0.12, 0.24, 0.62)) set];
    [p fill];
  }
  NSBezierPath *inner = [NSBezierPath bezierPathWithRect:NSInsetRect(env, 5 * s, 5 * s)];
  gradient(inner, [NSColor colorWithCalibratedWhite:0.85 alpha:1], [NSColor whiteColor], 70);
  [NSGraphicsContext restoreGraphicsState];

  // the flap
  NSBezierPath *flap = [NSBezierPath bezierPath];
  [flap moveToPoint:NSMakePoint(NSMinX(env) + 5 * s, NSMaxY(env) - 5 * s)];
  [flap lineToPoint:NSMakePoint(NSMidX(env), NSMinY(env) + 24 * s)];
  [flap lineToPoint:NSMakePoint(NSMaxX(env) - 5 * s, NSMaxY(env) - 5 * s)];
  [flap setLineWidth:MAX(1, 1.4 * s)];
  [[NSColor colorWithCalibratedWhite:0.35 alpha:1] set];
  [flap stroke];

  // the stamp: perforated paper, a picture
  NSRect st = NSMakeRect(64 * s, 50 * s, 17 * s, 19 * s);
  NSBezierPath *paper = [NSBezierPath bezierPathWithRect:st];
  [[NSColor colorWithCalibratedWhite:0 alpha:0.3] set];
  [[NSBezierPath bezierPathWithRect:NSOffsetRect(st, 1 * s, -1 * s)] fill];
  [[NSColor whiteColor] set];
  [paper fill];
  CGFloat r = 1.1 * s;
  [[NSColor colorWithCalibratedWhite:0.80 alpha:1] set];
  for (CGFloat x = NSMinX(st) + 2 * s; x < NSMaxX(st); x += 3 * s) {
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - r, NSMinY(st) - r, 2 * r, 2 * r)] fill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - r, NSMaxY(st) - r, 2 * r, 2 * r)] fill];
  }
  NSRect pic = NSInsetRect(st, 2.5 * s, 2.5 * s);
  gradient([NSBezierPath bezierPathWithRect:pic], rgb(0.15, 0.40, 0.25), rgb(0.55, 0.80, 0.90), 90);
  // a hill and the sun
  NSBezierPath *hill = [NSBezierPath bezierPath];
  [hill moveToPoint:NSMakePoint(NSMinX(pic), NSMinY(pic))];
  [hill curveToPoint:NSMakePoint(NSMaxX(pic), NSMinY(pic) + 3 * s)
       controlPoint1:NSMakePoint(NSMinX(pic) + 4 * s, NSMinY(pic) + 9 * s)
       controlPoint2:NSMakePoint(NSMaxX(pic) - 4 * s, NSMinY(pic) + 2 * s)];
  [hill lineToPoint:NSMakePoint(NSMaxX(pic), NSMinY(pic))];
  [hill closePath];
  [rgb(0.10, 0.35, 0.15) set];
  [hill fill];
  [rgb(1.0, 0.85, 0.30) set];
  [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(NSMaxX(pic) - 5 * s, NSMaxY(pic) - 5 * s, 3 * s, 3 * s)] fill];
  [[NSColor colorWithCalibratedWhite:0.3 alpha:1] set];
  NSFrameRectWithWidth(pic, MAX(0.5, 0.5 * s));

  // the postmark: a ring and waves over the stamp's edge
  [[NSColor colorWithCalibratedWhite:0.15 alpha:0.75] set];
  NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(48 * s, 44 * s, 16 * s, 16 * s)];
  [ring setLineWidth:MAX(1, 1.3 * s)];
  [ring stroke];
  for (int k = 0; k < 3; k++) {
    NSBezierPath *w = [NSBezierPath bezierPath];
    CGFloat y = 47 * s + k * 5 * s;
    [w moveToPoint:NSMakePoint(64 * s, y)];
    for (int j = 0; j < 4; j++) {
      CGFloat x = 64 * s + j * 6 * s;
      [w curveToPoint:NSMakePoint(x + 6 * s, y)
        controlPoint1:NSMakePoint(x + 2 * s, y + 2 * s)
        controlPoint2:NSMakePoint(x + 4 * s, y - 2 * s)];
    }
    [w setLineWidth:MAX(1, 1.2 * s)];
    [w stroke];
  }

  // the address lines
  [[NSColor colorWithCalibratedWhite:0.35 alpha:1] set];
  for (int k = 0; k < 3; k++) {
    NSRectFill(NSMakeRect(30 * s, (36 - k * 5) * s, (32 - k * 6) * s, MAX(1, 1.4 * s)));
  }

  // the outline
  [body setLineWidth:MAX(1, 1.5 * s)];
  [[NSColor colorWithCalibratedWhite:0.08 alpha:1] set];
  [body stroke];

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
