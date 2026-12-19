/* nextspace-tray: the NEXTSPACE-J tray icons in one small process
 * (instead of one Python interpreter with GTK each).
 *
 *   nextspace-tray [sound] [network] [bluetooth] [input] ...   the modules to run (default: all)
 *
 * One per display: a lock in $XDG_RUNTIME_DIR. */
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <unistd.h>

#include "tray.h"

static gboolean japanese;

const char *tr(const char *en, const char *ja)
{
  return japanese ? ja : en;
}

void spawn(const char *const *argv)
{
  GError *err = NULL;
  if (!g_spawn_async(NULL, (char **)argv, NULL,
                     G_SPAWN_SEARCH_PATH | G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL,
                     NULL, NULL, NULL, &err)) {
    g_warning("%s: %s", argv[0], err->message);
    g_error_free(err);
  }
}

void open_preferences(const char *module)
{
  /* Preferences shows the module of the bundle it is asked to open
   * (application:openFile:); gopen needs a file that exists */
  static const char *apps[] = {"/Applications/Preferences.app", "/usr/NextSpace/Apps/Preferences.app",
                               "/Library/Applications/Preferences.app", NULL};
  char *path = NULL;
  for (int i = 0; module && apps[i] && !path; i++) {
    char *p = g_strdup_printf("%s/Resources/%s.preferences", apps[i], module);
    if (g_file_test(p, G_FILE_TEST_IS_DIR))
      path = p;
    else
      g_free(p);
  }
  if (g_find_program_in_path("gopen") != NULL || g_file_test("/Library/bin/gopen", G_FILE_TEST_IS_EXECUTABLE)) {
    const char *argv[] = {"gopen", "-a", "Preferences", path, NULL};
    spawn(argv);
  } else {
    const char *argv[] = {"openapp", "Preferences", NULL};
    spawn(argv);
  }
  g_free(path);
}

void round_rect(cairo_t *cr, double x, double y, double w, double h, double r)
{
  r = MIN(r, MIN(h / 2, w / 2));
  cairo_new_sub_path(cr);
  cairo_arc(cr, x + w - r, y + r, r, -G_PI / 2, 0);
  cairo_arc(cr, x + w - r, y + h - r, r, 0, G_PI / 2);
  cairo_arc(cr, x + r, y + h - r, r, G_PI / 2, G_PI);
  cairo_arc(cr, x + r, y + r, r, G_PI, 3 * G_PI / 2);
  cairo_close_path(cr);
}

GdkPixbuf *draw_icon(int size, void (*draw)(cairo_t *, double, void *), void *data)
{
  cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, size, size);
  cairo_t *cr = cairo_create(s);
  draw(cr, size / 24.0, data);
  cairo_destroy(cr);
  GdkPixbuf *pb = gdk_pixbuf_get_from_surface(s, 0, 0, size, size);
  cairo_surface_destroy(s);
  return pb;
}

/* One per display (wmsystemtray would show the icons twice) */
static gboolean only_one(void)
{
  const char *dir = g_getenv("XDG_RUNTIME_DIR");
  char *disp = g_strdup(g_getenv("DISPLAY") ? g_getenv("DISPLAY") : ":0");
  for (char *c = disp; *c; c++)
    if (*c == '/')
      *c = '_';
  char *path = g_strdup_printf("%s/nextspace-tray%s.lock", dir ? dir : "/tmp", disp);
  int fd = open(path, O_WRONLY | O_CREAT | O_CLOEXEC, 0600);
  g_free(path);
  g_free(disp);
  return fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0;  /* fd stays open */
}

int main(int argc, char **argv)
{
  const char *lang = g_getenv("LANG");
  japanese = lang && g_str_has_prefix(lang, "ja");
  g_setenv("NO_AT_BRIDGE", "1", TRUE);  /* no accessibility bus here */
  /* No OpenGL: GDK otherwise asks GLX for its visuals, and at login (Mesa's
   * software renderer then) that loaded libLLVM: about 49 MB instead of 13 */
  g_setenv("GDK_GL", "disable", TRUE);

  gtk_init(&argc, &argv);
  if (!only_one())
    return 0;

  static const struct { const char *name; void (*start)(void); } modules[] = {
      {"sound", sound_start}, {"network", network_start}, {"bluetooth", bluetooth_start},
      {"input", input_start}, {NULL, NULL}};
  for (int i = 1; i < argc; i++) {
    int k = 0;
    while (modules[k].name && strcmp(argv[i], modules[k].name) != 0)
      k++;
    if (modules[k].name == NULL) {
      fprintf(stderr, "usage: %s [sound] [network] [bluetooth] [input]\n", argv[0]);
      return 2;
    }
  }
  for (int k = 0; modules[k].name; k++) {
    gboolean on = argc < 2;
    for (int i = 1; i < argc; i++)
      on |= strcmp(argv[i], modules[k].name) == 0;
    if (on)
      modules[k].start();
  }
  gtk_main();
  return 0;
}
