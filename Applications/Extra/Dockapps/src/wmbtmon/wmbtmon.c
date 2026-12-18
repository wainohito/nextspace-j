/* wmbtmon - Bluetooth devices in a Window Maker dockapp (NEXTSPACE-J)
 *
 * Up to four Bluetooth devices (connected first, then the other paired
 * ones), one per row: the name, the radio signal (four bars) and the
 * battery, each blue (good), yellow (fair) or red (poor).  With three
 * devices or fewer, the bottom row is a gauge of the Bluetooth traffic
 * (received and sent).  A click opens Preferences > Bluetooth.
 *
 * BlueZ (D-Bus, GIO) gives the devices and their batteries (Battery1).
 * The signal is the controller's RSSI of the connection (HCI Read RSSI) and
 * the traffic its byte counters (HCIGETDEVINFO): both are allowed to any
 * user on a raw HCI socket.  For an LE link the RSSI is in dBm; for a
 * BR/EDR link it is relative to the controller's "golden range" (0: good),
 * although some controllers give dBm there too (taken so when below -20).
 *
 * On a scaled screen (Xft.dpi over 110) the dockapp is drawn at twice its
 * size: the Dock shrinks it to its tile (Workspace WM/dockappscale.c), the
 * text stays sharp.
 *
 * Copyright (C) 2026 NEXTSPACE-J.  GPL-2.0-or-later.
 */

#include <errno.h>
#include <locale.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>

#include <X11/Xlib.h>
#include <X11/Xresource.h>
#include <X11/Xutil.h>
#include <X11/Xft/Xft.h>
#include <X11/extensions/shape.h>
#include <gio/gio.h>

#define MAXDEV 4
#define TICK_MS 2000

/* ------------------------------------------------------------- HCI */
/* (as in BlueZ's <bluetooth/hci.h>: not needed to build) */
#ifndef AF_BLUETOOTH
#define AF_BLUETOOTH 31
#endif
#define BTPROTO_HCI 1
#define SOL_HCI 0
#define HCI_FILTER 2
#define HCI_CHANNEL_RAW 0
#define HCIGETDEVINFO _IOR('H', 211, int)
#define HCIGETCONNINFO _IOR('H', 213, int)
#define ACL_LINK 0x01
#define LE_LINK 0x80

struct sockaddr_hci {
  sa_family_t hci_family;
  unsigned short hci_dev;
  unsigned short hci_channel;
};
struct hci_filter {
  uint32_t type_mask;
  uint32_t event_mask[2];
  uint16_t opcode;
};
struct hci_dev_stats {
  uint32_t err_rx, err_tx, cmd_tx, evt_rx, acl_tx, acl_rx, sco_tx, sco_rx;
  uint32_t byte_rx, byte_tx;
};
struct hci_dev_info {
  uint16_t dev_id;
  char name[8];
  uint8_t bdaddr[6];
  uint32_t flags;
  uint8_t type;
  uint8_t features[8];
  uint32_t pkt_type, link_policy, link_mode;
  uint16_t acl_mtu, acl_pkts, sco_mtu, sco_pkts;
  struct hci_dev_stats stat;
};
struct hci_conn_info {
  uint16_t handle;
  uint8_t bdaddr[6];
  uint8_t type, out;
  uint16_t state;
  uint32_t link_mode;
};
struct hci_conn_info_req {
  uint8_t bdaddr[6];
  uint8_t type;
  struct hci_conn_info conn_info[0];
};

static int hci_sock = -1, hci_dev = -1;

