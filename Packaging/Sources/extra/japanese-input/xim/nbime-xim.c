/* nbime-xim: NBInputMethod for the applications that know only XIM
 * (xterm, Emacs, Tk, Java, GTK 2, SDL, the dockapps; NEXTSPACE-J).
 *
 * Two programs. This one is the desk: it runs for the whole session
 * (XMODIFIERS=@im=nbime), owns the XIM server and translates the keys,
 * and is small: no conversion, no window, no GLib. The conversion and
 * the candidate window are nbime-xim-conv (core/nbcore.c, as in the GTK
 * and Qt applications), which the desk starts when an XIM application
 * takes the focus or a key, and which ends when no XIM application is
 * left or after 10 minutes without a key from one.
 *
 * GNUstep applications open XIM too (libs-back); their keys go back to
 * them untouched: NBInputMethod.bundle converts there.
 *
 * The talk with nbime-xim-conv, on a socket pair (its stdin), lines of
 * fields split by tabs; text escaped (\\ \t \n):
 *   desk -> conv
 *     APP <id> <enabled 0|1|-1> <name>    an application (id: its pid)
 *     IC <ic> <id> <preedit 0|1>          a context; preedit: drawn by
 *                                         the application (on-the-spot)
 *     FOCUS <ic> <x> <y> <w> <h>          the caret, on the screen
 *     UNFOCUS <ic>
 *     KEY <ic> <keysym> <mods> <time> <press> <modifier> <x> <y> <w> <h>
 *                                         answered by DONE
 *     RESET <ic>                          what was typed goes in; DONE
 *     DESTROY <ic>
 *     APPGONE <id>
 *   conv -> desk
 *     COMMIT <ic> <text>
 *     PREEDIT <ic> <caret> <n> (<start> <end> <focused>)*n <text>
 *                                         (bytes; on-the-spot only)
 *     MODE <id> <0|1>                     Japanese input on or off
 *     DONE <used 0|1>
 */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
#include <xcb/xcb.h>
#include <xcb/xkb.h>
#include <xcb/res.h>
#include <xkbcommon/xkbcommon-x11.h>
#include <xcb-imdkit/imdkit.h>
#include <xcb-imdkit/encoding.h>

#define KEY_WAIT_MS 8000	/* the engine's own limits: 2 s a request, 3 s to start */
#define ID_NO_PID 0x40000000	/* ids of applications whose pid isn't known */

/* NB_SHIFT... of core/nbcore.h */
enum { NB_SHIFT = 1, NB_CONTROL = 2, NB_ALT = 4, NB_COMMAND = 8 };

static bool debug;

static void
dlog(const char *fmt, ...)
{
  if (!debug)
    return;
  va_list ap;
  va_start(ap, fmt);
  fprintf(stderr, "nbime-xim: ");
  vfprintf(stderr, fmt, ap);
  fputc('\n', stderr);
  va_end(ap);
}

/* ------------------------------------------------------------------ */
/* Applications and contexts                                           */

typedef struct App {
  int id;
  xcb_im_client_t *client;	/* the key when the pid isn't known */
  char name[64];
  int enabled;			/* Japanese input: 0, 1, -1 not known yet */
  bool gnustep;			/* converts by itself */
  bool sent;			/* conv knows it */
  int contexts;
  struct App *next;
} App;

typedef struct IC {
  int id;
  xcb_im_input_context_t *xic;
  xcb_im_client_t *client;
  App *app;			/* NULL until its window is known */
  bool sent, focused;
  bool preedit_started;		/* on-the-spot */
  int preedit_length;		/* characters */
  struct IC *next;
} IC;

typedef struct Client {
  xcb_im_client_t *client;
  bool utf8;
  int pid;			/* found on one of its windows */
  int fake_id;
  struct Client *next;
} Client;

static App *apps;
static IC *contexts;
static Client *clients;
static int next_ic_id = 1, next_fake_id = ID_NO_PID;

static xcb_connection_t *conn;
static xcb_window_t root;
static int screen_width, screen_height;
static xcb_im_t *im;
static xcb_atom_t atom_net_wm_pid;
static bool on_the_spot;

static IC *
ic_by_id(int id)
{
  for (IC *c = contexts; c; c = c->next)
    if (c->id == id)
      return c;
  return NULL;
}

static App *
app_by_id(int id)
{
  for (App *a = apps; a; a = a->next)
    if (a->id == id)
      return a;
  return NULL;
}

static Client *
client_of(xcb_im_client_t *xc, bool make)
{
  for (Client *c = clients; c; c = c->next)
    if (c->client == xc)
      return c;
  if (!make)
    return NULL;
  Client *c = calloc(1, sizeof *c);
  c->client = xc;
  c->next = clients;
  clients = c;
  return c;
}

/* ------------------------------------------------------------------ */
/* nbime-xim-conv                                                       */

static int conv_fd = -1;
static char conv_path[PATH_MAX];
static char rbuf[65536];
static size_t rlen;

static void handle_conv_line(char *line, int *done);

