/* nbimegtktest: im-nbime.so in a GtkTextView and a GtkEntry, with real
 * key events (XTest) through the X server, as ../test/nbimetest does for
 * the GNUstep bundle. Run it on a spare server (Xvfb), with
 *   GTK_IM_MODULE=nbime GTK_IM_MODULE_FILE=<a cache naming the module>
 *   HOME=<an empty directory> (default settings; learning kept apart)
 *   NBIME_ENGINE=mozc|mozlumi
 * and NBIME_TYPO=1 for Mozlumi's typo fixes, as its manual shows them
 * (an engine server of v4, a profile of its own: what it learns).
 */
#include <gtk/gtk.h>
#include <gdk/gdkx.h>
#include <X11/XKBlib.h>
#include <X11/extensions/XTest.h>
#include <string.h>

static Display *dpy;
static GtkWidget *win, *view, *entry;
static int failures;

static void
pump(int ms)
{
  gint64 end = g_get_monotonic_time() + ms * 1000;
  while (g_get_monotonic_time() < end)
    {
      while (gtk_events_pending())
	gtk_main_iteration_do(FALSE);
      g_usleep(5000);
    }
}

static KeyCode
keycode_for(KeySym sym, gboolean *shift)
{
  KeyCode kc = XKeysymToKeycode(dpy, sym);
  *shift = FALSE;
  if (kc == 0)
    {
      /* A key this keyboard hasn't (Hangul, Muhenkan): put it on a
	 spare keycode. */
      kc = 250;
      KeySym syms[2] = { sym, sym };
      XChangeKeyboardMapping(dpy, kc, 2, syms, 1);
      XSync(dpy, False);
      pump(150);
      return kc;
    }
  if (XkbKeycodeToKeysym(dpy, kc, 0, 0) != sym && XkbKeycodeToKeysym(dpy, kc, 0, 1) == sym)
    *shift = TRUE;
  return kc;
}

static void
key(KeySym sym, gboolean down)
{
  gboolean shift;
  KeyCode kc = keycode_for(sym, &shift);
  KeyCode sh = XKeysymToKeycode(dpy, XK_Shift_L);
  if (shift && down)
    XTestFakeKeyEvent(dpy, sh, True, 0);
  XTestFakeKeyEvent(dpy, kc, down, 0);
  if (shift && down)
    {
      XTestFakeKeyEvent(dpy, kc, False, 0);
      XTestFakeKeyEvent(dpy, sh, False, 0);
    }
  XSync(dpy, False);
  pump(40);
}

static void
tap(KeySym sym)
{
  gboolean shift;
  keycode_for(sym, &shift);
  if (shift)
    {
      key(sym, TRUE);		/* presses and lets go, with Shift */
      return;
    }
  key(sym, TRUE);
  key(sym, FALSE);
}

static void
chord(KeySym mod, KeySym sym)
{
  key(mod, TRUE);
  tap(sym);
  key(mod, FALSE);
}

static void
type(const char *s)
{
  for (; *s; s++)
    tap((KeySym)(unsigned char)*s);
}

static char *
text(void)
{
  if (gtk_widget_has_focus(entry))
    return g_strdup(gtk_entry_get_text(GTK_ENTRY(entry)));
  GtkTextBuffer *b = gtk_text_view_get_buffer(GTK_TEXT_VIEW(view));
  GtkTextIter s, e;
  gtk_text_buffer_get_bounds(b, &s, &e);
  return gtk_text_buffer_get_text(b, &s, &e, FALSE);
}

static void
clear(void)
{
  pump(100);
  gtk_text_buffer_set_text(gtk_text_view_get_buffer(GTK_TEXT_VIEW(view)), "", -1);
  gtk_entry_set_text(GTK_ENTRY(entry), "");
  pump(50);
}

static void
check(const char *what, const char *want)
{
  pump(150);
  char *got = text();
  gboolean ok = strcmp(got, want) == 0;
  printf("%s %-36s => \"%s\"%s%s%s\n", ok ? "OK  " : "FAIL", what, got,
	 ok ? "" : " (want \"", ok ? "" : want, ok ? "" : "\")");
  if (!ok)
    failures++;
  g_free(got);
  clear();
}

static void
check_pred(const char *what, gboolean (*pred)(const char *))
{
  pump(150);
  char *got = text();
  gboolean ok = pred(got);
  printf("%s %-36s => \"%s\"\n", ok ? "OK  " : "FAIL", what, got);
  if (!ok)
    failures++;
  g_free(got);
  clear();
}