static int hci_open(int dev)
{
  struct sockaddr_hci a;
  struct hci_filter f;

  if (hci_sock >= 0 && hci_dev == dev)
    return hci_sock;
  if (hci_sock >= 0)
    close(hci_sock);
  hci_sock = socket(AF_BLUETOOTH, SOCK_RAW | SOCK_CLOEXEC, BTPROTO_HCI);
  hci_dev = dev;
  if (hci_sock < 0)
    return -1;
  memset(&a, 0, sizeof(a));
  a.hci_family = AF_BLUETOOTH;
  a.hci_dev = dev;
  a.hci_channel = HCI_CHANNEL_RAW;
  memset(&f, 0, sizeof(f));
  f.type_mask = 1 << 4;                          /* events */
  f.event_mask[0] = (1 << 0x0e) | (1 << 0x0f);   /* command complete, status */
  if (bind(hci_sock, (struct sockaddr *)&a, sizeof(a)) < 0 ||
      setsockopt(hci_sock, SOL_HCI, HCI_FILTER, &f, sizeof(f)) < 0) {
    close(hci_sock);
    hci_sock = -1;
  }
  return hci_sock;
}

/* bytes received and sent by the adapter; 0 on failure */
static int hci_bytes(int dev, uint32_t *rx, uint32_t *tx)
{
  struct hci_dev_info di;
  int s = hci_open(dev);

  if (s < 0)
    return 0;
  memset(&di, 0, sizeof(di));
  di.dev_id = dev;
  if (ioctl(s, HCIGETDEVINFO, &di) < 0)
    return 0;
  *rx = di.stat.byte_rx;
  *tx = di.stat.byte_tx;
  return 1;
}

static void parse_addr(const char *str, uint8_t b[6])
{
  unsigned v[6] = {0};

  sscanf(str, "%x:%x:%x:%x:%x:%x", &v[0], &v[1], &v[2], &v[3], &v[4], &v[5]);
  for (int i = 0; i < 6; i++)
    b[i] = v[5 - i];   /* little-endian */
}

/* the RSSI of the connection to addr; 0 when unknown */
static int hci_rssi(int dev, const char *addr, int *rssi, int *le)
{
  char buf[sizeof(struct hci_conn_info_req) + sizeof(struct hci_conn_info)];
  struct hci_conn_info_req *cr = (struct hci_conn_info_req *)buf;
  uint8_t types[2] = {ACL_LINK, LE_LINK};
  uint16_t handle = 0;
  int found = 0, s = hci_open(dev);

  if (s < 0)
    return 0;
  for (int i = 0; i < 2 && !found; i++) {
    memset(buf, 0, sizeof(buf));
    parse_addr(addr, cr->bdaddr);
    cr->type = types[i];
    if (ioctl(s, HCIGETCONNINFO, cr) == 0) {
      handle = cr->conn_info[0].handle;
      *le = (types[i] == LE_LINK);
      found = 1;
    }
  }
  if (!found)
    return 0;

  /* Read RSSI: OGF 0x05, OCF 0x0005 */
  uint8_t cmd[6] = {0x01, 0x05, 0x14, 2, handle & 0xff, handle >> 8};
  if (write(s, cmd, sizeof(cmd)) != sizeof(cmd))
    return 0;
  for (int tries = 0; tries < 8; tries++) {
    struct pollfd p = {s, POLLIN, 0};
    uint8_t r[260];
    ssize_t n;

    if (poll(&p, 1, 150) <= 0)
      return 0;
    n = read(s, r, sizeof(r));
    /* 04 0e len ncmd op(2) status handle(2) rssi */
    if (n >= 10 && r[0] == 0x04 && r[1] == 0x0e && r[4] == 0x05 && r[5] == 0x14) {
      if (r[6] != 0 || (r[7] | (r[8] << 8)) != handle)
        return 0;
      *rssi = (int8_t)r[9];
      return 1;
    }
  }
  return 0;
}

/* --------------------------------------------------------- BlueZ */
typedef struct {
  char name[128];
  char addr[18];
  int connected;
  int battery;   /* -1: unknown */
  int signal;    /* 0..4, -1: unknown */
} Dev;

typedef struct {
  int state;     /* 0: no Bluetooth, 1: off, 2: on */
  int hci;       /* hciN */
  int ndev;
  Dev dev[MAXDEV];
} BTState;

static GDBusConnection *bus;

static int devcmp(const void *a, const void *b)
{
  const Dev *x = a, *y = b;

  if (x->connected != y->connected)
    return y->connected - x->connected;
  return g_utf8_collate(x->name, y->name);
}

