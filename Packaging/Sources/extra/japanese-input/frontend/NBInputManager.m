#import "NBInputManager.h"
#import "NBRomaji.h"
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>
#import "NBEngineClient.h"
#import "NBCandidatePanel.h"
#import "NBIMEShared.h"
#import "NBLearning.h"

NSString * const NBInputMethodStateNotification = @"org.nextbsd.NBInputMethod.state";
static NSString * const NBEngineChangeRequest = @"org.nextbsd.NBInputMethod.setEngine";
static NSString * const NBModeChangeRequest = @"org.nextbsd.NBInputMethod.setEnabled";
static NSString * const NBStateQuery = @"org.nextbsd.NBInputMethod.query";

#define LEFT_CONTEXT_LENGTH 40

typedef enum { NBIdle, NBComposing, NBConverting } NBState;

/* The forms F6..F10 (and Control-U, I, O, P, T) turn the reading into. */
typedef enum {
  NBFormNone = 0, NBFormHiragana, NBFormKatakana, NBFormHalfKatakana,
  NBFormFullAlnum, NBFormHalfAlnum
} NBForm;

static void
nblog(NSString *fmt, ...)
{
  static BOOL checked, on;
  if (!checked)
    {
      on = [[NSUserDefaults standardUserDefaults] boolForKey: @"NBIMDebug"];
      checked = YES;
    }
  if (!on)
    return;
  va_list ap;
  va_start(ap, fmt);
  NSString *s = [[NSString alloc] initWithFormat: fmt arguments: ap];
  va_end(ap);
  NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:
				       @"Library/Logs/NBInputMethod.log"];
  FILE *f = fopen([path fileSystemRepresentation], "a");
  if (f != NULL)
    {
      fprintf(f, "[%s %d] %s\n", [[[NSProcessInfo processInfo] processName] UTF8String],
	      (int)getpid(), [s UTF8String]);
      fclose(f);
    }
}

@implementation NBInputManager
{
  BOOL _enabled;
  BOOL _fullWidthSpace;
  NSString *_toggleKey;		/* ToggleKey */
  NSString *_engineName;
  NBEngineClient *_client;
  int _controlFd;

  NBState _state;
  NBRomaji *_romaji;
  NSMutableArray *_segments;	/* NBSegment, while converting */
  NSInteger _focus;		/* the segment being worked on */
  BOOL _showList;		/* the candidate list is open */
  NBForm _lastForm;		/* for F9/F10 case cycling */
  NSInteger _formStep;

  id _target;			/* the text client we compose for */
  NSString *_context;		/* text before the composition */

  /* Inline (on-the-spot) preedit, for NSTextView clients. */
  BOOL _inline;
  /* Other clients that take marked text (NSTextInput: WebKit's WebView)
     draw the preedit themselves. */
  BOOL _marked;
  /* A letter was typed with Shift: the rest of this reading is typed as
     it is (Mozc's and MS-IME's temporary alphanumeric input). */
  BOOL _alphaRun;
  NSRange _markedRange;
  NSDictionary *_typingAttributes;
}

+ (instancetype) sharedManager
{
  static NBInputManager *shared;
  if (shared == nil)
    shared = [[NBInputManager alloc] initWithName: nil host: nil];
  return shared;
}

- (NSInputManager *) initWithName: (NSString *)name host: (NSString *)host
{
  if ((self = (NBInputManager *)[super initWithName: name host: host]) != nil)
    {
      /* The app's own NBIMEngine default (for tests) wins over the
	 shared setting the Dock extra writes. */
      NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
      _engineName = NBIMESetting(@"Engine");
      if ([[d persistentDomainForName: [[NSProcessInfo processInfo] processName]]
	    objectForKey: @"NBIMEngine"] != nil)
	_engineName = [d stringForKey: @"NBIMEngine"];
      if (_engineName == nil)
	_engineName = @"mozc";
      _romaji = [NBRomaji new];
      _client = [[NBEngineClient alloc] initWithEngine: _engineName];
      _state = NBIdle;
      _markedRange = NSMakeRange(NSNotFound, 0);
      _enabled = [NBIMESetting(@"StartInJapanese") boolValue];
      [self _applySettings];
      /* NEXTSPACE-J: requests come as datagrams on
	 /tmp/nbime-<uid>/gnustep-<pid>.sock (as to GTK apps), not as
	 distributed notifications:
	   ENABLE <TAB> 0|1     Japanese input on or off
	   QUERY                tell the state again (STATE to menu.sock)
	 The engine follows the Engine setting (_followEngineSetting). */
      [self _openControl];
      /* The Dock shows the state of the app in front. */
      NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
      [nc addObserver: self selector: @selector(_appActivity:)
		 name: NSApplicationDidBecomeActiveNotification object: nil];
      [nc addObserver: self selector: @selector(_appActivity:)
		 name: NSApplicationDidResignActiveNotification object: nil];
      nblog(@"loaded, engine %@", _engineName);
    }
  return self;
}

/* The control socket (see -initWithName:host:). */
static NSString *control_path;

