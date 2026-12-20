/* -*- mode: objc -*- */
//
// Project: Preferences
//
// NEXTSPACE-J: Japanese Input - the settings of NBInputMethod.
//
// The settings file (~/Library/Preferences/org.nextbsd.NBInputMethod.plist,
// NBIMEShared) is written at each change: GNUstep, GTK and Qt applications
// read it again at their next key.  A change of the engine also runs
// nbime-start.sh only ENGINE, as the tray does, so that only the engine
// chosen runs.  The user dictionary is ~/Library/NBIME/userdict.tsv, shared
// by the engines: each takes it into Mozc's user dictionary when told
// (USERDICT) and when it starts.
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//

#import "JapaneseInput.h"
#import "NBIMEShared.h"

#undef _
#define _(s) [[NSBundle bundleForClass:[JapaneseInputPrefs class]] \
               localizedStringForKey:(s) value:(s) table:nil]

// the engines: the setting, the name shown, what it does
static NSString *engines[][3] = {
  {@"mozc", @"Mozc", @"Mozc 3.33, the open source edition of Google Japanese Input."},
  {@"mozlumi", @"Mozlumi", @"Mozc that fixes romaji typos as it converts."},
};
static const int engineCount = 2;

// the toggle keys (NBIMEToggleKeys, NBInputManager's is_toggle_key)
static NSString *toggleKeys[][2] = {
  {@"ctrl-space", @"Control-Space"},
  {@"ctrl-shift-space", @"Control-Shift-Space"},
  {@"alt-grave", @"Alt-`"},
  {@"none", @"None"},
};
static const int toggleKeyCount = 4;

// NBIMEPunctuation: 0 、。 1 ，． 2 ，。 3 、．
static NSString *punctuations[] = {@"、。", @"，．", @"，。", @"、．"};

// the keys while typing (the toggle key first, as set): as
// NBInputManager's _handleKey: and handleModeKeysym:, and nbcore.c
static NSString *keyList[][2] = {
  {@"", @"Japanese input on and off"},
  {@"Right Command alone", @"Japanese input on (when set)"},
  {@"Left Command alone", @"Japanese input off (when set)"},
  {@"Zenkaku/Hankaku, Kanji", @"Japanese input on and off (JIS keyboards)"},
  {@"Henkan, Hiragana, Kana", @"Japanese input on (Henkan converts while typing)"},
  {@"Muhenkan, Eisu", @"Japanese input off"},
  {@"Space", @"Convert; the next candidate (from the second press, in the list)"},
  {@"Tab, Down", @"While typing: choose a suggestion (Return commits it); converting: as Space"},
  {@"Shift-Space, Up", @"The previous candidate"},
  {@"Left, Right", @"Move between the segments"},
  {@"Shift-Left, Shift-Right", @"Shrink, grow the segment"},
  {@"1 - 9", @"Choose from the list"},
  {@"Return", @"Commit"},
  {@"Escape", @"Close the list; back to the reading (while typing: erase the reading)"},
  {@"Backspace", @"Back to the reading (while typing: erase a letter)"},
  {@"F6, Control-U", @"Hiragana"},
  {@"F7, Control-I", @"Katakana"},
  {@"F8, Control-O", @"Half-width katakana"},
  {@"F9, Control-P", @"Full-width letters (again: capitals, a capital first)"},
  {@"F10, Control-T", @"Half-width letters (again: the same)"},
  {@"Shift-Space", @"With nothing to convert: a space of the other width"},
};
static const int keyListCount = sizeof(keyList) / sizeof(keyList[0]);

// the suggestions while typing (SuggestCount)
static const int suggestCounts[] = {0, 3, 5, 9};
static NSString *suggestCountTitles[] = {@"None", @"3", @"5", @"9"};
static const int suggestCountCount = 4;

// Mozlumi's typo fixes: the settings and their switches
static NSString *typoSettings[][3] = {
  {@"TypoCorrection", @"Fix romaji typos", @"Mozlumi offers what the keys were meant to be"},
  {@"TypoSuggest", @"In the suggestions while typing", @"toukyiu: 東京, marked 補正"},
  {@"TypoConvert", @"In the conversion", @"Space: the fix second in the list, a badge shows it"},
  {@"TypoEnter", @"Return with romaji left over", @"だkら and Return: the fixes (だから); Return again commits"},
  {@"TypoLearn", @"Learn my typing habits", @"The fixes chosen, and the words typed again, come first"},
};
static const int typoSettingCount = 5;

// TypoStrength, as the pop-up lists it (Mozlumi: 0 normal, 1 strong, 2 weak)
static const int strengths[] = {2, 0, 1};
static NSString *strengthTitles[] = {@"Fewer", @"Normal", @"More"};

static NSString *startScript(void)
{
  NSString *mine = [NSHomeDirectory()
      stringByAppendingPathComponent:@"Library/NBIME/bin/nbime-start.sh"];
  NSFileManager *fm = [NSFileManager defaultManager];

  if ([fm isExecutableFileAtPath:mine])
    return mine;
  if ([fm isExecutableFileAtPath:@"/usr/lib/nbime/bin/nbime-start.sh"])
    return @"/usr/lib/nbime/bin/nbime-start.sh";
  return nil;
}

