/*
 * nextspace-focusboost: give the application with the active window more CPU.
 *
 * Like BeOS/Haiku, the program the user is working with should win over
 * everything that runs in the background.  On a slow machine (Atom, one core
 * with HT) this matters more than any single setting of the browser.
 *
 * - watches _NET_ACTIVE_WINDOW on the root window
 * - finds the owning process with the X-Resource extension (_NET_WM_PID as
 *   fallback), then that process and all its descendants (Firefox and
 *   Chromium keep their pages in child processes)
 * - sets every thread of them to nice FG_NICE, and puts the previous
 *   foreground application back to 0
 * - gives the X server the same priority: it draws for the foreground app
 * - rescans the foreground tree every RESCAN_MS for new threads/processes
 *
 * Needs CAP_SYS_NICE to lower nice values (nextspace-j-ja's postinst sets it
 * with setcap; started by nextspace-autostart).
 * Only threads whose nice is exactly 0 or FG_NICE are touched, so a nice
 * value set by the user (e.g. a "nice -n 10" job) is left alone.  With that
 * capability it could change any process: it touches only the user's own
 * processes (and the X server), and never goes below FG_NICE (-n is
 * clamped), so it gives no one more than the session's own programs had.
 */
#include <X11/Xlib.h>
#include <X11/Xatom.h>
#include <X11/extensions/XRes.h>
#include <dirent.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#define FG_NICE   -5
#define X_NICE    -5
#define RESCAN_MS 2000
#define MAXP      512

static int fg_nice = FG_NICE;
static pid_t cur[MAXP];
static int ncur;
static int verbose;

static int read_children(pid_t pid, pid_t *out, int n, int max)
{
  char path[64];
  DIR *d;
  struct dirent *e;

  snprintf(path, sizeof path, "/proc/%d/task", pid);
  if (!(d = opendir(path)))
    return n;
  while ((e = readdir(d)) && n < max) {
    char cp[320];
    FILE *f;
    int c;
    if (e->d_name[0] == '.')
      continue;
    snprintf(cp, sizeof cp, "/proc/%d/task/%s/children", pid, e->d_name);
    if (!(f = fopen(cp, "r")))
      continue;
    while (n < max && fscanf(f, "%d", &c) == 1) {
      int i, dup = 0;
      for (i = 0; i < n; i++)
        if (out[i] == c) { dup = 1; break; }
      if (!dup)
        out[n++] = c;
    }
    fclose(f);
  }
  closedir(d);
  return n;
}

/* pid and all its descendants */
static int tree(pid_t root, pid_t *out, int max)
{
  int n = 0, i;
  if (root <= 1)
    return 0;
  out[n++] = root;
  for (i = 0; i < n && n < max; i++)
    n = read_children(out[i], out, n, max);
  return n;
}

/* set nice of every thread of pid; only from -> to (keeps user settings) */
static void renice_threads(pid_t pid, int from, int to)
{
  char path[64];
  DIR *d;
  struct dirent *e;

  snprintf(path, sizeof path, "/proc/%d/task", pid);
  if (!(d = opendir(path)))
    return;
  while ((e = readdir(d))) {
    int tid, now;
    if (e->d_name[0] == '.')
      continue;
    tid = atoi(e->d_name);
    errno = 0;
    now = getpriority(PRIO_PROCESS, tid);
    if (errno || now == to || now != from)
      continue;
    if (setpriority(PRIO_PROCESS, tid, to) < 0 && verbose)
      fprintf(stderr, "focusboost: %d: %s\n", tid, strerror(errno));
  }
  closedir(d);
}

/* the user's own process (not one another window claims with _NET_WM_PID) */
static int own(pid_t pid)
{
  char path[64];
  struct stat st;
  snprintf(path, sizeof path, "/proc/%d", pid);
  return stat(path, &st) == 0 && st.st_uid == getuid();
}

static int in_list(pid_t p, pid_t *l, int n)
{
  int i;
  for (i = 0; i < n; i++)
    if (l[i] == p)
      return 1;
  return 0;
}

