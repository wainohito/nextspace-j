#import "VideoView.h"
#import "AppController.h"
#import <GNUstepGUI/GSDisplayServer.h>
#include <X11/Xlib.h>

static Display *xDisplay(void)
{
  return (Display *)[GSCurrentServer() serverDevice];
}

@implementation VideoView

- (void) setController: (id)c
{
  controller = c;
}

- (BOOL) isOpaque
{
  return YES;
}

- (void) drawRect: (NSRect)r
{
  [[NSColor blackColor] set];
  NSRectFill(r);
}

- (unsigned long) xWindow
{
  return xwindow;
}

/* the view's rectangle in X pixels of its window (from Player.app's
   XEmbeddedView: the window's base coordinates are X pixels) */
- (NSRect) nativeRect
{
  NSView *cv = [[self window] contentView];
  NSRect r = [self convertRect: [self bounds] toView: nil];
  NSRect c = [cv convertRect: [cv bounds] toView: nil];
  return NSMakeRect(r.origin.x - c.origin.x, NSMaxY(c) - NSMaxY(r),
                    r.size.width, r.size.height);
}

- (void) viewDidMoveToWindow
{
  NSWindow *w = [self window];
  Display *d = xDisplay();
  Window top;

  if (w == nil || d == NULL)
    return;
  top = (Window)[w windowRef];
  if (top == 0)
    return;
  if (xwindow == 0) {
    int s = DefaultScreen(d);
    xwindow = XCreateSimpleWindow(d, top, 0, 0, 16, 16, 0,
                                  BlackPixel(d, s), BlackPixel(d, s));
  } else {
    XReparentWindow(d, xwindow, top, 0, 0);
  }
  [self placeXWindow];
}

- (void) placeXWindow
{
  Display *d = xDisplay();
  NSRect r;

  if (xwindow == 0 || [self window] == nil || d == NULL)
    return;
  r = [self nativeRect];
  XMoveResizeWindow(d, xwindow, (int)r.origin.x, (int)r.origin.y,
                    r.size.width < 1 ? 1 : (unsigned)r.size.width,
                    r.size.height < 1 ? 1 : (unsigned)r.size.height);
  XMapWindow(d, xwindow);
  XFlush(d);
}

- (void) setFrame: (NSRect)f
{
  [super setFrame: f];
  [self placeXWindow];
}

- (void) setFrameSize: (NSSize)s
{
  [super setFrameSize: s];
  [self placeXWindow];
}

- (void) setFrameOrigin: (NSPoint)p
{
  [super setFrameOrigin: p];
  [self placeXWindow];
}

- (void) resizeWithOldSuperviewSize: (NSSize)s
{
  [super resizeWithOldSuperviewSize: s];
  [self placeXWindow];
}

- (BOOL) acceptsFirstResponder
{
  return YES;
}

/* clicks on the picture reach the GNUstep window (mpv takes no mouse:
   --input-cursor=no): one pauses, two switch full screen */
- (void) mouseDown: (NSEvent *)e
{
  [[self window] makeFirstResponder: self];
  if ([e clickCount] == 2)
    [controller toggleFullScreen: self];
  else if ([e clickCount] == 1)
    [controller togglePause: self];
}

- (void) keyDown: (NSEvent *)e
{
  NSString *c = [e charactersIgnoringModifiers];
  unichar k = [c length] ? [c characterAtIndex: 0] : 0;

  switch (k) {
  case ' ': [controller togglePause: self]; break;
  case 'f': case 'F': [controller toggleFullScreen: self]; break;
  case 0x1b: [controller exitFullScreen: self]; break;
  case NSLeftArrowFunctionKey: [controller seekBack: self]; break;
  case NSRightArrowFunctionKey: [controller seekForward: self]; break;
  default: [super keyDown: e];
  }
}

@end

@implementation FullScreenWindow
- (BOOL) canBecomeKeyWindow { return YES; }
- (BOOL) canBecomeMainWindow { return YES; }
@end
