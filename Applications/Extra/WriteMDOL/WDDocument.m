/*
  WDDocument.m
  WriteMDOL: a document.  See WDDocument.h.
*/

#import "WDDocument.h"
#import "WDText.h"
#import "WDRuler.h"
#import "WDColumns.h"
#import "WDOutline.h"
#import "WDTablePanel.h"

NSString *WDModeChanged = @"WDModeChanged";
static NSString *MD = @"Markdown", *TXT = @"Text", *RTFD = @"RTFD", *RTF = @"RTF";

/* ----------------------------------------------------------------- views */

/* What was copied last, with its structure (RTF has only the looks) */
static NSAttributedString *copied;
static int copiedChange;

/* A key with Command that no menu has is not text */
@interface WDTextView : WDKeyView
@end

@implementation WDTextView
- (WDDocument *) document { return (WDDocument *)[self delegate]; }

/* for other applications: the marks of the lists as text */
- (NSAttributedString *) exported: (NSRange)r
{
  return [[WDStyler new] exported:[[self textStorage] attributedSubstringFromRange:r]];
}
- (NSData *) RTFFromRange: (NSRange)r
{
  NSAttributedString *s = [self exported:r];
  return [s RTFFromRange:NSMakeRange(0, [s length]) documentAttributes:@{}];
}
- (NSData *) RTFDFromRange: (NSRange)r
{
  NSAttributedString *s = [self exported:r];
  return [s RTFDFromRange:NSMakeRange(0, [s length]) documentAttributes:@{}];
}

- (void) insertNewline: (id)s { if (![[self document] returnKeyIn:self]) [super insertNewline:s]; }
- (void) insertTab: (id)s { if (![[self document] tabKey:NO in:self]) [super insertTab:s]; }
- (void) insertBacktab: (id)s { if (![[self document] tabKey:YES in:self]) [super insertBacktab:s]; }
- (void) deleteBackward: (id)s { if (![[self document] deleteKeyIn:self]) [super deleteBackward:s]; }
- (void) insertText: (id)s
{
  if (![self hasMarkedText] && [s isKindOfClass:[NSString class]] && [s isEqualToString:@" "]
      && [[self document] spaceTypedIn:self]) return;
  [super insertText:s];
}
- (void) mouseDown: (NSEvent *)e { if (![[self document] mouseDown:e in:self]) [super mouseDown:e]; }

- (void) copy: (id)sender
{
  [super copy:sender];
  if ([self selectedRange].length) {
    copied = [[self textStorage] attributedSubstringFromRange:[self selectedRange]];
    copiedChange = [[NSPasteboard generalPasteboard] changeCount];
  }
}
- (void) cut: (id)sender
{
  if (![self selectedRange].length) return;
  [self copy:sender];
  [self delete:sender];
}
- (void) paste: (id)sender
{
  if (copied && [[NSPasteboard generalPasteboard] changeCount] == copiedChange) [[self document] insertStyled:copied];
  else [super paste:sender];
}
@end

/* a page of the layout mode: only NSTextView's own ways */
@interface WDLayoutView : WDKeyView
@end
@implementation WDLayoutView
+ (BOOL) isFree { return YES; }
@end

/* ------------------------------------------------------------- document */

@implementation WDDocument
{
  NSTextStorage *storage;
  WDStyler *styler;
  NSMutableAttributedString *master;   /* the text with its layout: all modes work on it */
  WDMode mode;
  BOOL changed;                        /* storage was: master does not know yet */
  NSWindow *window;
  NSView *bar, *area;
  NSScrollView *scroll;
  NSTextView *plainView;
  NSPopUpButton *sizePopup, *spacingPopup;
  WDRuler *ruler;
  WDPageView *pages;
  WDOutline *outliner;
  WDColumns *columns;
  NSPopUpButton *stylePopup, *zoomPopup;
  NSTextField *status;
  NSRange edited;
  BOOL fixing, numbersPages, crlf, bom;
}

static NSArray *styleKeys(void)
{
  static NSArray *a;
  if (!a) a = @[@"body", @"h1", @"h2", @"h3", @"h4", @"h5", @"h6", @"quote", @"ul", @"ol", @"task", @"code"];
  return a;
}
static NSString *styleName(NSUInteger i)
{
  static NSArray *a;
  if (!a) a = @[@"Body", @"Heading 1", @"Heading 2", @"Heading 3", @"Heading 4", @"Heading 5", @"Heading 6", @"Quote",
                @"Bulleted List", @"Numbered List", @"Task List", @"Code"];
  return _(a[i]);
}

- (id) init
{
  if (!(self = [super init])) return nil;
  styler = [WDStyler new];
  numbersPages = [[NSUserDefaults standardUserDefaults] boolForKey:@"WDPageNumbers"];
  master = [WDText text:@""];
  NSPrintInfo *pi = [[NSPrintInfo sharedPrintInfo] copy];
  if (![[NSUserDefaults standardUserDefaults] boolForKey:@"WDPrinterPaper"]) [pi setPaperSize:NSMakeSize(595, 842)];   /* A4 */
  [pi setLeftMargin:64];
  [pi setRightMargin:64];
  [pi setTopMargin:64];
  [pi setBottomMargin:64];
  [super setPrintInfo:pi];
  return self;
}

- (void) dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [plainView setDelegate:nil];
  for (NSTextContainer *c in [pages.layout textContainers]) [[c textView] setDelegate:nil];
  if ([window delegate] == (id)self) [window setDelegate:nil];
}

- (void) close
{
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  [super close];
}

/* ---------------------------------------------------------------- window */

static NSButton *button(NSView *bar, CGFloat *x, CGFloat w, NSString *title, SEL action, id target, NSString *tip)
{
  NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(*x, 4, w, 22)];
  [b setTitle:title];
  [b setTarget:target];
  [b setAction:action];
  [b setToolTip:_(tip)];
  [b setRefusesFirstResponder:YES];
  [bar addSubview:b];
  *x += w + 2;
  return b;
}

