/*
 * FlyingDocks - an InnerSpace module (NEXTSPACE-J)
 *
 * The icons of the installed applications and Dock apps fly across the
 * screen, from the upper right to the lower left, large (near) ones faster
 * than small (far) ones.
 *
 * The icons are drawn by the X server (XRender): each one is made once, at
 * each size, as a picture in the server; a step paints the old places black
 * and composites the icons in an off-screen pixmap, then copies the changed
 * parts to the window.  Without XRender it draws with AppKit (more CPU).
 *
 * This program is free software; you can redistribute it and/or modify it
 * under the terms of the GNU General Public License as published by the Free
 * Software Foundation; either version 2 of the License, or (at your option)
 * any later version.
 */

#include <AppKit/AppKit.h>

#define FD_MAX_SPRITES 40

typedef struct {
  int icon;         // index in icons
  float x, y;       // lower left corner, in points
  float size;       // width and height, in points (40, 48, ... 96)
  float speed;      // points per step to the left
  float phase;      // of the slight up and down of the flight
  NSRect drawn;     // where it was drawn last (to erase it)
} FDSprite;

@interface FlyingDocksView : NSView
{
  NSMutableArray *icons;
  NSMutableDictionary *scaled;  // AppKit: the icons at the sizes in use
  FDSprite sprites[FD_MAX_SPRITES];
  int count;
  BOOL started;

  // X: see above
  BOOL useX;
  void *dpy;                // Display *
  unsigned long xwin;       // the window
  unsigned long back;       // Pixmap: the screen, off-screen
  unsigned long backPic;    // Picture of it
  void *gc;                 // GC for the copies
  float scale;              // pixels per point
  int width, height;        // of the window, in pixels
  NSMapTable *pictures;     // "icon-size" -> Picture (as a number)
}
- (void) oneStep;
@end
