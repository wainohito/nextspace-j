/* nextspace-tray: the NEXTSPACE-J tray icons (wmsystemtray) in one process.
 * Each part (network, sound, Bluetooth, Japanese input) is a module with a start function;
 * they share GTK, the main loop and these helpers. */
#ifndef NEXTSPACE_TRAY_H
#define NEXTSPACE_TRAY_H

#include <gtk/gtk.h>

/* English or Japanese, by LANG */
const char *tr(const char *en, const char *ja);

/* Preferences, with one of its modules (e.g. "Network"), or NULL */
void open_preferences(const char *module);

/* Run a command (argv) without waiting for it */
void spawn(const char *const *argv);

/* A rounded rectangle path */
void round_rect(cairo_t *cr, double x, double y, double w, double h, double r);

/* An icon of size x size pixels drawn by draw(cr, size, data) */
GdkPixbuf *draw_icon(int size, void (*draw)(cairo_t *, double, void *), void *data);

/* The modules */
void network_start(void);
void sound_start(void);
void bluetooth_start(void);
void input_start(void);   /* Japanese input (NBInputMethod) */

#endif
