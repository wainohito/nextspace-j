/* The volume in the tray, and the switching of the sound output.
 *
 * Icon: a speaker above a gauge (blue: the volume, gray: muted).  A click
 * opens a panel with the volume, mute and the outputs; the wheel changes the
 * volume, the middle button mutes; the menu has mute and Sound Preferences.
 *
 * Switching (was "nextspace-sound-output watch"): a USB or Bluetooth output
 * is used when it is connected (unless switched off for it in Preferences >
 * Sound > Advanced: ~/Library/Preferences/.NextSpace/SoundOutput.json
 * {"no_auto": [KEY, ...]}), and the previous output again when it goes.
 * Only the streams of applications (protocol-native) are moved, never those
 * of PulseAudio's own modules (an equalizer feeds its master with one).
 *
 * PulseAudio (or PipeWire's pulse server) through libpulse: its events, no
 * pactl processes. */
#include <json-glib/json-glib.h>
#include <pulse/glib-mainloop.h>
#include <pulse/pulseaudio.h>
#include <string.h>

#include "tray.h"

G_GNUC_BEGIN_IGNORE_DEPRECATIONS  /* GtkStatusIcon: what wmsystemtray shows */

typedef struct {
  guint32 index;
  char *name, *desc, *bus, *bt_addr, *master, *active_port;
  GPtrArray *ports, *port_descs;  /* the available ones */
  pa_cvolume volume;
  int mute;
} Sink;

typedef struct {
  char *name, *port, *title;
  gboolean on;
} Entry;

static struct {
  GtkStatusIcon *icon;
  int size;
  pa_glib_mainloop *ml;
  pa_context *ctx;
  gboolean ready;
  guint pending;      /* an update soon */
  GPtrArray *sinks;   /* of Sink: the last list */
  GPtrArray *reading; /* the list being read */
  char *dflt, *dflt_reading;
  Sink *sink;         /* the default output (in sinks) */
  GPtrArray *entries; /* of Entry: the outputs of the panel */
  /* shown */
  int vol, mute;
  char *tip;
  /* panel */
  GtkWidget *panel, *scale, *mutebox, *outputs;
  gulong scale_id, mute_id;
  char *outputs_key;
  /* switching */
  GHashTable *seen;   /* sink indexes already there or handled */
  char *switched_name, *switched_key, *previous;
} snd = {.size = 24, .vol = -1};

static const double BLUE[] = {0.10, 0.40, 0.85}, RED[] = {0.86, 0.16, 0.14},
                    GRAY[] = {0.55, 0.55, 0.55}, DARK[] = {0.12, 0.12, 0.12};

static void update_now(void);
static void fill_panel(void);
static void read_all(void);

/* --- sinks */

static void sink_free(gpointer p)
{
  Sink *s = p;
  g_free(s->name), g_free(s->desc), g_free(s->bus), g_free(s->bt_addr);
  g_free(s->master), g_free(s->active_port);
  g_ptr_array_unref(s->ports), g_ptr_array_unref(s->port_descs);
  g_free(s);
}

static void entry_free(gpointer p)
{
  Entry *e = p;
  g_free(e->name), g_free(e->port), g_free(e->title);
  g_free(e);
}

static int volume_percent(const Sink *s)
{
  return s ? (int)((pa_cvolume_max(&s->volume) * 100.0 + PA_VOLUME_NORM / 2) / PA_VOLUME_NORM) : 0;
}

/* "bluetooth:ADDRESS" or the name: the key of SoundOutput.json */
static char *key_of(const Sink *s)
{
  if (s->bus && strcmp(s->bus, "bluetooth") == 0 && s->bt_addr)
    return g_strdup_printf("bluetooth:%s", s->bt_addr);
  return g_strdup(s->name);
}

static gboolean hotplug(const Sink *s)
{
  return s->bus && (strcmp(s->bus, "usb") == 0 || strcmp(s->bus, "bluetooth") == 0);
}

