/*
 *  Workspace window manager
 *  Copyright (c) 2015-2021 Sergii Stoian
 *
 *  Window Maker window manager
 *  Copyright (c) 1997-2003 Alfredo K. Kojima
 *
 *  This program is free software; you can redistribute it and/or modify
 *  it under the terms of the GNU General Public License as published by
 *  the Free Software Foundation; either version 2 of the License, or
 *  (at your option) any later version.
 *
 *  This program is distributed in the hope that it will be useful,
 *  but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License along
 *  with this program; if not, write to the Free Software Foundation, Inc.,
 *  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
 */

#include "WM.h"

#include <X11/Xlib.h>
#include <X11/Xutil.h>

#include <wraster.h>

#include <core/util.h>
#include <core/log_utils.h>

#include <stdlib.h>
#include <string.h>
#include "WM.h"
#include "pixmap.h"

#define DEF_XPM_CLOSENESS 40000

/*
 *----------------------------------------------------------------------
 * wPixmapCreateFromXPMData--
 * 	Creates a WPixmap structure and initializes it with the supplied
 * XPM structure data.
 *
 * Returns:
 * 	A WPixmap structure or NULL on failure.
 *
 * Notes:
 * 	DEF_XPM_CLOSENESS specifies the XpmCloseness
 *----------------------------------------------------------------------
 */
/* `src` resampled to `w` x `h` (bilinear when enlarging, else area average; alpha premultiplied): RGBA.
   wraster's RSmoothScaleImage returns a broken image for RGBA sources. */
static RImage *scaleImageArea(RImage *src, int w, int h)
{
  RImage *dst;
  int sc = (src->format == RRGBAFormat) ? 4 : 3;
  double fx = (double)src->width / w, fy = (double)src->height / h;
  int x, y, sx, sy;

  if (w < 1 || h < 1)
    return NULL;
  dst = RCreateImage(w, h, True);
  if (!dst)
    return NULL;

  /* Enlarging: bilinear, so that pixels do not become uneven blocks */
  if (w > src->width && h > src->height) {
    for (y = 0; y < h; y++) {
      double py = (y + 0.5) * fy - 0.5;
      int y0i = py < 0 ? 0 : (int)py, y1i = y0i + 1 < src->height ? y0i + 1 : y0i;
      double ty = py < 0 ? 0 : py - y0i;
      for (x = 0; x < w; x++) {
        double px = (x + 0.5) * fx - 0.5;
        int x0i = px < 0 ? 0 : (int)px, x1i = x0i + 1 < src->width ? x0i + 1 : x0i;
        double tx = px < 0 ? 0 : px - x0i;
        int xs[4] = {x0i, x1i, x0i, x1i}, ys[4] = {y0i, y0i, y1i, y1i}, k;
        double ws[4] = {(1 - tx) * (1 - ty), tx * (1 - ty), (1 - tx) * ty, tx * ty};
        double r = 0, g = 0, b = 0, a = 0;
        unsigned char *d = dst->data + (y * w + x) * 4;

        for (k = 0; k < 4; k++) {
          unsigned char *p = src->data + (ys[k] * src->width + xs[k]) * sc;
          double pa = ((sc == 4) ? p[3] / 255.0 : 1.0) * ws[k];
          r += p[0] * pa;
          g += p[1] * pa;
          b += p[2] * pa;
          a += pa;
        }
        if (a > 0) {
          d[0] = (unsigned char)(r / a + 0.5);
          d[1] = (unsigned char)(g / a + 0.5);
          d[2] = (unsigned char)(b / a + 0.5);
        } else {
          d[0] = d[1] = d[2] = 0;
        }
        d[3] = (unsigned char)(255.0 * a + 0.5);
      }
    }
    return dst;
  }

  for (y = 0; y < h; y++) {
    double y0 = y * fy, y1 = (y + 1) * fy;
    for (x = 0; x < w; x++) {
      double x0 = x * fx, x1 = (x + 1) * fx;
      double r = 0, g = 0, b = 0, a = 0, area = 0;
      unsigned char *d = dst->data + (y * w + x) * 4;

      for (sy = (int)y0; sy < src->height && sy < y1; sy++) {
        double wy = (sy + 1 < y1 ? sy + 1 : y1) - (sy > y0 ? sy : y0);
        for (sx = (int)x0; sx < src->width && sx < x1; sx++) {
          double wx = (sx + 1 < x1 ? sx + 1 : x1) - (sx > x0 ? sx : x0);
          unsigned char *p = src->data + (sy * src->width + sx) * sc;
          double wa = wx * wy, pa = (sc == 4) ? p[3] / 255.0 : 1.0;
          r += p[0] * pa * wa;
          g += p[1] * pa * wa;
          b += p[2] * pa * wa;
          a += pa * wa;
          area += wa;
        }
      }
      if (a > 0) {
        d[0] = (unsigned char)(r / a + 0.5);
        d[1] = (unsigned char)(g / a + 0.5);
        d[2] = (unsigned char)(b / a + 0.5);
      } else {
        d[0] = d[1] = d[2] = 0;
      }
      d[3] = area > 0 ? (unsigned char)(255.0 * a / area + 0.5) : 0;
    }
  }
  return dst;
}

