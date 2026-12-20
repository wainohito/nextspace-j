/* nbcore.c: NBInputMethod's conversion, for any toolkit (nbcore.h).
 * Was the body of gtk/im-nbime.c. */
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>
#include <glib/gstdio.h>
#include "nbcore.h"
#include "plist.h"
#include "romaji.h"
#include "engine.h"
#define LEFT_CONTEXT_LENGTH 40
#define MAX_SHOWN NB_MAX_SHOWN
#define MAX_LEARNED 5000
#define TAP_TIME 600		/* ms: a Command key let go sooner is a tap */

typedef enum { ST_IDLE, ST_COMPOSING, ST_CONVERTING } State;
typedef enum { F_NONE, F_HIRAGANA, F_KATAKANA, F_HALF_KATAKANA, F_FULL_ALNUM, F_HALF_ALNUM } Form;

/* X keysyms used here (GDK keyvals are the same). */
enum {
  XK_space = 0x20, XK_BackSpace = 0xff08, XK_Tab = 0xff09, XK_Return = 0xff0d,
  XK_Escape = 0xff1b, XK_Kanji = 0xff21, XK_Muhenkan = 0xff22, XK_Henkan = 0xff23,
  XK_Hiragana = 0xff25, XK_Katakana = 0xff26, XK_Hiragana_Katakana = 0xff27,
  XK_Zenkaku_Hankaku = 0xff2a, XK_Kana_Shift = 0xff2e, XK_Eisu_Shift = 0xff2f,
  XK_Eisu_toggle = 0xff30, XK_Hangul = 0xff31, XK_Hangul_Hanja = 0xff34,
  XK_Left = 0xff51, XK_Up = 0xff52, XK_Right = 0xff53, XK_Down = 0xff54,
  XK_KP_Space = 0xff80, XK_KP_Tab = 0xff89, XK_KP_Enter = 0xff8d,
  XK_KP_Left = 0xff96, XK_KP_Up = 0xff97, XK_KP_Right = 0xff98, XK_KP_Down = 0xff99,
  XK_KP_Multiply = 0xffaa, XK_KP_Add = 0xffab, XK_KP_Separator = 0xffac,
  XK_KP_Subtract = 0xffad, XK_KP_Decimal = 0xffae, XK_KP_Divide = 0xffaf,
  XK_KP_0 = 0xffb0, XK_KP_9 = 0xffb9, XK_KP_Equal = 0xffbd,
  XK_F6 = 0xffc3, XK_F7, XK_F8, XK_F9, XK_F10,
  XK_Meta_L = 0xffe7, XK_Meta_R = 0xffe8, XK_Super_L = 0xffeb, XK_Super_R = 0xffec,
  XK_ISO_Left_Tab = 0xfe20
};

/* Keys as NSEvent gives them, so the logic reads as NBInputManager's. */
enum {
  K_UP = 0xF700, K_DOWN, K_LEFT, K_RIGHT,
  K_F6 = 0xF709, K_F7, K_F8, K_F9, K_F10,
  K_ENTER = 0x03, K_TAB = 0x09, K_RETURN = 0x0d, K_ESCAPE = 0x1b, K_DELETE = 0x7f
};

static char *app_name;

void
nb_core_set_app_name(const char *name)
{
  if (name != NULL && *name && (app_name == NULL || strcmp(app_name, name) != 0))
    {
      g_free(app_name);
      app_name = g_strdup(name);
    }
}

static const char *
the_app_name(void)
{
  return app_name ? app_name : (g_get_prgname() ? g_get_prgname() : "?");
}

void
nb_core_log(const char *fmt, ...)
{
  static int on = -1;
  if (on < 0)
    on = g_getenv("NBIME_DEBUG") != NULL;
  if (!on)
    return;
  va_list ap;
  va_start(ap, fmt);
  char *s = g_strdup_vprintf(fmt, ap);
  va_end(ap);
  char *path = g_build_filename(g_get_home_dir(), "Library/Logs/NBInputMethod.log", NULL);
  FILE *f = fopen(path, "a");
  if (f != NULL)
    {
      fprintf(f, "[%s %d] %s\n", the_app_name(), (int)getpid(), s);
      fclose(f);
    }
  g_free(path);
  g_free(s);
}
#define nblog nb_core_log
/* ------------------------------------------------------------------ */
/* Settings and learning, shared with the GNUstep applications          */

typedef struct {
  char *engine;
  int punctuation;
  gboolean full_width_space, start_in_japanese, command_tap, learning;
  char *toggle_key;
  /* Mozlumi's typo fixes (as its own settings; Mozc has none) and the
     suggestions while typing (v4) */
  int suggest_count;		/* 0: none */
  gboolean typo, typo_suggest, typo_convert, typo_enter, typo_learn;
  int typo_strength;		/* 0 normal, 1 strong, 2 weak */
} Settings;

static Settings settings;
static struct timespec settings_mtime;
static gboolean settings_loaded;

static gboolean
mtime_changed(const char *path, struct timespec *last, gboolean loaded)
{
  struct stat st;
  struct timespec m = { 0, 0 };
  if (stat(path, &st) == 0)
    m = st.st_mtim;
  gboolean changed = !loaded || m.tv_sec != last->tv_sec || m.tv_nsec != last->tv_nsec;
  *last = m;
  return changed;
}

static void
load_settings(void)
{
  char *path = g_build_filename(g_get_home_dir(), "Library/Preferences",
				"org.nextbsd.NBInputMethod.plist", NULL);
  if (mtime_changed(path, &settings_mtime, settings_loaded))
    {
      PNode *d = pl_read_file(path);
      const char *s;
      g_free(settings.engine);
      g_free(settings.toggle_key);
      s = pl_string(pl_get(d, "Engine"));
      if (g_getenv("NBIME_ENGINE") != NULL)	/* for tests */
	s = g_getenv("NBIME_ENGINE");
      settings.engine = g_strdup(s ? s : "mozc");
      settings.punctuation = (int)pl_number(pl_get(d, "Punctuation"), 0);
      settings.full_width_space = pl_number(pl_get(d, "FullWidthSpace"), 1) != 0;
      settings.start_in_japanese = pl_number(pl_get(d, "StartInJapanese"), 0) != 0;
      settings.command_tap = pl_number(pl_get(d, "CommandTap"), 1) != 0;
      settings.learning = pl_number(pl_get(d, "Learning"), 1) != 0;
      s = pl_string(pl_get(d, "ToggleKey"));
      settings.toggle_key = g_strdup(s ? s : "ctrl-space");
      settings.suggest_count = (int)pl_number(pl_get(d, "SuggestCount"), 3);
      settings.typo = pl_number(pl_get(d, "TypoCorrection"), 1) != 0;
      settings.typo_suggest = pl_number(pl_get(d, "TypoSuggest"), 1) != 0;
      settings.typo_convert = pl_number(pl_get(d, "TypoConvert"), 1) != 0;
      settings.typo_enter = pl_number(pl_get(d, "TypoEnter"), 1) != 0;
      settings.typo_learn = pl_number(pl_get(d, "TypoLearn"), 1) != 0;
      settings.typo_strength = (int)pl_number(pl_get(d, "TypoStrength"), 0);
      char *o = g_strdup_printf("typo=%d\ttypo_suggest=%d\ttypo_convert=%d\ttypo_enter=%d\t"
				"typo_learn=%d\ttypo_strength=%d\tsuggest=%d\tlearn=%d",
				settings.typo, settings.typo_suggest, settings.typo_convert,
				settings.typo_enter, settings.typo_learn && settings.learning,
				settings.typo_strength, settings.suggest_count, settings.learning);
      engine_set_options(o);
      g_free(o);
      /* NBIMEPunctuation: 0 、。 1 ，． 2 ，。 3 、． */
      int p = settings.punctuation;
      romaji_set_punctuation((p == 1 || p == 2) ? "，" : "、", (p == 1 || p == 3) ? "．" : "。");
      pl_free(d);
      settings_loaded = TRUE;
      nblog("settings: engine %s", settings.engine);
    }
  g_free(path);
}

