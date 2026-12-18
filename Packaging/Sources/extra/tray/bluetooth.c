/* Bluetooth in the tray (was "nextspace-bluetooth tray"): the state (blue
 * gauge: on and connected, gray: on, yellow: looking for devices, red: off),
 * Preferences > Bluetooth on a click, a menu to switch it and to connect the
 * paired devices, and the default pairing agent: PIN codes, passkeys and
 * confirmations are asked in dialogs.  Hidden without an adapter.
 *
 * BlueZ over D-Bus (GDBus: its signals, no polling but a slow refresh for
 * the battery and rfkill).  The commands of the menu run
 * "nextspace-bluetooth" (as Preferences does) in a process of their own. */
#include <stdio.h>
#include <string.h>

#include "tray.h"

G_GNUC_BEGIN_IGNORE_DEPRECATIONS  /* GtkStatusIcon: what wmsystemtray shows */

#define BLUEZ "org.bluez"
#define ADAPTER "org.bluez.Adapter1"
#define DEVICE "org.bluez.Device1"
#define BATTERY "org.bluez.Battery1"
#define PROPS "org.freedesktop.DBus.Properties"
#define AGENT_MANAGER "org.bluez.AgentManager1"
#define AGENT_PATH "/org/nextspace/bluetooth/agent"
#define CLI "/usr/NextSpace/bin/nextspace-bluetooth"

typedef struct {
  char *address, *name;
  gboolean paired, connected;
  int battery;  /* -1: unknown */
} Dev;

enum sym { SYM_ON, SYM_OFF };

static struct {
  GtkStatusIcon *icon;
  int size;
  GDBusConnection *bus;
  guint pending;
  /* the state */
  gboolean available, powered, discovering, discoverable;
  GPtrArray *devices;  /* of Dev, of the adapter */
  /* shown */
  enum sym sym;
  const double *color;
  char *tip;
  /* the agent */
  guint agent_id;
  gboolean registered;
  GHashTable *dialogs;  /* device path -> GtkDialog */
} bt = {.size = 24};

static const double BLUE[] = {0.10, 0.40, 0.85}, YELLOW[] = {0.93, 0.72, 0.10},
                    RED[] = {0.86, 0.16, 0.14}, GRAY[] = {0.55, 0.55, 0.55},
                    DARK[] = {0.12, 0.12, 0.12};

static void dev_free(gpointer p)
{
  Dev *d = p;
  g_free(d->address), g_free(d->name);
  g_free(d);
}

static void run_cli(const char *a, const char *b)
{
  const char *argv[] = {CLI, a, b, NULL};
  spawn(argv);
}

/* A hard rfkill block (a switch) */
static gboolean rfkill_hard(void)
{
  gboolean hard = FALSE;
  GDir *dir = g_dir_open("/sys/class/rfkill", 0, NULL);
  const char *n;
  while (dir && (n = g_dir_read_name(dir))) {
    char *p = g_strdup_printf("/sys/class/rfkill/%s/type", n), *type = NULL, *h = NULL;
    if (g_file_get_contents(p, &type, NULL, NULL) && g_str_has_prefix(type, "bluetooth")) {
      g_free(p);
      p = g_strdup_printf("/sys/class/rfkill/%s/hard", n);
      if (g_file_get_contents(p, &h, NULL, NULL))
        hard |= h[0] == '1';
    }
    g_free(type), g_free(h), g_free(p);
  }
  if (dir)
    g_dir_close(dir);
  return hard;
}

/* --- drawing (as the network: the symbol above a gauge) */