/* Switching to it when it is connected: not in "no_auto" */
static gboolean auto_on(const Sink *s)
{
  if (!hotplug(s))
    return FALSE;
  char *path = g_build_filename(g_get_home_dir(), "Library/Preferences/.NextSpace/SoundOutput.json", NULL);
  char *key = key_of(s);
  gboolean on = TRUE;
  JsonParser *p = json_parser_new();
  if (json_parser_load_from_file(p, path, NULL)) {
    JsonNode *root = json_parser_get_root(p);
    if (root && JSON_NODE_HOLDS_OBJECT(root)) {
      JsonObject *o = json_node_get_object(root);
      JsonArray *a = json_object_has_member(o, "no_auto") ? json_object_get_array_member(o, "no_auto") : NULL;
      for (guint i = 0; a && i < json_array_get_length(a); i++) {
        const char *k = json_array_get_string_element(a, i);
        if (k && strcmp(k, key) == 0)
          on = FALSE;
      }
    }
  }
  g_object_unref(p);
  g_free(key);
  g_free(path);
  return on;
}

static Sink *find_sink(const char *name)
{
  for (guint i = 0; snd.sinks && name && i < snd.sinks->len; i++) {
    Sink *s = g_ptr_array_index(snd.sinks, i);
    if (strcmp(s->name, name) == 0)
      return s;
  }
  return NULL;
}

static Sink *find_index(guint32 idx)
{
  for (guint i = 0; snd.sinks && i < snd.sinks->len; i++) {
    Sink *s = g_ptr_array_index(snd.sinks, i);
    if (s->index == idx)
      return s;
  }
  return NULL;
}

/* --- using an output: port, default, the applications' streams */

static void move_input(pa_context *c, const pa_sink_input_info *i, int eol, void *name)
{
  if (eol) {
    g_free(name);
    return;
  }
  if (i->driver && strcmp(i->driver, "protocol-native.c") == 0)
    pa_operation_unref(pa_context_move_sink_input_by_name(c, i->index, name, NULL, NULL));
}

static void use_output(const char *name, const char *port)
{
  if (!snd.ready)
    return;
  if (port && *port)
    pa_operation_unref(pa_context_set_sink_port_by_name(snd.ctx, name, port, NULL, NULL));
  pa_operation_unref(pa_context_set_default_sink(snd.ctx, name, NULL, NULL));
  pa_operation_unref(pa_context_get_sink_input_info_list(snd.ctx, move_input, g_strdup(name)));
}

static void set_volume(int pct)
{
  if (!snd.ready || snd.sink == NULL)
    return;
  pct = CLAMP(pct, 0, 100);
  pa_cvolume cv = snd.sink->volume;
  pa_cvolume_set(&cv, cv.channels, (pa_volume_t)((double)PA_VOLUME_NORM * pct / 100.0 + 0.5));
  pa_operation_unref(pa_context_set_sink_volume_by_name(snd.ctx, snd.sink->name, &cv, NULL, NULL));
}

static void set_mute(gboolean on)
{
  if (snd.ready && snd.sink)
    pa_operation_unref(pa_context_set_sink_mute_by_name(snd.ctx, snd.sink->name, on, NULL, NULL));
}

/* --- switching: a USB or Bluetooth output connected, or gone */

static gboolean switch_new(gpointer p)
{
  guint32 idx = GPOINTER_TO_UINT(p);
  Sink *s = find_index(idx);  /* read again 0.5 s after it came */
  if (s == NULL || g_hash_table_contains(snd.seen, p))
    return G_SOURCE_REMOVE;
  g_hash_table_add(snd.seen, p);
  if (!auto_on(s) || (snd.dflt && strcmp(snd.dflt, s->name) == 0))
    return G_SOURCE_REMOVE;
  char *key = key_of(s);
  /* a Bluetooth device changing its profile: keep the first previous */
  if (!(snd.switched_key && strcmp(snd.switched_key, key) == 0)) {
    g_free(snd.previous);
    snd.previous = g_strdup(snd.dflt);
  }
  g_message("connected: %s -> use it (previous: %s)", s->name, snd.previous ? snd.previous : "-");
  g_free(snd.switched_name), g_free(snd.switched_key);
  snd.switched_name = g_strdup(s->name), snd.switched_key = key;
  use_output(s->name, NULL);
  return G_SOURCE_REMOVE;
}