static PNode *learned;		/* reading -> (word, last used) */
static struct timespec learned_mtime;
static gboolean learned_loaded;

static char *
learning_path(void)
{
  return g_build_filename(g_get_home_dir(), "Library/NBIME/learning.plist", NULL);
}

/* Another application may have learned: read the file again when it
   changed. */
static void
sync_learning(void)
{
  char *path = learning_path();
  if (mtime_changed(path, &learned_mtime, learned_loaded))
    {
      pl_free(learned);
      learned = pl_read_file(path);
      if (learned == NULL || learned->type != P_DICT)
	{
	  pl_free(learned);
	  learned = pl_new_dict();
	}
      learned_loaded = TRUE;
    }
  g_free(path);
}

static const char *
learned_word(const char *reading)
{
  if (!settings.learning || !*reading)
    return NULL;
  sync_learning();
  PNode *e = pl_get(learned, reading);
  if (e == NULL || e->type != P_ARRAY || e->items->len == 0)
    return NULL;
  return pl_string(g_ptr_array_index(e->items, 0));
}

static double
last_use(PNode *e)
{
  return (e->type == P_ARRAY && e->items->len > 1)
    ? pl_number(g_ptr_array_index(e->items, 1), 0) : 0;
}

static void
learn(const char *word, const char *reading)
{
  if (!settings.learning || !*reading || !*word)
    return;
  sync_learning();
  PNode *e = pl_new_array();
  g_ptr_array_add(e->items, pl_new_string(word));
  /* seconds since 2001, as NSDate's reference date */
  g_ptr_array_add(e->items, pl_new_number(g_get_real_time() / 1e6 - 978307200.0));
  pl_dict_set(learned, reading, e);
  while (learned->items->len / 2 > MAX_LEARNED)
    {
      guint oldest = 0;
      for (guint i = 2; i + 1 < learned->items->len; i += 2)
	if (last_use(g_ptr_array_index(learned->items, i + 1))
	    < last_use(g_ptr_array_index(learned->items, oldest + 1)))
	  oldest = i;
      pl_dict_remove_index(learned, oldest);
    }
  char *path = learning_path();
  pl_write_file(path, learned);
  mtime_changed(path, &learned_mtime, TRUE);
  g_free(path);
}
/* ------------------------------------------------------------------ */
/* The context                                                          */

struct NBCore {
  NBApp *app;
  const NBCoreHost *ops;
  void *host;
  gboolean use_preedit;

  State state;
  Romaji *romaji;
  GPtrArray *segs;		/* Seg, while converting */
  int focus;			/* the segment worked on */
  gboolean show_list;
  Form last_form;
  int form_step;
  gboolean alpha_run;		/* a capital letter: the rest as typed */
  char *context;		/* text before the composition */
  /* v4: the engine's session (nbime-mozc, nbime-mozlumi) */
  gboolean live;		/* it has this composition */
  char *live_keys;		/* the keys it converted */
  GPtrArray *suggs;		/* Suggestion, while typing */
  int sugg_index;		/* the one chosen with Tab, -1 */
  char *hint;			/* Mozlumi's badge for the conversion */
  GPtrArray *split;		/* the segments a fix of them all replaced */
  gboolean from_enter;		/* the fixes Enter showed: Esc, the reading */
};
typedef NBCore NBIMContext;

/* Japanese input on or off: one setting for the whole application, as
   in the GNUstep applications. An input method inside the application
   (GTK, Qt) has one NBApp, the process; the XIM server one for each
   client it serves. */
struct NBApp {
  int id;			/* the pid the tray knows it by */
  char *name;
  gboolean enabled, enabled_set;
  NBIMContext *focused;		/* its context with the focus, if any */
  char *control_path;
  int control_fd;
};
static NBApp process_app = { 0, NULL, FALSE, FALSE, NULL, NULL, -1 };
static void commit_all(NBIMContext *c);

static NBApp *
the_process_app(void)
{
  if (process_app.id == 0)
    process_app.id = (int)getpid();
  return &process_app;
}

/* -- the tray's input menu ---------------------------------------
   The menu extra (menuextra/) shows the mode of the application in
   front. GNUstep applications tell it with distributed notifications;
   here, datagrams on /tmp/nbime-<uid>/menu.sock:
     STATE <TAB> pid <TAB> enabled <TAB> active <TAB> name
   and it asks back on /tmp/nbime-<uid>/<kind>-<pid>.sock:
     ENABLE <TAB> 0|1      QUERY                                       */

static char *
nbime_tmp(const char *name)
{
  char *dir = g_strdup_printf("/tmp/nbime-%u", (unsigned)getuid());
  g_mkdir(dir, 0700);
  char *p = g_build_filename(dir, name, NULL);
  g_free(dir);
  return p;
}

static const char *
app_display_name(NBApp *a)
{
  return (a != &process_app && a->name != NULL) ? a->name : the_app_name();
}

static void
report_state(NBApp *a, gboolean active)
{
  static int fd = -1;
  if (fd < 0)
    fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  if (fd < 0)
    return;
  struct sockaddr_un sa;
  memset(&sa, 0, sizeof sa);
  sa.sun_family = AF_UNIX;
  char *p = nbime_tmp("menu.sock");
  g_strlcpy(sa.sun_path, p, sizeof sa.sun_path);
  g_free(p);
  char *msg = g_strdup_printf("STATE\t%d\t%d\t%d\t%s", a->id, a->enabled ? 1 : 0,
			      active ? 1 : 0, app_display_name(a));
  sendto(fd, msg, strlen(msg), 0, (struct sockaddr *)&sa, sizeof sa);
  g_free(msg);
}

static void
start_state(NBApp *a)
{
  load_settings();
  if (!a->enabled_set)
    {
      a->enabled = settings.start_in_japanese;
      a->enabled_set = TRUE;
    }
}

static void
set_enabled(NBIMContext *c, gboolean flag)
{
  NBApp *a = c->app;
  if (flag == a->enabled)
    return;
  if (!flag)
    commit_all(c);
  a->enabled = flag;
  nblog("mode %s (%s)", flag ? "Japanese" : "direct", app_display_name(a));
  report_state(a, TRUE);
}

static void
app_set_enabled(NBApp *a, gboolean flag)
{
  a->enabled_set = TRUE;
  if (a->focused != NULL)
    set_enabled(a->focused, flag);
  else
    a->enabled = flag;
}

NBApp *
nb_app_new(int id, const char *name)
{
  NBApp *a = g_new0(NBApp, 1);
  a->id = id;
  a->name = g_strdup(name);
  a->control_fd = -1;
  return a;
}

void
nb_app_free(NBApp *a)
{
  if (a == NULL || a == &process_app)
    return;
  if (a->focused != NULL)
    report_state(a, FALSE);
  if (a->control_path != NULL)
    unlink(a->control_path);
  if (a->control_fd >= 0)
    close(a->control_fd);
  g_free(a->control_path);
  g_free(a->name);
  g_free(a);
}

void
nb_app_set_name(NBApp *a, const char *name)
{
  if (a == &process_app)
    {
      nb_core_set_app_name(name);
      return;
    }
  if (name != NULL && *name)
    {
      g_free(a->name);
      a->name = g_strdup(name);
    }
}

int
nb_app_id(NBApp *a)
{
  return a->id;
}

