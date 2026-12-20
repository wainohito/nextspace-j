/* im-nbime4.c: NBInputMethod for GTK 4 applications.
 *
 * gtk/im-nbime.c for GTK 4: the conversion is core/nbcore.c, as in the
 * GTK 3 and Qt applications. The preedit is drawn by the application
 * (on-the-spot); keys it leaves alone go to GTK's simple input method.
 *
 * GTK 4 has no window an input method can place on the screen, so the
 * candidates are an X11 window of their own (override-redirect), drawn
 * with cairo and Pango into its background: X11 only, as NEXTSPACE.
 *
 * A GIO module (extension point "gtk-im-module", name "nbime"):
 * GTK_IM_MODULE=nbime selects it.
 */
#include <gtk/gtk.h>
#include <gdk/x11/gdkx.h>
#include <glib-unix.h>
#include <cairo-xlib.h>
#include <pango/pangocairo.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#include <string.h>
#include "nbcore.h"

/* gtk/gtkimmodule.h, not in gtk.h */
#ifndef GTK_IM_MODULE_EXTENSION_POINT_NAME
#define GTK_IM_MODULE_EXTENSION_POINT_NAME "gtk-im-module"
#endif
/* GTK 4.18 calls its X11 backend deprecated; NEXTSPACE runs on X11 */
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"

#define MAX_SHOWN 9
#define PAD 4
#define ROW_PAD 2

/* ------------------------------------------------------------------ */
/* The candidate window                                                 */

typedef struct {
  Display *dpy;
  Window win;
  Pixmap pixmap;
  int width, height;
  gboolean shown;
  void *owner;
} Panel;

static Panel panel;

static void
panel_hide(void)
{
  panel.owner = NULL;
  if (panel.dpy != NULL && panel.shown)
    {
      XUnmapWindow(panel.dpy, panel.win);
      XFlush(panel.dpy);
      panel.shown = FALSE;
    }
}

static gboolean
panel_open(GdkDisplay *display)
{
  if (!GDK_IS_X11_DISPLAY(display))
    return FALSE;
  Display *dpy = gdk_x11_display_get_xdisplay(display);
  if (panel.dpy == dpy)
    return TRUE;
  panel.dpy = dpy;
  int scr = DefaultScreen(dpy);
  XSetWindowAttributes a;
  a.override_redirect = True;
  a.save_under = True;
  a.border_pixel = BlackPixel(dpy, scr);
  panel.win = XCreateWindow(dpy, RootWindow(dpy, scr), 0, 0, 1, 1, 0, CopyFromParent,
			    InputOutput, CopyFromParent,
			    CWOverrideRedirect | CWSaveUnder | CWBorderPixel, &a);
  XClassHint ch = { "nbime-candidates", "NBInputMethod" };
  XSetClassHint(dpy, panel.win, &ch);
  Atom type = XInternAtom(dpy, "_NET_WM_WINDOW_TYPE", False);
  Atom combo = XInternAtom(dpy, "_NET_WM_WINDOW_TYPE_COMBO", False);
  XChangeProperty(dpy, panel.win, type, XA_ATOM, 32, PropModeReplace, (unsigned char *)&combo, 1);
  return TRUE;
}

/* The font of the desktop (gtk-font-name), at 11 pt as in GTK 3. */
static PangoFontDescription *
panel_font(GdkDisplay *display)
{
  GtkSettings *s = gtk_settings_get_for_display(display);
  char *name = NULL;
  g_object_get(s, "gtk-font-name", &name, NULL);
  PangoFontDescription *fd = pango_font_description_from_string(name ? name : "Sans");
  g_free(name);
  pango_font_description_set_size(fd, 11 * PANGO_SCALE);
  return fd;
}

static double
panel_dpi(GdkDisplay *display)
{
  GtkSettings *s = gtk_settings_get_for_display(display);
  int dpi = 0;
  g_object_get(s, "gtk-xft-dpi", &dpi, NULL);
  return dpi > 0 ? dpi / 1024.0 : 96.0;
}