static int signal_level(int rssi, int le)
{
  if (le || rssi < -20) {    /* dBm */
    if (rssi >= -60) return 4;
    if (rssi >= -70) return 3;
    if (rssi >= -80) return 2;
    return 1;
  }
  if (rssi >= 0) return 4;   /* golden range */
  if (rssi >= -5) return 3;
  if (rssi >= -10) return 2;
  return 1;
}

static void read_state(BTState *st)
{
  GError *err = NULL;
  GVariant *res, *objs, *ifaces;
  GVariantIter it;
  const char *path, *adapter = NULL;
  Dev all[64];
  int nall = 0;

  memset(st, 0, sizeof(*st));
  st->hci = -1;
  if (bus == NULL) {
    bus = g_bus_get_sync(G_BUS_TYPE_SYSTEM, NULL, NULL);
    if (bus == NULL)
      return;
  }
  res = g_dbus_connection_call_sync(bus, "org.bluez", "/",
                                    "org.freedesktop.DBus.ObjectManager",
                                    "GetManagedObjects", NULL,
                                    G_VARIANT_TYPE("(a{oa{sa{sv}}})"),
                                    G_DBUS_CALL_FLAGS_NONE, 1000, NULL, &err);
  if (res == NULL) {
    g_clear_error(&err);
    return;
  }
  objs = g_variant_get_child_value(res, 0);

  /* the first adapter */
  g_variant_iter_init(&it, objs);
  while (g_variant_iter_next(&it, "{&o@a{sa{sv}}}", &path, &ifaces)) {
    GVariant *a = g_variant_lookup_value(ifaces, "org.bluez.Adapter1", NULL);
    if (a != NULL) {
      if (adapter == NULL || strcmp(path, adapter) < 0) {
        gboolean powered = FALSE;
        adapter = path;
        g_variant_lookup(a, "Powered", "b", &powered);
        st->state = powered ? 2 : 1;
        sscanf(strrchr(path, '/') + 1, "hci%d", &st->hci);
      }
      g_variant_unref(a);
    }
    g_variant_unref(ifaces);
  }

  /* its paired or connected devices */
  if (adapter != NULL) {
    g_variant_iter_init(&it, objs);
    while (nall < 64 && g_variant_iter_next(&it, "{&o@a{sa{sv}}}", &path, &ifaces)) {
      GVariant *d = g_variant_lookup_value(ifaces, "org.bluez.Device1", NULL);
      GVariant *b = g_variant_lookup_value(ifaces, "org.bluez.Battery1", NULL);
      const char *ad = NULL, *name = NULL, *addr = NULL;
      gboolean paired = FALSE, connected = FALSE;
      guchar pct;

      if (d != NULL) {
        g_variant_lookup(d, "Adapter", "&o", &ad);
        g_variant_lookup(d, "Paired", "b", &paired);
        g_variant_lookup(d, "Connected", "b", &connected);
        g_variant_lookup(d, "Address", "&s", &addr);
        if (!g_variant_lookup(d, "Alias", "&s", &name))
          g_variant_lookup(d, "Name", "&s", &name);
        if (ad != NULL && strcmp(ad, adapter) == 0 && (paired || connected) && addr) {
          Dev *v = &all[nall++];
          memset(v, 0, sizeof(*v));
          g_strlcpy(v->name, name ? name : addr, sizeof(v->name));
          g_strlcpy(v->addr, addr, sizeof(v->addr));
          v->connected = connected;
          v->battery = (b != NULL && g_variant_lookup(b, "Percentage", "y", &pct)) ? pct : -1;
          v->signal = -1;
        }
        g_variant_unref(d);
      }
      if (b != NULL)
        g_variant_unref(b);
      g_variant_unref(ifaces);
    }
  }
  g_variant_unref(objs);
  g_variant_unref(res);

  qsort(all, nall, sizeof(Dev), devcmp);
  st->ndev = nall < MAXDEV ? nall : MAXDEV;
  memcpy(st->dev, all, st->ndev * sizeof(Dev));
  for (int i = 0; i < st->ndev; i++) {
    int rssi, le = 0;
    if (st->dev[i].connected && st->hci >= 0 &&
        hci_rssi(st->hci, st->dev[i].addr, &rssi, &le))
      st->dev[i].signal = signal_level(rssi, le);
  }
}

