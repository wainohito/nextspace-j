/* -*- mode:ObjC -*-
   XGServer - X11 Server Class

   Copyright (C) 1998-2015 Free Software Foundation, Inc.

   Written by:  Adam Fedor <fedor@gnu.org>
   Date: Mar 2002

   This file is part of the GNU Objective C User Interface Library.

   This library is free software; you can redistribute it and/or
   modify it under the terms of the GNU Lesser General Public
   License as published by the Free Software Foundation; either
   version 2 of the License, or (at your option) any later version.

   This library is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU
   Lesser General Public License for more details.

   You should have received a copy of the GNU Lesser General Public
   License along with this library; see the file COPYING.LIB.
   If not, see <http://www.gnu.org/licenses/> or write to the
   Free Software Foundation, 51 Franklin Street, Fifth Floor,
   Boston, MA 02110-1301, USA.
*/

#include <AppKit/AppKitExceptions.h>
#include <AppKit/NSApplication.h>
#include <AppKit/NSAttributedString.h>
#include <AppKit/NSFont.h>
#include <AppKit/NSView.h>
#include <AppKit/NSWindow.h>
#include <Foundation/NSArray.h>
#include <Foundation/NSConnection.h>
#include <Foundation/NSData.h>
#include <Foundation/NSDebug.h>
#include <Foundation/NSDictionary.h>
#include <Foundation/NSDistributedNotificationCenter.h>
#include <Foundation/NSException.h>
#include <Foundation/NSRunLoop.h>
#include <Foundation/NSString.h>
#include <Foundation/NSUserDefaults.h>
#include <Foundation/NSValue.h>

#include <wraster.h>

#include "config.h"

#import "XGInputServer.h"
#import "XGServerWindow.h"
#import "XGServer.h"
#import "XGScreenContext.h"

#include <signal.h>
#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <unistd.h>

/* Terminate cleanly if we get a signal to do so.

   A signal handler may only call async-signal-safe functions, so it must
   not send Objective-C messages (they may allocate memory, take locks and
   run arbitrary application code).  The handler only writes one byte to a
   "self-pipe"; the read end of the pipe is watched by the run loop and
   -[NSApplication terminate:] is called from there, in the normal flow
   of the main thread. */
static int termPipe[2] = {-1, -1};
static volatile sig_atomic_t termWatching = 0;
static volatile sig_atomic_t termPending = 0;

static void terminate(int sig)
{
  int savedErrno = errno;
  char c = (char)sig;

  if (termWatching == 0 || termPending != 0) {
    /* Nobody reads the pipe yet, or the previous request has not been
       handled (the main thread is busy): fall back to the default action. */
    signal(sig, SIG_DFL);
    raise(sig);
    errno = savedErrno;
    return;
  }
  termPending = 1;
  if (write(termPipe[1], &c, 1) < 0) {
    signal(sig, SIG_DFL);
    raise(sig);
  }
  errno = savedErrno;
}

@interface GSTerminateSignalWatcher : NSObject <RunLoopEvents>
+ (void)watchInMode:(NSString *)mode;
@end

@implementation GSTerminateSignalWatcher

static GSTerminateSignalWatcher *termWatcher = nil;

+ (void)watchInMode:(NSString *)mode
{
  if (termPipe[0] < 0) {
    return;
  }
  if (termWatcher == nil) {
    termWatcher = [GSTerminateSignalWatcher new];
  }
  [[NSRunLoop currentRunLoop] addEvent:(void *)(gsaddr)termPipe[0]
                                  type:ET_RDESC
                               watcher:termWatcher
                               forMode:mode];
  termWatching = 1;
}

- (void)receivedEvent:(void *)data
                 type:(RunLoopEventType)type
                extra:(void *)extra
              forMode:(NSString *)mode
{
  char buf[16];

  while (read(termPipe[0], buf, sizeof(buf)) > 0)
    ;
  termPending = 0;

  if (nil != NSApp) {
    [NSApp terminate:NSApp];
  } else {
    exit(1);
  }
}

