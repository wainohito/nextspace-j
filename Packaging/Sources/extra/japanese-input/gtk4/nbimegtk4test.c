/* nbimegtk4test: libim-nbime.so (GTK 4) in a GtkTextView and a GtkEntry,
 * with real key events (XTest) through the X server: the steps of
 * ../gtk/nbimegtktest. Run it on a spare server (Xvfb), with
 *   GDK_BACKEND=x11 GTK_IM_MODULE=nbime GTK_PATH=<a directory holding
 *   4.0.0/immodules/libim-nbime.so> (or the module installed)
 *   HOME=<an empty directory> (default settings; learning kept apart)
 *   NBIME_ENGINE=mozc|mozlumi
 */
#include <gtk/gtk.h>
#include <gdk/x11/gdkx.h>
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
#include <X11/Xutil.h>
#include <X11/XKBlib.h>
#include <X11/extensions/XTest.h>
#include <string.h>

static Display *dpy;
static GtkWidget *win, *view, *entry;
static int failures;
static gboolean done;

static void
pump(int ms)
{
  gint64 end = g_get_monotonic_time() + ms * 1000;
  while (g_get_monotonic_time() < end)
    {
      while (g_main_context_pending(NULL))
	g_main_context_iteration(NULL, FALSE);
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
  if (gtk_widget_is_focus(entry) || gtk_widget_has_focus(entry)
      || gtk_widget_is_ancestor(gtk_root_get_focus(GTK_ROOT(win)), entry))
    return g_strdup(gtk_editable_get_text(GTK_EDITABLE(entry)));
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
  gtk_editable_set_text(GTK_EDITABLE(entry), "");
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

/* The module's window: an X window of its own (class nbime-candidates),
   mapped. */
static gboolean
panel_visible(void)
{
  gboolean shown = FALSE;
  Window root, parent, *kids = NULL;
  unsigned int n = 0;
  XSync(dpy, False);
  if (!XQueryTree(dpy, DefaultRootWindow(dpy), &root, &parent, &kids, &n))
    return FALSE;
  for (unsigned int i = 0; i < n; i++)
    {
      XClassHint ch = { NULL, NULL };
      XWindowAttributes wa;
      if (XGetClassHint(dpy, kids[i], &ch))
	{
	  if (g_strcmp0(ch.res_name, "nbime-candidates") == 0
	      && XGetWindowAttributes(dpy, kids[i], &wa) && wa.map_state == IsViewable)
	    shown = TRUE;
	  XFree(ch.res_name);
	  XFree(ch.res_class);
	}
    }
  if (kids)
    XFree(kids);
  return shown;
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
  GdkSurface *gs = gtk_native_get_surface(GTK_NATIVE(win));
  XSetInputFocus(dpy, gdk_x11_surface_get_xid(gs), RevertToParent, CurrentTime);
  gtk_window_present(GTK_WINDOW(win));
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

  if (getenv("NBIME_TYPO"))
    {
      /* Mozlumi's typo fixes (core/nbcore.c, as ../gtk/nbimegtktest
         checks them all): the panel of this client */
      printf("-- Mozlumi: typo fixes\n");
      type("toukyiu");
      shot("gtk4-suggestions");
      tap(XK_Tab);
      tap(XK_Return);
      check("Tab, Return: the suggestion", "東京");
      type("toukyiu");
      tap(XK_space);
      shot("gtk4-badge");
      tap(XK_space);
      shot("gtk4-list");
      tap(XK_Return);
      check("Space twice, Return: the fix", "東京");
      type("dakra");
      tap(XK_Return);
      tap(XK_Return);
      check("Enter twice: the first fix", "だから");
    }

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
    char *t = g_strdup(gtk_editable_get_text(GTK_EDITABLE(entry)));
    gboolean ok = strcmp(t, "か") == 0;
    printf("%s %-36s => \"%s\"\n", ok ? "OK  " : "FAIL", "focus out commits", t);
    failures += !ok;
    g_free(t);
    clear();
  }

  printf(failures ? "FAILED (%d failures)\n" : "PASSED (%d failures)\n", failures);
  done = TRUE;
  return G_SOURCE_REMOVE;
}

int
main(int argc, char **argv)
{
  gtk_init();
  setvbuf(stdout, NULL, _IOLBF, 0);
  dpy = gdk_x11_display_get_xdisplay(gdk_display_get_default());
  win = gtk_window_new();
  gtk_window_set_default_size(GTK_WINDOW(win), 500, 300);
  GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
  entry = gtk_entry_new();
  view = gtk_text_view_new();
  gtk_widget_set_vexpand(view, TRUE);
  gtk_box_append(GTK_BOX(box), entry);
  gtk_box_append(GTK_BOX(box), view);
  gtk_window_set_child(GTK_WINDOW(win), box);
  gtk_window_present(GTK_WINDOW(win));
  if (argc > 1 && strcmp(argv[1], "--idle") == 0)
    {
      /* For the menu extra's test: a text view with the focus. */
      gtk_widget_grab_focus(view);
      while (gtk_window_list_toplevels() != NULL)
	g_main_context_iteration(NULL, TRUE);
      return 0;
    }
  g_timeout_add(500, run, NULL);
  while (!done)
    g_main_context_iteration(NULL, TRUE);
  return failures != 0;
}