static void
conv_gone(void)
{
  if (conv_fd < 0)
    return;
  dlog("conv gone");
  close(conv_fd);
  conv_fd = -1;
  rlen = 0;
  for (App *a = apps; a; a = a->next)
    a->sent = false;
  for (IC *c = contexts; c; c = c->next)
    {
      c->sent = false;
      if (c->preedit_started)
	{
	  xcb_im_preedit_draw_fr_t f;
	  memset(&f, 0, sizeof f);
	  f.chg_length = c->preedit_length;
	  f.status = 1;
	  xcb_im_preedit_draw_callback(im, c->xic, &f);
	  xcb_im_preedit_done_callback(im, c->xic);
	  c->preedit_started = false;
	  c->preedit_length = 0;
	}
    }
}

static bool
conv_start(void)
{
  if (conv_fd >= 0)
    return true;
  int sv[2];
  if (socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, sv) != 0)
    return false;
  pid_t pid = fork();
  if (pid < 0)
    {
      close(sv[0]);
      close(sv[1]);
      return false;
    }
  if (pid == 0)
    {
      dup2(sv[1], 0);		/* dup2 clears close-on-exec */
      setsid();
      execl(conv_path, conv_path, (char *)NULL);
      _exit(127);
    }
  close(sv[1]);
  conv_fd = sv[0];
  dlog("conv started (%d)", (int)pid);
  return true;
}

static void
escape_into(char *out, size_t size, const char *s)
{
  size_t o = 0;
  for (; *s && o + 3 < size; s++)
    {
      if (*s == '\\' || *s == '\t' || *s == '\n')
	{
	  out[o++] = '\\';
	  out[o++] = *s == '\t' ? 't' : *s == '\n' ? 'n' : '\\';
	}
      else
	out[o++] = *s;
    }
  out[o] = 0;
}

static void
unescape(char *s)
{
  char *o = s;
  for (; *s; s++)
    {
      if (*s == '\\' && s[1])
	{
	  s++;
	  *o++ = *s == 't' ? '\t' : *s == 'n' ? '\n' : *s;
	}
      else
	*o++ = *s;
    }
  *o = 0;
}

static bool
conv_send(const char *fmt, ...)
{
  if (conv_fd < 0)
    return false;
  char line[1024];
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(line, sizeof line - 1, fmt, ap);
  va_end(ap);
  if (n < 0 || n >= (int)sizeof line - 1)
    return false;
  line[n++] = '\n';
  for (int off = 0; off < n;)
    {
      ssize_t w = send(conv_fd, line + off, n - off, MSG_NOSIGNAL);
      if (w < 0 && errno == EINTR)
	continue;
      if (w <= 0)
	{
	  conv_gone();
	  return false;
	}
      off += w;
    }
  return true;
}

/* Reads what conv sent: every complete line is handled. wait_done:
   until a DONE (its value returned), at most KEY_WAIT_MS; else what is
   there now. -1: no DONE (conv gone, or too slow: stopped). */
static int
conv_read(bool wait_done)
{
  int done = -1;
  struct timespec t0;
  clock_gettime(CLOCK_MONOTONIC, &t0);
  for (;;)
    {
      char *nl;
      while ((nl = memchr(rbuf, '\n', rlen)) != NULL)
	{
	  *nl = 0;
	  handle_conv_line(rbuf, &done);
	  size_t used = nl + 1 - rbuf;
	  memmove(rbuf, nl + 1, rlen - used);
	  rlen -= used;
	  if (wait_done && done >= 0)
	    return done;
	}
      if (conv_fd < 0)
	return -1;
      int timeout = 0;
      if (wait_done)
	{
	  struct timespec t;
	  clock_gettime(CLOCK_MONOTONIC, &t);
	  long spent = (t.tv_sec - t0.tv_sec) * 1000 + (t.tv_nsec - t0.tv_nsec) / 1000000;
	  if (spent >= KEY_WAIT_MS)
	    {
	      fprintf(stderr, "nbime-xim: nbime-xim-conv didn't answer: stopped\n");
	      conv_gone();
	      return -1;
	    }
	  timeout = KEY_WAIT_MS - spent;
	}
      struct pollfd p = { conv_fd, POLLIN, 0 };
      int r = poll(&p, 1, timeout);
      if (r < 0 && errno == EINTR)
	continue;
      if (r <= 0)
	return wait_done ? (conv_gone(), -1) : done;
      if (rlen == sizeof rbuf)
	{
	  conv_gone();		/* a line that long: not ours */
	  return -1;
	}
      ssize_t n = recv(conv_fd, rbuf + rlen, sizeof rbuf - rlen, 0);
      if (n < 0 && errno == EINTR)
	continue;
      if (n <= 0)
	{
	  conv_gone();
	  return -1;
	}
      rlen += n;
      if (!wait_done)
	{
	  /* handle what came; don't wait for more */
	  while ((nl = memchr(rbuf, '\n', rlen)) != NULL)
	    {
	      *nl = 0;
	      handle_conv_line(rbuf, &done);
	      size_t used = nl + 1 - rbuf;
	      memmove(rbuf, nl + 1, rlen - used);
	      rlen -= used;
	    }
	  return done;
	}
    }
}

