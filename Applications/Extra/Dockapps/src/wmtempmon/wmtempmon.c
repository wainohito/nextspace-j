/* wmtempmon - temperatures in a Window Maker dockapp (NEXTSPACE-J)
 *
 * Four temperatures: CPU, GPU, SSD and chipset.  A click shows the other
 * four (memory, Wi-Fi, palm rest, air), another click the first ones again;
 * a right click opens TempMon.app, which shows all sensors.  Blue: normal,
 * yellow: warm, red: hot.
 *
 * Made to take next to no CPU: it wakes up every two seconds, reads only the
 * four sensors it shows (the files stay open) and draws only the rows whose
 * number has changed, so that most of the time neither the X server nor the
 * Dock (which enlarges or shrinks the picture) has anything to do.
 *
 * On a scaled screen (Xft.dpi over 110) it is drawn at twice its size, as
 * wmbtmon: the Dock shrinks it to its tile (Workspace WM/dockappscale.c).
 *
 * Copyright (C) 2026 NEXTSPACE-J.  GPL-2.0-or-later.
 */
#include <locale.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/select.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <X11/Xlib.h>
#include <X11/Xresource.h>
#include <X11/Xutil.h>
#include <X11/Xft/Xft.h>
#include <X11/extensions/shape.h>

#include "sensors.h"

#define ROWS 4
#define NOT_DRAWN (-2000)

typedef struct { unsigned char r, g, b; } RGB;
static const RGB C_BLUE = {0x6c, 0xb8, 0xff}, C_YELLOW = {0xf2, 0xc2, 0x1a},
                 C_RED = {0xff, 0x58, 0x48}, C_TEXT = {0xc8, 0xce, 0xd4},
                 C_DIM = {0x86, 0x8e, 0x96}, C_BG = {0x2e, 0x31, 0x35},
                 C_DARK = {0x1a, 0x1a, 0x1a}, C_LIGHT = {0xe8, 0xe8, 0xe8};

static const char *const names[2][NROLES] = {
  {"CPU", "GPU", "SSD", "Chip", "Mem", "Wi-Fi", "Palm", "Air"},
  {"CPU", "GPU", "SSD", "チップ", "メモリ", "Wi-Fi", "手元", "外気"}};

static Display *dpy;
static Window win, iconwin;
static Pixmap buf;
static GC gc;
static XftDraw *xd;
static XftFont *latin, *japanese, *digits;
static int S = 1, ja;

static Sensor *sensors;
static int nsensors;
static const Sensor *role[NROLES];
static char other[NROLES][24];   /* the name, where another sensor fills in */
static int page, shown[ROWS];

/* ---------------------------------------------------------- drawing */
static unsigned long pixel(RGB c)
{
  XColor x = {0, c.r * 257, c.g * 257, c.b * 257, DoRed | DoGreen | DoBlue, 0};

  XAllocColor(dpy, DefaultColormap(dpy, DefaultScreen(dpy)), &x);
  return x.pixel;
}

static void rect(RGB c, int x, int y, int w, int h)  /* in 64ths */
{
  XSetForeground(dpy, gc, pixel(c));
  XFillRectangle(dpy, buf, gc, x * S, y * S, w * S, h * S);
}

/* from x, or up to it when right is set */
static void text(XftFont *f, RGB c, int x, int y, int right, const char *s)
{
  Visual *v = DefaultVisual(dpy, DefaultScreen(dpy));
  Colormap m = DefaultColormap(dpy, DefaultScreen(dpy));
  XRenderColor rc = {c.r * 257, c.g * 257, c.b * 257, 0xffff};
  XGlyphInfo gi;
  XftColor xc;
  int len = strlen(s), px = x * S;

  if (f == NULL || !XftColorAllocValue(dpy, v, m, &rc, &xc))
    return;
  if (right) {
    XftTextExtentsUtf8(dpy, f, (const FcChar8 *)s, len, &gi);
    px -= gi.xOff;
  }
  XftDrawStringUtf8(xd, &xc, f, px, y * S, (const FcChar8 *)s, len);
  XftColorFree(dpy, v, m, &xc);
}

static void show(int y, int h)  /* in 64ths; only the panel, see main */
{
  XCopyArea(dpy, buf, iconwin, gc, 3 * S, y * S, 58 * S, h * S, 3 * S, y * S);
  XCopyArea(dpy, buf, win, gc, 3 * S, y * S, 58 * S, h * S, 3 * S, y * S);
}

static void draw_row(int i)
{
  const Sensor *s = role[page * ROWS + i];
  const char *name = other[page * ROWS + i][0] ? other[page * ROWS + i] : names[ja][page * ROWS + i];
  int y = 5 + 14 * i - (i > 1), t = shown[i];   /* 5 18 32 46: in 56 */
  char num[16];

  rect(C_BG, 4, y, 56, 13);
  text((name[0] & 0x80) ? japanese : latin, s ? C_TEXT : C_DIM, 6, y + 10, 0, name);
  if (s == NULL || t == TEMP_NONE)
    text(digits, C_DIM, 58, y + 11, 1, "--");
  else {
    snprintf(num, sizeof(num), "%d°", t);
    text(digits, t >= s->hot ? C_RED : t >= s->warm ? C_YELLOW : C_BLUE, 58, y + 11, 1, num);
  }
  show(y, 13);
}