static gboolean switch_back(gpointer unused)
{
  /* 1.5 s later: the same device back with another profile? */
  for (guint i = 0; snd.sinks && i < snd.sinks->len; i++) {
    char *k = key_of(g_ptr_array_index(snd.sinks, i));
    gboolean same = snd.switched_key && strcmp(k, snd.switched_key) == 0;
    g_free(k);
    if (same)
      return G_SOURCE_REMOVE;
  }
  char *prev = snd.previous;
  snd.previous = NULL;
  g_clear_pointer(&snd.switched_name, g_free);
  g_clear_pointer(&snd.switched_key, g_free);
  if (prev && find_sink(prev)) {
    g_message("disconnected -> back to %s", prev);
    use_output(prev, NULL);
  }
  g_free(prev);
  return G_SOURCE_REMOVE;
}

static void sink_event(pa_subscription_event_type_t t, guint32 idx)
{
  if ((t & PA_SUBSCRIPTION_EVENT_TYPE_MASK) == PA_SUBSCRIPTION_EVENT_NEW) {
    g_timeout_add(500, switch_new, GUINT_TO_POINTER(idx));
  } else if ((t & PA_SUBSCRIPTION_EVENT_TYPE_MASK) == PA_SUBSCRIPTION_EVENT_REMOVE) {
    Sink *gone = find_index(idx);
    if (gone && snd.switched_name && strcmp(gone->name, snd.switched_name) == 0)
      g_timeout_add(1500, switch_back, NULL);
  }
}

/* --- reading the state */

static void got_sink(pa_context *c, const pa_sink_info *i, int eol, void *u)
{
  if (eol < 0)
    return;
  if (eol) {
    /* the whole list: it replaces the last one */
    if (snd.sinks)
      g_ptr_array_unref(snd.sinks);
    snd.sinks = snd.reading;
    snd.reading = NULL;
    g_free(snd.dflt);
    snd.dflt = snd.dflt_reading;
    snd.dflt_reading = NULL;
    if (snd.seen == NULL) {  /* the outputs already there at the start */
      snd.seen = g_hash_table_new(NULL, NULL);
      for (guint k = 0; k < snd.sinks->len; k++)
        g_hash_table_add(snd.seen, GUINT_TO_POINTER(((Sink *)g_ptr_array_index(snd.sinks, k))->index));
    }
    update_now();
    return;
  }
  Sink *s = g_new0(Sink, 1);
  s->index = i->index;
  s->name = g_strdup(i->name);
  s->desc = g_strdup(i->description ? i->description : i->name);
  g_strdelimit(s->desc, "_", ' ');
  s->bus = g_strdup(pa_proplist_gets(i->proplist, "device.bus"));
  s->bt_addr = g_strdup(pa_proplist_gets(i->proplist, "device.string"));
  s->master = g_strdup(pa_proplist_gets(i->proplist, "device.master_device"));
  s->active_port = g_strdup(i->active_port ? i->active_port->name : NULL);
  s->ports = g_ptr_array_new_with_free_func(g_free);
  s->port_descs = g_ptr_array_new_with_free_func(g_free);
  for (guint32 k = 0; k < i->n_ports; k++) {
    if (i->ports[k]->available == PA_PORT_AVAILABLE_NO)
      continue;
    g_ptr_array_add(s->ports, g_strdup(i->ports[k]->name));
    g_ptr_array_add(s->port_descs, g_strdup(i->ports[k]->description ? i->ports[k]->description : i->ports[k]->name));
  }
  s->volume = i->volume;
  s->mute = i->mute;
  g_ptr_array_add(snd.reading, s);
}

static void got_server(pa_context *c, const pa_server_info *i, void *u)
{
  g_free(snd.dflt_reading);
  snd.dflt_reading = g_strdup(i ? i->default_sink_name : NULL);
  if (snd.reading)
    g_ptr_array_unref(snd.reading);
  snd.reading = g_ptr_array_new_with_free_func(sink_free);
  pa_operation_unref(pa_context_get_sink_info_list(c, got_sink, NULL));
}

static void read_all(void)
{
  if (snd.ready)
    pa_operation_unref(pa_context_get_server_info(snd.ctx, got_server, NULL));
}

static gboolean read_later(gpointer u)
{
  snd.pending = 0;
  read_all();
  return G_SOURCE_REMOVE;
}

