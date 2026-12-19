/* im-nbime.c: NBInputMethod for GTK 3 applications (Firefox, ...).
 *
 * frontend/NBInputManager.m for GtkIMContext: the same keys, the same
 * engine servers (PROTOCOL.md), settings
 * (~/Library/Preferences/org.nextbsd.NBInputMethod.plist) and learning
 * (~/Library/NBIME/learning.plist) as the GNUstep applications, with the
 * preedit drawn by the application (on-the-spot) and the candidates in a
 * popup. Keys it leaves alone go to GTK's own simple input method, as
 * when no input method is set.
 *
 * The context id is "nbime": GTK_IM_MODULE=nbime selects it, and GTK
 * picks it by itself for a Japanese locale.
 */
#include <gtk/gtk.h>
#include <gtk/gtkimmodule.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <glib-unix.h>
#include "plist.h"
#include "romaji.h"
#include "engine.h"

#define LEFT_CONTEXT_LENGTH 40
#define MAX_SHOWN 9
#define MAX_LEARNED 5000
#define TAP_TIME 600		/* ms: a Command key let go sooner is a tap */

typedef enum { ST_IDLE, ST_COMPOSING, ST_CONVERTING } State;
typedef enum { F_NONE, F_HIRAGANA, F_KATAKANA, F_HALF_KATAKANA, F_FULL_ALNUM, F_HALF_ALNUM } Form;

/* Keys as NSEvent gives them, so the logic reads as NBInputManager's. */
enum {
  K_UP = 0xF700, K_DOWN, K_LEFT, K_RIGHT,
  K_F6 = 0xF709, K_F7, K_F8, K_F9, K_F10,
  K_ENTER = 0x03, K_TAB = 0x09, K_RETURN = 0x0d, K_ESCAPE = 0x1b, K_DELETE = 0x7f
};

static void
nblog(const char *fmt, ...)
{
  static int on = -1;
  if (on < 0)
    on = g_getenv("NBIME_DEBUG") != NULL;
  if (!on)
    return;
  va_list ap;
  va_start(ap, fmt);
  char *s = g_strdup_vprintf(fmt, ap);
  va_end(ap);
  char *path = g_build_filename(g_get_home_dir(), "Library/Logs/NBInputMethod.log", NULL);
  FILE *f = fopen(path, "a");
  if (f != NULL)
    {
      fprintf(f, "[%s %d gtk] %s\n", g_get_prgname() ? g_get_prgname() : "?", (int)getpid(), s);
      fclose(f);
    }
  g_free(path);
  g_free(s);
}

/* ------------------------------------------------------------------ */
/* Settings and learning, shared with the GNUstep applications          */

typedef struct {
  char *engine;
  int punctuation;
  gboolean full_width_space, start_in_japanese, command_tap, learning;
  char *toggle_key;
} Settings;

static Settings settings;
static struct timespec settings_mtime;
static gboolean settings_loaded;

static gboolean
mtime_changed(const char *path, struct timespec *last, gboolean loaded)
{
  struct stat st;
  struct timespec m = { 0, 0 };
  if (stat(path, &st) == 0)
    m = st.st_mtim;
  gboolean changed = !loaded || m.tv_sec != last->tv_sec || m.tv_nsec != last->tv_nsec;
  *last = m;
  return changed;
}

static void
load_settings(void)
{
  char *path = g_build_filename(g_get_home_dir(), "Library/Preferences",
				"org.nextbsd.NBInputMethod.plist", NULL);
  if (mtime_changed(path, &settings_mtime, settings_loaded))
    {
      PNode *d = pl_read_file(path);
      const char *s;
      g_free(settings.engine);
      g_free(settings.toggle_key);
      s = pl_string(pl_get(d, "Engine"));
      if (g_getenv("NBIME_ENGINE") != NULL)	/* for tests */
	s = g_getenv("NBIME_ENGINE");
      settings.engine = g_strdup(s ? s : "mozc");
      settings.punctuation = (int)pl_number(pl_get(d, "Punctuation"), 0);
      settings.full_width_space = pl_number(pl_get(d, "FullWidthSpace"), 1) != 0;
      settings.start_in_japanese = pl_number(pl_get(d, "StartInJapanese"), 0) != 0;
      settings.command_tap = pl_number(pl_get(d, "CommandTap"), 1) != 0;
      settings.learning = pl_number(pl_get(d, "Learning"), 1) != 0;
      s = pl_string(pl_get(d, "ToggleKey"));
      settings.toggle_key = g_strdup(s ? s : "ctrl-space");
      /* NBIMEPunctuation: 0 、。 1 ，． 2 ，。 3 、． */
      int p = settings.punctuation;
      romaji_set_punctuation((p == 1 || p == 2) ? "，" : "、", (p == 1 || p == 3) ? "．" : "。");
      pl_free(d);
      settings_loaded = TRUE;
      nblog("settings: engine %s", settings.engine);
    }
  g_free(path);
}

static PNode *learned;		/* reading -> (word, last used) */
static struct timespec learned_mtime;
static gboolean learned_loaded;

static char *
learning_path(void)
{
  return g_build_filename(g_get_home_dir(), "Library/NBIME/learning.plist", NULL);
}

/* Another application may have learned: read the file again when it
   changed. */
static void
sync_learning(void)
{
  char *path = learning_path();
  if (mtime_changed(path, &learned_mtime, learned_loaded))
    {
      pl_free(learned);
      learned = pl_read_file(path);
      if (learned == NULL || learned->type != P_DICT)
	{
	  pl_free(learned);
	  learned = pl_new_dict();
	}
      learned_loaded = TRUE;
    }
  g_free(path);
}

static const char *
learned_word(const char *reading)
{
  if (!settings.learning || !*reading)
    return NULL;
  sync_learning();
  PNode *e = pl_get(learned, reading);
  if (e == NULL || e->type != P_ARRAY || e->items->len == 0)
    return NULL;
  return pl_string(g_ptr_array_index(e->items, 0));
}

static double
last_use(PNode *e)
{
  return (e->type == P_ARRAY && e->items->len > 1)
    ? pl_number(g_ptr_array_index(e->items, 1), 0) : 0;
}