static void draw_panel(void)
{
  rect(C_DARK, 3, 3, 58, 1);
  rect(C_DARK, 3, 3, 1, 58);
  rect(C_LIGHT, 3, 60, 58, 1);
  rect(C_LIGHT, 60, 3, 1, 58);
  rect(C_BG, 4, 4, 56, 56);
  show(3, 58);
}

/* ---------------------------------------------------------- sensors */
static void scan(void)
{
  sensors_free(sensors, nsensors);
  nsensors = sensors_scan(&sensors);
  memset(role, 0, sizeof(role));
  memset(other, 0, sizeof(other));
  for (int i = 0; i < nsensors; i++)
    if (sensors[i].role != ROLE_NONE)
      role[sensors[i].role] = &sensors[i];
  /* the second four are mostly a Mac's: elsewhere, the sensors that are
     there and not shown yet take the empty places, by their own name */
  for (int i = 0, k = ROWS; i < nsensors; i++) {
    const char *label = strchr(sensors[i].key, ' ');
    if (sensors[i].role != ROLE_NONE)
      continue;
    while (k < NROLES && role[k] != NULL)
      k++;
    if (k == NROLES)
      break;
    /* "Core 0", but "acpitz" where there is only a number */
    if (label != NULL && strspn(label + 1, "0123456789") != strlen(label + 1))
      snprintf(other[k], sizeof(other[k]), "%.6s", label + 1);
    else
      snprintf(other[k], sizeof(other[k]), "%.6s", sensors[i].key);
    role[k] = &sensors[i];
    sensors[i].role = k;
  }
  for (int i = 0; i < nsensors; i++) {
    if (sensors[i].role == ROLE_NONE) {
      close(sensors[i].fd);
      sensors[i].fd = -1;
    }
  }
}

static void update(int all)
{
  int rescanned = 0;

  if (all)
    for (int i = 0; i < ROWS; i++)
      shown[i] = NOT_DRAWN;
  for (int i = 0; i < ROWS; i++) {
    const Sensor *s = role[page * ROWS + i];
    int t = s ? sensor_read(s, shown[i] == NOT_DRAWN ? TEMP_NONE : shown[i]) : TEMP_NONE;

    if (t == TEMP_GONE) {       /* its driver was loaded again */
      if (!rescanned++) {
        scan();
        i = -1;
        continue;
      }
      t = TEMP_NONE;
    }
    if (t != shown[i]) {
      shown[i] = t;
      draw_row(i);
    }
  }
  XFlush(dpy);
}

/* --------------------------------------------------------- the rest */
static int scale_of_screen(void)
{
  char *rm = XResourceManagerString(dpy), *type;
  XrmDatabase db;
  XrmValue v;
  int s = 1;

  if (rm == NULL)
    return 1;
  XrmInitialize();
  db = XrmGetStringDatabase(rm);
  if (XrmGetResource(db, "Xft.dpi", "Xft.Dpi", &type, &v) && v.addr && atof(v.addr) > 110)
    s = 2;
  XrmDestroyDatabase(db);
  return s;
}

/* started, or brought to the front when it is running */
static void open_tempmon(void)
{
  pid_t pid = fork();

  if (pid == 0) {
    close(ConnectionNumber(dpy));
    setsid();
    if (fork() == 0) {
      execlp("gopen", "gopen", "-a", "TempMon", (char *)NULL);
      perror("wmtempmon: gopen");
      _exit(127);
    }
    _exit(0);
  }
  if (pid > 0)
    waitpid(pid, NULL, 0);
}

static XftFont *open_font(const char *name, int size)
{
  char full[128];

  snprintf(full, sizeof(full), "%s:pixelsize=%d", name, size * S);
  return XftFontOpenName(dpy, DefaultScreen(dpy), full);
}