@end

static void setupTerminateSignals(void)
{
  struct sigaction sa;
  int i;

  if (termPipe[0] < 0) {
    if (pipe(termPipe) != 0) {
      termPipe[0] = termPipe[1] = -1;
    } else {
      for (i = 0; i < 2; i++) {
        fcntl(termPipe[i], F_SETFL, fcntl(termPipe[i], F_GETFL) | O_NONBLOCK);
        fcntl(termPipe[i], F_SETFD, FD_CLOEXEC);
      }
    }
  }

  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = terminate;
  sigemptyset(&sa.sa_mask);
  sa.sa_flags = SA_RESTART;
  sigaction(SIGTERM, &sa, NULL);
  sigaction(SIGINT, &sa, NULL);
}

#ifdef HAVE_GLX
#include "x11/XGOpenGL.h"
#endif

#ifdef HAVE_XRANDR
#include <X11/extensions/Xrandr.h>
#endif

#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/keysym.h>

extern int XGErrorHandler(Display *display, XErrorEvent *err);

static NSString *_parse_display_name(NSString *name, int *dn, int *sn)
{
  int d, s;
  NSString *host;
  NSArray *a;

  host = @"";
  d = s = 0;
  a = [name componentsSeparatedByString:@":"];
  if (name == nil) {
    NSLog(@"X DISPLAY environment variable not set,"
          @" assuming local X server (DISPLAY=:0.0)");
  } else if ([name hasPrefix:@":"] == YES) {
    int bnum;
    bnum = sscanf([name cString], ":%d.%d", &d, &s);
    if (bnum == 1)
      s = 0;
    if (bnum < 1)
      d = 0;
  } else if ([a count] != 2) {
    NSLog(@"X DISPLAY environment variable has bad format,"
          @" assuming local X server (DISPLAY=:0.0)");
  } else {
    int bnum;
    NSString *dnum;
    host = [a objectAtIndex:0];
    dnum = [a lastObject];
    bnum = sscanf([dnum cString], "%d.%d", &d, &s);
    if (bnum == 1)
      s = 0;
    if (bnum < 1)
      d = 0;
  }
  if (dn)
    *dn = d;
  if (sn)
    *sn = s;
  return host;
}

@interface XGServer (EventOps)
- (void)setupRunLoopInputSourcesForMode:(NSString *)mode;
@end


/**
   <unit>
   <heading>XGServer</heading>

   <p> XGServer is a concrete subclass of GSDisplayServer that handles
   X-Window client communications. The class is broken into four sections.
   The main class handles setting up and closing down the display, as well
   as providing wrapper methods to access display and screen pointers. The
   WindowOps category handles window creating, display, movement, and
   other functions detailed in the GSDisplayServer(WindowOps) category.
   The EventOps category handles events received from X-Windows and the
   window manager. It implements the methods defined in the
   GSDisplayServer(EventOps) category. The last section
   </unit>
*/
@implementation XGServer

/* Initialize AppKit backend */
+ (void)initializeBackend
{
  NSDebugLog(@"Initializing GNUstep x11 backend.\n");
  [GSDisplayServer setDefaultServerClass:[XGServer class]];
  setupTerminateSignals();
}

/**
   Returns a pointer to the current X-Windows display variable for
   the current context.
*/
+ (Display *)xDisplay
{
  return [(XGServer *)GSCurrentServer() xDisplay];
}

