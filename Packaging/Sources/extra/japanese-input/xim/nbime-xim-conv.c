/* nbime-xim-conv: the conversion and the candidate window of the XIM
 * server (nbime-xim.c, which starts it; the talk is described there).
 *
 * core/nbcore.c converts, as in the GTK and Qt applications: one NBApp
 * for each XIM application, with its socket for the tray
 * (xim-<pid>.sock). The reading and the candidates are drawn here, next
 * to the caret, unless the application draws the reading itself
 * (on-the-spot).
 *
 * It ends when nbime-xim closes the socket (no XIM application left) or
 * after IDLE_EXIT seconds without a key from one (NBIME_XIM_IDLE: other
 * seconds, for tests).
 */
#include <gtk/gtk.h>
#include <glib-unix.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
#include "nbcore.h"

#define IDLE_EXIT (10 * 60)
#define MAX_SHOWN 9

static int desk = 0;		/* the socket to nbime-xim: stdin */
static gint64 last_key;
static int idle_exit = IDLE_EXIT;	/* NBIME_XIM_IDLE (seconds), for tests */

/* ------------------------------------------------------------------ */
/* To nbime-xim                                                         */

static void quit(void);

static char *
escape(const char *s)
{
  GString *o = g_string_new(NULL);
  for (; *s; s++)
    {
      if (*s == '\\')
	g_string_append(o, "\\\\");
      else if (*s == '\t')
	g_string_append(o, "\\t");
      else if (*s == '\n')
	g_string_append(o, "\\n");
      else
	g_string_append_c(o, *s);
    }
  return g_string_free(o, FALSE);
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

static void
say(const char *fmt, ...) G_GNUC_PRINTF(1, 2);

static void
say(const char *fmt, ...)
{
  va_list ap;
  va_start(ap, fmt);
  char *s = g_strdup_vprintf(fmt, ap);
  va_end(ap);
  char *line = g_strconcat(s, "\n", NULL);
  g_free(s);
  size_t n = strlen(line);
  for (size_t off = 0; off < n;)
    {
      ssize_t w = send(desk, line + off, n - off, MSG_NOSIGNAL);
      if (w < 0 && errno == EINTR)
	continue;
      if (w <= 0)
	{
	  g_free(line);
	  quit();
	}
      off += w;
    }
  g_free(line);
}

/* ------------------------------------------------------------------ */
/* The candidate window                                                 */

static GtkWidget *panel, *panel_preedit, *panel_badge, *panel_sep, *panel_list, *panel_page;
static void *panel_owner;

static void
panel_build(void)
{
  if (panel != NULL)
    return;
  panel = gtk_window_new(GTK_WINDOW_POPUP);
  gtk_window_set_type_hint(GTK_WINDOW(panel), GDK_WINDOW_TYPE_HINT_COMBO);
  gtk_widget_set_name(panel, "nbime-candidates");
  GtkCssProvider *css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(css,
    /* white whatever the theme (NEXTSPACE-J prefers Adwaita's dark one),
       as the GTK 4 module draws it */
    "#nbime-candidates { border: 1px solid #8c8c8c; background-color: #ffffff; }"
    "#nbime-candidates label { font-size: 11pt; padding: 1px 6px; color: #000000; }"
    "#nbime-candidates list, #nbime-candidates row { background-color: transparent; }"
    "#nbime-candidates separator { background-color: #cccccc; }"
    "#nbime-candidates row:selected, #nbime-candidates row:selected:backdrop"
    " { background-color: #3060d0; }"
    "#nbime-candidates row:selected label { color: #ffffff; }"
    "#nbime-candidates .dim { color: #808080; }", -1, NULL);
  gtk_style_context_add_provider_for_screen(gdk_screen_get_default(),
					    GTK_STYLE_PROVIDER(css),
					    GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  g_object_unref(css);
  GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
  gtk_container_set_border_width(GTK_CONTAINER(box), 3);
  panel_preedit = gtk_label_new(NULL);
  gtk_label_set_xalign(GTK_LABEL(panel_preedit), 0);
  panel_badge = gtk_label_new(NULL);
  gtk_label_set_xalign(GTK_LABEL(panel_badge), 0);
  panel_sep = gtk_separator_new(GTK_ORIENTATION_HORIZONTAL);
  panel_list = gtk_list_box_new();
  gtk_list_box_set_selection_mode(GTK_LIST_BOX(panel_list), GTK_SELECTION_SINGLE);
  gtk_widget_set_can_focus(panel_list, FALSE);
  panel_page = gtk_label_new(NULL);
  gtk_label_set_xalign(GTK_LABEL(panel_page), 0);
  gtk_style_context_add_class(gtk_widget_get_style_context(panel_page), "dim");
  gtk_box_pack_start(GTK_BOX(box), panel_preedit, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(box), panel_badge, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(box), panel_sep, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(box), panel_list, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(box), panel_page, FALSE, FALSE, 0);
  gtk_container_add(GTK_CONTAINER(panel), box);
  gtk_widget_show_all(box);
}

static void
panel_hide(void)
{
  panel_owner = NULL;
  if (panel != NULL && gtk_widget_get_visible(panel))
    gtk_widget_hide(panel);
}

/* The reading as the application would show it: its parts underlined,
   the one being converted in the selection's colours. */
static char *
preedit_markup(const char *text, const NBSpan *spans, int n)
{
  GString *m = g_string_new(NULL);
  size_t len = strlen(text), at = 0;
  for (int i = 0; i < n; i++)
    {
      size_t s = MIN(spans[i].start, len), e = MIN(spans[i].end, len);
      if (s < at || e < s)
	continue;
      char *plain = g_markup_escape_text(text + at, s - at);
      char *part = g_markup_escape_text(text + s, e - s);
      g_string_append(m, plain);
      if (spans[i].focused)
	g_string_append_printf(m, "<span background=\"#3060d0\" foreground=\"#ffffff\">%s</span>", part);
      else
	g_string_append_printf(m, "<u>%s</u>", part);
      g_free(plain);
      g_free(part);
      at = e;
    }
  char *rest = g_markup_escape_text(text + at, len - at);
  g_string_append(m, rest);
  g_free(rest);
  return g_string_free(m, FALSE);
}

/* markup: the reading (the client draws none); p: the rest (NBPanel). */
static void
panel_show(void *owner, const char *markup, const NBPanel *p, GdkRectangle at)
{
  panel_build();
  panel_owner = owner;
  GPtrArray *cands = p->cands;
  int selected = p->selected;
  gboolean has_pre = markup != NULL && *markup;
  if (has_pre)
    gtk_label_set_markup(GTK_LABEL(panel_preedit), markup);
  gtk_widget_set_visible(panel_preedit, has_pre);
  char *badge = nb_panel_badge_markup(p);
  if (badge)
    gtk_label_set_markup(GTK_LABEL(panel_badge), badge);
  gtk_widget_set_visible(panel_badge, badge != NULL);
  g_free(badge);
  gtk_widget_set_visible(panel_sep, has_pre && cands != NULL && cands->len > 0);

  GList *rows = gtk_container_get_children(GTK_CONTAINER(panel_list));
  for (GList *l = rows; l; l = l->next)
    gtk_widget_destroy(l->data);
  g_list_free(rows);
  int n = cands ? (int)cands->len : 0;
  int first = selected < 0 ? 0 : (selected / MAX_SHOWN) * MAX_SHOWN;
  for (int i = 0; i < MAX_SHOWN && first + i < n; i++)
    {
      char *t = nb_panel_row_markup(p, first + i);
      GtkWidget *lab = gtk_label_new(NULL);
      gtk_label_set_markup(GTK_LABEL(lab), t);
      g_free(t);
      gtk_label_set_xalign(GTK_LABEL(lab), 0);
      gtk_widget_show(lab);
      gtk_list_box_insert(GTK_LIST_BOX(panel_list), lab, -1);
      if (first + i == selected)
	gtk_list_box_select_row(GTK_LIST_BOX(panel_list),
				gtk_list_box_get_row_at_index(GTK_LIST_BOX(panel_list), i));
    }
  if (selected < 0)
    gtk_list_box_unselect_all(GTK_LIST_BOX(panel_list));
  gtk_widget_set_visible(panel_list, n > 0);
  const char *footer = nb_panel_footer(p);
  if (footer)
    gtk_label_set_text(GTK_LABEL(panel_page), footer);
  else if (n > MAX_SHOWN)
    {
      char *t = g_strdup_printf("%d / %d", selected + 1, n);
      gtk_label_set_text(GTK_LABEL(panel_page), t);
      g_free(t);
    }
  gtk_widget_set_visible(panel_page, footer != NULL || n > MAX_SHOWN);

  /* The window's top at the caret's bottom; kept on the monitor. */
  gtk_window_resize(GTK_WINDOW(panel), 1, 1);
  GtkRequisition req;
  gtk_widget_get_preferred_size(panel, NULL, &req);
  GdkDisplay *dpy = gdk_display_get_default();
  GdkMonitor *mon = gdk_display_get_monitor_at_point(dpy, at.x, at.y);
  GdkRectangle wa = { 0, 0, 10000, 10000 };
  if (mon != NULL)
    gdk_monitor_get_workarea(mon, &wa);
  int x = at.x, y = at.y + at.height + 2;
  if (y + req.height > wa.y + wa.height)
    y = at.y - req.height - 2;
  if (x + req.width > wa.x + wa.width)
    x = wa.x + wa.width - req.width;
  if (x < wa.x)
    x = wa.x;
  if (y + req.height > wa.y + wa.height)
    y = wa.y + wa.height - req.height;
  if (y < wa.y)
    y = wa.y;
  gtk_window_move(GTK_WINDOW(panel), x, y);
  gtk_widget_show(panel);
}

/* ------------------------------------------------------------------ */
/* Applications and contexts                                           */

typedef struct {
  int id;
  NBApp *app;
  guint watch;			/* the tray's socket */
  int told;			/* the mode nbime-xim knows */
} App;

typedef struct {
  int id;
  App *app;
  NBCore *core;
  GdkRectangle caret;
  char *preedit;
  GArray *spans;		/* NBSpan */
} IC;

static GHashTable *apps, *contexts;	/* id -> App, IC */

static void
tell_mode(App *a)
{
  int on = nb_app_enabled(a->app) ? 1 : 0;
  if (on != a->told)
    {
      a->told = on;
      say("MODE\t%d\t%d", a->id, on);
    }
}

static gboolean
control_input(gint fd, GIOCondition cond, gpointer data)
{
  App *a = data;
  nb_app_control_input(a->app, fd);
  tell_mode(a);
  return G_SOURCE_CONTINUE;
}

static void
app_free(gpointer p)
{
  App *a = p;
  if (a->watch)
    g_source_remove(a->watch);
  nb_app_free(a->app);
  g_free(a);
}

static void
host_preedit(void *host, const char *text, const NBSpan *spans, int n, int caret)
{
  IC *c = host;
  g_free(c->preedit);
  c->preedit = g_strdup(text);
  g_array_set_size(c->spans, 0);
  g_array_append_vals(c->spans, spans, n);
  if (!nb_core_uses_preedit(c->core))
    return;
  GString *l = g_string_new(NULL);
  g_string_printf(l, "PREEDIT\t%d\t%d\t%d", c->id, caret, n);
  for (int i = 0; i < n; i++)
    g_string_append_printf(l, "\t%u\t%u\t%d", spans[i].start, spans[i].end, spans[i].focused ? 1 : 0);
  char *t = escape(text);
  g_string_append_printf(l, "\t%s", t);
  g_free(t);
  say("%s", l->str);
  g_string_free(l, TRUE);
}

static void
host_commit(void *host, const char *text)
{
  IC *c = host;
  char *t = escape(text);
  say("COMMIT\t%d\t%s", c->id, t);
  g_free(t);
}

static void
host_panel_full(void *host, const NBPanel *p)
{
  IC *c = host;
  const char *preedit = p->preedit;
  if ((preedit == NULL || !*preedit) && p->cands == NULL && p->badge == NULL)
    {
      if (panel_owner == c || panel_owner == NULL)
	panel_hide();
      return;
    }
  char *markup = NULL;
  if (preedit != NULL && *preedit)
    markup = preedit_markup(preedit, (NBSpan *)c->spans->data, c->spans->len);
  panel_show(c, markup, p, c->caret);
  g_free(markup);
}

static void
host_panel(void *host, const char *preedit, GPtrArray *cands, int selected)
{
  NBPanel p = { preedit, cands, NULL, selected, FALSE, NULL };
  host_panel_full(host, &p);
}

static char *
host_text_before_caret(void *host)
{
  return NULL;			/* XIM doesn't tell */
}

static const NBCoreHost host_ops = {
  host_preedit, host_commit, host_panel, host_text_before_caret, host_panel_full
};

static void
ic_free(gpointer p)
{
  IC *c = p;
  if (panel_owner == c)
    panel_hide();
  nb_core_free(c->core);
  g_free(c->preedit);
  g_array_unref(c->spans);
  g_free(c);
}

/* ------------------------------------------------------------------ */
/* From nbime-xim                                                       */

static void
set_caret(IC *c, char **f)
{
  c->caret.x = atoi(f[0]);
  c->caret.y = atoi(f[1]);
  c->caret.width = atoi(f[2]);
  c->caret.height = atoi(f[3]);
  if (c->caret.height <= 0)
    c->caret.height = 16;
}

static void
handle(char *line)
{
  char **f = g_strsplit(line, "\t", -1);
  int n = g_strv_length(f);
  IC *c = n >= 2 ? g_hash_table_lookup(contexts, GINT_TO_POINTER(atoi(f[1]))) : NULL;

  if (strcmp(f[0], "APP") == 0 && n >= 4)
    {
      int id = atoi(f[1]);
      if (g_hash_table_lookup(apps, GINT_TO_POINTER(id)) == NULL)
	{
	  unescape(f[3]);
	  App *a = g_new0(App, 1);
	  a->id = id;
	  a->app = nb_app_new(id, f[3]);
	  int on = atoi(f[2]);
	  if (on >= 0)
	    nb_app_set_enabled(a->app, on != 0);
	  a->told = on;
	  int fd = nb_app_open_control(a->app, "xim");
	  if (fd >= 0)
	    a->watch = g_unix_fd_add(fd, G_IO_IN, control_input, a);
	  g_hash_table_insert(apps, GINT_TO_POINTER(id), a);
	}
    }
  else if (strcmp(f[0], "IC") == 0 && n >= 4)
    {
      App *a = g_hash_table_lookup(apps, GINT_TO_POINTER(atoi(f[2])));
      int id = atoi(f[1]);
      if (a != NULL && c == NULL)
	{
	  c = g_new0(IC, 1);
	  c->id = id;
	  c->app = a;
	  c->preedit = g_strdup("");
	  c->spans = g_array_new(FALSE, FALSE, sizeof(NBSpan));
	  c->caret.height = 16;
	  c->core = nb_core_new_in_app(a->app, &host_ops, c);
	  nb_core_set_use_preedit(c->core, atoi(f[3]) != 0);
	  g_hash_table_insert(contexts, GINT_TO_POINTER(id), c);
	}
    }
  else if (strcmp(f[0], "FOCUS") == 0 && n >= 6 && c != NULL)
    {
      set_caret(c, f + 2);
      nb_core_focus_in(c->core);
      tell_mode(c->app);
    }
  else if (strcmp(f[0], "UNFOCUS") == 0 && c != NULL)
    nb_core_focus_out(c->core);
  else if (strcmp(f[0], "KEY") == 0)
    {
      int used = 0;
      last_key = g_get_monotonic_time();
      /* KEY ic keysym mods time press modifier x y w h */
      if (c != NULL && n >= 11)
	{
	  set_caret(c, f + 7);
	  NBKey k = {
	    (guint)strtoul(f[2], NULL, 10), (guint)strtoul(f[3], NULL, 10),
	    (guint32)strtoul(f[4], NULL, 10), atoi(f[5]) != 0, atoi(f[6]) != 0
	  };
	  used = nb_core_key(c->core, &k) == NB_KEY_USED;
	  tell_mode(c->app);
	}
      say("DONE\t%d", used);
    }
  else if (strcmp(f[0], "RESET") == 0)
    {
      if (c != NULL)
	nb_core_commit_all(c->core);
      say("DONE\t0");
    }
  else if (strcmp(f[0], "DESTROY") == 0 && c != NULL)
    g_hash_table_remove(contexts, GINT_TO_POINTER(c->id));
  else if (strcmp(f[0], "APPGONE") == 0 && n >= 2)
    {
      int id = atoi(f[1]);
      /* its contexts first (nbime-xim sent DESTROY for them already) */
      GHashTableIter it;
      gpointer k, v;
      g_hash_table_iter_init(&it, contexts);
      while (g_hash_table_iter_next(&it, &k, &v))
	if (((IC *)v)->app->id == id)
	  g_hash_table_iter_remove(&it);
      g_hash_table_remove(apps, GINT_TO_POINTER(id));
    }
  g_strfreev(f);
}

static GString *inbuf;

static gboolean
desk_input(gint fd, GIOCondition cond, gpointer data)
{
  char buf[4096];
  ssize_t n = recv(fd, buf, sizeof buf, 0);
  if (n < 0 && errno == EINTR)
    return G_SOURCE_CONTINUE;
  if (n <= 0)
    {
      quit();			/* nbime-xim closed it: no XIM application left */
      return G_SOURCE_REMOVE;
    }
  g_string_append_len(inbuf, buf, n);
  char *nl;
  while ((nl = memchr(inbuf->str, '\n', inbuf->len)) != NULL)
    {
      *nl = 0;
      handle(inbuf->str);
      g_string_erase(inbuf, 0, nl + 1 - inbuf->str);
    }
  return G_SOURCE_CONTINUE;
}

static gboolean
idle_check(gpointer data)
{
  if (g_get_monotonic_time() - last_key < (gint64)idle_exit * G_USEC_PER_SEC)
    return G_SOURCE_CONTINUE;
  /* nothing being typed anywhere */
  GHashTableIter it;
  gpointer k, v;
  g_hash_table_iter_init(&it, contexts);
  while (g_hash_table_iter_next(&it, &k, &v))
    if (!nb_core_idle(((IC *)v)->core))
      return G_SOURCE_CONTINUE;
  nb_core_log("XIM: %d s without a key: ends", idle_exit);
  quit();
  return G_SOURCE_REMOVE;
}

static void
quit(void)
{
  static gboolean quitting;
  if (quitting)
    _exit(0);
  quitting = TRUE;
  /* the tray's sockets go; the applications in front step back */
  g_hash_table_remove_all(contexts);
  g_hash_table_remove_all(apps);
  exit(0);
}

int
main(int argc, char **argv)
{
  g_set_prgname("nbime-xim-conv");
  /* Ours is the only window; no input method in it. */
  g_setenv("GDK_BACKEND", "x11", TRUE);
  g_setenv("GTK_IM_MODULE", "gtk-im-context-simple", TRUE);
  g_unsetenv("XMODIFIERS");
  gtk_init(&argc, &argv);
  nb_core_set_app_name("nbime-xim");
  apps = g_hash_table_new_full(NULL, NULL, NULL, app_free);
  contexts = g_hash_table_new_full(NULL, NULL, NULL, ic_free);
  inbuf = g_string_new(NULL);
  last_key = g_get_monotonic_time();
  g_unix_fd_add(desk, G_IO_IN | G_IO_HUP | G_IO_ERR, desk_input, NULL);
  if (g_getenv("NBIME_XIM_IDLE") != NULL && atoi(g_getenv("NBIME_XIM_IDLE")) > 0)
    idle_exit = atoi(g_getenv("NBIME_XIM_IDLE"));
  g_timeout_add_seconds(MIN(30, idle_exit), idle_check, NULL);
  gtk_main();
  return 0;
}
