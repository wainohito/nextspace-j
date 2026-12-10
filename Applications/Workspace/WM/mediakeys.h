/*
 * Workspace window manager: volume, display brightness and keyboard
 * backlight keys (XF86Audio*, XF86MonBrightness*, XF86KbdBrightness*).
 */

#ifndef __WORKSPACE_WM_MEDIAKEYS__
#define __WORKSPACE_WM_MEDIAKEYS__

#include <X11/Xlib.h>

/* Grab the keys on the root window, with any modifier, so that they work
   whatever window has the focus. */
void wMediaKeysGrab(Window root_win);

/* Returns True if the event was one of the keys (and starts its action). */
Bool wMediaKeysHandleKeyPress(XKeyEvent *event);

#endif /* __WORKSPACE_WM_MEDIAKEYS__ */