static void
remove_control(void)
{
  if (control_path != nil)
    unlink([control_path fileSystemRepresentation]);
}

- (void) _openControl
{
  if (control_path != nil)
    return;
  NSString *dir = [NSString stringWithFormat: @"/tmp/nbime-%u", (unsigned)getuid()];
  mkdir([dir fileSystemRepresentation], 0700);
  NSString *path = [dir stringByAppendingPathComponent:
    [NSString stringWithFormat: @"gnustep-%d.sock", (int)getpid()]];
  int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  struct sockaddr_un sa;
  memset(&sa, 0, sizeof sa);
  sa.sun_family = AF_UNIX;
  snprintf(sa.sun_path, sizeof sa.sun_path, "%s", [path fileSystemRepresentation]);
  unlink(sa.sun_path);
  if (fd < 0 || bind(fd, (struct sockaddr *)&sa, sizeof sa) != 0)
    {
      if (fd >= 0)
	close(fd);
      return;
    }
  control_path = [path copy];
  atexit(remove_control);
  _controlFd = fd;
  NSRunLoop *rl = [NSRunLoop currentRunLoop];
  for (NSString *mode in [NSArray arrayWithObjects: NSDefaultRunLoopMode,
				  NSModalPanelRunLoopMode, NSEventTrackingRunLoopMode, nil])
    [rl addEvent: (void *)(intptr_t)fd type: ET_RDESC watcher: (id<RunLoopEvents>)self
	 forMode: mode];
}

/* RunLoopEvents: a request on the control socket. */
- (void) receivedEvent: (void *)data type: (RunLoopEventType)type
		 extra: (void *)extra forMode: (NSString *)mode
{
  char buf[256];
  ssize_t n = recv(_controlFd, buf, sizeof buf - 1, 0);
  if (n <= 0)
    return;
  buf[n] = 0;
  if (strncmp(buf, "ENABLE\t", 7) == 0)
    {
      [self setEnabled: buf[7] == '1'];
      [self _postStateActive: YES];
    }
  else if (strncmp(buf, "QUERY", 5) == 0)
    [self _postStateActive: [NSApp isActive]];
}

- (BOOL) isEnabled { return _enabled; }

/* The settings app's choices that act here (the engine comes with its
   own request). */
- (void) _applySettings
{
  NSDictionary *s = NBIMESettings();
  NSInteger p = [[s objectForKey: @"Punctuation"] integerValue];
  [NBRomaji setComma: NBIMEPunctuationComma(p) period: NBIMEPunctuationPeriod(p)];
  _fullWidthSpace = [[s objectForKey: @"FullWidthSpace"] boolValue];
  _toggleKey = [[s objectForKey: @"ToggleKey"] copy];
}
- (NSString *) engine { return _engineName; }

- (void) _postStateActive: (BOOL)active
{
  NSDictionary *info = [NSDictionary dictionaryWithObjectsAndKeys:
    [NSNumber numberWithBool: _enabled], @"Enabled",
    _engineName, @"Engine",
    [NSNumber numberWithInt: getpid()], @"Pid",
    [NSNumber numberWithBool: active], @"Active",
    [[NSProcessInfo processInfo] processName], @"App", nil];
  nblog(@"state %@", info);
  /* NEXTSPACE-J: a datagram to /tmp/nbime-<uid>/menu.sock, as the GTK
     module sends (gtk/im-nbime.c), not a distributed notification: a
     distributed notification from an app made Workspace crash (in
     libobjc, on one of its threads) a few seconds later. Engine is
     added at the end:
       STATE <TAB> pid <TAB> enabled <TAB> active <TAB> name <TAB> engine */
  static int fd = -1;
  if (fd < 0)
    fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  if (fd < 0)
    return;
  struct sockaddr_un sa;
  memset(&sa, 0, sizeof sa);
  sa.sun_family = AF_UNIX;
  snprintf(sa.sun_path, sizeof sa.sun_path, "/tmp/nbime-%u/menu.sock",
	   (unsigned)getuid());
  NSString *msg = [NSString stringWithFormat: @"STATE\t%d\t%d\t%d\t%@\t%@",
			    (int)getpid(), _enabled ? 1 : 0, active ? 1 : 0,
			    [[NSProcessInfo processInfo] processName], _engineName];
  const char *m = [msg UTF8String];
  sendto(fd, m, strlen(m), 0, (struct sockaddr *)&sa, sizeof sa);
}

- (void) _postState
{
  [self _postStateActive: [NSApp isActive]];
}

- (void) _appActivity: (NSNotification *)n
{
  BOOL active = [[n name] isEqualToString: NSApplicationDidBecomeActiveNotification];
  if (!active)
    [self _commitAll];
  else
    [self _followEngineSetting];
  [self _postStateActive: active];
}

- (void) postStateIfActive
{
  if ([NSApp isActive])
    [self _postStateActive: YES];
}

- (void) _queryRequest: (NSNotification *)n
{
  if ([NSApp isActive])
    [self _postStateActive: YES];
}