- (void) makeWindowControllers
{
  NSRect screen = [[NSScreen mainScreen] visibleFrame];
  CGFloat f = MAX(1, [[NSScreen mainScreen] userSpaceScaleFactor]);    /* (the screen is in pixels) */
  CGFloat w = MIN(880, screen.size.width / f - 90), h = MIN(780, screen.size.height / f - 40);
  NSRect r = NSMakeRect(0, 0, w, h);
  window = [[NSWindow alloc] initWithContentRect:r
    styleMask:NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask | NSResizableWindowMask
    backing:NSBackingStoreBuffered defer:YES];
  [window setReleasedWhenClosed:NO];
  [window setMinSize:NSMakeSize(420, 220)];
  NSView *cv = [window contentView];

  /* above: the ways to the other modes and the tools of this one */
  bar = [[NSView alloc] initWithFrame:NSMakeRect(0, h - 30, w, 30)];
  [bar setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  [cv addSubview:bar];

  /* below: counts, the zoom */
  status = [[NSTextField alloc] initWithFrame:NSMakeRect(6, 3, w - 110, 18)];
  [status setBezeled:NO];
  [status setDrawsBackground:NO];
  [status setEditable:NO];
  [status setSelectable:NO];
  [status setFont:[NSFont systemFontOfSize:11]];
  [status setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
  [cv addSubview:status];
  zoomPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(w - 96, 2, 76, 20) pullsDown:NO];
  for (NSNumber *z in @[@50, @75, @100, @125, @150, @200]) {
    [zoomPopup addItemWithTitle:[NSString stringWithFormat:@"%@%%", z]];
    [[zoomPopup lastItem] setTag:[z intValue]];
  }
  [zoomPopup setTarget:self];
  [zoomPopup setAction:@selector(zoomChosen:)];
  [zoomPopup setRefusesFirstResponder:YES];
  [zoomPopup setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
  [cv addSubview:zoomPopup];

  area = [[NSView alloc] initWithFrame:NSMakeRect(0, 24, w, h - 54)];
  [area setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [cv addSubview:area];

  NSWindowController *wc = [[NSWindowController alloc] initWithWindow:window];
  [self addWindowController:wc];
  [wc setShouldCascadeWindows:YES];
  [window center];
  int z = [[NSUserDefaults standardUserDefaults] integerForKey:@"WDZoom"];
  if ([zoomPopup indexOfItemWithTag:z] < 0) z = 100;
  [zoomPopup selectItemWithTag:z];
  [self show:WDTextMode at:0];
}

/* ----------------------------------------------------------------- modes */

- (WDMode) mode { return mode; }

- (NSUndoManager *) undoManagerForTextView: (NSTextView *)tv { return [self undoManager]; }

- (NSScrollView *) newScroll
{
  NSScrollView *s = [[NSScrollView alloc] initWithFrame:[area bounds]];
  [s setHasVerticalScroller:YES];
  [s setBorderType:NSBezelBorder];
  [s setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  return s;
}

- (void) makeText
{
  scroll = [self newScroll];
  NSSize c = [scroll contentSize];
  /* the outline mode shows the same text, with the handles of its blocks */
  Class k = mode == WDOutlineMode ? [WDOutline class] : [WDKeyView class];
  CGFloat side = mode == WDOutlineMode ? 24 : 8;
  plainView = [[k alloc] initWithFrame:NSMakeRect(0, 0, c.width, c.height)];
  outliner = mode == WDOutlineMode ? (WDOutline *)plainView : nil;
  [plainView setRichText:NO];
  [plainView setImportsGraphics:NO];
  [plainView setUsesFontPanel:NO];
  [plainView setUsesRuler:NO];
  [plainView setAllowsUndo:YES];
  [plainView setUsesFindPanel:YES];
  [plainView setHorizontallyResizable:NO];
  [plainView setVerticallyResizable:YES];
  [plainView setMinSize:NSMakeSize(0, c.height)];
  [plainView setMaxSize:NSMakeSize(1e6, 1e7)];
  [plainView setAutoresizingMask:NSViewWidthSizable];
  [plainView setTextContainerInset:NSMakeSize(side, 8)];
  [[plainView textContainer] setContainerSize:NSMakeSize(c.width - 2 * side, 1e7)];
  [[plainView textContainer] setWidthTracksTextView:YES];
  [plainView setFont:[WDText textFont]];
  [plainView setString:[WDText shown:master]];
  [plainView setDelegate:(id)self];
  storage = [plainView textStorage];
  [scroll setDocumentView:plainView];
  [area addSubview:scroll];
  if (mode == WDTextMode) [self showColumns:![[NSUserDefaults standardUserDefaults] boolForKey:@"WDNoColumns"]];
}

- (void) makePages: (Class)c with: (NSAttributedString *)s
{
  scroll = [self newScroll];
  [scroll setHasHorizontalScroller:YES];
  [[scroll contentView] setPostsFrameChangedNotifications:YES];
  storage = [[NSTextStorage alloc] initWithAttributedString:s];
  pages = [[WDPageView alloc] initWithStorage:storage printInfo:[self printInfo] textViewClass:c editable:YES delegate:self];
  pages.numbersPages = numbersPages;
  pages.zoom = MAX(50, [[zoomPopup selectedItem] tag]) / 100.0;
  [scroll setDocumentView:pages];
}

- (NSMutableAttributedString *) formatted
{
  NSMutableAttributedString *s = [WDMarkdown read:[WDText shown:master]];
  [styler style:NSMakeRange(0, [s length]) of:s];
  return s;
}

/* What was done in this mode goes into the text */
- (void) commit
{
  if (!window || !changed) return;
  changed = NO;
  if (mode == WDLayoutMode) {
    master = [[NSMutableAttributedString alloc] initWithAttributedString:storage];
    return;
  }
  NSString *t = [storage string];
  if (mode == WDMarkdownMode) {
    BOOL newline = ![master length] || [[master string] hasSuffix:@"\n"];
    t = [WDMarkdown write:storage];
    if (!newline && [t hasSuffix:@"\n"]) t = [t substringToIndex:[t length] - 1];
  }
  master = [WDText merge:t into:master];
}

- (void) leave
{
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  if (scroll) {
    [nc removeObserver:self name:NSViewFrameDidChangeNotification object:[scroll contentView]];
    [nc removeObserver:self name:NSViewBoundsDidChangeNotification object:[scroll contentView]];
  }
  if (storage) [nc removeObserver:self name:NSTextStorageDidProcessEditingNotification object:storage];
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  for (NSTextContainer *c in [pages.layout textContainers]) [[c textView] setDelegate:nil];
  [plainView setDelegate:nil];
  for (NSView *v in [[area subviews] copy]) [v removeFromSuperview];
  scroll = nil;
  plainView = nil;
  pages = nil;
  outliner = nil;
  columns = nil;
  ruler = nil;
  storage = nil;
  stylePopup = sizePopup = spacingPopup = nil;
}

/* master in the window, in a mode, with the insertion point where it is in
   the text (a place in [WDText shown:master]) */
- (void) show: (WDMode)m at: (NSUInteger)at
{
  NSString *text = [WDText shown:master];
  [self leave];
  mode = m;
  changed = NO;
  fixing = YES;
  edited = NSMakeRange(0, 0);
  if (m == WDTextMode || m == WDOutlineMode) [self makeText];
  else if (m == WDLayoutMode) {
    [WDText fitPictures:master];
    [self makePages:[WDLayoutView class] with:master];
    [area addSubview:scroll];
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"WDNoRuler"]) [self showRuler:YES];
  } else {
    [self makePages:[WDTextView class] with:[self formatted]];
    [area addSubview:scroll];
  }
  fixing = NO;
  [self makeBar];
  [zoomPopup setHidden:!pages];
  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  if (pages) [nc addObserver:self selector:@selector(resized:) name:NSViewFrameDidChangeNotification object:[scroll contentView]];
  if (m == WDLayoutMode) {
    [[scroll contentView] setPostsBoundsChangedNotifications:YES];
    [nc addObserver:self selector:@selector(scrolled:) name:NSViewBoundsDidChangeNotification object:[scroll contentView]];
  }
  [nc addObserver:self selector:@selector(textEdited:) name:NSTextStorageDidProcessEditingNotification object:storage];
  [pages place];

  NSTextView *tv = plainView ? plainView : [pages firstTextView];
  if (m == WDMarkdownMode) at = [WDText place:at of:text in:[storage string]];
  at = MIN(at, [storage length]);
  [window makeFirstResponder:tv];
  [tv setSelectedRange:NSMakeRange(at, 0)];
  if (m == WDLayoutMode) {
    if (![storage length]) [tv setTypingAttributes:[WDText plain]];
  } else if (m == WDMarkdownMode) {
    if (![storage length] || [self isEmptyEnd:at]) [tv setTypingAttributes:[styler attributesFor:@{WDParaKey: WDPara(@"body", 0)}]];
  }
  [tv scrollRangeToVisible:NSMakeRange(at, 0)];
  [self selectionMoved];
  [self updateStatus];
  [area setNeedsDisplay:YES];
  [[NSNotificationCenter defaultCenter] postNotificationName:WDModeChanged object:self];
}

/* From the text to a mode, from a mode to the text; not between the others */
- (BOOL) goTo: (WDMode)m
{
  if (m == mode || !window || (m != WDTextMode && mode != WDTextMode)) return NO;
  if ([[self textView] hasMarkedText]) [[self textView] unmarkText];
  [window endEditingFor:nil];
  [window makeFirstResponder:nil];
  NSUInteger at = [[self textView] selectedRange].location;
  NSString *here = [[storage string] copy];
  BOOL marks = mode == WDMarkdownMode;
  [self commit];
  if (marks) at = [WDText place:at of:here in:[WDText shown:master]];
  /* the places that the actions of a mode know are not those of another */
  [[self undoManager] removeAllActions];
  [self show:m at:at];
  return YES;
}
- (void) switchTo: (NSNumber *)m { [self goTo:[m intValue]]; }
/* after the event: the button or menu that asks for it goes away */
- (void) textMode: (id)s { [self performSelector:@selector(switchTo:) withObject:@(WDTextMode) afterDelay:0]; }
- (void) layoutMode: (id)s { [self performSelector:@selector(switchTo:) withObject:@(WDLayoutMode) afterDelay:0]; }
- (void) markdownMode: (id)s { [self performSelector:@selector(switchTo:) withObject:@(WDMarkdownMode) afterDelay:0]; }
- (void) outlineMode: (id)s { [self performSelector:@selector(switchTo:) withObject:@(WDOutlineMode) afterDelay:0]; }

static NSPopUpButton *popup(NSView *bar, CGFloat *x, CGFloat w, SEL action, id target, NSString *tip)
{
  NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(*x, 5, w, 20) pullsDown:NO];
  [p setTarget:target];
  [p setAction:action];
  [p setToolTip:_(tip)];
  [p setRefusesFirstResponder:YES];
  [bar addSubview:p];
  *x += w + 8;
  return p;
}
/* four lines, set to the left, center, right or both */
static NSImage *alignImage(int k)
{
  static const int w[] = {13, 8, 11, 6};
  NSImage *i = [[NSImage alloc] initWithSize:NSMakeSize(13, 11)];
  [i lockFocus];
  [[NSColor blackColor] set];
  for (int l = 0; l < 4; l++) {
    int n = k == 3 ? 13 : w[l];
    NSRectFill(NSMakeRect(k == 1 ? (13 - n) / 2 : k == 2 ? 13 - n : 0, 9 - 3 * l, n, 1));
  }
  [i unlockFocus];
  return i;
}

- (void) makeBar
{
  for (NSView *v in [[bar subviews] copy]) [v removeFromSuperview];
  CGFloat x = 6;
  if (mode == WDTextMode) {
    button(bar, &x, 90, _(@"Layout"), @selector(layoutMode:), self, @"Fonts, rulers and pages");
    button(bar, &x, 90, _(@"Markdown"), @selector(markdownMode:), self, @"Formatted Markdown");
    button(bar, &x, 90, _(@"Outline"), @selector(outlineMode:), self, @"Lines as blocks");
  } else {
    button(bar, &x, 110, _(@"Back to Text"), @selector(textMode:), self, @"Back to Text");
    x += 10;
  }
  if (mode == WDLayoutMode) {
    button(bar, &x, 70, _(@"Font..."), @selector(orderFrontFontPanel:), [NSFontManager sharedFontManager], @"Font Panel...");
    sizePopup = popup(bar, &x, 60, @selector(layoutSize:), self, @"Size");
    NSButton *b = button(bar, &x, 26, @"B", @selector(layoutBold:), self, @"Bold");
    [b setFont:[NSFont boldSystemFontOfSize:12]];
    button(bar, &x, 26, @"I", @selector(layoutItalic:), self, @"Italic");
    button(bar, &x, 26, @"U", @selector(underline:), nil, @"Underline");
    x += 8;
    static NSString *tips[] = {@"Align Left", @"Center", @"Align Right", @"Justify"};
    for (int k = 0; k < 4; k++) {
      b = button(bar, &x, 26, @"", @selector(layoutAlign:), self, tips[k]);
      [b setImage:alignImage(k)];
      [b setImagePosition:NSImageOnly];
      [b setTag:k];
    }
    x += 8;
    spacingPopup = popup(bar, &x, 90, @selector(layoutSpacing:), self, @"Line Spacing");
    for (NSNumber *k in @[@10, @12, @15, @20]) {
      [spacingPopup addItemWithTitle:[NSString stringWithFormat:_(@"%.1f lines"), [k intValue] / 10.0]];
      [[spacingPopup lastItem] setTag:[k intValue]];
    }
  } else if (mode == WDMarkdownMode) {
    stylePopup = popup(bar, &x, 130, @selector(styleChosen:), self, @"Style");
    for (NSUInteger i = 0; i < [styleKeys() count]; i++) [stylePopup addItemWithTitle:styleName(i)];
    NSButton *b = button(bar, &x, 26, @"B", @selector(toggleStrong:), self, @"Bold");
    [b setFont:[NSFont boldSystemFontOfSize:12]];
    button(bar, &x, 26, @"I", @selector(toggleEmphasis:), self, @"Emphasis");
    button(bar, &x, 26, @"S", @selector(toggleStrike:), self, @"Strikethrough");
    button(bar, &x, 30, @"<>", @selector(toggleCode:), self, @"Code");
    x += 8;
    button(bar, &x, 26, @"\u2022", @selector(toggleBullets:), self, @"Bulleted List");
    button(bar, &x, 26, @"1.", @selector(toggleNumbers:), self, @"Numbered List");
    button(bar, &x, 26, @"\u2713", @selector(toggleTasks:), self, @"Task List");
    x += 8;
    button(bar, &x, 60, _(@"Table"), @selector(tableButton:), self, @"Insert a table, or edit the one that is selected");
  } else if (mode == WDOutlineMode) {
    button(bar, &x, 90, _(@"New Line"), @selector(newBlock:), self, @"New Line");
    x += 8;
    button(bar, &x, 26, @"\u2190", @selector(promote:), self, @"Promote");
    button(bar, &x, 26, @"\u2192", @selector(demote:), self, @"Demote");
    button(bar, &x, 26, @"\u2191", @selector(moveUp:), self, @"Move Up");
    button(bar, &x, 26, @"\u2193", @selector(moveDown:), self, @"Move Down");
  }
  [bar setNeedsDisplay:YES];
}

/* the layout's tools show what is at the insertion point */
- (void) layoutMoved
{
  if (mode != WDLayoutMode) return;
  [ruler setNeedsDisplay:YES];
  NSFont *f = [self here][NSFontAttributeName];
  int z = rint([f ? f : [WDStyler bodyFont] pointSize]), t = [self spacingHere];
  static const int sizes[] = {8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36, 48, 72};
  [sizePopup removeAllItems];
  BOOL has = NO;
  for (int i = 0; i < 14; i++) {
    if (!has && sizes[i] >= z) {
      if (sizes[i] > z) { [sizePopup addItemWithTitle:[NSString stringWithFormat:@"%d", z]]; [[sizePopup lastItem] setTag:z]; }
      has = YES;
    }
    [sizePopup addItemWithTitle:[NSString stringWithFormat:@"%d", sizes[i]]];
    [[sizePopup lastItem] setTag:sizes[i]];
  }
  if (!has) { [sizePopup addItemWithTitle:[NSString stringWithFormat:@"%d", z]]; [[sizePopup lastItem] setTag:z]; }
  [sizePopup selectItemWithTag:z];
  int best = 10;
  for (NSMenuItem *i in [spacingPopup itemArray]) if (abs((int)[i tag] - t) < abs(best - t)) best = [i tag];
  [spacingPopup selectItemWithTag:best];
}

- (void) biggerText: (id)s { [self textSize:1]; }
- (void) smallerText: (id)s { [self textSize:-1]; }
- (void) textSize: (int)d
{
  CGFloat z = MAX(8, MIN(48, [[WDText textFont] pointSize] + d));
  [[NSUserDefaults standardUserDefaults] setFloat:z forKey:@"WDTextSize"];
  [plainView setFont:[WDText textFont]];
  [columns setNeedsDisplay:YES];
}

- (NSTextView *) textView
{
  id r = [window firstResponder];
  if ([r isKindOfClass:[NSTextView class]] && ![r isFieldEditor] && [r textStorage] == storage) return r;
  return plainView ? plainView : [pages firstTextView];
}

- (void) resized: (NSNotification *)n { [pages place]; [ruler setNeedsDisplay:YES]; }
- (void) scrolled: (NSNotification *)n { [ruler setNeedsDisplay:YES]; }

- (void) showRuler: (BOOL)on
{
  NSRect f = [area bounds];
  [ruler removeFromSuperview];
  ruler = nil;
  if (on) {
    f.size.height -= WDRulerHeight;
    ruler = [[WDRuler alloc] initWithFrame:NSMakeRect(0, NSMaxY(f), NSWidth(f), WDRulerHeight)];
    [ruler setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
    ruler.document = self;
    [area addSubview:ruler];
  }
  [scroll setFrame:f];
  [area setNeedsDisplay:YES];
}
- (void) layoutRuler: (id)s
{
  [[NSUserDefaults standardUserDefaults] setBool:ruler != nil forKey:@"WDNoRuler"];
  [self showRuler:ruler == nil];
}
/* where the text is under the ruler */
- (BOOL) ruler: (NSView *)v origin: (CGFloat *)x width: (CGFloat *)w zoom: (CGFloat *)z
{
  NSRect t = [pages textArea];
  *z = pages.zoom;
  *w = NSWidth(t);
  *x = [v convertPoint:[pages convertPoint:t.origin toView:nil] fromView:nil].x;
  return pages != nil;
}
- (void) say: (NSString *)s
{
  if (s) [status setStringValue:s];
  else [self updateStatus];
}

- (void) zoomChosen: (id)s
{
  int z = [[zoomPopup selectedItem] tag];
  pages.zoom = z / 100.0;
  [ruler setNeedsDisplay:YES];
  [[NSUserDefaults standardUserDefaults] setInteger:z forKey:@"WDZoom"];
  [[self textView] scrollRangeToVisible:[[self textView] selectedRange]];
}

/* -------------------------------------------------- the text's structure */

- (NSRange) paragraphRange: (NSRange)r { return [[storage string] paragraphRangeForRange:r]; }

/* at the end, after a newline: a paragraph without a character */
- (BOOL) isEmptyEnd: (NSUInteger)i
{
  NSUInteger n = [storage length];
  return i == n && (n == 0 || [[storage string] characterAtIndex:n - 1] == '\n');
}
- (NSDictionary *) paragraphAt: (NSUInteger)i
{
  NSDictionary *p = nil;
  if ([self isEmptyEnd:i]) p = [[pages firstTextView] typingAttributes][WDParaKey];
  else p = [storage attribute:WDParaKey atIndex:[self paragraphRange:NSMakeRange(i, 0)].location effectiveRange:NULL];
  return p ? p : WDPara(@"body", 0);
}
- (NSDictionary *) typingFrom: (NSDictionary *)a
{
  NSMutableDictionary *d = [[WDStyler marksOf:a] mutableCopy];
  for (NSString *k in @[WDLinkKey, WDImageKey, WDTableKey, WDVerbatimKey]) {
    if (d[k]) a = nil;
    [d removeObjectForKey:k];
  }
  if (a && !a[NSAttachmentAttributeName]) return a;      /* with the font chosen */
  return [styler attributesFor:d];
}

/* All changes go through here: they can be undone */
- (void) replace: (NSRange)r with: (NSAttributedString *)s name: (NSString *)name
{
  NSTextView *tv = [pages firstTextView];
  if (![tv shouldChangeTextInRange:r replacementString:[s string]]) return;
  BOOL was = fixing;
  fixing = YES;
  [storage replaceCharactersInRange:r withAttributedString:s];
  [tv didChangeText];
  fixing = was;
  if (name) [[self undoManager] setActionName:_(name)];
}

/* Change the paragraphs of a range.  f gives the new paragraph */
- (void) change: (NSRange)r name: (NSString *)name with: (NSDictionary *(^)(NSDictionary *p, NSString *text))f
{
  NSTextView *tv = [self textView];
  NSRange sel = [tv selectedRange], pr = [self paragraphRange:r];
  NSMutableAttributedString *s = [[storage attributedSubstringFromRange:pr] mutableCopy];
  NSUInteger x = 0;
  while (x < [s length]) {
    NSRange q = [[s string] paragraphRangeForRange:NSMakeRange(x, 0)];
    NSDictionary *p = [s attribute:WDParaKey atIndex:x effectiveRange:NULL];
    if (!p) p = WDPara(@"body", 0);
    NSDictionary *n = f(p, [[s string] substringWithRange:q]);
    if (n && ![n isEqual:p]) {
      [s addAttribute:WDParaKey value:n range:q];
      [styler style:q of:s];
    }
    x = NSMaxRange(q);
  }
  if ([s length]) {
    [self replace:pr with:s name:name];
    [tv setSelectedRange:sel];
  }
  if ([self isEmptyEnd:NSMaxRange(r)]) {
    NSDictionary *n = f([self paragraphAt:NSMaxRange(r)], @"");
    if (n) [tv setTypingAttributes:[styler attributesFor:@{WDParaKey: n}]];
  } else
    [tv setTypingAttributes:[self typingFrom:[storage attributesAtIndex:[self typingIndex:sel] effectiveRange:NULL]]];
  [self redraw];
  [self selectionMoved];
}
- (NSUInteger) typingIndex: (NSRange)sel
{
  NSUInteger i = sel.location;
  if (!sel.length && i > 0 && [[storage string] characterAtIndex:i - 1] != '\n') i--;
  return MIN(i, [storage length] - 1);
}
- (void) redraw
{
  /* the numbers of a list may have changed anywhere */
  [pages setNeedsDisplay:YES];
}

- (void) textEdited: (NSNotification *)n
{
  changed = YES;       /* (not every change of many pages is told to the delegate) */
  if (fixing || mode != WDMarkdownMode || !([storage editedMask] & NSTextStorageEditedCharacters)) return;
  NSRange r = [storage editedRange];
  edited = edited.length || edited.location ? NSUnionRange(edited, r) : r;
}

- (void) textDidChange: (NSNotification *)n
{
  changed = YES;
  if (mode != WDMarkdownMode) { [outliner textChanged]; [columns setNeedsDisplay:YES]; [self soon]; return; }
  NSUndoManager *um = [self undoManager];
  if (!fixing && ![[self textView] hasMarkedText]) {
    if (![um isUndoing] && ![um isRedoing]) [self repair];
    edited = NSMakeRange(0, 0);
    [self redraw];
  }
  [self soon];
}

/* A paragraph has one style: after joining two, after pasting */
- (void) repair
{
  NSUInteger n = [storage length];
  if (edited.location > n || !n) return;
  NSRange r = [self paragraphRange:NSIntersectionRange(edited, NSMakeRange(0, n))];
  NSTextView *tv = [self textView];
  NSRange sel = [tv selectedRange];
  NSUInteger x = r.location;
  BOOL done = NO;
  while (x < NSMaxRange(r) && x < [storage length]) {
    NSRange pr = [self paragraphRange:NSMakeRange(x, 0)], lr;
    NSDictionary *p = [storage attribute:WDParaKey atIndex:x longestEffectiveRange:&lr inRange:pr];
    if (!p || lr.length < pr.length) {
      NSMutableAttributedString *s = [[storage attributedSubstringFromRange:pr] mutableCopy];
      BOOL foreign = NO;
      NSFontManager *fm = [NSFontManager sharedFontManager];
      for (NSUInteger y = 0; y < [s length]; ) {      /* pasted from elsewhere */
        NSRange q;
        NSDictionary *a = [s attributesAtIndex:y effectiveRange:&q];
        if (!a[WDParaKey]) {
          NSFontTraitMask m = a[NSFontAttributeName] ? [fm traitsOfFont:a[NSFontAttributeName]] : 0;
          foreign = YES;
          if (m & NSBoldFontMask) [s addAttribute:WDStrongKey value:@YES range:q];
          if (m & NSItalicFontMask) [s addAttribute:WDEmphKey value:@YES range:q];
          id l = a[NSLinkAttributeName];
          if ([l isKindOfClass:[NSURL class]]) l = [l absoluteString];
          if ([l isKindOfClass:[NSString class]]) [s addAttribute:WDLinkKey value:@{@"u": l} range:q];
          if (!p) p = [s attribute:WDParaKey atIndex:[s length] - 1 effectiveRange:NULL];
        }
        y = NSMaxRange(q);
      }
      if (!p || (foreign && x > r.location && lr.length == pr.length)) p = WDPara(@"body", 0);
      [s addAttribute:WDParaKey value:p range:NSMakeRange(0, [s length])];
      [styler style:NSMakeRange(0, [s length]) of:s];
      [self replace:pr with:s name:nil];
      done = YES;
    }
    x = NSMaxRange(pr);
  }
  if (done && NSMaxRange(sel) <= [storage length]) [tv setSelectedRange:sel];
}

/* the counts, when the typing pauses */
- (void) soon
{
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(updateStatus) object:nil];
  [self performSelector:@selector(updateStatus) withObject:nil afterDelay:0.2];
}
- (void) updateStatus
{
  NSString *s = [storage string];
  NSUInteger n = [s length], c = 0;
  NSCharacterSet *w = [NSCharacterSet whitespaceAndNewlineCharacterSet];
  unichar buf[512];
  for (NSUInteger i = 0; i < n; i += 512) {
    NSUInteger k = MIN(512, n - i);
    [s getCharacters:buf range:NSMakeRange(i, k)];
    for (NSUInteger j = 0; j < k; j++)
      if (buf[j] > 32 && buf[j] != 0xA0 && !(buf[j] >= 0xDC00 && buf[j] < 0xE000) && (buf[j] < 128 || ![w characterIsMember:buf[j]])) c++;
  }
  NSUInteger at = [[self textView] selectedRange].location;
  if (!pages) {
    NSString *t = [NSString stringWithFormat:_(@"%lu characters"), (unsigned long)c];
    if (columns) t = [NSString stringWithFormat:@"%@    %@", t, [columns place]];
    [status setStringValue:t];
    return;
  }
  [status setStringValue:[NSString stringWithFormat:_(@"%lu characters    page %lu of %lu"), (unsigned long)c,
                           (unsigned long)[pages pageOfCharacter:at] + 1, (unsigned long)[pages numberOfPages]]];
}

- (void) textViewDidChangeSelection: (NSNotification *)n
{
  [self selectionMoved];
}
- (void) selectionMoved
{
  NSUInteger at = [[self textView] selectedRange].location;
  if (at > [storage length]) return;
  if (mode != WDMarkdownMode) {
    [self layoutMoved];
    [columns setNeedsDisplay:YES];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(updateStatus) object:nil];
    [self performSelector:@selector(updateStatus) withObject:nil afterDelay:0.2];
    return;
  }
  NSUInteger i = [styleKeys() indexOfObject:WDParaStyle([self paragraphAt:at])];
  if (i != NSNotFound) [stylePopup selectItemAtIndex:i];
  else [stylePopup selectItemAtIndex:-1];
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(updateStatus) object:nil];
  [self performSelector:@selector(updateStatus) withObject:nil afterDelay:0.2];
}

