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
 * Dock (moving the icon), as before.  No pointer grab is kept while a
 * button is down (the implicit one of the press is given up): a dockapp
 * that grabs the pointer itself on the press (a GTK menu: wmcliphist) can
 * then have it; the pointer is followed with XQueryPointer instead.
 *
 * Each holder has a place of its own off the screen, on the tile's side of
 * the screen (left or right, above or below): a dockapp that places a
 * window of its own next to its icon window (the tooltips of wmbutton) puts
 * it off the screen as well, on the side it would choose for the tile.
 * Such override-redirect windows are moved next to the tile when mapped.
 *
 * The tile is drawn anew when the dockapp's shape changes (wmpinboard): the
 * old picture outside the new shape would stay otherwise.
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
  int slot;            /* the holder's place off the screen (-1: shared) */
  int hx, hy, hsize;   /* the holder on the root window */
  int ix, iy;          /* icon_win in the holder */
  struct WDockappScale *next;
} WDockappScale;

static WDockappScale *scaled_list = NULL;
#define HOLDER_SLOTS 64
#define HOLDER_CELL 2000 /* the room of a holder off the screen */
static unsigned char slot_used[HOLDER_SLOTS];
static int initialized = 0;
static Bool available = False;
static int damage_event_base = 0;

/* X errors from dockapp windows that may be gone are expected.  They are
   not hidden by swapping the error handler (XSetErrorHandler): the handler
   is global to the process, other threads and libwraster swap it too, and
   interleaved swaps once left libwraster's handler calling itself (endless
   recursion, Workspace crashed).  The WM's handler ignores errors while
   wIgnoreXErrors is set (startup.c). */
extern int wIgnoreXErrors;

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

static WDockappScale *_scaleForIconWin(Window w)
{
  for (WDockappScale *ds = scaled_list; ds; ds = ds->next) {
    if (ds->icon_win == w)
      return ds;
  }
  return NULL;
}

/* The tile's position on the root window */
static void _tileOrigin(WDockappScale *ds, int *x, int *y)
{
  Window junk;

  *x = *y = 0;
  XTranslateCoordinates(dpy, ds->tile, DefaultRootWindow(dpy), 0, 0, x, y, &junk);
}

/* A place off the screen for the holder: on the tile's side of the screen
   (left or right, above or below), in a cell of its own */
static void _placeHolderAt(WDockappScale *ds, WScreen *scr);

static void _placeHolder(WDockappScale *ds, WScreen *scr)
{
  ds->slot = -1;
  for (int k = 0; k < HOLDER_SLOTS; k++) {
    if (!slot_used[k]) {
      slot_used[k] = 1;
      ds->slot = k;
      break;
    }
  }
  if (ds->slot < 0) {
    /* all taken: the old shared place (no window is placed next to it) */
    ds->hx = ds->hy = -ds->hsize - 1000;
    return;
  }
  _placeHolderAt(ds, scr);
}

static void _placeHolderAt(WDockappScale *ds, WScreen *scr)
{
  int tx, ty, i, j;

  _tileOrigin(ds, &tx, &ty);
  i = ds->slot % 8;
  j = ds->slot / 8;
  ds->hx = (tx + ds->hsize / 2 < scr->width / 2) ? -HOLDER_CELL * (i + 1)
                                                 : scr->width + HOLDER_CELL / 2 + HOLDER_CELL * i;
  ds->hy = (ty + ds->hsize / 2 < scr->height / 2) ? -HOLDER_CELL * (j + 1)
                                                  : scr->height + HOLDER_CELL / 2 + HOLDER_CELL * j;
}

/* The tile may have moved to another side of the screen since (it is
   placed after the dockapp is attached): the holder follows */
static void _updateHolderSide(WDockappScale *ds)
{
  int hx = ds->hx, hy = ds->hy;

  if (ds->slot < 0)
    return;
  _placeHolderAt(ds, ds->icon->core->screen_ptr);
  if (ds->hx != hx || ds->hy != hy)
    XMoveWindow(dpy, ds->holder, ds->hx, ds->hy);
}