static gboolean
is_kanji_text(const char *s)
{
  /* Converted: something other than hiragana in it. */
  if (!*s)
    return FALSE;
  for (const char *p = s; *p; p = g_utf8_next_char(p))
    {
      gunichar c = g_utf8_get_char(p);
      if (c < 0x3041 || c > 0x309f)
	return TRUE;
    }
  return FALSE;
}

/* かんじ: anthy gives 漢字 first, azooKey 感じ. */
static gboolean is_kanji(const char *s) { return !strcmp(s, "漢字") || !strcmp(s, "感じ"); }
static gboolean is_kanji_de(const char *s) { return !strcmp(s, "漢字で") || !strcmp(s, "感じで"); }

static gboolean
is_segmented(const char *s)
{
  /* 今日は + the rest in another split, the focused part in hiragana. */
  return g_str_has_prefix(s, "今日は") && strchr(s, '\n') == NULL
    && g_utf8_strlen(s, -1) >= 6 && strstr(s, "い") != NULL;
}

static gboolean
panel_visible(void)
{
  gboolean shown = FALSE;
  GList *l = gtk_window_list_toplevels();
  for (GList *i = l; i; i = i->next)
    if (g_strcmp0(gtk_widget_get_name(i->data), "nbime-candidates") == 0
	&& gtk_widget_get_visible(i->data))
      shown = TRUE;
  g_list_free(l);
  return shown;
}

static void
collect_labels(GtkWidget *w, gpointer data)
{
  GString *s = data;
  if (GTK_IS_LABEL(w) && gtk_widget_get_visible(w))
    g_string_append_printf(s, "%s\n", gtk_label_get_text(GTK_LABEL(w)));
  else if (GTK_IS_CONTAINER(w))
    gtk_container_foreach(GTK_CONTAINER(w), collect_labels, data);
}

/* What the candidate window shows, a line a label ("" hidden). */
static char *
panel_text(void)
{
  GString *s = g_string_new(NULL);
  GList *l = gtk_window_list_toplevels();
  for (GList *i = l; i; i = i->next)
    if (g_strcmp0(gtk_widget_get_name(i->data), "nbime-candidates") == 0
	&& gtk_widget_get_visible(i->data))
      collect_labels(i->data, s);
  g_list_free(l);
  return g_string_free(s, FALSE);
}

static void
check_panel(const char *what, const char *want)
{
  pump(150);
  char *got = panel_text();
  gboolean ok = strstr(got, want) != NULL;
  char *one = g_strdup(got);
  g_strdelimit(one, "\n", '|');
  printf("%s %-36s => \"%s\"%s%s%s\n", ok ? "OK  " : "FAIL", what, one,
	 ok ? "" : " (want \"", ok ? "" : want, ok ? "" : "\")");
  failures += !ok;
  g_free(one);
  g_free(got);
}

/* NBIME_SHOT=DIR: the screen as it is, in DIR/<name>.png (to look at). */
static void
shot(const char *name)
{
  const char *dir = getenv("NBIME_SHOT");
  if (dir == NULL)
    return;
  pump(300);
  char cmd[512];
  snprintf(cmd, sizeof cmd, "import -window root png:%s/%s.png", dir, name);
  if (system(cmd) != 0)
    printf("     (no screenshot %s)\n", name);
}

/* Mozlumi's typo fixes as its manual shows them
   (note.curren-lumi.blog/mozlumi-manual). */