/* ------------------------------------------------------------------ keys */

- (void) insert: (NSString *)s paragraph: (NSDictionary *)p in: (NSTextView *)tv
{
  NSRange sel = [tv selectedRange];
  NSMutableDictionary *a = [[tv typingAttributes] mutableCopy];
  [a removeObjectForKey:NSAttachmentAttributeName];
  [self replace:sel with:[[NSAttributedString alloc] initWithString:s attributes:a] name:nil];
  NSUInteger at = sel.location + [s length];
  [tv setSelectedRange:NSMakeRange(at, 0)];
  if (p) {
    [self change:NSMakeRange(at, 0) name:nil with:^NSDictionary *(NSDictionary *o, NSString *t) { return p; }];
    [tv setTypingAttributes:[styler attributesFor:@{WDParaKey: p}]];
  }
  [tv scrollRangeToVisible:NSMakeRange(at, 0)];
}

- (BOOL) returnKeyIn: (NSTextView *)tv
{
  NSRange sel = [tv selectedRange];
  NSDictionary *p = [self paragraphAt:sel.location];
  NSString *s = WDParaStyle(p);
  NSRange pr = [self paragraphRange:NSMakeRange(sel.location, 0)];
  NSString *t = [[storage string] substringWithRange:pr];
  BOOL nl = [t hasSuffix:@"\n"], end = NSMaxRange(sel) >= NSMaxRange(pr) - nl, empty = [t length] == (NSUInteger)nl;
  if ([tv hasMarkedText]) return NO;

  if ((WDIsList(p) || [s isEqualToString:@"quote"]) && empty && !sel.length) {
    /* Return in an empty item: out of the list */
    int l = WDParaLevel(p);
    NSDictionary *n = l > 1 ? WDParaWith(WDParaWith(p, @"l", @(l - 1)), @"n", nil) : WDPara(@"body", 0);
    [self change:sel name:@"Style" with:^NSDictionary *(NSDictionary *o, NSString *x) { return n; }];
    return YES;
  }
  if ([s isEqualToString:@"code"] && empty && !sel.length && end && NSMaxRange(pr) == [storage length] && !nl) {
    [self change:sel name:@"Style" with:^NSDictionary *(NSDictionary *o, NSString *x) { return WDPara(@"body", 0); }];
    return YES;
  }
  if (WDHeadingLevel(p) || [s isEqualToString:@"table"] || [s isEqualToString:@"rule"]) {
    if (sel.location == pr.location && !empty && !sel.length) {
      /* a paragraph before it */
      NSDictionary *a = [styler attributesFor:@{WDParaKey: WDPara(@"body", 0)}];
      [self replace:NSMakeRange(sel.location, 0) with:[[NSAttributedString alloc] initWithString:@"\n" attributes:a] name:nil];
      [tv setSelectedRange:NSMakeRange(sel.location + 1, 0)];
      return YES;
    }
    if (!end) return NO;
    [self insert:@"\n" paragraph:WDPara(@"body", 0) in:tv];
    return YES;
  }
  NSDictionary *n = p;
  if ([s isEqualToString:@"task"]) n = WDParaWith(p, @"c", nil);
  if ([s isEqualToString:@"ol"]) n = WDParaWith(p, @"n", nil);
  if ([s isEqualToString:@"code"] || [s isEqualToString:@"raw"]) return NO;
  [self insert:@"\n" paragraph:n in:tv];
  return YES;
}

