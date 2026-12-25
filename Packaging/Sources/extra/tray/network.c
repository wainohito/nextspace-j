/* The network in the tray: the kind of the connection (cable: wired, waves:
 * wireless) and a gauge, green when connected (for a wireless network, as
 * long as its signal is strong), yellow while connecting, red when
 * disconnected.  The tooltip tells the device, the network and the address.
 * A click opens Preferences > Network; the menu also switches wireless.
 *
 * The state comes from NetworkManager (libnm: D-Bus signals, no polling;
 * a slow refresh for the signal strength).
 *
 * A network that wants a login first (on a train, at a hotel: NetworkManager
 * finds it with its connectivity check, 20-nextspace-j-connectivity.conf):
 * the gauge is yellow and the login page opens in the browser, once when
 * the network is found, then with a click on the icon or from the menu. */
#include <NetworkManager.h>
#include <math.h>

#include "tray.h"

G_GNUC_BEGIN_IGNORE_DEPRECATIONS  /* GtkStatusIcon: what wmsystemtray shows */

enum kind { KIND_NONE, KIND_WIRED, KIND_WIFI };

static struct {
  GtkStatusIcon *icon;
  NMClient *client;
  int size;
  /* what the icon shows now */
  enum kind kind;
  int level;  /* percent */
  const double *color;
  char *tip;
  gboolean portal;  /* the network wants a login */
  char *portal_conn; /* the connection whose login page was opened */
} net = {.size = 24};

/* Plain HTTP (a login page can only take over a page that is not
 * encrypted): the page NetworkManager checks, which says "NetworkManager
 * is online" once the login is done */
#define PORTAL_PROBE_URL "http://network-test.debian.org/nm"

static const double GREEN[] = {0.16, 0.70, 0.22}, YELLOW[] = {0.93, 0.72, 0.10},
                    RED[] = {0.86, 0.16, 0.14}, DARK[] = {0.12, 0.12, 0.12};

static void update(void);

/* --- NetworkManager */

static NMDevice *main_device(NMActiveConnection **acp)
{
  NMClient *c = net.client;
  *acp = NULL;
  if (c == NULL || !nm_client_get_nm_running(c))
    return NULL;
  NMActiveConnection *ac = nm_client_get_primary_connection(c);
  if (ac == NULL)
    ac = nm_client_get_activating_connection(c);
  if (ac != NULL) {
    const GPtrArray *devs = nm_active_connection_get_devices(ac);
    if (devs && devs->len) {
      *acp = ac;
      return g_ptr_array_index(devs, 0);
    }
  }
  NMDevice *best = NULL;
  const GPtrArray *devs = nm_client_get_devices(c);
  for (guint i = 0; devs && i < devs->len; i++) {
    NMDevice *d = g_ptr_array_index(devs, i);
    if (!(NM_IS_DEVICE_ETHERNET(d) || NM_IS_DEVICE_WIFI(d)) || !nm_device_get_managed(d))
      continue;
    if (nm_device_get_active_connection(d) != NULL) {
      *acp = nm_device_get_active_connection(d);
      return d;
    }
    if (best == NULL || (NM_IS_DEVICE_WIFI(best) && NM_IS_DEVICE_ETHERNET(d) &&
                         nm_device_ethernet_get_carrier(NM_DEVICE_ETHERNET(d))))
      best = d;
  }
  return best;
}

