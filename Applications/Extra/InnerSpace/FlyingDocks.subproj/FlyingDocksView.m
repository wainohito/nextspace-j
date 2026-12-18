/*
 * FlyingDocks - an InnerSpace module (NEXTSPACE-J).  See FlyingDocksView.h.
 */

#include "FlyingDocksView.h"
#include <GNUstepGUI/GSDisplayServer.h>
#include <X11/Xlib.h>
#include <X11/extensions/Xrender.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define RAND ((float)random() / (float)RAND_MAX)
#define FPS 20.0

@implementation FlyingDocksView

// The icons of the applications in the usual places and of the Dock apps
- (void) collectIcons
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSWorkspace *ws = [NSWorkspace sharedWorkspace];
  NSArray *dirs = [NSArray arrayWithObjects:
                             @"/Applications", @"/Applications/Dockapps",
                           @"/Applications/Utilities", @"/usr/NextSpace/Apps",
                           [NSHomeDirectory() stringByAppendingPathComponent: @"Applications"],
                           nil];
  NSMutableSet *seen = [NSMutableSet set];
  NSEnumerator *de = [dirs objectEnumerator];
  NSString *dir;

  icons = [[NSMutableArray alloc] init];
  while ((dir = [de nextObject]) != nil)
    {
      NSEnumerator *fe = [[fm directoryContentsAtPath: dir] objectEnumerator];
      NSString *file;

      while ((file = [fe nextObject]) != nil)
        {
          NSImage *icon;

          if (![[file pathExtension] isEqualToString: @"app"]
              || [seen containsObject: file]
              || [file isEqualToString: @"InnerSpace.app"])
            continue;
          [seen addObject: file];
          icon = [ws iconForFile: [dir stringByAppendingPathComponent: file]];
          if (icon != nil && [icon isValid])
            [icons addObject: icon];
        }
    }
}

- (id) initWithFrame: (NSRect)frame
{
  self = [super initWithFrame: frame];
  if (self != nil)
    {
      srandom((unsigned)time(NULL));
      [self collectIcons];
    }
  return self;
}

- (void) freeX
{
  if (dpy != NULL)
    {
      Display *d = (Display *)dpy;
      NSMapEnumerator e = NSEnumerateMapTable(pictures);
      void *key, *value;

      while (NSNextMapEnumeratorPair(&e, &key, &value))
        if ((uintptr_t)key % 1024 != 1023)  // that one is a width
          XRenderFreePicture(d, (Picture)(uintptr_t)value);
      NSEndMapTableEnumeration(&e);
      NSResetMapTable(pictures);
      if (backPic) XRenderFreePicture(d, backPic);
      if (back) XFreePixmap(d, back);
      if (gc) XFreeGC(d, (GC)gc);
      backPic = back = 0;
      gc = NULL;
    }
  useX = NO;
}

- (void) dealloc
{
  [self freeX];
  if (pictures) NSFreeMapTable(pictures);
  RELEASE(icons);
  RELEASE(scaled);
  [super dealloc];
}

- (BOOL) useBufferedWindow
{
  return YES;
}

- (NSTimeInterval) animationDelayTime
{
  return 1.0 / FPS;
}

// InnerSpace: we put the changes on the screen ourselves
- (BOOL) flushesItself
{
  return YES;
}

#pragma mark - The icons as X pictures

// Set up the off-screen pixmap of the window; NO without XRender
- (BOOL) setUpX
{
  GSDisplayServer *server = GSCurrentServer();
  Display *d = (Display *)[server serverDevice];
  XWindowAttributes wa;
  XRenderPictFormat *fmt;
  XRenderColor black = {0, 0, 0, 0xffff};
  int eb, erb;

  [self freeX];
  if (d == NULL || !XRenderQueryExtension(d, &eb, &erb))
    return NO;
  xwin = (unsigned long)[server windowDevice: [[self window] windowNumber]];
  if (xwin == 0 || !XGetWindowAttributes(d, (Window)xwin, &wa))
    return NO;
  fmt = XRenderFindVisualFormat(d, wa.visual);
  if (fmt == NULL)
    return NO;

  dpy = d;
  width = wa.width;
  height = wa.height;
  scale = width / NSWidth([self bounds]);
  back = XCreatePixmap(d, (Window)xwin, width, height, wa.depth);
  backPic = XRenderCreatePicture(d, back, fmt, 0, NULL);
  gc = XCreateGC(d, back, 0, NULL);
  XRenderFillRectangle(d, PictOpSrc, backPic, &black, 0, 0, width, height);
  XCopyArea(d, back, (Window)xwin, (GC)gc, 0, 0, width, height, 0, 0);
  if (pictures == NULL)
    pictures = NSCreateMapTable(NSIntegerMapKeyCallBacks, NSIntegerMapValueCallBacks, 64);
  useX = YES;
  return YES;
}

