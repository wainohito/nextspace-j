/* nbimeximtest: nbime-xim with an Xlib client (XIM, as xterm uses it),
 * real key events (XTest), the same steps as ../gtk/nbimegtktest. Run it
 * on a spare server (Xvfb) with a window manager, nbime-xim running:
 *   XMODIFIERS=@im=nbime LANG=ja_JP.UTF-8
 *   HOME=<an empty directory> (default settings; learning kept apart)
 *   NBIME_ENGINE=mozc|mozlumi (for nbime-xim, which passes it on)
 *   nbimeximtest [--onthespot]   (nbime-xim with NBIME_XIM_ONTHESPOT=1)
 *   nbimeximtest --idle SECONDS  (nbime-xim with NBIME_XIM_IDLE=SECONDS:
 *                                 the conversion ends and comes back)
 */
#define _GNU_SOURCE
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#include <X11/XKBlib.h>
#include <X11/keysym.h>
#include <X11/extensions/XTest.h>
#include <locale.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <dirent.h>
#include <sys/socket.h>
#include <sys/un.h>

static Display *dpy;
static Window win, win2;
static XIC ic, ic2, cur;
static int failures;
static char text[4096], text2[4096];	/* what each window got */
static char preedit[1024];		/* on-the-spot: what the client draws */
static bool on_the_spot;