/* ------------------------------------------------------------------ */
/* What conv asks                                                       */

static char *reset_text;	/* RESET: the commits go in the reply */
static IC *reset_ic;

static void
send_text(IC *c, const char *utf8)
{
  Client *cl = client_of(c->client, false);
  if (cl != NULL && cl->utf8)
    {
      xcb_im_commit_string(im, c->xic, XCB_XIM_LOOKUP_CHARS, utf8, strlen(utf8), 0);
      return;
    }
  size_t len;
  char *ct = xcb_utf8_to_compound_text(utf8, strlen(utf8), &len);
  if (ct != NULL)
    {
      xcb_im_commit_string(im, c->xic, XCB_XIM_LOOKUP_CHARS, ct, len, 0);
      free(ct);
    }
}

static int
utf8_length(const char *s, size_t bytes)
{
  int n = 0;
  for (size_t i = 0; i < bytes && s[i]; i++)
    if (((unsigned char)s[i] & 0xc0) != 0x80)
      n++;
  return n;
}

static void
draw_preedit(IC *c, int caret, int nspans, char **f, const char *text)
{
  size_t tlen = strlen(text);
  if (!*text)
    {
      if (c->preedit_started)
	{
	  xcb_im_preedit_draw_fr_t fr;
	  memset(&fr, 0, sizeof fr);
	  fr.chg_length = c->preedit_length;
	  fr.status = 1;	/* no string, no feedback */
	  xcb_im_preedit_draw_callback(im, c->xic, &fr);
	  xcb_im_preedit_done_callback(im, c->xic);
	  c->preedit_started = false;
	  c->preedit_length = 0;
	}
      return;
    }
  if (!c->preedit_started)
    {
      xcb_im_preedit_start_callback(im, c->xic);
      c->preedit_started = true;
    }
  int chars = utf8_length(text, tlen);
  uint32_t *feedback = calloc(chars + 1, sizeof *feedback);
  for (int i = 0; i < nspans; i++)
    {
      size_t s = strtoul(f[3 * i], NULL, 10), e = strtoul(f[3 * i + 1], NULL, 10);
      bool focused = atoi(f[3 * i + 2]) != 0;
      if (s > tlen)
	s = tlen;
      if (e > tlen)
	e = tlen;
      int cs = utf8_length(text, s), ce = utf8_length(text, e);
      for (int k = cs; k < ce && k < chars; k++)
	feedback[k] = focused ? XCB_XIM_REVERSE : XCB_XIM_UNDERLINE;
    }
  xcb_im_preedit_draw_fr_t fr;
  memset(&fr, 0, sizeof fr);
  fr.caret = caret;
  fr.chg_first = 0;
  fr.chg_length = c->preedit_length;
  char *ct = NULL;
  Client *cl = client_of(c->client, false);
  if (cl != NULL && cl->utf8)
    {
      fr.preedit_string = (uint8_t *)text;
      fr.length_of_preedit_string = tlen;
    }
  else
    {
      size_t len;
      ct = xcb_utf8_to_compound_text(text, tlen, &len);
      if (ct == NULL)
	{
	  free(feedback);
	  return;
	}
      fr.preedit_string = (uint8_t *)ct;
      fr.length_of_preedit_string = len;
    }
  fr.feedback_array.size = chars;
  fr.feedback_array.items = feedback;
  fr.status = 0;
  c->preedit_length = chars;
  xcb_im_preedit_draw_callback(im, c->xic, &fr);
  free(ct);
  free(feedback);
}

static void
handle_conv_line(char *line, int *done)
{
  char *f[256];
  int n = 0;
  for (char *p = line; n < 256;)
    {
      f[n++] = p;
      char *t = strchr(p, '\t');
      if (t == NULL)
	break;
      *t = 0;
      p = t + 1;
    }
  if (strcmp(f[0], "DONE") == 0 && n >= 2)
    *done = atoi(f[1]);
  else if (strcmp(f[0], "COMMIT") == 0 && n >= 3)
    {
      IC *c = ic_by_id(atoi(f[1]));
      unescape(f[2]);
      if (c == NULL)
	return;
      if (c == reset_ic)
	{
	  size_t old = reset_text ? strlen(reset_text) : 0;
	  reset_text = realloc(reset_text, old + strlen(f[2]) + 1);
	  strcpy(reset_text + old, f[2]);
	}
      else
	send_text(c, f[2]);
    }
  else if (strcmp(f[0], "PREEDIT") == 0 && n >= 5)
    {
      IC *c = ic_by_id(atoi(f[1]));
      int nspans = atoi(f[3]);
      if (c == NULL || nspans < 0 || n != 5 + 3 * nspans)
	return;
      unescape(f[n - 1]);
      draw_preedit(c, atoi(f[2]), nspans, f + 4, f[n - 1]);
    }
  else if (strcmp(f[0], "MODE") == 0 && n >= 3)
    {
      App *a = app_by_id(atoi(f[1]));
      if (a != NULL)
	a->enabled = atoi(f[2]) != 0;
    }
}

/* ------------------------------------------------------------------ */
/* The client's application                                             */

/* The process that made the window, as the X server knows it (X-Resource;
   local clients only). */