static void on_event(pa_context *c, pa_subscription_event_type_t t, guint32 idx, void *u)
{
  pa_subscription_event_type_t fac = t & PA_SUBSCRIPTION_EVENT_FACILITY_MASK;
  if (fac == PA_SUBSCRIPTION_EVENT_SINK)
    sink_event(t, idx);
  if (!snd.pending)
    snd.pending = g_timeout_add(120, read_later, NULL);
}

static gboolean connect_pulse(gpointer u);

static void on_state(pa_context *c, void *u)
{
  switch (pa_context_get_state(c)) {
  case PA_CONTEXT_READY:
    snd.ready = TRUE;
    pa_context_set_subscribe_callback(c, on_event, NULL);
    pa_operation_unref(pa_context_subscribe(
        c, PA_SUBSCRIPTION_MASK_SINK | PA_SUBSCRIPTION_MASK_SERVER | PA_SUBSCRIPTION_MASK_CARD, NULL, NULL));
    read_all();
    break;
  case PA_CONTEXT_FAILED:
  case PA_CONTEXT_TERMINATED:
    /* PulseAudio gone (or not there yet): no output; connect again */
    snd.ready = FALSE;
    pa_context_unref(c);
    snd.ctx = NULL;
    if (snd.sinks)
      g_ptr_array_set_size(snd.sinks, 0);
    g_clear_pointer(&snd.dflt, g_free);
    update_now();
    g_timeout_add_seconds(3, connect_pulse, NULL);
    break;
  default:
    break;
  }
}

static gboolean connect_pulse(gpointer u)
{
  pa_proplist *pl = pa_proplist_new();
  pa_proplist_sets(pl, PA_PROP_APPLICATION_NAME, "nextspace-tray");
  snd.ctx = pa_context_new_with_proplist(pa_glib_mainloop_get_api(snd.ml), "nextspace-tray", pl);
  pa_proplist_free(pl);
  pa_context_set_state_callback(snd.ctx, on_state, NULL);
  if (pa_context_connect(snd.ctx, NULL, PA_CONTEXT_NOFAIL, NULL) < 0) {
    pa_context_unref(snd.ctx);
    snd.ctx = NULL;
    g_timeout_add_seconds(3, connect_pulse, NULL);
  }
  return G_SOURCE_REMOVE;
}

/* the outputs of the panel: by port when a device has several; not the
 * outputs behind a filter (an equalizer feeds its master): the filter is
 * the one to choose */
static void make_entries(void)
{
  if (snd.entries)
    g_ptr_array_unref(snd.entries);
  snd.entries = g_ptr_array_new_with_free_func(entry_free);
  for (guint i = 0; snd.sinks && i < snd.sinks->len; i++) {
    Sink *s = g_ptr_array_index(snd.sinks, i);
    gboolean is_default = snd.dflt && strcmp(s->name, snd.dflt) == 0, master = FALSE;
    for (guint k = 0; k < snd.sinks->len; k++) {
      Sink *o = g_ptr_array_index(snd.sinks, k);
      master |= o->master && strcmp(o->master, s->name) == 0;
    }
    if (master && !is_default)
      continue;
    if (s->ports->len > 1) {
      for (guint k = 0; k < s->ports->len; k++) {
        Entry *e = g_new0(Entry, 1);
        e->name = g_strdup(s->name);
        e->port = g_strdup(g_ptr_array_index(s->ports, k));
        e->title = g_strdup_printf("%s: %s", s->desc, (char *)g_ptr_array_index(s->port_descs, k));
        e->on = is_default && s->active_port && strcmp(s->active_port, e->port) == 0;
        g_ptr_array_add(snd.entries, e);
      }
    } else {
      Entry *e = g_new0(Entry, 1);
      e->name = g_strdup(s->name);
      e->port = g_strdup("");
      e->title = g_strdup(s->desc);
      e->on = is_default;
      g_ptr_array_add(snd.entries, e);
    }
  }
}

/* --- drawing */