/* The reading: its parts underlined, the one being converted in the
   selection's colours. */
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

/* markup: the reading, when the application shows none (may be NULL);
   cands may be NULL. at: the caret on the screen. scale: GDK's
   (GDK_SCALE), by which the X pixels are larger than the application's. */
static void
panel_show(GdkDisplay *display, void *owner, const char *markup, const NBPanel *p,
	   GdkRectangle at, int scale)
{
  GPtrArray *cands = p->cands;
  int selected = p->selected;
  if (!panel_open(display))
    return;
  panel.owner = owner;
  Display *dpy = panel.dpy;
  int scr = DefaultScreen(dpy);

  /* the lines, measured */
  cairo_surface_t *probe = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
  cairo_t *pcr = cairo_create(probe);
  PangoContext *pc = pango_cairo_create_context(pcr);
  double res = panel_dpi(display) * MAX(scale, 1), k = res / 96.0;
  int pad = PAD * k + 0.5, row_pad = ROW_PAD * k + 0.5, indent = 6 * k + 0.5, sep = 3 * k + 0.5;
  pango_cairo_context_set_resolution(pc, res);
  PangoFontDescription *fd = panel_font(display);
  pango_context_set_font_description(pc, fd);
  pango_font_description_free(fd);

  GPtrArray *lines = g_ptr_array_new_with_free_func(g_object_unref);
  int n = cands ? (int)cands->len : 0;
  int first = selected < 0 ? 0 : (selected / MAX_SHOWN) * MAX_SHOWN;
  int shown = MIN(MAX_SHOWN, n - first);
  PangoLayout *pre = NULL, *page = NULL, *badge = NULL;
  if (markup != NULL && *markup)
    {
      pre = pango_layout_new(pc);
      pango_layout_set_markup(pre, markup, -1);
    }
  char *bm = nb_panel_badge_markup(p);
  if (bm)
    {
      badge = pango_layout_new(pc);
      pango_layout_set_markup(badge, bm, -1);
      g_free(bm);
    }
  for (int i = 0; i < shown; i++)
    {
      char *t = nb_panel_row_markup(p, first + i);
      PangoLayout *l = pango_layout_new(pc);
      pango_layout_set_markup(l, t, -1);
      g_free(t);
      g_ptr_array_add(lines, l);
    }
  if (nb_panel_footer(p))
    {
      page = pango_layout_new(pc);
      pango_layout_set_text(page, nb_panel_footer(p), -1);
    }
  else if (n > MAX_SHOWN)
    {
      char *t = g_strdup_printf("%d / %d", selected + 1, n);
      page = pango_layout_new(pc);
      pango_layout_set_text(page, t, -1);
      g_free(t);
    }
  int w = 0, h = pad, lw, lh, row_h = 0;
  if (pre)
    {
      pango_layout_get_pixel_size(pre, &lw, &lh);
      w = MAX(w, lw);
      h += lh + row_pad * 2 + (shown > 0 && !badge ? sep : 0);
    }
  if (badge)
    {
      pango_layout_get_pixel_size(badge, &lw, &lh);
      w = MAX(w, lw);
      h += lh + row_pad * 2 + (shown > 0 ? sep : 0);
    }
  for (guint i = 0; i < lines->len; i++)
    {
      pango_layout_get_pixel_size(g_ptr_array_index(lines, i), &lw, &lh);
      w = MAX(w, lw);
      row_h = MAX(row_h, lh + row_pad * 2);
    }
  h += row_h * shown;
  if (page)
    {
      pango_layout_get_pixel_size(page, &lw, &lh);
      w = MAX(w, lw);
      h += lh + row_pad * 2;
    }
  w += 2 * (pad + indent);
  h += pad;

  /* drawn into a pixmap, the window's background: the X server
     repaints it */
  Pixmap pm = XCreatePixmap(dpy, panel.win, w, h, DefaultDepth(dpy, scr));
  cairo_surface_t *xs = cairo_xlib_surface_create(dpy, pm, DefaultVisual(dpy, scr), w, h);
  cairo_t *cr = cairo_create(xs);
  cairo_set_source_rgb(cr, 1, 1, 1);
  cairo_paint(cr);
  cairo_set_source_rgb(cr, 0.55, 0.55, 0.55);
  cairo_set_line_width(cr, MAX(1, (int)k));
  cairo_rectangle(cr, 0.5, 0.5, w - 1, h - 1);
  cairo_stroke(cr);
  double y = pad;
  if (pre)
    {
      pango_layout_get_pixel_size(pre, &lw, &lh);
      cairo_set_source_rgb(cr, 0, 0, 0);
      cairo_move_to(cr, pad + indent, y + row_pad);
      pango_cairo_update_layout(cr, pre);
      pango_cairo_show_layout(cr, pre);
      y += lh + row_pad * 2;
      if (shown > 0 && !badge)
	{
	  cairo_set_source_rgb(cr, 0.8, 0.8, 0.8);
	  cairo_move_to(cr, pad, y + sep / 2.0);
	  cairo_line_to(cr, w - pad, y + sep / 2.0);
	  cairo_stroke(cr);
	  y += sep;
	}
    }
  if (badge)
    {
      pango_layout_get_pixel_size(badge, &lw, &lh);
      cairo_set_source_rgb(cr, 0, 0, 0);
      cairo_move_to(cr, pad + indent, y + row_pad);
      pango_cairo_update_layout(cr, badge);
      pango_cairo_show_layout(cr, badge);
      y += lh + row_pad * 2;
      if (shown > 0)
	{
	  cairo_set_source_rgb(cr, 0.8, 0.8, 0.8);
	  cairo_move_to(cr, pad, y + sep / 2.0);
	  cairo_line_to(cr, w - pad, y + sep / 2.0);
	  cairo_stroke(cr);
	  y += sep;
	}
    }
  for (int i = 0; i < shown; i++)
    {
      PangoLayout *l = g_ptr_array_index(lines, i);
      if (first + i == selected)
	{
	  cairo_set_source_rgb(cr, 0x30 / 255.0, 0x60 / 255.0, 0xd0 / 255.0);
	  cairo_rectangle(cr, 1, y, w - 2, row_h);
	  cairo_fill(cr);
	  cairo_set_source_rgb(cr, 1, 1, 1);
	}
      else
	cairo_set_source_rgb(cr, 0, 0, 0);
      cairo_move_to(cr, pad + indent, y + row_pad);
      pango_cairo_update_layout(cr, l);
      pango_cairo_show_layout(cr, l);
      y += row_h;
    }
  if (page)
    {
      cairo_set_source_rgb(cr, 0.5, 0.5, 0.5);
      cairo_move_to(cr, pad + indent, y + row_pad);
      pango_cairo_update_layout(cr, page);
      pango_cairo_show_layout(cr, page);
    }
  cairo_destroy(cr);
  cairo_surface_flush(xs);
  cairo_surface_destroy(xs);
  if (pre)
    g_object_unref(pre);
  if (badge)
    g_object_unref(badge);
  if (page)
    g_object_unref(page);
  g_ptr_array_unref(lines);
  g_object_unref(pc);
  cairo_destroy(pcr);
  cairo_surface_destroy(probe);

  /* its top at the caret's bottom, kept on the screen */
  int sw = DisplayWidth(dpy, scr), sh = DisplayHeight(dpy, scr);
  int x = at.x, py = at.y + at.height + 2;
  if (py + h > sh)
    py = at.y - h - 2;
  if (py + h > sh)
    py = sh - h;
  if (py < 0)
    py = 0;
  if (x + w > sw)
    x = sw - w;
  if (x < 0)
    x = 0;
  XSetWindowBackgroundPixmap(dpy, panel.win, pm);
  if (panel.pixmap)
    XFreePixmap(dpy, panel.pixmap);
  panel.pixmap = pm;
  XMoveResizeWindow(dpy, panel.win, x, py, w, h);
  XMapRaised(dpy, panel.win);
  XClearWindow(dpy, panel.win);
  XFlush(dpy);
  panel.width = w;
  panel.height = h;
  panel.shown = TRUE;
}

