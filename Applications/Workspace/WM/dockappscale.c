/* dockappscale.c - Window Maker dockapps enlarged to the scaled icon tile
 *
 * NEXTSPACE-J: HiDPI.  See dockappscale.h.
 *
 * The dockapp's icon window is moved into a "holder": an override-redirect
 * window of the tile's size and background, off the screen, so that the
 * dockapp still sees the same parent (ParentRelative backgrounds come out
 * the same) and is laid out as it was in the tile.  The icon window is
 * redirected (Composite, manual): the server keeps drawing it into its own
 * pixmap.  Damage says when it changed; Render draws it enlarged into the
 * tile, clipped to its (enlarged) shape.  The tile has no child window, so
 * the clicks land on the tile: a press over the dockapp is sent (XSendEvent)
 * to the dockapp's deepest window that takes it, at the reduced position,
 * with the motion and the releases that follow; plain pointer motion and
 * crossings are sent as well (hover effects).  Presses with the Command
 * modifier, and presses where the dockapp takes no clicks, are left to the
 * Dock (moving the icon), as before.
 *
 * Enlarging: a 64-pixel dockapp is pixel art (XPM).  It is first doubled
 * with Scale2x, which follows the edges of the pixel art (the digits and the
 * diagonal lines stay sharp instead of blurring), then brought to the tile
 * size by Render (bilinear; nothing to do at a scale of 2).  A dockapp drawn
 * larger than 64 pixels is taken as drawn at twice its size (a GTK 3
 * dockapp started with GDK_SCALE=2, see Applications/Extra/Dockapps/
 * build.sh: icons and text at full resolution) and shrunk to the tile's
 * scale of its size instead.
 */

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/select.h>

#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/Xcomposite.h>
#include <X11/extensions/Xdamage.h>
#include <X11/extensions/Xrender.h>
#include <X11/extensions/shape.h>

#include <core/util.h>
#include <core/log_utils.h>

#include "WM.h"
#include "wcore.h"
#include "screen.h"
#include "defaults.h"
#include "icon.h"
#include "event.h"
#include "dockappscale.h"

#define MOTION_MASKS                                                                  \
  (PointerMotionMask | ButtonMotionMask | Button1MotionMask | Button2MotionMask |     \
   Button3MotionMask | Button4MotionMask | Button5MotionMask)
#define BUTTON_STATE_MASKS (Button1Mask | Button2Mask | Button3Mask | Button4Mask | Button5Mask)

typedef struct WDockappScale {
  WIcon *icon;
  Window icon_win;
  Window holder;       /* off-screen parent of icon_win */
  Window tile;         /* icon->core->window */
  long tile_mask;      /* the tile's event mask before */
  int w, h;            /* icon_win size */
  double scale;
  int ox, oy, sw, sh;  /* the enlarged image in the tile */
  Picture src, dst;
  Damage damage;
  /* enlarging: Scale2x into `big`, drawn by `bigpic` */
  Visual *visual;
  int depth;
  Pixmap big;
  Picture bigpic;
  GC gc;
  Window hover;        /* the dockapp window the pointer was last sent to */
  struct WDockappScale *next;
} WDockappScale;

static WDockappScale *scaled_list = NULL;
static int initialized = 0;
static Bool available = False;
static int damage_event_base = 0;

static int _ignoreXError(Display *d, XErrorEvent *e)
{
  (void)d;
  (void)e;
  return 0;
}

static Bool _initialize(void)
{
  int ev, er, major = 0, minor = 2;

  if (initialized)
    return available;
  initialized = 1;

  available = (XCompositeQueryExtension(dpy, &ev, &er) &&
               XCompositeQueryVersion(dpy, &major, &minor) && (major > 0 || minor >= 2) &&
               XRenderQueryExtension(dpy, &ev, &er) &&
               XDamageQueryExtension(dpy, &damage_event_base, &er));
  if (!available)
    WMLogWarning("dockapps are not enlarged: no Composite, Render or Damage extension");
  return available;
}

static WDockappScale *_scaleForTile(Window w)
{
  for (WDockappScale *ds = scaled_list; ds; ds = ds->next) {
    if (ds->tile == w)
      return ds;
  }
  return NULL;
}

static WDockappScale *_scaleForDamage(Damage d)
{
  for (WDockappScale *ds = scaled_list; ds; ds = ds->next) {
    if (ds->damage == d)
      return ds;
  }
  return NULL;
}