static void draw(cairo_t *cr, double u, void *unused)
{
  double gx = 2 * u, gy = 17 * u, gw = 20 * u, gh = 5 * u, in = 1.0 * u;
  round_rect(cr, gx, gy, gw, gh, 1.5 * u);
  cairo_set_source_rgb(cr, 0.30, 0.30, 0.30);
  cairo_fill(cr);
  round_rect(cr, gx + in, gy + in, gw - 2 * in, gh - 2 * in, 1.0 * u);
  cairo_set_source_rgb(cr, bt.color[0], bt.color[1], bt.color[2]);
  cairo_fill(cr);
  /* the Bluetooth rune */
  if (bt.sym == SYM_ON)
    cairo_set_source_rgb(cr, DARK[0], DARK[1], DARK[2]);
  else
    cairo_set_source_rgb(cr, 0.35, 0.35, 0.35);
  cairo_set_line_width(cr, 1.7 * u);
  cairo_set_line_join(cr, CAIRO_LINE_JOIN_MITER);
  cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
  double top = 1.2 * u, bot = 14.8 * u, cx = 11.5 * u, rx = 15.0 * u, lx = 7.5 * u;
  cairo_move_to(cr, lx, 4.6 * u);
  cairo_line_to(cr, rx, 11.4 * u);
  cairo_line_to(cr, cx, bot);
  cairo_line_to(cr, cx, top);
  cairo_line_to(cr, rx, 4.6 * u);
  cairo_line_to(cr, lx, 11.4 * u);
  cairo_stroke(cr);
  if (bt.sym == SYM_OFF) {
    cairo_set_source_rgb(cr, RED[0], RED[1], RED[2]);
    cairo_set_line_width(cr, 2.0 * u);
    cairo_move_to(cr, 4 * u, 2 * u);
    cairo_line_to(cr, 20 * u, 14 * u);
    cairo_stroke(cr);
  }
}

static void redraw(void)
{
  GdkPixbuf *pb = draw_icon(bt.size, draw, NULL);
  gtk_status_icon_set_from_pixbuf(bt.icon, pb);
  g_object_unref(pb);
}

static gboolean on_size(GtkStatusIcon *icon, int size, gpointer u);
static void on_activate(GtkStatusIcon *icon, gpointer u);
static void on_menu(GtkStatusIcon *icon, guint button, guint time, gpointer u);

static void show(void)
{
  if (!bt.available) {
    if (bt.icon && gtk_status_icon_get_visible(bt.icon))
      gtk_status_icon_set_visible(bt.icon, FALSE);
    bt.color = NULL;
    return;
  }
  /* the icon from the first adapter on (an icon made hidden and shown later
   * made GDK complain) */
  if (bt.icon == NULL) {
    bt.icon = gtk_status_icon_new();
    gtk_status_icon_set_title(bt.icon, "Bluetooth");
    g_signal_connect(bt.icon, "size-changed", G_CALLBACK(on_size), NULL);
    g_signal_connect(bt.icon, "activate", G_CALLBACK(on_activate), NULL);
    g_signal_connect(bt.icon, "popup-menu", G_CALLBACK(on_menu), NULL);
  }
  enum sym sym = SYM_ON;
  const double *color;
  GString *tip = g_string_new("Bluetooth: ");
  gboolean any = FALSE;
  for (guint i = 0; i < bt.devices->len; i++)
    any |= ((Dev *)g_ptr_array_index(bt.devices, i))->connected;
  if (!bt.powered) {
    color = RED, sym = SYM_OFF;
    g_string_append(tip, rfkill_hard() ? tr("turned off with a switch", "スイッチでオフ") : tr("off", "オフ"));
  } else if (any) {
    color = BLUE;
    g_string_append(tip, tr("on", "オン"));
    for (guint i = 0; i < bt.devices->len; i++) {
      Dev *d = g_ptr_array_index(bt.devices, i);
      if (!d->connected)
        continue;
      g_string_append_printf(tip, "\n%s", d->name);
      if (d->battery >= 0)
        g_string_append_printf(tip, " — %d%%", d->battery);
    }
  } else {
    color = GRAY;
    g_string_append(tip, tr("on, not connected", "オン (未接続)"));
  }
  if (bt.discovering) {
    if (!any)
      color = YELLOW;
    g_string_append_printf(tip, "\n%s", tr("looking for devices...", "機器を探しています..."));
  }
  if (bt.discoverable)
    g_string_append_printf(tip, "\n%s", tr("visible to other devices", "ほかの機器から見えます"));
  if (sym != bt.sym || color != bt.color) {
    bt.sym = sym, bt.color = color;
    redraw();
  }
  if (bt.tip == NULL || strcmp(bt.tip, tip->str) != 0) {
    g_free(bt.tip);
    bt.tip = g_strdup(tip->str);
    gtk_status_icon_set_tooltip_text(bt.icon, bt.tip);
  }
  g_string_free(tip, TRUE);
  if (!gtk_status_icon_get_visible(bt.icon))
    gtk_status_icon_set_visible(bt.icon, TRUE);
}