static WDockappScale *_scaleForOffscreen(int cx, int cy)
{
  for (WDockappScale *ds = scaled_list; ds; ds = ds->next) {
    if (ds->slot >= 0 && cx >= ds->hx - HOLDER_CELL / 2 && cx < ds->hx + HOLDER_CELL / 2 &&
        cy >= ds->hy - HOLDER_CELL / 2 && cy < ds->hy + HOLDER_CELL / 2)
      return ds;
  }
  return NULL;
}

/* One coordinate of a window placed next to the icon window, for the tile:
   positions over the icon window are enlarged, the gaps beside it kept */
static int _toTile(int r, int len, int iconlen, int scaledlen, double scale)
{
  if (r + len <= 0)
    return r;
  if (r >= iconlen)
    return scaledlen + (r - iconlen);
  return (int)floor(r * scale + 0.5);
}

/* An override-redirect window of a dockapp shown next to its icon window
   off the screen: move it next to the tile */
static void _placeDockappPopup(Window win)
{
  XWindowAttributes wa;
  WDockappScale *ds;
  WScreen *scr;
  int tx, ty, nx, ny;

  for (ds = scaled_list; ds; ds = ds->next) {
    if (ds->holder == win)
      return; /* ours */
  }
  wIgnoreXErrors++;
  if (!XGetWindowAttributes(dpy, win, &wa) || !wa.override_redirect ||
      wa.map_state != IsViewable ||
      !(ds = _scaleForOffscreen(wa.x + wa.width / 2, wa.y + wa.height / 2))) {
    XSync(dpy, False);
    wIgnoreXErrors--;
    return;
  }
  scr = ds->icon->core->screen_ptr;
  _tileOrigin(ds, &tx, &ty);
  nx = tx + ds->ox + _toTile(wa.x - (ds->hx + ds->ix), wa.width, ds->w, ds->sw, ds->scale);
  ny = ty + ds->oy + _toTile(wa.y - (ds->hy + ds->iy), wa.height, ds->h, ds->sh, ds->scale);
  if (nx + wa.width > scr->width)
    nx = scr->width - wa.width;
  if (nx < 0)
    nx = 0;
  if (ny + wa.height > scr->height)
    ny = scr->height - wa.height;
  if (ny < 0)
    ny = 0;
  XMoveWindow(dpy, win, nx, ny);
  XSync(dpy, False);
  wIgnoreXErrors--;
}