// nbime-start.sh ARGS... (in the background: it returns at once)
static void runStartScript(NSArray *args)
{
  NSString *script = startScript();

  if (script == nil)
    return;
  NS_DURING
    [NSTask launchedTaskWithLaunchPath:@"/bin/sh"
                             arguments:[@[ script ] arrayByAddingObjectsFromArray:args]];
  NS_HANDLER
    NSLog(@"Japanese Input: %@ failed: %@", script, localException);
  NS_ENDHANDLER
}

@implementation JapaneseInputPrefs

- (id)init
{
  NSBundle *bundle;

  self = [super init];
  bundle = [NSBundle bundleForClass:[self class]];
  image = [[NSImage alloc] initWithContentsOfFile:[bundle pathForResource:@"JapaneseInput"
                                                                   ofType:@"tiff"]];
  return self;
}

- (void)dealloc
{
  [timer invalidate];
}

- (NSString *)buttonCaption
{
  return _(@"Japanese Input Preferences");
}

- (NSImage *)buttonImage
{
  return image;
}

#pragma mark - Views

- (NSTextField *)label:(NSString *)text frame:(NSRect)frame
{
  NSTextField *field = [[NSTextField alloc] initWithFrame:frame];

  [field setStringValue:text];
  [field setEditable:NO];
  [field setSelectable:NO];
  [field setBezeled:NO];
  [field setBordered:NO];
  [field setDrawsBackground:NO];
  return field;
}

- (NSButton *)button:(NSString *)title frame:(NSRect)frame action:(SEL)action
{
  NSButton *b = [[NSButton alloc] initWithFrame:frame];

  [b setTitle:title];
  [b setTarget:self];
  [b setAction:action];
  [b setRefusesFirstResponder:YES];
  return b;
}

- (NSButton *)switchButton:(NSString *)title frame:(NSRect)frame action:(SEL)action
{
  NSButton *b = [self button:title frame:frame action:action];

  [b setButtonType:NSSwitchButton];
  return b;
}

- (NSPopUpButton *)popUp:(NSArray *)titles frame:(NSRect)frame action:(SEL)action
{
  NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO];

  [p addItemsWithTitles:titles];
  [p setTarget:self];
  [p setAction:action];
  [p setRefusesFirstResponder:YES];
  return p;
}

- (CGFloat)widthOf:(NSArray *)texts font:(NSFont *)font
{
  NSDictionary *attrs = [NSDictionary dictionaryWithObject:font forKey:NSFontAttributeName];
  CGFloat w = 0;

  for (NSString *t in texts) {
    w = fmax(w, [t sizeWithAttributes:attrs].width);
  }
  return ceil(w);
}

- (NSBox *)box:(NSString *)title frame:(NSRect)frame
{
  NSBox *b = [[NSBox alloc] initWithFrame:frame];

  [b setTitle:title];
  [b setTitleFont:[NSFont boldSystemFontOfSize:12]];
  [b setTitlePosition:NSAtTop];
  [b setBorderType:NSGrooveBorder];
  return b;
}

- (NSTableView *)tableIn:(NSView *)v frame:(NSRect)frame
                 columns:(NSArray *)ids titles:(NSArray *)titles widths:(CGFloat *)widths
{
  NSScrollView *sv = [[NSScrollView alloc] initWithFrame:frame];
  NSTableView *t;
  NSUInteger i;

  [sv setHasVerticalScroller:YES];
  [sv setBorderType:NSBezelBorder];
  t = [[NSTableView alloc] initWithFrame:[[sv contentView] bounds]];
  for (i = 0; i < [ids count]; i++) {
    NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:[ids objectAtIndex:i]];
    [[c headerCell] setStringValue:[titles objectAtIndex:i]];
    [c setWidth:widths[i]];
    [c setEditable:NO];
    [c setResizable:(i + 1 == [ids count])];
    [t addTableColumn:c];
  }
  [t setDataSource:self];
  [t setDelegate:self];
  [t setAllowsEmptySelection:YES];
  [t setAllowsMultipleSelection:NO];
  [sv setDocumentView:t];
  [v addSubview:sv];
  return t;
}

// A panel next to the Preferences window
- (NSPanel *)panelWithTitle:(NSString *)title size:(NSSize)size
{
  NSPanel *p = [[NSPanel alloc]
      initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                styleMask:(NSTitledWindowMask | NSClosableWindowMask)
                  backing:NSBackingStoreBuffered
                    defer:YES];
  NSWindow *w = [frameView window];

  [p setTitle:title];
  [p setReleasedWhenClosed:NO];
  [p setHidesOnDeactivate:YES];
  if (w != nil) {
    NSRect f = [w frame];
    NSRect s = [[w screen] visibleFrame];
    NSPoint o = NSMakePoint(NSMaxX(f) + 8, NSMaxY(f) - size.height - 24);
    if (o.x + size.width > NSMaxX(s))
      o.x = fmax(NSMinX(s), NSMinX(f) - size.width - 8);
    [p setFrameOrigin:o];
  } else {
    [p center];
  }
  return p;
}