static int
window_owner_pid(xcb_window_t w)
{
  xcb_res_client_id_spec_t spec = { w, XCB_RES_CLIENT_ID_MASK_LOCAL_CLIENT_PID };
  xcb_res_query_client_ids_reply_t *r =
    xcb_res_query_client_ids_reply(conn, xcb_res_query_client_ids(conn, 1, &spec), NULL);
  int pid = 0;
  if (r == NULL)
    return 0;
  xcb_res_client_id_value_iterator_t it = xcb_res_query_client_ids_ids_iterator(r);
  for (; it.rem && pid == 0; xcb_res_client_id_value_next(&it))
    if ((it.data->spec.mask & XCB_RES_CLIENT_ID_MASK_LOCAL_CLIENT_PID)
	&& xcb_res_client_id_value_value_length(it.data) >= 1)
      pid = (int)*xcb_res_client_id_value_value(it.data);
  free(r);
  return pid;
}

static int
window_pid(xcb_window_t w)
{
  xcb_window_t first = w;
  /* _NET_WM_PID is on the top-level window: go up to it. */
  for (int depth = 0; w != XCB_WINDOW_NONE && w != root && depth < 32; depth++)
    {
      xcb_get_property_reply_t *r =
	xcb_get_property_reply(conn, xcb_get_property(conn, 0, w, atom_net_wm_pid,
						      XCB_ATOM_CARDINAL, 0, 1), NULL);
      if (r != NULL)
	{
	  int pid = 0;
	  if (r->format == 32 && xcb_get_property_value_length(r) >= 4)
	    pid = *(uint32_t *)xcb_get_property_value(r);
	  free(r);
	  if (pid > 0)
	    return pid;
	}
      xcb_query_tree_reply_t *t = xcb_query_tree_reply(conn, xcb_query_tree(conn, w), NULL);
      if (t == NULL)
	break;
      xcb_window_t parent = t->parent;
      free(t);
      if (parent == w)
	break;
      w = parent;
    }
  /* None (a window of its own, an old application): ask the server. */
  return window_owner_pid(first);
}

static bool
is_gnustep(int pid)
{
  char path[64];
  snprintf(path, sizeof path, "/proc/%d/maps", pid);
  FILE *f = fopen(path, "r");
  if (f == NULL)
    return false;
  char line[512];
  bool found = false;
  while (!found && fgets(line, sizeof line, f) != NULL)
    found = strstr(line, "libgnustep-gui") != NULL;
  fclose(f);
  return found;
}

static void
process_name(int pid, char *out, size_t size)
{
  char path[64];
  snprintf(path, sizeof path, "/proc/%d/comm", pid);
  FILE *f = fopen(path, "r");
  out[0] = 0;
  if (f != NULL)
    {
      if (fgets(out, size, f) != NULL)
	out[strcspn(out, "\n")] = 0;
      fclose(f);
    }
  if (!out[0])
    snprintf(out, size, "X");
}

/* The context's application, once its window is known. */
static App *
app_of(IC *c)
{
  if (c->app != NULL)
    return c->app;
  xcb_window_t w = xcb_im_input_context_get_client_window(c->xic);
  if (w == XCB_WINDOW_NONE)
    w = xcb_im_input_context_get_focus_window(c->xic);
  if (w == XCB_WINDOW_NONE)
    return NULL;
  /* A context on the root window (GNUstep makes one) tells nothing:
     the pid of the client's other contexts, when one is known. */
  Client *cl = client_of(c->client, true);
  int pid = w == root ? 0 : window_pid(w);
  if (pid > 0)
    cl->pid = pid;
  else
    pid = cl->pid;
  if (pid <= 0 && w == root)
    return NULL;
  App *a = NULL;
  for (App *x = apps; x && a == NULL; x = x->next)
    if (pid > 0 ? x->id == pid : (x->id >= ID_NO_PID && x->client == c->client))
      a = x;
  if (a == NULL)
    {
      a = calloc(1, sizeof *a);
      if (pid > 0)
	{
	  a->id = pid;
	  process_name(pid, a->name, sizeof a->name);
	  a->gnustep = is_gnustep(pid);
	}
      else
	{
	  if (cl->fake_id == 0)
	    cl->fake_id = next_fake_id++;
	  a->id = cl->fake_id;
	  a->client = c->client;
	  snprintf(a->name, sizeof a->name, "X");
	}
      a->enabled = -1;
      a->next = apps;
      apps = a;
      dlog("application %d %s%s", a->id, a->name, a->gnustep ? " (GNUstep)" : "");
    }
  a->contexts++;
  c->app = a;
  return a;
}

static void
app_release(App *a)
{
  if (--a->contexts > 0)
    return;
  if (a->sent)
    conv_send("APPGONE\t%d", a->id);
  for (App **p = &apps; *p; p = &(*p)->next)
    if (*p == a)
      {
	*p = a->next;
	break;
      }
  free(a);
}

static void caret_rect(IC *c, int r[4]);

/* conv knows the context (and starts); one with the focus has it there
   too (conv started again at a key) */