void
nb_app_set_enabled(NBApp *a, gboolean flag)
{
  app_set_enabled(a, flag);
}

gboolean
nb_app_enabled(NBApp *a)
{
  start_state(a);
  return a->enabled;
}

void
nb_app_control_input(NBApp *a, int fd)
{
  char buf[256];
  ssize_t n = recv(fd, buf, sizeof buf - 1, 0);
  if (n <= 0)
    return;
  buf[n] = 0;
  if (g_str_has_prefix(buf, "ENABLE\t"))
    {
      app_set_enabled(a, buf[7] == '1');
      report_state(a, a->focused != NULL);
    }
  else if (g_str_has_prefix(buf, "QUERY") && a->focused != NULL)
    report_state(a, TRUE);
}

void
nb_core_control_input(int fd)
{
  nb_app_control_input(the_process_app(), fd);
}

static void
remove_control(void)
{
  if (process_app.control_path)
    unlink(process_app.control_path);
}

int
nb_app_open_control(NBApp *a, const char *kind)
{
  if (a->control_path != NULL)
    return -1;
  char name[64];
  snprintf(name, sizeof name, "%s-%d.sock", kind, a->id);
  a->control_path = nbime_tmp(name);
  int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  struct sockaddr_un sa;
  memset(&sa, 0, sizeof sa);
  sa.sun_family = AF_UNIX;
  g_strlcpy(sa.sun_path, a->control_path, sizeof sa.sun_path);
  unlink(a->control_path);
  if (fd < 0 || bind(fd, (struct sockaddr *)&sa, sizeof sa) != 0)
    {
      if (fd >= 0)
	close(fd);
      return -1;
    }
  a->control_fd = fd;
  return fd;
}

int
nb_core_open_control(const char *kind)
{
  NBApp *a = the_process_app();
  if (a->control_path != NULL)
    return -1;
  int fd = nb_app_open_control(a, kind);
  if (fd >= 0)
    atexit(remove_control);
  return fd;
}
/* -- preedit -------------------------------------------------------- */

static void
set_preedit(NBIMContext *c, const char *text, GArray *spans, int caret)
{
  c->ops->preedit(c->host, text ? text : "", spans ? (NBSpan *)spans->data : NULL,
		  spans ? (int)spans->len : 0, caret);
  if (spans)
    g_array_unref(spans);
}

static void
panel_hide(NBIMContext *c)
{
  if (c->ops->panel_full)
    {
      NBPanel none = { NULL, NULL, NULL, -1, FALSE, NULL };
      c->ops->panel_full(c->host, &none);
    }
  else
    c->ops->panel(c->host, NULL, NULL, 0);
}

char *
nb_panel_row_markup(const NBPanel *p, int i)
{
  if (p->cands == NULL || i < 0 || i >= (int)p->cands->len)
    return NULL;
  const char *note = p->notes && i < (int)p->notes->len ? g_ptr_array_index(p->notes, i) : "";
  gboolean sel = i == p->selected;
  GString *m = g_string_new(NULL);
  if (!p->suggestions)
    g_string_append_printf(m, "%d  ", i % NB_MAX_SHOWN + 1);
  char *v = g_markup_escape_text(g_ptr_array_index(p->cands, i), -1);
  g_string_append(m, v);
  g_free(v);
  if (*note)
    {
      gboolean typo = strcmp(note, "補正") == 0;
      char *n = g_markup_escape_text(note, -1);
      g_string_append_printf(m, "  <span size=\"smaller\" foreground=\"%s\">%s</span>",
			     typo ? (sel ? "#eadcff" : NB_TYPO_COLOR) : (sel ? "#e0e0e0" : "#808080"), n);
      g_free(n);
    }
  return g_string_free(m, FALSE);
}

char *
nb_panel_badge_markup(const NBPanel *p)
{
  if (p->badge == NULL || !*p->badge)
    return NULL;
  char *b = g_markup_escape_text(p->badge, -1);
  char *m = g_strdup_printf("<span background=\"" NB_TYPO_COLOR "\" foreground=\"#ffffff\"> %s </span>", b);
  g_free(b);
  return m;
}

const char *
nb_panel_footer(const NBPanel *p)
{
  return p->suggestions && p->cands && p->cands->len > 0 ? "Tab で選択" : NULL;
}

/* The window as the host can show it: without panel_full the notes go
   after the candidates and the badge on its own line. */
static void
show_panel(NBIMContext *c, const NBPanel *p)
{
  if (c->ops->panel_full)
    {
      c->ops->panel_full(c->host, p);
      return;
    }
  GPtrArray *list = NULL;
  if (p->cands || p->badge)
    {
      list = g_ptr_array_new_with_free_func(g_free);
      for (guint i = 0; p->cands && i < p->cands->len; i++)
	{
	  const char *note = p->notes && i < p->notes->len ? g_ptr_array_index(p->notes, i) : "";
	  g_ptr_array_add(list, *note ? g_strdup_printf("%s　%s", (char *)g_ptr_array_index(p->cands, i), note)
			  : g_strdup(g_ptr_array_index(p->cands, i)));
	}
      if (p->badge)
	g_ptr_array_add(list, g_strdup(p->badge));
    }
  c->ops->panel(c->host, p->preedit, list, p->selected < 0 ? 0 : p->selected);
  if (list)
    g_ptr_array_unref(list);
}

static void
add_span(GArray *l, guint start, guint end, gboolean focused)
{
  NBSpan s = { start, end, focused };
  g_array_append_val(l, s);
}

static void
refresh(NBIMContext *c)
{
  if (c->state == ST_IDLE)
    {
      set_preedit(c, "", NULL, 0);
      panel_hide(c);
      return;
    }
  GString *s = g_string_new(NULL);
  GArray *attrs = g_array_new(FALSE, FALSE, sizeof(NBSpan));
  int caret;
  if (c->state == ST_COMPOSING && c->suggs && c->sugg_index >= 0)
    {
      /* A suggestion chosen: it, as a conversion */
      g_string_append(s, ((Suggestion *)g_ptr_array_index(c->suggs, c->sugg_index))->value);
      add_span(attrs, 0, s->len, TRUE);
      caret = g_utf8_strlen(s->str, -1);
    }
  else if (c->state == ST_COMPOSING)
    {
      char *d = romaji_display(c->romaji);
      g_string_append(s, d);
      g_free(d);
      add_span(attrs, 0, s->len, FALSE);
      caret = g_utf8_strlen(s->str, -1);
    }
  else
    {
      caret = 0;
      for (int i = 0; i < (int)c->segs->len; i++)
	{
	  guint start = s->len;
	  g_string_append(s, seg_text(g_ptr_array_index(c->segs, i)));
	  add_span(attrs, start, s->len, i == c->focus);
	  if (i == c->focus)
	    caret = g_utf8_strlen(s->str, -1);
	}
    }
  NBPanel p = { c->use_preedit ? NULL : s->str, NULL, NULL, 0, FALSE, NULL };
  GPtrArray *values = NULL;
  char *badge = NULL;
  if (c->state == ST_CONVERTING && c->show_list)
    {
      Seg *seg = g_ptr_array_index(c->segs, c->focus);
      p.cands = seg->cands;
      p.notes = seg->notes;
      p.selected = seg->index;
    }
  else if (c->state == ST_COMPOSING && c->suggs && c->suggs->len > 0)
    {
      values = g_ptr_array_new();
      p.notes = g_ptr_array_new();
      for (guint i = 0; i < c->suggs->len; i++)
	{
	  Suggestion *g = g_ptr_array_index(c->suggs, i);
	  g_ptr_array_add(values, g->value);
	  g_ptr_array_add(p.notes, g->note);
	}
      p.cands = values;
      p.selected = c->sugg_index;
      p.suggestions = TRUE;
    }
  /* Mozlumi's badge, while a fix it offers is not the one chosen. */
  if (c->state == ST_CONVERTING && c->hint != NULL)
    {
      Seg *s0 = g_ptr_array_index(c->segs, 0);
      if (strcmp(seg_note(s0, s0->index), "補正") != 0)
	p.badge = badge = g_strconcat("補正：", c->hint, NULL);
    }
  set_preedit(c, s->str, attrs, caret);
  show_panel(c, &p);
  g_free(badge);
  if (values)
    {
      g_ptr_array_unref(values);
      g_ptr_array_unref(p.notes);
    }
  g_string_free(s, TRUE);
}