static void draw(cairo_t *cr, double u, void *unused)
{
  int vol = snd.vol, mute = snd.mute;
  double gx = 2 * u, gy = 17 * u, gw = 20 * u, gh = 5 * u, in = 1.0 * u;
  round_rect(cr, gx, gy, gw, gh, 1.5 * u);
  cairo_set_source_rgb(cr, 0.30, 0.30, 0.30);
  cairo_fill(cr);
  if (vol > 0) {
    double fw = MAX(gh - 2 * in, (gw - 2 * in) * MIN(vol, 100) / 100.0);
    round_rect(cr, gx + in, gy + in, fw, gh - 2 * in, 1.0 * u);
    const double *c = mute ? GRAY : BLUE;
    cairo_set_source_rgb(cr, c[0], c[1], c[2]);
    cairo_fill(cr);
  }
  /* the speaker */
  if (mute)
    cairo_set_source_rgb(cr, 0.35, 0.35, 0.35);
  else
    cairo_set_source_rgb(cr, DARK[0], DARK[1], DARK[2]);
  cairo_move_to(cr, 3 * u, 5.5 * u);
  cairo_line_to(cr, 6.5 * u, 5.5 * u);
  cairo_line_to(cr, 11 * u, 1.5 * u);
  cairo_line_to(cr, 11 * u, 14.5 * u);
  cairo_line_to(cr, 6.5 * u, 10.5 * u);
  cairo_line_to(cr, 3 * u, 10.5 * u);
  cairo_close_path(cr);
  cairo_fill(cr);
  cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
  if (mute) {
    cairo_set_source_rgb(cr, RED[0], RED[1], RED[2]);
    cairo_set_line_width(cr, 2.0 * u);
    cairo_move_to(cr, 14 * u, 4.5 * u);
    cairo_line_to(cr, 20.5 * u, 11.5 * u);
    cairo_move_to(cr, 20.5 * u, 4.5 * u);
    cairo_line_to(cr, 14 * u, 11.5 * u);
    cairo_stroke(cr);
  } else {
    cairo_set_line_width(cr, 1.6 * u);
    int waves = vol == 0 ? 0 : (vol < 34 ? 1 : (vol < 67 ? 2 : 3));
    for (int i = 0; i < waves; i++) {
      cairo_arc(cr, 11 * u, 8 * u, (4.0 + 3.2 * i) * u, -G_PI / 4, G_PI / 4);
      cairo_stroke(cr);
    }
  }
}

static void redraw(void)
{
  GdkPixbuf *pb = draw_icon(snd.size, draw, NULL);
  gtk_status_icon_set_from_pixbuf(snd.icon, pb);
  g_object_unref(pb);
}

static void update_now(void)
{
  snd.sink = find_sink(snd.dflt);
  make_entries();
  int vol, mute;
  char *tip;
  if (snd.sink == NULL) {
    vol = 0, mute = TRUE;
    tip = g_strdup(tr("Sound: no output", "サウンド: 出力がありません"));
  } else {
    vol = volume_percent(snd.sink), mute = snd.sink->mute;
    char *v = mute ? g_strdup(tr("muted", "消音")) : g_strdup_printf("%d%%", vol);
    tip = g_strdup_printf("%s: %s\n%s", tr("Volume", "音量"), v, snd.sink->desc);
    g_free(v);
  }
  if (vol != snd.vol || mute != snd.mute) {
    snd.vol = vol, snd.mute = mute;
    redraw();
  }
  if (snd.tip == NULL || strcmp(tip, snd.tip) != 0) {
    g_free(snd.tip);
    snd.tip = tip;
    gtk_status_icon_set_tooltip_text(snd.icon, tip);
  } else {
    g_free(tip);
  }
  if (snd.panel && gtk_widget_get_visible(snd.panel))
    fill_panel();
}

/* --- the panel: volume, mute, outputs */

static void hide_panel(void)
{
  if (snd.panel && gtk_widget_get_visible(snd.panel)) {
    gdk_seat_ungrab(gdk_display_get_default_seat(gdk_display_get_default()));
    gtk_widget_hide(snd.panel);
  }
}

static void on_scale(GtkRange *r, gpointer u) { set_volume((int)gtk_range_get_value(r)); }
static void on_mute_box(GtkToggleButton *b, gpointer u) { set_mute(gtk_toggle_button_get_active(b)); }

