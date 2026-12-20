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

/* An application: Japanese input on or off, the context with the
   focus, and the tray's requests. An input method inside the
   application (GTK, Qt) uses the process's own (nb_core_new); the XIM
   server makes one for each client (nb_app_new, nb_core_new_in_app),
   id being the client's pid as the tray knows it. */
typedef struct NBApp NBApp;

/* A part of the preedit: bytes start..end, underlined; the focused
   one is the clause being converted. */
typedef struct {
  guint start, end;
  gboolean focused;
} NBSpan;

/* What the candidate window shows (NBCoreHost.panel_full). Nothing
   (no preedit, no candidates, no badge): hide it. */
typedef struct NBPanel {
  const char *preedit;	/* as panel()'s */
  GPtrArray *cands;	/* char *, or NULL */
  GPtrArray *notes;	/* char * for each candidate ("" none), or NULL */
  int selected;		/* the one chosen, -1 none (suggestions) */
  gboolean suggestions;	/* while typing: not numbered, Tab chooses */
  const char *badge;	/* Mozlumi's "補正：...", or NULL */
} NBPanel;

/* The colour of Mozlumi's typo fixes (its typo_candidate_color). */
#define NB_TYPO_COLOR "#8e5cc4"
/* At most this many candidates at a time. */
#define NB_MAX_SHOWN 9

/* For the windows drawn with Pango: candidate i as a row ("1  東京  補正",
   the suggestions without the number), the badge, the line under the
   suggestions ("Tab で選択"); NULL when none. */
char *nb_panel_row_markup(const NBPanel *p, int i);
char *nb_panel_badge_markup(const NBPanel *p);
const char *nb_panel_footer(const NBPanel *p);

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
  /* The candidate window with the notes of the candidates, the
     suggestions while typing and Mozlumi's badge (NBPanel). A host
     without it gets panel(), the notes after the candidates. */
  void (*panel_full)(void *host, const struct NBPanel *panel);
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

/* An application of its own (the XIM server's clients). */
NBApp *nb_app_new(int id, const char *name);
void nb_app_free(NBApp *a);
void nb_app_set_name(NBApp *a, const char *name);
int nb_app_id(NBApp *a);
gboolean nb_app_enabled(NBApp *a);
/* Japanese input on or off, as known from before (the XIM server's
   conversion started again). */
void nb_app_set_enabled(NBApp *a, gboolean flag);
/* Its socket for the tray (<kind>-<id>.sock; -1 when it can't): read
   it with nb_app_control_input(). nb_app_free closes it. */
int nb_app_open_control(NBApp *a, const char *kind);
void nb_app_control_input(NBApp *a, int fd);
NBCore *nb_core_new_in_app(NBApp *a, const NBCoreHost *host_ops, void *host);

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