- (BOOL) handleModeKeysym: (unsigned)keysym
{
  switch (keysym)
    {
    case 0xff2a:	/* Zenkaku_Hankaku */
    case 0xff21:	/* Kanji (Alt+` on a JIS keyboard) */
      nblog(@"key %#x: toggle", keysym);
      [self setEnabled: !_enabled];
      return YES;
    case 0xff31:	/* Hangul: the Mac's かな (LANG1) */
    case 0xff27:	/* Hiragana_Katakana */
    case 0xff25:	/* Hiragana */
    case 0xff26:	/* Katakana */
    case 0xff2e:	/* Kana_Shift */
      nblog(@"key %#x: on", keysym);
      [self setEnabled: YES];
      return YES;
    case 0xff34:	/* Hangul_Hanja: the Mac's 英数 (LANG2) */
    case 0xff30:	/* Eisu_toggle */
    case 0xff2f:	/* Eisu_Shift */
    case 0xff22:	/* Muhenkan */
      nblog(@"key %#x: off", keysym);
      [self setEnabled: NO];
      return YES;
    case 0xff23:	/* Henkan */
      if (_enabled && _state != NBIdle && _target != nil)
	{
	  /* As Space: convert, or the next candidate. */
	  NSEvent *e = [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint
				   modifierFlags: 0 timestamp: 0 windowNumber: 0
					 context: nil characters: @" "
		     charactersIgnoringModifiers: @" " isARepeat: NO keyCode: 0];
	  [self _handleKey: e client: _target];
	}
      else
	[self setEnabled: YES];
      return YES;
    }
  return NO;
}

- (void) setEnabled: (BOOL)flag
{
  if (flag == _enabled)
    return;
  if (!flag)
    [self _commitAll];
  _enabled = flag;
  nblog(@"mode %@", flag ? @"Japanese" : @"direct");
  /* From the keyboard or the Dock's menu for this app: it is the one the
     Dock shows, even while the Dock's menu has the focus. */
  [self _postStateActive: YES];
}

- (void) setEngine: (NSString *)engine
{
  if ([engine isEqualToString: _engineName])
    return;
  [self _commitAll];
  _engineName = [engine copy];
  _client = [[NBEngineClient alloc] initWithEngine: _engineName];
  nblog(@"engine %@", _engineName);
  [self _postState];
}

- (void) _engineRequest: (NSNotification *)n
{
  NSString *e = [[n userInfo] objectForKey: @"Engine"];
  if (e != nil)
    [self setEngine: e];
}

- (void) _modeRequest: (NSNotification *)n
{
  /* The Dock names the app whose state it showed; without a pid, the
     active app follows. */
  NSNumber *pid = [[n userInfo] objectForKey: @"Pid"];
  if (pid != nil ? [pid intValue] == getpid() : [NSApp isActive])
    [self setEnabled: [[[n userInfo] objectForKey: @"Enabled"] boolValue]];
}

/* ------------------------------------------------------------------ */
/* The text client                                                     */

- (NSString *) _textBefore: (NSUInteger)loc inClient: (id)client
{
  if (loc == NSNotFound || loc == 0
      || ![client respondsToSelector: @selector(attributedSubstringFromRange:)])
    return @"";
  NSUInteger start = loc > LEFT_CONTEXT_LENGTH ? loc - LEFT_CONTEXT_LENGTH : 0;
  NSAttributedString *as = [client attributedSubstringFromRange:
				     NSMakeRange(start, loc - start)];
  return as ? [as string] : @"";
}

/* Starts a composition for `client`: remembers what is before it, and for
   an NSTextView, where the inline preedit goes. */
- (void) _beginWithClient: (id)client
{
  _target = client;
  _inline = [client isKindOfClass: [NSTextView class]];
  _marked = !_inline
    && [client respondsToSelector: @selector(setMarkedText:selectedRange:)]
    && [client respondsToSelector: @selector(unmarkText)];
  NSUInteger loc = [client respondsToSelector: @selector(selectedRange)]
    ? [client selectedRange].location : NSNotFound;
  if (_inline)
    {
      NSTextView *tv = client;
      /* The composition replaces the selection, as typing would. */
      if ([tv selectedRange].length > 0)
	[tv insertText: @""];
      loc = [tv selectedRange].location;
      _markedRange = NSMakeRange(loc, 0);
      _typingAttributes = [[tv typingAttributes] copy];
    }
  _context = [self _textBefore: loc inClient: client];
  _state = NBComposing;
}

/* Replaces the inline preedit with `as` and puts the caret at `caret`
   (an offset into it). Not undoable and not a user change: the text
   only becomes the document's at the commit. */
- (void) _setInline: (NSAttributedString *)as caret: (NSUInteger)caret
{
  NSTextView *tv = _target;
  NSTextStorage *ts = [tv textStorage];
  if (_markedRange.location == NSNotFound || NSMaxRange(_markedRange) > [ts length])
    return;
  NSUndoManager *um = [tv undoManager];
  [um disableUndoRegistration];
  [ts beginEditing];
  [ts replaceCharactersInRange: _markedRange withAttributedString: as];
  [ts endEditing];
  [um enableUndoRegistration];
  _markedRange.length = [as length];
  [tv setSelectedRange: NSMakeRange(_markedRange.location + caret, 0)];
  [tv setNeedsDisplay: YES];
}