/* -- commit and cancel ---------------------------------------------- */

static void
clear_suggestions(NBIMContext *c)
{
  if (c->suggs)
    g_ptr_array_unref(c->suggs);
  c->suggs = NULL;
  c->sugg_index = -1;
}

/* The conversion's own state: its badge and the segments a fix replaced. */
static void
clear_conversion(NBIMContext *c)
{
  g_clear_pointer(&c->hint, g_free);
  if (c->split)
    g_ptr_array_unref(c->split);
  c->split = NULL;
  c->from_enter = FALSE;
}

static void
reset_state(NBIMContext *c)
{
  romaji_reset(c->romaji);
  clear_suggestions(c);
  clear_conversion(c);
  c->live = FALSE;
  g_clear_pointer(&c->live_keys, g_free);
  if (c->segs)
    g_ptr_array_unref(c->segs);
  c->segs = NULL;
  c->focus = 0;
  c->show_list = FALSE;
  c->last_form = F_NONE;
  c->state = ST_IDLE;
  c->alpha_run = FALSE;
  g_free(c->context);
  c->context = NULL;
  panel_hide(c);
}

/* The preedit goes first, as GTK's own method does: an entry lays the
   committed text out with the preedit it still has otherwise. */
static void
commit_string(NBIMContext *c, const char *s)
{
  char *text = g_strdup(s);
  reset_state(c);
  set_preedit(c, "", NULL, 0);
  if (text != NULL && *text)
    {
      nblog("commit \"%s\"", text);
      c->ops->commit(c->host, text);
    }
  g_free(text);
}

static char *
converted_string(NBIMContext *c)
{
  GString *s = g_string_new(NULL);
  for (guint i = 0; c->segs && i < c->segs->len; i++)
    g_string_append(s, seg_text(g_ptr_array_index(c->segs, i)));
  return g_string_free(s, FALSE);
}

/* Commits the conversion, learning the candidates the user picked (not
   the first one offered) for their readings. */
/* The keys the engine's session gets (v4): the romaji as typed, when
   Mozc reads them as the IME does (letters, digits, "-"; "," and "."
   with the punctuation 、。, Mozc's). NULL: none. */
static char *
session_keys(NBIMContext *c)
{
  if (!engine_has_session(settings.engine))
    return NULL;
  char *keys = romaji_raw(c->romaji);
  const char *ok = settings.punctuation == 0
    ? "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-,."
    : "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-";
  if (*keys == 0 || strspn(keys, ok) != strlen(keys))
    g_clear_pointer(&keys, g_free);
  return keys;
}

/* What the engine's session is told of a commit (v4), so that Mozc
   learns it and Mozlumi the typo fixes chosen: made before the commit,
   sent after it (the application gets the text first). */
typedef struct {
  char *context, *keys, *how, *arg;
  GPtrArray *values;
} Tell;

static void
send_tell(Tell *t)
{
  if (t == NULL)
    return;
  engine_commit(settings.engine, t->context, t->keys, t->how, t->arg, t->values);
  g_free(t->context);
  g_free(t->keys);
  g_free(t->how);
  g_free(t->arg);
  if (t->values)
    g_ptr_array_unref(t->values);
  g_free(t);
}

static Tell *
tell_conversion(NBIMContext *c)
{
  if (!c->live || c->live_keys == NULL)
    return NULL;
  Tell *t = g_new0(Tell, 1);
  t->context = g_strdup(c->context);
  t->keys = g_strdup(c->live_keys);
  Seg *s0 = g_ptr_array_index(c->segs, 0);
  int id = seg_id(s0, s0->index);
  if (c->segs->len == 1 && id >= 0)
    {
      t->how = g_strdup("C");
      t->arg = g_strdup_printf("%d", id);
    }
  else
    {
      GString *lens = g_string_new(NULL);
      t->values = g_ptr_array_new_with_free_func(g_free);
      for (guint i = 0; i < c->segs->len; i++)
	{
	  Seg *seg = g_ptr_array_index(c->segs, i);
	  g_string_append_printf(lens, "%s%ld", i ? "," : "", g_utf8_strlen(seg->reading, -1));
	  g_ptr_array_add(t->values, g_strdup(seg_text(seg)));
	}
      t->how = g_strdup("S");
      t->arg = g_string_free(lens, FALSE);
    }
  c->live = FALSE;
  return t;
}

/* The composition committed as it is (sent after the commit), or thrown
   away (now). */
static Tell *
tell_composition(NBIMContext *c, gboolean committed)
{
  if (!c->live)
    return NULL;
  c->live = FALSE;
  char *keys = session_keys(c);
  if (!committed || keys == NULL)
    {
      engine_cancel(settings.engine);
      g_free(keys);
      return NULL;
    }
  Tell *t = g_new0(Tell, 1);
  t->context = g_strdup(c->context);
  t->keys = keys;
  t->how = g_strdup("K");
  return t;
}

static void
commit_conversion(NBIMContext *c)
{
  for (guint i = 0; i < c->segs->len; i++)
    {
      Seg *seg = g_ptr_array_index(c->segs, i);
      /* Mozlumi's fixes are its own to learn. */
      if (seg->index != 0 && seg->index != seg->form_index
	  && !*seg_note(seg, seg->index)
	  && strcmp(seg_text(seg), seg->reading) != 0)
	learn(seg_text(seg), seg->reading);
    }
  Tell *t = tell_conversion(c);
  char *s = converted_string(c);
  commit_string(c, s);
  g_free(s);
  send_tell(t);
}

static void
commit_suggestion(NBIMContext *c)
{
  Suggestion *g = g_ptr_array_index(c->suggs, c->sugg_index);
  char *keys = session_keys(c);
  Tell *t = NULL;
  if (keys != NULL)
    {
      t = g_new0(Tell, 1);
      t->context = g_strdup(c->context);
      t->keys = keys;
      t->how = g_strdup("P");
      t->arg = g_strdup_printf("%d", c->sugg_index);
    }
  c->live = FALSE;
  char *v = g_strdup(g->value);
  commit_string(c, v);
  g_free(v);
  send_tell(t);
}

static void
commit_all(NBIMContext *c)
{
  if (c->state == ST_CONVERTING)
    commit_conversion(c);
  else if (c->state == ST_COMPOSING && c->suggs && c->sugg_index >= 0)
    commit_suggestion(c);
  else if (c->state == ST_COMPOSING)
    {
      Tell *t = tell_composition(c, TRUE);
      romaji_flush(c->romaji);
      char *k = romaji_kana(c->romaji);
      commit_string(c, k);
      g_free(k);
      send_tell(t);
    }
}

static void
cancel(NBIMContext *c)
{
  tell_composition(c, FALSE);
  reset_state(c);
  set_preedit(c, "", NULL, 0);
}

static void
back_to_reading(NBIMContext *c)
{
  clear_conversion(c);
  if (c->segs)
    g_ptr_array_unref(c->segs);
  c->segs = NULL;
  c->show_list = FALSE;
  c->last_form = F_NONE;
  c->state = ST_COMPOSING;
  refresh(c);
}