/* --------------------------------------------------------- drawing */
static Display *dpy;
static Window win, iconwin;
static Pixmap buf;
static GC gc;
static XftDraw *xd;
static XftFont *font;
static int demo;   /* --demo: made-up devices (to see the look) */
static int S = 1, W = 64;
static int ja;

typedef struct { unsigned short r, g, b; } RGB;
static const RGB C_BLUE = {0x3a, 0x9c, 0xff}, C_YELLOW = {0xf2, 0xc2, 0x1a},
                 C_RED = {0xf0, 0x40, 0x30}, C_TEXT = {0x9c, 0xe8, 0xff},
                 C_DIM = {0x86, 0x8e, 0x96}, C_OFF = {0x4a, 0x50, 0x58},
                 C_BG = {0x2e, 0x31, 0x35}, C_DARK = {0x1a, 0x1a, 0x1a},
                 C_LIGHT = {0xe8, 0xe8, 0xe8}, C_TX = {0x6c, 0xe0, 0x90};

static unsigned long pixel(RGB c)
{
  XColor x;

  x.red = c.r * 257;
  x.green = c.g * 257;
  x.blue = c.b * 257;
  x.flags = DoRed | DoGreen | DoBlue;
  if (!XAllocColor(dpy, DefaultColormap(dpy, DefaultScreen(dpy)), &x))
    return BlackPixel(dpy, DefaultScreen(dpy));
  return x.pixel;
}

static void rect(RGB c, int x, int y, int w, int h)  /* in 64ths */
{
  XSetForeground(dpy, gc, pixel(c));
  XFillRectangle(dpy, buf, gc, x * S, y * S, w * S, h * S);
}

/* The text: Latin in a narrow font, what it lacks (Japanese) in fonts[1] */
static XftFont *fonts[2];

static XftFont *font_for(FcChar32 ch)
{
  if (fonts[1] != NULL && !XftCharExists(dpy, fonts[0], ch))
    return fonts[1];
  return fonts[0];
}

/* width of s in pixels; draws it at (x, y) when c is given */
static int run_text(const char *s, int x, int y, XftColor *c)
{
  const char *p = s;
  int w = 0;

  while (*p) {
    const char *q = p;
    XftFont *f = font_for(g_utf8_get_char(p));
    XGlyphInfo gi;
    while (*q && font_for(g_utf8_get_char(q)) == f)
      q = g_utf8_next_char(q);
    XftTextExtentsUtf8(dpy, f, (FcChar8 *)p, q - p, &gi);
    if (c != NULL)
      XftDrawStringUtf8(xd, c, f, x + w, y, (FcChar8 *)p, q - p);
    w += gi.xOff;
    p = q;
  }
  return w;
}

static void text(XftFont *unused, RGB c, int x, int y, int maxw, const char *s)
{
  XRenderColor rc = {c.r * 257, c.g * 257, c.b * 257, 0xffff};
  XftColor xc;
  char t[200];

  (void)unused;
  g_strlcpy(t, s, sizeof(t));
  if (run_text(t, 0, 0, NULL) > maxw * S) {
    /* cut at a character, with an ellipsis */
    size_t len = strlen(t);
    while (len > 0) {
      char u[210];
      char *q = g_utf8_find_prev_char(t, t + len);
      len = q ? (size_t)(q - t) : 0;
      t[len] = 0;
      g_strchomp(t);
      snprintf(u, sizeof(u), "%s…", t);
      if (run_text(u, 0, 0, NULL) <= maxw * S || len == 0) {
        g_strlcpy(t, u, sizeof(t));
        break;
      }
      len = strlen(t);
    }
  }
  XftColorAllocValue(dpy, DefaultVisual(dpy, DefaultScreen(dpy)),
                     DefaultColormap(dpy, DefaultScreen(dpy)), &rc, &xc);
  run_text(t, x * S, y * S, &xc);
  XftColorFree(dpy, DefaultVisual(dpy, DefaultScreen(dpy)),
               DefaultColormap(dpy, DefaultScreen(dpy)), &xc);
}

