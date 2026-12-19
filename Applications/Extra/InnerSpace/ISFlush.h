/*
  ISFlush.h - for the InnerSpace modules of NEXTSPACE-J
  A module that answers YES to -flushesItself puts on the screen only the
  parts it changed, so a full screen is not copied each frame.
*/

#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSDisplayServer.h>

/* the parts of the view (its coordinates) changed in this frame */
static inline void ISFlushRects(NSView *view, const NSRect *rects, int count)
{
  NSWindow *w = [view window];
  NSRect bounds = [view bounds];

  if (w == nil || [w windowNumber] <= 0)
    return;
  [[NSGraphicsContext currentContext] flushGraphics];
  for (int i = 0; i < count; i++) {
    NSRect r = NSIntersectionRect(NSInsetRect(rects[i], -3, -3), bounds);
    if (NSIsEmptyRect(r))
      continue;
    r = [view convertRect:NSIntegralRect(r) toView:nil];
    [GSCurrentServer() flushwindowrect:r :[w windowNumber]];
  }
}

static inline void ISFlushRect(NSView *view, NSRect rect)
{
  ISFlushRects(view, &rect, 1);
}

/* the rectangle around a list of points */
static inline NSRect ISBoundsOfPoints(const NSPoint *p, int n)
{
  if (n <= 0) return NSZeroRect;
  CGFloat x0 = p[0].x, x1 = p[0].x, y0 = p[0].y, y1 = p[0].y;
  for (int i = 1; i < n; i++) {
    x0 = MIN(x0, p[i].x); x1 = MAX(x1, p[i].x);
    y0 = MIN(y0, p[i].y); y1 = MAX(y1, p[i].y);
  }
  return NSMakeRect(x0, y0, x1 - x0, y1 - y0);
}