/* --- the state: BlueZ's objects */

static gboolean bool_prop(GVariant *props, const char *name)
{
  gboolean v = FALSE;
  if (props)
    g_variant_lookup(props, name, "b", &v);
  return v;
}

static void got_objects(GObject *src, GAsyncResult *res, gpointer u)
{
  GVariant *r = g_dbus_connection_call_finish(G_DBUS_CONNECTION(src), res, NULL);
  bt.available = FALSE;
  g_ptr_array_set_size(bt.devices, 0);
  if (r == NULL) {
    show();
    return;
  }
  GVariant *objs = g_variant_get_child_value(r, 0);
  /* the adapter to use: the powered one, else the first (by path) */
  char *apath = NULL;
  gboolean apowered = FALSE;
  GVariantIter it;
  const char *path;
  GVariant *ifaces;
  g_variant_iter_init(&it, objs);
  while (g_variant_iter_next(&it, "{&o@a{sa{sv}}}", &path, &ifaces)) {
    GVariant *a = g_variant_lookup_value(ifaces, ADAPTER, NULL);
    if (a) {
      gboolean p = bool_prop(a, "Powered");
      if (apath == NULL || (p && !apowered) || (p == apowered && strcmp(path, apath) < 0)) {
        g_free(apath);
        apath = g_strdup(path), apowered = p;
        bt.powered = p;
        bt.discovering = bool_prop(a, "Discovering");
        bt.discoverable = bool_prop(a, "Discoverable");
      }
      g_variant_unref(a);
    }
    g_variant_unref(ifaces);
  }
  if (apath) {
    bt.available = TRUE;
    g_variant_iter_init(&it, objs);
    while (g_variant_iter_next(&it, "{&o@a{sa{sv}}}", &path, &ifaces)) {
      GVariant *d = g_variant_lookup_value(ifaces, DEVICE, NULL);
      const char *adapter = NULL;
      if (d && g_variant_lookup(d, "Adapter", "&o", &adapter) && strcmp(adapter, apath) == 0) {
        Dev *dev = g_new0(Dev, 1);
        const char *s = NULL;
        g_variant_lookup(d, "Address", "s", &dev->address);
        if (g_variant_lookup(d, "Alias", "&s", &s) || g_variant_lookup(d, "Name", "&s", &s))
          dev->name = g_strdup(s);
        else
          dev->name = g_strdup(dev->address ? dev->address : path);
        dev->paired = bool_prop(d, "Paired");
        dev->connected = bool_prop(d, "Connected");
        dev->battery = -1;
        GVariant *b = g_variant_lookup_value(ifaces, BATTERY, NULL);
        guchar pct;
        if (b && g_variant_lookup(b, "Percentage", "y", &pct))
          dev->battery = pct;
        if (b)
          g_variant_unref(b);
        g_ptr_array_add(bt.devices, dev);
      }
      if (d)
        g_variant_unref(d);
      g_variant_unref(ifaces);
    }
  }
  g_free(apath);
  g_variant_unref(objs);
  g_variant_unref(r);
  show();
}