- (BOOL) tabKey: (BOOL)back in: (NSTextView *)tv
{
  NSRange sel = [tv selectedRange];
  NSDictionary *p = [self paragraphAt:sel.location];
  if (WDIsList(p)) {
    [self indent:back ? -1 : 1];
    return YES;
  }
  if (WDHeadingLevel(p) && (back || sel.location == [self paragraphRange:NSMakeRange(sel.location, 0)].location)) {
    if (back) [self promote:tv]; else [self demote:tv];
    return YES;
  }
  return back;
}

- (void) indent: (int)d
{
  [self change:[[self textView] selectedRange] name:d < 0 ? @"Promote" : @"Demote"
          with:^NSDictionary *(NSDictionary *p, NSString *t) {
    int l = WDParaLevel(p);
    if (!WDIsList(p)) return ([WDParaStyle(p) isEqualToString:@"quote"] || l) ? WDParaWith(p, @"l", @(MAX(1, MIN(6, l + d)))) : nil;
    return WDParaWith(WDParaWith(p, @"l", @(MAX(1, MIN(8, l + d)))), @"n", nil);
  }];
}

- (BOOL) deleteKeyIn: (NSTextView *)tv
{
  NSRange sel = [tv selectedRange];
  if (sel.length || [tv hasMarkedText]) return NO;
  NSDictionary *p = [self paragraphAt:sel.location];
  NSString *s = WDParaStyle(p);
  if ([self paragraphRange:NSMakeRange(sel.location, 0)].location != sel.location) return NO;
  if ([s isEqualToString:@"body"] && !WDParaLevel(p)) return NO;
  if ([s isEqualToString:@"table"] || [s isEqualToString:@"rule"] || [s isEqualToString:@"raw"]) return NO;
  /* inside a block of code: its lines join as usual */
  if ([s isEqualToString:@"code"] && sel.location > 0
      && [[storage attribute:WDParaKey atIndex:sel.location - 1 effectiveRange:NULL] isEqual:p]) return NO;
  [self change:sel name:@"Style" with:^NSDictionary *(NSDictionary *o, NSString *t) { return WDPara(@"body", 0); }];
  return YES;
}