/* -- conversion ----------------------------------------------------- */

static char *
last_chars(const char *s, int n)
{
  glong len = g_utf8_strlen(s, -1);
  return g_strdup(len > n ? g_utf8_offset_to_pointer(s, len - n) : s);
}

static char *
text_before_caret(NBIMContext *c)
{
  char *before = c->ops->text_before_caret ? c->ops->text_before_caret(c->host) : NULL;
  if (before == NULL)
    return g_strdup("");
  char *r = last_chars(before, LEFT_CONTEXT_LENGTH);
  g_free(before);
  return r;
}

static void
begin(NBIMContext *c)
{
  g_free(c->context);
  c->context = text_before_caret(c);
  c->state = ST_COMPOSING;
}

static char *
context_before_segment(NBIMContext *c, int i)
{
  GString *s = g_string_new(c->context ? c->context : "");
  for (int k = 0; k < i && c->segs && k < (int)c->segs->len; k++)
    g_string_append(s, seg_text(g_ptr_array_index(c->segs, k)));
  char *r = last_chars(s->str, LEFT_CONTEXT_LENGTH);
  g_string_free(s, TRUE);
  return r;
}

static Seg *
fallback_segment(const char *reading)
{
  Seg *s = seg_new(reading);
  seg_add(s, reading);
  char *kata = kana_to_katakana(reading);
  seg_add(s, kata);
  g_free(kata);
  s->complete = TRUE;
  return s;
}

/* The engine read the keys otherwise than the IME (a typo fixed): its
   reading is the one (not when only the width of letters and digits
   differs: Mozc's are full width, the IME's half). */
static void
take_reading(NBIMContext *c, GPtrArray *segs, const char *kana)
{
  GString *fixed = g_string_new(NULL);
  for (guint i = 0; i < segs->len; i++)
    g_string_append(fixed, ((Seg *)g_ptr_array_index(segs, i))->reading);
  char *a = ascii_to_fullwidth(fixed->str), *b = ascii_to_fullwidth(kana);
  if (strcmp(a, b) != 0)
    {
      nblog("reading fixed: %s -> %s", kana, fixed->str);
      romaji_set_kana(c->romaji, fixed->str);
    }
  g_free(a);
  g_free(b);
  g_string_free(fixed, TRUE);
}

/* What the user chose for a reading before comes first (not before a fix
   Mozlumi made the first candidate). */
static void
put_learned_first(GPtrArray *segs)
{
  for (guint i = 0; i < segs->len; i++)
    {
      Seg *seg = g_ptr_array_index(segs, i);
      const char *w = learned_word(seg->reading);
      if (w == NULL || *seg_note(seg, seg->index)
	  || (seg->cands->len > 0 && strcmp(g_ptr_array_index(seg->cands, 0), w) == 0))
	continue;
      char *word = g_strdup(w);
      int at = seg_find(seg, word);
      if (at >= 0)
	seg_remove(seg, at);
      seg_insert(seg, 0, word);
      g_free(word);
      seg->index = 0;
    }
}

/* Segments for kana from segment `from` on (those before stay), the
   first new one first_length characters long (0: the engine decides). */
static void
segment_from(NBIMContext *c, int from, const char *kana, int first_length)
{
  char *ctx = context_before_segment(c, from);
  gint64 t0 = g_get_monotonic_time();
  /* From the start of the reading the keys as typed go too (v3), when
     they are plain romaji (the IME's own capitals and punctuation styles
     differ from Mozc's). */
  char *romaji = NULL;
  if (from == 0 && first_length == 0)
    {
      romaji = romaji_raw(c->romaji);
      if (*romaji == 0 || strspn(romaji, "abcdefghijklmnopqrstuvwxyz-") != strlen(romaji))
	g_clear_pointer(&romaji, g_free);
    }
  GPtrArray *segs = engine_segments_romaji(settings.engine, kana, ctx, first_length, romaji);
  if (romaji != NULL && segs != NULL && segs->len > 0)
    take_reading(c, segs, kana);
  g_free(romaji);
  nblog("segment \"%s\" (context \"%s\", fixed %d) via %s: %d segments in %d ms",
	kana, ctx, first_length, settings.engine, segs ? (int)segs->len : 0,
	(int)((g_get_monotonic_time() - t0) / 1000));
  g_free(ctx);
  if (segs == NULL)
    {
      segs = g_ptr_array_new_with_free_func((GDestroyNotify)seg_free);
      g_ptr_array_add(segs, fallback_segment(kana));
    }
  put_learned_first(segs);
  GPtrArray *all = g_ptr_array_new_with_free_func((GDestroyNotify)seg_free);
  for (int i = 0; i < from && c->segs && i < (int)c->segs->len; i++)
    g_ptr_array_add(all, g_ptr_array_steal_index(c->segs, 0));
  for (guint i = 0; i < segs->len; i++)
    g_ptr_array_add(all, g_ptr_array_index(segs, i));
  g_ptr_array_set_free_func(segs, NULL);
  g_ptr_array_unref(segs);
  if (c->segs)
    g_ptr_array_unref(c->segs);
  c->segs = all;
}

/* A fix of every segment (Mozlumi's, the first segment's candidate
   that takes the place of them all) chosen: one segment, its reading;
   another chosen: the segments again. */
static void
apply_span(NBIMContext *c)
{
  if (c->focus != 0 || c->segs == NULL || c->segs->len == 0)
    return;
  Seg *s0 = g_ptr_array_index(c->segs, 0);
  GPtrArray *orig = c->split ? c->split : c->segs;
  int span = seg_span(s0, s0->index);
  if (span <= 1 || orig->len <= 1)
    {
      if (c->split == NULL)
	return;
      Seg *o0 = g_ptr_array_index(c->split, 0);
      o0->index = s0->index;
      g_ptr_array_unref(c->segs);
      c->segs = c->split;
      c->split = NULL;
      return;
    }
  const char *key = seg_key(s0, s0->index);
  GString *r = g_string_new(NULL);
  for (int i = 0; i < span && i < (int)orig->len; i++)
    g_string_append(r, ((Seg *)g_ptr_array_index(orig, i))->reading);
  Seg *m = seg_copy(s0);
  g_free(m->reading);
  m->reading = g_strdup(*key ? key : r->str);
  g_string_free(r, TRUE);
  GPtrArray *segs = g_ptr_array_new_with_free_func((GDestroyNotify)seg_free);
  g_ptr_array_add(segs, m);
  for (guint i = span; i < orig->len; i++)
    g_ptr_array_add(segs, seg_copy(g_ptr_array_index(orig, i)));
  if (c->split == NULL)
    c->split = c->segs;
  else
    g_ptr_array_unref(c->segs);
  c->segs = segs;
}

/* The conversion of the engine's session (v4 SPACE, ENTER). */
static void
take_conversion(NBIMContext *c, Conversion *v, const char *keys)
{
  clear_conversion(c);
  if (c->segs)
    g_ptr_array_unref(c->segs);
  c->segs = v->segs;
  v->segs = NULL;
  /* The reading stays as typed (Esc goes back to it, as in Mozlumi);
     the segments have Mozc's. */
  put_learned_first(c->segs);
  c->hint = g_strdup(v->hint);
  g_free(c->live_keys);
  c->live_keys = g_strdup(keys);
  c->live = TRUE;
  c->focus = 0;
  apply_span(c);
}