static gboolean read_state(gpointer u)
{
  bt.pending = 0;
  if (bt.bus)
    g_dbus_connection_call(bt.bus, BLUEZ, "/", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects",
                           NULL, G_VARIANT_TYPE("(a{oa{sa{sv}}})"), G_DBUS_CALL_FLAGS_NONE, 5000, NULL,
                           got_objects, NULL);
  else
    show();
  return G_SOURCE_REMOVE;
}

static void later(void)
{
  if (!bt.pending)
    bt.pending = g_timeout_add(150, read_state, NULL);
}

static void on_signal(GDBusConnection *c, const char *sender, const char *path, const char *iface,
                      const char *signal, GVariant *params, gpointer u)
{
  later();
}

static gboolean tick(gpointer u)
{
  later();  /* battery, rfkill: no signal for every change */
  return G_SOURCE_CONTINUE;
}

/* --- the pairing agent */

static const char AGENT_XML[] =
    "<node><interface name='org.bluez.Agent1'>"
    "<method name='Release'/>"
    "<method name='RequestPinCode'><arg type='o' direction='in'/><arg type='s' direction='out'/></method>"
    "<method name='DisplayPinCode'><arg type='o' direction='in'/><arg type='s' direction='in'/></method>"
    "<method name='RequestPasskey'><arg type='o' direction='in'/><arg type='u' direction='out'/></method>"
    "<method name='DisplayPasskey'><arg type='o' direction='in'/><arg type='u' direction='in'/>"
    "<arg type='q' direction='in'/></method>"
    "<method name='RequestConfirmation'><arg type='o' direction='in'/><arg type='u' direction='in'/></method>"
    "<method name='RequestAuthorization'><arg type='o' direction='in'/></method>"
    "<method name='AuthorizeService'><arg type='o' direction='in'/><arg type='s' direction='in'/></method>"
    "<method name='Cancel'/>"
    "</interface></node>";

/* services a paired (not trusted) device asks for */
static const char *service_name(const char *uuid)
{
  static const struct { const char *id, *en, *ja; } names[] = {
      {"0000110a", "audio source", "オーディオの送信"}, {"0000110b", "audio output", "オーディオの出力"},
      {"0000110c", "remote control", "リモコン"},       {"0000110e", "remote control", "リモコン"},
      {"0000111e", "hands-free", "ハンズフリー"},       {"00001108", "headset", "ヘッドセット"},
      {"00001112", "headset", "ヘッドセット"},          {"00001124", "keyboard / mouse", "キーボード / マウス"},
      {"00001105", "file transfer (OBEX)", "ファイル転送 (OBEX)"},
      {"00001106", "file transfer (FTP)", "ファイル転送 (FTP)"},
      {"00001116", "network access", "ネットワーク接続"}, {"00001115", "network access", "ネットワーク接続"},
      {NULL, NULL, NULL}};
  for (int i = 0; names[i].id; i++)
    if (g_ascii_strncasecmp(uuid, names[i].id, 8) == 0)
      return tr(names[i].en, names[i].ja);
  return uuid;
}

static GVariant *device_prop(const char *dev, const char *name)
{
  GVariant *r = g_dbus_connection_call_sync(bt.bus, BLUEZ, dev, PROPS, "Get", g_variant_new("(ss)", DEVICE, name),
                                            G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 2000, NULL, NULL);
  GVariant *v = NULL;
  if (r) {
    g_variant_get(r, "(v)", &v);
    g_variant_unref(r);
  }
  return v;
}

static char *name_of(const char *dev)
{
  GVariant *v = device_prop(dev, "Alias");
  if (v == NULL)
    v = device_prop(dev, "Address");
  char *s = v ? g_variant_dup_string(v, NULL) : g_strdup(dev);
  if (v)
    g_variant_unref(v);
  return s;
}

static gboolean is_trusted(const char *dev)
{
  GVariant *v = device_prop(dev, "Trusted");
  gboolean t = v && g_variant_get_boolean(v);
  if (v)
    g_variant_unref(v);
  return t;
}