static char *format_value(GtkScale *s, double v, gpointer u)
{
  return g_strdup_printf("%d%%", (int)v);
}

static void prefs_clicked(GtkButton *b, gpointer u)
{
  hide_panel();
  open_preferences("Sound");
}

static void on_output(GtkToggleButton *rb, gpointer p)
{
  Entry *e = p;
  if (gtk_toggle_button_get_active(rb) && !e->on)
    use_output(e->name, e->port);
}

static gboolean inside(GtkWidget *win, GdkEventButton *ev)
{
  int wx, wy;
  GtkAllocation a;
  gdk_window_get_origin(gtk_widget_get_window(win), &wx, &wy);
  gtk_widget_get_allocation(win, &a);
  return ev->x_root >= wx && ev->x_root < wx + a.width && ev->y_root >= wy && ev->y_root < wy + a.height;
}

static gboolean panel_press(GtkWidget *win, GdkEventButton *ev, gpointer u)
{
  if (!inside(win, ev)) {
    hide_panel();
    return TRUE;
  }
  return FALSE;
}

static gboolean panel_key(GtkWidget *win, GdkEventKey *ev, gpointer u)
{
  if (ev->keyval == GDK_KEY_Escape) {
    hide_panel();
    return TRUE;
  }
  return FALSE;
}

static void build_panel(void)
{
  GtkWidget *win = gtk_window_new(GTK_WINDOW_POPUP);
  gtk_window_set_resizable(GTK_WINDOW(win), FALSE);
  GtkWidget *frame = gtk_frame_new(NULL);
  gtk_frame_set_shadow_type(GTK_FRAME(frame), GTK_SHADOW_OUT);
  gtk_container_add(GTK_CONTAINER(win), frame);
  GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 6);
  gtk_container_set_border_width(GTK_CONTAINER(box), 10);
  gtk_container_add(GTK_CONTAINER(frame), box);

  GtkWidget *row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
  snd.scale = gtk_scale_new_with_range(GTK_ORIENTATION_HORIZONTAL, 0, 100, 1);
  gtk_widget_set_size_request(snd.scale, 200, -1);
  gtk_scale_set_value_pos(GTK_SCALE(snd.scale), GTK_POS_RIGHT);
  gtk_scale_set_digits(GTK_SCALE(snd.scale), 0);
  g_signal_connect(snd.scale, "format-value", G_CALLBACK(format_value), NULL);
  snd.scale_id = g_signal_connect(snd.scale, "value-changed", G_CALLBACK(on_scale), NULL);
  gtk_box_pack_start(GTK_BOX(row), snd.scale, TRUE, TRUE, 0);
  snd.mutebox = gtk_check_button_new_with_label(tr("Mute", "消音"));
  snd.mute_id = g_signal_connect(snd.mutebox, "toggled", G_CALLBACK(on_mute_box), NULL);
  gtk_box_pack_start(GTK_BOX(row), snd.mutebox, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(box), row, FALSE, FALSE, 0);

  gtk_box_pack_start(GTK_BOX(box), gtk_separator_new(GTK_ORIENTATION_HORIZONTAL), FALSE, FALSE, 2);
  GtkWidget *lab = gtk_label_new(NULL);
  char *m = g_markup_printf_escaped("<b>%s</b>", tr("Output", "出力先"));
  gtk_label_set_markup(GTK_LABEL(lab), m);
  g_free(m);
  gtk_label_set_xalign(GTK_LABEL(lab), 0);
  gtk_box_pack_start(GTK_BOX(box), lab, FALSE, FALSE, 0);
  snd.outputs = gtk_box_new(GTK_ORIENTATION_VERTICAL, 2);
  gtk_box_pack_start(GTK_BOX(box), snd.outputs, FALSE, FALSE, 0);

  gtk_box_pack_start(GTK_BOX(box), gtk_separator_new(GTK_ORIENTATION_HORIZONTAL), FALSE, FALSE, 2);
  GtkWidget *btn = gtk_button_new_with_label(tr("Sound Preferences...", "サウンドの設定..."));
  gtk_button_set_relief(GTK_BUTTON(btn), GTK_RELIEF_NONE);
  gtk_label_set_xalign(GTK_LABEL(gtk_bin_get_child(GTK_BIN(btn))), 0);
  g_signal_connect(btn, "clicked", G_CALLBACK(prefs_clicked), NULL);
  gtk_box_pack_start(GTK_BOX(box), btn, FALSE, FALSE, 0);

  g_signal_connect(win, "button-press-event", G_CALLBACK(panel_press), NULL);
  g_signal_connect(win, "key-press-event", G_CALLBACK(panel_key), NULL);
  snd.panel = win;
}