static void
typo_fixes(void)
{
  printf("-- Mozlumi: typo fixes\n");
  type("toukyiu");
  shot("gtk3-suggestions");
  check_panel("typing: suggestions", "東京");
  check_panel("typing: the fixes marked", "補正");
  check_panel("typing: Tab chooses", "Tab で選択");
  tap(XK_Tab);
  tap(XK_Return);
  check("Tab, Return: the suggestion", "東京");
  type("denhsa");
  tap(XK_Down);
  tap(XK_Down);
  tap(XK_Return);
  check("Down twice: the second", "電車");
  type("kqisya");
  tap(XK_Tab);
  tap(XK_Tab);
  type("ha");
  tap(XK_Return);
  check("typing on commits the suggestion", "会社は");

  type("toukyiu");
  tap(XK_space);
  check_panel("Space: the badge", "補正：東京");
  shot("gtk3-badge");
  tap(XK_space);
  shot("gtk3-list");
  check_panel("list: the fix second, marked", "2  東京  補正");
  tap(XK_Return);
  check("Space twice, Return: the fix", "東京");
  type("toukyiu");
  tap(XK_space);
  tap(XK_Return);
  check("Space, Return: as converted", "冬季ぃう");
  type("syooryuukenwoutu");
  tap(XK_space);
  tap(XK_space);
  tap(XK_Return);
  check("a fix of the whole sentence", "昇竜拳を打つ");
  type("kyouhaiitenkidesyne");
  tap(XK_space);
  tap(XK_space);
  tap(XK_Return);
  check("a fix in the sentence", "今日はいい天気ですね");
  type("syooryuukenwoutu");
  for (int i = 0; i < 5; i++)
    tap(XK_space);
  tap(XK_Return);
  check("past the fixes: the segments again", "諸おリュウケンを打つ");
  type("yokuyary");
  tap(XK_space);
  tap(XK_Return);
  check("romaji left at the end: fixed first", "よくやる");
  type("eega");
  tap(XK_space);
  tap(XK_space);
  tap(XK_Return);
  check("long vowel as ee", "映画");

  type("dakra");
  tap(XK_Return);
  check_panel("Enter: the fixes shown", "だから");
  {
    char *t = text();
    gboolean ok = *t == '\0';
    printf("%s %-36s => \"%s\"\n", ok ? "OK  " : "FAIL", "Enter: not committed", t);
    failures += !ok;
    g_free(t);
  }
  tap(XK_Return);
  check("Enter twice: the first fix", "だから");
  type("dakra");
  tap(XK_Return);
  tap(XK_Escape);
  tap(XK_Return);
  check("Enter, Escape, Enter: as typed", "だkら");
  type("nihongo");
  tap(XK_Return);
  check("Enter without romaji left", "にほんご");
}

static void
focus(GtkWidget *w)
{
  gtk_widget_grab_focus(w);
  pump(100);
}