Bool wDockappScaleIsScaled(WIcon *icon)
{
  return (icon && icon->dockapp_scale != NULL);
}

/* The icon window's shape, enlarged and placed in the tile */
static XRectangle *_scaledShape(WDockappScale *ds, int *count)
{
  XRectangle *rects, *out;
  int n = 0, ordering;

  rects = XShapeGetRectangles(dpy, ds->icon_win, ShapeBounding, &n, &ordering);
  if (!rects) {
    /* not shaped (or gone): the whole window */
    out = malloc(sizeof(XRectangle));
    out->x = ds->ox;
    out->y = ds->oy;
    out->width = ds->sw;
    out->height = ds->sh;
    *count = 1;
    return out;
  }
  out = malloc(sizeof(XRectangle) * (n > 0 ? n : 1));
  for (int i = 0; i < n; i++) {
    int x0 = (int)floor(rects[i].x * ds->scale);
    int y0 = (int)floor(rects[i].y * ds->scale);
    int x1 = (int)ceil((rects[i].x + rects[i].width) * ds->scale);
    int y1 = (int)ceil((rects[i].y + rects[i].height) * ds->scale);

    out[i].x = ds->ox + x0;
    out[i].y = ds->oy + y0;
    out[i].width = x1 - x0;
    out[i].height = y1 - y0;
  }
  XFree(rects);
  *count = n;
  return out;
}

/* Is (x, y) of the icon window inside its shape? */
static Bool _insideShape(WDockappScale *ds, int x, int y)
{
  XRectangle *rects;
  int n = 0, ordering;
  Bool inside = False;

  if (x < 0 || y < 0 || x >= ds->w || y >= ds->h)
    return False;
  rects = XShapeGetRectangles(dpy, ds->icon_win, ShapeBounding, &n, &ordering);
  if (!rects)
    return True;
  for (int i = 0; i < n && !inside; i++) {
    inside = (x >= rects[i].x && x < rects[i].x + rects[i].width && y >= rects[i].y &&
              y < rects[i].y + rects[i].height);
  }
  XFree(rects);
  return inside;
}

/* The dockapp's picture doubled with Scale2x (EPX) into ds->big */
static void _scale2x(WDockappScale *ds)
{
  XErrorHandler old;
  Pixmap pix;
  XImage *in = NULL, *out;
  int w = ds->w, h = ds->h;

  /* The window's pixmap holds its children too.  It is named again each
     time: it changes when the dockapp is mapped again. */
  old = XSetErrorHandler(_ignoreXError);
  pix = XCompositeNameWindowPixmap(dpy, ds->icon_win);
  if (pix != None) {
    in = XGetImage(dpy, pix, 0, 0, w, h, AllPlanes, ZPixmap);
    XFreePixmap(dpy, pix);
  }
  XSync(dpy, False);
  XSetErrorHandler(old);
  if (!in)
    return;

  out = XCreateImage(dpy, ds->visual, in->depth, ZPixmap, 0, NULL, 2 * w, 2 * h, 32, 0);
  if (!out) {
    XDestroyImage(in);
    return;
  }
  out->data = malloc((size_t)out->bytes_per_line * out->height);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      unsigned long e = XGetPixel(in, x, y);
      unsigned long b = (y > 0) ? XGetPixel(in, x, y - 1) : e;
      unsigned long hh = (y < h - 1) ? XGetPixel(in, x, y + 1) : e;
      unsigned long d = (x > 0) ? XGetPixel(in, x - 1, y) : e;
      unsigned long f = (x < w - 1) ? XGetPixel(in, x + 1, y) : e;
      unsigned long e0 = e, e1 = e, e2 = e, e3 = e;

      if (b != hh && d != f) {
        e0 = (d == b) ? d : e;
        e1 = (b == f) ? f : e;
        e2 = (d == hh) ? d : e;
        e3 = (hh == f) ? f : e;
      }
      XPutPixel(out, 2 * x, 2 * y, e0);
      XPutPixel(out, 2 * x + 1, 2 * y, e1);
      XPutPixel(out, 2 * x, 2 * y + 1, e2);
      XPutPixel(out, 2 * x + 1, 2 * y + 1, e3);
    }
  }
  XPutImage(dpy, ds->big, ds->gc, out, 0, 0, 0, 0, 2 * w, 2 * h);
  XDestroyImage(out);
  XDestroyImage(in);
}