/* "# ", "- ", "1. ", "> ", "[ ] ", "```" typed at the start of a paragraph */
- (BOOL) spaceTypedIn: (NSTextView *)tv
{
  NSRange sel = [tv selectedRange];
  if (sel.length || sel.location == 0) return NO;
  NSRange pr = [self paragraphRange:NSMakeRange(sel.location, 0)];
  NSUInteger k = sel.location - pr.location;
  if (k < 1 || k > 6) return NO;
  NSString *t = [[storage string] substringWithRange:NSMakeRange(pr.location, k)];
  NSDictionary *p = [self paragraphAt:sel.location], *n = nil;
  BOOL body = [WDParaStyle(p) isEqualToString:@"body"];
  if ([@"######" hasPrefix:t] && (body || WDHeadingLevel(p))) n = WDPara([NSString stringWithFormat:@"h%lu", (unsigned long)k], 0);
  else if (([t isEqualToString:@"[]"] || [t isEqualToString:@"[x]"]) && (body || [WDParaStyle(p) isEqualToString:@"ul"]))
    n = WDPara(@"task", MAX(1, WDParaLevel(p))), n = [t length] == 3 ? WDParaWith(n, @"c", @1) : n;
  else if (body && ([t isEqualToString:@"-"] || [t isEqualToString:@"*"] || [t isEqualToString:@"+"])) n = WDPara(@"ul", 1);
  else if (body && [t isEqualToString:@">"]) n = WDPara(@"quote", 1);
  else if (body && [t isEqualToString:@"```"]) n = WDParaWith(WDPara(@"code", 0), @"b", WDNewBlock());
  else if (body && [t hasSuffix:@"."] && [t intValue] > 0
           && [[NSString stringWithFormat:@"%d.", [t intValue]] isEqualToString:t]) {
    n = WDPara(@"ol", 1);
    if ([t intValue] != 1) n = WDParaWith(n, @"n", @([t intValue]));
  }
  if (!n) return NO;
  [self replace:NSMakeRange(pr.location, k) with:[NSAttributedString new] name:nil];
  [tv setSelectedRange:NSMakeRange(pr.location, 0)];
  [self change:NSMakeRange(pr.location, 0) name:@"Style" with:^NSDictionary *(NSDictionary *o, NSString *x) { return n; }];
  [tv setTypingAttributes:[styler attributesFor:@{WDParaKey: n}]];
  return YES;
}

- (BOOL) mouseDown: (NSEvent *)e in: (NSTextView *)tv
{
  if (![storage length]) return NO;
  NSPoint p = [tv convertPoint:[e locationInWindow] fromView:nil];
  NSTextContainer *tc = [tv textContainer];
  NSUInteger g = [pages.layout glyphIndexForPoint:p inTextContainer:tc];
  if (g >= [pages.layout numberOfGlyphs]) return NO;
  NSUInteger c = [pages.layout characterIndexForGlyphAtIndex:g];
  if (c >= [storage length]) return NO;
  NSRect lf = [pages.layout lineFragmentRectForGlyphAtIndex:g effectiveRange:NULL];
  NSDictionary *q = [self paragraphAt:c];
  if (p.y < NSMinY(lf) || p.y > NSMaxY(lf)) return NO;
  if ([WDParaStyle(q) isEqualToString:@"task"] && p.x < NSMinX(lf) && p.x > NSMinX(lf) - 22) {
    [self change:[self paragraphRange:NSMakeRange(c, 0)] name:@"Check" with:^NSDictionary *(NSDictionary *o, NSString *t) {
      return WDParaWith(o, @"c", o[@"c"] ? nil : @1);
    }];
    return YES;
  }
  NSString *table = [storage attribute:WDTableKey atIndex:c effectiveRange:NULL];
  if (table && [e clickCount] == 2) {
    [tv setSelectedRange:NSMakeRange(c, 1)];
    [self editTable:nil];
    return YES;
  }
  NSDictionary *l = [storage attribute:WDLinkKey atIndex:c effectiveRange:NULL];
  if (l && ([e modifierFlags] & NSCommandKeyMask)) {
    [self openLink:l[@"u"]];
    return YES;
  }
  return NO;
}

- (void) openLink: (NSString *)u
{
  if (![u length]) return;
  if ([u hasPrefix:@"#"]) return;
  /* only what a text may ask for: pages, mail, documents beside it */
  NSString *low = [u lowercaseString];
  if ([low hasPrefix:@"http://"] || [low hasPrefix:@"https://"] || [low hasPrefix:@"mailto:"]) {
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:u]];
    return;
  }
  if ([u rangeOfString:@":"].location != NSNotFound || !styler.directory) { NSBeep(); return; }
  NSString *path = [[u componentsSeparatedByString:@"#"][0] stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
  if (![path isAbsolutePath]) path = [styler.directory stringByAppendingPathComponent:path];
  if ([@[@"md", @"markdown"] containsObject:[[path pathExtension] lowercaseString]])
    [[NSDocumentController sharedDocumentController] openDocumentWithContentsOfFile:path display:YES];
  else NSBeep();
}

/* --------------------------------------------------------------- actions */

- (void) setStyle: (NSString *)s
{
  NSNumber *block = WDNewBlock();
  [self change:[[self textView] selectedRange] name:@"Style" with:^NSDictionary *(NSDictionary *p, NSString *t) {
    NSString *o = WDParaStyle(p);
    if ([o isEqualToString:s] || [o isEqualToString:@"table"] || [o isEqualToString:@"rule"]) return nil;
    NSDictionary *n = WDPara(s, 0);
    if (WDIsList(n) || [s isEqualToString:@"quote"]) n = WDPara(s, WDIsList(p) || [o isEqualToString:@"quote"] ? MAX(1, WDParaLevel(p)) : 1);
    if ([s isEqualToString:@"code"]) n = WDParaWith(n, @"b", block);
    return n;
  }];
}
- (void) styleChosen: (id)sender
{
  [self setStyle:styleKeys()[[stylePopup indexOfSelectedItem]]];
  [window makeFirstResponder:[self textView]];
}
- (void) setParagraphStyle: (id)sender { [self setStyle:styleKeys()[[sender tag]]]; }
- (void) toggle: (NSString *)s
{
  BOOL on = [WDParaStyle([self paragraphAt:[[self textView] selectedRange].location]) isEqualToString:s];
  [self setStyle:on ? @"body" : s];
}
- (void) toggleBullets: (id)s { [self toggle:@"ul"]; }
- (void) toggleNumbers: (id)s { [self toggle:@"ol"]; }
- (void) toggleTasks: (id)s { [self toggle:@"task"]; }