// The icon's largest bitmap as premultiplied ARGB32 pixels (malloc'ed),
// NULL if it has none
static unsigned int *iconPixels(NSImage *image, int *w, int *h)
{
  NSEnumerator *e = [[image representations] objectEnumerator];
  NSBitmapImageRep *rep = nil;
  NSImageRep *r;
  unsigned int *argb;
  unsigned char *data;
  int x, y, spp, bpr;
  BOOL alpha, premultiplied, fast;

  while ((r = [e nextObject]) != nil)
    {
      if ([r isKindOfClass: [NSBitmapImageRep class]]
          && (rep == nil || [r pixelsWide] > [rep pixelsWide]))
        rep = (NSBitmapImageRep *)r;
    }
  if (rep == nil)
    {
      NSData *tiff = [image TIFFRepresentation];
      if (tiff != nil)
        rep = [NSBitmapImageRep imageRepWithData: tiff];
    }
  if (rep == nil || [rep pixelsWide] <= 0 || [rep pixelsHigh] <= 0)
    return NULL;

  *w = [rep pixelsWide];
  *h = [rep pixelsHigh];
  argb = malloc(*w * *h * 4);
  data = [rep bitmapData];
  spp = [rep samplesPerPixel];
  bpr = [rep bytesPerRow];
  alpha = [rep hasAlpha];
  premultiplied = !([rep bitmapFormat] & NSAlphaNonpremultipliedBitmapFormat);
  fast = (data != NULL && [rep bitsPerSample] == 8 && ![rep isPlanar]
          && !([rep bitmapFormat] & NSAlphaFirstBitmapFormat)
          && [rep bitsPerPixel] == spp * 8
          && (spp == 4 || spp == 3 || spp == 2 || spp == 1));

  for (y = 0; y < *h; y++)
    for (x = 0; x < *w; x++)
      {
        unsigned int a, rr, g, b;

        if (fast)
          {
            unsigned char *p = data + y * bpr + x * spp;
            if (spp >= 3)
              {
                rr = p[0]; g = p[1]; b = p[2];
                a = (spp == 4) ? p[3] : 255;
              }
            else
              {
                rr = g = b = p[0];
                a = (spp == 2) ? p[1] : 255;
              }
            if (!alpha)
              a = 255;
            if (!premultiplied || !alpha)
              {
                rr = rr * a / 255; g = g * a / 255; b = b * a / 255;
              }
          }
        else
          {
            NSColor *c = [[rep colorAtX: x y: y]
                           colorUsingColorSpaceName: NSDeviceRGBColorSpace];
            CGFloat fr = 0, fg = 0, fb = 0, fa = 1;
            [c getRed: &fr green: &fg blue: &fb alpha: &fa];
            a = fa * 255; rr = fr * fa * 255; g = fg * fa * 255; b = fb * fa * 255;
          }
        argb[y * *w + x] = (a << 24) | (rr << 16) | (g << 8) | b;
      }
  return argb;
}