static void place_panel(void)
{
  GtkRequisition req;
  GdkRectangle area, mon;
  GdkScreen *screen;
  GtkOrientation orient;
  GdkDisplay *disp = gdk_display_get_default();
  gtk_widget_get_preferred_size(snd.panel, NULL, &req);
  int x, y, w = req.width, h = req.height;
  if (gtk_status_icon_get_geometry(snd.icon, &screen, &area, &orient)) {
    gdk_monitor_get_geometry(gdk_display_get_monitor_at_point(disp, area.x, area.y), &mon);
    /* beside the Dock's tile (the tray holds several icons) */
    if (area.x + area.width / 2 > mon.x + mon.width / 2)
      x = area.x - w - area.width - 8;
    else
      x = area.x + 2 * area.width + 8;
    y = area.y;
  } else {
    gdk_monitor_get_geometry(gdk_display_get_monitor(disp, 0), &mon);
    x = mon.x + mon.width - w - 80, y = mon.y + 80;
  }
  x = MAX(mon.x, MIN(x, mon.x + mon.width - w));
  y = MAX(mon.y, MIN(y, mon.y + mon.height - h));
  gtk_window_move(GTK_WINDOW(snd.panel), x, y);
}

static void fill_panel(void)
{
  Sink *s = snd.sink;
  g_signal_handler_block(snd.scale, snd.scale_id);
  g_signal_handler_block(snd.mutebox, snd.mute_id);
  gtk_widget_set_sensitive(snd.scale, s != NULL);
  gtk_widget_set_sensitive(snd.mutebox, s != NULL);
  if (s && !gtk_widget_has_grab(snd.scale))
    gtk_range_set_value(GTK_RANGE(snd.scale), volume_percent(s));
  gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(snd.mutebox), s && s->mute);
  g_signal_handler_unblock(snd.scale, snd.scale_id);
  g_signal_handler_unblock(snd.mutebox, snd.mute_id);

  GString *key = g_string_new(NULL);
  for (guint i = 0; i < snd.entries->len; i++) {
    Entry *e = g_ptr_array_index(snd.entries, i);
    g_string_append_printf(key, "%s\t%d\n", e->title, e->on);
  }
  if (snd.outputs_key && strcmp(snd.outputs_key, key->str) == 0) {
    g_string_free(key, TRUE);
    return;
  }
  g_free(snd.outputs_key);
  snd.outputs_key = g_string_free(key, FALSE);
  GList *kids = gtk_container_get_children(GTK_CONTAINER(snd.outputs));
  for (GList *l = kids; l; l = l->next)
    gtk_widget_destroy(l->data);
  g_list_free(kids);
  /* the entries live until the next update: each button keeps a copy */
  GtkWidget *group = NULL;
  for (guint i = 0; i < snd.entries->len; i++) {
    Entry *e = g_ptr_array_index(snd.entries, i), *c = g_new0(Entry, 1);
    c->name = g_strdup(e->name), c->port = g_strdup(e->port), c->title = g_strdup(e->title), c->on = e->on;
    GtkWidget *rb = group ? gtk_radio_button_new_with_label_from_widget(GTK_RADIO_BUTTON(group), c->title)
                          : gtk_radio_button_new_with_label(NULL, c->title);
    group = group ? group : rb;
    gtk_toggle_button_set_active(GTK_TOGGLE_BUTTON(rb), c->on);
    g_signal_connect_data(rb, "toggled", G_CALLBACK(on_output), c, (GClosureNotify)entry_free, 0);
    gtk_box_pack_start(GTK_BOX(snd.outputs), rb, FALSE, FALSE, 0);
  }
  if (snd.entries->len == 0) {
    GtkWidget *l = gtk_label_new(tr("No output", "出力がありません"));
    gtk_label_set_xalign(GTK_LABEL(l), 0);
    gtk_box_pack_start(GTK_BOX(snd.outputs), l, FALSE, FALSE, 0);
  }
  gtk_widget_show_all(snd.outputs);
  if (gtk_widget_get_visible(snd.panel))
    place_panel();
}