RImage *wScaleImage(RImage *image, int w, int h)
{
  return image ? scaleImageArea(image, w, h) : NULL;
}

RImage *wScaleImageToScaleFactor(RImage *image)
{
  RImage *scaled, *half, *half_scaled;
  int w, h, i;

  if (!image || WMScaleFactor == 1.0f)
    return image;

  if (image->width == image->height * 2) {
    h = WMScaleInt(image->height);
    w = h;
    scaled = RCreateImage(w * 2, h, True);
    if (!scaled)
      return image;
    RClearImage(scaled, &(RColor){0, 0, 0, 0});
    for (i = 0; i < 2; i++) {
      half = RGetSubImage(image, i * image->height, 0, image->height, image->height);
      half_scaled = half ? scaleImageArea(half, w, h) : NULL;
      if (half_scaled)
        RCopyArea(scaled, half_scaled, 0, 0, w, h, i * w, 0);
      if (half)
        RReleaseImage(half);
      if (half_scaled)
        RReleaseImage(half_scaled);
    }
  } else {
    scaled = scaleImageArea(image, WMScaleInt(image->width), WMScaleInt(image->height));
    if (!scaled)
      return image;
  }
  RReleaseImage(image);
  return scaled;
}

/* NEXTSPACE-J: `image` (page 0 of `file`) at the scale factor. Above 1 a
   larger page of the same shape in a TIFF file (icons with a 2x page) is
   scaled down instead of scaling `image` up. */
RImage *wScaleImageFileToScaleFactor(RContext *context, const char *file, RImage *image)
{
  RImage *page, *best = NULL, *scaled;
  char *format;
  int i;

  if (!image || WMScaleFactor == 1.0f)
    return image;

  if (WMScaleFactor > 1.0f && file && (format = RGetImageFileFormat(file)) != NULL &&
      strcmp(format, "TIFF") == 0) {
    for (i = 1; i < 8; i++) {
      page = RLoadImage(context, file, i);
      if (!page)
        break;
      if (page->width > image->width && page->height > image->height &&
          page->width * image->height == page->height * image->width &&
          (!best || page->width > best->width)) {
        if (best)
          RReleaseImage(best);
        best = page;
      } else {
        RReleaseImage(page);
      }
    }
  }

  if (best) {
    scaled = scaleImageArea(best, WMScaleInt(image->width), WMScaleInt(image->height));
    RReleaseImage(best);
    if (scaled) {
      RReleaseImage(image);
      return scaled;
    }
  }
  return wScaleImageToScaleFactor(image);
}