static void
learn(const char *word, const char *reading)
{
  if (!settings.learning || !*reading || !*word)
    return;
  sync_learning();
  PNode *e = pl_new_array();
  g_ptr_array_add(e->items, pl_new_string(word));
  /* seconds since 2001, as NSDate's reference date */
  g_ptr_array_add(e->items, pl_new_number(g_get_real_time() / 1e6 - 978307200.0));
  pl_dict_set(learned, reading, e);
  while (learned->items->len / 2 > MAX_LEARNED)
    {
      guint oldest = 0;
      for (guint i = 2; i + 1 < learned->items->len; i += 2)
	if (last_use(g_ptr_array_index(learned->items, i + 1))
	    < last_use(g_ptr_array_index(learned->items, oldest + 1)))
	  oldest = i;
      pl_dict_remove_index(learned, oldest);
    }
  char *path = learning_path();
  pl_write_file(path, learned);
  mtime_changed(path, &learned_mtime, TRUE);
  g_free(path);
}

/* ------------------------------------------------------------------ */
/* The candidate popup                                                  */

static GtkWidget *panel, *panel_preedit, *panel_sep, *panel_list, *panel_page;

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
    "#nbime-candidates { border: 1px solid @borders; background-color: @theme_base_color; }"
    "#nbime-candidates label { font-size: 11pt; padding: 1px 6px; }"
    "#nbime-candidates list { background-color: transparent; }"
    "#nbime-candidates row:selected, #nbime-candidates row:selected:backdrop"
    " { background-color: @theme_selected_bg_color; color: @theme_selected_fg_color; }"
    "#nbime-candidates .dim { color: @insensitive_fg_color; }", -1, NULL);
  gtk_style_context_add_provider_for_screen(gdk_screen_get_default(),
					    GTK_STYLE_PROVIDER(css),
					    GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  g_object_unref(css);
  GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
  gtk_container_set_border_width(GTK_CONTAINER(box), 3);
  panel_preedit = gtk_label_new(NULL);
  gtk_label_set_xalign(GTK_LABEL(panel_preedit), 0);
  panel_sep = gtk_separator_new(GTK_ORIENTATION_HORIZONTAL);
  panel_list = gtk_list_box_new();
  gtk_list_box_set_selection_mode(GTK_LIST_BOX(panel_list), GTK_SELECTION_SINGLE);
  gtk_widget_set_can_focus(panel_list, FALSE);
  panel_page = gtk_label_new(NULL);
  gtk_label_set_xalign(GTK_LABEL(panel_page), 0);
  gtk_style_context_add_class(gtk_widget_get_style_context(panel_page), "dim");
  gtk_box_pack_start(GTK_BOX(box), panel_preedit, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(box), panel_sep, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(box), panel_list, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(box), panel_page, FALSE, FALSE, 0);
  gtk_container_add(GTK_CONTAINER(panel), box);
  gtk_widget_show_all(box);
}

static void
panel_hide(void)
{
  if (panel != NULL && gtk_widget_get_visible(panel))
    gtk_widget_hide(panel);
}

/* preedit: shown above the list when the client has no preedit of its
   own; cands may be NULL. at: the caret, in root window coordinates. */
static void
panel_show(const char *preedit, GPtrArray *cands, int selected, GdkRectangle at)
{
  panel_build();
  gboolean has_pre = preedit != NULL && *preedit;
  if (has_pre)
    {
      char *m = g_markup_printf_escaped("<u>%s</u>", preedit);
      gtk_label_set_markup(GTK_LABEL(panel_preedit), m);
      g_free(m);
    }
  gtk_widget_set_visible(panel_preedit, has_pre);
  gtk_widget_set_visible(panel_sep, has_pre && cands != NULL && cands->len > 0);

  GList *rows = gtk_container_get_children(GTK_CONTAINER(panel_list));
  for (GList *l = rows; l; l = l->next)
    gtk_widget_destroy(l->data);
  g_list_free(rows);
  int n = cands ? (int)cands->len : 0;
  int first = (selected / MAX_SHOWN) * MAX_SHOWN;
  for (int i = 0; i < MAX_SHOWN && first + i < n; i++)
    {
      char *t = g_strdup_printf("%d  %s", i + 1, (char *)g_ptr_array_index(cands, first + i));
      GtkWidget *lab = gtk_label_new(t);
      g_free(t);
      gtk_label_set_xalign(GTK_LABEL(lab), 0);
      gtk_widget_show(lab);
      gtk_list_box_insert(GTK_LIST_BOX(panel_list), lab, -1);
      if (first + i == selected)
	gtk_list_box_select_row(GTK_LIST_BOX(panel_list),
				gtk_list_box_get_row_at_index(GTK_LIST_BOX(panel_list), i));
    }
  gtk_widget_set_visible(panel_list, n > 0);
  if (n > MAX_SHOWN)
    {
      char *t = g_strdup_printf("%d / %d", selected + 1, n);
      gtk_label_set_text(GTK_LABEL(panel_page), t);
      g_free(t);
    }
  gtk_widget_set_visible(panel_page, n > MAX_SHOWN);

  /* The panel's top at the caret's bottom; kept on the monitor. */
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
  gtk_window_move(GTK_WINDOW(panel), x, y);
  gtk_widget_show(panel);
}

/* ------------------------------------------------------------------ */
/* The context                                                          */

typedef struct {
  GtkIMContext parent;
  GtkIMContext *slave;		/* GTK's simple method, for keys we leave */
  GdkWindow *client_window;
  GdkRectangle cursor;
  gboolean use_preedit;
  gboolean has_focus;

  State state;
  Romaji *romaji;
  GPtrArray *segs;		/* Seg, while converting */
  int focus;			/* the segment worked on */
  gboolean show_list;
  Form last_form;
  int form_step;
  gboolean alpha_run;		/* a capital letter: the rest as typed */
  char *context;		/* text before the composition */

  char *preedit;		/* what the application shows */
  PangoAttrList *attrs;
  int caret;			/* in characters */
  gboolean preedit_shown;
} NBIMContext;

typedef struct { GtkIMContextClass parent_class; } NBIMContextClass;

static GType nbim_context_type;
#define NBIM_CONTEXT(o) ((NBIMContext *)(o))
static GtkIMContextClass *parent_class;

/* Japanese input on or off: one setting for the whole application, as
   in the GNUstep applications. */
static gboolean enabled;
static gboolean enabled_set;

static void commit_all(NBIMContext *c);