/* kind, level (percent), color and tooltip of the current state */
static void describe(enum kind *kind, int *level, const double **color, GString *tip)
{
  NMActiveConnection *ac;
  NMDevice *dev = main_device(&ac);

  *kind = KIND_NONE, *level = 100, *color = RED;
  if (net.client == NULL || !nm_client_get_nm_running(net.client)) {
    g_string_assign(tip, tr("NetworkManager is not running", "NetworkManager が動いていません"));
    return;
  }
  if (dev == NULL) {
    g_string_assign(tip, tr("No network device", "ネットワーク機器がありません"));
    return;
  }
  gboolean wifi = NM_IS_DEVICE_WIFI(dev);
  const char *name = nm_device_get_iface(dev);
  const char *kind_text = wifi ? tr("Wireless", "無線") : tr("Wired", "有線");
  NMDeviceState st = nm_device_get_state(dev);
  *kind = wifi ? KIND_WIFI : KIND_WIRED;

  if (st == NM_DEVICE_STATE_ACTIVATED) {
    char *netname = g_strdup(ac ? nm_active_connection_get_id(ac) : "");
    if (wifi) {
      NMAccessPoint *ap = nm_device_wifi_get_active_access_point(NM_DEVICE_WIFI(dev));
      if (ap != NULL) {
        *level = MAX(10, nm_access_point_get_strength(ap));
        GBytes *ssid = nm_access_point_get_ssid(ap);
        if (ssid != NULL) {
          g_free(netname);
          netname = nm_utils_ssid_to_utf8(g_bytes_get_data(ssid, NULL), g_bytes_get_size(ssid));
        }
      }
    }
    g_string_printf(tip, "%s (%s): %s", kind_text, name, tr("connected", "接続中"));
    if (netname && *netname) {
      g_string_append_printf(tip, "\n%s", netname);
      if (wifi)
        g_string_append_printf(tip, " — %d%%", *level);
    }
    g_free(netname);
    NMIPConfig *ip4 = nm_device_get_ip4_config(dev);
    GPtrArray *addrs = ip4 ? nm_ip_config_get_addresses(ip4) : NULL;
    if (addrs && addrs->len)
      g_string_append_printf(tip, "\n%s", nm_ip_address_get_address(g_ptr_array_index(addrs, 0)));
    NMConnectivityState cs = nm_client_get_connectivity(net.client);
    *color = GREEN;
    if (cs == NM_CONNECTIVITY_PORTAL) {
      g_string_append_printf(tip, "\n%s", tr("This network wants a login: click to open its page",
                                             "ログインが必要なネットワークです: クリックでログインページを開きます"));
      *color = YELLOW;
    } else if (cs == NM_CONNECTIVITY_NONE || cs == NM_CONNECTIVITY_LIMITED) {
      g_string_append_printf(tip, "\n%s", tr("(no internet)", "(インターネットに届きません)"));
    }
    return;
  }
  if (st >= NM_DEVICE_STATE_PREPARE && st < NM_DEVICE_STATE_ACTIVATED) {
    *level = 50, *color = YELLOW;
    g_string_printf(tip, "%s (%s): %s", kind_text, name, tr("connecting...", "接続しています..."));
    return;
  }
  const char *why;
  if (wifi && !nm_client_wireless_get_enabled(net.client))
    why = tr("wireless is off", "無線はオフです");
  else if (st == NM_DEVICE_STATE_UNAVAILABLE && !wifi)
    why = tr("no cable", "ケーブルが抜けています");
  else
    why = tr("disconnected", "接続していません");
  g_string_printf(tip, "%s (%s): %s", kind_text, name, why);
}

static gboolean in_portal(void)
{
  return net.client != NULL && nm_client_get_nm_running(net.client) &&
         nm_client_get_connectivity(net.client) == NM_CONNECTIVITY_PORTAL;
}

/* The login page: the browser asks for a plain HTTP page, which the network
 * answers with its own */
static void open_portal(void)
{
  const char *argv[] = {"xdg-open", PORTAL_PROBE_URL, NULL};
  spawn(argv);
}

static void changed(void) { update(); }

static void watch_device(NMDevice *d)
{
  g_signal_connect_swapped(d, "state-changed", G_CALLBACK(changed), NULL);
  if (NM_IS_DEVICE_WIFI(d))
    g_signal_connect_swapped(d, "notify::active-access-point", G_CALLBACK(changed), NULL);
}

static void device_added(NMClient *c, NMDevice *d, gpointer u)
{
  watch_device(d);
  update();
}

