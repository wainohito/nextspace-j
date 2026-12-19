/* Japanese input in the tray: the mode of the application in front (あ:
 * Japanese, A: direct) and the conversion engine (Mozc or Mozlumi).
 * A click switches the mode of that application; the menu has the modes,
 * the engines and a restart of the engine servers.
 *
 * The applications' input methods (NBInputMethod: the GNUstep bundle and
 * the GTK module) tell their state with datagrams on
 * /tmp/nbime-<uid>/menu.sock:
 *   STATE <TAB> pid <TAB> enabled <TAB> active <TAB> name [<TAB> engine]
 * and take requests on /tmp/nbime-<uid>/gnustep-<pid>.sock, gtk-<pid>.sock,
 * qt-<pid>.sock or xim-<pid>.sock (nbime-xim-conv, for an XIM application):
 * ENABLE <TAB> 0|1,  QUERY.
 * The engine is the Engine setting (defaults domain
 * org.nextbsd.NBInputMethod), which every input method reads again. */
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <errno.h>
#include <unistd.h>

#include <glib-unix.h>

#include "tray.h"

G_GNUC_BEGIN_IGNORE_DEPRECATIONS  /* GtkStatusIcon: what wmsystemtray shows */

static struct {
  GtkStatusIcon *icon;
  int size;
  int pid;         /* the application last in front, 0: none known */
  gboolean enabled;
  char *app;
  char *dir;       /* /tmp/nbime-<uid> */
} in = {.size = 24};

static const char *ENGINES[][2] = {{"mozc", "Mozc"}, {"mozlumi", "Mozlumi"}};

static char *settings_path(void)
{
  return g_build_filename(g_get_home_dir(), "Library/Preferences", "org.nextbsd.NBInputMethod.plist", NULL);
}

/* The Engine setting (mozc when unset): the file, XML or old-style */
static char *current_engine(void)
{
  char *path = settings_path(), *text = NULL, *engine = NULL;
  if (g_file_get_contents(path, &text, NULL, NULL)) {
    char *k = strstr(text, "Engine");
    if (k) {
      for (int i = 0; i < 2 && !engine; i++) {
        char *v = strstr(k, ENGINES[i][0]);
        if (v && v - k < 40)
          engine = g_strdup(ENGINES[i][0]);
      }
    }
  }
  g_free(text);
  g_free(path);
  return engine ? engine : g_strdup("mozc");
}

static const char *start_script(void)
{
  static char *script;
  if (script == NULL) {
    char *mine = g_build_filename(g_get_home_dir(), "Library/NBIME/bin/nbime-start.sh", NULL);
    script = g_file_test(mine, G_FILE_TEST_IS_EXECUTABLE) ? mine : g_strdup("/usr/lib/nbime/bin/nbime-start.sh");
    if (script != mine)
      g_free(mine);
  }
  return script;
}

/* --- drawing */

static void draw(cairo_t *cr, double u, void *unused)
{
  gboolean on = in.pid != 0 && in.enabled;
  round_rect(cr, 2 * u, 2 * u, 20 * u, 20 * u, 3 * u);
  if (on)
    cairo_set_source_rgb(cr, 0.12, 0.12, 0.12);
  else
    cairo_set_source_rgb(cr, 0.92, 0.92, 0.92);
  cairo_fill_preserve(cr);
  cairo_set_line_width(cr, 1.0 * u);
  cairo_set_source_rgb(cr, 0.30, 0.30, 0.30);
  cairo_stroke(cr);

  const char *label = on ? "あ" : "A";
  PangoLayout *layout = pango_cairo_create_layout(cr);
  PangoFontDescription *fd = pango_font_description_from_string("Sans Bold");
  pango_font_description_set_absolute_size(fd, (on ? 14 : 15) * u * PANGO_SCALE);
  pango_layout_set_font_description(layout, fd);
  pango_layout_set_text(layout, label, -1);
  int w, h;
  pango_layout_get_pixel_size(layout, &w, &h);
  if (on)
    cairo_set_source_rgb(cr, 1, 1, 1);
  else
    cairo_set_source_rgb(cr, 0.12, 0.12, 0.12);
  cairo_move_to(cr, (24 * u - w) / 2, (24 * u - h) / 2);
  pango_cairo_show_layout(cr, layout);
  pango_font_description_free(fd);
  g_object_unref(layout);
}

