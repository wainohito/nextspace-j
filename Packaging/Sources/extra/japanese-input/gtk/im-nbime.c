/* im-nbime.c: NBInputMethod for GTK 3 applications (Firefox, ...).
 *
 * The conversion is core/nbcore.c, as in the Qt applications
 * (qt/nbime-qt.cpp), with the keys, engine servers, settings and learning
 * of the GNUstep applications (frontend/). Here: the preedit drawn by the
 * application (on-the-spot) and the candidates in a popup. Keys it leaves
 * alone go to GTK's own simple input method, as when no input method is
 * set.
 *
 * The context id is "nbime": GTK_IM_MODULE=nbime selects it, and GTK
 * picks it by itself for a Japanese locale.
 */
#include <gtk/gtk.h>
#include <gtk/gtkimmodule.h>
#include <string.h>
#include <glib-unix.h>
#include "nbcore.h"

#define MAX_SHOWN 9

/* ------------------------------------------------------------------ */
/* The candidate popup                                                  */

static GtkWidget *panel, *panel_preedit, *panel_badge, *panel_sep, *panel_list, *panel_page;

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
  if (panel != NULL && gtk_widget_get_visible(panel))
    gtk_widget_hide(panel);
}

/* The window (NBPanel): the preedit above the list when the client has
   no preedit of its own, Mozlumi's badge, the candidates or the
   suggestions. at: the caret, in root window coordinates. */
static void
panel_show(const NBPanel *p, GdkRectangle at)
{
  panel_build();
  gboolean has_pre = p->preedit != NULL && *p->preedit;
  if (has_pre)
    {
      char *m = g_markup_printf_escaped("<u>%s</u>", p->preedit);
      gtk_label_set_markup(GTK_LABEL(panel_preedit), m);
      g_free(m);
    }
  gtk_widget_set_visible(panel_preedit, has_pre);
  char *badge = nb_panel_badge_markup(p);
  if (badge)
    gtk_label_set_markup(GTK_LABEL(panel_badge), badge);
  gtk_widget_set_visible(panel_badge, badge != NULL);
  g_free(badge);
  GPtrArray *cands = p->cands;
  int selected = p->selected;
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
  NBCore *core;

  char *preedit;		/* what the application shows */
  PangoAttrList *attrs;
  int caret;			/* in characters */
  gboolean preedit_shown;
} NBIMContext;

typedef struct { GtkIMContextClass parent_class; } NBIMContextClass;

static GType nbim_context_type;
#define NBIM_CONTEXT(o) ((NBIMContext *)(o))
static GtkIMContextClass *parent_class;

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

/* -- what the conversion shows ------------------------------------- */

static void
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
}

static void
host_preedit(void *host, const char *text, const NBSpan *spans, int n, int caret)
{
  NBIMContext *c = host;
  gboolean had = c->preedit_shown;
  g_free(c->preedit);
  c->preedit = g_strdup(text);
  if (c->attrs)
    pango_attr_list_unref(c->attrs);
  c->attrs = pango_attr_list_new();
  for (int i = 0; i < n; i++)
    add_span(c->attrs, spans[i].start, spans[i].end, spans[i].focused);
  c->caret = caret;
  if (!nb_core_uses_preedit(c->core))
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

static void
host_commit(void *host, const char *text)
{
  g_signal_emit_by_name(host, "commit", text);
}

static void
host_panel_full(void *host, const NBPanel *p)
{
  if ((p->preedit == NULL || !*p->preedit) && p->cands == NULL && p->badge == NULL)
    panel_hide();
  else
    panel_show(p, caret_on_screen(host));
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
  char *text = NULL;
  int index = 0;
  if (!gtk_im_context_get_surrounding(GTK_IM_CONTEXT(host), &text, &index) || text == NULL)
    {
      g_free(text);
      return NULL;
    }
  char *before = g_strndup(text, index);
  g_free(text);
  return before;
}

static const NBCoreHost host_ops = {
  host_preedit, host_commit, host_panel, host_text_before_caret, host_panel_full
};

static gboolean
control_input(gint fd, GIOCondition cond, gpointer data)
{
  nb_core_control_input(fd);
  return G_SOURCE_CONTINUE;
}

/* ------------------------------------------------------------------ */

#define CMD_MASK (GDK_SUPER_MASK | GDK_META_MASK | GDK_MOD4_MASK)

static gboolean
nbim_filter_keypress(GtkIMContext *ctx, GdkEventKey *e)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  NBKey k = {
    e->keyval,
    ((e->state & GDK_SHIFT_MASK) ? NB_SHIFT : 0) | ((e->state & GDK_CONTROL_MASK) ? NB_CONTROL : 0)
    | ((e->state & GDK_MOD1_MASK) ? NB_ALT : 0) | ((e->state & CMD_MASK) ? NB_COMMAND : 0),
    e->time, e->type == GDK_KEY_PRESS, e->is_modifier
  };
  switch (nb_core_key(c->core, &k))
    {
    case NB_KEY_USED: return TRUE;
    case NB_KEY_APP: return FALSE;
    default: return gtk_im_context_filter_keypress(c->slave, e);
    }
}

static void
nbim_get_preedit_string(GtkIMContext *ctx, gchar **str, PangoAttrList **attrs, gint *cursor)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  if (nb_core_idle(c->core))
    {
      gtk_im_context_get_preedit_string(c->slave, str, attrs, cursor);
      return;
    }
  gboolean use = nb_core_uses_preedit(c->core);
  if (str)
    *str = g_strdup(use && c->preedit ? c->preedit : "");
  if (attrs)
    *attrs = use && c->attrs ? pango_attr_list_copy(c->attrs) : pango_attr_list_new();
  if (cursor)
    *cursor = use ? c->caret : 0;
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
  nb_core_set_app_name(g_get_application_name());
  int fd = nb_core_open_control("gtk");
  if (fd >= 0)
    g_unix_fd_add(fd, G_IO_IN, control_input, NULL);
  nb_core_focus_in(c->core);
  gtk_im_context_focus_in(c->slave);
}

static void
nbim_focus_out(GtkIMContext *ctx)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  nb_core_focus_out(c->core);
  gtk_im_context_focus_out(c->slave);
}

/* The application moved the caret or ended the composition (a click):
   what was typed goes in, as on a Mac. */
static void
nbim_reset(GtkIMContext *ctx)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  nb_core_commit_all(c->core);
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
  nb_core_set_use_preedit(c->core, use);
  gtk_im_context_set_use_preedit(c->slave, use);
}

/* The simple method's signals pass through. */
static void slave_commit(GtkIMContext *s, const char *str, NBIMContext *c)
{ g_signal_emit_by_name(c, "commit", str); }
static void slave_preedit_start(GtkIMContext *s, NBIMContext *c)
{ if (nb_core_idle(c->core)) g_signal_emit_by_name(c, "preedit-start"); }
static void slave_preedit_changed(GtkIMContext *s, NBIMContext *c)
{ if (nb_core_idle(c->core)) g_signal_emit_by_name(c, "preedit-changed"); }
static void slave_preedit_end(GtkIMContext *s, NBIMContext *c)
{ if (nb_core_idle(c->core)) g_signal_emit_by_name(c, "preedit-end"); }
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
  c->core = nb_core_new(&host_ops, c);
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
  nb_core_free(c->core);
  g_free(c->preedit);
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