/* -- the menu bar's input menu ---------------------------------------
   The menu extra (menuextra/) shows the mode of the application in
   front. GNUstep applications tell it with distributed notifications;
   here, datagrams on /tmp/nbime-<uid>/menu.sock:
     STATE <TAB> pid <TAB> enabled <TAB> active <TAB> name
   and it asks back on /tmp/nbime-<uid>/gtk-<pid>.sock:
     ENABLE <TAB> 0|1      QUERY                                       */

static NBIMContext *focused;	/* the context with the focus, if any */
static char *control_path;

static char *
nbime_tmp(const char *name)
{
  char *dir = g_strdup_printf("/tmp/nbime-%u", (unsigned)getuid());
  g_mkdir(dir, 0700);
  char *p = g_build_filename(dir, name, NULL);
  g_free(dir);
  return p;
}

static void
report_state(gboolean active)
{
  static int fd = -1;
  if (fd < 0)
    fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  if (fd < 0)
    return;
  struct sockaddr_un sa;
  memset(&sa, 0, sizeof sa);
  sa.sun_family = AF_UNIX;
  char *p = nbime_tmp("menu.sock");
  g_strlcpy(sa.sun_path, p, sizeof sa.sun_path);
  g_free(p);
  char *msg = g_strdup_printf("STATE\t%d\t%d\t%d\t%s", (int)getpid(), enabled ? 1 : 0,
			      active ? 1 : 0, g_get_application_name() ? g_get_application_name()
			      : (g_get_prgname() ? g_get_prgname() : "?"));
  sendto(fd, msg, strlen(msg), 0, (struct sockaddr *)&sa, sizeof sa);
  g_free(msg);
}

static void
set_enabled(NBIMContext *c, gboolean flag)
{
  if (flag == enabled)
    return;
  if (!flag && c != NULL)
    commit_all(c);
  enabled = flag;
  nblog("mode %s", flag ? "Japanese" : "direct");
  report_state(TRUE);
}

static gboolean
control_input(gint fd, GIOCondition cond, gpointer data)
{
  char buf[256];
  ssize_t n = recv(fd, buf, sizeof buf - 1, 0);
  if (n <= 0)
    return G_SOURCE_CONTINUE;
  buf[n] = 0;
  if (g_str_has_prefix(buf, "ENABLE\t"))
    {
      enabled_set = TRUE;
      set_enabled(focused, buf[7] == '1');
      report_state(focused != NULL);
    }
  else if (g_str_has_prefix(buf, "QUERY") && focused != NULL)
    report_state(TRUE);
  return G_SOURCE_CONTINUE;
}

static void
remove_control(void)
{
  if (control_path)
    unlink(control_path);
}

static void
open_control(void)
{
  if (control_path != NULL)
    return;
  char name[64];
  snprintf(name, sizeof name, "gtk-%d.sock", (int)getpid());
  control_path = nbime_tmp(name);
  int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  struct sockaddr_un sa;
  memset(&sa, 0, sizeof sa);
  sa.sun_family = AF_UNIX;
  g_strlcpy(sa.sun_path, control_path, sizeof sa.sun_path);
  unlink(control_path);
  if (fd < 0 || bind(fd, (struct sockaddr *)&sa, sizeof sa) != 0)
    {
      if (fd >= 0)
	close(fd);
      return;
    }
  g_unix_fd_add(fd, G_IO_IN, control_input, NULL);
  atexit(remove_control);
}

/* -- preedit -------------------------------------------------------- */

static void
set_preedit(NBIMContext *c, const char *text, PangoAttrList *attrs, int caret)
{
  gboolean had = c->preedit_shown;
  g_free(c->preedit);
  c->preedit = g_strdup(text ? text : "");
  if (c->attrs)
    pango_attr_list_unref(c->attrs);
  c->attrs = attrs ? attrs : pango_attr_list_new();
  c->caret = caret;
  if (!c->use_preedit)
    return;
  if (*c->preedit && !had)
    {
      c->preedit_shown = TRUE;
      g_signal_emit_by_name(c, "preedit-start");
    }
  if (*c->preedit || had)
    g_signal_emit_by_name(c, "preedit-changed");
  if (!*c->preedit && had)
    {
      c->preedit_shown = FALSE;
      g_signal_emit_by_name(c, "preedit-end");
    }
}

static GdkRectangle
caret_on_screen(NBIMContext *c)
{
  GdkRectangle r = c->cursor;
  if (r.height <= 0)
    r.height = 16;
  if (c->client_window != NULL)
    gdk_window_get_root_coords(c->client_window, r.x, r.y, &r.x, &r.y);
  return r;
}

static PangoAttrList *
add_span(PangoAttrList *l, guint start, guint end, gboolean focused)
{
  PangoAttribute *a = pango_attr_underline_new(focused ? PANGO_UNDERLINE_DOUBLE
					       : PANGO_UNDERLINE_SINGLE);
  a->start_index = start;
  a->end_index = end;
  pango_attr_list_insert(l, a);
  if (focused)
    {
      /* The selection colours; Firefox takes a background as the
	 clause being converted. */
      a = pango_attr_background_new(0x3030, 0x6c6c, 0xd0d0);
      a->start_index = start;
      a->end_index = end;
      pango_attr_list_insert(l, a);
      a = pango_attr_foreground_new(0xffff, 0xffff, 0xffff);
      a->start_index = start;
      a->end_index = end;
      pango_attr_list_insert(l, a);
    }
  return l;
}

static void
refresh(NBIMContext *c)
{
  if (c->state == ST_IDLE)
    {
      set_preedit(c, "", NULL, 0);
      panel_hide();
      return;
    }
  GString *s = g_string_new(NULL);
  PangoAttrList *attrs = pango_attr_list_new();
  int caret;
  if (c->state == ST_COMPOSING)
    {
      char *d = romaji_display(c->romaji);
      g_string_append(s, d);
      g_free(d);
      add_span(attrs, 0, s->len, FALSE);
      caret = g_utf8_strlen(s->str, -1);
    }
  else
    {
      caret = 0;
      for (int i = 0; i < (int)c->segs->len; i++)
	{
	  guint start = s->len;
	  g_string_append(s, seg_text(g_ptr_array_index(c->segs, i)));
	  add_span(attrs, start, s->len, i == c->focus);
	  if (i == c->focus)
	    caret = g_utf8_strlen(s->str, -1);
	}
    }
  GPtrArray *list = NULL;
  int sel = 0;
  if (c->state == ST_CONVERTING && c->show_list)
    {
      Seg *seg = g_ptr_array_index(c->segs, c->focus);
      list = seg->cands;
      sel = seg->index;
    }
  set_preedit(c, s->str, attrs, caret);
  if (!c->use_preedit)
    panel_show(s->str, list, sel, caret_on_screen(c));
  else if (list != NULL)
    panel_show(NULL, list, sel, caret_on_screen(c));
  else
    panel_hide();
  g_string_free(s, TRUE);
}