void wDockappScalePaint(WIcon *icon)
{
  WDockappScale *ds;
  XRectangle *clip;
  int n = 0;

  if (!icon || !(ds = icon->dockapp_scale))
    return;

  if (ds->bigpic != None)
    _scale2x(ds);
  clip = _scaledShape(ds, &n);
  if (n > 0) {
    XRenderSetPictureClipRectangles(dpy, ds->dst, 0, 0, clip, n);
    XRenderComposite(dpy, PictOpSrc, (ds->bigpic != None) ? ds->bigpic : ds->src, None, ds->dst,
                     0, 0, 0, 0, ds->ox, ds->oy, ds->sw, ds->sh);
  }
  free(clip);

  if (icon->selected) {
    WScreen *scr = icon->core->screen_ptr;
    XDrawRectangle(dpy, icon->core->window, scr->icon_select_gc, 0, 0, icon->core->width - 1,
                   icon->core->height - 1);
  }
}

/* Icon windows drawn for the tile already, never scaled here: GNUstep
   application icons, and dockapps that say so with
   _NEXTSPACE_DOCKAPP_SCALED (wmsystemtray) */
static Bool _isMadeForTile(Window w)
{
  XClassHint ch = {NULL, NULL};
  Bool gnustep = False;
  Atom type = None;
  int format;
  unsigned long n = 0, after;
  unsigned char *data = NULL;

  if (XGetWindowProperty(dpy, w, XInternAtom(dpy, "_NEXTSPACE_DOCKAPP_SCALED", False), 0, 1,
                         False, AnyPropertyType, &type, &format, &n, &after, &data) == Success) {
    if (data)
      XFree(data);
    if (type != None)
      return True;
  }

  if (XGetClassHint(dpy, w, &ch)) {
    gnustep = (ch.res_class && strcmp(ch.res_class, "GNUstep") == 0);
    if (ch.res_name)
      XFree(ch.res_name);
    if (ch.res_class)
      XFree(ch.res_class);
  }
  return gnustep;
}