/* ------------------------------------------------------------------ */
/* The context                                                          */

#define NBIM_TYPE_CONTEXT (nbim_context_get_type())
G_DECLARE_FINAL_TYPE(NBIMContext, nbim_context, NBIM, CONTEXT, GtkIMContext)

struct _NBIMContext {
  GtkIMContext parent;
  GtkIMContext *slave;		/* GTK's simple method, for keys we leave */
  GtkWidget *client;		/* weak */
  GdkRectangle cursor;		/* in the client's coordinates */
  NBCore *core;

  char *preedit;		/* what the application shows */
  PangoAttrList *attrs;
  GArray *spans;		/* NBSpan, for the window */
  int caret;			/* in characters */
  gboolean preedit_shown;
};

G_DEFINE_DYNAMIC_TYPE(NBIMContext, nbim_context, GTK_TYPE_IM_CONTEXT)

static int
client_scale(NBIMContext *c)
{
  GtkNative *native = c->client ? gtk_widget_get_native(c->client) : NULL;
  GdkSurface *surface = native ? gtk_native_get_surface(native) : NULL;
  return surface ? gdk_surface_get_scale_factor(surface) : 1;
}

/* The caret on the screen (root window coordinates). */
static GdkRectangle
caret_on_screen(NBIMContext *c)
{
  GdkRectangle r = c->cursor;
  if (r.height <= 0)
    r.height = 16;
  if (c->client == NULL)
    return r;
  GtkNative *native = gtk_widget_get_native(c->client);
  if (native == NULL)
    return r;
  graphene_point_t p = GRAPHENE_POINT_INIT(r.x, r.y), q;
  if (!gtk_widget_compute_point(c->client, GTK_WIDGET(native), &p, &q))
    return r;
  double sx = 0, sy = 0;
  gtk_native_get_surface_transform(native, &sx, &sy);
  GdkSurface *surface = gtk_native_get_surface(native);
  if (surface == NULL || !GDK_IS_X11_SURFACE(surface))
    return r;
  /* GDK's pixels may be scaled */
  int scale = gdk_surface_get_scale_factor(surface);
  Display *dpy = gdk_x11_display_get_xdisplay(gdk_surface_get_display(surface));
  Window child;
  int rx = 0, ry = 0;
  XTranslateCoordinates(dpy, gdk_x11_surface_get_xid(surface), DefaultRootWindow(dpy),
			(int)((q.x + sx) * scale), (int)((q.y + sy) * scale), &rx, &ry, &child);
  r.x = rx;
  r.y = ry;
  r.width *= scale;
  r.height *= scale;
  return r;
}