/* -- commit and cancel ---------------------------------------------- */

static void
reset_state(NBIMContext *c)
{
  romaji_reset(c->romaji);
  if (c->segs)
    g_ptr_array_unref(c->segs);
  c->segs = NULL;
  c->focus = 0;
  c->show_list = FALSE;
  c->last_form = F_NONE;
  c->state = ST_IDLE;
  c->alpha_run = FALSE;
  g_free(c->context);
  c->context = NULL;
  panel_hide();
}

/* The preedit goes first, as GTK's own method does: an entry lays the
   committed text out with the preedit it still has otherwise. */
static void
commit_string(NBIMContext *c, const char *s)
{
  char *text = g_strdup(s);
  reset_state(c);
  set_preedit(c, "", NULL, 0);
  if (text != NULL && *text)
    {
      nblog("commit \"%s\"", text);
      g_signal_emit_by_name(c, "commit", text);
    }
  g_free(text);
}

static char *
converted_string(NBIMContext *c)
{
  GString *s = g_string_new(NULL);
  for (guint i = 0; c->segs && i < c->segs->len; i++)
    g_string_append(s, seg_text(g_ptr_array_index(c->segs, i)));
  return g_string_free(s, FALSE);
}

/* Commits the conversion, learning the candidates the user picked (not
   the first one offered) for their readings. */
static void
commit_conversion(NBIMContext *c)
{
  for (guint i = 0; i < c->segs->len; i++)
    {
      Seg *seg = g_ptr_array_index(c->segs, i);
      if (seg->index != 0 && seg->index != seg->form_index
	  && strcmp(seg_text(seg), seg->reading) != 0)
	learn(seg_text(seg), seg->reading);
    }
  char *s = converted_string(c);
  commit_string(c, s);
  g_free(s);
}

static void
commit_all(NBIMContext *c)
{
  if (c->state == ST_CONVERTING)
    commit_conversion(c);
  else if (c->state == ST_COMPOSING)
    {
      romaji_flush(c->romaji);
      char *k = romaji_kana(c->romaji);
      commit_string(c, k);
      g_free(k);
    }
}

static void
cancel(NBIMContext *c)
{
  reset_state(c);
  set_preedit(c, "", NULL, 0);
}

static void
back_to_reading(NBIMContext *c)
{
  if (c->segs)
    g_ptr_array_unref(c->segs);
  c->segs = NULL;
  c->show_list = FALSE;
  c->last_form = F_NONE;
  c->state = ST_COMPOSING;
  refresh(c);
}

/* -- conversion ----------------------------------------------------- */

static char *
last_chars(const char *s, int n)
{
  glong len = g_utf8_strlen(s, -1);
  return g_strdup(len > n ? g_utf8_offset_to_pointer(s, len - n) : s);
}

static char *
text_before_caret(NBIMContext *c)
{
  char *text = NULL;
  int index = 0;
  if (!gtk_im_context_get_surrounding(GTK_IM_CONTEXT(c), &text, &index) || text == NULL)
    {
      g_free(text);
      return g_strdup("");
    }
  char *before = g_strndup(text, index);
  g_free(text);
  char *r = last_chars(before, LEFT_CONTEXT_LENGTH);
  g_free(before);
  return r;
}

static void
begin(NBIMContext *c)
{
  g_free(c->context);
  c->context = text_before_caret(c);
  c->state = ST_COMPOSING;
}

static char *
context_before_segment(NBIMContext *c, int i)
{
  GString *s = g_string_new(c->context ? c->context : "");
  for (int k = 0; k < i && c->segs && k < (int)c->segs->len; k++)
    g_string_append(s, seg_text(g_ptr_array_index(c->segs, k)));
  char *r = last_chars(s->str, LEFT_CONTEXT_LENGTH);
  g_string_free(s, TRUE);
  return r;
}

static Seg *
fallback_segment(const char *reading)
{
  Seg *s = seg_new(reading);
  g_ptr_array_add(s->cands, g_strdup(reading));
  g_ptr_array_add(s->cands, kana_to_katakana(reading));
  s->complete = TRUE;
  return s;
}

/* Segments for kana from segment `from` on (those before stay), the
   first new one first_length characters long (0: the engine decides). */