static long
now_ms(void)
{
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void
append(char *buf, const char *s, int n)
{
  size_t l = strlen(buf);
  if (l + n < 4095)
    {
      memcpy(buf + l, s, n);
      buf[l + n] = 0;
    }
}

static void
pump(int ms)
{
  long end = now_ms() + ms;
  while (now_ms() < end)
    {
      while (XPending(dpy))
	{
	  XEvent e;
	  XNextEvent(dpy, &e);
	  if (XFilterEvent(&e, None))
	    continue;
	  if (e.type != KeyPress)
	    continue;
	  XIC x = e.xkey.window == win2 ? ic2 : ic;
	  char *buf = e.xkey.window == win2 ? text2 : text;
	  char s[512];
	  KeySym sym = 0;
	  Status st;
	  int n = Xutf8LookupString(x, &e.xkey, s, sizeof s - 1, &sym, &st);
	  if (st == XLookupChars || st == XLookupBoth)
	    {
	      if (n == 1 && (unsigned char)s[0] < 0x20)
		{
		  if (s[0] == 8 && buf[0])
		    {
		      /* BackSpace: one character back */
		      size_t l = strlen(buf);
		      do
			l--;
		      while (l > 0 && ((unsigned char)buf[l] & 0xc0) == 0x80);
		      buf[l] = 0;
		    }
		  continue;		/* Return, Escape...: not text */
		}
	      append(buf, s, n);
	    }
	}
      usleep(5000);
    }
}

static KeyCode
keycode_for(KeySym sym, bool *shift)
{
  KeyCode kc = XKeysymToKeycode(dpy, sym);
  *shift = false;
  if (kc == 0)
    {
      /* A key this keyboard hasn't (Hangul, Muhenkan): a spare keycode. */
      kc = 250;
      KeySym syms[2] = { sym, sym };
      XChangeKeyboardMapping(dpy, kc, 2, syms, 1);
      XSync(dpy, False);
      pump(300);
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

static void
clear(void)
{
  pump(100);
  text[0] = text2[0] = 0;
}

/* What is committed, when it comes: a conversion of Mozlumi's (the typo
   fixes it looks for) may take a while. */
static void
settle(void)
{
  pump(200);
  for (int i = 0; i < 28 && text[0] == 0; i++)
    pump(100);
}

static void
check(const char *what, const char *want)
{
  if (want[0])
    settle();
  else
    pump(200);
  bool ok = strcmp(text, want) == 0;
  printf("%s %-36s => \"%s\"%s%s%s\n", ok ? "OK  " : "FAIL", what, text,
	 ok ? "" : " (want \"", ok ? "" : want, ok ? "" : "\")");
  failures += !ok;
  clear();
}

static void
check_pred(const char *what, bool (*pred)(const char *))
{
  settle();
  bool ok = pred(text);
  printf("%s %-36s => \"%s\"\n", ok ? "OK  " : "FAIL", what, text);
  failures += !ok;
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

static void
check_true(const char *what, bool ok)
{
  printf("%s %-36s\n", ok ? "OK  " : "FAIL", what);
  failures += !ok;
}

/* Converted: something other than hiragana in it. */
static bool
is_kanji_text(const char *s)
{
  if (!*s)
    return false;
  for (const unsigned char *p = (const unsigned char *)s; *p;)
    {
      /* U+3041..U+309F is E3 81 81 .. E3 82 9F */
      if (p[0] == 0xe3 && ((p[1] == 0x81 && p[2] >= 0x81) || (p[1] == 0x82 && p[2] <= 0x9f)))
	p += 3;
      else
	return true;
    }
  return false;
}

static bool is_kanji(const char *s) { return !strcmp(s, "漢字") || !strcmp(s, "感じ"); }
static bool is_kanji_de(const char *s) { return !strcmp(s, "漢字で") || !strcmp(s, "感じで"); }

static bool
is_segmented(const char *s)
{
  return strncmp(s, "今日は", strlen("今日は")) == 0 && strstr(s, "い") != NULL
    && strlen(s) >= 18;
}

/* The candidate window of nbime-xim-conv on the screen. */
static bool
panel_visible(void)
{
  pump(150);
  Window r, p, *kids = NULL;
  unsigned n = 0;
  bool shown = false;
  if (!XQueryTree(dpy, DefaultRootWindow(dpy), &r, &p, &kids, &n))
    return false;
  for (unsigned i = 0; i < n && !shown; i++)
    {
      XClassHint ch = { NULL, NULL };
      XWindowAttributes wa;
      if (XGetClassHint(dpy, kids[i], &ch))
	{
	  if (ch.res_name && strcmp(ch.res_name, "nbime-xim-conv") == 0
	      && XGetWindowAttributes(dpy, kids[i], &wa) && wa.map_state == IsViewable
	      && wa.override_redirect)
	    shown = true;
	  XFree(ch.res_name);
	  XFree(ch.res_class);
	}
    }
  if (kids)
    XFree(kids);
  return shown;
}

/* On-the-spot: the preedit the server asks the client to draw. */
static int cb_start(XIC x, XPointer d, XPointer c) { preedit[0] = 0; return -1; }
static void cb_done(XIC x, XPointer d, XPointer c) { preedit[0] = 0; }
static void
cb_draw(XIC x, XPointer d, XIMPreeditDrawCallbackStruct *c)
{
  /* the whole preedit is sent each time (chg_first 0) */
  if (c->text == NULL)
    {
      preedit[0] = 0;
      return;
    }
  if (c->text->encoding_is_wchar)
    return;
  snprintf(preedit, sizeof preedit, "%s", c->text->string.multi_byte);
}
static void cb_caret(XIC x, XPointer d, XIMPreeditCaretCallbackStruct *c) {}

/* nbime-xim-conv processes */
static int
conv_count(void)
{
  int n = 0;
  DIR *d = opendir("/proc");
  struct dirent *e;
  while (d && (e = readdir(d)) != NULL)
    {
      char path[300], comm[64] = "";
      snprintf(path, sizeof path, "/proc/%s/comm", e->d_name);
      FILE *f = fopen(path, "r");
      if (f == NULL)
	continue;
      if (fgets(comm, sizeof comm, f) && strncmp(comm, "nbime-xim-conv", 14) == 0)
	n++;
      fclose(f);
    }
  if (d)
    closedir(d);
  return n;
}

/* What the tray sends: ENABLE 0|1 on xim-<pid>.sock */
static bool
tray_says(const char *msg)
{
  struct sockaddr_un sa = { .sun_family = AF_UNIX };
  snprintf(sa.sun_path, sizeof sa.sun_path, "/tmp/nbime-%u/xim-%d.sock", (unsigned)getuid(), (int)getpid());
  int fd = socket(AF_UNIX, SOCK_DGRAM, 0);
  bool ok = fd >= 0 && sendto(fd, msg, strlen(msg), 0, (struct sockaddr *)&sa, sizeof sa) >= 0;
  if (fd >= 0)
    close(fd);
  pump(200);
  return ok;
}

static void
idle_test(int seconds)
{
  printf("-- the conversion ends after %d s without a key\n", seconds);
  tap(XK_Hangul);
  type("ka");
  tap(XK_Return);
  check("Japanese on", "か");
  check_true("conversion running", conv_count() == 1);
  pump((seconds + 3) * 1000);
  check_true("conversion ended", conv_count() == 0);
  type("ka");
  tap(XK_Return);
  check("next key: back, still Japanese", "か");
  check_true("conversion running again", conv_count() == 1);
  check_true("tray: ENABLE 0 reaches it", tray_says("ENABLE\t0"));
  type("ka");
  check("tray off: direct", "ka");
  tray_says("ENABLE\t1");
  tap(XK_Hangul_Hanja);
  type("ka");
  check("英数: off", "ka");
}

static XIC
make_ic(XIM im, Window w)
{
  XPoint spot = { 10, 30 };
  if (on_the_spot)
    {
      static XIMCallback s, dn, dr, cr;
      s.callback = (XIMProc)cb_start;
      dn.callback = (XIMProc)cb_done;
      dr.callback = (XIMProc)cb_draw;
      cr.callback = (XIMProc)cb_caret;
      XVaNestedList l = XVaCreateNestedList(0, XNPreeditStartCallback, &s,
					    XNPreeditDoneCallback, &dn,
					    XNPreeditDrawCallback, &dr,
					    XNPreeditCaretCallback, &cr, NULL);
      XIC x = XCreateIC(im, XNInputStyle, XIMPreeditCallbacks | XIMStatusNothing,
			XNClientWindow, w, XNFocusWindow, w, XNPreeditAttributes, l, NULL);
      XFree(l);
      return x;
    }
  /* Xlib wants a font set with the spot, as xterm gives */
  static XFontSet fs;
  if (fs == NULL)
    {
      char **missing = NULL, *def = NULL;
      int nmissing = 0;
      fs = XCreateFontSet(dpy, "-*-*-medium-r-normal--14-*-*-*-*-*-*-*,*", &missing, &nmissing, &def);
      if (missing)
	XFreeStringList(missing);
    }
  XVaNestedList l = XVaCreateNestedList(0, XNSpotLocation, &spot, XNFontSet, fs, NULL);
  XIC x = XCreateIC(im, XNInputStyle, XIMPreeditPosition | XIMStatusNothing,
		    XNClientWindow, w, XNFocusWindow, w, XNPreeditAttributes, l, NULL);
  XFree(l);
  return x;
}

static void
focus_window(Window w, XIC x)
{
  if (cur != NULL && cur != x)
    XUnsetICFocus(cur);
  XSetInputFocus(dpy, w, RevertToParent, CurrentTime);
  XSetICFocus(x);
  cur = x;
  XSync(dpy, False);
  pump(300);
}

int
main(int argc, char **argv)
{
  setvbuf(stdout, NULL, _IOLBF, 0);
  on_the_spot = argc > 1 && strcmp(argv[1], "--onthespot") == 0;
  if (!setlocale(LC_ALL, ""))
    fprintf(stderr, "no locale\n");
  if (!XSetLocaleModifiers(""))
    fprintf(stderr, "XSetLocaleModifiers failed\n");
  dpy = XOpenDisplay(NULL);
  if (dpy == NULL)
    return 2;
  XIM im = XOpenIM(dpy, NULL, NULL, NULL);
  if (im == NULL)
    {
      printf("FAIL XOpenIM (XMODIFIERS=%s)\n", getenv("XMODIFIERS"));
      return 1;
    }
  int scr = DefaultScreen(dpy);
  for (int i = 0; i < 2; i++)
    {
      Window w = XCreateSimpleWindow(dpy, RootWindow(dpy, scr), 50 + 520 * i, 50, 500, 300, 1,
				     BlackPixel(dpy, scr), WhitePixel(dpy, scr));
      XClassHint ch = { "nbimeximtest", "NBIMEXIMTest" };
      XSetClassHint(dpy, w, &ch);
      long pid = getpid();
      XChangeProperty(dpy, w, XInternAtom(dpy, "_NET_WM_PID", False), XA_CARDINAL, 32,
		      PropModeReplace, (unsigned char *)&pid, 1);
      XSelectInput(dpy, w, KeyPressMask | KeyReleaseMask | FocusChangeMask | ExposureMask);
      XMapWindow(dpy, w);
      *(i ? &win2 : &win) = w;
    }
  XSync(dpy, False);
  pump(500);
  ic = make_ic(im, win);
  ic2 = make_ic(im, win2);
  if (ic == NULL || ic2 == NULL)
    {
      printf("FAIL XCreateIC\n");
      return 1;
    }
  /* the keys the server asks for, releases too */
  long mask = 0;
  XGetICValues(ic, XNFilterEvents, &mask, NULL);
  XSelectInput(dpy, win, KeyPressMask | KeyReleaseMask | FocusChangeMask | ExposureMask | mask);
  XSelectInput(dpy, win2, KeyPressMask | KeyReleaseMask | FocusChangeMask | ExposureMask | mask);
  focus_window(win, ic);
  printf("XIM: %s, style: %s\n", getenv("XMODIFIERS"), on_the_spot ? "on-the-spot" : "over-the-spot");
  if (argc > 2 && strcmp(argv[1], "--idle") == 0)
    {
      idle_test(atoi(argv[2]));
      printf(failures ? "FAILED (%d failures)\n" : "PASSED (%d failures)\n", failures);
      return failures != 0;
    }

  printf("-- direct input when off\n");
  type("abc");
  check("off: direct", "abc");

  printf("-- composing\n");
  tap(XK_Hangul);			/* the Mac's かな */
  type("nihongo");
  pump(150);
  check_true("preedit not in the text yet", text[0] == 0);
  if (on_the_spot)
    check_true("on-the-spot: the client draws it", strcmp(preedit, "にほんご") == 0);
  else
    check_true("over-the-spot: the server's window", panel_visible());
  tap(XK_Return);
  check("romaji, Return", "にほんご");
  if (!on_the_spot)
    check_true("the window goes with the reading", !panel_visible());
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
  check_true("second Space shows the candidates", panel_visible());
  tap(XK_Escape);
  if (on_the_spot)
    check_true("Escape closes the list", !panel_visible());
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
      shot("xim-suggestions");
      tap(XK_Tab);
      tap(XK_Return);
      check("Tab, Return: the suggestion", "東京");
      type("toukyiu");
      tap(XK_space);
      shot("xim-badge");
      tap(XK_space);
      shot("xim-list");
      tap(XK_Return);
      check("Space twice, Return: the fix", "東京");
      type("dakra");
      tap(XK_Return);
      tap(XK_Return);
      check("Enter twice: the first fix", "だから");
    }

  printf("-- the tray\n");
  check_true("tray: ENABLE 1 sent", tray_says("ENABLE\t1"));
  type("ka");
  tap(XK_Return);
  check("tray on: Japanese", "か");
  type("ka");
  check_true("tray: ENABLE 0 sent", tray_says("ENABLE\t0"));
  check("tray off: the reading goes in", "か");
  type("ka");
  check("tray off: direct", "ka");
  tray_says("ENABLE\t1");

  printf("-- two windows, focus\n");
  type("ka");
  focus_window(win2, ic2);
  pump(200);
  {
    bool ok = strcmp(text, "か") == 0;
    printf("%s %-36s => \"%s\"\n", ok ? "OK  " : "FAIL", "focus out commits", text);
    failures += !ok;
    clear();
  }
  type("ka");
  tap(XK_Return);
  pump(200);
  {
    bool ok = strcmp(text2, "か") == 0 && text[0] == 0;
    printf("%s %-36s => \"%s\"\n", ok ? "OK  " : "FAIL", "the other window: same mode", text2);
    failures += !ok;
    clear();
  }
  type("ka");
  pump(100);
  {
    char *r = XmbResetIC(ic2);
    bool ok = r != NULL && strcmp(r, "か") == 0;
    printf("%s %-36s => \"%s\"\n", ok ? "OK  " : "FAIL", "XmbResetIC returns the reading", r ? r : "(null)");
    failures += !ok;
    if (r)
      XFree(r);
    clear();
  }
  type("ka");
  tap(XK_Return);
  check_true("after the reset: composing again", strcmp(text2, "か") == 0);
  clear();

  printf(failures ? "FAILED (%d failures)\n" : "PASSED (%d failures)\n", failures);
  XDestroyIC(ic);
  XDestroyIC(ic2);
  XCloseIM(im);
  XCloseDisplay(dpy);
  return failures != 0;
}