// The module's area is 388 x 210: the engine at the top, with its state
// and what it does; Typing (punctuation, the space, learning) at the left
// and Switching (the toggle key, the Command keys, new applications) at
// the right; the windows of the dictionary, the learning, the applications
// left out and the keys at the foot.
- (NSView *)view
{
  NSFont *font = [NSFont systemFontOfSize:12];
  NSFont *small = [NSFont systemFontOfSize:11];
  NSMutableArray *titles;
  NSArray *footTitles;
  SEL footActions[] = {@selector(showDictionary:), @selector(forgetLearning:),
                       @selector(showApps:), @selector(showKeys:)};
  NSView *c;
  NSSize cs;
  CGFloat lw, pw, y, x, bw, gap, rw;
  int i;

  if (frameView != nil)
    return frameView;

  view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 388, 210)];

  // the engine, its state, Restart
  lw = [self widthOf:@[ _(@"Engine:") ] font:font] + 4;
  [view addSubview:[self label:_(@"Engine:") frame:NSMakeRect(8, 185, lw, 20)]];
  titles = [NSMutableArray array];
  for (i = 0; i < engineCount; i++)
    [titles addObject:engines[i][1]];
  enginePopUp = [self popUp:titles
                      frame:NSMakeRect(8 + lw + 4, 183, 110, 24)
                     action:@selector(engineChanged:)];
  [enginePopUp setToolTip:_(@"Mozlumi converts nihonngp as 日本語 (a typo of nihongo)")];
  [view addSubview:enginePopUp];
  rw = fmax(70, [self widthOf:@[ _(@"Restart") ] font:font] + 24);
  restartButton = [self button:_(@"Restart")
                         frame:NSMakeRect(380 - rw, 183, rw, 24)
                        action:@selector(restart:)];
  [restartButton setToolTip:_(@"Start the engine again (when conversions stop)")];
  [view addSubview:restartButton];
  x = 8 + lw + 4 + 110 + 8;
  stateField = [self label:@"" frame:NSMakeRect(x, 186, 380 - rw - 6 - x, 18)];
  [stateField setFont:small];
  [view addSubview:stateField];
  bw = fmax(96, [self widthOf:@[ _(@"Suggestions...") ] font:small] + 20);
  engineField = [self label:@"" frame:NSMakeRect(8, 160, 372 - bw - 4, 18)];
  [engineField setFont:small];
  [view addSubview:engineField];
  suggestButton = [self button:_(@"Suggestions...")
                         frame:NSMakeRect(380 - bw, 158, bw, 22)
                        action:@selector(showSuggestions:)];
  [suggestButton setFont:small];
  [suggestButton setToolTip:_(@"The suggestions while typing, and Mozlumi's typo fixes")];
  [view addSubview:suggestButton];

  // Typing
  {
    NSBox *box = [self box:_(@"Typing") frame:NSMakeRect(8, 52, 184, 106)];
    c = [box contentView];
    cs = [c frame].size;
    lw = [self widthOf:@[ _(@"Punctuation:"), _(@"Space:") ] font:font] + 4;
    pw = cs.width - 4 - lw - 4 - 4;
    y = cs.height - 4 - 24;
    [c addSubview:[self label:_(@"Punctuation:") frame:NSMakeRect(4, y + 2, lw, 20)]];
    titles = [NSMutableArray array];
    for (i = 0; i < NBIMEPunctuationCount; i++)
      [titles addObject:punctuations[i]];
    punctuationPopUp = [self popUp:titles
                             frame:NSMakeRect(4 + lw + 4, y, pw, 24)
                            action:@selector(punctuationChanged:)];
    [c addSubview:punctuationPopUp];
    y -= 28;
    [c addSubview:[self label:_(@"Space:") frame:NSMakeRect(4, y + 2, lw, 20)]];
    spacePopUp = [self popUp:@[ _(@"Full width"), _(@"Half width") ]
                       frame:NSMakeRect(4 + lw + 4, y, pw, 24)
                      action:@selector(spaceChanged:)];
    [spacePopUp setToolTip:_(@"The Space key while Japanese input is on, with nothing to convert")];
    [c addSubview:spacePopUp];
    y -= 26;
    learningSwitch = [self switchButton:_(@"Learn my choices")
                                  frame:NSMakeRect(4, y + 2, cs.width - 8, 20)
                                 action:@selector(learningChanged:)];
    [learningSwitch setToolTip:_(@"The candidates chosen come first the next time (in every application)")];
    [c addSubview:learningSwitch];
    [view addSubview:box];
  }

  // Switching
  {
    NSBox *box = [self box:_(@"Switching") frame:NSMakeRect(196, 52, 184, 106)];
    c = [box contentView];
    cs = [c frame].size;
    lw = [self widthOf:@[ _(@"Key:") ] font:font] + 4;
    pw = cs.width - 4 - lw - 4 - 4;
    y = cs.height - 4 - 24;
    [c addSubview:[self label:_(@"Key:") frame:NSMakeRect(4, y + 2, lw, 20)]];
    titles = [NSMutableArray array];
    for (i = 0; i < toggleKeyCount; i++)
      [titles addObject:_(toggleKeys[i][1])];
    toggleKeyPopUp = [self popUp:titles
                           frame:NSMakeRect(4 + lw + 4, y, pw, 24)
                          action:@selector(toggleKeyChanged:)];
    [toggleKeyPopUp setToolTip:_(@"The key that turns Japanese input on and off")];
    [c addSubview:toggleKeyPopUp];
    y -= 28;
    commandTapSwitch = [self switchButton:_(@"Command keys alone")
                                    frame:NSMakeRect(4, y + 2, cs.width - 8, 20)
                                   action:@selector(commandTapChanged:)];
    [commandTapSwitch setToolTip:_(@"The right Command key pressed alone turns Japanese input on, the left one off")];
    [c addSubview:commandTapSwitch];
    y -= 26;
    startSwitch = [self switchButton:_(@"Start in Japanese")
                               frame:NSMakeRect(4, y + 2, cs.width - 8, 20)
                              action:@selector(startChanged:)];
    [startSwitch setToolTip:_(@"Applications opened from now on start with Japanese input on")];
    [c addSubview:startSwitch];
    [view addSubview:box];
  }

  // the windows
  footTitles = @[ _(@"Words..."), _(@"Forget Learning..."), _(@"Applications..."), _(@"Keys...") ];
  gap = 6;
  bw = floor((372 - 3 * gap) / 4);
  for (i = 0; i < 4; i++) {
    NSButton *b = [self button:[footTitles objectAtIndex:i]
                         frame:NSMakeRect(8 + i * (bw + gap), 22, bw, 24)
                        action:footActions[i]];
    [b setFont:small];
    [view addSubview:b];
  }
  [[view subviews].lastObject setToolTip:_(@"The keys while typing Japanese")];

  {
    NSTextField *note = [self label:_(@"Applications use the changes from their next key.")
                              frame:NSMakeRect(6, 1, 376, 17)];
    [note setFont:small];
    [view addSubview:note];
  }

  [self showSettings];
  [self showState];
  timer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                           target:self
                                         selector:@selector(tick:)
                                         userInfo:nil
                                          repeats:YES];

  frameView = [[NSView alloc] initWithFrame:[view frame]];
  [frameView setAutoresizesSubviews:YES];
  [view setAutoresizingMask:(NSViewMinXMargin | NSViewMaxXMargin |
                             NSViewMinYMargin | NSViewMaxYMargin)];
  [frameView addSubview:view];
  return frameView;
}