static pid_t window_pid(Display *dpy, Window w)
{
  XResClientIdSpec spec = { w, XRES_CLIENT_ID_PID_MASK };
  XResClientIdValue *vals = NULL;
  long nvals = 0, i;
  pid_t pid = 0;
  Atom type;
  int fmt;
  unsigned long nitems, after;
  unsigned char *prop = NULL;
  static Atom net_wm_pid;

  if (XResQueryClientIds(dpy, 1, &spec, &nvals, &vals) == Success) {
    for (i = 0; i < nvals; i++)
      if (XResGetClientIdType(&vals[i]) == XRES_CLIENT_ID_PID)
        pid = XResGetClientPid(&vals[i]);
    XResClientIdsDestroy(nvals, vals);
  }
  if (pid > 0)
    return pid;
  if (!net_wm_pid)
    net_wm_pid = XInternAtom(dpy, "_NET_WM_PID", False);
  if (XGetWindowProperty(dpy, w, net_wm_pid, 0, 1, False, XA_CARDINAL, &type, &fmt,
                         &nitems, &after, &prop) == Success && prop) {
    if (nitems == 1)
      pid = *(unsigned long *)prop;
    XFree(prop);
  }
  return pid;
}

static Window active_window(Display *dpy, Atom net_active)
{
  Atom type;
  int fmt;
  unsigned long nitems, after;
  unsigned char *prop = NULL;
  Window w = None;

  if (XGetWindowProperty(dpy, DefaultRootWindow(dpy), net_active, 0, 1, False,
                         XA_WINDOW, &type, &fmt, &nitems, &after, &prop) == Success && prop) {
    if (nitems == 1)
      w = *(Window *)prop;
    XFree(prop);
  }
  return w;
}

/* boost the tree of root; put the previous foreground back */
static void boost(pid_t root)
{
  pid_t next[MAXP];
  int n = own(root) ? tree(root, next, MAXP) : 0, i, m = 0;

  for (i = 0; i < n; i++)
    if (own(next[i]))
      next[m++] = next[i];
  n = m;

  for (i = 0; i < ncur; i++)
    if (!in_list(cur[i], next, n))
      renice_threads(cur[i], fg_nice, 0);
  for (i = 0; i < n; i++)
    renice_threads(next[i], 0, fg_nice);
  memcpy(cur, next, n * sizeof(pid_t));
  ncur = n;
}

static void boost_xserver(void)
{
  DIR *d = opendir("/proc");
  struct dirent *e;
  if (!d)
    return;
  while ((e = readdir(d))) {
    char path[64], comm[32] = "";
    FILE *f;
    int pid = atoi(e->d_name);
    if (pid <= 0)
      continue;
    snprintf(path, sizeof path, "/proc/%d/comm", pid);
    if (!(f = fopen(path, "r")))
      continue;
    if (fgets(comm, sizeof comm, f) && !strcmp(comm, "Xorg\n"))
      renice_threads(pid, 0, X_NICE);
    fclose(f);
  }
  closedir(d);
}

static volatile sig_atomic_t quit;
static void on_signal(int s) { (void)s; quit = 1; }

int main(int argc, char **argv)
{
  Display *dpy;
  Atom net_active;
  pid_t fg = 0;
  int i;

  for (i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "-v"))
      verbose = 1;
    else if (!strcmp(argv[i], "-n") && i + 1 < argc) {
      fg_nice = atoi(argv[++i]);
      if (fg_nice < FG_NICE) fg_nice = FG_NICE;
      if (fg_nice > 0) fg_nice = 0;
    }
    else {
      fprintf(stderr, "usage: %s [-v] [-n nice]\n", argv[0]);
      return 2;
    }
  }
  if (!(dpy = XOpenDisplay(NULL))) {
    fprintf(stderr, "focusboost: cannot open display\n");
    return 1;
  }
  signal(SIGTERM, on_signal);
  signal(SIGINT, on_signal);
  signal(SIGHUP, on_signal);
  net_active = XInternAtom(dpy, "_NET_ACTIVE_WINDOW", False);
  XSelectInput(dpy, DefaultRootWindow(dpy), PropertyChangeMask);
  boost_xserver();

  while (!quit) {
    struct pollfd pfd = { ConnectionNumber(dpy), POLLIN, 0 };
    int changed = 0;

    while (XPending(dpy)) {
      XEvent ev;
      XNextEvent(dpy, &ev);
      if (ev.type == PropertyNotify && ev.xproperty.atom == net_active)
        changed = 1;
    }
    if (changed || !fg) {
      Window w = active_window(dpy, net_active);
      pid_t p = w ? window_pid(dpy, w) : 0;
      if (p > 0 && p != getpid() && p != fg) {
        fg = p;
        if (verbose)
          fprintf(stderr, "focusboost: foreground pid %d\n", fg);
      }
    }
    if (fg)
      boost(fg);
    if (poll(&pfd, 1, RESCAN_MS) < 0 && errno != EINTR)
      break;
  }
  /* put everything back */
  for (i = 0; i < ncur; i++)
    renice_threads(cur[i], fg_nice, 0);
  XCloseDisplay(dpy);
  return 0;
}