static RGB level_color(int good)  /* 2 good, 1 fair, 0 poor */
{
  return good >= 2 ? C_BLUE : good == 1 ? C_YELLOW : C_RED;
}

static void draw_signal(int x, int y, int level)  /* y: row top */
{
  RGB c = level_color(level >= 3 ? 2 : level == 2 ? 1 : 0);

  for (int k = 0; k < 4; k++) {
    int h = 2 + 2 * k;
    rect(level > k ? c : C_OFF, x + 2 * k, y + 10 - h, 1, h);
  }
}

static void draw_battery(int x, int y, int pct)  /* 5 x 10 */
{
  RGB c = pct > 50 ? C_BLUE : pct > 20 ? C_YELLOW : C_RED;
  RGB frame = pct < 0 ? C_OFF : C_DIM;

  rect(frame, x + 1, y, 3, 1);            /* the cap */
  rect(frame, x, y + 1, 5, 9);
  rect(C_BG, x + 1, y + 2, 3, 7);
  if (pct >= 0) {
    int h = (7 * S * pct + 50) / 100;     /* in pixels */
    if (h < S && pct > 0)
      h = S;
    XSetForeground(dpy, gc, pixel(c));
    XFillRectangle(dpy, buf, gc, (x + 1) * S, (y + 9) * S - h, 3 * S, h);
  }
}

static double rate_frac(double bps)
{
  /* log scale up to 256 KB/s (Bluetooth audio uses some 40) */
  if (bps <= 0)
    return 0;
  double f = log10(1 + bps) / log10(1 + 256.0 * 1024);
  return f > 1 ? 1 : f;
}

static void draw_gauge(int y, double rx, double tx)
{
  /* ▼ received, ▲ sent */
  for (int i = 0; i < 3; i++) {
    rect(C_DIM, 6 + i, y + 1 + i, 5 - 2 * i, 1);      /* ▼ */
    rect(C_DIM, 6 + i, y + 10 - i, 5 - 2 * i, 1);     /* ▲ */
  }
  rect(C_OFF, 13, y + 1, 45, 3);
  rect(C_OFF, 13, y + 8, 45, 3);
  int wr = (int)(45 * S * rate_frac(rx) + 0.5), wt = (int)(45 * S * rate_frac(tx) + 0.5);
  XSetForeground(dpy, gc, pixel(C_BLUE));
  if (wr) XFillRectangle(dpy, buf, gc, 13 * S, (y + 1) * S, wr, 3 * S);
  XSetForeground(dpy, gc, pixel(C_TX));
  if (wt) XFillRectangle(dpy, buf, gc, 13 * S, (y + 8) * S, wt, 3 * S);
}

static void paint(const BTState *st, double rx, double tx)
{
  /* the panel: sunken, dark gray */
  rect(C_DARK, 3, 3, 58, 1);
  rect(C_DARK, 3, 3, 1, 58);
  rect(C_LIGHT, 3, 60, 58, 1);
  rect(C_LIGHT, 60, 3, 1, 58);
  rect(C_BG, 4, 4, 56, 56);

  if (st->state == 0 || st->state == 1) {
    const char *l1 = "Bluetooth";
    const char *l2 = st->state == 0 ? (ja ? "なし" : "none") : (ja ? "オフ" : "off");
    text(font, C_DIM, 7, 26, 50, l1);
    text(font, st->state == 0 ? C_DIM : C_RED, 7, 40, 50, l2);
    return;
  }
  if (st->ndev == 0)
    text(font, C_DIM, 6, 14, 52, ja ? "機器なし" : "No devices");
  for (int i = 0; i < st->ndev; i++) {
    const Dev *d = &st->dev[i];
    int y = 5 + 13 * i;
    text(font, d->connected ? C_TEXT : C_DIM, 6, y + 9, 37, d->name);
    if (d->connected && d->signal > 0)
      draw_signal(44, y, d->signal);
    else
      draw_signal(44, y, 0);
    draw_battery(53, y, d->battery);
  }
  if (st->ndev < MAXDEV) {
    rect(C_OFF, 6, 45, 52, 1);   /* a rule above the gauge */
    draw_gauge(47, rx, tx);
  }
}