static void
convert(NBIMContext *c)
{
  romaji_flush(c->romaji);
  char *kana = romaji_kana(c->romaji);
  if (!*kana)
    {
      g_free(kana);
      cancel(c);
      return;
    }
  clear_suggestions(c);
  clear_conversion(c);
  if (c->segs)
    g_ptr_array_unref(c->segs);
  c->segs = NULL;
  char *ctx = context_before_segment(c, 0);
  char *keys = session_keys(c);
  gint64 t0 = g_get_monotonic_time();
  Conversion *v = keys ? engine_space(settings.engine, ctx, keys) : NULL;
  if (v != NULL && v->segs != NULL && v->segs->len > 0)
    {
      take_conversion(c, v, keys);
      nblog("convert \"%s\" (keys %s) via %s: %d segments%s in %d ms", kana, keys,
	    settings.engine, (int)c->segs->len, c->hint ? ", a fix offered" : "",
	    (int)((g_get_monotonic_time() - t0) / 1000));
    }
  else
    segment_from(c, 0, kana, 0);
  conversion_free(v);
  g_free(keys);
  g_free(ctx);
  g_free(kana);
  c->focus = 0;
  c->show_list = FALSE;
  c->last_form = F_NONE;
  c->state = ST_CONVERTING;
}

static void
add_unique(Seg *seg, const char *s)
{
  if (seg_find(seg, s) < 0)
    seg_add(seg, s);
}

/* The full candidate list of the focused segment, fetched once. */
static void
complete_focused(NBIMContext *c)
{
  Seg *seg = g_ptr_array_index(c->segs, c->focus);
  if (seg->complete)
    return;
  char *ctx = context_before_segment(c, c->focus);
  GPtrArray *more = engine_candidates(settings.engine, seg->reading, ctx);
  g_free(ctx);
  for (guint i = 0; more && i < more->len; i++)
    add_unique(seg, g_ptr_array_index(more, i));
  if (more)
    g_ptr_array_unref(more);
  add_unique(seg, seg->reading);
  char *kata = kana_to_katakana(seg->reading);
  add_unique(seg, kata);
  g_free(kata);
  seg->complete = TRUE;
}

static void
resize_focused(NBIMContext *c, int delta)
{
  if (c->split)
    {
      /* a fix of them all: the segments as converted */
      g_ptr_array_unref(c->segs);
      c->segs = c->split;
      c->split = NULL;
      ((Seg *)g_ptr_array_index(c->segs, 0))->index = 0;
    }
  g_clear_pointer(&c->hint, g_free);
  glong start = 0;
  for (int i = 0; i < c->focus; i++)
    start += g_utf8_strlen(((Seg *)g_ptr_array_index(c->segs, i))->reading, -1);
  /* the reading of the segments (the engine may have fixed a typo) */
  GString *joined = g_string_new(NULL);
  for (guint i = 0; i < c->segs->len; i++)
    g_string_append(joined, ((Seg *)g_ptr_array_index(c->segs, i))->reading);
  char *all = g_string_free(joined, FALSE);
  const char *kana = g_utf8_offset_to_pointer(all, start);
  int len = (int)g_utf8_strlen(((Seg *)g_ptr_array_index(c->segs, c->focus))->reading, -1) + delta;
  if (len >= 1 && len <= g_utf8_strlen(kana, -1))
    {
      segment_from(c, c->focus, kana, len);
      c->show_list = FALSE;
    }
  g_free(all);
}

static char *
cycle_case(const char *s, int step)
{
  switch (step % 3)
    {
    case 1: return g_ascii_strup(s, -1);
    case 2:
      {
	char *t = g_ascii_strdown(s, -1);
	if (*t)
	  t[0] = g_ascii_toupper(t[0]);
	return t;
      }
    default: return g_ascii_strdown(s, -1);
    }
}

static char *
form_text(NBIMContext *c, Form form, const char *reading, const char *raw)
{
  switch (form)
    {
    case F_KATAKANA: return kana_to_katakana(reading);
    case F_HALF_KATAKANA: return kana_to_halfwidth_katakana(reading);
    case F_FULL_ALNUM:
      {
	char *t = cycle_case(raw, c->form_step), *f = ascii_to_fullwidth(t);
	g_free(t);
	return f;
      }
    case F_HALF_ALNUM: return cycle_case(raw, c->form_step);
    default: return g_strdup(reading);
    }
}

/* F6..F10: the whole reading (composing) or the focused segment
   (converting) in another form, not committed. */
static void
apply_form(NBIMContext *c, Form form)
{
  if (form == c->last_form && (form == F_FULL_ALNUM || form == F_HALF_ALNUM))
    c->form_step++;
  else
    c->form_step = 0;
  c->last_form = form;
  if (c->state == ST_COMPOSING)
    {
      romaji_flush(c->romaji);
      char *k = romaji_kana(c->romaji);
      Seg *s = seg_new(k);
      g_free(k);
      s->complete = TRUE;
      clear_suggestions(c);
      if (c->segs)
	g_ptr_array_unref(c->segs);
      c->segs = g_ptr_array_new_with_free_func((GDestroyNotify)seg_free);
      g_ptr_array_add(c->segs, s);
      c->focus = 0;
      c->show_list = FALSE;
      c->state = ST_CONVERTING;
    }
  Seg *seg = g_ptr_array_index(c->segs, c->focus);
  char *raw = c->segs->len == 1 ? romaji_raw(c->romaji) : kana_to_romaji(seg->reading);
  char *text = form_text(c, form, seg->reading, raw);
  int i = seg_find(seg, text);
  if (i < 0)
    {
      seg_add(seg, text);
      i = seg->cands->len - 1;
    }
  g_free(text);
  g_free(raw);
  seg->index = i;
  seg->form_index = i;
}

/* -- keys ----------------------------------------------------------- */

static gboolean
is_typing_char(gunichar c)
{
  return c >= 0x21 && c <= 0x7e;
}

static Form
form_for_key(gunichar c, gboolean ctrl)
{
  if (!ctrl)
    switch (c)
      {
      case K_F6: return F_HIRAGANA;
      case K_F7: return F_KATAKANA;
      case K_F8: return F_HALF_KATAKANA;
      case K_F9: return F_FULL_ALNUM;
      case K_F10: return F_HALF_ALNUM;
      default: return F_NONE;
      }
  switch (c)
    {
    case 'u': return F_HIRAGANA;
    case 'i': return F_KATAKANA;
    case 'o': return F_HALF_KATAKANA;
    case 'p': return F_FULL_ALNUM;
    case 't': return F_HALF_ALNUM;
    default: return F_NONE;
    }
}

static void
type_char(NBIMContext *c, gunichar t)
{
  if (t >= 'A' && t <= 'Z')
    c->alpha_run = TRUE;
  if (c->alpha_run)
    romaji_append_literal(c->romaji, (char)t);
  else
    romaji_append(c->romaji, (char)t);
}

static gboolean
is_toggle_key(const char *key, gunichar c, gboolean ctrl, gboolean shift, gboolean alt, gboolean cmd)
{
  if (cmd)
    return FALSE;
  if (strcmp(key, "ctrl-shift-space") == 0)
    return ctrl && shift && !alt && c == ' ';
  if (strcmp(key, "alt-grave") == 0)
    return alt && !ctrl && (c == '`' || c == '~');
  if (strcmp(key, "none") == 0)
    return FALSE;
  return ctrl && !shift && !alt && c == ' ';
}

/* The character of a keysym, as gdk_keyval_to_unicode for the keys
   typed here (0: none). */
static gunichar
keysym_to_unicode(guint k)
{
  if ((k >= 0x20 && k <= 0x7e) || (k >= 0xa0 && k <= 0xff))
    return k;
  if ((k & 0xff000000) == 0x01000000)
    return k & 0x00ffffff;
  if (k >= XK_KP_0 && k <= XK_KP_9)
    return '0' + (k - XK_KP_0);
  switch (k)
    {
    case XK_KP_Multiply: return '*';
    case XK_KP_Add: return '+';
    case XK_KP_Separator: return ',';
    case XK_KP_Subtract: return '-';
    case XK_KP_Decimal: return '.';
    case XK_KP_Divide: return '/';
    case XK_KP_Equal: return '=';
    }
  return 0;
}

