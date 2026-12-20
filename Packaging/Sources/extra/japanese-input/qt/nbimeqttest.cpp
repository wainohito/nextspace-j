/* nbimeqttest: the Qt plugin in a QPlainTextEdit and a QLineEdit, with
 * real key events (XTest) through the X server, as ../gtk/nbimegtktest
 * does for GTK. Run it on a spare server (Xvfb), with
 *   QT_IM_MODULE=nbime QT_PLUGIN_PATH=<the directory with
 *   platforminputcontexts/> QT_QPA_PLATFORM=xcb
 *   HOME=<an empty directory> (default settings; learning kept apart)
 *   NBIME_ENGINE=mozc|mozlumi
 */
#include <QApplication>
#include <QElapsedTimer>
#include <QLineEdit>
#include <QPlainTextEdit>
#include <QThread>
#include <QTimer>
#include <QVBoxLayout>
#include <QWidget>
#include <QWindow>

#include <X11/XKBlib.h>
#include <X11/Xlib.h>
#include <X11/extensions/XTest.h>
#undef None
#undef KeyPress
#undef KeyRelease
#undef FocusIn
#undef FocusOut
#undef Bool
#undef Status
#undef CursorShape
#undef Unsorted
#include <X11/keysym.h>
#include <cstdio>

static Display *dpy;
static QWidget *win;
static QPlainTextEdit *view;
static QLineEdit *entry;
static int failures;

static void
pump(int ms)
{
  QElapsedTimer t;
  t.start();
  while (t.elapsed() < ms)
    {
      QCoreApplication::processEvents(QEventLoop::AllEvents, 5);
      QThread::msleep(5);
    }
}

static KeyCode
keycode_for(KeySym sym, bool *shift)
{
  KeyCode kc = XKeysymToKeycode(dpy, sym);
  *shift = false;
  if (kc == 0)
    {
      /* A key this keyboard hasn't (Hangul, Muhenkan): put it on a
	 spare keycode. */
      kc = 250;
      KeySym syms[2] = { sym, sym };
      XChangeKeyboardMapping(dpy, kc, 2, syms, 1);
      XSync(dpy, 0);
      pump(150);
      return kc;
    }
  if (XkbKeycodeToKeysym(dpy, kc, 0, 0) != sym && XkbKeycodeToKeysym(dpy, kc, 0, 1) == sym)
    *shift = true;
  return kc;
}

static void
key(KeySym sym, bool down)
{
  bool shift;
  KeyCode kc = keycode_for(sym, &shift);
  KeyCode sh = XKeysymToKeycode(dpy, XK_Shift_L);
  if (shift && down)
    XTestFakeKeyEvent(dpy, sh, 1, 0);
  XTestFakeKeyEvent(dpy, kc, down, 0);
  if (shift && down)
    {
      XTestFakeKeyEvent(dpy, kc, 0, 0);
      XTestFakeKeyEvent(dpy, sh, 0, 0);
    }
  XSync(dpy, 0);
  pump(40);
}

static void
tap(KeySym sym)
{
  bool shift;
  keycode_for(sym, &shift);
  key(sym, true);
  if (!shift)
    key(sym, false);
}

static void
chord(KeySym mod, KeySym sym)
{
  key(mod, true);
  tap(sym);
  key(mod, false);
}

static void
type(const char *s)
{
  for (; *s; s++)
    tap((KeySym)(unsigned char)*s);
}

static QString
text()
{
  if (entry->hasFocus())
    return entry->text();
  return view->toPlainText();
}

static void
clear()
{
  pump(100);
  view->clear();
  entry->clear();
  pump(50);
}

static void
report(bool ok, const char *what, const QString &got, const char *want = nullptr)
{
  printf("%s %-36s => \"%s\"", ok ? "OK  " : "FAIL", what, got.toUtf8().constData());
  if (!ok && want)
    printf(" (want \"%s\")", want);
  printf("\n");
  if (!ok)
    failures++;
}

static void
check(const char *what, const char *want)
{
  pump(150);
  QString got = text();
  report(got == QString::fromUtf8(want), what, got, want);
  clear();
}