/* Is the window a GTK 3 toplevel (GDK sets _NET_WM_PID on it)? */
static Bool _isGtkToplevel(Window w)
{
  Atom type = None;
  int format;
  unsigned long n = 0, after;
  unsigned char *data = NULL;

  if (XGetWindowProperty(dpy, w, XInternAtom(dpy, "_NET_WM_PID", False), 0, 1, False,
                         AnyPropertyType, &type, &format, &n, &after, &data) != Success)
    return False;
  if (data)
    XFree(data);
  return (type != None);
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
  Pixmap pix;
  XImage *in = NULL, *out;
  int w = ds->w, h = ds->h;

  /* The window's pixmap holds its children too.  It is named again each
     time: it changes when the dockapp is mapped again. */
  wIgnoreXErrors++;
  pix = XCompositeNameWindowPixmap(dpy, ds->icon_win);
  if (pix != None) {
    in = XGetImage(dpy, pix, 0, 0, w, h, AllPlanes, ZPixmap);
    XFreePixmap(dpy, pix);
  }
  XSync(dpy, False);
  wIgnoreXErrors--;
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
  ds->hsize = hsize;
  _placeHolder(ds, scr);
  ds->ix = (hsize - (int)w) / 2;
  ds->iy = (hsize - (int)h) / 2;
  swa.override_redirect = True;
  swa.background_pixmap = scr->icon_tile_pixmap;
  ds->holder = XCreateWindow(dpy, scr->root_win, ds->hx, ds->hy, hsize, hsize, 0,
                             CopyFromParent, InputOutput, CopyFromParent,
                             CWOverrideRedirect | CWBackPixmap, &swa);

  XSetWindowBorderWidth(dpy, ds->icon_win, 0);
  XReparentWindow(dpy, ds->icon_win, ds->holder, ds->ix, ds->iy);
  XMapWindow(dpy, ds->icon_win);
  XAddToSaveSet(dpy, ds->icon_win);
  XCompositeRedirectWindow(dpy, ds->icon_win, CompositeRedirectManual);
  XMapWindow(dpy, ds->holder);
  /* A dockapp with no background (GTK 3) leaves what it does not paint as
     it was: in the tile that was the tile, off the screen it is black.  Give
     it the tile's (the holder's) and have it drawn again.  Only to GTK 3:
     the others have a background of their own, often their whole picture
     (libdockapp's DASetPixmap: wmxres), which this would replace with the
     bare tile until they set it again. */
  if ((int)depth == DefaultDepth(dpy, scr->screen) && _isGtkToplevel(ds->icon_win)) {
    wIgnoreXErrors++;
    XSetWindowBackgroundPixmap(dpy, ds->icon_win, ParentRelative);
    XClearArea(dpy, ds->icon_win, 0, 0, 0, 0, True);
    XSync(dpy, False);
    wIgnoreXErrors--;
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
#ifdef USE_XSHAPE
  if (w_global.xext.shape.supported)
    XShapeSelectInput(dpy, ds->icon_win, ShapeNotifyMask);
#endif

  icon->dockapp_scale = ds;
  ds->next = scaled_list;
  scaled_list = ds;

  WMLogInfo("dockapp 0x%lx (%ux%u) scaled %.2f times", ds->icon_win, w, h, scale);
  return True;
}

void wDockappScaleDetach(WIcon *icon)
{
  WDockappScale *ds, **p;

  if (!icon || !(ds = icon->dockapp_scale))
    return;

  for (p = &scaled_list; *p; p = &(*p)->next) {
    if (*p == ds) {
      *p = ds->next;
      break;
    }
  }
  icon->dockapp_scale = NULL;
  if (ds->slot >= 0)
    slot_used[ds->slot] = 0;

  /* The dockapp may be gone already */
  XSync(dpy, False);
  wIgnoreXErrors++;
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
  wIgnoreXErrors--;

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
    _updateHolderSide(ds);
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

/* Is an override-redirect window (a popup menu) being mapped? */
static Bool _isPopupMap(Display *d, XEvent *ev, XPointer arg)
{
  (void)d;
  if (ev->type == MapNotify && ev->xmap.override_redirect && ev->xmap.event != ev->xmap.window)
    *(Bool *)arg = True;
  return False; /* only looked at, left in the queue */
}

/* A pointer event made from where the pointer is */
static void _makePointerEvent(XEvent *ev, int type, Window root, int rx, int ry, int tx, int ty,
                              unsigned int state, unsigned int button)
{
  memset(ev, 0, sizeof(XEvent));
  ev->type = type;
  ev->xbutton.display = dpy;
  ev->xbutton.root = root;
  ev->xbutton.time = CurrentTime;
  ev->xbutton.x_root = rx;
  ev->xbutton.y_root = ry;
  ev->xbutton.x = rx - tx;
  ev->xbutton.y = ry - ty;
  ev->xbutton.state = state;
  ev->xbutton.button = button; /* (is_hint of a motion: 0) */
  ev->xbutton.same_screen = True;
}

Bool wDockappScaleButtonPress(WIcon *icon, XEvent *event)
{
  WDockappScale *ds;
  unsigned int buttons, mask = 0;
  int fd = ConnectionNumber(dpy);
  int tx, ty, last_x, last_y;
  Bool popup = False;
  XEvent ev;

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
     redrawn meanwhile.  The press's implicit grab is given up at once: the
     dockapp may grab the pointer itself on the press (a GTK menu), which it
     could not while we held it.  Where the pointer goes then and when the
     buttons come up is also asked from the server: the events need not
     come to us any more. */
  XUngrabPointer(dpy, CurrentTime);
  XFlush(dpy);
  _tileOrigin(ds, &tx, &ty);
  buttons = Button1Mask << (event->xbutton.button - 1);
  last_x = event->xbutton.x_root;
  last_y = event->xbutton.y_root;
  while (buttons & BUTTON_STATE_MASKS) {
    Window root, child;
    int rx, ry, wx, wy;
    fd_set fds;
    struct timeval tv = {0, 20000};

    if (XCheckMaskEvent(dpy, ButtonPressMask | ButtonReleaseMask | PointerMotionMask, &ev)) {
      /* it may have come to any of our windows: in the tile's coordinates */
      if (ev.type == MotionNotify) {
        while (XCheckTypedWindowEvent(dpy, ev.xmotion.window, MotionNotify, &ev))
          ;
        last_x = ev.xmotion.x_root;
        last_y = ev.xmotion.y_root;
      } else if (ev.xbutton.button <= 5) {
        if (ev.type == ButtonPress)
          buttons |= Button1Mask << (ev.xbutton.button - 1);
        else
          buttons &= ~(Button1Mask << (ev.xbutton.button - 1));
      }
      ev.xbutton.x = ev.xbutton.x_root - tx;
      ev.xbutton.y = ev.xbutton.y_root - ty;
      _sendPointerEvent(ds, &ev, False);
      continue;
    }
    _paintDamaged();
    XCheckIfEvent(dpy, &ev, _isPopupMap, (XPointer)&popup);
    if (popup)
      break; /* the dockapp opened a menu: the rest of the click is its own */
    XFlush(dpy);
    FD_ZERO(&fds);
    FD_SET(fd, &fds);
    select(fd + 1, &fds, NULL, NULL, &tv);
    if (XEventsQueued(dpy, QueuedAfterReading) &&
        XCheckMaskEvent(dpy, ButtonPressMask | ButtonReleaseMask | PointerMotionMask, &ev)) {
      XPutBackEvent(dpy, &ev);
      continue;
    }

    /* Nothing for us: the pointer may be over a window that is not ours,
       or grabbed by the dockapp */
    if (!XQueryPointer(dpy, DefaultRootWindow(dpy), &root, &child, &rx, &ry, &wx, &wy, &mask))
      break;
    if (rx != last_x || ry != last_y) {
      _makePointerEvent(&ev, MotionNotify, root, rx, ry, tx, ty, mask, 0);
      last_x = rx;
      last_y = ry;
      _sendPointerEvent(ds, &ev, False);
    }
    if ((buttons & ~mask) & BUTTON_STATE_MASKS) {
      /* up: the release may be on its way to us still */
      XSync(dpy, False);
      if (XCheckMaskEvent(dpy, ButtonReleaseMask, &ev)) {
        XPutBackEvent(dpy, &ev);
        continue;
      }
      for (unsigned int b = 1; b <= 5; b++) {
        unsigned int bm = Button1Mask << (b - 1);
        if ((buttons & bm) && !(mask & bm)) {
          _makePointerEvent(&ev, ButtonRelease, root, rx, ry, tx, ty, buttons, b);
          buttons &= ~bm;
          _sendPointerEvent(ds, &ev, False);
        }
      }
    }
  }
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

#ifdef USE_XSHAPE
  if (w_global.xext.shape.supported &&
      event->type == w_global.xext.shape.event_base + ShapeNotify) {
    XShapeEvent *se = (XShapeEvent *)event;
    if ((ds = _scaleForIconWin(se->window))) {
      /* the tile anew (Expose): the old picture outside the new shape */
      XClearArea(dpy, ds->tile, 0, 0, 0, 0, True);
      return True;
    }
    return False;
  }
#endif

  switch (event->type) {
    case MapNotify:
      /* a dockapp's own popup (tooltip) next to its icon window */
      if (event->xmap.override_redirect && event->xmap.event != event->xmap.window)
        _placeDockappPopup(event->xmap.window);
      break;
    case ConfigureNotify:
      if (event->xconfigure.override_redirect &&
          event->xconfigure.event != event->xconfigure.window &&
          _scaleForOffscreen(event->xconfigure.x + event->xconfigure.width / 2,
                             event->xconfigure.y + event->xconfigure.height / 2))
        _placeDockappPopup(event->xconfigure.window);
      break;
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