static void
segment_from(NBIMContext *c, int from, const char *kana, int first_length)
{
  char *ctx = context_before_segment(c, from);
  gint64 t0 = g_get_monotonic_time();
  /* From the start of the reading the keys as typed go too (v3), when
     they are plain romaji (the IME's own capitals and punctuation styles
     differ from Mozc's). */
  char *romaji = NULL;
  if (from == 0 && first_length == 0)
    {
      romaji = romaji_raw(c->romaji);
      if (*romaji == 0 || strspn(romaji, "abcdefghijklmnopqrstuvwxyz-") != strlen(romaji))
	g_clear_pointer(&romaji, g_free);
    }
  GPtrArray *segs = engine_segments_romaji(settings.engine, kana, ctx, first_length, romaji);
  /* The engine fixed a typo: the reading is what it made of the keys
     (not when only the width of letters differs: Mozc's are half). */
  if (romaji != NULL && segs != NULL && segs->len > 0)
    {
      GString *fixed = g_string_new(NULL);
      for (guint i = 0; i < segs->len; i++)
	g_string_append(fixed, ((Seg *)g_ptr_array_index(segs, i))->reading);
      char *wide = ascii_to_fullwidth(fixed->str);
      if (strcmp(fixed->str, kana) != 0 && strcmp(wide, kana) != 0)
	{
	  nblog("reading fixed: %s -> %s", kana, fixed->str);
	  romaji_set_kana(c->romaji, fixed->str);
	}
      g_free(wide);
      g_string_free(fixed, TRUE);
    }
  g_free(romaji);
  nblog("segment \"%s\" (context \"%s\", fixed %d) via %s: %d segments in %d ms",
	kana, ctx, first_length, settings.engine, segs ? (int)segs->len : 0,
	(int)((g_get_monotonic_time() - t0) / 1000));
  g_free(ctx);
  if (segs == NULL)
    {
      segs = g_ptr_array_new_with_free_func((GDestroyNotify)seg_free);
      g_ptr_array_add(segs, fallback_segment(kana));
    }
  /* What the user chose for a reading before comes first. */
  for (guint i = 0; i < segs->len; i++)
    {
      Seg *seg = g_ptr_array_index(segs, i);
      const char *w = learned_word(seg->reading);
      if (w == NULL || (seg->cands->len > 0 && strcmp(g_ptr_array_index(seg->cands, 0), w) == 0))
	continue;
      int at = seg_find(seg, w);
      char *word = g_strdup(w);
      if (at >= 0)
	g_ptr_array_remove_index(seg->cands, at);
      g_ptr_array_insert(seg->cands, 0, word);
      seg->index = 0;
    }
  GPtrArray *all = g_ptr_array_new_with_free_func((GDestroyNotify)seg_free);
  for (int i = 0; i < from && c->segs && i < (int)c->segs->len; i++)
    g_ptr_array_add(all, g_ptr_array_steal_index(c->segs, 0));
  for (guint i = 0; i < segs->len; i++)
    g_ptr_array_add(all, g_ptr_array_index(segs, i));
  g_ptr_array_set_free_func(segs, NULL);
  g_ptr_array_unref(segs);
  if (c->segs)
    g_ptr_array_unref(c->segs);
  c->segs = all;
}

static void
convert(NBIMContext *c)
{
  romaji_flush(c->romaji);
  char *kana = romaji_kana(c->romaji);
  if (!*kana)
    {
      g_free(kana);
      cancel(c);
      return;
    }
  if (c->segs)
    g_ptr_array_unref(c->segs);
  c->segs = NULL;
  segment_from(c, 0, kana, 0);
  g_free(kana);
  c->focus = 0;
  c->show_list = FALSE;
  c->last_form = F_NONE;
  c->state = ST_CONVERTING;
}

static void
add_unique(GPtrArray *a, const char *s)
{
  for (guint i = 0; i < a->len; i++)
    if (strcmp(g_ptr_array_index(a, i), s) == 0)
      return;
  g_ptr_array_add(a, g_strdup(s));
}

/* The full candidate list of the focused segment, fetched once. */
static void
complete_focused(NBIMContext *c)
{
  Seg *seg = g_ptr_array_index(c->segs, c->focus);
  if (seg->complete)
    return;
  char *ctx = context_before_segment(c, c->focus);
  GPtrArray *more = engine_candidates(settings.engine, seg->reading, ctx);
  g_free(ctx);
  for (guint i = 0; more && i < more->len; i++)
    add_unique(seg->cands, g_ptr_array_index(more, i));
  if (more)
    g_ptr_array_unref(more);
  add_unique(seg->cands, seg->reading);
  char *kata = kana_to_katakana(seg->reading);
  add_unique(seg->cands, kata);
  g_free(kata);
  seg->complete = TRUE;
}

static void
resize_focused(NBIMContext *c, int delta)
{
  glong start = 0;
  for (int i = 0; i < c->focus; i++)
    start += g_utf8_strlen(((Seg *)g_ptr_array_index(c->segs, i))->reading, -1);
  char *all = romaji_kana(c->romaji);
  const char *kana = g_utf8_offset_to_pointer(all, start);
  int len = (int)g_utf8_strlen(((Seg *)g_ptr_array_index(c->segs, c->focus))->reading, -1) + delta;
  if (len >= 1 && len <= g_utf8_strlen(kana, -1))
    {
      segment_from(c, c->focus, kana, len);
      c->show_list = FALSE;
    }
  g_free(all);
}

static char *
cycle_case(const char *s, int step)
{
  switch (step % 3)
    {
    case 1: return g_ascii_strup(s, -1);
    case 2:
      {
	char *t = g_ascii_strdown(s, -1);
	if (*t)
	  t[0] = g_ascii_toupper(t[0]);
	return t;
      }
    default: return g_ascii_strdown(s, -1);
    }
}

static char *
form_text(NBIMContext *c, Form form, const char *reading, const char *raw)
{
  switch (form)
    {
    case F_KATAKANA: return kana_to_katakana(reading);
    case F_HALF_KATAKANA: return kana_to_halfwidth_katakana(reading);
    case F_FULL_ALNUM:
      {
	char *t = cycle_case(raw, c->form_step), *f = ascii_to_fullwidth(t);
	g_free(t);
	return f;
      }
    case F_HALF_ALNUM: return cycle_case(raw, c->form_step);
    default: return g_strdup(reading);
    }
}

/* F6..F10: the whole reading (composing) or the focused segment
   (converting) in another form, not committed. */
static void
apply_form(NBIMContext *c, Form form)
{
  if (form == c->last_form && (form == F_FULL_ALNUM || form == F_HALF_ALNUM))
    c->form_step++;
  else
    c->form_step = 0;
  c->last_form = form;
  if (c->state == ST_COMPOSING)
    {
      romaji_flush(c->romaji);
      char *k = romaji_kana(c->romaji);
      Seg *s = seg_new(k);
      g_free(k);
      s->complete = TRUE;
      if (c->segs)
	g_ptr_array_unref(c->segs);
      c->segs = g_ptr_array_new_with_free_func((GDestroyNotify)seg_free);
      g_ptr_array_add(c->segs, s);
      c->focus = 0;
      c->show_list = FALSE;
      c->state = ST_CONVERTING;
    }
  Seg *seg = g_ptr_array_index(c->segs, c->focus);
  char *raw = c->segs->len == 1 ? romaji_raw(c->romaji) : kana_to_romaji(seg->reading);
  char *text = form_text(c, form, seg->reading, raw);
  int i = seg_find(seg, text);
  if (i < 0)
    {
      g_ptr_array_add(seg->cands, text);
      i = seg->cands->len - 1;
    }
  else
    g_free(text);
  g_free(raw);
  seg->index = i;
  seg->form_index = i;
}

/* -- keys ----------------------------------------------------------- */

static gboolean
is_typing_char(gunichar c)
{
  return c >= 0x21 && c <= 0x7e;
}