- (id)_initXContext
{
  int screen_id, display_id;
  NSString *display_name;

  display_name = [server_info objectForKey:GSDisplayName];
  if (display_name == nil) {
    NSString *host = [[NSUserDefaults standardUserDefaults] stringForKey:@"NSHost"];
    NSString *dn = [server_info objectForKey:GSDisplayNumber];
    NSString *sn = [server_info objectForKey:GSScreenNumber];

    if (dn || sn) {
      if (dn == NULL)
        dn = @"0";
      if (sn == NULL)
        sn = @"0";
      if (host == nil)
        host = @"";
      display_name = [NSString stringWithFormat:@"%@:%@.%@", host, dn, sn];
    } else if ((host != nil) && ([host isEqual:@""] == NO)) {
      /**
       * If the NSHost default told us to display somewhere, we need
       * to generate a display name for X from the host name and the
       * default display and screen numbers (zero).
       */
      display_name = [NSString stringWithFormat:@"%@:0.0", host];
    }
  }

  XInitThreads();

  if (display_name) {
    dpy = XOpenDisplay([display_name cString]);
  } else {
    dpy = XOpenDisplay(NULL);
    display_name = [NSString stringWithCString:XDisplayName(NULL)];
  }

  if (dpy == NULL) {
    char *dname = XDisplayName([display_name cString]);
    [NSException raise:NSWindowServerCommunicationException
                format:@"Unable to connect to X Server `%s'", dname];
  }

  /* Parse display information */
  _parse_display_name(display_name, &display_id, &screen_id);
  NSDebugLog(@"Opened display %@, display %d screen %d", display_name, display_id, screen_id);
  [server_info setObject:display_name forKey:GSDisplayName];
  [server_info setObject:[NSNumber numberWithInt:display_id] forKey:GSDisplayNumber];
  [server_info setObject:[NSNumber numberWithInt:screen_id] forKey:GSScreenNumber];

  /* Setup screen*/
  if (screenList == NULL)
    screenList = NSCreateMapTable(NSIntMapKeyCallBacks, NSObjectMapValueCallBacks, 20);

  defScreen = screen_id;

  /* Enumerate monitors */
  if (monitors == NULL)
    [self screenList];

  XSetErrorHandler(XGErrorHandler);

#ifdef HAVE_X11_EXTENSIONS_SYNC_H
  {
    int xsync_evbase, xsync_errbase;
    int major, minor;
    if (XSyncQueryExtension(dpy, &xsync_evbase, &xsync_errbase))
      XSyncInitialize(dpy, &major, &minor);
  }
#endif

  if (GSDebugSet(@"XSynchronize") == YES)
    XSynchronize(dpy, True);

  [self _setupRootWindow];
  inputServer = [[XGInputServer allocWithZone:[self zone]] initWithDelegate:nil
                                                                     display:dpy
                                                                        name:@"XIM"];

#ifdef HAVE_XRANDR
  XRRQueryExtension(dpy, &randrEventBase, &randrErrorBase);
  XRRSelectInput(dpy, RootWindow(dpy, defScreen), RRScreenChangeNotifyMask);
#endif
  return self;
}

/**
   Opens the X display (using a helper method) and sets up basic
   display mechanisms, such as visuals and colormaps.
*/
- (id)initWithAttributes:(NSDictionary *)info
{
  [super initWithAttributes:info];
  [self _initXContext];

  [self setupRunLoopInputSourcesForMode:NSDefaultRunLoopMode];
  [self setupRunLoopInputSourcesForMode:NSConnectionReplyMode];
  [self setupRunLoopInputSourcesForMode:NSModalPanelRunLoopMode];
  [self setupRunLoopInputSourcesForMode:NSEventTrackingRunLoopMode];

  [GSTerminateSignalWatcher watchInMode:NSDefaultRunLoopMode];
  [GSTerminateSignalWatcher watchInMode:NSModalPanelRunLoopMode];
  [GSTerminateSignalWatcher watchInMode:NSEventTrackingRunLoopMode];
  return self;
}