- (void) _clearInline
{
  if (_marked && _target != nil)
    {
      [_target setMarkedText: @"" selectedRange: NSMakeRange(0, 0)];
      return;
    }
  if (!_inline || _markedRange.location == NSNotFound)
    return;
  NSTextView *tv = _target;
  [self _setInline: [[NSAttributedString alloc] initWithString: @""] caret: 0];
  if (_typingAttributes != nil)
    [tv setTypingAttributes: _typingAttributes];
  _markedRange = NSMakeRange(NSNotFound, 0);
}

- (NSRect) _screenRectForIndex: (NSUInteger)index
{
  if ([_target isKindOfClass: [NSTextView class]])
    {
      NSTextView *tv = _target;
      NSLayoutManager *lm = [tv layoutManager];
      NSTextContainer *tc = [tv textContainer];
      NSRect r = NSZeroRect;
      if (lm != nil && tc != nil && index != NSNotFound)
	r = [lm insertionPointRectForCharacterIndex: (unsigned)index inTextContainer: tc];
      if (r.size.height <= 0)
	r = NSMakeRect(0, 0, 1, 16);
      NSPoint o = [tv textContainerOrigin];
      r.origin.x += o.x;
      r.origin.y += o.y;
      r = [tv convertRect: r toView: nil];
      return [[tv window] convertRectToScreen: r];
    }
  if ([_target respondsToSelector: @selector(firstRectForCharacterRange:)]
      && [_target respondsToSelector: @selector(selectedRange)])
    {
      NSRect r = [_target firstRectForCharacterRange: [_target selectedRange]];
      if (!NSIsEmptyRect(r))
	return r;
    }
  NSWindow *w = [NSApp keyWindow];
  NSRect f = w ? [w frame] : NSMakeRect(100, 100, 1, 1);
  return NSMakeRect(NSMinX(f) + 20, NSMinY(f) + 40, 1, 16);
}

/* ------------------------------------------------------------------ */
/* Display                                                             */

/* Attributes of preedit segment `index` (-1: the reading being typed).
   Neighbouring segments alternate the underline colour so their
   boundaries show; NBSegment marks them for tests and tools. */
- (NSDictionary *) _attrs: (BOOL)focused segment: (NSInteger)index
{
  NSMutableDictionary *a = [NSMutableDictionary dictionaryWithDictionary:
					_typingAttributes ? _typingAttributes : [NSDictionary dictionary]];
  [a setObject: [NSNumber numberWithInt: focused ? NSUnderlineStyleThick : NSUnderlineStyleSingle]
	forKey: NSUnderlineStyleAttributeName];
  /* Colours from the theme (and the client's own text colour), so the
     preedit reads on dark and light themes alike. Neighbouring segments
     alternate the underline colour so their boundaries show. */
  NSColor *fg = [a objectForKey: NSForegroundColorAttributeName];
  if (fg == nil)
    fg = [NSColor textColor];
  [a setObject: (focused || index < 0 || index % 2 == 0) ? fg
		: [NSColor disabledControlTextColor]
	forKey: NSUnderlineColorAttributeName];
  [a setObject: [NSNumber numberWithInteger: index] forKey: @"NBSegment"];
  if (focused)
    {
      [a setObject: [NSColor selectedTextBackgroundColor]
	    forKey: NSBackgroundColorAttributeName];
      [a setObject: [NSColor selectedTextColor]
	    forKey: NSForegroundColorAttributeName];
      [a setObject: [NSColor selectedTextColor]
	    forKey: NSUnderlineColorAttributeName];
    }
  else
    [a removeObjectForKey: NSBackgroundColorAttributeName];
  return a;
}

- (NSString *) _convertedString
{
  NSMutableString *s = [NSMutableString string];
  for (NBSegment *seg in _segments)
    [s appendString: [seg text]];
  return s;
}

- (NSUInteger) _offsetOfSegment: (NSInteger)i
{
  NSUInteger o = 0;
  for (NSInteger k = 0; k < i && k < (NSInteger)[_segments count]; k++)
    o += [[[_segments objectAtIndex: k] text] length];
  return o;
}

