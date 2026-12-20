/* nbimetest: drives NBInputMethod.bundle through a real NSTextView with
   synthetic key events (interpretKeyEvents:, as NSTextView's keyDown:
   does), and checks the text in the view: the inline preedit while
   composing, and what is committed.
   usage: nbimetest BUNDLE   (engine: the nbimetest NBIMEngine default) */
#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSDisplayServer.h>
#include <X11/Xlib.h>
#include <X11/extensions/XTest.h>

#define WS_EVENT_KEY_DOWN 1
#define WS_EVENT_KEY_UP 0
#include <string.h>

static NSTextView *tv;
static int failures;
static NSString *learningPath;
static NSData *savedLearning;

static void
restore_learning(void)
{
  if (savedLearning)
    [savedLearning writeToFile: learningPath atomically: YES];
  else
    [[NSFileManager defaultManager] removeItemAtPath: learningPath error: NULL];
}

/* A text field's owner, as Workspace's name editor: the name is the
   field's stringValue when Return sends the action or editing ends. */
@interface FieldOwner : NSObject
@property (copy) NSString *acted;
@property (copy) NSString *ended;
@property (copy) NSString *atReturn;
@end
@implementation FieldOwner
- (void) act: (NSTextField *)f { self.acted = [f stringValue]; }
- (void) controlTextDidEndEditing: (NSNotification *)n
{ self.ended = [[n object] stringValue]; }
/* As Workspace's folder windows: the name is taken at Return. */
- (BOOL) control: (NSControl *)c textView: (NSTextView *)v doCommandBySelector: (SEL)sel
{
  if (sel_isEqual(sel, @selector(insertNewline:)) && getenv("FIELD_PROBE"))
    self.atReturn = [c stringValue];
  return NO;
}
@end

static void
key(NSString *chars, NSUInteger mods)
{
  NSEvent *e = [NSEvent keyEventWithType: NSKeyDown
				location: NSZeroPoint
			   modifierFlags: mods
			       timestamp: 0
			    windowNumber: [[tv window] windowNumber]
				 context: nil
			      characters: chars
	     charactersIgnoringModifiers: chars
			       isARepeat: NO
				 keyCode: 0];
  [tv interpretKeyEvents: [NSArray arrayWithObject: e]];
}

/* A real X key event (XTest), as the X server sends it when the key is
   pressed: through libs-back's X11 event code and -[NSApplication
   sendEvent:], where the IME takes the Japanese mode keys. A keysym the
   keymap lacks (Xvfb's US map has no 半角/全角) is put on a spare keycode. */
static Display *
xdisplay(void)
{
  Class server = NSClassFromString(@"XGServer");
  SEL sel = @selector(xDisplay);
  return ((Display *(*)(id, SEL))[server methodForSelector: sel])(server, sel);
}

static void
pump(NSTimeInterval secs)
{
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow: secs];
  NSEvent *e;
  while ((e = [NSApp nextEventMatchingMask: NSAnyEventMask untilDate: until
				   inMode: NSDefaultRunLoopMode dequeue: YES]) != nil)
    [NSApp sendEvent: e];
}

static void
wsevent(int type, unsigned keysym)
{
  Display *d = xdisplay();
  KeySym ks = keysym;
  KeyCode kc = XKeysymToKeycode(d, ks);
  if (kc == 0)
    {
      kc = 250;
      XChangeKeyboardMapping(d, kc, 1, &ks, 1);
      XSync(d, False);
      pump(0.1);			/* MappingNotify */
    }
  XTestFakeKeyEvent(d, kc, type == WS_EVENT_KEY_DOWN, 0);
  XSync(d, False);			/* the server has it: now read it back */
  pump(0.15);
}

static void
wskey(unsigned keysym)
{
  wsevent(WS_EVENT_KEY_DOWN, keysym);
  wsevent(WS_EVENT_KEY_UP, keysym);
}

static void
type(NSString *s)
{
  for (NSUInteger i = 0; i < [s length]; i++)
    key([s substringWithRange: NSMakeRange(i, 1)], 0);
}

static void
special(unichar c)
{
  key([NSString stringWithCharacters: &c length: 1], 0);
}