static bool
ensure_sent(IC *c)
{
  App *a = app_of(c);
  if (a == NULL || a->gnustep)
    return false;
  if (!conv_start())
    return false;
  if (!a->sent)
    {
      char name[200];
      escape_into(name, sizeof name, a->name);
      if (!conv_send("APP\t%d\t%d\t%s", a->id, a->enabled, name))
	return false;
      a->sent = true;
    }
  if (!c->sent)
    {
      uint32_t style = xcb_im_input_context_get_input_style(c->xic);
      if (!conv_send("IC\t%d\t%d\t%d", c->id, a->id,
		     (style & XCB_IM_PreeditCallbacks) ? 1 : 0))
	return false;
      c->sent = true;
      if (c->focused)
	{
	  int r[4];
	  caret_rect(c, r);
	  if (!conv_send("FOCUS\t%d\t%d\t%d\t%d\t%d", c->id, r[0], r[1], r[2], r[3]))
	    return false;
	}
    }
  return true;
}

/* The caret on the screen: the spot or the area the client gave, else
   the bottom of its window. */
static void
caret_rect(IC *c, int r[4])
{
  xcb_window_t w = xcb_im_input_context_get_focus_window(c->xic);
  if (w == XCB_WINDOW_NONE)
    w = xcb_im_input_context_get_client_window(c->xic);
  r[0] = r[1] = r[2] = 0;
  r[3] = 16;
  if (w == XCB_WINDOW_NONE)
    return;
  uint32_t mask = xcb_im_input_context_get_preedit_attr_mask(c->xic);
  const xcb_im_preedit_attr_t *pa = xcb_im_input_context_get_preedit_attr(c->xic);
  int x = 0, y = 0, wd = 0, ht = 0;
  if (mask & XCB_XIM_XNSpotLocation_MASK)
    {
      /* the baseline */
      x = pa->spot_location.x;
      y = pa->spot_location.y - 14;
      ht = 18;
    }
  else if (mask & XCB_XIM_XNArea_MASK)
    {
      x = pa->area.x;
      y = pa->area.y;
      wd = pa->area.width;
      ht = pa->area.height;
    }
  else
    {
      xcb_get_geometry_reply_t *g = xcb_get_geometry_reply(conn, xcb_get_geometry(conn, w), NULL);
      if (g != NULL)
	{
	  y = g->height;
	  free(g);
	}
    }
  xcb_translate_coordinates_reply_t *t =
    xcb_translate_coordinates_reply(conn, xcb_translate_coordinates(conn, w, root, x, y), NULL);
  if (t != NULL)
    {
      r[0] = t->dst_x;
      r[1] = t->dst_y;
      r[2] = wd;
      r[3] = ht;
      free(t);
    }
  /* Off the screen (a dockapp's hidden main window, as wmpinboard
     gives): where the pointer is, which clicked it. */
  if (t == NULL || r[0] < 0 || r[1] < 0 || r[0] >= screen_width || r[1] >= screen_height)
    {
      xcb_query_pointer_reply_t *q = xcb_query_pointer_reply(conn, xcb_query_pointer(conn, root), NULL);
      if (q != NULL)
	{
	  r[0] = q->root_x;
	  r[1] = q->root_y;
	  r[2] = 0;
	  r[3] = 16;
	  free(q);
	}
    }
}

/* ------------------------------------------------------------------ */
/* Keys                                                                 */

static struct xkb_context *xkb_ctx;
static struct xkb_keymap *keymap;
static struct xkb_state *xkb_server_state, *xkb_key_state;
static int32_t kbd_device = -1;
static uint8_t xkb_event_base;

static bool
load_keymap(void)
{
  struct xkb_keymap *k = xkb_x11_keymap_new_from_device(xkb_ctx, conn, kbd_device,
							 XKB_KEYMAP_COMPILE_NO_FLAGS);
  if (k == NULL)
    return false;
  struct xkb_state *s = xkb_x11_state_new_from_device(k, conn, kbd_device);
  if (s == NULL)
    {
      xkb_keymap_unref(k);
      return false;
    }
  if (xkb_server_state)
    xkb_state_unref(xkb_server_state);
  if (xkb_key_state)
    xkb_state_unref(xkb_key_state);
  if (keymap)
    xkb_keymap_unref(keymap);
  keymap = k;
  xkb_server_state = s;
  xkb_key_state = xkb_state_new(k);
  return true;
}