- (void) _refresh
{
  NBCandidatePanel *panel = [NBCandidatePanel sharedPanel];
  if (_state == NBIdle || _target == nil)
    {
      [panel hidePanel];
      return;
    }

  NSMutableAttributedString *as = [NSMutableAttributedString new];
  NSUInteger caret, listAt;
  if (_state == NBComposing)
    {
      [as appendAttributedString: [[NSAttributedString alloc]
				    initWithString: [_romaji displayString]
					attributes: [self _attrs: NO segment: -1]]];
      caret = [as length];
      listAt = 0;
    }
  else
    {
      for (NSInteger i = 0; i < (NSInteger)[_segments count]; i++)
	[as appendAttributedString: [[NSAttributedString alloc]
				      initWithString: [[_segments objectAtIndex: i] text]
					  attributes: [self _attrs: i == _focus segment: i]]];
      listAt = [self _offsetOfSegment: _focus];
      caret = listAt + [[[_segments objectAtIndex: _focus] text] length];
    }

  NSArray *list = nil;
  NSInteger sel = 0;
  if (_state == NBConverting && _showList)
    {
      NBSegment *seg = [_segments objectAtIndex: _focus];
      list = [seg candidates];
      sel = [seg index];
    }

  if (_inline)
    {
      [self _setInline: as caret: caret];
      if (list != nil)
	[panel showPreedit: nil candidates: list selected: sel
		   atCaret: [self _screenRectForIndex: _markedRange.location + listAt]];
      else
	[panel hidePanel];
    }
  else if (_marked)
    {
      [_target setMarkedText: as selectedRange: NSMakeRange(caret, 0)];
      if (list != nil)
	[panel showPreedit: nil candidates: list selected: sel
		   atCaret: [self _screenRectForIndex: NSNotFound]];
      else
	[panel hidePanel];
    }
  else
    {
      /* No inline preedit: everything in the panel. */
      [panel showPreedit: [as string] candidates: list selected: sel
		 atCaret: [self _screenRectForIndex: NSNotFound]];
    }
}

/* ------------------------------------------------------------------ */
/* Commit and cancel                                                   */

- (void) _reset
{
  [_romaji reset];
  _segments = nil;
  _focus = 0;
  _showList = NO;
  _lastForm = NBFormNone;
  _state = NBIdle;
  _target = nil;
  _context = nil;
  _inline = NO;
  _marked = NO;
  _alphaRun = NO;
  _markedRange = NSMakeRange(NSNotFound, 0);
  _typingAttributes = nil;
  [[NBCandidatePanel sharedPanel] hidePanel];
}

- (void) _commitString: (NSString *)s
{
  id target = _target;
  BOOL marked = _marked;
  /* A marked text client replaces its marked text with what is inserted. */
  if (!marked || [s length] == 0)
    [self _clearInline];
  [self _reset];
  if ([s length] > 0 && target != nil)
    {
      nblog(@"commit \"%@\"", s);
      [target insertText: s];
    }
}

/* The client ended the composition itself (a click, the focus moved):
   start afresh, without touching it. */
- (void) markedTextAbandoned: (id)client
{
  if (client != _target || _state == NBIdle)
    return;
  nblog(@"composition abandoned by the client");
  [self _reset];
}

/* Commits the conversion, learning the candidates the user picked (not
   the first one offered) for their readings. */
- (void) _commitConversion
{
  for (NBSegment *seg in _segments)
    if ([seg index] != 0 && [seg index] != [seg formIndex]
	&& ![[seg text] isEqual: [seg reading]])
      [[NBLearning sharedLearning] learnWord: [seg text] forReading: [seg reading]];
  [self _commitString: [self _convertedString]];
}

/* Commits whatever is being composed or converted. */
- (void) _commitAll
{
  if (_state == NBConverting)
    [self _commitConversion];
  else if (_state == NBComposing)
    {
      [_romaji flush];
      [self _commitString: [_romaji kana]];
    }
}

- (void) _cancel
{
  [self _clearInline];
  [self _reset];
}

/* Back from converting to the reading. */
- (void) _backToReading
{
  _segments = nil;
  _showList = NO;
  _lastForm = NBFormNone;
  _state = NBComposing;
  [self _refresh];
}

/* ------------------------------------------------------------------ */
/* Conversion                                                          */

- (NSString *) _contextBeforeSegment: (NSInteger)i
{
  NSString *c = [(_context ? _context : @"") stringByAppendingString:
		    [[self _convertedString] substringToIndex: [self _offsetOfSegment: i]]];
  return [c length] > LEFT_CONTEXT_LENGTH
    ? [c substringFromIndex: [c length] - LEFT_CONTEXT_LENGTH] : c;
}

static NBSegment *
fallback_segment(NSString *reading)
{
  NBSegment *s = [NBSegment new];
  [s setReading: reading];
  [s setCandidates: [NSMutableArray arrayWithObjects: reading,
				    [NBRomaji katakanaFromHiragana: reading], nil]];
  [s setComplete: YES];
  return s;
}

/* Segments for `kana` starting at segment `from` (the ones before stay),
   with the first new one `firstLength` characters long (0: the engine
   decides). */