static void
special_mods(unichar c, NSUInteger mods)
{
  key([NSString stringWithCharacters: &c length: 1], mods);
}

/* Segments as shown inline: runs of the underline attribute, the thick
   one is the focused segment, in [brackets]. */
static NSString *
segments(void)
{
  NSTextStorage *ts = [tv textStorage];
  NSMutableString *out = [NSMutableString string];
  NSUInteger i = 0;
  while (i < [ts length])
    {
      NSRange r;
      NSNumber *seg = [ts attribute: @"NBSegment" atIndex: i
		     longestEffectiveRange: &r inRange: NSMakeRange(i, [ts length] - i)];
      NSNumber *u = [ts attribute: NSUnderlineStyleAttributeName atIndex: i effectiveRange: NULL];
      if (seg == nil)
	u = nil;
      NSString *s = [[ts string] substringWithRange: r];
      if (u == nil || [u intValue] == 0)
	[out appendString: s];
      else if ([u intValue] == NSUnderlineStyleThick)
	[out appendFormat: @"[%@]", s];
      else
	[out appendFormat: @"(%@)", s];
      i = NSMaxRange(r);
    }
  return out;
}

/* NBIME_SHOT=DIR: the screen as it is, in DIR/<name>.png (to look at). */
static void
shot(const char *name)
{
  const char *dir = getenv("NBIME_SHOT");
  if (dir == NULL)
    return;
  pump(0.3);
  char cmd[512];
  snprintf(cmd, sizeof cmd, "import -window root png:%s/%s.png", dir, name);
  if (system(cmd) != 0)
    printf("     (no screenshot %s)\n", name);
}

static void
check(NSString *what, NSString *got, NSString *want)
{
  BOOL ok = want == nil || [got isEqualToString: want];
  if (!ok)
    failures++;
  printf("%s %-36s => \"%s\"%s%s%s\n", want == nil ? "    " : ok ? "OK  " : "FAIL",
	 [what UTF8String], [got UTF8String],
	 ok ? "" : " (want \"", ok ? "" : [want UTF8String], ok ? "" : "\")");
}

/* The committed text; clears the view for the next case. */
static void
expect(NSString *what, NSString *want)
{
  check(what, [[tv string] copy], want);
  [tv setString: @""];
}

