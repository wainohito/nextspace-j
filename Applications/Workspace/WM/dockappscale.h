/* dockappscale.h - Window Maker dockapps enlarged to the scaled icon tile
 *
 * NEXTSPACE-J: HiDPI.  Dockapps draw a 64x64 (or smaller) icon window.  With
 * a scale factor above 1 the icon tile is larger (96 pixels at 1.5): the
 * dockapp's window is then kept off the screen, redirected with Composite,
 * and drawn enlarged into the tile with Render; the clicks and the pointer
 * motion on the tile are sent to the dockapp at the reduced position.
 */

#ifndef __WORKSPACE_WM_DOCKAPPSCALE__
#define __WORKSPACE_WM_DOCKAPPSCALE__

#include "icon.h"

/* Put the icon's dockapp (icon->icon_win) in the icon enlarged.  False when
   it is not to be enlarged (no scale, a dockapp as large as the tile, no
   Composite or Render): the caller then reparents it into the tile. */
Bool wDockappScaleAttach(WIcon *icon);
/* Give the dockapp window back to the icon (or to nothing: it may be gone)
   and free what was made for it */
void wDockappScaleDetach(WIcon *icon);
Bool wDockappScaleIsScaled(WIcon *icon);
/* Draw the dockapp into its icon */
void wDockappScalePaint(WIcon *icon);
/* A button press on the icon: True if it was sent to the dockapp (with the
   motion and the release that follow it) */
Bool wDockappScaleButtonPress(WIcon *icon, XEvent *event);
/* Damage, motion and crossing events for the enlarged dockapps: True if the
   event needs no other handling */
Bool wDockappScaleHandleEvent(XEvent *event);

#endif
