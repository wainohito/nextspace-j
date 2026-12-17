/*
 *  timing.c - timing part
 *
 *  Copyright (C) 2003 Draghicioiu Mihai <misuceldestept@go.ro>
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
 *  Foundation, Inc., 59 Temple Street #330, Boston, MA 02111-1307, USA.
 */

#include <stdio.h>
#include <sys/time.h>
#include <sys/select.h>

#include "draw.h"
#include "options.h"
#include "cpu_linux.h"

/* NEXTSPACE-J: the display used to be updated from a SIGALRM handler, which
 * called Xlib while the main loop could be inside Xlib (a deadlock waiting
 * to happen: SIGTERM, whose handler also called Xlib, hung the dockapp).
 * The main loop now waits for X events with select() until the next update
 * is due (wait_timer), and nothing runs Xlib in a signal handler. */

static struct timeval next_update;

static void add_interval(struct timeval *tv)
{
 tv->tv_sec  += opt_timer_miliseconds / 1000;
 tv->tv_usec += (opt_timer_miliseconds % 1000) * 1000;
 if(tv->tv_usec >= 1000000)
 {
  tv->tv_sec++;
  tv->tv_usec -= 1000000;
 }
}

void start_timer()
{
 gettimeofday(&next_update, NULL);
 next_update.tv_sec += 2;
}

/* Wait until the X connection fd has input or the next update is due, then
 * update if it is due.  Returns early (EINTR) when a signal arrives. */
void wait_timer(int fd)
{
 struct timeval now, timeout;
 fd_set fds;

 gettimeofday(&now, NULL);
 if(!timercmp(&now, &next_update, <))
 {
  cpu_getusage();
  draw_window();
  add_interval(&next_update);
  if(!timercmp(&now, &next_update, <))  /* fell behind (suspend...) */
  {
   next_update = now;
   add_interval(&next_update);
  }
  return;
 }
 timersub(&next_update, &now, &timeout);
 FD_ZERO(&fds);
 FD_SET(fd, &fds);
 select(fd + 1, &fds, NULL, NULL, &timeout);
}

void stop_timer()
{
}