static char *type_text(const char *name, const char *code)
{
  return g_strdup_printf(tr("Type %2$s on \"%1$s\" and press Enter.", "「%1$s」で %2$s と入力し、Enter キーを押してください。"),
                         name, code);
}

static void close_dialog(const char *dev)
{
  if (dev)
    g_hash_table_remove(bt.dialogs, dev);
  else
    g_hash_table_remove_all(bt.dialogs);
}

static GtkWidget *dialog(const char *dev, const char *text, gboolean buttons, const char *ok, GtkWidget *entry)
{
  close_dialog(dev);
  GtkWidget *d = gtk_dialog_new();
  gtk_window_set_title(GTK_WINDOW(d), tr("Bluetooth Pairing", "Bluetooth のペアリング"));
  gtk_window_set_keep_above(GTK_WINDOW(d), TRUE);
  gtk_window_set_position(GTK_WINDOW(d), GTK_WIN_POS_CENTER);
  gtk_window_set_resizable(GTK_WINDOW(d), FALSE);
  GtkWidget *box = gtk_dialog_get_content_area(GTK_DIALOG(d));
  gtk_container_set_border_width(GTK_CONTAINER(box), 12);
  gtk_box_set_spacing(GTK_BOX(box), 10);
  GtkWidget *label = gtk_label_new(text);
  gtk_label_set_line_wrap(GTK_LABEL(label), TRUE);
  gtk_label_set_max_width_chars(GTK_LABEL(label), 48);
  gtk_label_set_xalign(GTK_LABEL(label), 0);
  gtk_box_pack_start(GTK_BOX(box), label, FALSE, FALSE, 0);
  g_object_set_data(G_OBJECT(d), "label", label);
  if (entry) {
    gtk_box_pack_start(GTK_BOX(box), entry, FALSE, FALSE, 0);
    gtk_entry_set_activates_default(GTK_ENTRY(entry), TRUE);
  }
  if (buttons) {
    gtk_dialog_add_button(GTK_DIALOG(d), tr("Cancel", "キャンセル"), GTK_RESPONSE_CANCEL);
    gtk_dialog_add_button(GTK_DIALOG(d), ok, GTK_RESPONSE_OK);
    gtk_dialog_set_default_response(GTK_DIALOG(d), GTK_RESPONSE_OK);
  }
  gtk_widget_show_all(d);
  gtk_window_present(GTK_WINDOW(d));
  g_hash_table_insert(bt.dialogs, g_strdup(dev), d);
  return d;
}

enum answer { ANSWER_NONE, ANSWER_PIN, ANSWER_PASSKEY };

typedef struct {
  GDBusMethodInvocation *inv;
  char *dev;
  GtkWidget *entry;
  enum answer answer;
} Ask;

static void ask_response(GtkDialog *d, int resp, gpointer p)
{
  Ask *a = p;
  if (resp == GTK_RESPONSE_OK) {
    const char *text = a->entry ? gtk_entry_get_text(GTK_ENTRY(a->entry)) : "";
    char *t = g_strstrip(g_strdup(text));
    if (a->answer == ANSWER_PIN) {
      g_dbus_method_invocation_return_value(a->inv, g_variant_new("(s)", *t ? t : "0000"));
    } else if (a->answer == ANSWER_PASSKEY) {
      char *end;
      guint64 v = g_ascii_strtoull(t, &end, 10);
      if (*t && *end == 0 && v <= 999999)
        g_dbus_method_invocation_return_value(a->inv, g_variant_new("(u)", (guint32)v));
      else
        g_dbus_method_invocation_return_dbus_error(a->inv, "org.bluez.Error.Rejected", "invalid input");
    } else {
      g_dbus_method_invocation_return_value(a->inv, NULL);
    }
    g_free(t);
  } else {
    g_dbus_method_invocation_return_dbus_error(a->inv, "org.bluez.Error.Rejected", "rejected");
  }
  a->inv = NULL;
  /* the dialog goes with its entry in the table */
  GtkWidget *w = g_hash_table_lookup(bt.dialogs, a->dev);
  if (w == GTK_WIDGET(d))
    g_hash_table_remove(bt.dialogs, a->dev);
  else
    gtk_widget_destroy(GTK_WIDGET(d));
}