Bool wDockappScaleAttach(WIcon *icon)
{
  WScreen *scr = icon->core->screen_ptr;
  WDockappScale *ds = icon->dockapp_scale;
  int size = wPreferences.icon_size;
  Window junk_root;
  int junk_x, junk_y;
  unsigned int w = 0, h = 0, bw, depth;
  int hsize;
  double scale;
  XSetWindowAttributes swa;
  XWindowAttributes wa;
  XRenderPictFormat *format;
  XRenderPictureAttributes pa;
  XTransform xf;

  if (ds && ds->icon_win == icon->icon_win) {
    /* the tile changed (theme): the dockapp's ParentRelative background */
    XSetWindowBackgroundPixmap(dpy, ds->holder, scr->icon_tile_pixmap);
    XClearArea(dpy, ds->holder, 0, 0, 0, 0, False);
    XClearArea(dpy, ds->icon_win, 0, 0, 0, 0, True);
    return True;
  }
  if (ds)
    wDockappScaleDetach(icon);

  if (!XGetGeometry(dpy, icon->icon_win, &junk_root, &junk_x, &junk_y, &w, &h, &bw, &depth))
    return False;
  if (w == 0 || h == 0)
    return False;
  if (_isMadeForTile(icon->icon_win)) {
    return False;
  } else if (w <= 64 && h <= 64) {
    scale = (double)size / 64.0;  /* a 64-pixel dockapp: enlarged */
    if (scale < 1.05)
      return False;
  } else if (w > 64 && w <= 128 && h > 64 && h <= 128) {
    /* a dockapp drawn at twice its size (GTK 3 with GDK_SCALE=2): the
       tile's scale of its size, as a 64-pixel dockapp gets */
    scale = (double)size / 128.0;
    if (fabs(scale - 1.0) < 0.05)
      return False;
  } else if (w > 128 || h > 128) {
    scale = fmin((double)size / w, (double)size / h);
  } else {
    return False; /* made for the tile */
  }
  if (!_initialize())
    return False;
  hsize = (int)((w > h) ? w : h);
  if (hsize < size)
    hsize = size;
  if (!XGetWindowAttributes(dpy, icon->icon_win, &wa))
    return False;
  format = XRenderFindVisualFormat(dpy, wa.visual);
  if (!format)
    return False;

  ds = wmalloc(sizeof(WDockappScale));
  memset(ds, 0, sizeof(WDockappScale));
  ds->icon = icon;
  ds->icon_win = icon->icon_win;
  ds->tile = icon->core->window;
  ds->w = w;
  ds->h = h;
  ds->scale = scale;
  ds->sw = (int)(w * scale + 0.5);
  ds->sh = (int)(h * scale + 0.5);
  ds->ox = (size - ds->sw) / 2;
  ds->oy = (size - ds->sh) / 2;

  /* The holder: off the screen, the tile's size and background */
  swa.override_redirect = True;
  swa.background_pixmap = scr->icon_tile_pixmap;
  ds->holder = XCreateWindow(dpy, scr->root_win, -hsize - 1000, -hsize - 1000, hsize, hsize, 0,
                             CopyFromParent, InputOutput, CopyFromParent,
                             CWOverrideRedirect | CWBackPixmap, &swa);

  XSetWindowBorderWidth(dpy, ds->icon_win, 0);
  XReparentWindow(dpy, ds->icon_win, ds->holder, (hsize - (int)w) / 2, (hsize - (int)h) / 2);
  XMapWindow(dpy, ds->icon_win);
  XAddToSaveSet(dpy, ds->icon_win);
  XCompositeRedirectWindow(dpy, ds->icon_win, CompositeRedirectManual);
  XMapWindow(dpy, ds->holder);
  /* A dockapp with no background (GTK 3) leaves what it does not paint as
     it was: in the tile that was the tile, off the screen it is black.  Give
     it the tile's (the holder's) and have it drawn again. */
  if ((int)depth == DefaultDepth(dpy, scr->screen)) {
    XErrorHandler old = XSetErrorHandler(_ignoreXError);
    XSetWindowBackgroundPixmap(dpy, ds->icon_win, ParentRelative);
    XClearArea(dpy, ds->icon_win, 0, 0, 0, 0, True);
    XSync(dpy, False);
    XSetErrorHandler(old);
  }

  /* Source: the dockapp, shrunk by the transform's inverse */
  pa.subwindow_mode = IncludeInferiors;
  ds->src = XRenderCreatePicture(dpy, ds->icon_win, format, CPSubwindowMode, &pa);
  memset(&xf, 0, sizeof(xf));
  xf.matrix[0][0] = XDoubleToFixed(1.0 / scale);
  xf.matrix[1][1] = XDoubleToFixed(1.0 / scale);
  xf.matrix[2][2] = XDoubleToFixed(1.0);
  XRenderSetPictureTransform(dpy, ds->src, &xf);
  /* whole multiples keep the pixels sharp; others are smoothed */
  XRenderSetPictureFilter(dpy, ds->src, (fabs(scale - round(scale)) < 0.01) ? FilterNearest
                                                                             : FilterBilinear,
                          NULL, 0);

  if (scale > 1.0) {
    /* Scale2x, then the rest (2 -> scale) by Render */
    ds->visual = wa.visual;
    ds->depth = depth;
    ds->big = XCreatePixmap(dpy, ds->holder, 2 * w, 2 * h, depth);
    ds->gc = XCreateGC(dpy, ds->big, 0, NULL);
    ds->bigpic = XRenderCreatePicture(dpy, ds->big, format, 0, NULL);
    memset(&xf, 0, sizeof(xf));
    xf.matrix[0][0] = XDoubleToFixed(2.0 / scale);
    xf.matrix[1][1] = XDoubleToFixed(2.0 / scale);
    xf.matrix[2][2] = XDoubleToFixed(1.0);
    XRenderSetPictureTransform(dpy, ds->bigpic, &xf);
    XRenderSetPictureFilter(dpy, ds->bigpic,
                            (fabs(scale - 2.0) < 0.01) ? FilterNearest : FilterBilinear, NULL, 0);
  }

  /* Destination: the tile */
  if (XGetWindowAttributes(dpy, ds->tile, &wa)) {
    ds->tile_mask = wa.your_event_mask;
    XSelectInput(dpy, ds->tile,
                 ds->tile_mask | PointerMotionMask | EnterWindowMask | LeaveWindowMask);
    format = XRenderFindVisualFormat(dpy, wa.visual);
  }
  ds->dst = XRenderCreatePicture(dpy, ds->tile, format, 0, NULL);

  ds->damage = XDamageCreate(dpy, ds->icon_win, XDamageReportNonEmpty);

  icon->dockapp_scale = ds;
  ds->next = scaled_list;
  scaled_list = ds;

  WMLogInfo("dockapp 0x%lx (%ux%u) scaled %.2f times", ds->icon_win, w, h, scale);
  return True;
}