static void
add_attrs(PangoAttrList *l, guint start, guint end, gboolean focused)
{
  PangoAttribute *a = pango_attr_underline_new(focused ? PANGO_UNDERLINE_DOUBLE
					       : PANGO_UNDERLINE_SINGLE);
  a->start_index = start;
  a->end_index = end;
  pango_attr_list_insert(l, a);
  if (focused)
    {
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
    add_attrs(c->attrs, spans[i].start, spans[i].end, spans[i].focused);
  g_array_set_size(c->spans, 0);
  g_array_append_vals(c->spans, spans, n);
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
  NBIMContext *c = host;
  const char *preedit = p->preedit;
  if ((preedit == NULL || !*preedit) && p->cands == NULL && p->badge == NULL)
    {
      if (panel.owner == c || panel.owner == NULL)
	panel_hide();
      return;
    }
  if (c->client == NULL)
    return;
  char *markup = NULL;
  if (preedit != NULL && *preedit)
    markup = preedit_markup(preedit, (NBSpan *)c->spans->data, c->spans->len);
  panel_show(gtk_widget_get_display(c->client), c, markup, p, caret_on_screen(c),
	     client_scale(c));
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
  char *text = NULL;
  int cursor = 0, anchor = 0;
  if (!gtk_im_context_get_surrounding_with_selection(GTK_IM_CONTEXT(host), &text, &cursor, &anchor)
      || text == NULL)
    {
      g_free(text);
      return NULL;
    }
  char *before = g_strndup(text, MIN(cursor, anchor));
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

static gboolean
nbim_filter_keypress(GtkIMContext *ctx, GdkEvent *e)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  GdkEventType t = gdk_event_get_event_type(e);
  if (t != GDK_KEY_PRESS && t != GDK_KEY_RELEASE)
    return FALSE;
  GdkModifierType m = gdk_event_get_modifier_state(e);
  NBKey k = {
    gdk_key_event_get_keyval(e),
    ((m & GDK_SHIFT_MASK) ? NB_SHIFT : 0) | ((m & GDK_CONTROL_MASK) ? NB_CONTROL : 0)
    | ((m & GDK_ALT_MASK) ? NB_ALT : 0) | ((m & (GDK_SUPER_MASK | GDK_META_MASK)) ? NB_COMMAND : 0),
    gdk_event_get_time(e), t == GDK_KEY_PRESS, gdk_key_event_is_modifier(e)
  };
  switch (nb_core_key(c->core, &k))
    {
    case NB_KEY_USED: return TRUE;
    case NB_KEY_APP: return FALSE;
    default: return gtk_im_context_filter_keypress(c->slave, e);
    }
}

static void
nbim_get_preedit_string(GtkIMContext *ctx, char **str, PangoAttrList **attrs, int *cursor)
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
nbim_set_client_widget(GtkIMContext *ctx, GtkWidget *w)
{
  NBIMContext *c = NBIM_CONTEXT(ctx);
  if (c->client)
    g_object_remove_weak_pointer(G_OBJECT(c->client), (gpointer *)&c->client);
  c->client = w;
  if (w)
    g_object_add_weak_pointer(G_OBJECT(w), (gpointer *)&c->client);
  gtk_im_context_set_client_widget(c->slave, w);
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
  c->spans = g_array_new(FALSE, FALSE, sizeof(NBSpan));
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
  if (panel.owner == c)
    panel_hide();
  nb_core_free(c->core);
  g_free(c->preedit);
  if (c->attrs)
    pango_attr_list_unref(c->attrs);
  g_array_unref(c->spans);
  if (c->client)
    g_object_remove_weak_pointer(G_OBJECT(c->client), (gpointer *)&c->client);
  g_signal_handlers_disconnect_by_data(c->slave, c);
  g_object_unref(c->slave);
  G_OBJECT_CLASS(nbim_context_parent_class)->finalize(o);
}

static void
nbim_context_class_init(NBIMContextClass *k)
{
  GtkIMContextClass *ic = GTK_IM_CONTEXT_CLASS(k);
  ic->filter_keypress = nbim_filter_keypress;
  ic->get_preedit_string = nbim_get_preedit_string;
  ic->set_client_widget = nbim_set_client_widget;
  ic->focus_in = nbim_focus_in;
  ic->focus_out = nbim_focus_out;
  ic->reset = nbim_reset;
  ic->set_cursor_location = nbim_set_cursor_location;
  ic->set_use_preedit = nbim_set_use_preedit;
  G_OBJECT_CLASS(k)->finalize = nbim_finalize;
}

static void
nbim_context_class_finalize(NBIMContextClass *k)
{
}

/* ------------------------------------------------------------------ */
/* The module (libim-nbime.so: GIO looks for g_io_im_nbime_load)        */

G_MODULE_EXPORT void
g_io_im_nbime_load(GIOModule *module)
{
  g_type_module_use(G_TYPE_MODULE(module));
  nbim_context_register_type(G_TYPE_MODULE(module));
  g_io_extension_point_implement(GTK_IM_MODULE_EXTENSION_POINT_NAME,
				 NBIM_TYPE_CONTEXT, "nbime", 10);
}

G_MODULE_EXPORT void
g_io_im_nbime_unload(GIOModule *module)
{
}

G_MODULE_EXPORT char **
g_io_im_nbime_query(void)
{
  char *eps[] = { GTK_IM_MODULE_EXTENSION_POINT_NAME, NULL };
  return g_strdupv(eps);
}