- (void) toggleMark: (NSString *)key name: (NSString *)name
{
  NSTextView *tv = [self textView];
  NSRange r = [tv selectedRange];
  if (!r.length) {
    NSMutableDictionary *d = [[WDStyler marksOf:[tv typingAttributes]] mutableCopy];
    if (d[key]) [d removeObjectForKey:key]; else d[key] = @YES;
    [tv setTypingAttributes:[styler attributesFor:d]];
    return;
  }
  NSMutableAttributedString *s = [[storage attributedSubstringFromRange:r] mutableCopy];
  NSRange all = NSMakeRange(0, r.length), q;
  BOOL on = [s attribute:key atIndex:0 longestEffectiveRange:&q inRange:all] != nil && q.length == all.length;
  if (on) [s removeAttribute:key range:all];
  else for (NSUInteger x = 0; x < all.length; ) {
    NSDictionary *a = [s attributesAtIndex:x effectiveRange:&q];
    if (!a[WDTableKey] && ![[[s string] substringWithRange:q] isEqualToString:@"\n"]) [s addAttribute:key value:@YES range:q];
    x = NSMaxRange(q);
  }
  [styler style:all of:s];
  [self replace:r with:s name:name];
  [tv setSelectedRange:r];
}
- (void) toggleStrong: (id)s { [self toggleMark:WDStrongKey name:@"Bold"]; }
- (void) toggleEmphasis: (id)s { [self toggleMark:WDEmphKey name:@"Emphasis"]; }
- (void) toggleStrike: (id)s { [self toggleMark:WDStrikeKey name:@"Strikethrough"]; }
- (void) toggleCode: (id)s { [self toggleMark:WDCodeKey name:@"Code"]; }

/* a panel with a text field or, for a table, a text */
- (NSString *) ask: (NSString *)title text: (NSString *)value lines: (int)lines
{
  CGFloat w = lines > 1 ? 480 : 380, h = 90 + (lines > 1 ? 180 : 24);
  NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, w, h) styleMask:NSTitledWindowMask
                                            backing:NSBackingStoreBuffered defer:YES];
  [p setReleasedWhenClosed:NO];
  [p setTitle:_(title)];
  NSView *cv = [p contentView];
  NSTextView *tv = nil;
  NSTextField *tf = nil;
  NSRect r = NSMakeRect(12, 50, w - 24, h - 66);
  if (lines > 1) {
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:r];
    [sv setHasVerticalScroller:YES];
    [sv setBorderType:NSBezelBorder];
    NSSize c = [sv contentSize];
    tv = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, c.width, c.height)];
    [tv setRichText:NO];
    [tv setVerticallyResizable:YES];
    [tv setMinSize:NSMakeSize(0, c.height)];
    [tv setMaxSize:NSMakeSize(1e6, 1e6)];
    [tv setFont:[NSFont userFixedPitchFontOfSize:12]];
    [tv setString:value];
    [sv setDocumentView:tv];
    [cv addSubview:sv];
    [p setInitialFirstResponder:tv];
  } else {
    r.size.height = 22;
    tf = [[NSTextField alloc] initWithFrame:r];
    [tf setStringValue:value];
    [tf setTarget:self];
    [tf setAction:@selector(endAsk:)];
    [cv addSubview:tf];
    [p setInitialFirstResponder:tf];
  }
  NSButton *ok = [[NSButton alloc] initWithFrame:NSMakeRect(w - 92, 12, 80, 24)];
  [ok setTitle:_(@"OK")];
  [ok setTag:1];
  [ok setTarget:self];
  [ok setAction:@selector(endAsk:)];
  if (lines == 1) [ok setKeyEquivalent:@"\r"];
  NSButton *no = [[NSButton alloc] initWithFrame:NSMakeRect(w - 180, 12, 80, 24)];
  [no setTitle:_(@"Cancel")];
  [no setTarget:self];
  [no setAction:@selector(cancelAsk:)];
  [no setKeyEquivalent:@"\e"];
  [cv addSubview:ok];
  [cv addSubview:no];
  [p center];
  [p makeFirstResponder:tv ? (id)tv : (id)tf];
  NSInteger k = [NSApp runModalForWindow:p];
  NSString *v = tv ? [[tv string] copy] : [[tf stringValue] copy];
  [p orderOut:nil];
  [window makeKeyWindow];
  return k == NSOKButton ? v : nil;
}
- (void) endAsk: (id)s { [NSApp stopModalWithCode:NSOKButton]; }
- (void) cancelAsk: (id)s { [NSApp stopModalWithCode:NSCancelButton]; }

- (void) makeLink: (id)sender
{
  NSTextView *tv = [self textView];
  NSRange r = [tv selectedRange];
  NSDictionary *old = nil;
  if ([storage length]) {
    NSUInteger i = MIN(r.location, [storage length] - 1);
    NSRange er;
    old = [storage attribute:WDLinkKey atIndex:i longestEffectiveRange:&er inRange:NSMakeRange(0, [storage length])];
    if (old && !r.length) r = er;
  }
  NSString *u = [self ask:@"Link (URL; empty: no link)" text:old[@"u"] ? old[@"u"] : @"https://" lines:1];
  if (!u) return;
  u = [u stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  NSMutableAttributedString *s;
  if (r.length) s = [[storage attributedSubstringFromRange:r] mutableCopy];
  else s = [[NSMutableAttributedString alloc] initWithString:u attributes:[tv typingAttributes]];
  if (![s length]) return;
  NSRange all = NSMakeRange(0, [s length]);
  [s removeAttribute:WDLinkKey range:all];
  if ([u length] && ![u isEqualToString:@"https://"]) [s addAttribute:WDLinkKey value:@{@"u": u} range:all];
  [styler style:all of:s];
  [self replace:r with:s name:@"Link"];
  [tv setSelectedRange:NSMakeRange(r.location + [s length], 0)];
  if (![self isEmptyEnd:r.location + [s length]])
    [tv setTypingAttributes:[self typingFrom:[storage attributesAtIndex:r.location effectiveRange:NULL]]];
}

/* a paragraph of its own, at the insertion point; the point goes after it */
- (void) insertBlock: (NSAttributedString *)b name: (NSString *)name
{
  NSTextView *tv = [self textView];
  NSUInteger at = [tv selectedRange].location;
  NSRange pr = [self paragraphRange:NSMakeRange(at, 0)];
  NSString *t = [[storage string] substringWithRange:pr];
  BOOL empty = ![[t stringByReplacingOccurrencesOfString:@"\n" withString:@""] length];
  NSDictionary *body = [styler attributesFor:@{WDParaKey: WDPara(@"body", 0)}];
  NSAttributedString *nl = [[NSAttributedString alloc] initWithString:@"\n" attributes:body];
  NSMutableAttributedString *s = [b mutableCopy];
  NSDictionary *a = [WDStyler marksOf:[b attributesAtIndex:0 effectiveRange:NULL]];
  NSAttributedString *own = [[NSAttributedString alloc] initWithString:@"\n" attributes:[styler attributesFor:@{WDParaKey: a[WDParaKey]}]];
  [s appendAttributedString:own];
  NSUInteger where = pr.location;
  if (!empty) {
    where = NSMaxRange(pr);
    if (![t hasSuffix:@"\n"]) [s insertAttributedString:nl atIndex:0];
  }
  [self replace:NSMakeRange(where, 0) with:s name:name];
  [tv setSelectedRange:NSMakeRange(where + [s length], 0)];
  if ([self isEmptyEnd:where + [s length]]) [tv setTypingAttributes:body];
}

- (void) insertRule: (id)sender
{
  NSDictionary *a = [styler attributesFor:@{WDParaKey: WDPara(@"rule", 0)}];
  [self insertBlock:[[NSAttributedString alloc] initWithString:@"\u00A0" attributes:a] name:@"Rule"];
}
- (void) insertTable: (id)sender
{
  NSMutableArray *names = [NSMutableArray array];
  for (int k = 1; k <= 3; k++) [names addObject:[NSString stringWithFormat:@"%@ %d", _(@"Column"), k]];
  WDTablePanel *p = [[WDTablePanel alloc] initWithRows:@[names, @[@"", @"", @""], @[@"", @"", @""]] alignments:@[@(-1), @(-1), @(-1)]];
  BOOL ok = [p run];
  [window makeKeyWindow];
  if (ok) [self insertBlock:[styler table:[p source]] name:@"Table"];
}
- (void) editTable: (id)sender
{
  NSRange r = [[self textView] selectedRange];
  if (r.location >= [storage length]) return;
  NSString *src = [storage attribute:WDTableKey atIndex:r.location effectiveRange:NULL];
  NSArray *al, *rows = src ? WDTableRows(src, &al) : nil;
  if (!rows) return;
  WDTablePanel *p = [[WDTablePanel alloc] initWithRows:rows alignments:al];
  NSString *was = [p source];
  BOOL ok = [p run];
  [window makeKeyWindow];
  if (!ok || [[p source] isEqualToString:was]) return;      /* (as it was written) */
  src = [p source];
  [self replace:NSMakeRange(r.location, 1) with:[styler table:src] name:@"Table"];
}
- (void) tableButton: (id)sender
{
  NSUInteger at = [[self textView] selectedRange].location;
  if (at < [storage length] && [storage attribute:WDTableKey atIndex:at effectiveRange:NULL]) [self editTable:sender];
  else [self insertTable:sender];
}
- (void) insertPicture: (id)sender
{
  NSOpenPanel *p = [NSOpenPanel openPanel];
  [p setTitle:_(@"Insert Picture")];
  if ([p runModalForTypes:[NSImage imageFileTypes]] != NSOKButton) return;
  NSString *path = [p filename], *u = path;
  if (styler.directory && [path hasPrefix:[styler.directory stringByAppendingString:@"/"]])
    u = [path substringFromIndex:[styler.directory length] + 1];
  NSDictionary *d = @{@"u": u, @"alt": [[path lastPathComponent] stringByDeletingPathExtension]};
  NSMutableDictionary *a = [[WDStyler marksOf:[[self textView] typingAttributes]] mutableCopy];
  a[WDImageKey] = d;
  NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"\uFFFC" attributes:a];
  [styler style:NSMakeRange(0, 1) of:s];
  [self insertStyled:s];
}