#pragma mark - Settings

- (NSInteger)engineIndex:(NSString *)engine
{
  int i;

  for (i = 0; i < engineCount; i++) {
    if ([engines[i][0] isEqual:engine])
      return i;
  }
  return 0;
}

// the controls from the settings file (the tray may have changed it)
- (void)showSettings
{
  NSDictionary *s = NBIMESettings();
  NSString *key = [s objectForKey:@"ToggleKey"];
  NSInteger p = [[s objectForKey:@"Punctuation"] integerValue];
  NSInteger e = [self engineIndex:[s objectForKey:@"Engine"]];
  int i, k = 0;

  for (i = 0; i < toggleKeyCount; i++) {
    if ([toggleKeys[i][0] isEqual:key])
      k = i;
  }
  [enginePopUp selectItemAtIndex:e];
  [engineField setStringValue:_(engines[e][2])];
  [punctuationPopUp selectItemAtIndex:(p >= 0 && p < NBIMEPunctuationCount) ? p : 0];
  [spacePopUp selectItemAtIndex:[[s objectForKey:@"FullWidthSpace"] boolValue] ? 0 : 1];
  [learningSwitch setState:[[s objectForKey:@"Learning"] boolValue]];
  [toggleKeyPopUp selectItemAtIndex:k];
  [commandTapSwitch setState:[[s objectForKey:@"CommandTap"] boolValue]];
  [startSwitch setState:[[s objectForKey:@"StartInJapanese"] boolValue]];
  if (suggestPanel != nil)
    [self showSuggestSettings];
}

// the engine chosen: running or not (its server answers PING)
- (void)showState
{
  NSString *engine = NBIMESetting(@"Engine");
  BOOL running = (NBIMEEngineRequest(engine ? engine : @"mozc", @"PING") != nil);

  [stateField setStringValue:running ? _(@"Running") : _(@"Not running")];
  [stateField setTextColor:running ? [NSColor blackColor] : [NSColor darkGrayColor]];
}

- (void)tick:(NSTimer *)t
{
  if ([frameView window] == nil)
    return;
  // the tray may have switched the engine
  if ([enginePopUp indexOfSelectedItem] != [self engineIndex:NBIMESetting(@"Engine")])
    [self showSettings];
  [self showState];
}