static Form
form_for_key(gunichar c, gboolean ctrl)
{
  if (!ctrl)
    switch (c)
      {
      case K_F6: return F_HIRAGANA;
      case K_F7: return F_KATAKANA;
      case K_F8: return F_HALF_KATAKANA;
      case K_F9: return F_FULL_ALNUM;
      case K_F10: return F_HALF_ALNUM;
      default: return F_NONE;
      }
  switch (c)
    {
    case 'u': return F_HIRAGANA;
    case 'i': return F_KATAKANA;
    case 'o': return F_HALF_KATAKANA;
    case 'p': return F_FULL_ALNUM;
    case 't': return F_HALF_ALNUM;
    default: return F_NONE;
    }
}

static void
type_char(NBIMContext *c, gunichar t)
{
  if (t >= 'A' && t <= 'Z')
    c->alpha_run = TRUE;
  if (c->alpha_run)
    romaji_append_literal(c->romaji, (char)t);
  else
    romaji_append(c->romaji, (char)t);
}

static gboolean
is_toggle_key(const char *key, gunichar c, gboolean ctrl, gboolean shift, gboolean alt, gboolean cmd)
{
  if (cmd)
    return FALSE;
  if (strcmp(key, "ctrl-shift-space") == 0)
    return ctrl && shift && !alt && c == ' ';
  if (strcmp(key, "alt-grave") == 0)
    return alt && !ctrl && (c == '`' || c == '~');
  if (strcmp(key, "none") == 0)
    return FALSE;
  return ctrl && !shift && !alt && c == ' ';
}

/* The key as NBInputManager sees it: c is what it is without Shift (a
   letter in lower case with Control), t what it types. */
static void
key_chars(GdkEventKey *e, gunichar *c, gunichar *t)
{
  switch (e->keyval)
    {
    case GDK_KEY_Up: case GDK_KEY_KP_Up: *c = K_UP; break;
    case GDK_KEY_Down: case GDK_KEY_KP_Down: *c = K_DOWN; break;
    case GDK_KEY_Left: case GDK_KEY_KP_Left: *c = K_LEFT; break;
    case GDK_KEY_Right: case GDK_KEY_KP_Right: *c = K_RIGHT; break;
    case GDK_KEY_F6: *c = K_F6; break;
    case GDK_KEY_F7: *c = K_F7; break;
    case GDK_KEY_F8: *c = K_F8; break;
    case GDK_KEY_F9: *c = K_F9; break;
    case GDK_KEY_F10: *c = K_F10; break;
    case GDK_KEY_Return: *c = K_RETURN; break;
    case GDK_KEY_KP_Enter: *c = K_ENTER; break;
    case GDK_KEY_Tab: case GDK_KEY_ISO_Left_Tab: case GDK_KEY_KP_Tab: *c = K_TAB; break;
    case GDK_KEY_Escape: *c = K_ESCAPE; break;
    case GDK_KEY_BackSpace: *c = K_DELETE; break;
    case GDK_KEY_space: case GDK_KEY_KP_Space: *c = ' '; break;
    default:
      *c = gdk_keyval_to_unicode(e->keyval);
      if (*c >= 'A' && *c <= 'Z' && (e->state & GDK_CONTROL_MASK))
	*c = *c - 'A' + 'a';
    }
  *t = *c;
}

static gboolean
handle_mode_keyval(NBIMContext *c, guint keyval)
{
  switch (keyval)
    {
    case GDK_KEY_Zenkaku_Hankaku:
    case GDK_KEY_Kanji:
      set_enabled(c, !enabled);
      return TRUE;
    case GDK_KEY_Hangul:		/* the Mac's かな (LANG1) */
    case GDK_KEY_Hiragana_Katakana:
    case GDK_KEY_Hiragana:
    case GDK_KEY_Katakana:
    case GDK_KEY_Kana_Shift:
      set_enabled(c, TRUE);
      return TRUE;
    case GDK_KEY_Hangul_Hanja:	/* the Mac's 英数 (LANG2) */
    case GDK_KEY_Eisu_toggle:
    case GDK_KEY_Eisu_Shift:
    case GDK_KEY_Muhenkan:
      set_enabled(c, FALSE);
      return TRUE;
    }
  return FALSE;
}

static gboolean
is_mode_keyval(guint k)
{
  return k >= 0xff21 && k <= 0xff34;
}

static gboolean
is_command_keyval(guint k)
{
  return k == GDK_KEY_Super_L || k == GDK_KEY_Super_R || k == GDK_KEY_Meta_L || k == GDK_KEY_Meta_R;
}

#define CMD_MASK (GDK_SUPER_MASK | GDK_META_MASK | GDK_MOD4_MASK)