/* The key as NBInputManager sees it: c is what it is without Shift (a
   letter in lower case with Control), t what it types. */
static void
key_chars(const NBKey *e, gunichar *c, gunichar *t)
{
  switch (e->keysym)
    {
    case XK_Up: case XK_KP_Up: *c = K_UP; break;
    case XK_Down: case XK_KP_Down: *c = K_DOWN; break;
    case XK_Left: case XK_KP_Left: *c = K_LEFT; break;
    case XK_Right: case XK_KP_Right: *c = K_RIGHT; break;
    case XK_F6: *c = K_F6; break;
    case XK_F7: *c = K_F7; break;
    case XK_F8: *c = K_F8; break;
    case XK_F9: *c = K_F9; break;
    case XK_F10: *c = K_F10; break;
    case XK_Return: *c = K_RETURN; break;
    case XK_KP_Enter: *c = K_ENTER; break;
    case XK_Tab: case XK_ISO_Left_Tab: case XK_KP_Tab: *c = K_TAB; break;
    case XK_Escape: *c = K_ESCAPE; break;
    case XK_BackSpace: *c = K_DELETE; break;
    case XK_space: case XK_KP_Space: *c = ' '; break;
    default:
      *c = keysym_to_unicode(e->keysym);
      if (*c >= 'A' && *c <= 'Z' && (e->mods & NB_CONTROL))
	*c = *c - 'A' + 'a';
    }
  *t = *c;
}

static gboolean
handle_mode_keyval(NBIMContext *c, guint keyval)
{
  switch (keyval)
    {
    case XK_Zenkaku_Hankaku:
    case XK_Kanji:
      set_enabled(c, !c->app->enabled);
      return TRUE;
    case XK_Hangul:		/* the Mac's かな (LANG1) */
    case XK_Hiragana_Katakana:
    case XK_Hiragana:
    case XK_Katakana:
    case XK_Kana_Shift:
      set_enabled(c, TRUE);
      return TRUE;
    case XK_Hangul_Hanja:	/* the Mac's 英数 (LANG2) */
    case XK_Eisu_toggle:
    case XK_Eisu_Shift:
    case XK_Muhenkan:
      set_enabled(c, FALSE);
      return TRUE;
    }
  return FALSE;
}

static gboolean
is_mode_keyval(guint k)
{
  return k >= 0xff21 && k <= 0xff34;
}

static gboolean
is_command_keyval(guint k)
{
  return k == XK_Super_L || k == XK_Super_R || k == XK_Meta_L || k == XK_Meta_R;
}

/* The suggestions for what is typed now (v4 TYPE), which keeps the
   engine's session in step with the keys. */
static void
update_suggestions(NBIMContext *c)
{
  clear_suggestions(c);
  if (settings.suggest_count <= 0)
    return;
  char *keys = session_keys(c);
  if (keys == NULL)
    return;
  c->suggs = engine_type(settings.engine, c->context, keys);
  if (c->suggs != NULL)
    c->live = TRUE;
  while (c->suggs && (int)c->suggs->len > settings.suggest_count)
    g_ptr_array_remove_index(c->suggs, c->suggs->len - 1);
  g_free(keys);
}

/* Enter with romaji left in the reading ("だけd"): Mozlumi's fixes are
   shown instead of committing (Enter again commits the first; Esc, then
   Enter, the reading as typed). TRUE when it did. Romaji left as the
   IME reads them: a last "n" is ん (Mozlumi takes it for romaji left,
   "しんぶn" -> しんぶの). */
static gboolean
enter_fixes(NBIMContext *c)
{
  romaji_flush(c->romaji);
  char *kana = romaji_kana(c->romaji);
  char *keys = session_keys(c);
  gboolean left = FALSE;
  for (const char *p = kana; *p; p++)
    left |= *p >= 'a' && *p <= 'z';
  if (keys == NULL || !left || c->alpha_run)
    {
      g_free(kana);
      g_free(keys);
      return FALSE;
    }
  Conversion *v = engine_enter(settings.engine, c->context, keys);
  gboolean shown = FALSE;
  if (v != NULL && v->result == NULL && v->segs != NULL && v->segs->len > 0)
    {
      clear_suggestions(c);
      take_conversion(c, v, keys);
      c->show_list = TRUE;
      c->from_enter = TRUE;
      c->last_form = F_NONE;
      c->state = ST_CONVERTING;
      nblog("enter \"%s\": fixes offered", kana);
      shown = TRUE;
    }
  else if (v != NULL)
    c->live = FALSE;		/* the session committed it */
  conversion_free(v);
  g_free(kana);
  g_free(keys);
  return shown;
}

