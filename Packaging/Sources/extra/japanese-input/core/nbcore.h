/* nbcore.h: NBInputMethod's conversion, for any toolkit.
 *
 * frontend/NBInputManager.m in C: the keys, the engine servers
 * (PROTOCOL.md), the settings (~/Library/Preferences/
 * org.nextbsd.NBInputMethod.plist) and the learning
 * (~/Library/NBIME/learning.plist) of the GNUstep applications. A
 * toolkit's input method (gtk/im-nbime.c, qt/nbime-qt.cpp) gives it the
 * keys and shows what it asks for: the preedit, the candidates, the text
 * committed.
 *
 * Japanese input on or off is one setting for the whole application, as
 * in the GNUstep applications; the tray (nextspace-tray) shows it and
 * switches it (/tmp/nbime-<uid>/, see PROTOCOL.md).
 */
#ifndef NBIME_CORE_H
#define NBIME_CORE_H
#include <glib.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NBCore NBCore;

/* A part of the preedit: bytes start..end, underlined; the focused
   one is the clause being converted. */
typedef struct {
  guint start, end;
  gboolean focused;
} NBSpan;

typedef struct {
  /* The preedit: text (never NULL, "" when none), its parts and the
     caret, in characters. */
  void (*preedit)(void *host, const char *text, const NBSpan *spans, int n_spans, int caret);
  void (*commit)(void *host, const char *text);
  /* The candidate window: preedit when the application shows none of
     its own (else NULL), cands (char *) when the list is open (else
     NULL), selected the one chosen. Neither: hide it. */
  void (*panel)(void *host, const char *preedit, GPtrArray *cands, int selected);
  /* The text before the caret (newly allocated), or NULL. */
  char *(*text_before_caret)(void *host);
} NBCoreHost;

/* Modifiers of a key. */
enum { NB_SHIFT = 1, NB_CONTROL = 2, NB_ALT = 4, NB_COMMAND = 8 };

typedef struct {
  guint keysym;		/* X keysym (GDK keyval) */
  guint mods;		/* NB_SHIFT... */
  guint32 time;		/* ms */
  gboolean press;
  gboolean is_modifier;	/* Shift, Control, Super... */
} NBKey;

/* What nb_core_key did with a key. */
enum {
  NB_KEY_USED = 1,	/* the application doesn't see it */
  NB_KEY_PASS = 0,	/* not ours: the toolkit's own handling (compose) */
  NB_KEY_APP = -1	/* not ours, straight to the application */
};

NBCore *nb_core_new(const NBCoreHost *host_ops, void *host);
void nb_core_free(NBCore *c);

int nb_core_key(NBCore *c, const NBKey *key);
gboolean nb_core_idle(NBCore *c);
void nb_core_set_use_preedit(NBCore *c, gboolean use);
gboolean nb_core_uses_preedit(NBCore *c);

/* The application's focus: the context with it tells its state to the
   tray. */
void nb_core_focus_in(NBCore *c);
void nb_core_focus_out(NBCore *c);
/* What was typed goes in (the caret moved, a click). */
void nb_core_commit_all(NBCore *c);

/* The application's name, for the tray and the log. */
void nb_core_set_app_name(const char *name);

/* The tray's requests: the socket (the first call opens it; -1 after,
   or when it can't), which the toolkit watches, calling
   nb_core_control_input() when it can be read. */
int nb_core_open_control(const char *kind);
void nb_core_control_input(int fd);

void nb_core_log(const char *fmt, ...) G_GNUC_PRINTF(1, 2);

#ifdef __cplusplus
}
#endif
#endif