/* the windows are shaped to the panel (see main): around it is the Dock's
   tile itself, as with the other dockapps */
static void show(void)
{
  XCopyArea(dpy, buf, iconwin, gc, 3 * S, 3 * S, 58 * S, 58 * S, 3 * S, 3 * S);
  XCopyArea(dpy, buf, win, gc, 3 * S, 3 * S, 58 * S, 58 * S, 3 * S, 3 * S);
  XFlush(dpy);
}

/* --------------------------------------------------------- the rest */
static int scale_of_screen(void)
{
  char *rm = XResourceManagerString(dpy), *type;
  XrmValue v;
  int s = 1;

  if (getenv("WMBTMON_SCALE"))
    return atoi(getenv("WMBTMON_SCALE")) >= 2 ? 2 : 1;
  if (rm == NULL)
    return 1;
  XrmInitialize();
  XrmDatabase db = XrmGetStringDatabase(rm);
  if (XrmGetResource(db, "Xft.dpi", "Xft.Dpi", &type, &v) && v.addr && atof(v.addr) > 110)
    s = 2;
  XrmDestroyDatabase(db);
  return s;
}

static void open_preferences(void)
{
  const char *apps[] = {"/Applications/Preferences.app", "/usr/NextSpace/Apps/Preferences.app",
                        "/Library/Applications/Preferences.app", NULL};
  char mod[256] = "";

  for (int i = 0; apps[i]; i++) {
    snprintf(mod, sizeof(mod), "%s/Resources/Bluetooth.preferences", apps[i]);
    if (access(mod, F_OK) == 0)
      break;
    mod[0] = 0;
  }
  if (fork() == 0) {
    setsid();
    if (fork() == 0) {
      if (mod[0])
        execlp("gopen", "gopen", "-a", "Preferences", mod, (char *)NULL);
      execlp("gopen", "gopen", "-a", "Preferences", (char *)NULL);
      _exit(127);
    }
    _exit(0);
  }
  wait(NULL);
}

static double now(void)
{
  struct timeval tv;

  gettimeofday(&tv, NULL);
  return tv.tv_sec + tv.tv_usec / 1e6;
}