int main(int argc, char **argv)
{
  XSizeHints sh;
  XWMHints wh;
  XClassHint ch = {"wmtempmon", "wmtempmon"};
  const char *lang = getenv("LC_ALL");
  int interval = 2, scr, W;
  time_t next = 0;

  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "-i") == 0 && i + 1 < argc && atoi(argv[i + 1]) > 0)
      interval = atoi(argv[++i]);
    else if (strcmp(argv[i], "--list") == 0) {
      nsensors = sensors_scan(&sensors);
      for (int k = 0; k < nsensors; k++)
        printf("%d %-24s %-28s %4d C%s%s\n", sensors[k].group, sensors[k].key, sensors[k].en,
               sensor_read(&sensors[k], TEMP_NONE), sensors[k].role != ROLE_NONE ? "  dock: " : "",
               sensors[k].role != ROLE_NONE ? names[0][sensors[k].role] : "");
      return 0;
    }
    else {
      int help = strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0;
      fprintf(help ? stdout : stderr,
              "usage: wmtempmon [-i seconds] [--list]\n"
              "  Temperatures in the Dock: CPU, GPU, SSD, chipset; a click shows\n"
              "  the other four, a right click opens TempMon.\n"
              "  -i seconds  between two readings (default 2)\n"
              "  --list      print all sensors and exit\n");
      return help ? 0 : 1;
    }
  }
  if (lang == NULL || !*lang) lang = getenv("LC_MESSAGES");
  if (lang == NULL || !*lang) lang = getenv("LANG");
  ja = lang && strncmp(lang, "ja", 2) == 0;
  setlocale(LC_ALL, "");
  /* the kernel may wake us together with others */
  prctl(PR_SET_TIMERSLACK, 50000000UL, 0, 0, 0);

  if ((dpy = XOpenDisplay(NULL)) == NULL) {
    fprintf(stderr, "wmtempmon: cannot open display\n");
    return 1;
  }
  scr = DefaultScreen(dpy);
  S = scale_of_screen();
  W = 64 * S;

  memset(&sh, 0, sizeof(sh));
  sh.flags = USSize | USPosition | PMinSize | PMaxSize;
  sh.width = sh.height = sh.min_width = sh.min_height = sh.max_width = sh.max_height = W;
  win = XCreateSimpleWindow(dpy, RootWindow(dpy, scr), 0, 0, W, W, 0, 0, 0);
  iconwin = XCreateSimpleWindow(dpy, win, 0, 0, W, W, 0, 0, 0);
  {
    /* only the panel: around it is the Dock's tile itself */
    XRectangle r = {3 * S, 3 * S, 58 * S, 58 * S};
    XShapeCombineRectangles(dpy, win, ShapeBounding, 0, 0, &r, 1, ShapeSet, Unsorted);
    XShapeCombineRectangles(dpy, iconwin, ShapeBounding, 0, 0, &r, 1, ShapeSet, Unsorted);
  }
  XSetWMNormalHints(dpy, win, &sh);
  XSetClassHint(dpy, win, &ch);
  XStoreName(dpy, win, "wmtempmon");
  memset(&wh, 0, sizeof(wh));
  wh.flags = StateHint | IconWindowHint | IconPositionHint | WindowGroupHint;
  wh.initial_state = WithdrawnState;
  wh.icon_window = iconwin;
  wh.window_group = win;
  XSetWMHints(dpy, win, &wh);
  XSetCommand(dpy, win, argv, argc);
  XSelectInput(dpy, win, ExposureMask | ButtonPressMask | StructureNotifyMask);
  XSelectInput(dpy, iconwin, ExposureMask | ButtonPressMask);
  XMapWindow(dpy, win);

  buf = XCreatePixmap(dpy, win, W, W, DefaultDepth(dpy, scr));
  gc = XCreateGC(dpy, win, 0, NULL);
  XSetGraphicsExposures(dpy, gc, False);   /* no NoExpose event per copy */
  xd = XftDrawCreate(dpy, buf, DefaultVisual(dpy, scr), DefaultColormap(dpy, scr));
  latin = open_font("Nimbus Sans Narrow,DejaVu Sans", 10);
  japanese = open_font("Sans:lang=ja", 9);
  digits = open_font("Nimbus Sans,DejaVu Sans:bold", 12);

  scan();
  draw_panel();
  update(1);
  for (;;) {
    struct timespec t;
    struct timeval tv;
    fd_set fds;

    while (XPending(dpy)) {
      XEvent ev;
      XNextEvent(dpy, &ev);
      if (ev.type == Expose && ev.xexpose.count == 0)
        show(3, 58);
      else if (ev.type == ButtonPress && ev.xbutton.button == Button1) {
        page = !page;
        update(1);
      }
      else if (ev.type == ButtonPress && ev.xbutton.button == Button3)
        open_tempmon();
      else if (ev.type == DestroyNotify && ev.xdestroywindow.window == win)
        return 0;
    }
    XFlush(dpy);

    /* at whole multiples of the interval, as TempMon: one wake-up for both */
    clock_gettime(CLOCK_REALTIME, &t);
    if (t.tv_sec >= next || next - t.tv_sec > interval) {
      if (next != 0)
        update(0);
      next = (t.tv_sec / interval + 1) * interval;
      if (XPending(dpy))
        continue;
      clock_gettime(CLOCK_REALTIME, &t);
    }
    tv.tv_sec = next - t.tv_sec - 1;
    tv.tv_usec = (1000000000L - t.tv_nsec) / 1000;
    if (tv.tv_sec < 0)
      tv.tv_sec = tv.tv_usec = 0;
    if (tv.tv_usec >= 1000000) {
      tv.tv_sec++;
      tv.tv_usec -= 1000000;
    }
    FD_ZERO(&fds);
    FD_SET(ConnectionNumber(dpy), &fds);
    select(ConnectionNumber(dpy) + 1, &fds, NULL, NULL, &tv);
  }
}