- (void)engineChanged:(id)sender
{
  NSInteger i = [enginePopUp indexOfSelectedItem];

  if (i < 0 || i >= engineCount)
    return;
  [engineField setStringValue:_(engines[i][2])];
  if ([engines[i][0] isEqual:NBIMESetting(@"Engine")])
    return;
  NBIMESetSetting(@"Engine", engines[i][0]);
  // only the engine chosen runs (as the tray does)
  runStartScript(@[ @"only", engines[i][0] ]);
  [stateField setStringValue:_(@"Starting...")];
}

- (void)restart:(id)sender
{
  runStartScript(@[ @"restart" ]);
  [stateField setStringValue:_(@"Starting...")];
}

- (void)punctuationChanged:(id)sender
{
  NBIMESetSetting(@"Punctuation",
                  [NSNumber numberWithInteger:[punctuationPopUp indexOfSelectedItem]]);
}

- (void)spaceChanged:(id)sender
{
  NBIMESetSetting(@"FullWidthSpace",
                  [NSNumber numberWithBool:[spacePopUp indexOfSelectedItem] == 0]);
}

- (void)learningChanged:(id)sender
{
  NBIMESetSetting(@"Learning", [NSNumber numberWithBool:[learningSwitch state] == NSOnState]);
}

- (void)toggleKeyChanged:(id)sender
{
  NSInteger i = [toggleKeyPopUp indexOfSelectedItem];

  if (i >= 0 && i < toggleKeyCount)
    NBIMESetSetting(@"ToggleKey", toggleKeys[i][0]);
  if (keysPanel != nil)
    [self fillKeys];
}

- (void)commandTapChanged:(id)sender
{
  NBIMESetSetting(@"CommandTap", [NSNumber numberWithBool:[commandTapSwitch state] == NSOnState]);
}

- (void)startChanged:(id)sender
{
  NBIMESetSetting(@"StartInJapanese", [NSNumber numberWithBool:[startSwitch state] == NSOnState]);
}

#pragma mark - Learning

- (void)forgetLearning:(id)sender
{
  if (NSRunAlertPanel(_(@"Forget Learning"),
                      _(@"Forget every choice of candidates learned so far?  The words of the dictionary stay."),
                      _(@"Forget"), _(@"Cancel"), nil) != NSAlertDefaultReturn)
    return;
  NBIMEResetLearning();                        // the IME's (learning.plist)
  NBIMEEngineRequest(@"mozc", @"FORGET");      // Mozc's own, where it runs
  NBIMEEngineRequest(@"mozlumi", @"FORGET");
}

#pragma mark - The user dictionary

- (void)updateDictNote
{
  [dictNote setStringValue:[NSString stringWithFormat:_(@"%lu words. Type the reading in hiragana."),
                                     (unsigned long)[words count]]];
}

- (void)saveWords
{
  if (!NBIMESetUserDictEntries(words))
    NSRunAlertPanel(_(@"Words"), _(@"The dictionary could not be saved."), _(@"OK"), nil, nil);
  [dictTable reloadData];
  [self updateDictNote];
}

- (void)showDictionary:(id)sender
{
  words = [NSMutableArray arrayWithArray:NBIMEUserDictEntries()];
  if (dictPanel == nil) {
    NSSize size = NSMakeSize(440, 330);
    NSView *v;
    NSFont *font = [NSFont systemFontOfSize:12];
    CGFloat widths[] = {150, 170, 70};
    CGFloat m = 10, y, rl, wl, kw, bw;
    NSArray *kinds = NBIMEUserDictKinds();
    NSMutableArray *kindTitles = [NSMutableArray array];

    for (NSString *k in kinds)
      [kindTitles addObject:_(k)];
    dictPanel = [self panelWithTitle:_(@"Words") size:size];
    v = [dictPanel contentView];

    // the entry row and the buttons at the foot, the list above them
    bw = fmax(80, [self widthOf:@[ _(@"Add"), _(@"Remove") ] font:font] + 24);
    y = m;
    dictNote = [self label:@"" frame:NSMakeRect(m, y + 4, size.width - 2 * m - 2 * bw - 12, 18)];
    [dictNote setFont:[NSFont systemFontOfSize:11]];
    [v addSubview:dictNote];
    [v addSubview:[self button:_(@"Remove")
                         frame:NSMakeRect(size.width - m - 2 * bw - 6, y, bw, 24)
                        action:@selector(removeWord:)]];
    [v addSubview:[self button:_(@"Add")
                         frame:NSMakeRect(size.width - m - bw, y, bw, 24)
                        action:@selector(addWord:)]];
    y += 32;
    rl = [self widthOf:@[ _(@"Reading:") ] font:font] + 4;
    wl = [self widthOf:@[ _(@"Word:") ] font:font] + 4;
    kw = 76;
    [v addSubview:[self label:_(@"Reading:") frame:NSMakeRect(m, y + 2, rl, 20)]];
    readingField = [[NSTextField alloc] initWithFrame:NSMakeRect(m + rl, y, 120, 22)];
    [v addSubview:readingField];
    [v addSubview:[self label:_(@"Word:")
                        frame:NSMakeRect(m + rl + 128, y + 2, wl, 20)]];
    wordField = [[NSTextField alloc]
        initWithFrame:NSMakeRect(m + rl + 128 + wl, y,
                                 size.width - m - kw - 6 - (m + rl + 128 + wl), 22)];
    [wordField setTarget:self];
    [wordField setAction:@selector(addWord:)];
    [v addSubview:wordField];
    [readingField setNextKeyView:wordField];
    [wordField setNextKeyView:readingField];
    kindPopUp = [self popUp:kindTitles
                      frame:NSMakeRect(size.width - m - kw, y - 1, kw, 24)
                     action:NULL];
    [kindPopUp setRefusesFirstResponder:NO];
    [v addSubview:kindPopUp];
    y += 32;

    dictTable = [self tableIn:v
                        frame:NSMakeRect(m, y, size.width - 2 * m, size.height - y - m)
                      columns:@[ @"Reading", @"Word", @"Kind" ]
                       titles:@[ _(@"Reading"), _(@"Word"), _(@"Kind") ]
                       widths:widths];
  }
  [dictTable reloadData];
  [self updateDictNote];
  [dictPanel makeKeyAndOrderFront:self];
  [dictPanel makeFirstResponder:readingField];
}