void wDockappScaleDetach(WIcon *icon)
{
  WDockappScale *ds, **p;
  XErrorHandler old;

  if (!icon || !(ds = icon->dockapp_scale))
    return;

  for (p = &scaled_list; *p; p = &(*p)->next) {
    if (*p == ds) {
      *p = ds->next;
      break;
    }
  }
  icon->dockapp_scale = NULL;

  /* The dockapp may be gone already */
  XSync(dpy, False);
  old = XSetErrorHandler(_ignoreXError);
  XDamageDestroy(dpy, ds->damage);
  XRenderFreePicture(dpy, ds->src);
  XRenderFreePicture(dpy, ds->dst);
  if (ds->bigpic != None) {
    XRenderFreePicture(dpy, ds->bigpic);
    XFreePixmap(dpy, ds->big);
    XFreeGC(dpy, ds->gc);
  }
  XCompositeUnredirectWindow(dpy, ds->icon_win, CompositeRedirectManual);
  /* out of the holder before it is destroyed (with its children) */
  XUnmapWindow(dpy, ds->icon_win);
  XReparentWindow(dpy, ds->icon_win, icon->core->screen_ptr->root_win, 0, 0);
  XSelectInput(dpy, ds->tile, ds->tile_mask);
  XDestroyWindow(dpy, ds->holder);
  XSync(dpy, False);
  XSetErrorHandler(old);

  wfree(ds);
}

/* The deepest dockapp window at (x, y) of icon_win that selects one of
   `mask`, and (x, y) in it: None if no window takes it */
static Window _targetAt(WDockappScale *ds, int x, int y, long mask, int *tx, int *ty,
                        long *selected)
{
  Window path[32];
  int px[32], py[32], n = 0;
  Window w = ds->icon_win;
  int cx = x, cy = y;

  path[n] = w;
  px[n] = cx;
  py[n] = cy;
  n++;
  while (n < 32) {
    Window c = None, junk;
    int nx, ny;

    /* the child of w at the point, then the point in it */
    if (!XTranslateCoordinates(dpy, w, w, cx, cy, &nx, &ny, &c) || c == None)
      break;
    if (!XTranslateCoordinates(dpy, w, c, cx, cy, &nx, &ny, &junk))
      break;
    w = c;
    cx = nx;
    cy = ny;
    path[n] = w;
    px[n] = cx;
    py[n] = cy;
    n++;
  }
  /* from the deepest up, as the server would propagate it */
  for (int i = n - 1; i >= 0; i--) {
    XWindowAttributes wa;
    if (!XGetWindowAttributes(dpy, path[i], &wa))
      continue;
    if (wa.all_event_masks & mask) {
      *tx = px[i];
      *ty = py[i];
      *selected = wa.all_event_masks & mask;
      return path[i];
    }
    if (wa.do_not_propagate_mask & mask)
      break;
  }
  return None;
}

/* Send a pointer event that came to the tile to the dockapp. False if no
   dockapp window takes it. */
static Bool _sendPointerEvent(WDockappScale *ds, XEvent *event, Bool require_inside)
{
  XEvent e;
  int x = (int)floor((event->xbutton.x - ds->ox) / ds->scale);
  int y = (int)floor((event->xbutton.y - ds->oy) / ds->scale);
  int tx, ty;
  long mask, selected = 0;
  Window target;

  if (require_inside && !_insideShape(ds, x, y))
    return False;

  switch (event->type) {
    case ButtonPress:
      mask = ButtonPressMask;
      break;
    case ButtonRelease:
      mask = ButtonReleaseMask;
      break;
    case MotionNotify:
      mask = MOTION_MASKS;
      break;
    case EnterNotify:
      mask = EnterWindowMask;
      break;
    case LeaveNotify:
      mask = LeaveWindowMask;
      break;
    default:
      return False;
  }
  target = _targetAt(ds, x, y, mask, &tx, &ty, &selected);
  if (target == None)
    return False;

  e = *event;
  e.xany.window = target;
  e.xany.send_event = True;
  /* XButtonEvent, XMotionEvent and XCrossingEvent share these */
  e.xbutton.subwindow = None;
  e.xbutton.x = tx;
  e.xbutton.y = ty;
  e.xbutton.same_screen = True;
  XSendEvent(dpy, target, False, selected, &e);
  return True;
}