WPixmap *wPixmapCreateFromXPMData(WScreen *scr, char **data)
{
  RImage *image;
  WPixmap *pix;

  image = RGetImageFromXPMData(scr->rcontext, data);
  if (!image)
    return NULL;
  image = wScaleImageToScaleFactor(image);

  pix = wmalloc(sizeof(WPixmap));

  RConvertImageMask(scr->rcontext, image, &pix->image, &pix->mask, 128);

  pix->width = image->width;
  pix->height = image->height;
  pix->depth = scr->w_depth;

  RReleaseImage(image);

  return pix;
}

/*
 *----------------------------------------------------------------------
 * wPixmapCreateFromXBMData--
 * 	Creates a WPixmap structure and initializes it with the supplied
 * XBM structure data, size and mask.
 *
 * Returns:
 * 	A WPixmap structure or NULL on failure.
 *
 *----------------------------------------------------------------------
 */
WPixmap *wPixmapCreateFromXBMData(WScreen *scr, char *data, char *mask, int width, int height,
                                  unsigned long fg, unsigned long bg)
{
  WPixmap *pix;

  /* NEXTSPACE-J: at another scale factor, the bitmap (drawn in black where
     its mask is set) becomes a smoothly scaled image */
  if (WMScaleFactor != 1.0f && mask == data && fg == scr->black_pixel) {
    RImage *image = RCreateImage(width, height, True);
    int x, y, bpl = (width + 7) / 8;

    if (image) {
      for (y = 0; y < height; y++) {
        for (x = 0; x < width; x++) {
          unsigned char *p = image->data + (y * width + x) * 4;
          int set = (((unsigned char *)data)[y * bpl + x / 8] >> (x % 8)) & 1;
          p[0] = p[1] = p[2] = 0;
          p[3] = set ? 255 : 0;
        }
      }
      image = wScaleImageToScaleFactor(image);
      pix = wmalloc(sizeof(WPixmap));
      RConvertImageMask(scr->rcontext, image, &pix->image, &pix->mask, 128);
      pix->width = image->width;
      pix->height = image->height;
      pix->depth = scr->w_depth;
      RReleaseImage(image);
      return pix;
    }
  }

  pix = wmalloc(sizeof(WPixmap));
  pix->image =
      XCreatePixmapFromBitmapData(dpy, scr->w_win, data, width, height, fg, bg, scr->w_depth);
  if (pix->image == None) {
    wfree(pix);
    return NULL;
  }
  if (mask) {
    pix->mask = XCreateBitmapFromData(dpy, scr->w_win, mask, width, height);
  } else {
    pix->mask = None;
  }
  pix->width = width;
  pix->height = height;
  pix->depth = scr->w_depth;
  return pix;
}

WPixmap *wPixmapCreate(Pixmap image, Pixmap mask)
{
  WPixmap *pix;
  Window foo;
  int bar;
  unsigned int width, height, depth, baz;

  pix = wmalloc(sizeof(WPixmap));
  pix->image = image;
  pix->mask = mask;
  if (!XGetGeometry(dpy, image, &foo, &bar, &bar, &width, &height, &baz, &depth)) {
    WMLogWarning("XGetGeometry() failed during wPixmapCreate()");
    wfree(pix);
    return NULL;
  }
  pix->width = width;
  pix->height = height;
  pix->depth = depth;
  return pix;
}

/*
 *----------------------------------------------------------------------
 * wPixmapDestroy--
 * 	Destroys a WPixmap structure and the pixmap/mask it holds.
 *
 * Returns:
 * 	None
 *----------------------------------------------------------------------
 */
void wPixmapDestroy(WPixmap *pix)
{
  if (!pix->shared) {
    if (pix->mask && !pix->client_owned_mask) {
      XFreePixmap(dpy, pix->mask);
    }

    if (pix->image && !pix->client_owned) {
      XFreePixmap(dpy, pix->image);
    }
  }
  wfree(pix);
}