int
main(int argc, char **argv)
{
  @autoreleasepool
    {
      setvbuf(stdout, NULL, _IOLBF, 0);
      [NSApplication sharedApplication];
      NSBundle *b = [NSBundle bundleWithPath: [NSString stringWithUTF8String: argv[1]]];
      if (![b load])
	{
	  fprintf(stderr, "can't load %s\n", argv[1]);
	  return 1;
	}
      (void)[[[b principalClass] alloc] init];
      if (![[NSInputManager currentInputManager] respondsToSelector: @selector(engine)])
	{
	  printf("the IME is not active here (ExcludedApps?)\n");
	  return 1;
	}
      /* The tests learn: keep the user's learning out of it, and put it
	 back at the end. */
      learningPath = [NSHomeDirectory() stringByAppendingPathComponent:
					  @"Library/NBIME/learning.plist"];
      savedLearning = [NSData dataWithContentsOfFile: learningPath];
      [[NSFileManager defaultManager] removeItemAtPath: learningPath error: NULL];
      atexit(restore_learning);

      printf("input manager: %s, engine: %s\n",
	     [NSStringFromClass([[NSInputManager currentInputManager] class]) UTF8String],
	     [[(id)[NSInputManager currentInputManager] performSelector: @selector(engine)] UTF8String]);

      NSWindow *w = [[NSWindow alloc] initWithContentRect: NSMakeRect(200, 300, 400, 200)
						 styleMask: NSTitledWindowMask
						   backing: NSBackingStoreBuffered
						     defer: NO];
      tv = [[NSTextView alloc] initWithFrame: NSMakeRect(0, 0, 400, 200)];
      [w setContentView: tv];
      [w makeFirstResponder: tv];
      [w makeKeyAndOrderFront: nil];	/* X key events need a key window */
      pump(0.5);
      [tv setAllowsUndo: YES];
      [[tv undoManager] removeAllActions];

      key(@" ", NSControlKeyMask);			/* Japanese on */

      printf("-- inline preedit\n");
      [tv insertText: @"前"];
      type(@"nihong");
      check(@"composing shows inline", segments(), @"前(にほんg)");
      check(@"caret at the end of preedit", NSStringFromRange([tv selectedRange]), @"{location=5, length=0}");
      type(@"o"); special(' ');
      check(@"converting shows inline", segments(), @"前[日本語]");
      special(NSCarriageReturnCharacter);
      check(@"committed, no underline left", segments(), @"前日本語");
      expect(@"text after commit", @"前日本語");

      printf("-- forms do not commit\n");
      type(@"nihongo"); special(NSF7FunctionKey);
      check(@"F7 katakana, still composing", segments(), @"[ニホンゴ]");
      special(NSF8FunctionKey);
      check(@"F8 half-width katakana", segments(), @"[ﾆﾎﾝｺﾞ]");
      special(NSF6FunctionKey);
      check(@"F6 hiragana", segments(), @"[にほんご]");
      special(NSF10FunctionKey);
      check(@"F10 half-width romaji", segments(), @"[nihongo]");
      special(NSF10FunctionKey);
      check(@"F10 again: upper case", segments(), @"[NIHONGO]");
      special(NSF10FunctionKey);
      check(@"F10 again: capitalized", segments(), @"[Nihongo]");
      special(NSF9FunctionKey);
      check(@"F9 full-width romaji", segments(), @"[ｎｉｈｏｎｇｏ]");
      key(@"i", NSControlKeyMask);
      check(@"Control-I katakana", segments(), @"[ニホンゴ]");
      special(NSCarriageReturnCharacter);
      expect(@"Return commits the form", @"ニホンゴ");

      type(@"tokyo"); special(NSF7FunctionKey); special(NSDeleteCharacter);
      check(@"BackSpace after F7: reading again", segments(), @"(ときょ)");
      special(0x1b);
      expect(@"Escape cancels", @"");

      printf("-- segments\n");
      type(@"watasihanihongowohanasimasu"); special(' ');
      NSString *first = segments();
      check(@"segments", first, nil);
      special(NSRightArrowFunctionKey);
      check(@"Right moves the focus", segments(), nil);
      special_mods(NSLeftArrowFunctionKey, NSShiftKeyMask);
      check(@"Shift-Left shrinks the segment", segments(), nil);
      special_mods(NSRightArrowFunctionKey, NSShiftKeyMask);
      check(@"Shift-Right grows it back", segments(), nil);
      special(' ');
      check(@"Space opens the list (2nd cand)", segments(), nil);
      special(' ');
      check(@"Space again (3rd cand)", segments(), nil);
      special(0x1b);
      check(@"Escape closes the list", segments(), nil);
      special(NSCarriageReturnCharacter);
      expect(@"Return commits all segments", nil);

      type(@"kisyadekisyasita"); special(' ');
      check(@"homophones", segments(), nil);
      special(NSRightArrowFunctionKey); special(' ');
      NSString *before = segments();
      special(' ');
      check(@"cycle the 2nd segment", segments(), nil);
      if ([before isEqualToString: segments()])
	{
	  failures++;
	  printf("FAIL the 2nd segment did not change\n");
	}
      special(NSCarriageReturnCharacter);
      expect(@"committed", nil);

      printf("-- context\n");
      [tv insertText: @"取材を終えた記者は、"];
      type(@"kisyadekisyasita"); special(' ');
      check(@"with left context", segments(), nil);
      special(NSCarriageReturnCharacter);
      expect(@"committed", nil);

      printf("-- undo\n");
      NSUndoManager *um = [tv undoManager];
      [um removeAllActions];
      type(@"nihongo");
      check(@"composing records no undo", [um canUndo] ? @"YES" : @"NO", @"NO");
      special(' '); special(NSRightArrowFunctionKey); special(NSF7FunctionKey);
      check(@"converting records no undo", [um canUndo] ? @"YES" : @"NO", @"NO");
      special(NSCarriageReturnCharacter);
      check(@"the commit is undoable", [um canUndo] ? @"YES" : @"NO", @"YES");
      expect(@"committed", nil);

      printf("-- settings\n");
      {
	/* As the settings app does, from another process: the file, then
	   the notification. */
	NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:
			     @"Library/Preferences/org.nextbsd.NBInputMethod.plist"];
	NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile: path];
	void (^set)(NSDictionary *) = ^(NSDictionary *extra) {
	  NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary: saved];
	  [m addEntriesFromDictionary: extra];
	  [m writeToFile: path atomically: YES];
	  [[NSDistributedNotificationCenter defaultCenter]
	    postNotificationName: @"org.nextbsd.NBInputMethod.settingsChanged"
			  object: nil userInfo: nil deliverImmediately: YES];
	  [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.5]];
	};
	set(@{@"Punctuation": @1, @"FullWidthSpace": @YES});
	type(@"a,i."); special(NSCarriageReturnCharacter);
	expect(@"punctuation ，．", @"あ，い．");
	type(@"a"); special(NSCarriageReturnCharacter);
	special(' ');
	special_mods(' ', NSShiftKeyMask);
	expect(@"space: full, Shift half", @"あ\u3000 ");
	set(@{@"Punctuation": @0, @"FullWidthSpace": @NO});
	type(@"a,"); special(NSCarriageReturnCharacter); special(' ');
	expect(@"punctuation 、 and half space", @"あ、 ");
	/* The toggle key. Japanese is on here. */
	set(@{@"ToggleKey": @"alt-grave"});
	key(@" ", NSControlKeyMask);		/* not the toggle now */
	type(@"ka"); special(NSCarriageReturnCharacter);
	expect(@"Ctrl+Space no longer toggles", @"か");
	key(@"`", NSAlternateKeyMask);		/* off */
	type(@"ka");
	expect(@"Alt+` toggles", @"ka");
	key(@"`", NSAlternateKeyMask);		/* on again */
	set(@{@"ToggleKey": @"none"});
	key(@" ", NSControlKeyMask);
	key(@"`", NSAlternateKeyMask);
	type(@"ka"); special(NSCarriageReturnCharacter);
	expect(@"none: no key toggles (Alt+` types)", @"`か");
	set(@{@"ToggleKey": @"ctrl-space"});
	if (saved != nil)
	  [saved writeToFile: path atomically: YES];
	else
	  [[NSFileManager defaultManager] removeItemAtPath: path error: NULL];
	[[NSDistributedNotificationCenter defaultCenter]
	  postNotificationName: @"org.nextbsd.NBInputMethod.settingsChanged"
			object: nil userInfo: nil deliverImmediately: YES];
      }

      printf("-- learning\n");
      {
	[[NSFileManager defaultManager] removeItemAtPath: learningPath error: NULL];
	type(@"kisya"); special(' ');
	NSString *first = [[tv string] copy];
	special(' '); special(' ');		/* the list, its 3rd */
	NSString *second = [[tv string] copy];
	special(NSCarriageReturnCharacter);
	expect(@"chose another candidate", second);
	type(@"kisya"); special(' ');
	check(@"learned: comes first", [[tv string] copy], second);
	special(' ');				/* the list: the next one */
	check(@"then the engine's first", [[tv string] copy], first);
	special(NSCarriageReturnCharacter);
	expect(@"choosing it learns it back", first);
	type(@"kisya"); special(' ');
	check(@"learned back", [[tv string] copy], first);
	special(NSCarriageReturnCharacter);
	[tv setString: @""];
	[[NSFileManager defaultManager] removeItemAtPath: learningPath error: NULL];
	/* F7 is a display form: not learned. */
	type(@"nihongo"); special(' '); special(NSF7FunctionKey);
	special(NSCarriageReturnCharacter);
	[tv setString: @""];
	type(@"nihongo"); special(' ');
	check(@"F7 not learned", [[tv string] copy], @"日本語");
	special(0x1b); special(0x1b);
	[tv setString: @""];
	[[NSFileManager defaultManager] removeItemAtPath: learningPath error: NULL];
	printf("     (first %s, second %s)\n", [first UTF8String], [second UTF8String]);
      }

      printf("-- text field (field editor)\n");
      {
	NSTextField *field = [[NSTextField alloc] initWithFrame: NSMakeRect(10, 10, 200, 22)];
	FieldOwner *owner = [FieldOwner new];
	[field setStringValue: @"New Folder"];
	[field setDelegate: (id)owner];
	[field setTarget: owner];
	[field setAction: @selector(act:)];
	[tv addSubview: field];
	/* Drawn, as on screen: the cell knows its control, and its
	   stringValue takes the field editor's text. */
	[[field cell] setControlView: field];
	[w makeFirstResponder: field];
	NSTextView *saved = tv;
	tv = (NSTextView *)[w firstResponder];
	[tv selectAll: nil];
	type(@"nihongo"); special(' ');
	special(NSCarriageReturnCharacter);	/* commits */
	check(@"field editor text", [[tv string] copy], @"日本語");
	check(@"field stringValue before Return", [field stringValue], @"日本語");
	special(NSCarriageReturnCharacter);	/* ends editing */
	check(@"action got", owner.acted ? owner.acted : @"(none)", @"日本語");
	check(@"end editing got", owner.ended ? owner.ended : @"(none)", @"日本語");
	if (getenv("FIELD_PROBE"))
	  {
	    [field setStringValue: @"New Folder"];
	    [w makeFirstResponder: field];
	    tv = (NSTextView *)[w firstResponder];
	    [tv selectAll: nil];
	    key(@" ", NSControlKeyMask);	/* off */
	    type(@"abc");
	    check(@"probe: ascii stringValue", [field stringValue], nil);
	    key(@" ", NSControlKeyMask);	/* on */
	    [tv insertText: @"X"];
	    check(@"probe: insertText stringValue", [field stringValue], nil);
	    type(@"a");
	    check(@"probe: preedit stringValue", [field stringValue], nil);
	    special(NSCarriageReturnCharacter);
	    check(@"probe: committed stringValue", [field stringValue], nil);
	    owner.atReturn = nil;
	    key(@" ", NSControlKeyMask);	/* off */
	    type(@"xyz");
	    special(NSCarriageReturnCharacter);
	    check(@"probe: ASCII, IME off, at Return", owner.atReturn ?: @"(none)", nil);
	  }
	tv = saved;
	[field removeFromSuperview];
	[w makeFirstResponder: tv];
      }

      if (getenv("NBIME_TYPO"))
	{
	  /* Mozlumi's typo fixes as its manual shows them
	     (note.curren-lumi.blog/mozlumi-manual); an engine server of v4. */
	  printf("-- Mozlumi: typo fixes\n");
	  Class pc = NSClassFromString(@"NBCandidatePanel");
	  NSView *pv = [(NSWindow *)[pc performSelector: @selector(sharedPanel)] contentView];
	  NSWindow *pw = [pv window];
#define PANEL(k) ([pw isVisible] ? [[pv valueForKey: k] description] : @"(hidden)")
#define JOINED(k) ([pw isVisible] && [pv valueForKey: k] \
		   ? [[pv valueForKey: k] componentsJoinedByString: @"|"] : @"(hidden)")
	  type(@"toukyiu");
	  shot("gnustep-suggestions");
	  check(@"typing: suggestions", JOINED(@"candidates"), @"東京|等級|東急");
	  check(@"typing: the fixes marked", JOINED(@"notes"), @"補正|補正|補正");
	  if (getenv("NBIME_SHOT"))
	    printf("     panel %s, view %s, needed %s\n", [NSStringFromRect([pw frame]) UTF8String],
		   [NSStringFromRect([pv frame]) UTF8String],
		   [NSStringFromSize(((NSSize (*)(id, SEL))[pv methodForSelector: @selector(neededSize)])(pv, @selector(neededSize))) UTF8String]);
	  special(NSTabCharacter);
	  check(@"Tab chooses: shown inline", segments(), @"[東京]");
	  special(NSCarriageReturnCharacter);
	  expect(@"Tab, Return: the suggestion", @"東京");
	  type(@"kqisya"); special(NSTabCharacter); special(NSTabCharacter); type(@"ha");
	  special(NSCarriageReturnCharacter);
	  expect(@"typing on commits the suggestion", @"会社は");
	  type(@"toukyiu"); special(' ');
	  check(@"Space: the badge", PANEL(@"badge"), @"補正：東京");
	  shot("gnustep-badge");
	  special(' ');
	  shot("gnustep-list");
	  NSArray *c = [pw isVisible] ? [pv valueForKey: @"candidates"] : nil;
	  NSArray *n = [pw isVisible] ? [pv valueForKey: @"notes"] : nil;
	  check(@"list: the fix second", [c count] > 1 ? [c objectAtIndex: 1] : @"", @"東京");
	  check(@"list: marked", [n count] > 1 ? [n objectAtIndex: 1] : @"", @"補正");
	  special(NSCarriageReturnCharacter);
	  expect(@"Space twice, Return: the fix", @"東京");
	  type(@"syooryuukenwoutu"); special(' '); special(' ');
	  check(@"a fix of them all: one segment", segments(), @"[昇竜拳を打つ]");
	  special(NSCarriageReturnCharacter);
	  expect(@"a fix of the whole sentence", @"昇竜拳を打つ");
	  type(@"kyouhaiitenkidesyne"); special(' '); special(' ');
	  special(NSCarriageReturnCharacter);
	  expect(@"a fix in the sentence", @"今日はいい天気ですね");
	  type(@"syooryuukenwoutu");
	  for (int i = 0; i < 5; i++)
	    special(' ');
	  special(NSCarriageReturnCharacter);
	  expect(@"past the fixes: the segments again", @"諸おリュウケンを打つ");
	  type(@"yokuyary"); special(' '); special(NSCarriageReturnCharacter);
	  expect(@"romaji left at the end: fixed first", @"よくやる");
	  type(@"dakra"); special(NSCarriageReturnCharacter);
	  check(@"Enter: the fixes, not committed", segments(), @"[だから]");
	  special(NSCarriageReturnCharacter);
	  expect(@"Enter twice: the first fix", @"だから");
	  type(@"dakra"); special(NSCarriageReturnCharacter); special(0x1b);
	  special(NSCarriageReturnCharacter);
	  expect(@"Enter, Escape, Enter: as typed", @"だkら");
	  type(@"shinbun"); special(NSCarriageReturnCharacter);
	  expect(@"Enter: a last n is ん", @"しんぶん");
	}

      printf("-- Japanese keys (backend)\n");
      wskey(0xff34);				/* 英数 (Hangul_Hanja) */
      type(@"ka");
      expect(@"英数: direct", @"ka");
      wskey(0xff31);				/* かな (Hangul) */
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"かな: Japanese", @"か");
      wskey(0xff31);
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"かな again: still Japanese", @"か");
      wskey(0xff2a);				/* 半角/全角 */
      type(@"ka");
      expect(@"半角/全角: direct", @"ka");
      wskey(0xff2a);
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"半角/全角: Japanese", @"か");
      type(@"nihongo");
      wskey(0xff22);				/* 無変換: off, commits */
      type(@"x");
      expect(@"無変換: commits, direct", @"にほんごx");
      wskey(0xff23);				/* 変換: on */
      type(@"nihongo");
      wskey(0xff23);				/* 変換 while composing: convert */
      special(NSCarriageReturnCharacter);
      expect(@"変換: on, then converts", @"日本語");

      printf("-- Command alone (US keyboard)\n");
      wskey(0xffeb);				/* left ⌘ */
      type(@"ka");
      expect(@"left ⌘ alone: direct", @"ka");
      wskey(0xffec);				/* right ⌘ */
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"right ⌘ alone: Japanese", @"か");
      wsevent(WS_EVENT_KEY_DOWN, 0xffeb);	/* left ⌘ + Shift: a chord */
      wskey(0xffe1);
      wsevent(WS_EVENT_KEY_UP, 0xffeb);
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"left ⌘ in a chord: no switch", @"か");
      wsevent(WS_EVENT_KEY_DOWN, 0xffeb);	/* left ⌘ held */
      [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.8]];
      wsevent(WS_EVENT_KEY_UP, 0xffeb);
      type(@"ka"); special(NSCarriageReturnCharacter);
      expect(@"left ⌘ held: no switch", @"か");

      key(@" ", NSControlKeyMask);			/* Japanese off */
      type(@"abc");
      expect(@"direct input when off", @"abc");

      printf("%s (%d failures)\n", failures ? "FAILED" : "PASSED", failures);
      return failures ? 1 : 0;
    }
}