/**
   Closes all X resources, the X display and dealloc other ivars.
*/
- (void)dealloc
{
  NSDebugLog(@"Destroying X11 Server");
  [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
  DESTROY(inputServer);
  [self _destroyServerWindows];
  NSFreeMapTable(screenList);
  if (monitors != NULL) {
    NSZoneFree([self zone], monitors);
  }
  XCloseDisplay(dpy);
  [super dealloc];
}

/**
  Returns a pointer to the X windows display variable
*/
- (Display *)xDisplay
{
  return dpy;
}

/**
   Returns the root window of the display
*/
- (Window)xDisplayRootWindow;
{
  return RootWindow(dpy, defScreen);
}

/**
   Returns the application root window, which is used for many things
   such as window hints
*/
- (Window)xAppRootWindow
{
  return generic.appRootWindow;
}

- (NSSize)xScreenSize
{
  return xScreenSize;
}

- (XGScreenContext *)_defaultScreenContext
{
  XGScreenContext *screenCtxt;

  screenCtxt = NSMapGet(screenList, (void *)(uintptr_t)defScreen);
  if (screenCtxt == NULL) {
    screenCtxt = [[XGScreenContext alloc] initForDisplay:dpy screen:defScreen];
    NSMapInsert(screenList, (void *)(uintptr_t)defScreen, (void *)screenCtxt);
    RELEASE(screenCtxt);
  }

  return screenCtxt;
}

/**
   Returns a pointer to a structure which describes aspects of the
   X windows display
*/
- (void *)screenRContext
{
  return [[self _defaultScreenContext] context];
}

- (Visual *)screenVisual
{
  return [[self _defaultScreenContext] context]->visual;
}

- (int)screenDepth
{
  return [[self _defaultScreenContext] context]->depth;
}

/**
   Returns the XGDrawMechanism, which roughly describes the depth of
   the screen and how pixels should be drawn to the screen for maximum
   speed.
*/
- (XGDrawMechanism)screenDrawMechanism
{
  return [[self _defaultScreenContext] drawMechanism];
}

// Could use NSSwapInt() instead
static unsigned int flip_bytes32(unsigned int i)
{
  return ((i >> 24) & 0xff) | ((i >> 8) & 0xff00) | ((i << 8) & 0xff0000) |
         ((i << 24) & 0xff000000);
}

static unsigned int flip_bytes16(unsigned int i) { return ((i >> 8) & 0xff) | ((i << 8) & 0xff00); }

static int byte_order(void)
{
  union {
    unsigned int i;
    char c;
  } foo;
  foo.i = 1;
  return foo.c != 1;
}

/**
 * Used by the art backend to determine the drawing mechanism.
 */
- (void)getForScreen:(int)screen_id
         pixelFormat:(int *)bpp_number
               masks:(int *)red_mask
                    :(int *)green_mask
                    :(int *)blue_mask
{
  Visual *visual;
  XImage *i;
  int bpp;
  RContext *context;

  // Better to get the used visual from the context.
  context = [self screenRContext];
  visual = context->visual;
  bpp = context->depth;

  i = XCreateImage(dpy, visual, bpp, ZPixmap, 0, NULL, 8, 8, 8, 0);
  bpp = i->bits_per_pixel;
  XDestroyImage(i);

  *red_mask = visual->red_mask;
  *green_mask = visual->green_mask;
  *blue_mask = visual->blue_mask;
  *bpp_number = bpp;

  /* If the server doesn't have the same endianness as we do, we need
     to flip the masks around (well, at least sometimes; not sure
     what'll really happen for 15/16bpp modes).  */
  {
    int us = byte_order();          /* True iff we're big-endian.  */
    int them = ImageByteOrder(dpy); /* True iff the server is big-endian.  */

    if (us != them) {
      if ((bpp == 32) || (bpp == 24)) {
        *red_mask = flip_bytes32(*red_mask);
        *green_mask = flip_bytes32(*green_mask);
        *blue_mask = flip_bytes32(*blue_mask);
      } else if (bpp == 16) {
        *red_mask = flip_bytes16(*red_mask);
        *green_mask = flip_bytes16(*green_mask);
        *blue_mask = flip_bytes16(*blue_mask);
      }
    }
  }
}

/**
   Returns the closest color in the current colormap to the indicated
   X color
*/
- (XColor)xColorFromColor:(XColor)color
{
  Status ret;
  RColor rcolor;
  RContext *context = [self screenRContext];
  XAllocColor(dpy, context->cmap, &color);
  rcolor.red = color.red / 256;
  rcolor.green = color.green / 256;
  rcolor.blue = color.blue / 256;
  ret = RGetClosestXColor(context, &rcolor, &color);
  if (ret == False) {
    NSLog(@"Failed to alloc color (%d,%d,%d)\n", (int)rcolor.red, (int)rcolor.green,
          (int)rcolor.blue);
  }
  return color;
}

/**
  Wait for all contexts to finish processing. Only used with XDPS graphics.
*/
+ (void)waitAllContexts
{
  if ([[GSCurrentContext() class] respondsToSelector:@selector(waitAllContexts)])
    [[GSCurrentContext() class] waitAllContexts];
}

- (void)beep
{
  XBell(dpy, 0);
}

- glContextClass
{
#ifdef HAVE_GLX
  return [XGGLContext class];
#else
  return nil;
#endif
}

- glPixelFormatClass
{
#ifdef HAVE_GLX
  return [XGGLPixelFormat class];
#else
  return nil;
#endif
}

@end

@implementation XGServer (InputMethod)
- (NSString *)inputMethodStyle
{
  return inputServer ? [(XGInputServer *)inputServer inputMethodStyle] : (NSString *)nil;
}

- (NSString *)fontSize:(int *)size
{
  return inputServer ? [(XGInputServer *)inputServer fontSize:size] : (NSString *)nil;
}

- (BOOL)clientWindowRect:(NSRect *)rect
{
  return inputServer ? [(XGInputServer *)inputServer clientWindowRect:rect] : NO;
}

- (BOOL)statusArea:(NSRect *)rect
{
  return inputServer ? [(XGInputServer *)inputServer statusArea:rect] : NO;
}

- (BOOL)preeditArea:(NSRect *)rect
{
  return inputServer ? [(XGInputServer *)inputServer preeditArea:rect] : NO;
}

- (BOOL)preeditSpot:(NSPoint *)p
{
  return inputServer ? [(XGInputServer *)inputServer preeditSpot:p] : NO;
}

- (BOOL)setStatusArea:(NSRect *)rect
{
  return inputServer ? [(XGInputServer *)inputServer setStatusArea:rect] : NO;
}

- (BOOL)setPreeditArea:(NSRect *)rect
{
  return inputServer ? [(XGInputServer *)inputServer setPreeditArea:rect] : NO;
}

- (BOOL)setPreeditSpot:(NSPoint *)p
{
  return inputServer ? [(XGInputServer *)inputServer setPreeditSpot:p] : NO;
}

@end  // XGServer (InputMethod)

//==== Additional code for NSTextView =========================================
//
//  WARNING  This section is not genuine part of the XGServer implementation.
//  -------
//
//  The methods implemented in this section override some of the internal
//  methods defined in NSTextView so that the class can support input methods
//  (XIM) in cooperation with XGServer.
//
//  Note that the orverriding is done by defining the methods in a category,
//  the name of which is not explicitly mentioned in NSTextView.h; the
//  category is called 'InputMethod'.
//

#include <AppKit/NSClipView.h>
#include <AppKit/NSTextView.h>

#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"
#endif

@implementation NSTextView (InputMethod)

- (void)_updateInputMethodState
{
  NSRect frame;
  int font_size;
  NSRect status_area;
  NSRect preedit_area;
  id displayServer = (XGServer *)GSCurrentServer();

  if (![displayServer respondsToSelector:@selector(inputMethodStyle)])
    return;

  if (![displayServer fontSize:&font_size])
    return;

  if ([[self superview] isKindOfClass:[NSClipView class]])
    frame = [[self superview] frame];
  else
    frame = [self frame];

  status_area.size.width = 2 * font_size;
  status_area.size.height = font_size + 2;
  status_area.origin.x = 0;
  status_area.origin.y = frame.size.height - status_area.size.height;

  if ([[displayServer inputMethodStyle] isEqual:@"OverTheSpot"]) {
    preedit_area.origin.x = 0;
    preedit_area.origin.y = 0;
    preedit_area.size.width = frame.size.width;
    preedit_area.size.height = status_area.size.height;

    // Don't send XNArea for OverTheSpot: fcitx5 would anchor the preedit
    // to the area's origin instead of the spot location.
    (void)preedit_area;
  } else if ([[displayServer inputMethodStyle] isEqual:@"OffTheSpot"]) {
    preedit_area.origin.x = status_area.size.width + 2;
    preedit_area.origin.y = status_area.origin.y;
    preedit_area.size.width = frame.origin.x + frame.size.width - preedit_area.origin.x;
    preedit_area.size.height = status_area.size.height;

    [displayServer setStatusArea:&status_area];
    [displayServer setPreeditArea:&preedit_area];
  } else {
    // Do nothing for the RootWindow style.
  }
}

- (void)_updateInputMethodWithInsertionPoint:(NSPoint)insertionPoint
{
  id displayServer = (XGServer *)GSCurrentServer();
  NSWindow *window = [self window];
  NSRect ipRect;
  NSRect baseRect;
  NSPoint p;
  CGFloat scale;

  if (window == nil || ![displayServer respondsToSelector:@selector(inputMethodStyle)])
    return;
  if (![[displayServer inputMethodStyle] isEqual:@"OverTheSpot"] &&
      ![[displayServer inputMethodStyle] isEqual:@"OnTheSpot"])
    return;

  // Insertion point rectangle in the text view's (flipped) coordinates.
  ipRect = _insertionPointRect;
  ipRect.origin = insertionPoint;
  if (ipRect.size.height < 1) {
    int font_size = 12;
    [displayServer fontSize:&font_size];
    ipRect.size.height = font_size;
  }

  // Text view -> window base coordinates (origin bottom-left).  The XIC's
  // client window is the X window backing this NSWindow, whose origin is the
  // window's top-left corner, so only a vertical flip is needed.  The spot
  // is placed at the bottom of the insertion point (baseline-ish).
  // Window base coordinates are pixels, like the X window and the spot.
  baseRect = [self convertRect:ipRect toView:nil];
  // Font metrics are points: at a scale factor (GSScaleFactor) they are
  // drawn bigger.
  scale = [window userSpaceScaleFactor];
  if (scale <= 0)
    scale = 1.0;
  {
    // Window base coordinates -> X client window coordinates.  This is the
    // inverse of -[XGServer _XWinRectToOSWinRect:for:]: the NSWindow frame
    // includes WM decoration offsets which the X window does not.
    gswindow_device_t *windev = [XGServer _windowWithTag:[window windowNumber]];
    float l = 0, r = 0, t = 0, b = 0;

    if (windev == NULL)
      return;
    [displayServer styleoffsets:&l:&r:&t:&b:windev->win_attrs.window_style:windev->ident];
    p.x = NSMinX(baseRect) - l;
    p.y = NSHeight(windev->xframe) - (NSMinY(baseRect) - b);
  }
  {
    // Like xterm, put the spot on the text baseline rather than the bottom
    // of the line.  GSXIMSpotYOffset (pixels, + = down) allows fine tuning.
    NSFont *font = [[self typingAttributes] objectForKey:NSFontAttributeName];
    if (font == nil)
      font = [self font];
    if (font != nil)
      p.y += [font descender] * scale;  // descender is negative (points)
    p.y += [[NSUserDefaults standardUserDefaults] floatForKey:@"GSXIMSpotYOffset"];
  }

  if (getenv("GS_XIM_DEBUG"))
    NSLog(@"XIM spot: ip=%@ base=%@ -> %@", NSStringFromPoint(insertionPoint),
          NSStringFromRect(baseRect), NSStringFromPoint(p));
  [displayServer setPreeditSpot:&p];
}

@end  // NSTextView

#if defined(__clang__)
#pragma clang diagnostic pop
#endif
//==== End: Additional Code for NSTextView ====================================