- (void)addWord:(id)sender
{
  NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
  NSString *reading = [[readingField stringValue] stringByTrimmingCharactersInSet:ws];
  NSString *word = [[wordField stringValue] stringByTrimmingCharactersInSet:ws];
  NSArray *kinds = NBIMEUserDictKinds();
  NSInteger k = [kindPopUp indexOfSelectedItem];
  NSUInteger i;

  if ([reading length] == 0 || [word length] == 0) {
    NSBeep();
    [dictPanel makeFirstResponder:([reading length] == 0) ? readingField : wordField];
    return;
  }
  // the same reading and word again: the kind is changed
  for (i = 0; i < [words count]; i++) {
    NSDictionary *o = [words objectAtIndex:i];
    if ([[o objectForKey:@"Reading"] isEqual:reading] && [[o objectForKey:@"Word"] isEqual:word]) {
      [words removeObjectAtIndex:i];
      break;
    }
  }
  [words addObject:@{
    @"Reading" : reading,
    @"Word" : word,
    @"Kind" : [kinds objectAtIndex:(k >= 0 && k < (NSInteger)[kinds count]) ? k : 0]
  }];
  [self saveWords];
  [dictTable selectRow:[words count] - 1 byExtendingSelection:NO];
  [dictTable scrollRowToVisible:[words count] - 1];
  [readingField setStringValue:@""];
  [wordField setStringValue:@""];
  [dictPanel makeFirstResponder:readingField];
}

- (void)removeWord:(id)sender
{
  NSInteger row = [dictTable selectedRow];

  if (row < 0 || row >= (NSInteger)[words count]) {
    NSBeep();
    return;
  }
  [words removeObjectAtIndex:row];
  [self saveWords];
}

#pragma mark - The applications left out

- (void)saveApps
{
  NBIMESetSetting(@"ExcludedApps", [NSArray arrayWithArray:apps]);
  [appsTable reloadData];
}

- (void)showApps:(id)sender
{
  id list = NBIMESetting(@"ExcludedApps");

  apps = [NSMutableArray arrayWithArray:[list isKindOfClass:[NSArray class]] ? list : @[]];
  if (appsPanel == nil) {
    NSSize size = NSMakeSize(330, 300);
    NSView *v;
    NSFont *font = [NSFont systemFontOfSize:12];
    CGFloat widths[] = {200};
    CGFloat m = 10, y, bw;
    NSTextField *note;

    appsPanel = [self panelWithTitle:_(@"Applications Left Out") size:size];
    v = [appsPanel contentView];
    bw = fmax(72, [self widthOf:@[ _(@"Add"), _(@"Choose..."), _(@"Remove"), _(@"Defaults") ]
                           font:font] + 20);
    y = m;
    [v addSubview:[self button:_(@"Defaults")
                         frame:NSMakeRect(m, y, bw, 24)
                        action:@selector(defaultApps:)]];
    [v addSubview:[self button:_(@"Remove")
                         frame:NSMakeRect(size.width - m - bw, y, bw, 24)
                        action:@selector(removeApp:)]];
    y += 30;
    appField = [[NSTextField alloc]
        initWithFrame:NSMakeRect(m, y, size.width - 2 * m - 2 * bw - 12, 22)];
    [appField setTarget:self];
    [appField setAction:@selector(addApp:)];
    [v addSubview:appField];
    [v addSubview:[self button:_(@"Add")
                         frame:NSMakeRect(size.width - m - 2 * bw - 6, y - 1, bw, 24)
                        action:@selector(addApp:)]];
    [v addSubview:[self button:_(@"Choose...")
                         frame:NSMakeRect(size.width - m - bw, y - 1, bw, 24)
                        action:@selector(chooseApp:)]];
    y += 30;
    note = [self label:_(@"Japanese input stays off in these applications (by the name of the program).")
                 frame:NSMakeRect(m, size.height - m - 32, size.width - 2 * m, 32)];
    [note setFont:[NSFont systemFontOfSize:11]];
    [[note cell] setWraps:YES];
    [v addSubview:note];
    appsTable = [self tableIn:v
                        frame:NSMakeRect(m, y, size.width - 2 * m, size.height - m - 36 - y)
                      columns:@[ @"Name" ]
                       titles:@[ _(@"Application") ]
                       widths:widths];
  }
  [appsTable reloadData];
  [appsPanel makeKeyAndOrderFront:self];
  [appsPanel makeFirstResponder:appField];
}