static gboolean connect_nm(gpointer unused)
{
  GError *err = NULL;
  net.client = nm_client_new(NULL, &err);
  if (net.client == NULL) {
    g_clear_error(&err);
    g_timeout_add_seconds(5, connect_nm, NULL);  /* again later */
    update();
    return G_SOURCE_REMOVE;
  }
  static const char *sigs[] = {"notify::state", "notify::primary-connection",
                               "notify::activating-connection", "notify::nm-running",
                               "notify::connectivity", "notify::wireless-enabled",
                               "device-removed", "active-connection-added",
                               "active-connection-removed", NULL};
  for (int i = 0; sigs[i]; i++)
    g_signal_connect_swapped(net.client, sigs[i], G_CALLBACK(changed), NULL);
  g_signal_connect(net.client, "device-added", G_CALLBACK(device_added), NULL);
  const GPtrArray *devs = nm_client_get_devices(net.client);
  for (guint i = 0; devs && i < devs->len; i++)
    watch_device(g_ptr_array_index(devs, i));
  update();
  return G_SOURCE_REMOVE;
}

/* --- drawing */

static void draw(cairo_t *cr, double u, void *unused)
{
  /* gauge: a rounded bar at the bottom, its filled part in the color */
  double gx = 2 * u, gy = 17 * u, gw = 20 * u, gh = 5 * u, in = 1.0 * u;
  round_rect(cr, gx, gy, gw, gh, 1.5 * u);
  cairo_set_source_rgb(cr, 0.30, 0.30, 0.30);
  cairo_fill(cr);
  double fw = MAX(gh - 2 * in, (gw - 2 * in) * net.level / 100.0);
  round_rect(cr, gx + in, gy + in, fw, gh - 2 * in, 1.0 * u);
  cairo_set_source_rgb(cr, net.color[0], net.color[1], net.color[2]);
  cairo_fill(cr);

  /* the kind of the connection, above the gauge */
  cairo_set_source_rgb(cr, DARK[0], DARK[1], DARK[2]);
  if (net.kind == KIND_WIFI) {
    double cx = 12 * u, cy = 15 * u;
    cairo_set_line_width(cr, 1.8 * u);
    for (int i = 0; i < 3; i++) {
      cairo_arc(cr, cx, cy, (4.5 + 4 * i) * u, -0.75 * G_PI, -0.25 * G_PI);
      cairo_stroke(cr);
    }
    cairo_arc(cr, cx, cy, 1.6 * u, 0, 2 * G_PI);
    cairo_fill(cr);
  } else if (net.kind == KIND_WIRED) {
    /* an RJ45 plug: body, latch, contacts, cable */
    cairo_rectangle(cr, 7 * u, 4 * u, 10 * u, 8 * u);
    cairo_fill(cr);
    cairo_rectangle(cr, 9.5 * u, 12 * u, 5 * u, 2.5 * u);
    cairo_fill(cr);
    cairo_set_source_rgb(cr, 0.95, 0.85, 0.30);
    for (int i = 0; i < 4; i++) {
      cairo_rectangle(cr, (8.3 + i * 2.1) * u, 5 * u, 1.1 * u, 2.6 * u);
      cairo_fill(cr);
    }
    cairo_set_source_rgb(cr, DARK[0], DARK[1], DARK[2]);
    cairo_rectangle(cr, 11 * u, 1 * u, 2 * u, 3 * u);
    cairo_fill(cr);
  } else {
    cairo_set_line_width(cr, 2.2 * u);
    cairo_move_to(cr, 7 * u, 4 * u);
    cairo_line_to(cr, 17 * u, 14 * u);
    cairo_move_to(cr, 17 * u, 4 * u);
    cairo_line_to(cr, 7 * u, 14 * u);
    cairo_stroke(cr);
  }
}

static void redraw(void)
{
  GdkPixbuf *pb = draw_icon(net.size, draw, NULL);
  gtk_status_icon_set_from_pixbuf(net.icon, pb);
  g_object_unref(pb);
}