static void toggle_panel(GtkStatusIcon *icon, gpointer u)
{
  if (snd.panel && gtk_widget_get_visible(snd.panel)) {
    hide_panel();
    return;
  }
  if (snd.panel == NULL)
    build_panel();
  g_clear_pointer(&snd.outputs_key, g_free);
  fill_panel();
  gtk_widget_show_all(snd.panel);
  place_panel();
  /* clicks outside close it */
  gdk_seat_grab(gdk_display_get_default_seat(gdk_display_get_default()), gtk_widget_get_window(snd.panel),
                GDK_SEAT_CAPABILITY_ALL, TRUE, NULL, NULL, NULL, NULL);
}

/* --- the icon's events */

static gboolean on_size(GtkStatusIcon *icon, int size, gpointer u)
{
  if (size > 0 && size != snd.size) {
    snd.size = size;
    redraw();
  }
  return TRUE;
}

static gboolean on_scroll(GtkStatusIcon *icon, GdkEventScroll *ev, gpointer u)
{
  int d = 0;
  if (snd.sink == NULL)
    return TRUE;
  if (ev->direction == GDK_SCROLL_UP)
    d = 5;
  else if (ev->direction == GDK_SCROLL_DOWN)
    d = -5;
  else if (ev->direction == GDK_SCROLL_SMOOTH)
    d = ev->delta_y > 0 ? -5 : 5;
  if (d)
    set_volume(volume_percent(snd.sink) + d);
  return TRUE;
}

static gboolean on_button(GtkStatusIcon *icon, GdkEventButton *ev, gpointer u)
{
  if (ev->button == 2 && snd.sink) {  /* middle: mute */
    set_mute(!snd.sink->mute);
    return TRUE;
  }
  return FALSE;
}

static void menu_mute(GtkCheckMenuItem *m, gpointer u) { set_mute(gtk_check_menu_item_get_active(m)); }
static void menu_prefs(GtkMenuItem *m, gpointer u) { open_preferences("Sound"); }

static void on_menu(GtkStatusIcon *icon, guint button, guint time, gpointer u)
{
  static GtkWidget *menu;
  if (menu)
    gtk_widget_destroy(menu);
  menu = gtk_menu_new();
  if (snd.sink) {
    GtkWidget *m = gtk_check_menu_item_new_with_label(tr("Mute", "消音"));
    gtk_check_menu_item_set_active(GTK_CHECK_MENU_ITEM(m), snd.sink->mute);
    g_signal_connect(m, "toggled", G_CALLBACK(menu_mute), NULL);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), m);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
  }
  GtkWidget *item = gtk_menu_item_new_with_label(tr("Sound Preferences...", "サウンドの設定..."));
  g_signal_connect(item, "activate", G_CALLBACK(menu_prefs), NULL);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
  gtk_widget_show_all(menu);
  gtk_menu_popup(GTK_MENU(menu), NULL, NULL, gtk_status_icon_position_menu, icon, button, time);
}

void sound_start(void)
{
  snd.icon = gtk_status_icon_new();
  gtk_status_icon_set_title(snd.icon, tr("Volume", "音量"));
  g_signal_connect(snd.icon, "size-changed", G_CALLBACK(on_size), NULL);
  g_signal_connect(snd.icon, "activate", G_CALLBACK(toggle_panel), NULL);
  g_signal_connect(snd.icon, "popup-menu", G_CALLBACK(on_menu), NULL);
  g_signal_connect(snd.icon, "scroll-event", G_CALLBACK(on_scroll), NULL);
  g_signal_connect(snd.icon, "button-press-event", G_CALLBACK(on_button), NULL);
  snd.ml = pa_glib_mainloop_new(NULL);
  update_now();
  connect_pulse(NULL);
}

G_GNUC_END_IGNORE_DEPRECATIONS