// The icon at a size (in pixels) as an ARGB picture: its bitmap sent to the
// X server once, scaled there to each size once
- (Picture) pictureOf: (int)icon pixels: (int)px
{
  Display *d = (Display *)dpy;
  uintptr_t key = (uintptr_t)icon * 1024 + px;
  Picture pic = (Picture)(uintptr_t)NSMapGet(pictures, (void *)key);
  XRenderPictFormat *argbFormat = XRenderFindStandardFormat(d, PictStandardARGB32);
  Picture src;
  Pixmap pm;

  if (pic)
    return pic;

  // the original, at key icon * 1024 + 0
  src = (Picture)(uintptr_t)NSMapGet(pictures, (void *)((uintptr_t)icon * 1024));
  if (!src)
    {
      int w = 0, h = 0;
      unsigned int *argb = iconPixels([icons objectAtIndex: icon], &w, &h);
      XImage *xi;
      GC pgc;

      if (argb == NULL)
        {
          w = h = 1;
          argb = calloc(1, 4);  // nothing to show: transparent
        }
      pm = XCreatePixmap(d, (Window)xwin, w, h, 32);
      pgc = XCreateGC(d, pm, 0, NULL);
      xi = XCreateImage(d, NULL, 32, ZPixmap, 0, (char *)argb, w, h, 32, 0);
      XPutImage(d, pm, pgc, xi, 0, 0, 0, 0, w, h);
      XDestroyImage(xi);  // frees argb
      XFreeGC(d, pgc);
      src = XRenderCreatePicture(d, pm, argbFormat, 0, NULL);
      XFreePixmap(d, pm);  // the picture keeps it
      // remember the size in the transform below: a scale factor per size
      NSMapInsert(pictures, (void *)((uintptr_t)icon * 1024), (void *)(uintptr_t)src);
      NSMapInsert(pictures, (void *)((uintptr_t)icon * 1024 + 1023),
                  (void *)(uintptr_t)(w > 0 ? w : 1));
    }

  // scaled into a picture of px x px
  {
    int w = (int)(uintptr_t)NSMapGet(pictures, (void *)((uintptr_t)icon * 1024 + 1023));
    double f = (double)w / px;
    XTransform t = {{{XDoubleToFixed(f), 0, 0},
                     {0, XDoubleToFixed(f), 0},
                     {0, 0, XDoubleToFixed(1)}}};

    pm = XCreatePixmap(d, (Window)xwin, px, px, 32);
    pic = XRenderCreatePicture(d, pm, argbFormat, 0, NULL);
    XFreePixmap(d, pm);
    {
      XRenderColor clear = {0, 0, 0, 0};
      XRenderFillRectangle(d, PictOpSrc, pic, &clear, 0, 0, px, px);
    }
    XRenderSetPictureTransform(d, src, &t);
    XRenderSetPictureFilter(d, src, (f > 1.5) ? FilterBest : FilterBilinear, NULL, 0);
    XRenderComposite(d, PictOpOver, src, None, pic, 0, 0, 0, 0, 0, 0, px, px);
    NSMapInsert(pictures, (void *)key, (void *)(uintptr_t)pic);
  }
  return pic;
}

#pragma mark - AppKit drawing (without XRender)

- (NSImage *) image: (int)icon size: (int)size
{
  NSString *key = [NSString stringWithFormat: @"%d-%d", icon, size];
  NSImage *img = [scaled objectForKey: key];

  if (img == nil)
    {
      img = [[NSImage alloc] initWithSize: NSMakeSize(size, size)];
      [img lockFocus];
      [[icons objectAtIndex: icon] drawInRect: NSMakeRect(0, 0, size, size)
                                     fromRect: NSZeroRect
                                    operation: NSCompositeSourceOver
                                     fraction: 1.0];
      [img unlockFocus];
      if (scaled == nil)
        scaled = [[NSMutableDictionary alloc] init];
      [scaled setObject: img forKey: key];
      RELEASE(img);
    }
  return img;
}

#pragma mark - The flight

// A sprite entering from the right edge or the top edge (anywhere on the
// screen at the start).  depth < 0: keep the size.
- (void) launch: (FDSprite *)s anywhere: (BOOL)anywhere
{
  NSRect b = [self bounds];

  if (!anywhere)
    {
      // keeps its size: the sprites stay sorted by depth
    }
  else
    {
      s->size = 40 + 8 * (int)(RAND * 7.99);  // 40..96
    }
  s->speed = (1.8 + 4.5 * (s->size - 40) / 56) * 20.0 / FPS;
  s->icon = random() % [icons count];
  s->phase = RAND * 2 * M_PI;
  if (anywhere)
    {
      s->x = RAND * NSWidth(b);
      s->y = RAND * NSHeight(b);
    }
  else if (RAND < NSWidth(b) / (NSWidth(b) + NSHeight(b)))
    {
      s->x = NSMinX(b) + RAND * NSWidth(b) + s->size;
      s->y = NSMaxY(b);
    }
  else
    {
      s->x = NSMaxX(b);
      s->y = NSMinY(b) + RAND * NSHeight(b);
    }
  s->drawn = NSZeroRect;
}

static int bySize(const void *a, const void *b)
{
  float d = ((const FDSprite *)a)->size - ((const FDSprite *)b)->size;
  return (d > 0) - (d < 0);
}

- (void) start
{
  NSRect b = [self bounds];
  int i;

  count = (int)(NSWidth(b) * NSHeight(b) / (230.0 * 230.0));
  if (count < 6) count = 6;
  if (count > FD_MAX_SPRITES) count = FD_MAX_SPRITES;
  if ([icons count] == 0)
    count = 0;
  for (i = 0; i < count; i++)
    [self launch: &sprites[i] anywhere: YES];
  // the far ones first: the near ones fly in front of them
  qsort(sprites, count, sizeof(FDSprite), bySize);
  started = YES;
}

- (void) willEnterScreenSaverMode
{
  started = NO;
}