static void update(void)
{
  enum kind kind;
  int level;
  const double *color;
  GString *tip = g_string_new(NULL);

  describe(&kind, &level, &color, tip);
  /* A network found to want a login: its page, once for each connection
   * (not again if the state comes and goes) */
  gboolean portal = in_portal();
  if (portal && !net.portal) {
    NMActiveConnection *ac = nm_client_get_primary_connection(net.client);
    const char *conn = ac ? nm_object_get_path(NM_OBJECT(ac)) : "";
    if (net.portal_conn == NULL || strcmp(net.portal_conn, conn) != 0) {
      g_free(net.portal_conn);
      net.portal_conn = g_strdup(conn);
      open_portal();
    }
  }
  net.portal = portal;
  if (kind != net.kind || level != net.level || color != net.color) {
    net.kind = kind, net.level = level, net.color = color;
    redraw();
  }
  if (net.tip == NULL || strcmp(net.tip, tip->str) != 0) {
    g_free(net.tip);
    net.tip = g_strdup(tip->str);
    gtk_status_icon_set_tooltip_text(net.icon, net.tip);
  }
  g_string_free(tip, TRUE);
}

static gboolean tick(gpointer unused)
{
  /* the signal strength changes on the access point: a slow refresh is
   * enough for the gauge */
  update();
  /* While a login is awaited, NetworkManager is asked again soon (it would
   * check again only after its interval, 5 minutes) */
  if (net.portal)
    nm_client_check_connectivity_async(net.client, NULL, NULL, NULL);
  return G_SOURCE_CONTINUE;
}

static gboolean on_size(GtkStatusIcon *icon, int size, gpointer u)
{
  if (size > 0 && size != net.size) {
    net.size = size;
    redraw();
  }
  return TRUE;
}

/* --- actions */

static void on_activate(GtkStatusIcon *icon, gpointer u)
{
  if (in_portal())
    open_portal();
  else
    open_preferences("Network");
}

static void on_portal(GtkMenuItem *item, gpointer u)
{
  open_portal();
}

static void on_prefs(GtkMenuItem *item, gpointer u)
{
  open_preferences("Network");
}

static void on_wireless(GtkCheckMenuItem *item, gpointer u)
{
  const char *argv[] = {"nmcli", "radio", "wifi", gtk_check_menu_item_get_active(item) ? "on" : "off", NULL};
  spawn(argv);
}

static void on_menu(GtkStatusIcon *icon, guint button, guint time, gpointer u)
{
  static GtkWidget *menu;
  if (menu)
    gtk_widget_destroy(menu);
  menu = gtk_menu_new();
  GtkWidget *item;
  if (in_portal()) {
    item = gtk_menu_item_new_with_label(tr("Open the Login Page...", "ログインページを開く..."));
    g_signal_connect(item, "activate", G_CALLBACK(on_portal), NULL);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
  }
  item = gtk_menu_item_new_with_label(tr("Network Preferences...", "ネットワークの設定..."));
  g_signal_connect(item, "activate", G_CALLBACK(on_prefs), NULL);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);

  gboolean has_wifi = FALSE;
  const GPtrArray *devs = net.client ? nm_client_get_devices(net.client) : NULL;
  for (guint i = 0; devs && i < devs->len; i++)
    has_wifi |= NM_IS_DEVICE_WIFI(g_ptr_array_index(devs, i));
  if (has_wifi) {
    item = gtk_check_menu_item_new_with_label(tr("Wireless", "無線"));
    gtk_check_menu_item_set_active(GTK_CHECK_MENU_ITEM(item), nm_client_wireless_get_enabled(net.client));
    g_signal_connect(item, "toggled", G_CALLBACK(on_wireless), NULL);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
  }
  gtk_widget_show_all(menu);
  gtk_menu_popup(GTK_MENU(menu), NULL, NULL, gtk_status_icon_position_menu, icon, button, time);
}

void network_start(void)
{
  net.icon = gtk_status_icon_new();
  gtk_status_icon_set_title(net.icon, tr("Network", "ネットワーク"));
  g_signal_connect(net.icon, "size-changed", G_CALLBACK(on_size), NULL);
  g_signal_connect(net.icon, "activate", G_CALLBACK(on_activate), NULL);
  g_signal_connect(net.icon, "popup-menu", G_CALLBACK(on_menu), NULL);
  net.level = -1;  /* nothing drawn yet */
  connect_nm(NULL);
  g_timeout_add_seconds(10, tick, NULL);
}

G_GNUC_END_IGNORE_DEPRECATIONS