/* YES when the key was used. */
static gboolean
handle_key(NBIMContext *c, guint mods, gunichar ch, gunichar t)
{
  gboolean ctrl = (mods & NB_CONTROL) != 0;
  gboolean alt = (mods & NB_ALT) != 0;
  gboolean cmd = (mods & NB_COMMAND) != 0;
  gboolean shift = (mods & NB_SHIFT) != 0;

  if (is_toggle_key(settings.toggle_key, ch, ctrl, shift, alt, cmd))
    {
      set_enabled(c, !c->app->enabled);
      return TRUE;
    }
  if (!c->app->enabled)
    return FALSE;

  if (c->state != ST_IDLE && !cmd && !alt)
    {
      Form form = form_for_key(ch, ctrl);
      if (form != F_NONE)
	{
	  apply_form(c, form);
	  refresh(c);
	  return TRUE;
	}
    }
  if (form_for_key(ch, FALSE) == F_NONE)
    c->last_form = F_NONE;

  /* Shortcuts go through; the composition is finished first. */
  if (ctrl || cmd || alt)
    {
      commit_all(c);
      return FALSE;
    }

  switch (c->state)
    {
    case ST_CONVERTING:
      {
	Seg *seg = g_ptr_array_index(c->segs, c->focus);
	int n = (int)seg->cands->len;
	if (ch == ' ' || ch == K_DOWN || ch == K_UP || ch == K_TAB)
	  {
	    /* The first press opens the list; every press moves in it. */
	    complete_focused(c);
	    n = (int)seg->cands->len;
	    c->show_list = TRUE;
	    int step = (ch == K_UP || (ch == ' ' && shift) || (ch == K_TAB && shift)) ? -1 : 1;
	    if (n > 0)
	      seg->index = (seg->index + step + n) % n;
	    apply_span(c);
	    refresh(c);
	    return TRUE;
	  }
	if (ch == K_RIGHT || ch == K_LEFT)
	  {
	    if (shift)
	      resize_focused(c, ch == K_RIGHT ? 1 : -1);
	    else
	      {
		int f = c->focus + (ch == K_RIGHT ? 1 : -1);
		if (f >= 0 && f < (int)c->segs->len)
		  c->focus = f;
		c->show_list = FALSE;
	      }
	    refresh(c);
	    return TRUE;
	  }
	if (ch == K_RETURN || ch == K_ENTER)
	  {
	    commit_conversion(c);
	    return TRUE;
	  }
	if (ch == K_ESCAPE)
	  {
	    if (c->show_list && !c->from_enter)
	      {
		c->show_list = FALSE;
		refresh(c);
	      }
	    else
	      back_to_reading(c);
	    return TRUE;
	  }
	if (ch == K_DELETE)
	  {
	    back_to_reading(c);
	    return TRUE;
	  }
	if (c->show_list && ch >= '1' && ch <= '9')
	  {
	    int i = (seg->index / MAX_SHOWN) * MAX_SHOWN + (int)(ch - '1');
	    if (i < n)
	      {
		seg->index = i;
		c->show_list = FALSE;
		apply_span(c);
		if (c->focus + 1 < (int)c->segs->len)
		  c->focus++;
		refresh(c);
	      }
	    return TRUE;
	  }
	if (is_typing_char(t))
	  {
	    /* Typing on commits the conversion and starts the next reading. */
	    commit_conversion(c);
	    begin(c);
	    type_char(c, t);
	    update_suggestions(c);
	    refresh(c);
	    return TRUE;
	  }
	commit_all(c);
	return FALSE;
      }

    case ST_COMPOSING:
      {
	int ns = c->suggs ? (int)c->suggs->len : 0;
	gboolean chosen = ns > 0 && c->sugg_index >= 0;
	/* Tab (or Down) chooses among the suggestions, Space too once one
	   is chosen; Enter commits it, typing on as well. */
	if (ns > 0 && (ch == K_TAB || ch == K_DOWN || ch == K_UP || (chosen && ch == ' ')))
	  {
	    int step = (ch == K_UP || (ch == K_TAB && shift) || (ch == ' ' && shift)) ? -1 : 1;
	    c->sugg_index = c->sugg_index < 0 ? (step > 0 ? 0 : ns - 1)
	      : (c->sugg_index + step + ns) % ns;
	    refresh(c);
	    return TRUE;
	  }
	if (chosen && (ch == K_RETURN || ch == K_ENTER))
	  {
	    commit_suggestion(c);
	    return TRUE;
	  }
	if (chosen && is_typing_char(t))
	  {
	    commit_suggestion(c);
	    begin(c);
	    type_char(c, t);
	    update_suggestions(c);
	    refresh(c);
	    return TRUE;
	  }
	if (chosen && (ch == K_ESCAPE || ch == K_DELETE))
	  {
	    c->sugg_index = -1;	/* back to the reading */
	    refresh(c);
	    return TRUE;
	  }
      }
      if (is_typing_char(t))
	{
	  type_char(c, t);
	  update_suggestions(c);
	  refresh(c);
	  return TRUE;
	}
      if (ch == ' ')
	{
	  convert(c);
	  refresh(c);
	  return TRUE;
	}
      if (ch == K_RETURN || ch == K_ENTER)
	{
	  if (enter_fixes(c))
	    {
	      refresh(c);
	      return TRUE;
	    }
	  Tell *tl = tell_composition(c, TRUE);
	  romaji_flush(c->romaji);
	  char *k = romaji_kana(c->romaji);
	  commit_string(c, k);
	  g_free(k);
	  send_tell(tl);
	  return TRUE;
	}
      if (ch == K_DELETE)
	{
	  romaji_delete_backward(c->romaji);
	  if (romaji_is_empty(c->romaji))
	    cancel(c);
	  else
	    {
	      update_suggestions(c);
	      refresh(c);
	    }
	  return TRUE;
	}
      if (ch == K_ESCAPE)
	{
	  cancel(c);
	  return TRUE;
	}
      /* Arrows, Tab...: commit, then let the key act. */
      commit_all(c);
      return FALSE;

    case ST_IDLE:
      /* Space in Japanese mode: full width as set (Shift: the other). */
      if (ch == ' ')
	{
	  c->ops->commit(c->host, (settings.full_width_space != shift) ? "　" : " ");
	  return TRUE;
	}
      if (is_typing_char(t))
	{
	  begin(c);
	  type_char(c, t);
	  update_suggestions(c);
	  refresh(c);
	  return TRUE;
	}
      return FALSE;
    }
  return FALSE;
}

/* Command (Super) alone, pressed and let go: 英数 on the left, かな on
   the right, as on a Mac's JIS keyboard (setting CommandTap). */
static guint tap_keyval;
static guint32 tap_time;

int
nb_core_key(NBCore *c, const NBKey *e)
{
  start_state(c->app);
  gboolean press = e->press;
  guint mods = e->mods & (NB_CONTROL | NB_ALT | NB_COMMAND);

  if (is_command_keyval(e->keysym))
    {
      if (press)
	{
	  if (tap_keyval != e->keysym)	/* not a repeat */
	    {
	      tap_keyval = e->keysym;
	      tap_time = e->time;
	    }
	}
      else if (tap_keyval == e->keysym && settings.command_tap
	       && e->time - tap_time < TAP_TIME)
	{
	  tap_keyval = 0;
	  handle_mode_keyval(c, (e->keysym == XK_Super_L || e->keysym == XK_Meta_L)
			     ? XK_Hangul_Hanja : XK_Hangul);
	}
      else
	tap_keyval = 0;
      return NB_KEY_PASS;
    }
  if (press)
    tap_keyval = 0;			/* a chord */
  if (e->is_modifier)			/* Shift, Control...: no key of ours */
    return c->state == ST_IDLE ? NB_KEY_PASS : NB_KEY_APP;

  if (is_mode_keyval(e->keysym) && mods == 0)
    {
      if (!press)
	return NB_KEY_USED;
      if (e->keysym == XK_Henkan && c->app->enabled && c->state != ST_IDLE)
	{
	  /* as Space: convert, or the next candidate */
	  handle_key(c, 0, ' ', ' ');
	  return NB_KEY_USED;
	}
      if (e->keysym == XK_Henkan)
	{
	  set_enabled(c, TRUE);
	  return NB_KEY_USED;
	}
      handle_mode_keyval(c, e->keysym);
      return NB_KEY_USED;		/* the application never sees these */
    }

  if (press)
    {
      gunichar ch, t;
      key_chars(e, &ch, &t);
      if (handle_key(c, e->mods, ch, t))
	return NB_KEY_USED;
    }
  else if (c->state != ST_IDLE)
    return NB_KEY_USED;			/* the press was ours */
  return NB_KEY_PASS;
}

/* ------------------------------------------------------------------ */

NBCore *
nb_core_new_in_app(NBApp *app, const NBCoreHost *ops, void *host)
{
  NBCore *c = g_new0(NBCore, 1);
  c->app = app ? app : the_process_app();
  c->ops = ops;
  c->host = host;
  c->romaji = romaji_new();
  c->use_preedit = TRUE;
  c->state = ST_IDLE;
  c->sugg_index = -1;
  return c;
}

void
nb_core_free(NBCore *c)
{
  if (c == NULL)
    return;
  if (c->app->focused == c)
    c->app->focused = NULL;
  if (c->segs)
    g_ptr_array_unref(c->segs);
  clear_suggestions(c);
  clear_conversion(c);
  g_free(c->live_keys);
  romaji_free(c->romaji);
  g_free(c->context);
  g_free(c);
}

gboolean
nb_core_idle(NBCore *c)
{
  return c->state == ST_IDLE;
}

void
nb_core_set_use_preedit(NBCore *c, gboolean use)
{
  c->use_preedit = use;
}

gboolean
nb_core_uses_preedit(NBCore *c)
{
  return c->use_preedit;
}

void
nb_core_focus_in(NBCore *c)
{
  start_state(c->app);
  c->app->focused = c;
  report_state(c->app, TRUE);
}

void
nb_core_focus_out(NBCore *c)
{
  commit_all(c);
  panel_hide(c);
  if (c->app->focused == c)
    {
      c->app->focused = NULL;
      report_state(c->app, FALSE);
    }
}

void
nb_core_commit_all(NBCore *c)
{
  commit_all(c);
}

NBCore *
nb_core_new(const NBCoreHost *ops, void *host)
{
  return nb_core_new_in_app(NULL, ops, host);
}