- (void) drawRect: (NSRect)r
{
  int i;

  [[NSColor blackColor] set];
  NSRectFill(r);
  if (useX && dpy)
    {
      // an expose: show the off-screen picture again
      XCopyArea((Display *)dpy, back, (Window)xwin, (GC)gc, 0, 0, width, height, 0, 0);
      XFlush((Display *)dpy);
    }
  else
    {
      for (i = 0; i < count; i++)
        sprites[i].drawn = NSZeroRect;
    }
}

// a rectangle in points (origin lower left) in pixels (origin upper left)
- (XRectangle) pixels: (NSRect)r
{
  XRectangle x;
  float x0 = floorf(NSMinX(r) * scale), x1 = ceilf(NSMaxX(r) * scale);
  float y0 = floorf((NSHeight([self bounds]) - NSMaxY(r)) * scale);
  float y1 = ceilf((NSHeight([self bounds]) - NSMinY(r)) * scale);

  if (x0 < 0) x0 = 0;
  if (y0 < 0) y0 = 0;
  if (x1 > width) x1 = width;
  if (y1 > height) y1 = height;
  x.x = x0;
  x.y = y0;
  x.width = (x1 > x0) ? x1 - x0 : 0;
  x.height = (y1 > y0) ? y1 - y0 : 0;
  return x;
}

- (void) oneStep
{
  NSRect dirty[FD_MAX_SPRITES];
  XRenderColor black = {0, 0, 0, 0xffff};
  int i, j, n;

  if (!started)
    {
      [[NSColor blackColor] set];
      NSRectFill([self bounds]);
      [[self window] flushWindow];
      [self setUpX];
      [self start];
    }

  // erase all, then draw all (in the order of the depth)
  if (!useX)
    [[NSColor blackColor] set];
  for (i = 0; i < count; i++)
    {
      dirty[i] = sprites[i].drawn;
      if (NSIsEmptyRect(sprites[i].drawn))
        continue;
      if (useX)
        {
          XRectangle p = [self pixels: sprites[i].drawn];
          XRenderFillRectangle((Display *)dpy, PictOpSrc, backPic, &black,
                               p.x, p.y, p.width, p.height);
        }
      else
        NSRectFill(sprites[i].drawn);
    }

  for (i = 0; i < count; i++)
    {
      FDSprite *s = &sprites[i];
      NSRect r;

      s->x -= s->speed;
      s->y -= s->speed * 0.55;
      s->phase += 0.18 * 20.0 / FPS;
      if (s->x + s->size < 0 || s->y + s->size + 8 < 0)
        [self launch: s anywhere: NO];
      r = NSMakeRect(floorf(s->x), floorf(s->y + 4 * sinf(s->phase)), s->size, s->size);
      if (useX)
        {
          int px = (int)lroundf(s->size * scale);
          float top = (NSHeight([self bounds]) - NSMaxY(r)) * scale;
          XRenderComposite((Display *)dpy, PictOpOver, [self pictureOf: s->icon pixels: px],
                           None, backPic, 0, 0, 0, 0,
                           (int)floorf(NSMinX(r) * scale), (int)floorf(top), px, px);
        }
      else
        [[self image: s->icon size: (int)s->size] drawAtPoint: r.origin
                                                     fromRect: NSZeroRect
                                                    operation: NSCompositeSourceOver
                                                     fraction: 1.0];
      s->drawn = NSInsetRect(r, -1, -1);
      dirty[i] = NSIsEmptyRect(dirty[i]) ? s->drawn : NSUnionRect(dirty[i], s->drawn);
    }

  // to the screen: where they were and are now (overlapping ones merged)
  n = count;
  for (i = 0; i < n; i++)
    for (j = i + 1; j < n; j++)
      {
        NSRect u = NSUnionRect(dirty[i], dirty[j]);
        float a = NSWidth(dirty[i]) * NSHeight(dirty[i])
          + NSWidth(dirty[j]) * NSHeight(dirty[j]);
        if (NSWidth(u) * NSHeight(u) <= a * 1.3)
          {
            dirty[i] = u;
            dirty[j] = dirty[--n];
            j = i;  // again with the larger one
          }
      }
  if (useX)
    {
      for (i = 0; i < n; i++)
        {
          XRectangle p = [self pixels: dirty[i]];
          if (p.width && p.height)
            XCopyArea((Display *)dpy, back, (Window)xwin, (GC)gc,
                      p.x, p.y, p.width, p.height, p.x, p.y);
        }
      XFlush((Display *)dpy);
    }
  else
    {
      GSDisplayServer *server = GSCurrentServer();
      int win = [[self window] windowNumber];

      for (i = 0; i < n; i++)
        [server flushwindowrect: [self convertRect: dirty[i] toView: nil] : win];
    }
}

@end