static bool
setup_xkb(void)
{
  if (!xkb_x11_setup_xkb_extension(conn, XKB_X11_MIN_MAJOR_XKB_VERSION,
				   XKB_X11_MIN_MINOR_XKB_VERSION,
				   XKB_X11_SETUP_XKB_EXTENSION_NO_FLAGS,
				   NULL, NULL, &xkb_event_base, NULL))
    return false;
  xkb_ctx = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
  kbd_device = xkb_x11_get_core_keyboard_device_id(conn);
  if (xkb_ctx == NULL || kbd_device < 0 || !load_keymap())
    return false;
  static const uint16_t events = XCB_XKB_EVENT_TYPE_NEW_KEYBOARD_NOTIFY
    | XCB_XKB_EVENT_TYPE_MAP_NOTIFY | XCB_XKB_EVENT_TYPE_STATE_NOTIFY;
  static const uint16_t nkn = XCB_XKB_NKN_DETAIL_KEYCODES;
  static const uint16_t map_parts = XCB_XKB_MAP_PART_KEY_TYPES
    | XCB_XKB_MAP_PART_KEY_SYMS | XCB_XKB_MAP_PART_MODIFIER_MAP
    | XCB_XKB_MAP_PART_EXPLICIT_COMPONENTS | XCB_XKB_MAP_PART_KEY_ACTIONS
    | XCB_XKB_MAP_PART_VIRTUAL_MODS | XCB_XKB_MAP_PART_VIRTUAL_MOD_MAP;
  static const uint16_t state_parts = XCB_XKB_STATE_PART_MODIFIER_BASE
    | XCB_XKB_STATE_PART_MODIFIER_LATCH | XCB_XKB_STATE_PART_MODIFIER_LOCK
    | XCB_XKB_STATE_PART_GROUP_BASE | XCB_XKB_STATE_PART_GROUP_LATCH
    | XCB_XKB_STATE_PART_GROUP_LOCK;
  xcb_xkb_select_events_details_t details;
  memset(&details, 0, sizeof details);
  details.affectNewKeyboard = nkn;
  details.newKeyboardDetails = nkn;
  details.affectState = state_parts;
  details.stateDetails = state_parts;
  xcb_xkb_select_events_aux(conn, kbd_device, events, 0, 0, map_parts, map_parts, &details);
  return true;
}

static void
xkb_event(xcb_generic_event_t *ev)
{
  struct { uint8_t response_type, xkbType; uint16_t sequence; xcb_timestamp_t time; uint8_t deviceID; } *any = (void *)ev;
  if (any->deviceID != kbd_device)
    return;
  switch (any->xkbType)
    {
    case XCB_XKB_NEW_KEYBOARD_NOTIFY:
    case XCB_XKB_MAP_NOTIFY:
      load_keymap();
      break;
    case XCB_XKB_STATE_NOTIFY:
      {
	xcb_xkb_state_notify_event_t *s = (void *)ev;
	xkb_state_update_mask(xkb_server_state, s->baseMods, s->latchedMods, s->lockedMods,
			      s->baseGroup, s->latchedGroup, s->lockedGroup);
      }
      break;
    }
}

static bool
is_modifier_keysym(xkb_keysym_t k)
{
  return (k >= XKB_KEY_Shift_L && k <= XKB_KEY_Hyper_R)
    || (k >= XKB_KEY_ISO_Lock && k <= XKB_KEY_ISO_Level5_Lock)
    || k == XKB_KEY_Mode_switch || k == XKB_KEY_Num_Lock;
}

static void
forward_key(IC *c, xcb_key_press_event_t *ev)
{
  App *a = app_of(c);
  if (a == NULL || a->gnustep || !ensure_sent(c))
    {
      xcb_im_forward_event(im, c->xic, ev);
      return;
    }
  bool press = (ev->response_type & ~0x80) == XCB_KEY_PRESS;
  /* The client's own modifiers, with the server's layout. */
  xkb_layout_index_t layout = xkb_state_serialize_layout(xkb_server_state, XKB_STATE_LAYOUT_EFFECTIVE);
  xkb_state_update_mask(xkb_key_state, ev->state & 0xff, 0, 0, 0, 0, layout);
  xkb_keysym_t sym = xkb_state_key_get_one_sym(xkb_key_state, ev->detail);
  unsigned mods = ((ev->state & XCB_MOD_MASK_SHIFT) ? NB_SHIFT : 0)
    | ((ev->state & XCB_MOD_MASK_CONTROL) ? NB_CONTROL : 0)
    | ((ev->state & XCB_MOD_MASK_1) ? NB_ALT : 0)
    | ((ev->state & XCB_MOD_MASK_4) ? NB_COMMAND : 0);
  int r[4];
  caret_rect(c, r);
  int used = -1;
  if (conv_send("KEY\t%d\t%u\t%u\t%u\t%d\t%d\t%d\t%d\t%d\t%d", c->id, (unsigned)sym, mods,
		(unsigned)ev->time, press ? 1 : 0, is_modifier_keysym(sym) ? 1 : 0,
		r[0], r[1], r[2], r[3]))
    used = conv_read(true);
  dlog("key %d %s %#x mods %u state %#x: %s", c->id, press ? "press" : "release",
       (unsigned)sym, mods, (unsigned)ev->state, used == 1 ? "used" : used == 0 ? "passed" : "no answer");
  if (used != 1)
    xcb_im_forward_event(im, c->xic, ev);
}

/* ------------------------------------------------------------------ */
/* The XIM server                                                       */

static IC *
ic_of(xcb_im_input_context_t *xic)
{
  return xic ? xcb_im_input_context_get_data(xic) : NULL;
}