static void ask_free(gpointer p, GClosure *c)
{
  Ask *a = p;
  if (a->inv)  /* closed without an answer (Cancel, Release) */
    g_dbus_method_invocation_return_dbus_error(a->inv, "org.bluez.Error.Canceled", "canceled");
  g_free(a->dev);
  g_free(a);
}

static void ask(GDBusMethodInvocation *inv, const char *dev, const char *text, GtkWidget *entry, enum answer answer,
                gboolean pair)
{
  GtkWidget *d = dialog(dev, text, TRUE, pair ? tr("Pair", "ペアリング") : tr("Allow", "許可"), entry);
  Ask *a = g_new0(Ask, 1);
  a->inv = inv, a->dev = g_strdup(dev), a->entry = entry, a->answer = answer;
  g_signal_connect_data(d, "response", G_CALLBACK(ask_response), a, ask_free, 0);
}

static void agent_call(GDBusConnection *c, const char *sender, const char *path, const char *iface,
                       const char *method, GVariant *params, GDBusMethodInvocation *inv, gpointer u)
{
  const char *dev = NULL;
  if (g_variant_n_children(params) > 0) {
    GVariant *first = g_variant_get_child_value(params, 0);
    if (g_variant_is_of_type(first, G_VARIANT_TYPE_OBJECT_PATH))
      dev = g_variant_get_string(first, NULL);  /* params holds it */
    g_variant_unref(first);
  }
  char *name = dev ? name_of(dev) : NULL, *text = NULL;

  if (strcmp(method, "Release") == 0 || strcmp(method, "Cancel") == 0) {
    close_dialog(NULL);
    g_dbus_method_invocation_return_value(inv, NULL);
  } else if (strcmp(method, "RequestPinCode") == 0) {
    GtkWidget *e = gtk_entry_new();
    gtk_entry_set_max_length(GTK_ENTRY(e), 16);
    text = g_strdup_printf(tr("Enter the PIN code of \"%s\" (often 0000 or 1234).",
                              "「%s」の PIN コードを入力してください (0000 や 1234 が多い)。"), name);
    ask(inv, dev, text, e, ANSWER_PIN, TRUE);
  } else if (strcmp(method, "RequestPasskey") == 0) {
    GtkWidget *e = gtk_entry_new();
    gtk_entry_set_max_length(GTK_ENTRY(e), 6);
    text = g_strdup_printf(tr("Enter the 6-digit passkey shown on \"%s\".",
                              "「%s」に表示された 6 桁のパスキーを入力してください。"), name);
    ask(inv, dev, text, e, ANSWER_PASSKEY, TRUE);
  } else if (strcmp(method, "DisplayPinCode") == 0) {
    const char *pin;
    g_variant_get(params, "(&o&s)", NULL, &pin);
    text = type_text(name, pin);
    dialog(dev, text, FALSE, NULL, NULL);
    g_dbus_method_invocation_return_value(inv, NULL);
  } else if (strcmp(method, "DisplayPasskey") == 0) {
    guint32 key;
    guint16 typed;
    g_variant_get(params, "(&ouq)", NULL, &key, &typed);
    char code[8];
    snprintf(code, sizeof code, "%06u", key % 1000000);
    for (int i = 0; i < typed && i < 6; i++)
      code[i] = '*';
    text = type_text(name, code);
    GtkWidget *d = g_hash_table_lookup(bt.dialogs, dev);
    guint32 shown = d ? GPOINTER_TO_UINT(g_object_get_data(G_OBJECT(d), "passkey")) : 0;
    if (d && shown == key + 1) {
      gtk_label_set_text(GTK_LABEL(g_object_get_data(G_OBJECT(d), "label")), text);
    } else {
      d = dialog(dev, text, FALSE, NULL, NULL);
      g_object_set_data(G_OBJECT(d), "passkey", GUINT_TO_POINTER(key + 1));
    }
    g_dbus_method_invocation_return_value(inv, NULL);
  } else if (strcmp(method, "RequestConfirmation") == 0) {
    guint32 key;
    g_variant_get(params, "(&ou)", NULL, &key);
    text = g_strdup_printf(tr("Does \"%s\" show the passkey %06u?", "「%s」にパスキー %06u が表示されていますか?"), name, key);
    ask(inv, dev, text, NULL, ANSWER_NONE, TRUE);
  } else if (strcmp(method, "RequestAuthorization") == 0) {
    text = g_strdup_printf(tr("Allow \"%s\" to pair with this computer?", "「%s」とのペアリングを許可しますか?"), name);
    ask(inv, dev, text, NULL, ANSWER_NONE, FALSE);
  } else if (strcmp(method, "AuthorizeService") == 0) {
    const char *uuid;
    g_variant_get(params, "(&o&s)", NULL, &uuid);
    if (is_trusted(dev)) {
      g_dbus_method_invocation_return_value(inv, NULL);
    } else {
      text = g_strdup_printf(tr("Allow \"%s\" to use %s?", "「%s」に %s の使用を許可しますか?"), name, service_name(uuid));
      ask(inv, dev, text, NULL, ANSWER_NONE, FALSE);
    }
  } else {
    g_dbus_method_invocation_return_dbus_error(inv, "org.bluez.Error.Rejected", "unknown method");
  }
  g_free(text);
  g_free(name);
}