/* Hover: plain motion and crossings */
static void _sendHover(WDockappScale *ds, XEvent *event)
{
  int x = (int)floor((event->xmotion.x - ds->ox) / ds->scale);
  int y = (int)floor((event->xmotion.y - ds->oy) / ds->scale);
  Bool inside = (event->type != LeaveNotify) && _insideShape(ds, x, y);

  if (!inside) {
    if (ds->hover != None) {
      XEvent e = *event;
      e.type = LeaveNotify;
      e.xcrossing.mode = NotifyNormal;
      e.xcrossing.detail = NotifyAncestor;
      _sendPointerEvent(ds, &e, False);
      ds->hover = None;
    }
    return;
  }
  if (ds->hover == None) {
    XEvent e = *event;
    e.type = EnterNotify;
    e.xcrossing.mode = NotifyNormal;
    e.xcrossing.detail = NotifyAncestor;
    e.xcrossing.focus = False;
    _sendPointerEvent(ds, &e, False);
    ds->hover = ds->icon_win;
  }
  if (event->type == MotionNotify)
    _sendPointerEvent(ds, event, False);
}

static void _paintDamaged(void)
{
  XEvent ev;

  while (XCheckTypedEvent(dpy, damage_event_base + XDamageNotify, &ev)) {
    wDockappScaleHandleEvent(&ev);
  }
}

Bool wDockappScaleButtonPress(WIcon *icon, XEvent *event)
{
  WDockappScale *ds;
  unsigned int buttons;
  int fd = ConnectionNumber(dpy);

  if (!icon || !(ds = icon->dockapp_scale))
    return False;
  if (event->type != ButtonPress || event->xbutton.send_event)
    return False;
  if (event->xbutton.state & wPreferences.cmd_modifier_mask)
    return False; /* Command-drag moves the icon */
  if (!_sendPointerEvent(ds, event, True))
    return False;

  /* The motion and the releases until no button is down.  Other events wait
     in the queue (the dockapp cannot go away under us), but the dockapp is
     redrawn meanwhile. */
  buttons = Button1Mask << (event->xbutton.button - 1);
  XGrabPointer(dpy, ds->tile, False, ButtonPressMask | ButtonReleaseMask | PointerMotionMask,
               GrabModeAsync, GrabModeAsync, None, None, CurrentTime);
  wEventPutBackReleaseIfUp(event);
  while (buttons & BUTTON_STATE_MASKS) {
    XEvent ev;

    if (XCheckMaskEvent(dpy, ButtonPressMask | ButtonReleaseMask | PointerMotionMask, &ev)) {
      switch (ev.type) {
        case MotionNotify:
          while (XCheckTypedWindowEvent(dpy, ev.xmotion.window, MotionNotify, &ev))
            ;
          _sendPointerEvent(ds, &ev, False);
          break;
        case ButtonPress:
          if (ev.xbutton.button <= 5)
            buttons |= Button1Mask << (ev.xbutton.button - 1);
          _sendPointerEvent(ds, &ev, False);
          break;
        case ButtonRelease:
          if (ev.xbutton.button <= 5)
            buttons &= ~(Button1Mask << (ev.xbutton.button - 1));
          _sendPointerEvent(ds, &ev, False);
          break;
      }
      continue;
    }
    _paintDamaged();
    XFlush(dpy);
    if (!XPending(dpy)) {
      fd_set fds;
      struct timeval tv = {0, 50000};
      FD_ZERO(&fds);
      FD_SET(fd, &fds);
      select(fd + 1, &fds, NULL, NULL, &tv);
    }
  }
  XUngrabPointer(dpy, CurrentTime);
  _paintDamaged();
  return True;
}

Bool wDockappScaleHandleEvent(XEvent *event)
{
  WDockappScale *ds;

  if (!scaled_list)
    return False;

  if (event->type == damage_event_base + XDamageNotify) {
    XDamageNotifyEvent *de = (XDamageNotifyEvent *)event;
    ds = _scaleForDamage(de->damage);
    if (ds) {
      XDamageSubtract(dpy, ds->damage, None, None);
      wDockappScalePaint(ds->icon);
      return True;
    }
    return False;
  }

  switch (event->type) {
    case MotionNotify:
      if ((ds = _scaleForTile(event->xmotion.window)) &&
          !(event->xmotion.state & BUTTON_STATE_MASKS))
        _sendHover(ds, event);
      break;
    case EnterNotify:
    case LeaveNotify:
      if ((ds = _scaleForTile(event->xcrossing.window)) && event->xcrossing.detail != NotifyInferior)
        _sendHover(ds, event);
      break;
  }
  return False;
}