- (void) insertStyled: (NSAttributedString *)s
{
  NSTextView *tv = [self textView];
  NSRange r = [tv selectedRange];
  NSMutableAttributedString *m = [s mutableCopy];
  /* a part of a paragraph takes the style of where it goes */
  if ([[s string] rangeOfString:@"\n"].location == NSNotFound && ![s attribute:WDTableKey atIndex:0 effectiveRange:NULL]) {
    NSDictionary *p = [self paragraphAt:r.location];
    [m addAttribute:WDParaKey value:p range:NSMakeRange(0, [m length])];
    if (![p isEqual:[s attribute:WDParaKey atIndex:0 effectiveRange:NULL]]) [styler style:NSMakeRange(0, [m length]) of:m];
  }
  if (![tv shouldChangeTextInRange:r replacementString:[m string]]) return;
  [storage replaceCharactersInRange:r withAttributedString:m];
  [tv didChangeText];
  [tv setSelectedRange:NSMakeRange(r.location + [m length], 0)];
  [tv scrollRangeToVisible:[tv selectedRange]];
}

- (void) copyMarkdown: (id)sender
{
  NSRange r = [[self textView] selectedRange];
  if (!r.length) r = NSMakeRange(0, [storage length]);
  NSPasteboard *pb = [NSPasteboard generalPasteboard];
  [pb declareTypes:@[NSStringPboardType] owner:nil];
  [pb setString:[WDMarkdown write:[storage attributedSubstringFromRange:r]] forType:NSStringPboardType];
}
- (void) pasteMarkdown: (id)sender
{
  NSString *t = [[NSPasteboard generalPasteboard] stringForType:NSStringPboardType];
  if (![t length]) return;
  NSMutableAttributedString *s = [WDMarkdown read:[t stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]];
  if (![s length]) return;
  [styler style:NSMakeRange(0, [s length]) of:s];
  [self insertStyled:s];
}

- (void) togglePageNumbers: (id)sender
{
  numbersPages = !numbersPages;
  [[NSUserDefaults standardUserDefaults] setBool:numbersPages forKey:@"WDPageNumbers"];
  pages.numbersPages = numbersPages;
}

/* --------------------------------------------------------------- outline */

- (void) newBlock: (id)s { [outliner newBlock]; }
- (void) moveUp: (id)s { [outliner moveBy:-1]; }
- (void) moveDown: (id)s { [outliner moveBy:1]; }
- (void) expandAll: (id)s { [outliner expandAll]; }
- (void) collapseAll: (id)s { [outliner collapseAll]; }
- (void) promote: (id)s { if (outliner) [outliner shiftBy:-1]; else [self level:-1]; }
- (void) demote: (id)s { if (outliner) [outliner shiftBy:1]; else [self level:1]; }

/* Markdown mode: an item of a list, or a heading with those under it */
- (void) level: (int)d
{
  NSRange sel = [[self textView] selectedRange], r = [self paragraphRange:NSMakeRange(sel.location, 0)];
  int l = WDHeadingLevel([self paragraphAt:sel.location]), deepest = l;
  if (WDIsList([self paragraphAt:sel.location])) { [self indent:d]; return; }
  if (!l) { NSBeep(); return; }
  while (NSMaxRange(r) < [storage length]) {
    NSRange q = [self paragraphRange:NSMakeRange(NSMaxRange(r), 0)];
    int k = WDHeadingLevel([self paragraphAt:q.location]);
    if (k && k <= l) break;
    deepest = MAX(deepest, k);
    r = NSUnionRange(r, q);
  }
  if (l + d < 1 || deepest + d > 6) { NSBeep(); return; }
  r.length -= r.length > 0;      /* (not the paragraph after it) */
  [self change:r name:d < 0 ? @"Promote" : @"Demote" with:^NSDictionary *(NSDictionary *p, NSString *t) {
    int k = WDHeadingLevel(p);
    return k ? WDPara([NSString stringWithFormat:@"h%d", k + d], 0) : nil;
  }];
}

/* ---------------------------------------------------- the text's columns */