- (void) _segmentFrom: (NSInteger)from kana: (NSString *)kana firstLength: (NSUInteger)firstLength
{
  NSString *ctx = [self _contextBeforeSegment: from];
  NSArray *fixed = firstLength ? [NSArray arrayWithObject: [NSNumber numberWithUnsignedInteger: firstLength]]
			       : [NSArray array];
  NSDate *t0 = [NSDate date];
  /* From the start of the reading, the keys as typed go too (v3): only
     plain romaji, as the IME's own rules (capitals, punctuation styles)
     differ from Mozc's. */
  NSString *romaji = nil;
  if (from == 0 && firstLength == 0)
    {
      NSString *raw = [_romaji raw];
      NSCharacterSet *plain = [NSCharacterSet characterSetWithCharactersInString:
					       @"abcdefghijklmnopqrstuvwxyz-"];
      if ([raw length] > 0
	  && [[raw stringByTrimmingCharactersInSet: plain] length] == 0)
	romaji = raw;
    }
  NSArray *segs = [_client segmentsForKana: kana leftContext: ctx fixedLengths: fixed
				    romaji: romaji];
  /* The engine fixed a typo: the reading is what it made of the keys. */
  if (romaji != nil && [segs count] > 0)
    {
      NSString *fixedKana = [[segs valueForKey: @"reading"] componentsJoinedByString: @""];
      /* (Mozc gives letters left in the reading half width.) */
      if (![fixedKana isEqual: kana]
	  && ![[NBRomaji fullwidthFromASCII: fixedKana] isEqual: kana])
	{
	  nblog(@"reading fixed: %@ -> %@", kana, fixedKana);
	  [_romaji setKana: fixedKana];
	}
    }
  nblog(@"segment \"%@\" (context \"%@\", fixed %@) via %@: %@ in %.0f ms",
	kana, ctx, [fixed componentsJoinedByString: @","], _engineName,
	[[segs valueForKey: @"text"] componentsJoinedByString: @"|"],
	-[t0 timeIntervalSinceNow] * 1000);
  if ([segs count] == 0)
    segs = [NSArray arrayWithObject: fallback_segment(kana)];
  /* What the user chose for a reading before comes first. */
  for (NBSegment *seg in segs)
    {
      NSString *learned = [[NBLearning sharedLearning] wordForReading: [seg reading]];
      NSMutableArray *c = [seg candidates];
      if (learned == nil || ([c count] > 0 && [[c objectAtIndex: 0] isEqual: learned]))
	continue;
      [c removeObject: learned];
      [c insertObject: learned atIndex: 0];
      [seg setIndex: 0];
      nblog(@"learned: %@ -> %@", [seg reading], learned);
    }
  NSMutableArray *all = [NSMutableArray arrayWithArray:
				  [_segments subarrayWithRange: NSMakeRange(0, from)]];
  [all addObjectsFromArray: segs];
  _segments = all;
}

/* The settings changed (the tray or Preferences wrote them): use them,
   and the Engine setting. An app's own NBIMEngine default (for tests)
   wins over the engine only. Reading the small settings file is cheap
   next to a conversion. */
- (void) _followEngineSetting
{
  NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
  [self _applySettings];
  if ([[d persistentDomainForName: [[NSProcessInfo processInfo] processName]]
	objectForKey: @"NBIMEngine"] != nil)
    return;
  NSString *e = NBIMESetting(@"Engine");
  if (e != nil && ![e isEqual: _engineName])
    {
      nblog(@"engine %@ -> %@", _engineName, e);
      _engineName = [e copy];
      _client = [[NBEngineClient alloc] initWithEngine: _engineName];
    }
}

- (void) _convert
{
  [self _followEngineSetting];
  [_romaji flush];
  NSString *kana = [_romaji kana];
  if ([kana length] == 0)
    {
      [self _cancel];
      return;
    }
  _segments = [NSMutableArray array];
  [self _segmentFrom: 0 kana: kana firstLength: 0];
  _focus = 0;
  _showList = NO;
  _lastForm = NBFormNone;
  _state = NBConverting;
}

/* Fetches the full candidate list of the focused segment once. */
- (void) _completeFocused
{
  NBSegment *seg = [_segments objectAtIndex: _focus];
  if ([seg complete])
    return;
  NSArray *more = [_client candidatesForReading: [seg reading]
				     leftContext: [self _contextBeforeSegment: _focus]];
  NSMutableArray *c = [seg candidates];
  for (NSString *s in more)
    if (![c containsObject: s])
      [c addObject: s];
  NSString *hira = [seg reading];
  NSString *kata = [NBRomaji katakanaFromHiragana: hira];
  if (![c containsObject: hira])
    [c addObject: hira];
  if (![c containsObject: kata])
    [c addObject: kata];
  [seg setComplete: YES];
}

- (void) _resizeFocusedBy: (NSInteger)delta
{
  NSUInteger start = 0;
  for (NSInteger i = 0; i < _focus; i++)
    start += [[[_segments objectAtIndex: i] reading] length];
  NSString *kana = [[_romaji kana] substringFromIndex: start];
  NSInteger len = (NSInteger)[[[_segments objectAtIndex: _focus] reading] length] + delta;
  if (len < 1 || len > (NSInteger)[kana length])
    return;
  [self _segmentFrom: _focus kana: kana firstLength: (NSUInteger)len];
  _showList = NO;
}

static NSString *
cycle_case(NSString *s, NSInteger step)
{
  switch (step % 3)
    {
    case 1: return [s uppercaseString];
    case 2: return [s capitalizedString];
    default: return [s lowercaseString];
    }
}