static void update(void)
{
  GdkPixbuf *pb = draw_icon(in.size, draw, NULL);
  gtk_status_icon_set_from_pixbuf(in.icon, pb);
  g_object_unref(pb);
  char *engine = current_engine();
  const char *name = strcmp(engine, "mozlumi") == 0 ? "Mozlumi" : "Mozc";
  char *tip;
  if (in.pid != 0)
    tip = g_strdup_printf("%s: %s (%s)", in.app ? in.app : "?",
                          in.enabled ? tr("Japanese", "日本語入力") : tr("Direct input", "直接入力"), name);
  else
    tip = g_strdup_printf("%s (%s)", tr("Japanese Input", "日本語入力"), name);
  gtk_status_icon_set_tooltip_text(in.icon, tip);
  g_free(tip);
  g_free(engine);
}

static gboolean on_size(GtkStatusIcon *icon, int size, gpointer u)
{
  if (size > 0 && size != in.size) {
    in.size = size;
    update();
  }
  return TRUE;
}

/* --- the applications */

static gboolean send_to(int pid, const char *msg)
{
  static const char *kinds[] = {"gnustep", "gtk", "qt", "xim"};
  int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
  gboolean sent = FALSE;
  for (int i = 0; i < 4 && fd >= 0 && !sent; i++) {
    struct sockaddr_un sa = {.sun_family = AF_UNIX};
    snprintf(sa.sun_path, sizeof sa.sun_path, "%s/%s-%d.sock", in.dir, kinds[i], pid);
    sent = sendto(fd, msg, strlen(msg), 0, (struct sockaddr *)&sa, sizeof sa) >= 0;
  }
  if (fd >= 0)
    close(fd);
  return sent;
}

static gboolean on_state(gint fd, GIOCondition cond, gpointer u)
{
  char buf[512];
  ssize_t n = recv(fd, buf, sizeof buf - 1, 0);
  if (n <= 0)
    return G_SOURCE_CONTINUE;
  buf[n] = 0;
  char **f = g_strsplit(buf, "\t", -1);
  if (g_strv_length(f) >= 5 && strcmp(f[0], "STATE") == 0) {
    int pid = atoi(f[1]);
    gboolean active = atoi(f[3]) != 0;
    /* The app in front; one that steps back keeps the icon (the tray's
     * own menu takes the focus from it). */
    if (active || pid == in.pid) {
      in.pid = pid;
      in.enabled = atoi(f[2]) != 0;
      g_free(in.app);
      in.app = g_strdup(f[4]);
      update();
    }
  }
  g_strfreev(f);
  return G_SOURCE_CONTINUE;
}

/* The tray started after the applications: the one in front tells its
 * state again. A socket no one reads is an application gone. */
static void query_all(void)
{
  GDir *d = g_dir_open(in.dir, 0, NULL);
  int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC, 0);
  const char *name;
  while (d && fd >= 0 && (name = g_dir_read_name(d))) {
    if (!g_str_has_suffix(name, ".sock") || strcmp(name, "menu.sock") == 0
        || !(g_str_has_prefix(name, "gnustep-") || g_str_has_prefix(name, "gtk-") || g_str_has_prefix(name, "qt-")
             || g_str_has_prefix(name, "xim-")))
      continue;
    struct sockaddr_un sa = {.sun_family = AF_UNIX};
    snprintf(sa.sun_path, sizeof sa.sun_path, "%s/%s", in.dir, name);
    if (sendto(fd, "QUERY", 5, 0, (struct sockaddr *)&sa, sizeof sa) < 0 && errno == ECONNREFUSED)
      unlink(sa.sun_path);
  }
  if (fd >= 0)
    close(fd);
  if (d)
    g_dir_close(d);
}

static void listen_states(void)
{
  in.dir = g_strdup_printf("/tmp/nbime-%u", (unsigned)getuid());
  g_mkdir(in.dir, 0700);
  chmod(in.dir, 0700);
  char *path = g_build_filename(in.dir, "menu.sock", NULL);
  int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  struct sockaddr_un sa = {.sun_family = AF_UNIX};
  g_strlcpy(sa.sun_path, path, sizeof sa.sun_path);
  unlink(path);
  if (fd >= 0 && bind(fd, (struct sockaddr *)&sa, sizeof sa) == 0)
    g_unix_fd_add(fd, G_IO_IN, on_state, NULL);
  else if (fd >= 0)
    close(fd);
  g_free(path);
  query_all();
}

/* --- actions */

static void set_mode(gboolean on)
{
  if (in.pid == 0)
    return;
  char *msg = g_strdup_printf("ENABLE\t%d", on ? 1 : 0);
  if (send_to(in.pid, msg))
    in.enabled = on;
  else
    in.pid = 0;  /* gone */
  g_free(msg);
  update();
}