static gboolean
run(gpointer data)
{
  GdkWindow *gw = gtk_widget_get_window(win);
  XSetInputFocus(dpy, GDK_WINDOW_XID(gw), RevertToParent, CurrentTime);
  gdk_window_focus(gw, GDK_CURRENT_TIME);
  pump(500);
  focus(view);
  printf("im module: %s, engine: %s\n", g_getenv("GTK_IM_MODULE"), g_getenv("NBIME_ENGINE"));

  printf("-- direct input when off\n");
  type("abc");
  check("off: direct", "abc");

  printf("-- composing (GtkTextView)\n");
  tap(XK_Hangul);			/* the Mac's かな */
  type("nihongo");
  {
    char *t = text();
    gboolean ok = *t == '\0';
    printf("%s %-36s => \"%s\"\n", ok ? "OK  " : "FAIL", "preedit not in the text yet", t);
    failures += !ok;
    g_free(t);
  }
  tap(XK_Return);
  check("romaji, Return", "にほんご");
  type("kan");
  tap(XK_BackSpace);
  tap(XK_Return);
  check("BackSpace removes pending n", "か");
  type("ka");
  tap(XK_Escape);
  check("Escape cancels", "");
  type("kitte");
  tap(XK_Return);
  check("double consonant", "きって");
  type("shinbun");
  tap(XK_Return);
  check("n before a consonant", "しんぶん");
  type("Shift");
  tap(XK_Return);
  check("capital: as typed", "Shift");
  tap(XK_space);
  check("full-width space", "　");
  chord(XK_Shift_L, XK_space);
  check("Shift-Space: half-width", " ");
  type("ka,.");
  tap(XK_Return);
  check("punctuation", "か、。");

  printf("-- forms\n");
  type("katakana");
  tap(XK_F7);
  tap(XK_Return);
  check("F7 katakana", "カタカナ");
  type("katakana");
  tap(XK_F8);
  tap(XK_Return);
  check("F8 half-width katakana", "ｶﾀｶﾅ");
  type("abc");
  tap(XK_F10);
  tap(XK_Return);
  check("F10 alphanumeric", "abc");
  type("abc");
  tap(XK_F10);
  tap(XK_F10);
  tap(XK_Return);
  check("F10 twice: upper case", "ABC");
  type("abc");
  tap(XK_F9);
  tap(XK_Return);
  check("F9 full-width", "ａｂｃ");

  printf("-- conversion\n");
  type("kanji");
  tap(XK_space);
  tap(XK_Return);
  check_pred("convert", is_kanji);
  type("kyouhaiitenkidesu");
  tap(XK_space);
  tap(XK_Return);
  check_pred("convert a sentence", is_kanji_text);
  type("kanji");
  tap(XK_space);
  tap(XK_space);
  {
    gboolean ok = panel_visible();
    printf("%s %-36s\n", ok ? "OK  " : "FAIL", "second Space shows the candidates");
    failures += !ok;
  }
  tap(XK_Escape);
  {
    gboolean ok = !panel_visible();
    printf("%s %-36s\n", ok ? "OK  " : "FAIL", "Escape closes the list");
    failures += !ok;
  }
  tap(XK_Escape);
  tap(XK_Return);
  check("Escape twice: the reading", "かんじ");
  type("kanji");
  tap(XK_space);
  type("de");
  tap(XK_Return);
  check_pred("typing on commits the conversion", is_kanji_de);
  type("kyouhaiitenki");
  tap(XK_space);
  tap(XK_Right);
  chord(XK_Shift_L, XK_Left);
  tap(XK_F6);
  tap(XK_Return);
  check_pred("segments, resize, F6 on one", is_segmented);

  if (g_getenv("NBIME_TYPO"))
    typo_fixes();

  printf("-- modes\n");
  chord(XK_Control_L, XK_space);
  type("abc");
  check("Control-Space: off", "abc");
  chord(XK_Control_L, XK_space);
  type("ka");
  tap(XK_Return);
  check("Control-Space: on", "か");
  tap(XK_Muhenkan);
  type("ka");
  check("Muhenkan: off", "ka");
  tap(XK_Henkan);
  type("ka");
  tap(XK_Return);
  check("Henkan: on", "か");
  tap(XK_Hangul_Hanja);			/* the Mac's 英数 */
  type("ka");
  check("英数: off", "ka");

  printf("-- Command alone\n");
  tap(XK_Super_R);
  type("ka");
  tap(XK_Return);
  check("right ⌘ alone: Japanese", "か");
  tap(XK_Super_L);
  type("ka");
  check("left ⌘ alone: direct", "ka");
  key(XK_Super_L, TRUE);
  tap(XK_Shift_L);
  key(XK_Super_L, FALSE);
  tap(XK_Super_R);
  key(XK_Super_R, TRUE);
  tap(XK_Shift_L);
  key(XK_Super_R, FALSE);
  type("ka");
  tap(XK_Return);
  check("right ⌘ in a chord: no switch", "か");
  key(XK_Super_L, TRUE);
  pump(800);
  key(XK_Super_L, FALSE);
  type("ka");
  tap(XK_Return);
  check("left ⌘ held: no switch", "か");

  printf("-- GtkEntry\n");
  focus(entry);
  type("nihongo");
  tap(XK_Return);
  check("entry: romaji, Return", "にほんご");
  type("kanji");
  tap(XK_space);
  tap(XK_Return);
  check_pred("entry: convert", is_kanji);
  type("ka");
  focus(view);
  pump(100);
  {
    focus(entry);
    char *t = g_strdup(gtk_entry_get_text(GTK_ENTRY(entry)));
    gboolean ok = strcmp(t, "か") == 0;
    printf("%s %-36s => \"%s\"\n", ok ? "OK  " : "FAIL", "focus out commits", t);
    failures += !ok;
    g_free(t);
    clear();
  }

  printf(failures ? "FAILED (%d failures)\n" : "PASSED (%d failures)\n", failures);
  gtk_main_quit();
  return G_SOURCE_REMOVE;
}

int
main(int argc, char **argv)
{
  gtk_init(&argc, &argv);
  setvbuf(stdout, NULL, _IOLBF, 0);
  dpy = gdk_x11_display_get_xdisplay(gdk_display_get_default());
  win = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_default_size(GTK_WINDOW(win), 500, 300);
  GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
  entry = gtk_entry_new();
  view = gtk_text_view_new();
  gtk_box_pack_start(GTK_BOX(box), entry, FALSE, FALSE, 0);
  gtk_box_pack_start(GTK_BOX(box), view, TRUE, TRUE, 0);
  gtk_container_add(GTK_CONTAINER(win), box);
  gtk_widget_show_all(win);
  if (argc > 1 && strcmp(argv[1], "--idle") == 0)
    {
      /* For the menu extra's test: a text view with the focus. */
      gtk_window_present(GTK_WINDOW(win));
      gtk_widget_grab_focus(view);
      gtk_main();
      return 0;
    }
  g_timeout_add(500, run, NULL);
  gtk_main();
  return failures != 0;
}