/* YES when the key was used. */
static gboolean
handle_key(NBIMContext *c, GdkEventKey *e, gunichar ch, gunichar t)
{
  gboolean ctrl = (e->state & GDK_CONTROL_MASK) != 0;
  gboolean alt = (e->state & GDK_MOD1_MASK) != 0;
  gboolean cmd = (e->state & CMD_MASK) != 0;
  gboolean shift = (e->state & GDK_SHIFT_MASK) != 0;

  if (is_toggle_key(settings.toggle_key, ch, ctrl, shift, alt, cmd))
    {
      set_enabled(c, !enabled);
      return TRUE;
    }
  if (!enabled)
    return FALSE;

  if (c->state != ST_IDLE && !cmd && !alt)
    {
      Form form = form_for_key(ch, ctrl);
      if (form != F_NONE)
	{
	  apply_form(c, form);
	  refresh(c);
	  return TRUE;
	}
    }
  if (form_for_key(ch, FALSE) == F_NONE)
    c->last_form = F_NONE;

  /* Shortcuts go through; the composition is finished first. */
  if (ctrl || cmd || alt)
    {
      commit_all(c);
      return FALSE;
    }

  switch (c->state)
    {
    case ST_CONVERTING:
      {
	Seg *seg = g_ptr_array_index(c->segs, c->focus);
	int n = (int)seg->cands->len;
	if (ch == ' ' || ch == K_DOWN || ch == K_UP || ch == K_TAB)
	  {
	    /* The first press opens the list; every press moves in it. */
	    complete_focused(c);
	    n = (int)seg->cands->len;
	    c->show_list = TRUE;
	    int step = (ch == K_UP || (ch == ' ' && shift) || (ch == K_TAB && shift)) ? -1 : 1;
	    if (n > 0)
	      seg->index = (seg->index + step + n) % n;
	    refresh(c);
	    return TRUE;
	  }
	if (ch == K_RIGHT || ch == K_LEFT)
	  {
	    if (shift)
	      resize_focused(c, ch == K_RIGHT ? 1 : -1);
	    else
	      {
		int f = c->focus + (ch == K_RIGHT ? 1 : -1);
		if (f >= 0 && f < (int)c->segs->len)
		  c->focus = f;
		c->show_list = FALSE;
	      }
	    refresh(c);
	    return TRUE;
	  }
	if (ch == K_RETURN || ch == K_ENTER)
	  {
	    commit_conversion(c);
	    return TRUE;
	  }
	if (ch == K_ESCAPE)
	  {
	    if (c->show_list)
	      {
		c->show_list = FALSE;
		refresh(c);
	      }
	    else
	      back_to_reading(c);
	    return TRUE;
	  }
	if (ch == K_DELETE)
	  {
	    back_to_reading(c);
	    return TRUE;
	  }
	if (c->show_list && ch >= '1' && ch <= '9')
	  {
	    int i = (seg->index / MAX_SHOWN) * MAX_SHOWN + (int)(ch - '1');
	    if (i < n)
	      {
		seg->index = i;
		c->show_list = FALSE;
		if (c->focus + 1 < (int)c->segs->len)
		  c->focus++;
		refresh(c);
	      }
	    return TRUE;
	  }
	if (is_typing_char(t))
	  {
	    /* Typing on commits the conversion and starts the next reading. */
	    commit_conversion(c);
	    begin(c);
	    type_char(c, t);
	    refresh(c);
	    return TRUE;
	  }
	commit_all(c);
	return FALSE;
      }

    case ST_COMPOSING:
      if (is_typing_char(t))
	{
	  type_char(c, t);
	  refresh(c);
	  return TRUE;
	}
      if (ch == ' ')
	{
	  convert(c);
	  refresh(c);
	  return TRUE;
	}
      if (ch == K_RETURN || ch == K_ENTER)
	{
	  romaji_flush(c->romaji);
	  char *k = romaji_kana(c->romaji);
	  commit_string(c, k);
	  g_free(k);
	  return TRUE;
	}
      if (ch == K_DELETE)
	{
	  romaji_delete_backward(c->romaji);
	  if (romaji_is_empty(c->romaji))
	    cancel(c);
	  else
	    refresh(c);
	  return TRUE;
	}
      if (ch == K_ESCAPE)
	{
	  cancel(c);
	  return TRUE;
	}
      /* Arrows, Tab...: commit, then let the key act. */
      commit_all(c);
      return FALSE;

    case ST_IDLE:
      /* Space in Japanese mode: full width as set (Shift: the other). */
      if (ch == ' ')
	{
	  g_signal_emit_by_name(c, "commit", (settings.full_width_space != shift) ? "　" : " ");
	  return TRUE;
	}
      if (is_typing_char(t))
	{
	  begin(c);
	  type_char(c, t);
	  refresh(c);
	  return TRUE;
	}
      return FALSE;
    }
  return FALSE;
}

/* Command (Super) alone, pressed and let go: 英数 on the left, かな on
   the right, as on a Mac's JIS keyboard (setting CommandTap). */
static guint tap_keyval;
static guint32 tap_time;

static gboolean
nbim_filter_keypress(GtkIMContext *ctx, GdkEventKey *e)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  load_settings();
  if (!enabled_set)
    {
      enabled = settings.start_in_japanese;
      enabled_set = TRUE;
    }
  gboolean press = e->type == GDK_KEY_PRESS;
  guint mods = e->state & (GDK_CONTROL_MASK | GDK_MOD1_MASK | CMD_MASK);

  if (is_command_keyval(e->keyval))
    {
      if (press)
	{
	  if (tap_keyval != e->keyval)	/* not a repeat */
	    {
	      tap_keyval = e->keyval;
	      tap_time = e->time;
	    }
	}
      else if (tap_keyval == e->keyval && settings.command_tap
	       && e->time - tap_time < TAP_TIME)
	{
	  tap_keyval = 0;
	  handle_mode_keyval(c, (e->keyval == GDK_KEY_Super_L || e->keyval == GDK_KEY_Meta_L)
			     ? GDK_KEY_Hangul_Hanja : GDK_KEY_Hangul);
	}
      else
	tap_keyval = 0;
      return gtk_im_context_filter_keypress(c->slave, e);
    }
  if (press)
    tap_keyval = 0;			/* a chord */
  if (e->is_modifier)			/* Shift, Control...: no key of ours */
    return c->state == ST_IDLE ? gtk_im_context_filter_keypress(c->slave, e) : FALSE;

  if (is_mode_keyval(e->keyval) && mods == 0)
    {
      if (!press)
	return TRUE;
      if (e->keyval == GDK_KEY_Henkan && enabled && c->state != ST_IDLE)
	{
	  GdkEventKey sp = *e;		/* as Space: convert, or the next candidate */
	  sp.keyval = GDK_KEY_space;
	  sp.state = 0;
	  handle_key(c, &sp, ' ', ' ');
	  return TRUE;
	}
      if (e->keyval == GDK_KEY_Henkan)
	{
	  set_enabled(c, TRUE);
	  return TRUE;
	}
      handle_mode_keyval(c, e->keyval);
      return TRUE;		/* the application never sees these */
    }

  if (press)
    {
      gunichar ch, t;
      key_chars(e, &ch, &t);
      if (handle_key(c, e, ch, t))
	return TRUE;
    }
  else if (c->state != ST_IDLE)
    return TRUE;			/* the press was ours */
  return gtk_im_context_filter_keypress(c->slave, e);
}

/* ------------------------------------------------------------------ */

static void
nbim_get_preedit_string(GtkIMContext *ctx, gchar **str, PangoAttrList **attrs, gint *cursor)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  if (c->state == ST_IDLE)
    {
      gtk_im_context_get_preedit_string(c->slave, str, attrs, cursor);
      return;
    }
  if (str)
    *str = g_strdup(c->use_preedit && c->preedit ? c->preedit : "");
  if (attrs)
    *attrs = c->use_preedit && c->attrs ? pango_attr_list_copy(c->attrs) : pango_attr_list_new();
  if (cursor)
    *cursor = c->use_preedit ? c->caret : 0;
}

