/*
 *  Workspace window manager
 *  Copyright (c) 2015-2021 Sergii Stoian
 *
 *  WINGs library (Window Maker)
 *  Copyright (c) 1997-2003 Alfredo K. Kojima
 *  Copyright (c) 2001 Dan Pascu
 *  Copyright (c) 2014 Window Maker Team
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
 *  You should have received a copy of the GNU General Public License
 *  along with this program; if not, write to the Free Software
 *  Foundation, Inc., 51 Franklin St, Fifth Floor, Boston,
 *  MA 02110-1301, USA.
 */

#ifndef __WORKSPACE_WM_CORE_UTIL__
#define __WORKSPACE_WM_CORE_UTIL__

#include <sys/types.h>

/* ---[ WINGs/memory.c ]-------------------------------------------------- */

void *wmalloc(size_t size);
void *wrealloc(void *ptr, size_t newsize);
void *wretain(void *ptr);
void wrelease(void *ptr);
void wfree(void *ptr);

/* ---[ WINGs/usleep.c ]-------------------------------------------------- */

void wusleep(unsigned int usec);

/* ---[ NEXTSPACE-J: scaling for high resolution screens ]---------------- */

/* The user's scale factor (GSScaleFactor of NSGlobalDomain, 1.0 to 3.0),
   set by Workspace before the window manager starts and constant for the
   session.  Sizes in pixels of the defaults, fonts, images and the
   constants below are multiplied by it. */
extern float WMScaleFactor;

/* `v` pixels at the scale factor, rounded */
static inline int WMScaleInt(int v)
{
  return (int)(v * WMScaleFactor + (v < 0 ? -0.5f : 0.5f));
}

/* `v` pixels at the scale factor in pixels at 1.0 (points), rounded */
static inline int WMUnscaleInt(int v)
{
  return (int)(v / WMScaleFactor + (v < 0 ? -0.5f : 0.5f));
}

#endif /* __WORKSPACE_WM_CORE_UTIL__ */