/* The reading in `form`; raw is the romaji as typed (for F9/F10). */
- (NSString *) _form: (NBForm)form reading: (NSString *)reading raw: (NSString *)raw
{
  switch (form)
    {
    case NBFormHiragana: return reading;
    case NBFormKatakana: return [NBRomaji katakanaFromHiragana: reading];
    case NBFormHalfKatakana: return [NBRomaji halfwidthKatakanaFromHiragana: reading];
    case NBFormFullAlnum: return [NBRomaji fullwidthFromASCII: cycle_case(raw, _formStep)];
    case NBFormHalfAlnum: return cycle_case(raw, _formStep);
    default: return reading;
    }
}

/* F6..F10: shows the whole reading (composing) or the focused segment
   (converting) in another form, without committing. */
- (void) _applyForm: (NBForm)form
{
  if (form == _lastForm && (form == NBFormFullAlnum || form == NBFormHalfAlnum))
    _formStep++;
  else
    _formStep = 0;
  _lastForm = form;

  if (_state == NBComposing)
    {
      [_romaji flush];
      NBSegment *s = [NBSegment new];
      [s setReading: [_romaji kana]];
      [s setCandidates: [NSMutableArray array]];
      [s setComplete: YES];
      _segments = [NSMutableArray arrayWithObject: s];
      _focus = 0;
      _showList = NO;
      _state = NBConverting;
    }
  NBSegment *seg = [_segments objectAtIndex: _focus];
  NSString *raw = ([_segments count] == 1) ? [_romaji raw]
					    : [NBRomaji romajiFromHiragana: [seg reading]];
  NSString *text = [self _form: form reading: [seg reading] raw: raw];
  NSMutableArray *c = [seg candidates];
  NSUInteger i = [c indexOfObject: text];
  if (i == NSNotFound)
    {
      [c addObject: text];
      i = [c count] - 1;
    }
  [seg setIndex: (NSInteger)i];
  [seg setFormIndex: (NSInteger)i];
}

/* ------------------------------------------------------------------ */
/* Keys                                                                */

static BOOL
is_typing_char(unichar c)
{
  return c >= 0x21 && c <= 0x7e;
}

/* F6..F10, and Control-U, I, O, P, T as on Windows. */
static NBForm
form_for_key(unichar c, BOOL ctrl)
{
  if (!ctrl)
    switch (c)
      {
      case NSF6FunctionKey: return NBFormHiragana;
      case NSF7FunctionKey: return NBFormKatakana;
      case NSF8FunctionKey: return NBFormHalfKatakana;
      case NSF9FunctionKey: return NBFormFullAlnum;
      case NSF10FunctionKey: return NBFormHalfAlnum;
      default: return NBFormNone;
      }
  switch (c)
    {
    case 'u': return NBFormHiragana;
    case 'i': return NBFormKatakana;
    case 'o': return NBFormHalfKatakana;
    case 'p': return NBFormFullAlnum;
    case 't': return NBFormHalfAlnum;
    default: return NBFormNone;
    }
}

/* A typed character into the reading: romaji, or, from a capital letter
   on, the characters themselves. */
- (void) _type: (unichar)t
{
  if (t >= 'A' && t <= 'Z')
    _alphaRun = YES;
  if (_alphaRun)
    [_romaji appendLiteral: t];
  else
    [_romaji appendCharacter: t];
}

static BOOL
is_toggle_key(NSString *key, unichar c, BOOL ctrl, BOOL shift, BOOL alt, BOOL cmd)
{
  if (cmd)
    return NO;
  if ([key isEqual: @"ctrl-shift-space"])
    return ctrl && shift && !alt && c == ' ';
  if ([key isEqual: @"alt-grave"])
    return alt && !ctrl && (c == '`' || c == '~');
  if ([key isEqual: @"none"])
    return NO;
  return ctrl && !shift && !alt && c == ' ';
}