static void
destroy_ic(IC *c)
{
  if (c->sent)
    conv_send("DESTROY\t%d", c->id);
  if (c->app != NULL)
    app_release(c->app);
  for (IC **p = &contexts; *p; p = &(*p)->next)
    if (*p == c)
      {
	*p = c->next;
	break;
      }
  xcb_im_input_context_set_data(c->xic, NULL, NULL);
  free(c);
  if (contexts == NULL && conv_fd >= 0)
    {
      dlog("no XIM application left");
      conv_gone();		/* conv ends when its input closes */
    }
}

static void
callback(xcb_im_t *xim, xcb_im_client_t *client, xcb_im_input_context_t *xic,
	 const xcb_im_packet_header_fr_t *hdr, void *frame, void *arg, void *data)
{
  (void)xim; (void)frame; (void)data;
  switch (hdr->major_opcode)
    {
    case XCB_XIM_ENCODING_NEGOTIATION:
      if (arg != NULL)
	client_of(client, true)->utf8 = *(uint16_t *)arg == 1;
      return;
    case XCB_XIM_DISCONNECT:
      for (Client **p = &clients; *p; p = &(*p)->next)
	if ((*p)->client == client)
	  {
	    Client *c = *p;
	    *p = c->next;
	    free(c);
	    break;
	  }
      return;
    case XCB_XIM_CREATE_IC:
      {
	IC *c = calloc(1, sizeof *c);
	c->id = next_ic_id++;
	c->xic = xic;
	c->client = client;
	c->next = contexts;
	contexts = c;
	xcb_im_input_context_set_data(xic, c, NULL);
      }
      return;
    default:
      break;
    }
  IC *c = ic_of(xic);
  if (c == NULL)
    return;
  switch (hdr->major_opcode)
    {
    case XCB_XIM_DESTROY_IC:
      destroy_ic(c);
      break;
    case XCB_XIM_SET_IC_FOCUS:
      {
	bool known = c->sent && conv_fd >= 0;
	c->focused = true;
	if (ensure_sent(c) && known)	/* else ensure_sent told it */
	  {
	    int r[4];
	    caret_rect(c, r);
	    conv_send("FOCUS\t%d\t%d\t%d\t%d\t%d", c->id, r[0], r[1], r[2], r[3]);
	  }
      }
      break;
    case XCB_XIM_UNSET_IC_FOCUS:
      c->focused = false;
      if (c->sent)
	conv_send("UNFOCUS\t%d", c->id);
      break;
    case XCB_XIM_RESET_IC:
      if (c->sent && conv_fd >= 0)
	{
	  xcb_im_reset_ic_reply_fr_t *reply = arg;
	  reset_ic = c;
	  free(reset_text);
	  reset_text = NULL;
	  if (conv_send("RESET\t%d", c->id))
	    conv_read(true);
	  reset_ic = NULL;
	  if (reset_text != NULL && *reset_text && reply != NULL)
	    {
	      Client *cl = client_of(c->client, false);
	      if (cl != NULL && cl->utf8)
		{
		  reply->committed_string = (uint8_t *)reset_text;
		  reply->byte_length_of_committed_string = strlen(reset_text);
		  reset_text = NULL;	/* the library frees it */
		}
	      else
		{
		  size_t len;
		  char *ct = xcb_utf8_to_compound_text(reset_text, strlen(reset_text), &len);
		  reply->committed_string = (uint8_t *)ct;
		  reply->byte_length_of_committed_string = ct ? len : 0;
		}
	    }
	  free(reset_text);
	  reset_text = NULL;
	}
      break;
    case XCB_XIM_FORWARD_EVENT:
      forward_key(c, arg);
      break;
    default:
      break;
    }
}

static uint32_t styles_over[] = {
  XCB_IM_PreeditPosition | XCB_IM_StatusArea,
  XCB_IM_PreeditPosition | XCB_IM_StatusNothing,
  XCB_IM_PreeditPosition | XCB_IM_StatusNone,
  XCB_IM_PreeditNothing | XCB_IM_StatusNothing,
  XCB_IM_PreeditNothing | XCB_IM_StatusNone,
};
static uint32_t styles_on[] = {
  XCB_IM_PreeditCallbacks | XCB_IM_StatusNothing,
  XCB_IM_PreeditCallbacks | XCB_IM_StatusNone,
  XCB_IM_PreeditPosition | XCB_IM_StatusNothing,
  XCB_IM_PreeditPosition | XCB_IM_StatusNone,
  XCB_IM_PreeditNothing | XCB_IM_StatusNothing,
  XCB_IM_PreeditNothing | XCB_IM_StatusNone,
};
static char enc_compound[] = "COMPOUND_TEXT", enc_utf8[] = "UTF8_STRING";
static char *encoding_names[] = { enc_compound, enc_utf8 };

static xcb_atom_t
intern(const char *name)
{
  xcb_intern_atom_reply_t *r =
    xcb_intern_atom_reply(conn, xcb_intern_atom(conn, 0, strlen(name), name), NULL);
  xcb_atom_t a = r ? r->atom : XCB_ATOM_NONE;
  free(r);
  return a;
}

static volatile sig_atomic_t stopping;

static void
on_stop(int sig)
{
  (void)sig;
  stopping = 1;
}