static void
check_pred(const char *what, bool (*pred)(const QString &))
{
  pump(150);
  QString got = text();
  report(pred(got), what, got);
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

static bool
is_kanji_text(const QString &s)
{
  /* Converted: something other than hiragana in it. */
  if (s.isEmpty())
    return false;
  for (QChar c : s)
    if (c.unicode() < 0x3041 || c.unicode() > 0x309f)
      return true;
  return false;
}

static bool is_kanji(const QString &s) { return s == QStringLiteral("漢字") || s == QStringLiteral("感じ"); }
static bool is_kanji_de(const QString &s) { return s == QStringLiteral("漢字で") || s == QStringLiteral("感じで"); }

static bool
is_segmented(const QString &s)
{
  /* 今日は + the rest in another split, the focused part in hiragana. */
  return s.startsWith(QStringLiteral("今日は")) && !s.contains('\n') && s.size() >= 6
    && s.contains(QStringLiteral("い"));
}

static bool
panel_visible()
{
  for (QWindow *w : QGuiApplication::allWindows())
    if (w->objectName() == QLatin1String("nbime-candidates") && w->isVisible())
      return true;
  return false;
}

static void
focus(QWidget *w)
{
  w->setFocus();
  pump(100);
}

static void
run()
{
  XSetInputFocus(dpy, (Window)win->winId(), RevertToParent, CurrentTime);
  win->activateWindow();
  pump(500);
  focus(view);
  printf("im module: %s, engine: %s\n", qgetenv("QT_IM_MODULE").constData(),
	 qgetenv("NBIME_ENGINE").constData());

  printf("-- direct input when off\n");
  type("abc");
  check("off: direct", "abc");

  printf("-- composing (QPlainTextEdit)\n");
  tap(XK_Hangul);			/* the Mac's かな */
  type("nihongo");
  {
    QString t = text();
    report(t.isEmpty(), "preedit not in the text yet", t);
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
  report(panel_visible(), "second Space shows the candidates", QString());
  tap(XK_Escape);
  report(!panel_visible(), "Escape closes the list", QString());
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
  if (qgetenv("NBIME_ENGINE") == "mozlumi")
    {
      type("nihonngp");
      tap(XK_space);
      tap(XK_Return);
      check("mozlumi: a typo fixed", "日本語");
    }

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
  key(XK_Super_L, true);
  tap(XK_Shift_L);
  key(XK_Super_L, false);
  tap(XK_Super_R);
  key(XK_Super_R, true);
  tap(XK_Shift_L);
  key(XK_Super_R, false);
  type("ka");
  tap(XK_Return);
  check("right ⌘ in a chord: no switch", "か");
  key(XK_Super_L, true);
  pump(800);
  key(XK_Super_L, false);
  type("ka");
  tap(XK_Return);
  check("left ⌘ held: no switch", "か");

  if (getenv("NBIME_TYPO"))
    {
      /* Mozlumi's typo fixes (core/nbcore.c, as ../gtk/nbimegtktest
         checks them all): the panel of this client */
      printf("-- Mozlumi: typo fixes\n");
      type("toukyiu");
      shot("qt-suggestions");
      tap(XK_Tab);
      tap(XK_Return);
      check("Tab, Return: the suggestion", "東京");
      type("toukyiu");
      tap(XK_space);
      shot("qt-badge");
      tap(XK_space);
      shot("qt-list");
      tap(XK_Return);
      check("Space twice, Return: the fix", "東京");
      type("dakra");
      tap(XK_Return);
      tap(XK_Return);
      check("Enter twice: the first fix", "だから");
    }

  printf("-- QLineEdit\n");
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
  focus(entry);
  report(entry->text() == QStringLiteral("か"), "focus out commits", entry->text());
  clear();

  printf(failures ? "FAILED (%d failures)\n" : "PASSED (%d failures)\n", failures);
  QCoreApplication::exit(failures != 0);
}

int
main(int argc, char **argv)
{
  QApplication app(argc, argv);
  setvbuf(stdout, nullptr, _IOLBF, 0);
  dpy = XOpenDisplay(nullptr);
  if (dpy == nullptr)
    return 2;
  win = new QWidget;
  win->resize(500, 300);
  QVBoxLayout *box = new QVBoxLayout(win);
  entry = new QLineEdit;
  view = new QPlainTextEdit;
  box->addWidget(entry);
  box->addWidget(view);
  win->show();
  if (argc > 1 && strcmp(argv[1], "--idle") == 0)
    {
      /* For the tray's test: a text view with the focus. */
      view->setFocus();
      return app.exec();
    }
  QTimer::singleShot(500, run);
  return app.exec();
}