static void on_activate(GtkStatusIcon *icon, gpointer u)
{
  set_mode(!in.enabled);
}

static void on_mode(GtkCheckMenuItem *item, gpointer on)
{
  if (gtk_check_menu_item_get_active(item))
    set_mode(GPOINTER_TO_INT(on));
}

static void on_engine(GtkCheckMenuItem *item, gpointer engine)
{
  if (!gtk_check_menu_item_get_active(item))
    return;
  /* the setting (every input method reads it again before converting),
   * then only that engine's server runs */
  const char *write[] = {"defaults", "write", "org.nextbsd.NBInputMethod", "Engine", engine, NULL};
  char *defaults = g_find_program_in_path("defaults");
  if (defaults == NULL && g_file_test("/Library/bin/defaults", G_FILE_TEST_IS_EXECUTABLE))
    write[0] = "/Library/bin/defaults";
  g_free(defaults);
  GError *err = NULL;
  if (!g_spawn_sync(NULL, (char **)write, NULL,
                    G_SPAWN_SEARCH_PATH | G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL, NULL, NULL,
                    NULL, NULL, NULL, &err)) {
    g_warning("defaults: %s", err->message);
    g_error_free(err);
    return;
  }
  const char *start[] = {"/bin/sh", start_script(), "only", engine, NULL};
  spawn(start);
  update();
}

static void on_restart(GtkMenuItem *item, gpointer u)
{
  char *engine = current_engine();
  const char *argv[] = {"/bin/sh", start_script(), "restart", engine, NULL};
  spawn(argv);
  g_free(engine);
}

static void on_menu(GtkStatusIcon *icon, guint button, guint time, gpointer u)
{
  static GtkWidget *menu;
  if (menu)
    gtk_widget_destroy(menu);
  menu = gtk_menu_new();
  GtkWidget *item;
  GSList *group = NULL;

  if (in.pid != 0) {
    item = gtk_menu_item_new_with_label(in.app ? in.app : "?");
    gtk_widget_set_sensitive(item, FALSE);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
    const char *modes[][2] = {{"Japanese (あ)", "日本語入力 (あ)"}, {"Direct input (A)", "直接入力 (A)"}};
    for (int i = 0; i < 2; i++) {
      item = gtk_radio_menu_item_new_with_label(group, tr(modes[i][0], modes[i][1]));
      group = gtk_radio_menu_item_get_group(GTK_RADIO_MENU_ITEM(item));
      gtk_check_menu_item_set_active(GTK_CHECK_MENU_ITEM(item), i == 0 ? in.enabled : !in.enabled);
      g_signal_connect(item, "toggled", G_CALLBACK(on_mode), GINT_TO_POINTER(i == 0));
      gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
    }
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
  }

  item = gtk_menu_item_new_with_label(tr("Conversion engine", "変換エンジン"));
  gtk_widget_set_sensitive(item, FALSE);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
  char *engine = current_engine();
  group = NULL;
  const char *notes[][2] = {{"Mozc", "Mozc"}, {"Mozlumi (fixes typos)", "Mozlumi (打ち間違いを直す)"}};
  for (int i = 0; i < 2; i++) {
    item = gtk_radio_menu_item_new_with_label(group, tr(notes[i][0], notes[i][1]));
    group = gtk_radio_menu_item_get_group(GTK_RADIO_MENU_ITEM(item));
    gtk_check_menu_item_set_active(GTK_CHECK_MENU_ITEM(item), strcmp(engine, ENGINES[i][0]) == 0);
    g_signal_connect(item, "toggled", G_CALLBACK(on_engine), (gpointer)ENGINES[i][0]);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
  }
  g_free(engine);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
  item = gtk_menu_item_new_with_label(tr("Restart the Engine", "変換エンジンを再起動"));
  g_signal_connect(item, "activate", G_CALLBACK(on_restart), NULL);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);

  gtk_widget_show_all(menu);
  gtk_menu_popup(GTK_MENU(menu), NULL, NULL, gtk_status_icon_position_menu, icon, button, time);
}

void input_start(void)
{
  listen_states();
  in.icon = gtk_status_icon_new();
  gtk_status_icon_set_title(in.icon, tr("Japanese Input", "日本語入力"));
  g_signal_connect(in.icon, "size-changed", G_CALLBACK(on_size), NULL);
  g_signal_connect(in.icon, "activate", G_CALLBACK(on_activate), NULL);
  g_signal_connect(in.icon, "popup-menu", G_CALLBACK(on_menu), NULL);
  update();
}

G_GNUC_END_IGNORE_DEPRECATIONS