/* YES when the key was used. */
- (BOOL) _handleKey: (NSEvent *)e client: (id)client
{
  /* Settings that act on each key (punctuation, the space, the toggle
     key): changed by another process (the tray, Preferences), they are
     read again at the next key, not only at the next conversion. */
  static NSString *settingsStamp;
  NSString *stamp = NBIMESettingsStamp();
  if (![stamp isEqual: settingsStamp])
    {
      settingsStamp = [stamp copy];
      [self _followEngineSetting];
    }
  NSUInteger mods = [e modifierFlags];
  NSString *plain = [e charactersIgnoringModifiers];
  unichar c = [plain length] > 0 ? [plain characterAtIndex: 0] : 0;
  BOOL ctrl = (mods & NSControlKeyMask) != 0;
  BOOL cmd = (mods & NSCommandKeyMask) != 0;
  BOOL alt = (mods & NSAlternateKeyMask) != 0;
  BOOL shift = (mods & NSShiftKeyMask) != 0;
  if (ctrl && c >= 'A' && c <= 'Z')
    c = c - 'A' + 'a';
  /* What the key types, with Shift: charactersIgnoringModifiers has the
     key without it (Shift-1 is "1" there, "!" here). */
  unichar t = c;
  if (!ctrl && !cmd && !alt && [[e characters] length] == 1)
    {
      unichar ch = [[e characters] characterAtIndex: 0];
      if (is_typing_char(ch))
	t = ch;
    }

  /* The toggle key (ToggleKey; Control-Space unless set) switches
     Japanese input on and off. */
  if (is_toggle_key(_toggleKey, c, ctrl, shift, alt, cmd))
    {
      [self setEnabled: !_enabled];
      return YES;
    }

  /* The client changed under us (another field, another window). */
  if (_state != NBIdle && client != _target)
    [self _commitAll];

  if (!_enabled)
    return NO;

  if (_state != NBIdle && !cmd && !alt)
    {
      NBForm form = form_for_key(c, ctrl);
      if (form != NBFormNone)
	{
	  [self _applyForm: form];
	  [self _refresh];
	  return YES;
	}
    }
  if (form_for_key(c, NO) == NBFormNone)
    _lastForm = NBFormNone;

  /* Shortcuts and menu keys go through; finish the composition first. */
  if (ctrl || cmd || alt)
    {
      if (_state != NBIdle)
	[self _commitAll];
      return NO;
    }

  switch (_state)
    {
    case NBConverting:
      {
	NBSegment *seg = [_segments objectAtIndex: _focus];
	NSInteger n = (NSInteger)[[seg candidates] count];
	if (c == ' ' || c == NSDownArrowFunctionKey || c == NSUpArrowFunctionKey
	    || c == NSTabCharacter)
	  {
	    /* The first press opens the list; every press moves in it. */
	    [self _completeFocused];
	    n = (NSInteger)[[seg candidates] count];
	    _showList = YES;
	    NSInteger step = (c == NSUpArrowFunctionKey || (c == ' ' && shift)) ? -1 : 1;
	    if (n > 0)
	      [seg setIndex: ([seg index] + step + n) % n];
	    [self _refresh];
	    return YES;
	  }
	if (c == NSRightArrowFunctionKey || c == NSLeftArrowFunctionKey)
	  {
	    if (shift)
	      [self _resizeFocusedBy: (c == NSRightArrowFunctionKey) ? 1 : -1];
	    else
	      {
		NSInteger f = _focus + ((c == NSRightArrowFunctionKey) ? 1 : -1);
		if (f >= 0 && f < (NSInteger)[_segments count])
		  _focus = f;
		_showList = NO;
	      }
	    [self _refresh];
	    return YES;
	  }
	if (c == NSCarriageReturnCharacter || c == NSEnterCharacter)
	  {
	    [self _commitConversion];
	    return YES;
	  }
	if (c == 0x1b)
	  {
	    if (_showList)
	      {
		_showList = NO;
		[self _refresh];
	      }
	    else
	      [self _backToReading];
	    return YES;
	  }
	if (c == NSDeleteCharacter || c == NSBackspaceCharacter)
	  {
	    [self _backToReading];
	    return YES;
	  }
	if (_showList && c >= '1' && c <= '9')
	  {
	    NSInteger i = ([seg index] / 9) * 9 + (c - '1');
	    if (i < n)
	      {
		[seg setIndex: i];
		_showList = NO;
		if (_focus + 1 < (NSInteger)[_segments count])
		  _focus++;
		[self _refresh];
	      }
	    return YES;
	  }
	if (is_typing_char(t))
	  {
	    /* Typing on commits the conversion and starts the next reading. */
	    [self _commitConversion];
	    [self _beginWithClient: client];
	    [self _type: t];
	    [self _refresh];
	    return YES;
	  }
	[self _commitAll];
	return NO;
      }

    case NBComposing:
      if (is_typing_char(t))
	{
	  [self _type: t];
	  [self _refresh];
	  return YES;
	}
      if (c == ' ')
	{
	  [self _convert];
	  [self _refresh];
	  return YES;
	}
      if (c == NSCarriageReturnCharacter || c == NSEnterCharacter)
	{
	  [_romaji flush];
	  [self _commitString: [_romaji kana]];
	  return YES;
	}
      if (c == NSDeleteCharacter || c == NSBackspaceCharacter)
	{
	  [_romaji deleteBackward];
	  if ([_romaji isEmpty])
	    [self _cancel];
	  else
	    [self _refresh];
	  return YES;
	}
      if (c == 0x1b)
	{
	  [self _cancel];
	  return YES;
	}
      /* Arrows, Tab...: commit, then let the key act. */
      [self _commitAll];
      return NO;

    case NBIdle:
      /* Space in Japanese mode: full width as set (Shift gives the
	 other). */
      if (c == ' ' && [client respondsToSelector: @selector(insertText:)])
	{
	  [client insertText: (_fullWidthSpace != shift) ? @"\u3000" : @" "];
	  return YES;
	}
      if (is_typing_char(t) && [client respondsToSelector: @selector(insertText:)])
	{
	  [self _beginWithClient: client];
	  [self _type: t];
	  [self _refresh];
	  return YES;
	}
      return NO;
    }
  return NO;
}

- (void) handleKeyboardEvents: (NSArray *)eventArray client: (id)client
{
  for (NSEvent *e in eventArray)
    {
      if ([e type] == NSKeyDown && [self _handleKey: e client: client])
	continue;
      [super handleKeyboardEvents: [NSArray arrayWithObject: e] client: client];
    }
}

@end