- (void) showColumns: (BOOL)on
{
  NSRect f = [area bounds];
  [columns removeFromSuperview];
  columns = nil;
  if (on) {
    f.size.height -= WDColumnsHeight;
    columns = [[WDColumns alloc] initWithFrame:NSMakeRect(0, NSMaxY(f), NSWidth(f), WDColumnsHeight) text:plainView];
    [columns setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
    [area addSubview:columns];
  }
  [scroll setFrame:f];
  [area setNeedsDisplay:YES];
}
- (void) textColumns: (id)s
{
  [[NSUserDefaults standardUserDefaults] setBool:columns != nil forKey:@"WDNoColumns"];
  [self showColumns:columns == nil];
  [self updateStatus];
}
- (void) textHalf: (id)s
{
  [WDColumns setFull:![WDColumns full]];
  [columns setNeedsDisplay:YES];
}

- (BOOL) validateMenuItem: (NSMenuItem *)i
{
  SEL a = [i action];
  NSUInteger at = [[self textView] selectedRange].location;
  if (at > [storage length]) at = [storage length];
  if (mode == WDLayoutMode && a != @selector(layoutRuler:) && [NSStringFromSelector(a) hasPrefix:@"layout"]) return [self validateLayoutItem:i];
  if (a == @selector(layoutRuler:)) [i setTitle:ruler ? _(@"Hide Ruler") : _(@"Show Ruler")];
  if (a == @selector(textColumns:)) [i setTitle:columns ? _(@"Hide Ruler") : _(@"Show Ruler")];
  if (a == @selector(textHalf:)) [i setState:[WDColumns full] ? NSOffState : NSOnState];
  if (a == @selector(togglePageNumbers:)) [i setState:numbersPages ? NSOnState : NSOffState];
  else if (a == @selector(setParagraphStyle:))
    [i setState:[styleKeys()[[i tag]] isEqualToString:WDParaStyle([self paragraphAt:at])] ? NSOnState : NSOffState];
  else if (a == @selector(editTable:))
    return at < [storage length] && [storage attribute:WDTableKey atIndex:at effectiveRange:NULL] != nil;
  return [super validateMenuItem:i];
}

/* ----------------------------------------------------------------- files */

static NSError *problem(NSString *s)
{
  return [NSError errorWithDomain:@"WriteMDOL" code:1 userInfo:@{NSLocalizedDescriptionKey: s}];
}

- (BOOL) readFromFileWrapper: (NSFileWrapper *)w ofType: (NSString *)type error: (NSError **)err
{
  NSDictionary *marks = nil;
  if ([type isEqualToString:MD] || [type isEqualToString:TXT]) {
    if (![w isRegularFile]) { if (err) *err = problem(_(@"This is not a text file.")); return NO; }
    NSData *d = [w regularFileContents];
    const unsigned char *b = [d bytes];
    bom = [d length] >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF;
    if (bom) d = [d subdataWithRange:NSMakeRange(3, [d length] - 3)];
    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    if (!s) s = [[NSString alloc] initWithData:d encoding:NSShiftJISStringEncoding];
    if (!s) s = [[NSString alloc] initWithData:d encoding:NSJapaneseEUCStringEncoding];
    if (!s) { if (err) *err = problem(_(@"The characters of this file are not UTF-8, Shift JIS or EUC.")); return NO; }
    crlf = [s rangeOfString:@"\r\n"].location != NSNotFound;
    s = [[s stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"] stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    styler.directory = [[self fileName] stringByDeletingLastPathComponent];
    master = [WDText text:s];
  } else {
    NSAttributedString *a = [WDStyler readRTF:w];
    if ([w isDirectory]) {
      NSData *d = [[w fileWrappers][@"WriteMDOL.plist"] regularFileContents];
      if (d) marks = [NSPropertyListSerialization propertyListWithData:d options:NSPropertyListImmutable format:NULL error:NULL];
      if (![marks isKindOfClass:[NSDictionary class]]) marks = nil;
    }
    if (!a) { if (err) *err = problem(_(@"This file could not be read as RTF.")); return NO; }
    master = [a mutableCopy];
    /* what RTF does not keep, if the text is still the one it is about */
    if ([marks[@"text"] isEqual:[master string]]) [WDText setExtras:marks[@"extras"] of:master];
    NSArray *pg = marks[@"page"];
    if ([pg isKindOfClass:[NSArray class]] && [pg count] == 7) {
      NSPrintInfo *pi = [[self printInfo] copy];
      [pi setOrientation:[pg[6] intValue]];
      [pi setPaperSize:NSMakeSize([pg[0] doubleValue], [pg[1] doubleValue])];
      [pi setLeftMargin:[pg[2] doubleValue]];
      [pi setRightMargin:[pg[3] doubleValue]];
      [pi setTopMargin:[pg[4] doubleValue]];
      [pi setBottomMargin:[pg[5] doubleValue]];
      if ([pi paperSize].width > 100 && [pi paperSize].height > 100) [self setPrintInfo:pi];
    }
  }
  if (window) {
    [[self undoManager] removeAllActions];
    [self show:mode at:0];
  }
  return YES;
}

- (BOOL) readFromURL: (NSURL *)url ofType: (NSString *)type error: (NSError **)err
{
  styler.directory = [[url path] stringByDeletingLastPathComponent];
  NSFileWrapper *w = [[NSFileWrapper alloc] initWithPath:[url path]];
  if (!w) { if (err) *err = problem(_(@"The file could not be opened.")); return NO; }
  NSString *dir = styler.directory;
  if (![self fileName]) [self setFileName:[url path]];
  BOOL ok = [self readFromFileWrapper:w ofType:type error:err];
  styler.directory = dir;
  return ok;
}

- (NSFileWrapper *) fileWrapperOfType: (NSString *)type error: (NSError **)err
{
  [self commit];
  if ([type isEqualToString:MD] || [type isEqualToString:TXT]) {
    NSString *t = [[master string] stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""];
    if (crlf) t = [t stringByReplacingOccurrencesOfString:@"\n" withString:@"\r\n"];
    NSMutableData *d = [NSMutableData data];
    if (bom) [d appendBytes:"\xEF\xBB\xBF" length:3];
    [d appendData:[t dataUsingEncoding:NSUTF8StringEncoding]];
    return [[NSFileWrapper alloc] initRegularFileWithContents:d];
  }
  NSRange all = NSMakeRange(0, [master length]);
  if ([type isEqualToString:RTF])
    return [[NSFileWrapper alloc] initRegularFileWithContents:[master RTFFromRange:all documentAttributes:@{}]];
  NSFileWrapper *w = [master RTFDFileWrapperFromRange:all documentAttributes:@{}];
  NSPrintInfo *pi = [self printInfo];
  NSMutableDictionary *m = [NSMutableDictionary dictionary];
  /* the text as RTF gives it back is what the rest is checked with */
  NSAttributedString *back = [WDStyler readRTF:w];
  if ([back length] == [master length]) {
    m[@"text"] = [back string];
    m[@"extras"] = [WDText extrasOf:master];
  }
  m[@"page"] = @[@([pi paperSize].width), @([pi paperSize].height), @([pi leftMargin]), @([pi rightMargin]),
                 @([pi topMargin]), @([pi bottomMargin]), @((int)[pi orientation])];
  /* binary: GNUstep's XML spoils characters over U+FFFF */
  NSData *d = [NSPropertyListSerialization dataWithPropertyList:m format:NSPropertyListBinaryFormat_v1_0 options:0 error:err];
  if (!d) return nil;
  [w addRegularFileWithContents:d preferredFilename:@"WriteMDOL.plist"];
  return w;
}
- (BOOL) writeToURL: (NSURL *)url ofType: (NSString *)type error: (NSError **)err
{
  NSFileWrapper *w = [self fileWrapperOfType:type error:err];
  if (!w) return NO;
  if ([w writeToFile:[url path] atomically:YES updateFilenames:NO]) return YES;
  if (err) *err = problem([NSString stringWithFormat:_(@"Could not write %@."), [url path]]);
  return NO;
}

/* a new text with a layout: RTFD is offered first */
- (void) offerType
{
  if (!window || [self fileName]) return;
  [self commit];
  [self setFileType:[WDText hasLayout:master] ? RTFD : TXT];
}
- (void) saveDocumentWithDelegate: (id)d didSaveSelector: (SEL)sel contextInfo: (void *)ctx
{
  [self offerType];
  [super saveDocumentWithDelegate:d didSaveSelector:sel contextInfo:ctx];
}
- (void) saveDocumentAs: (id)s
{
  [self offerType];
  [super saveDocumentAs:s];
}

/* what a text file would lose is said before it is lost */
- (void) saveToURL: (NSURL *)url ofType: (NSString *)type forSaveOperation: (NSSaveOperationType)op
          delegate: (id)d didSaveSelector: (SEL)sel contextInfo: (void *)ctx
{
  [self commit];
  if (([type isEqualToString:MD] || [type isEqualToString:TXT]) && op != NSAutosaveOperation && [WDText hasLayout:master]) {
    int k = NSRunAlertPanel(_(@"Save as Text"),
      _(@"This text has a layout (fonts, rulers or pictures). A text file keeps only the characters; RTFD keeps the layout too."),
      _(@"Save as RTFD..."), _(@"Cancel"), _(@"Text Only"));
    if (k == NSAlertDefaultReturn) {
      NSString *was = [self fileType], *name = [self fileName];
      [self setFileType:RTFD];
      [self runModalSavePanelForSaveOperation:NSSaveAsOperation delegate:d didSaveSelector:sel contextInfo:ctx];
      if ([self fileName] == name || [[self fileName] isEqualToString:name]) [self setFileType:was];     /* it was cancelled */
      return;
    }
    if (k != NSAlertOtherReturn) {
      if (d && sel) {
        void (*f)(id, SEL, id, BOOL, void *) = (void *)[d methodForSelector:sel];
        if (f) f(d, sel, self, NO, ctx);
      }
      return;
    }
  }
  [super saveToURL:url ofType:type forSaveOperation:op delegate:d didSaveSelector:sel contextInfo:ctx];
  if ([self fileName]) styler.directory = [[self fileName] stringByDeletingLastPathComponent];
}

/* ------------------------------------------------------ printing and PDF */

- (void) setPrintInfo: (NSPrintInfo *)pi
{
  [super setPrintInfo:pi];
  if (pi) [pages setPrintInfo:[self printInfo]], [ruler setNeedsDisplay:YES];    /* nil: from NSDocument's -dealloc */
}
- (BOOL) shouldChangePrintInfo: (NSPrintInfo *)pi { return YES; }

- (NSString *) plainName
{
  NSString *n = [self fileName] ? [[self fileName] lastPathComponent] : [self displayName];
  return [self fileName] ? [n stringByDeletingPathExtension] : n;
}

/* what this mode shows */
- (NSAttributedString *) printed: (WDMode)m
{
  [self commit];
  if (m == WDLayoutMode) { [WDText fitPictures:master]; return master; }
  if (m == WDMarkdownMode) return window && mode == m ? storage : [self formatted];
  if (m == WDTextMode)
    return [[NSAttributedString alloc] initWithString:[WDText shown:master] attributes:@{NSFontAttributeName: [WDText textFont]}];
  /* the blocks */
  NSMutableAttributedString *s = [NSMutableAttributedString new];
  for (WDBlock *b in [[WDBlocks alloc] initWithText:[WDText shown:master]].all) {
    NSMutableParagraphStyle *p = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    int l = 0;
    for (WDBlock *q = b.parent; q; q = q.parent) l++;
    [p setHeadIndent:24 * l];
    [p setFirstLineHeadIndent:24 * l];
    [p setParagraphSpacing:4];
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:[b.title stringByAppendingString:@"\n"]
      attributes:@{NSFontAttributeName: [WDStyler bodyFont], NSParagraphStyleAttributeName: p}]];
  }
  return s;
}

- (void) printShowingPrintPanel: (BOOL)flag
{
  NSPrintOperation *op = [WDPageView operationFor:[self printed:mode] printInfo:[self printInfo] numbersPages:numbersPages
                                            title:[self plainName] pdf:nil];
  [op setShowsPrintPanel:flag];
  [op runOperation];
}

- (BOOL) writePDF: (NSString *)path { return [self writePDF:path mode:mode]; }
- (BOOL) writePDF: (NSString *)path mode: (WDMode)m
{
  /* beside the file, then in its place: a file that fails is not half written */
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *tmp = [[path stringByDeletingLastPathComponent] stringByAppendingPathComponent:
    [NSString stringWithFormat:@".%@.%d.pdf", [[path lastPathComponent] stringByDeletingPathExtension], [[NSProcessInfo processInfo] processIdentifier]]];
  BOOL ok = NO;
  if ([fm isWritableFileAtPath:[path stringByDeletingLastPathComponent]]) {
    NSPrintOperation *op = [WDPageView operationFor:[self printed:m] printInfo:[self printInfo] numbersPages:numbersPages
                                              title:[self plainName] pdf:tmp];
    ok = [op runOperation];
    NSFileHandle *h = [NSFileHandle fileHandleForReadingAtPath:tmp];
    NSData *d = [h readDataOfLength:5];
    ok = ok && [d length] == 5 && !memcmp([d bytes], "%PDF-", 5);
    ok = ok && rename([tmp fileSystemRepresentation], [path fileSystemRepresentation]) == 0;
    if (!ok) [fm removeItemAtPath:tmp error:NULL];
  }
  return ok;
}

- (void) exportPDF: (id)sender
{
  NSSavePanel *p = [NSSavePanel savePanel];
  [p setTitle:_(@"Export as PDF")];
  [p setAccessoryView:nil];
  [p setAllowedFileTypes:@[@"pdf"]];
  NSString *dir = [self fileName] ? [[self fileName] stringByDeletingLastPathComponent] : nil;
  if ([p runModalForDirectory:dir file:[[self plainName] stringByAppendingPathExtension:@"pdf"]] != NSOKButton) return;
  NSString *path = [p filename];
  if ([self writePDF:path])
    [status setStringValue:[NSString stringWithFormat:_(@"Written: %@"), path]];
  else
    NSRunAlertPanel(_(@"Export as PDF"), _(@"Could not write %@."), _(@"OK"), nil, nil, path);
}

@end