static void agent_unregister(void)
{
  close_dialog(NULL);
  if (bt.registered)
    g_dbus_connection_call(bt.bus, BLUEZ, "/org/bluez", AGENT_MANAGER, "UnregisterAgent",
                           g_variant_new("(o)", AGENT_PATH), NULL, G_DBUS_CALL_FLAGS_NONE, 2000, NULL, NULL, NULL);
  bt.registered = FALSE;
}

static void agent_register(void)
{
  static GDBusNodeInfo *node;
  static const GDBusInterfaceVTable vtable = {agent_call, NULL, NULL, {0}};
  if (node == NULL)
    node = g_dbus_node_info_new_for_xml(AGENT_XML, NULL);
  if (bt.agent_id == 0)
    bt.agent_id = g_dbus_connection_register_object(bt.bus, AGENT_PATH, node->interfaces[0], &vtable, NULL, NULL, NULL);
  GError *err = NULL;
  GVariant *r = g_dbus_connection_call_sync(bt.bus, BLUEZ, "/org/bluez", AGENT_MANAGER, "RegisterAgent",
                                            g_variant_new("(os)", AGENT_PATH, "KeyboardDisplay"), NULL,
                                            G_DBUS_CALL_FLAGS_NONE, 5000, NULL, &err);
  if (r == NULL) {
    g_warning("Bluetooth: no pairing agent: %s", err->message);
    g_error_free(err);
  } else {
    g_variant_unref(r);
    r = g_dbus_connection_call_sync(bt.bus, BLUEZ, "/org/bluez", AGENT_MANAGER, "RequestDefaultAgent",
                                    g_variant_new("(o)", AGENT_PATH), NULL, G_DBUS_CALL_FLAGS_NONE, 5000, NULL, NULL);
    if (r)
      g_variant_unref(r);
    bt.registered = TRUE;
  }
}

static void on_appeared(GDBusConnection *c, const char *name, const char *owner, gpointer u)
{
  /* (again) the default agent once bluetoothd is there */
  agent_unregister();
  agent_register();
  later();
}