- (void)addAppNamed:(NSString *)name
{
  name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([name length] == 0) {
    NSBeep();
    return;
  }
  if (![apps containsObject:name]) {
    [apps addObject:name];
    [self saveApps];
  }
  [appsTable selectRow:[apps indexOfObject:name] byExtendingSelection:NO];
}

- (void)addApp:(id)sender
{
  [self addAppNamed:[appField stringValue]];
  [appField setStringValue:@""];
}

// an application bundle: the name of its program (the process name)
- (void)chooseApp:(id)sender
{
  NSOpenPanel *op = [NSOpenPanel openPanel];

  [op setCanChooseDirectories:NO];
  [op setAllowsMultipleSelection:NO];
  [op setTitle:_(@"Choose an Application")];
  if ([op runModalForDirectory:@"/Applications" file:nil types:@[ @"app" ]] != NSOKButton)
    return;
  {
    NSString *path = [[op filenames] firstObject];
    NSBundle *b = [NSBundle bundleWithPath:path];
    NSString *exe = [[b infoDictionary] objectForKey:@"NSExecutable"];
    [self addAppNamed:[exe length] ? exe : [[path lastPathComponent] stringByDeletingPathExtension]];
  }
}

- (void)removeApp:(id)sender
{
  NSInteger row = [appsTable selectedRow];

  if (row < 0 || row >= (NSInteger)[apps count]) {
    NSBeep();
    return;
  }
  [apps removeObjectAtIndex:row];
  [self saveApps];
}

- (void)defaultApps:(id)sender
{
  apps = [NSMutableArray arrayWithArray:NBIMEDefaultExcludedApps()];
  [self saveApps];
}

#pragma mark - The keys

// the toggle key set, as the pop-up shows it
- (NSString *)toggleKeyTitle
{
  NSString *key = NBIMESetting(@"ToggleKey");
  int i;

  for (i = 0; i < toggleKeyCount; i++) {
    if ([toggleKeys[i][0] isEqual:key])
      return _(toggleKeys[i][1]);
  }
  return _(toggleKeys[0][1]);
}

- (void)fillKeys
{
  NSView *v = [keysPanel contentView];
  NSFont *font = [NSFont systemFontOfSize:12];
  NSMutableArray *names = [NSMutableArray array];
  CGFloat m = 12, kw, y, h = [v frame].size.height;
  int i;

  for (NSView *s in [[v subviews] copy])
    [s removeFromSuperview];
  for (i = 0; i < keyListCount; i++)
    [names addObject:i == 0 ? [self toggleKeyTitle] : _(keyList[i][0])];
  kw = [self widthOf:names font:font] + 14;
  y = h - m - 18;
  for (i = 0; i < keyListCount; i++) {
    NSTextField *k = [self label:[names objectAtIndex:i] frame:NSMakeRect(m, y, kw, 18)];
    NSTextField *d = [self label:_(keyList[i][1])
                           frame:NSMakeRect(m + kw, y, [v frame].size.width - m - kw - m, 18)];
    [k setFont:[NSFont boldSystemFontOfSize:12]];
    [d setFont:font];
    [v addSubview:k];
    [v addSubview:d];
    y -= 19;
  }
}

- (void)showKeys:(id)sender
{
  if (keysPanel == nil)
    keysPanel = [self panelWithTitle:_(@"Keys") size:NSMakeSize(560, keyListCount * 19 + 26)];
  [self fillKeys];
  [keysPanel makeKeyAndOrderFront:self];
}

#pragma mark - Suggestions and typo fixes

- (void)showSuggestSettings
{
  NSDictionary *s = NBIMESettings();
  NSInteger n = [[s objectForKey:@"SuggestCount"] integerValue];
  NSInteger st = [[s objectForKey:@"TypoStrength"] integerValue];
  BOOL on = [[s objectForKey:@"TypoCorrection"] boolValue];
  int i, k = 1;

  for (i = 0; i < suggestCountCount; i++) {
    if (suggestCounts[i] == n)
      k = i;
  }
  [suggestCountPopUp selectItemAtIndex:k];
  for (i = 0; i < typoSettingCount; i++) {
    [typoSwitches[i] setState:[[s objectForKey:typoSettings[i][0]] boolValue]];
    if (i > 0)
      [typoSwitches[i] setEnabled:on];
  }
  k = 1;
  for (i = 0; i < 3; i++) {
    if (strengths[i] == st)
      k = i;
  }
  [strengthPopUp selectItemAtIndex:k];
  [strengthPopUp setEnabled:on];
}