static void
nbim_set_client_window(GtkIMContext *ctx, GdkWindow *w)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  if (c->client_window)
    g_object_unref(c->client_window);
  c->client_window = w ? g_object_ref(w) : NULL;
  gtk_im_context_set_client_window(c->slave, w);
}

static void
nbim_focus_in(GtkIMContext *ctx)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  c->has_focus = TRUE;
  load_settings();
  if (!enabled_set)
    {
      enabled = settings.start_in_japanese;
      enabled_set = TRUE;
    }
  focused = c;
  open_control();
  report_state(TRUE);
  gtk_im_context_focus_in(c->slave);
}

static void
nbim_focus_out(GtkIMContext *ctx)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  c->has_focus = FALSE;
  commit_all(c);
  panel_hide();
  if (focused == c)
    {
      focused = NULL;
      report_state(FALSE);
    }
  gtk_im_context_focus_out(c->slave);
}

/* The application moved the caret or ended the composition (a click):
   what was typed goes in, as on a Mac. */
static void
nbim_reset(GtkIMContext *ctx)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  commit_all(c);
  gtk_im_context_reset(c->slave);
}

static void
nbim_set_cursor_location(GtkIMContext *ctx, GdkRectangle *r)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  c->cursor = *r;
  gtk_im_context_set_cursor_location(c->slave, r);
}

static void
nbim_set_use_preedit(GtkIMContext *ctx, gboolean use)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  c->use_preedit = use;
  gtk_im_context_set_use_preedit(c->slave, use);
}

/* The simple method's signals pass through. */
static void slave_commit(GtkIMContext *s, const char *str, NBIMContext *c)
{ g_signal_emit_by_name(c, "commit", str); }
static void slave_preedit_start(GtkIMContext *s, NBIMContext *c)
{ if (c->state == ST_IDLE) g_signal_emit_by_name(c, "preedit-start"); }
static void slave_preedit_changed(GtkIMContext *s, NBIMContext *c)
{ if (c->state == ST_IDLE) g_signal_emit_by_name(c, "preedit-changed"); }
static void slave_preedit_end(GtkIMContext *s, NBIMContext *c)
{ if (c->state == ST_IDLE) g_signal_emit_by_name(c, "preedit-end"); }
static gboolean slave_retrieve_surrounding(GtkIMContext *s, NBIMContext *c)
{
  gboolean r = FALSE;
  g_signal_emit_by_name(c, "retrieve-surrounding", &r);
  return r;
}
static gboolean slave_delete_surrounding(GtkIMContext *s, int off, int n, NBIMContext *c)
{
  gboolean r = FALSE;
  g_signal_emit_by_name(c, "delete-surrounding", off, n, &r);
  return r;
}

static void
nbim_context_init(NBIMContext *c)
{
  c->romaji = romaji_new();
  c->use_preedit = TRUE;
  c->state = ST_IDLE;
  c->preedit = g_strdup("");
  c->attrs = pango_attr_list_new();
  c->slave = gtk_im_context_simple_new();
  g_signal_connect(c->slave, "commit", G_CALLBACK(slave_commit), c);
  g_signal_connect(c->slave, "preedit-start", G_CALLBACK(slave_preedit_start), c);
  g_signal_connect(c->slave, "preedit-changed", G_CALLBACK(slave_preedit_changed), c);
  g_signal_connect(c->slave, "preedit-end", G_CALLBACK(slave_preedit_end), c);
  g_signal_connect(c->slave, "retrieve-surrounding", G_CALLBACK(slave_retrieve_surrounding), c);
  g_signal_connect(c->slave, "delete-surrounding", G_CALLBACK(slave_delete_surrounding), c);
}

static void
nbim_finalize(GObject *o)
{
  NBIMContext *c = NBIM_CONTEXT(o);
  if (focused == c)
    focused = NULL;
  reset_state(c);
  romaji_free(c->romaji);
  g_free(c->preedit);
  g_free(c->context);
  if (c->attrs)
    pango_attr_list_unref(c->attrs);
  if (c->client_window)
    g_object_unref(c->client_window);
  g_signal_handlers_disconnect_by_data(c->slave, c);
  g_object_unref(c->slave);
  G_OBJECT_CLASS(parent_class)->finalize(o);
}

static void
nbim_context_class_init(NBIMContextClass *k)
{
  GtkIMContextClass *ic = GTK_IM_CONTEXT_CLASS(k);
  parent_class = g_type_class_peek_parent(k);
  ic->filter_keypress = nbim_filter_keypress;
  ic->get_preedit_string = nbim_get_preedit_string;
  ic->set_client_window = nbim_set_client_window;
  ic->focus_in = nbim_focus_in;
  ic->focus_out = nbim_focus_out;
  ic->reset = nbim_reset;
  ic->set_cursor_location = nbim_set_cursor_location;
  ic->set_use_preedit = nbim_set_use_preedit;
  G_OBJECT_CLASS(k)->finalize = nbim_finalize;
}

/* ------------------------------------------------------------------ */
/* The module                                                           */

static const GtkIMContextInfo info = {
  "nbime", "NBInputMethod (日本語)", "", "", "ja"
};
static const GtkIMContextInfo *info_list[] = { &info };

G_MODULE_EXPORT void
im_module_init(GTypeModule *module)
{
  static const GTypeInfo ti = {
    sizeof(NBIMContextClass), NULL, NULL,
    (GClassInitFunc)nbim_context_class_init, NULL, NULL,
    sizeof(NBIMContext), 0, (GInstanceInitFunc)nbim_context_init, NULL
  };
  nbim_context_type = g_type_module_register_type(module, GTK_TYPE_IM_CONTEXT,
						  "NBIMContext", &ti, 0);
}

G_MODULE_EXPORT void
im_module_exit(void)
{
}

G_MODULE_EXPORT void
im_module_list(const GtkIMContextInfo ***contexts, int *n)
{
  *contexts = info_list;
  *n = G_N_ELEMENTS(info_list);
}

G_MODULE_EXPORT GtkIMContext *
im_module_create(const gchar *id)
{
  if (strcmp(id, "nbime") == 0)
    return g_object_new(nbim_context_type, NULL);
  return NULL;
}