static void
find_conv(const char *argv0)
{
  char self[PATH_MAX];
  ssize_t n = readlink("/proc/self/exe", self, sizeof self - 1);
  if (n <= 0)
    {
      snprintf(self, sizeof self, "%s", argv0);
      n = strlen(self);
    }
  self[n] = 0;
  char *slash = strrchr(self, '/');
  if (slash != NULL)
    *slash = 0;
  snprintf(conv_path, sizeof conv_path, "%s/nbime-xim-conv", slash ? self : ".");
}

int
main(int argc, char **argv)
{
  (void)argc;
  debug = getenv("NBIME_DEBUG") != NULL;
  on_the_spot = getenv("NBIME_XIM_ONTHESPOT") != NULL && strcmp(getenv("NBIME_XIM_ONTHESPOT"), "0") != 0;
  const char *name = "nbime";
  find_conv(argv[0]);
  signal(SIGPIPE, SIG_IGN);
  signal(SIGCHLD, SIG_IGN);	/* conv is reaped by itself */
  /* TERM, INT: leave XIM_SERVERS as it was (poll is interrupted) */
  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_stop;
  sigaction(SIGTERM, &sa, NULL);
  sigaction(SIGINT, &sa, NULL);
  sigaction(SIGHUP, &sa, NULL);

  int screen_no;
  conn = xcb_connect(NULL, &screen_no);
  if (xcb_connection_has_error(conn))
    {
      fprintf(stderr, "nbime-xim: can't open the display\n");
      return 1;
    }
  xcb_screen_iterator_t it = xcb_setup_roots_iterator(xcb_get_setup(conn));
  for (int i = 0; i < screen_no && it.rem; i++)
    xcb_screen_next(&it);
  xcb_screen_t *screen = it.data;
  root = screen->root;
  screen_width = screen->width_in_pixels;
  screen_height = screen->height_in_pixels;
  atom_net_wm_pid = intern("_NET_WM_PID");

  /* One server of this name. */
  char sel[64];
  snprintf(sel, sizeof sel, "@server=%s", name);
  xcb_atom_t sel_atom = intern(sel);
  xcb_get_selection_owner_reply_t *own =
    xcb_get_selection_owner_reply(conn, xcb_get_selection_owner(conn, sel_atom), NULL);
  if (own != NULL && own->owner != XCB_WINDOW_NONE)
    {
      fprintf(stderr, "nbime-xim: another XIM server \"%s\" is running\n", name);
      free(own);
      return 0;
    }
  free(own);

  if (!setup_xkb())
    {
      fprintf(stderr, "nbime-xim: no XKB keymap\n");
      return 1;
    }
  xcb_compound_text_init();

  xcb_window_t win = xcb_generate_id(conn);
  xcb_create_window(conn, XCB_COPY_FROM_PARENT, win, root, 0, 0, 1, 1, 1,
		    XCB_WINDOW_CLASS_INPUT_OUTPUT, screen->root_visual, 0, NULL);
  xcb_im_styles_t styles = on_the_spot
    ? (xcb_im_styles_t){ sizeof styles_on / sizeof *styles_on, styles_on }
    : (xcb_im_styles_t){ sizeof styles_over / sizeof *styles_over, styles_over };
  xcb_im_encodings_t encodings = { 2, encoding_names };
  im = xcb_im_create(conn, screen_no, win, name, XCB_IM_ALL_LOCALES, &styles,
		     NULL, NULL, &encodings,
		     XCB_EVENT_MASK_KEY_PRESS | XCB_EVENT_MASK_KEY_RELEASE, callback, NULL);
  if (im == NULL)
    return 1;
  xcb_im_set_use_sync_mode(im, true);
  if (!xcb_im_open_im(im))
    {
      fprintf(stderr, "nbime-xim: can't open the XIM server\n");
      return 1;
    }
  xcb_flush(conn);
  dlog("serving @im=%s%s; conv: %s", name, on_the_spot ? " (on-the-spot)" : "", conv_path);

  int xfd = xcb_get_file_descriptor(conn);
  while (!stopping)
    {
      xcb_generic_event_t *ev;
      while ((ev = xcb_poll_for_event(conn)) != NULL)
	{
	  if (!xcb_im_filter_event(im, ev) && ev->response_type == xkb_event_base)
	    xkb_event(ev);
	  free(ev);
	}
      if (xcb_connection_has_error(conn))
	break;
      xcb_flush(conn);
      struct pollfd p[2] = { { xfd, POLLIN, 0 }, { conv_fd, POLLIN, 0 } };
      int r = poll(p, conv_fd >= 0 ? 2 : 1, -1);
      if (r < 0 && errno != EINTR)
	break;
      if (stopping)
	break;
      if (r > 0 && conv_fd >= 0 && (p[1].revents & (POLLIN | POLLHUP | POLLERR)))
	{
	  conv_read(false);	/* commits after a request of the tray */
	  xcb_flush(conn);
	}
    }
  if (conv_fd >= 0)
    close(conv_fd);
  if (!xcb_connection_has_error(conn))
    {
      xcb_im_close_im(im);
      xcb_flush(conn);
    }
  xcb_im_destroy(im);
  xcb_disconnect(conn);
  dlog("stopped");
  return 0;
}