- (void)showSuggestions:(id)sender
{
  NSFont *font = [NSFont systemFontOfSize:12];
  NSFont *small = [NSFont systemFontOfSize:11];
  CGFloat w = 380, m = 12, y, lw;
  int i;

  if (suggestPanel == nil) {
    NSView *v, *c;
    NSBox *box;
    NSMutableArray *titles;
    NSSize cs;

    suggestPanel = [self panelWithTitle:_(@"Suggestions and Typo Fixes")
                                   size:NSMakeSize(w, 236)];
    v = [suggestPanel contentView];
    y = 236 - m - 24;
    lw = [self widthOf:@[ _(@"Suggestions while typing:") ] font:font] + 4;
    [v addSubview:[self label:_(@"Suggestions while typing:")
                        frame:NSMakeRect(m, y + 2, lw, 20)]];
    titles = [NSMutableArray array];
    for (i = 0; i < suggestCountCount; i++)
      [titles addObject:_(suggestCountTitles[i])];
    suggestCountPopUp = [self popUp:titles
                              frame:NSMakeRect(m + lw + 4, y, 80, 24)
                             action:@selector(suggestCountChanged:)];
    [suggestCountPopUp setToolTip:_(@"Words for what is typed so far: Tab chooses one, Return commits it")];
    [v addSubview:suggestCountPopUp];

    box = [self box:_(@"Typo fixes (Mozlumi)") frame:NSMakeRect(m - 4, 28, w - 2 * (m - 4), y - 32)];
    c = [box contentView];
    cs = [c frame].size;
    y = cs.height - 4 - 20;
    for (i = 0; i < typoSettingCount; i++) {
      typoSwitches[i] = [self switchButton:_(typoSettings[i][1])
                                     frame:NSMakeRect(i ? 22 : 4, y, cs.width - (i ? 26 : 8), 20)
                                    action:@selector(typoChanged:)];
      [typoSwitches[i] setTag:i];
      [typoSwitches[i] setToolTip:_(typoSettings[i][2])];
      [c addSubview:typoSwitches[i]];
      y -= 23;
    }
    lw = [self widthOf:@[ _(@"Strength:") ] font:font] + 4;
    [c addSubview:[self label:_(@"Strength:") frame:NSMakeRect(22, y, lw, 20)]];
    titles = [NSMutableArray array];
    for (i = 0; i < 3; i++)
      [titles addObject:_(strengthTitles[i])];
    strengthPopUp = [self popUp:titles
                          frame:NSMakeRect(22 + lw + 4, y - 2, 100, 24)
                         action:@selector(strengthChanged:)];
    [strengthPopUp setToolTip:_(@"How many fixes Mozlumi offers, how far from what was typed")];
    [c addSubview:strengthPopUp];
    [v addSubview:box];
    {
      NSTextField *note = [self label:_(@"Mozc has the suggestions only; the typo fixes are Mozlumi's.")
                                frame:NSMakeRect(m, 8, w - 2 * m, 17)];
      [note setFont:small];
      [v addSubview:note];
    }
  }
  [self showSuggestSettings];
  [suggestPanel makeKeyAndOrderFront:self];
}

- (void)suggestCountChanged:(id)sender
{
  NSInteger i = [suggestCountPopUp indexOfSelectedItem];
  NBIMESetSetting(@"SuggestCount",
                  [NSNumber numberWithInt:suggestCounts[(i >= 0 && i < suggestCountCount) ? i : 1]]);
}

- (void)typoChanged:(id)sender
{
  NSInteger i = [sender tag];
  NBIMESetSetting(typoSettings[i][0], [NSNumber numberWithBool:[sender state] == NSOnState]);
  if (i == 0)
    [self showSuggestSettings];
}

- (void)strengthChanged:(id)sender
{
  NSInteger i = [strengthPopUp indexOfSelectedItem];
  NBIMESetSetting(@"TypoStrength", [NSNumber numberWithInt:strengths[(i >= 0 && i < 3) ? i : 1]]);
}

#pragma mark - Tables

- (NSInteger)numberOfRowsInTableView:(NSTableView *)t
{
  return (t == appsTable) ? [apps count] : [words count];
}

- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)c row:(NSInteger)row
{
  if (t == appsTable)
    return (row < (NSInteger)[apps count]) ? [apps objectAtIndex:row] : nil;
  if (row >= (NSInteger)[words count])
    return nil;
  if ([[c identifier] isEqual:@"Kind"])
    return _([[words objectAtIndex:row] objectForKey:@"Kind"]);
  return [[words objectAtIndex:row] objectForKey:[c identifier]];
}

// a word chosen: in the fields, to change its kind or fix it
- (void)tableViewSelectionDidChange:(NSNotification *)n
{
  NSInteger row = [dictTable selectedRow];

  if ([n object] != dictTable || row < 0 || row >= (NSInteger)[words count])
    return;
  {
    NSDictionary *e = [words objectAtIndex:row];
    NSUInteger k = [NBIMEUserDictKinds() indexOfObject:[e objectForKey:@"Kind"]];
    [readingField setStringValue:[e objectForKey:@"Reading"]];
    [wordField setStringValue:[e objectForKey:@"Word"]];
    [kindPopUp selectItemAtIndex:(k == NSNotFound) ? 0 : k];
  }
}

@end