int main(int argc, char **argv)
{
  XSizeHints sh;
  XWMHints wh;
  XClassHint ch = {"wmbtmon", "wmbtmon"};
  BTState st;
  uint32_t lrx = 0, ltx = 0;
  double lt = 0, rx = 0, tx = 0, next = 0;
  int scr;
  char fname[96];
  const char *lang = getenv("LC_ALL");

  setlocale(LC_ALL, "");
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--demo") == 0 || strcmp(argv[i], "--demo3") == 0)
      demo = argv[i][6] ? 3 : 4;
    else if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
      printf("usage: wmbtmon [--demo|--demo3]\n"
             "  Bluetooth devices (signal, battery) and traffic in the Dock.\n"
             "  --demo, --demo3  show 4 or 3 made-up devices\n");
      return 0;
    }
  }
  if (lang == NULL || !*lang) lang = getenv("LC_MESSAGES");
  if (lang == NULL || !*lang) lang = getenv("LANG");
  ja = lang && strncmp(lang, "ja", 2) == 0;
  signal(SIGPIPE, SIG_IGN);

  if ((dpy = XOpenDisplay(NULL)) == NULL) {
    fprintf(stderr, "wmbtmon: cannot open display\n");
    return 1;
  }
  scr = DefaultScreen(dpy);
  S = scale_of_screen();
  W = 64 * S;

  sh.flags = USSize | USPosition | PMinSize | PMaxSize;
  sh.x = sh.y = 0;
  sh.width = sh.height = sh.min_width = sh.min_height = sh.max_width = sh.max_height = W;
  win = XCreateSimpleWindow(dpy, RootWindow(dpy, scr), 0, 0, W, W, 0, 0, 0);
  iconwin = XCreateSimpleWindow(dpy, win, 0, 0, W, W, 0, 0, 0);
  /* only the panel: the tile shows around it (a ParentRelative background
     would repeat the tile's picture when the Dock enlarges or shrinks it) */
  {
    XRectangle r = {3 * S, 3 * S, 58 * S, 58 * S};
    XShapeCombineRectangles(dpy, win, ShapeBounding, 0, 0, &r, 1, ShapeSet, Unsorted);
    XShapeCombineRectangles(dpy, iconwin, ShapeBounding, 0, 0, &r, 1, ShapeSet, Unsorted);
  }
  XSetWMNormalHints(dpy, win, &sh);
  XSetClassHint(dpy, win, &ch);
  XStoreName(dpy, win, "wmbtmon");
  wh.flags = StateHint | IconWindowHint | IconPositionHint | WindowGroupHint;
  wh.initial_state = WithdrawnState;
  wh.icon_window = iconwin;
  wh.icon_x = wh.icon_y = 0;
  wh.window_group = win;
  XSetWMHints(dpy, win, &wh);
  XSetCommand(dpy, win, argv, argc);
  XSelectInput(dpy, win, ExposureMask | ButtonPressMask | StructureNotifyMask);
  XSelectInput(dpy, iconwin, ExposureMask | ButtonPressMask | StructureNotifyMask);
  XMapWindow(dpy, win);

  buf = XCreatePixmap(dpy, win, W, W, DefaultDepth(dpy, scr));
  gc = XCreateGC(dpy, win, 0, NULL);
  xd = XftDrawCreate(dpy, buf, DefaultVisual(dpy, scr), DefaultColormap(dpy, scr));
  snprintf(fname, sizeof(fname), "Nimbus Sans Narrow,DejaVu Sans:pixelsize=%d", 9 * S);
  font = fonts[0] = XftFontOpenName(dpy, scr, fname);
  snprintf(fname, sizeof(fname), "Sans:lang=ja:pixelsize=%d", 9 * S);
  fonts[1] = XftFontOpenName(dpy, scr, fname);

  for (;;) {
    double t = now();
    if (t >= next) {
      uint32_t r = 0, x = 0;
      read_state(&st);
      if (demo) {
        static const Dev fake[4] = {
          {"Magic Keyboard", "", 1, 82, 4}, {"MX Master 3", "", 1, 35, 2},
          {"WH-1000XM4", "", 1, 12, 1}, {"Galaxy Buds", "", 0, -1, -1}};
        st.state = 2;
        st.ndev = demo;
        memcpy(st.dev, fake, sizeof(fake));
      }
      if (st.hci >= 0 && hci_bytes(st.hci, &r, &x)) {
        if (lt > 0 && t > lt) {
          rx = (uint32_t)(r - lrx) / (t - lt);
          tx = (uint32_t)(x - ltx) / (t - lt);
        }
        lrx = r, ltx = x, lt = t;
      }
      else {
        rx = tx = 0;
        lt = 0;
      }
      if (demo)
        rx = 40000 + 20000 * sin(t), tx = 3000 + 2000 * cos(t / 2);
      paint(&st, rx, tx);
      show();
      next = t + TICK_MS / 1000.0;
    }
    while (XPending(dpy)) {
      XEvent ev;
      XNextEvent(dpy, &ev);
      switch (ev.type) {
        case Expose:
          if (ev.xexpose.count == 0)
            show();
          break;
        case ButtonPress:
          if (ev.xbutton.button == Button1)
            open_preferences();
          break;
        case DestroyNotify:
          XCloseDisplay(dpy);
          return 0;
      }
    }
    {
      fd_set fds;
      struct timeval tv;
      double wait_s = next - now();
      if (wait_s < 0) wait_s = 0;
      tv.tv_sec = (long)wait_s;
      tv.tv_usec = (long)((wait_s - tv.tv_sec) * 1e6);
      FD_ZERO(&fds);
      FD_SET(ConnectionNumber(dpy), &fds);
      select(ConnectionNumber(dpy) + 1, &fds, NULL, NULL, &tv);
    }
  }
}