static void on_vanished(GDBusConnection *c, const char *name, gpointer u)
{
  close_dialog(NULL);
  bt.registered = FALSE;
  later();
}

/* --- the icon */

static gboolean on_size(GtkStatusIcon *icon, int size, gpointer u)
{
  if (size > 0 && size != bt.size) {
    bt.size = size;
    if (bt.color)
      redraw();
  }
  return TRUE;
}

static void on_activate(GtkStatusIcon *icon, gpointer u) { open_preferences("Bluetooth"); }
static void menu_prefs(GtkMenuItem *m, gpointer u) { open_preferences("Bluetooth"); }
static void menu_power(GtkCheckMenuItem *m, gpointer u) { run_cli("power", gtk_check_menu_item_get_active(m) ? "on" : "off"); }

static void menu_device(GtkCheckMenuItem *m, gpointer address)
{
  run_cli(gtk_check_menu_item_get_active(m) ? "connect" : "disconnect", address);
}

static void on_menu(GtkStatusIcon *icon, guint button, guint time, gpointer u)
{
  static GtkWidget *menu;
  if (menu)
    gtk_widget_destroy(menu);
  menu = gtk_menu_new();
  GtkWidget *item = gtk_menu_item_new_with_label(tr("Bluetooth Preferences...", "Bluetooth の設定..."));
  g_signal_connect(item, "activate", G_CALLBACK(menu_prefs), NULL);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
  if (bt.available) {
    item = gtk_check_menu_item_new_with_label("Bluetooth");
    gtk_check_menu_item_set_active(GTK_CHECK_MENU_ITEM(item), bt.powered);
    g_signal_connect(item, "toggled", G_CALLBACK(menu_power), NULL);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
    gboolean sep = FALSE;
    for (guint i = 0; bt.powered && i < bt.devices->len; i++) {
      Dev *d = g_ptr_array_index(bt.devices, i);
      if (!d->paired || d->address == NULL)
        continue;
      if (!sep) {
        gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
        sep = TRUE;
      }
      char *label = d->battery >= 0 && d->connected ? g_strdup_printf("%s (%d%%)", d->name, d->battery)
                                                    : g_strdup(d->name);
      item = gtk_check_menu_item_new_with_label(label);
      g_free(label);
      gtk_check_menu_item_set_active(GTK_CHECK_MENU_ITEM(item), d->connected);
      g_signal_connect_data(item, "toggled", G_CALLBACK(menu_device), g_strdup(d->address),
                            (GClosureNotify)g_free, 0);
      gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
    }
  }
  gtk_widget_show_all(menu);
  gtk_menu_popup(GTK_MENU(menu), NULL, NULL, gtk_status_icon_position_menu, icon, button, time);
}

static void close_widget(gpointer w) { gtk_widget_destroy(w); }

static gboolean connect_bus(gpointer u)
{
  bt.bus = g_bus_get_sync(G_BUS_TYPE_SYSTEM, NULL, NULL);
  if (bt.bus == NULL) {
    g_timeout_add_seconds(10, connect_bus, NULL);
    return G_SOURCE_REMOVE;
  }
  /* any change of BlueZ's objects: read the state again (soon) */
  g_dbus_connection_signal_subscribe(bt.bus, BLUEZ, NULL, NULL, NULL, NULL, G_DBUS_SIGNAL_FLAGS_NONE, on_signal, NULL,
                                     NULL);
  g_bus_watch_name_on_connection(bt.bus, BLUEZ, G_BUS_NAME_WATCHER_FLAGS_NONE, on_appeared, on_vanished, NULL,
                                 NULL);
  later();
  return G_SOURCE_REMOVE;
}

void bluetooth_start(void)
{
  bt.devices = g_ptr_array_new_with_free_func(dev_free);
  bt.dialogs = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, close_widget);
  connect_bus(NULL);
  g_timeout_add_seconds(15, tick, NULL);
}

G_GNUC_END_IGNORE_DEPRECATIONS
