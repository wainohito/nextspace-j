/*
  MLMailboxController.m
  Mail: the mailbox window. The buttons of NeXT's Mail at the top; below
  them the messages of the open mailbox (a blue dot for an unread one)
  and the selected message: a banner that says how far it can be
  trusted, its header, its text (HTML shown as text, nothing loaded from
  the network), its attachments.
*/

#import "MLMailboxController.h"
#include <sys/stat.h>
#import "MLAccount.h"
#import "MLMessage.h"
#import "MLHTML.h"
#import "MLHTMLView.h"
#import "MLDKIM.h"
#import "MLSafety.h"
#import "MLOutgoing.h"
#import "MLToolButton.h"
#import "MLComposeController.h"
#import <Pantomime/CWIMAPMessage.h>
#import <Pantomime/CWInternetAddress.h>
#import <Pantomime/CWFlags.h>
#import <Pantomime/CWConstants.h>

// --- the banner over the message ---------------------------------------------


// the visible screen in the units of window sizes (GNUstep gives pixels;
// windows are scaled by the scale factor, 1.5 on a HiDPI screen)
static NSRect visibleScreen(void)
{
  NSScreen *screen = [NSScreen mainScreen];
  NSRect r = [screen visibleFrame];
  CGFloat f = [screen userSpaceScaleFactor];
  if (f > 0 && f != 1) r = NSMakeRect(r.origin.x / f, r.origin.y / f, r.size.width / f, r.size.height / f);
  return r;
}

@interface MLBanner : NSView
{
  NSString *_text;
  MLSafetyLevel _level;
  BOOL _blank;
  MLCheck _checks[3];   // SPF, DKIM, DMARC
  BOOL _showChecks;
}
- (void) setChecks: (MLSafetyReport *)report;
@property (nonatomic, weak) id target;
@property (nonatomic) SEL action;
- (void) setText: (NSString *)text level: (MLSafetyLevel)level;
- (void) clear;
@end

@implementation MLBanner

- (void) setText: (NSString *)text level: (MLSafetyLevel)level
{
  _text = [text copy];
  _level = level;
  _blank = NO;
  [self setNeedsDisplay:YES];
}

- (void) setChecks: (MLSafetyReport *)r
{
  _showChecks = r != nil;
  _checks[0] = r.spf;
  _checks[1] = r.dkim;
  _checks[2] = r.dmarc;
  [self setNeedsDisplay:YES];
}

- (void) clear
{
  _blank = YES;
  _showChecks = NO;
  [self setNeedsDisplay:YES];
}

- (void) drawRect: (NSRect)r
{
  NSRect b = [self bounds];
  NSColor *bg, *fg = [NSColor blackColor];
  if (_blank) {
    [[NSColor colorWithCalibratedWhite:0.667 alpha:1.0] set];
    NSRectFill(b);
    return;
  }
  switch (_level) {
  case MLSafetyDanger:
    bg = [NSColor colorWithCalibratedRed:0.78 green:0.12 blue:0.12 alpha:1.0];
    fg = [NSColor whiteColor];
    break;
  case MLSafetyWarning:
    bg = [NSColor colorWithCalibratedRed:1.0 green:0.84 blue:0.30 alpha:1.0];
    break;
  case MLSafetyGood:
    bg = [NSColor colorWithCalibratedRed:0.72 green:0.88 blue:0.72 alpha:1.0];
    break;
  default:
    bg = [NSColor colorWithCalibratedWhite:0.85 alpha:1.0];
    break;
  }
  [bg set];
  NSRectFill(b);
  [[NSColor colorWithCalibratedWhite:0.333 alpha:1.0] set];
  NSRectFill(NSMakeRect(0, 0, NSWidth(b), 1));

  NSFont *font = _level >= MLSafetyWarning ? [NSFont boldSystemFontOfSize:12] : [NSFont systemFontOfSize:12];
  NSDictionary *a = @{NSFontAttributeName: font, NSForegroundColorAttributeName: fg};
  NSString *s = _text ?: @"";
  NSSize sz = [s sizeWithAttributes:a];
  CGFloat x = 8, h = NSHeight(b);
  // the mark drawn with lines (not a letter: fonts lack ⚠ and ✔)
  if (_level >= MLSafetyWarning || _level == MLSafetyGood) {
    CGFloat d = MIN(h - 8, 16), y0 = floor((h - d) / 2);
    NSBezierPath *p = [NSBezierPath bezierPath];
    if (_level == MLSafetyGood) {
      [p moveToPoint:NSMakePoint(x + d * 0.10, y0 + d * 0.50)];
      [p lineToPoint:NSMakePoint(x + d * 0.40, y0 + d * 0.15)];
      [p lineToPoint:NSMakePoint(x + d * 0.92, y0 + d * 0.88)];
      [p setLineWidth:2.2];
      [p setLineCapStyle:NSRoundLineCapStyle];
      [p setLineJoinStyle:NSRoundLineJoinStyle];
      [[NSColor colorWithCalibratedRed:0.05 green:0.40 blue:0.05 alpha:1] set];
      [p stroke];
    } else {
      [p moveToPoint:NSMakePoint(x, y0)];
      [p lineToPoint:NSMakePoint(x + d, y0)];
      [p lineToPoint:NSMakePoint(x + d / 2, y0 + d)];
      [p closePath];
      [(_level == MLSafetyDanger ? [NSColor whiteColor] : [NSColor blackColor]) set];
      [p fill];
      NSColor *ink = _level == MLSafetyDanger ? bg : [NSColor colorWithCalibratedRed:1.0 green:0.84 blue:0.30 alpha:1.0];
      [ink set];
      NSRectFill(NSMakeRect(x + d / 2 - 1, y0 + d * 0.38, 2, d * 0.36));
      NSRectFill(NSMakeRect(x + d / 2 - 1, y0 + d * 0.14, 2, 2));
    }
    x += d + 6;
  }
  // SPF, DKIM, DMARC at the right: green pass, yellow none, red fail
  CGFloat right = NSWidth(b) - 6;
  if (_showChecks) {
    NSArray *names = @[@"SPF", @"DKIM", @"DMARC"];
    NSDictionary *ba = @{NSFontAttributeName: [NSFont boldSystemFontOfSize:9]};
    for (int k = 2; k >= 0; k--) {
      NSString *t = names[k];
      NSSize ts = [t sizeWithAttributes:ba];
      CGFloat bw = ts.width + 10, bh = MIN(h - 6, ts.height + 4);
      NSRect r = NSMakeRect(right - bw, floor((h - bh) / 2), bw, bh);
      NSColor *fill, *ink = [NSColor blackColor];
      switch (_checks[k]) {
      case MLCheckPass: fill = [NSColor colorWithCalibratedRed:0.20 green:0.62 blue:0.25 alpha:1]; ink = [NSColor whiteColor]; break;
      case MLCheckFail: fill = [NSColor colorWithCalibratedRed:0.80 green:0.10 blue:0.10 alpha:1]; ink = [NSColor whiteColor]; break;
      case MLCheckNone: fill = [NSColor colorWithCalibratedRed:1.0 green:0.82 blue:0.20 alpha:1]; break;
      default: fill = [NSColor colorWithCalibratedWhite:0.75 alpha:1]; ink = [NSColor darkGrayColor]; break;
      }
      NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:r xRadius:3 yRadius:3];
      [fill set];
      [p fill];
      [[NSColor colorWithCalibratedWhite:0.2 alpha:1] set];
      [p setLineWidth:1];
      [p stroke];
      NSMutableDictionary *ta = [ba mutableCopy];
      [ta setObject:ink forKey:NSForegroundColorAttributeName];
      [t drawAtPoint:NSMakePoint(NSMinX(r) + 5, NSMinY(r) + (bh - ts.height) / 2) withAttributes:ta];
      right = NSMinX(r) - 4;
    }
  }
  [s drawInRect:NSMakeRect(x, floor((h - sz.height) / 2), right - x - 4, sz.height)
 withAttributes:a];
}

- (void) mouseDown: (NSEvent *)e
{
  if (!_blank && self.action) [NSApp sendAction:self.action to:self.target from:self];
}

@end

// --- the list: Delete deletes ------------------------------------------------

@interface MLMessageTable : NSTableView
@end

@implementation MLMessageTable
- (void) keyDown: (NSEvent *)e
{
  unichar c = [[e characters] length] ? [[e characters] characterAtIndex:0] : 0;
  if (c == NSDeleteCharacter || c == NSDeleteFunctionKey || c == NSBackspaceCharacter) {
    [NSApp sendAction:@selector(deleteMessage:) to:[self delegate] from:self];
    return;
  }
  [super keyDown:e];
}
@end

// --- the window --------------------------------------------------------------

@interface MLMailboxController () <MLHTMLViewDelegate>
{
  MLAccount *_account;
  MLIMAP *_imap;
  NSWindow *_window;
  NSTableView *_table;
  NSTextView *_text;
  MLBanner *_banner;
  NSButton *_htmlButton;
  NSPopUpButton *_attachmentsButton;
  NSTextField *_note;
  NSTextField *_status;
  NSTextField *_find;
  NSString *_bodyQuery;        // searched in the bodies by the server (Return)
  NSSet *_bodyHits;            // keys of the messages found, nil while searching
  BOOL _bodyByReturn;          // the search was asked with Return: select the first found
  NSDictionary *_buttons;        // MLIcon -> MLToolButton
  NSArray *_rows;                // CWIMAPMessage, newest first
  NSMutableDictionary *_parsed;  // "uid" -> MLMessage
  NSMutableDictionary *_reports; // "uid" -> MLSafetyReport
  NSMutableSet *_verifying;
  NSArray *_shownLinks;          // MLLink of the HTML shown
  CWIMAPMessage *_shown;
  BOOL _showText;               // the text of an HTML message, not its layout
  MLHTMLView *_htmlView;
  NSScrollView *_textScroll;
  NSButton *_imagesButton;
  BOOL _showFindings;
  NSTimer *_timer;
  NSPanel *_mailboxes;
  NSTableView *_mailboxTable;
  NSMutableArray *_sourcePanels;
  NSString *_selectAfterDelete;
}
@end

static NSString *keyOf(CWIMAPMessage *m)
{
  return [NSString stringWithFormat:@"%lu", (unsigned long)[m UID]];
}

static NSRect place(CGFloat x, CGFloat y, CGFloat w, CGFloat h)
{
  return NSMakeRect(x, y, w, h);
}

@implementation MLMailboxController

@synthesize window = _window, imap = _imap;

- (instancetype) initWithAccount: (MLAccount *)account
{
  self = [super init];
  if (self) {
    _parsed = [NSMutableDictionary dictionary];
    _reports = [NSMutableDictionary dictionary];
    _verifying = [NSMutableSet set];
    [self makeWindow];
    [self useAccount:account];
  }
  return self;
}

- (void) makeWindow
{
  // as large as fits on the screen, up to 860 x 640
  NSRect vis = visibleScreen();
  CGFloat W = MIN(860, NSWidth(vis) - 160), H = MIN(640, NSHeight(vis) - 60);
  _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMinX(vis) + 140, NSMaxY(vis) - H - 30, W, H)
                                        styleMask:NSTitledWindowMask | NSClosableWindowMask |
                                                  NSMiniaturizableWindowMask | NSResizableWindowMask
                                          backing:NSBackingStoreBuffered defer:NO];
  [_window setMinSize:NSMakeSize(640, 420)];
  [_window setReleasedWhenClosed:NO];
  [_window setDelegate:(id)self];
  NSView *cv = [_window contentView];

  // the buttons of NeXT's Mail
  struct { MLIcon icon; NSString *title; SEL action; CGFloat gap; } buttons[] = {
    {MLIconDelete, @"Delete", @selector(deleteMessage:), 0},
    {MLIconPrevious, @"Previous", @selector(previousMessage:), 10},
    {MLIconNext, @"Next", @selector(nextMessage:), 0},
    {MLIconCompose, @"Compose", @selector(compose:), 10},
    {MLIconReply, @"Reply", @selector(replyToMessage:), 0},
    {MLIconReplyAll, @"Reply All", @selector(replyToAll:), 0},
    {MLIconForward, @"Forward", @selector(forwardMessage:), 0},
    {MLIconMailboxes, @"Mailboxes", @selector(showMailboxes:), 10},
    {MLIconGetMail, @"Get Mail", @selector(getMail:), 0},
    {MLIconFind, @"Find", @selector(findMessages:), 0},
  };
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  CGFloat x = 6;
  for (unsigned i = 0; i < sizeof(buttons) / sizeof(buttons[0]); i++) {
    x += buttons[i].gap;
    MLToolButton *b = [[MLToolButton alloc] initWithFrame:place(x, H - 62, 64, 58)
                                                     icon:buttons[i].icon title:_(buttons[i].title)];
    [b setTarget:self];
    [b setAction:buttons[i].action];
    [b setAutoresizingMask:NSViewMinYMargin];
    [cv addSubview:b];
    [all setObject:b forKey:@(buttons[i].icon)];
    x += 64;
  }
  _buttons = all;

  // what Mail is doing, at the right of the buttons (no bar at the bottom:
  // the room is the message's)
  _status = [[NSTextField alloc] initWithFrame:place(x + 12, H - 50, W - x - 18, 34)];
  [_status setEditable:NO];
  [_status setSelectable:NO];
  [_status setBordered:NO];
  [_status setBezeled:NO];
  [_status setDrawsBackground:NO];
  [_status setFont:[NSFont systemFontOfSize:11]];
  [_status setTextColor:[NSColor darkGrayColor]];
  [[_status cell] setWraps:YES];
  [_status setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  [cv addSubview:_status];

  // (in the row over the message: see below)
  _find = [[NSTextField alloc] initWithFrame:place(0, 0, 208, 22)];
  [_find setAutoresizingMask:NSViewMinXMargin | NSViewMinYMargin];
  [_find setTarget:self];
  [_find setAction:@selector(filterChanged:)];
  [_find setDelegate:(id)self];
  [[_find cell] setPlaceholderString:_(@"Find (sender, subject; Return: text)")];

  // the list over the message
  NSSplitView *split = [[NSSplitView alloc] initWithFrame:place(0, 0, W, H - 66)];
  [split setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [split setVertical:NO];

  NSScrollView *ls = [[NSScrollView alloc] initWithFrame:place(0, 0, W, 210)];
  [ls setHasVerticalScroller:YES];
  [ls setBorderType:NSBezelBorder];
  _table = [[MLMessageTable alloc] initWithFrame:[[ls contentView] bounds]];
  struct { NSString *ident, *title; CGFloat width; } cols[] = {
    {@"dot", @"", 18}, {@"from", @"From", 190}, {@"subject", @"Subject", MAX(200, W - 18 - 190 - 125 - 60 - 40)},
    {@"date", @"Date", 125}, {@"size", @"Size", 60}
  };
  for (unsigned i = 0; i < sizeof(cols) / sizeof(cols[0]); i++) {
    NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:cols[i].ident];
    [[c headerCell] setStringValue:[cols[i].title length] ? _(cols[i].title) : @""];
    [c setWidth:cols[i].width];
    [c setEditable:NO];
    if (i == 0) {
      [c setMinWidth:18];
      [c setMaxWidth:18];
      [c setResizingMask:NSTableColumnNoResizing];
    }
    [_table addTableColumn:c];
  }
  [_table setAllowsMultipleSelection:YES];
  [_table setDataSource:self];
  [_table setDelegate:self];
  [_table setTarget:self];
  [_table setDoubleAction:@selector(openInWindow:)];
  [_table setAutosaveName:@"MessageList"];
  [_table setAutosaveTableColumns:YES];
  [ls setDocumentView:_table];
  [split addSubview:ls];

  // the message: banner, a row of controls, the text
  NSView *mv = [[NSView alloc] initWithFrame:place(0, 0, W, 330)];
  [mv setAutoresizesSubviews:YES];
  CGFloat mh = 330;
  _banner = [[MLBanner alloc] initWithFrame:place(0, mh - 26, W, 26)];
  [_banner setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  _banner.target = self;
  _banner.action = @selector(toggleFindings:);
  [_banner clear];
  [mv addSubview:_banner];

  _htmlButton = [[NSButton alloc] initWithFrame:place(4, mh - 52, 150, 22)];
  [_htmlButton setTitle:_(@"Show HTML Version")];
  [_htmlButton setTarget:self];
  [_htmlButton setAction:@selector(toggleHTML:)];
  [_htmlButton setAutoresizingMask:NSViewMinYMargin];
  [mv addSubview:_htmlButton];

  _attachmentsButton = [[NSPopUpButton alloc] initWithFrame:place(160, mh - 52, 220, 22) pullsDown:YES];
  [_attachmentsButton setAutoresizingMask:NSViewMinYMargin];
  [_attachmentsButton setTarget:self];
  [_attachmentsButton setAction:@selector(saveAttachment:)];
  [mv addSubview:_attachmentsButton];

  _imagesButton = [[NSButton alloc] initWithFrame:place(388, mh - 52, 150, 22)];
  [_imagesButton setTitle:_(@"Load Images")];
  [_imagesButton setTarget:self];
  [_imagesButton setAction:@selector(loadImages:)];
  [_imagesButton setAutoresizingMask:NSViewMinYMargin];
  [_imagesButton setHidden:YES];
  [mv addSubview:_imagesButton];

  _note = [[NSTextField alloc] initWithFrame:place(388, mh - 50, W - 392 - 216, 18)];
  [_note setEditable:NO];
  [_note setSelectable:NO];
  [_note setBordered:NO];
  [_note setBezeled:NO];
  [_note setDrawsBackground:NO];
  [_note setFont:[NSFont systemFontOfSize:11]];
  [_note setTextColor:[NSColor darkGrayColor]];
  [_note setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  [mv addSubview:_note];

  // finding messages (sender, subject), at the right of the row
  [_find setFrame:place(W - 212, mh - 52, 208, 22)];
  [mv addSubview:_find];

  NSScrollView *ts = [[NSScrollView alloc] initWithFrame:place(0, 0, W, mh - 56)];
  [ts setHasVerticalScroller:YES];
  [ts setBorderType:NSBezelBorder];
  [ts setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  NSSize cs = [ts contentSize];
  _text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, cs.width, cs.height)];
  [_text setEditable:NO];
  [_text setSelectable:YES];
  [_text setRichText:YES];
  [_text setVerticallyResizable:YES];
  [_text setHorizontallyResizable:NO];
  [_text setAutoresizingMask:NSViewWidthSizable];
  [[_text textContainer] setWidthTracksTextView:YES];
  [_text setTextContainerInset:NSMakeSize(8, 8)];
  [_text setDelegate:self];
  [ts setDocumentView:_text];
  _textScroll = ts;
  _htmlView = [[MLHTMLView alloc] initWithFrame:NSMakeRect(0, 0, cs.width, cs.height)];
  [_htmlView setAutoresizingMask:NSViewWidthSizable];
  _htmlView.delegate = self;
  [mv addSubview:ts];
  [split addSubview:mv];
  [cv addSubview:split];

  // the size it had (after the views: they follow it)
  [_window setFrameAutosaveName:@"MailboxWindow"];

  [self showNothing];
  [self updateButtons];
}

- (void) useAccount: (MLAccount *)account
{
  [_timer invalidate];
  [_imap close];
  _imap.delegate = nil;
  _account = account;
  _rows = @[];
  [_parsed removeAllObjects];
  [_reports removeAllObjects];
  _shown = nil;
  [_table reloadData];
  [self showNothing];
  [self updateTitle];
  if (account == nil || ![account isComplete]) {
    _imap = nil;
    [_status setStringValue:_(@"Set up your mail account in Preferences.")];
    return;
  }
  _imap = [[MLIMAP alloc] initWithAccount:account];
  _imap.delegate = self;
  [_imap connectAndOpen:nil];
  // new mail every five minutes
  _timer = [NSTimer scheduledTimerWithTimeInterval:300 target:self selector:@selector(timerFired:)
                                          userInfo:nil repeats:YES];
}

- (void) timerFired: (NSTimer *)t
{
  [_imap checkForNewMail];
}

- (void) showWindow
{
  [_window makeKeyAndOrderFront:nil];
}

- (void) updateTitle
{
  NSString *folder = _imap.folderName ? [MLIMAP displayNameOfFolder:_imap.folderName] : _(@"Mail");
  NSUInteger unread = 0;
  for (CWIMAPMessage *m in _imap.messages) {
    if (![[m flags] contain:PantomimeSeen]) unread++;
  }
  NSString *t = _account.address ? [NSString stringWithFormat:@"%@ — %@", folder, _account.address] : folder;
  if (unread > 0) t = [t stringByAppendingFormat:_(@" (%lu unread)"), (unsigned long)unread];
  [_window setTitle:t];
  [[_buttons objectForKey:@(MLIconGetMail)] setBadge:unread];
}

- (void) updateButtons
{
  NSInteger n = [[_table selectedRowIndexes] count];
  BOOL one = n == 1 && _shown != nil && [_parsed objectForKey:keyOf(_shown)] != nil;
  [[_buttons objectForKey:@(MLIconDelete)] setEnabled:n > 0];
  [[_buttons objectForKey:@(MLIconReply)] setEnabled:one];
  [[_buttons objectForKey:@(MLIconReplyAll)] setEnabled:one];
  [[_buttons objectForKey:@(MLIconForward)] setEnabled:one];
  [[_buttons objectForKey:@(MLIconNext)] setEnabled:[_rows count] > 0];
  [[_buttons objectForKey:@(MLIconPrevious)] setEnabled:[_rows count] > 0];
  [[_buttons objectForKey:@(MLIconMailboxes)] setEnabled:_imap != nil];
  [[_buttons objectForKey:@(MLIconGetMail)] setEnabled:_imap != nil];
}

- (BOOL) validateMenuItem: (NSMenuItem *)item
{
  SEL a = [item action];
  NSInteger n = [[_table selectedRowIndexes] count];
  BOOL one = n == 1 && _shown != nil && [_parsed objectForKey:keyOf(_shown)] != nil;
  if (a == @selector(deleteMessage:) || a == @selector(markAsUnread:)) return n > 0;
  if (a == @selector(replyToMessage:) || a == @selector(replyToAll:) || a == @selector(forwardMessage:) ||
      a == @selector(showRawSource:) || a == @selector(openInWindow:))
    return one;
  if (a == @selector(toggleHTML:)) {
    MLMessage *m = [self shownMessage];
    [item setTitle:!_showText ? _(@"Show Plain Text") : _(@"Show HTML Version")];
    return m.html != nil;
  }
  if (a == @selector(getMail:) || a == @selector(showMailboxes:)) return _imap != nil;
  return YES;
}

// --- the list --------------------------------------------------------------------

- (void) reloadRows
{
  NSMutableSet *selected = [NSMutableSet set];
  [[_table selectedRowIndexes] enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
    if (i < [_rows count]) [selected addObject:keyOf([_rows objectAtIndex:i])];
  }];
  NSString *find = [[_find stringValue] lowercaseString];
  NSMutableArray *rows = [NSMutableArray array];
  for (CWIMAPMessage *m in [_imap.messages reverseObjectEnumerator]) {
    if ([find length]) {
      NSString *s = [NSString stringWithFormat:@"%@ %@", [[m from] stringValue] ?: @"", [m subject] ?: @""];
      if ([[s lowercaseString] rangeOfString:find].location == NSNotFound &&
          ![_bodyHits containsObject:keyOf(m)]) continue;
    }
    [rows addObject:m];
  }
  _rows = rows;
  [_table reloadData];
  NSMutableIndexSet *again = [NSMutableIndexSet indexSet];
  for (NSUInteger i = 0; i < [_rows count]; i++) {
    if ([selected containsObject:keyOf([_rows objectAtIndex:i])]) [again addIndex:i];
  }
  if (_selectAfterDelete) {
    for (NSUInteger i = 0; i < [_rows count]; i++) {
      if ([keyOf([_rows objectAtIndex:i]) isEqualToString:_selectAfterDelete]) {
        [again removeAllIndexes];
        [again addIndex:i];
        _selectAfterDelete = nil;
        [_table scrollRowToVisible:i];
        break;
      }
    }
  }
  [_table selectRowIndexes:again byExtendingSelection:NO];
  if ([again count] == 0 && _shown != nil) {
    _shown = nil;
    [self showNothing];
  }
  [self updateTitle];
  [self updateButtons];
}

- (NSInteger) numberOfRowsInTableView: (NSTableView *)t
{
  if (t == _mailboxTable) return [_imap.folders count];
  return [_rows count];
}

static NSString *shortDate(NSDate *d)
{
  if (d == nil) return @"";
  static NSDateFormatter *today, *other;
  if (today == nil) {
    today = [NSDateFormatter new];
    [today setDateFormat:@"HH:mm"];
    other = [NSDateFormatter new];
    [other setDateFormat:@"yyyy/MM/dd HH:mm"];
  }
  NSCalendar *cal = [NSCalendar currentCalendar];
  NSDateComponents *a = [cal components:NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit fromDate:d];
  NSDateComponents *b = [cal components:NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit
                               fromDate:[NSDate date]];
  BOOL isToday = [a year] == [b year] && [a month] == [b month] && [a day] == [b day];
  return [(isToday ? today : other) stringFromDate:d];
}

static NSString *sizeString(NSUInteger n)
{
  if (n < 1024) return [NSString stringWithFormat:@"%lu B", (unsigned long)n];
  if (n < 1024 * 1024) return [NSString stringWithFormat:@"%lu KB", (unsigned long)((n + 1023) / 1024)];
  return [NSString stringWithFormat:@"%.1f MB", n / 1048576.0];
}

- (id) tableView: (NSTableView *)t objectValueForTableColumn: (NSTableColumn *)c row: (NSInteger)row
{
  if (t == _mailboxTable) {
    return [MLIMAP displayNameOfFolder:[_imap.folders objectAtIndex:row]];
  }
  if (row < 0 || row >= (NSInteger)[_rows count]) return @"";
  CWIMAPMessage *m = [_rows objectAtIndex:row];
  NSString *ident = [c identifier];
  BOOL unread = ![[m flags] contain:PantomimeSeen];
  if ([ident isEqualToString:@"dot"]) {
    if (!unread) return @"";
    return [[NSAttributedString alloc] initWithString:@"\u25CF" attributes:
              @{NSForegroundColorAttributeName: [NSColor colorWithCalibratedRed:0.15 green:0.35 blue:0.85 alpha:1.0],
                NSFontAttributeName: [NSFont systemFontOfSize:10]}];
  }
  NSString *s = @"";
  if ([ident isEqualToString:@"from"]) {
    CWInternetAddress *f = [m from];
    s = [[f personal] length] ? [f personal] : ([f address] ?: @"");
    if ([_imap.folderName isEqualToString:[_imap sentFolder]]) {
      CWInternetAddress *to = [[m recipients] firstObject];
      if (to) s = [NSString stringWithFormat:_(@"To: %@"), [[to personal] length] ? [to personal] : [to address]];
    }
  } else if ([ident isEqualToString:@"subject"]) {
    s = [m subject] ?: @"";
  } else if ([ident isEqualToString:@"date"]) {
    s = shortDate([m receivedDate]);
  } else if ([ident isEqualToString:@"size"]) {
    s = sizeString([m size]);
  }
  if (unread) {
    return [[NSAttributedString alloc] initWithString:s attributes:
              @{NSFontAttributeName: [NSFont boldSystemFontOfSize:[NSFont systemFontSize]]}];
  }
  return s;
}

- (void) tableViewSelectionDidChange: (NSNotification *)n
{
  if ([n object] == _mailboxTable) {
    NSInteger row = [_mailboxTable selectedRow];
    if (row >= 0 && row < (NSInteger)[_imap.folders count]) {
      NSString *f = [_imap.folders objectAtIndex:row];
      if (![f isEqualToString:_imap.folderName]) {
        [_parsed removeAllObjects];
        [_reports removeAllObjects];
        _shown = nil;
        [_find setStringValue:@""];
        [self showNothing];
        [_imap openFolder:f];
      }
    }
    return;
  }
  NSIndexSet *sel = [_table selectedRowIndexes];
  if ([sel count] == 1) {
    CWIMAPMessage *m = [_rows objectAtIndex:[sel firstIndex]];
    if (m != _shown) {
      _shown = m;
      _showText = NO;
      _showFindings = NO;
      if ([_parsed objectForKey:keyOf(m)]) {
        [self showMessage];
      } else {
        [self showNothing];
        [_note setStringValue:_(@"Reading the message...")];
        [_imap fetchRaw:m];
      }
    }
  } else {
    _shown = nil;
    [self showNothing];
    if ([sel count] > 1) {
      [_note setStringValue:[NSString stringWithFormat:_(@"%lu messages selected"), (unsigned long)[sel count]]];
    }
  }
  [self updateButtons];
}

- (void) controlTextDidChange: (NSNotification *)n
{
  if ([n object] != _find) return;
  // (the text searched for changed: what the server found is not for it)
  if (_bodyQuery && ![[_find stringValue] isEqualToString:_bodyQuery]) {
    _bodyQuery = nil;
    _bodyHits = nil;
    [_status setStringValue:@""];
  }
  [self reloadRows];
  // the bodies too, once the typing stops (Japanese: when the input is
  // committed; Return was needed twice, for the input method and the find)
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(searchBodiesWhenIdle) object:nil];
  [self performSelector:@selector(searchBodiesWhenIdle) withObject:nil afterDelay:0.6];
}

- (void) searchBodiesWhenIdle
{
  NSText *editor = [_window fieldEditor:NO forObject:_find];
  if ([editor respondsToSelector:@selector(hasMarkedText)] && [(id)editor hasMarkedText]) {
    // (still converting: not what will be searched for)
    [self performSelector:@selector(searchBodiesWhenIdle) withObject:nil afterDelay:0.6];
    return;
  }
  NSString *text = [[_find stringValue] stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([text length] < 2) return;                                // (one letter: most of the messages)
  if (_bodyQuery && [[_find stringValue] isEqualToString:_bodyQuery]) return;   // (asked already)
  [self searchBodies:text byReturn:NO];
}

- (void) searchBodies: (NSString *)text byReturn: (BOOL)byReturn
{
  _bodyHits = nil;
  _bodyQuery = [_find stringValue];
  _bodyByReturn = byReturn;
  [_status setStringValue:_(@"Searching the text of the messages...")];
  [_imap searchBodiesFor:text];
}

// Return in the find field: the senders and subjects at once, the bodies
// by the server (-imap:found:inBodiesFor:), and the first one selected
- (void) filterChanged: (id)sender
{
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(searchBodiesWhenIdle) object:nil];
  NSString *text = [[_find stringValue] stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (_bodyQuery && [[_find stringValue] isEqualToString:_bodyQuery]) {
    // (searched already, when the typing stopped)
    _bodyByReturn = YES;
    [self selectFirstFound];
    return;
  }
  _bodyHits = nil;
  _bodyQuery = nil;
  [self reloadRows];
  if ([text length] > 0) [self searchBodies:text byReturn:YES];
  [self selectFirstFound];
}

- (void) selectFirstFound
{
  if ([_rows count] > 0 && [[_table selectedRowIndexes] count] == 0) {
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    [_window makeFirstResponder:_table];
  }
}

- (void) imap: (MLIMAP *)imap found: (NSArray *)messages inBodiesFor: (NSString *)text
{
  NSString *q = [_bodyQuery stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (_bodyQuery == nil || ![q isEqualToString:text]) return;
  if (messages == nil) {
    _bodyQuery = nil;
    [_status setStringValue:_(@"The text of the messages could not be searched (not connected?).")];
    return;
  }
  NSMutableSet *keys = [NSMutableSet set];
  for (CWIMAPMessage *m in messages) [keys addObject:keyOf(m)];
  _bodyHits = keys;
  [self reloadRows];
  [_status setStringValue:[NSString stringWithFormat:_(@"In the text: %lu messages with \"%@\"."),
                           (unsigned long)[keys count], text]];
  if (_bodyByReturn) [self selectFirstFound];
}

// --- the message -----------------------------------------------------------------

- (MLMessage *) shownMessage
{
  return _shown ? [_parsed objectForKey:keyOf(_shown)] : nil;
}

// the row over the message: the buttons shown, from the left; the note
// after them, up to the find field
- (void) layoutControls
{
  CGFloat x = 4;
  for (NSControl *c in @[_htmlButton, _attachmentsButton, _imagesButton]) {
    if ([c isHidden]) continue;
    NSRect f = [c frame];
    if (c != _attachmentsButton) {
      [c sizeToFit];
      f.size.width = MAX(120, NSWidth([c frame]) + 20);
    }
    f.origin.x = x;
    [c setFrame:f];
    x = NSMaxX(f) + 6;
  }
  NSRect nf = [_note frame];
  nf.origin.x = x + 2;
  nf.size.width = MAX(0, NSMinX([_find frame]) - 8 - nf.origin.x);
  [_note setFrame:nf];
  [[_note superview] setNeedsDisplay:YES];
}

- (void) showNothing
{
  [[_text textStorage] setAttributedString:[[NSAttributedString alloc] initWithString:@""]];
  [_banner clear];
  [_htmlButton setHidden:YES];
  [_attachmentsButton setHidden:YES];
  [_imagesButton setHidden:YES];
  [_note setStringValue:@""];
  if ([_textScroll documentView] != _text) [_textScroll setDocumentView:_text];
  [self layoutControls];
  _shownLinks = nil;
}

- (void) imap: (MLIMAP *)imap fetched: (CWIMAPMessage *)message raw: (NSData *)raw
{
  NSString *key = keyOf(message);
  MLMessage *mm = [MLMessage messageWithData:raw];
  if (mm == nil) return;
  [_parsed setObject:mm forKey:key];
  [_table reloadData];   // read now
  [self updateTitle];
  if (message == _shown) [self showMessage];
  if ([_reports objectForKey:key] == nil && ![_verifying containsObject:key]) {
    [_verifying addObject:key];
    // DKIM looks keys up in the DNS: not on the main thread
    // with when the server received it (the time of the signature is
    // checked by the server's clock: this computer's may be wrong)
    [self performSelectorInBackground:@selector(verifyInBackground:)
                           withObject:@[key, raw, [message internalDate] ?: [NSNull null]]];
  }
  [self updateButtons];
}

- (void) verifyInBackground: (NSArray *)args
{
  @autoreleasepool {
    id arrived = [args objectAtIndex:2];
    NSArray *results = [MLDKIM verifyMessage:[args objectAtIndex:1]
                                     arrived:[arrived isKindOfClass:[NSDate class]] ? arrived : nil];
    [self performSelectorOnMainThread:@selector(verified:)
                           withObject:@[[args objectAtIndex:0], results ?: @[]]
                        waitUntilDone:NO];
  }
}

- (void) verified: (NSArray *)args
{
  NSString *key = [args objectAtIndex:0];
  [_verifying removeObject:key];
  MLMessage *mm = [_parsed objectForKey:key];
  if (mm == nil) return;
  NSMutableArray *links = [NSMutableArray array];
  if (mm.html) {
    NSUInteger images = 0;
    [MLHTML textOfHTML:mm.html font:[NSFont userFontOfSize:0] links:links remoteImages:&images];
    // and the links as drawn: the two readings of the HTML differ (what one
    // hides the other may show: style="display:none;display:block")
    for (MLLink *l in [MLHTMLView linksOfHTML:mm.html]) {
      BOOL known = NO;
      for (MLLink *k in links)
        if ([k.href isEqualToString:l.href] && [k.text isEqualToString:l.text]) known = YES;
      if (!known) [links addObject:l];
    }
  }
  MLSafetyReport *r = [MLSafety reportOn:mm dkim:[args objectAtIndex:1] links:links
                                  receiver:_account.imapHost];
  [_reports setObject:r forKey:key];
  if (_shown && [keyOf(_shown) isEqualToString:key]) {
    _showFindings = r.level >= MLSafetyWarning;
    [self showMessage];
  }
}

static void appendText(NSMutableAttributedString *s, NSString *t, NSDictionary *a)
{
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:t ?: @"" attributes:a]];
}

static NSString *addressLine(NSString *name, NSString *address)
{
  if ([name length] == 0) return address ?: @"";
  return [NSString stringWithFormat:@"%@ <%@>", name, address ?: @""];
}

- (void) showMessage
{
  MLMessage *mm = [self shownMessage];
  if (mm == nil) {
    [self showNothing];
    return;
  }
  MLSafetyReport *report = [_reports objectForKey:keyOf(_shown)];
  NSFont *font = [NSFont userFontOfSize:0];
  NSFont *bold = [[NSFontManager sharedFontManager] convertFont:font toHaveTrait:NSBoldFontMask];
  NSFont *small = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
  NSDictionary *plain = @{NSFontAttributeName: font};
  NSDictionary *label = @{NSFontAttributeName: bold, NSForegroundColorAttributeName: [NSColor darkGrayColor]};
  NSMutableAttributedString *s = [NSMutableAttributedString new];

  // the banner and, when asked or when it matters, what was found
  if (report == nil) {
    [_banner setText:_(@"Checking the signature...") level:MLSafetyInfo];
  } else {
    NSString *t = report.summary;
    if ([report.findings count]) {
      t = [t stringByAppendingString:_showFindings ? _(@"  (click to hide the details)")
                                                   : _(@"  (click for the details)")];
    }
    [_banner setText:t level:report.level];
    [_banner setChecks:report];
    if (_showFindings && [report.findings count]) {
      for (MLFinding *f in report.findings) {
        NSColor *c = f.level == MLSafetyDanger ? [NSColor colorWithCalibratedRed:0.75 green:0.05 blue:0.05 alpha:1]
                   : f.level == MLSafetyWarning ? [NSColor colorWithCalibratedRed:0.60 green:0.40 blue:0.0 alpha:1]
                   : f.level == MLSafetyGood ? [NSColor colorWithCalibratedRed:0.10 green:0.45 blue:0.10 alpha:1]
                   : [NSColor darkGrayColor];
        // marks of the Japanese fonts (JIS X 0208): ▲ ◎ ・
        NSString *mark = f.level >= MLSafetyWarning ? @"\u25B2 " : f.level == MLSafetyGood ? @"\u25CE " : @"\u30FB ";
        appendText(s, [mark stringByAppendingFormat:@"%@\n", f.text],
                   @{NSFontAttributeName: f.level >= MLSafetyWarning ? bold : font,
                     NSForegroundColorAttributeName: c});
      }
      appendText(s, @"\n", plain);
    }
  }

  // the header
  appendText(s, _(@"From: "), label);
  appendText(s, addressLine(mm.fromName, mm.fromAddress), plain);
  if (report.signedBy) {
    appendText(s, [NSString stringWithFormat:_(@"  (signed by %@)"), report.signedBy],
               @{NSFontAttributeName: small,
                 NSForegroundColorAttributeName: [NSColor colorWithCalibratedRed:0.10 green:0.45 blue:0.10 alpha:1]});
  }
  appendText(s, @"\n", plain);
  if ([mm.to length]) {
    appendText(s, _(@"To: "), label);
    appendText(s, [mm.to stringByAppendingString:@"\n"], plain);
  }
  if ([mm.cc length]) {
    appendText(s, _(@"Cc: "), label);
    appendText(s, [mm.cc stringByAppendingString:@"\n"], plain);
  }
  if ([mm.replyToAddresses count]) {
    appendText(s, _(@"Reply-To: "), label);
    appendText(s, [[mm.replyToAddresses componentsJoinedByString:@", "] stringByAppendingString:@"\n"], plain);
  }
  if (mm.date) {
    static NSDateFormatter *df;
    if (df == nil) {
      df = [NSDateFormatter new];
      [df setDateFormat:@"yyyy/MM/dd (EEE) HH:mm"];
    }
    appendText(s, _(@"Date: "), label);
    appendText(s, [[df stringFromDate:mm.date] stringByAppendingString:@"\n"], plain);
  }
  appendText(s, _(@"Subject: "), label);
  appendText(s, [mm.subject ?: @"" stringByAppendingString:@"\n"], @{NSFontAttributeName: bold});
  appendText(s, @"\n", plain);
  // the header without the letters that show nothing or turn the text
  // around (as the HTML view does it)
  [MLMessage makeVisible:s];

  // the text: the HTML with its layout, or the text
  NSUInteger images = 0;
  NSMutableArray *links = [NSMutableArray array];
  BOOL rendered = mm.html != nil && !_showText;
  BOOL html = mm.html != nil && (rendered || mm.plainText == nil);
  if (rendered) {
    // the links (for what Mail checks) as in the text version
    [MLHTML textOfHTML:mm.html font:font links:links remoteImages:&images];
    NSMutableDictionary *inlineImages = [NSMutableDictionary dictionary];
    for (MLAttachment *a in mm.attachments)
      if (a.contentID && a.data && [a.contentType hasPrefix:@"image/"]) inlineImages[a.contentID] = a.data;
    _htmlView.inlineImages = inlineImages;
    [MLHTML useFallbackFonts:s];
    if ([_textScroll documentView] != _htmlView) [_textScroll setDocumentView:_htmlView];
    [_htmlView setFrameSize:[_textScroll contentSize]];
    [_htmlView setHeader:s html:mm.html];
    [_htmlView scrollPoint:NSZeroPoint];
    images = _htmlView.remoteImageCount;
  } else {
    if (html) {
      [s appendAttributedString:[MLHTML textOfHTML:mm.html font:font links:links remoteImages:&images]];
    } else {
      NSUInteger start = [s length];
      NSString *body = mm.plainText ?: @"";
      appendText(s, body, plain);
      // links in the text: clickable, with where they go
      for (NSString *u in [MLSafety URLsInText:body]) {
        NSRange r = [[s string] rangeOfString:u options:0 range:NSMakeRange(start, [s length] - start)];
        if (r.location == NSNotFound) continue;
        NSString *href = [u hasPrefix:@"www."] ? [@"http://" stringByAppendingString:u] : u;
        [s addAttribute:NSLinkAttributeName value:href range:r];
        MLLink *l = [MLLink new];
        l.text = u;
        l.href = href;
        [links addObject:l];
      }
    }
    [MLHTML useFallbackFonts:s];
    if ([_textScroll documentView] != _text) [_textScroll setDocumentView:_text];
    [[_text textStorage] setAttributedString:s];
    [_text scrollRangeToVisible:NSMakeRange(0, 0)];
  }
  _shownLinks = links;

  // the controls over the text
  [_htmlButton setHidden:mm.html == nil];
  [_htmlButton setTitle:rendered ? _(@"Show Plain Text") : _(@"Show HTML Version")];
  [_attachmentsButton removeAllItems];
  if ([mm.attachments count]) {
    [_attachmentsButton addItemWithTitle:[NSString stringWithFormat:_(@"Attachments (%lu)"),
                                          (unsigned long)[mm.attachments count]]];
    NSInteger tag = 0;
    for (MLAttachment *a in mm.attachments) {
      NSString *t = [NSString stringWithFormat:_(@"Save %@ (%@)..."),
                     a.filename ? [MLMessage visibleText:a.filename] : _(@"(no name)"),
                     sizeString([a.data length])];
      [_attachmentsButton addItemWithTitle:t];
      [[_attachmentsButton lastItem] setTag:tag++];
    }
    [_attachmentsButton setHidden:NO];
  } else {
    [_attachmentsButton setHidden:YES];
  }
  NSMutableArray *notes = [NSMutableArray array];
  BOOL askImages = rendered && images > 0 && !_htmlView.remoteImagesLoaded;
  [_imagesButton setTitle:[NSString stringWithFormat:_(@"Load Images (%lu)"), (unsigned long)images]];
  if (images > 0 && !rendered && html) {
    [notes addObject:[NSString stringWithFormat:_(@"%lu images on the network were not loaded."),
                      (unsigned long)images]];
  }
  if (html && !rendered) [notes addObject:_(@"HTML shown as text.")];
  [_imagesButton setHidden:!askImages];
  [_note setStringValue:[notes componentsJoinedByString:@" "]];
  [self layoutControls];
}

- (void) toggleFindings: (id)sender
{
  _showFindings = !_showFindings;
  [self showMessage];
}

- (void) toggleHTML: (id)sender
{
  _showText = !_showText;
  [self showMessage];
}

- (void) saveAttachment: (id)sender
{
  MLMessage *mm = [self shownMessage];
  NSInteger tag = [[_attachmentsButton selectedItem] tag];
  if (mm == nil || [_attachmentsButton indexOfSelectedItem] <= 0 || tag < 0 ||
      tag >= (NSInteger)[mm.attachments count])
    return;
  MLAttachment *a = [mm.attachments objectAtIndex:tag];
  NSString *name = [[a.filename ?: @"attachment" lastPathComponent]
                     stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
  // no control letters, no letters that turn the text around (a name like
  // "invoice<RLO>fdp.exe"), and not hidden (a leading ".")
  name = [[[MLMessage visibleText:name] componentsSeparatedByCharactersInSet:
             [NSCharacterSet controlCharacterSet]] componentsJoinedByString:@"_"];
  while ([name hasPrefix:@"."]) name = [name substringFromIndex:1];
  if ([name length] == 0) name = @"attachment";
  NSSavePanel *p = [NSSavePanel savePanel];
  [p setTitle:_(@"Save Attachment")];
  if ([p runModalForDirectory:[NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"]
                         file:name] == NSOKButton) {
    if (![a.data writeToFile:[p filename] atomically:YES]) {
      NSRunAlertPanel(_(@"Save Attachment"), _(@"Could not write %@."), _(@"OK"), nil, nil, [p filename]);
    } else {
      // never runnable: a program sent by mail is not started by a double
      // click; readable by others only if the user's umask says so (0644
      // made it readable by everyone)
      mode_t mask = umask(0);
      umask(mask);
      [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @(0666 & ~mask)}
                                       ofItemAtPath:[p filename] error:NULL];
    }
  }
}

- (void) htmlView: (MLHTMLView *)view clickedLink: (NSString *)href
{
  [self textView:nil clickedOnLink:href atIndex:0];
}

// the images on the network of the message shown (only when asked: they
// tell the sender that the message was read, and where from)
- (void) loadImages: (id)sender
{
  [_htmlView loadRemoteImages];
  [_imagesButton setHidden:YES];
  [_note setStringValue:_(@"Images from the network are shown.")];
  [self layoutControls];
}

// a click on a link: where it really goes, and only on a yes
- (BOOL) textView: (NSTextView *)tv clickedOnLink: (id)link atIndex: (NSUInteger)index
{
  NSString *url = [link isKindOfClass:[NSURL class]] ? [link absoluteString] : [link description];
  NSString *lower = [url lowercaseString];
  if ([lower hasPrefix:@"mailto:"]) {
    NSString *to = [[url substringFromIndex:7] componentsSeparatedByString:@"?"][0];
    MLOutgoing *o = [MLOutgoing new];
    o.to = [to stringByRemovingPercentEncoding] ?: to;
    [MLComposeController composeOutgoing:o account:_account imap:_imap];
    return YES;
  }
  if (!([lower hasPrefix:@"http://"] || [lower hasPrefix:@"https://"])) {
    NSRunAlertPanel(_(@"Link"), _(@"Mail does not open this kind of link:\n%@"), _(@"OK"), nil, nil, url);
    return YES;
  }
  NSString *host = [MLHTML hostOfURL:url];
  if (host == nil) {
    // (a browser would find a host Mail does not see: not checked)
    NSRunAlertPanel(_(@"Link"), _(@"Mail does not open this kind of link:\n%@"), _(@"OK"), nil, nil, url);
    return YES;
  }
  // international letters: the xn-- form too (letters that look alike)
  NSRange xn = [[url lowercaseString] rangeOfString:@"xn--"];
  if (xn.location != NSNotFound) {
    NSURL *parsed = [NSURL URLWithString:url];
    NSString *ascii = [[parsed host] lowercaseString];
    if ([ascii length] && ![ascii isEqualToString:host]) host = [NSString stringWithFormat:@"%@ (%@)", host, ascii];
  }
  MLSafetyReport *r = _shown ? [_reports objectForKey:keyOf(_shown)] : nil;
  NSString *warn = r.level >= MLSafetyDanger ? _(@"\n\nThis message looks like a fraud: do not enter a password or a card number on the page.")
                 : r.level >= MLSafetyWarning ? _(@"\n\nBe careful: this message has signs of a fraud.") : @"";
  NSString *shownUrl = [url length] > 200 ? [[url substringToIndex:200] stringByAppendingString:@"…"] : url;
  NSInteger answer = NSRunAlertPanel(_(@"Open Link"), _(@"The link goes to: %@\n\n%@%@"),
                                     _(@"Cancel"), _(@"Open"), nil, host, shownUrl, warn);
  if (answer == NSAlertAlternateReturn) {
    NSURL *u = [NSURL URLWithString:url];
    if (u == nil || ![[NSWorkspace sharedWorkspace] openURL:u]) {
      @try {
        [NSTask launchedTaskWithLaunchPath:@"/usr/bin/xdg-open" arguments:@[url]];
      } @catch (NSException *e) {
        NSRunAlertPanel(_(@"Open Link"), _(@"Could not open the link."), _(@"OK"), nil, nil);
      }
    }
  }
  return YES;
}

- (void) showRawSource: (id)sender
{
  MLMessage *mm = [self shownMessage];
  if (mm == nil) return;
  NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(120, 120, 700, 520)
                                          styleMask:NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask
                                            backing:NSBackingStoreBuffered defer:NO];
  [p setTitle:[NSString stringWithFormat:_(@"Source of %@"), mm.subject ?: @""]];
  [p setReleasedWhenClosed:NO];
  NSScrollView *sv = [[NSScrollView alloc] initWithFrame:[[p contentView] bounds]];
  [sv setHasVerticalScroller:YES];
  [sv setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  NSTextView *tv = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, [sv contentSize].width, [sv contentSize].height)];
  [tv setEditable:NO];
  [tv setAutoresizingMask:NSViewWidthSizable];
  [tv setFont:[NSFont userFixedPitchFontOfSize:0]];
  NSString *src = [[NSString alloc] initWithData:mm.raw encoding:NSUTF8StringEncoding]
               ?: [[NSString alloc] initWithData:mm.raw encoding:NSISOLatin1StringEncoding];
  [tv setString:src ?: @""];
  [sv setDocumentView:tv];
  [p setContentView:sv];
  [p makeKeyAndOrderFront:nil];
  // kept until closed
  if (_sourcePanels == nil) _sourcePanels = [NSMutableArray array];
  [_sourcePanels addObject:p];
  [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sourceClosed:)
                                               name:NSWindowWillCloseNotification object:p];
}

- (void) sourceClosed: (NSNotification *)n
{
  [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowWillCloseNotification object:[n object]];
  [_sourcePanels performSelector:@selector(removeObject:) withObject:[n object] afterDelay:0];
}

- (void) openInWindow: (id)sender
{
  // a double click: the source (the message itself is shown below)
  if ([self shownMessage]) [self showRawSource:sender];
}

// --- the buttons -----------------------------------------------------------------

- (void) deleteMessage: (id)sender
{
  NSIndexSet *sel = [_table selectedRowIndexes];
  if ([sel count] == 0 || _imap == nil) return;
  NSMutableArray *ms = [NSMutableArray array];
  [sel enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
    [ms addObject:[_rows objectAtIndex:i]];
  }];
  NSString *trash = [_imap trashFolder];
  if (trash == nil || [trash isEqualToString:_imap.folderName]) {
    if (NSRunAlertPanel(_(@"Delete"), _(@"Delete %lu messages for good? They cannot be brought back."),
                        _(@"Cancel"), _(@"Delete"), nil, (unsigned long)[ms count]) != NSAlertAlternateReturn)
      return;
  }
  // the one after the deleted ones (or before them, at the end), selected
  // when the list comes back without them
  _selectAfterDelete = nil;
  for (NSUInteger i = [sel lastIndex] + 1; i < [_rows count] && _selectAfterDelete == nil; i++) {
    if (![sel containsIndex:i]) _selectAfterDelete = keyOf([_rows objectAtIndex:i]);
  }
  for (NSInteger i = (NSInteger)[sel firstIndex] - 1; i >= 0 && _selectAfterDelete == nil; i--) {
    _selectAfterDelete = keyOf([_rows objectAtIndex:i]);
  }
  _shown = nil;
  [_table deselectAll:nil];
  [self showNothing];
  [_imap deleteMessages:ms];
}

- (void) moveBy: (NSInteger)d
{
  if ([_rows count] == 0) return;
  NSInteger row = [_table selectedRow];
  row = row < 0 ? 0 : MAX(0, MIN((NSInteger)[_rows count] - 1, row + d));
  [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
  [_table scrollRowToVisible:row];
  [_window makeFirstResponder:_table];
}

// the list is newest first: "next" goes down (older), as in NeXT's Mail
- (void) nextMessage: (id)sender { [self moveBy:1]; }
- (void) previousMessage: (id)sender { [self moveBy:-1]; }

- (void) markAsUnread: (id)sender
{
  NSMutableArray *ms = [NSMutableArray array];
  [[_table selectedRowIndexes] enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
    [ms addObject:[_rows objectAtIndex:i]];
  }];
  [_imap setRead:NO messages:ms];
}

static NSString *messageID(MLMessage *m)
{
  return [[[m headerValues:@"Message-ID"] firstObject]
           stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *bodyText(MLMessage *m)
{
  if (m.plainText) return m.plainText;
  if (m.html) {
    NSUInteger images;
    return [[MLHTML textOfHTML:m.html font:[NSFont userFontOfSize:0] links:nil remoteImages:&images] string];
  }
  return @"";
}

static NSString *withPrefix(NSString *subject, NSString *prefix)
{
  NSString *s = subject ?: @"";
  NSString *lower = [s lowercaseString];
  NSString *p = [[prefix lowercaseString] stringByAppendingString:@":"];
  if ([lower hasPrefix:p]) return s;
  if ([prefix isEqualToString:@"Fwd"] && [lower hasPrefix:@"fw:"]) return s;
  return [NSString stringWithFormat:@"%@: %@", prefix, s];
}

- (void) replyAll: (BOOL)all
{
  MLMessage *m = [self shownMessage];
  if (m == nil) return;
  MLOutgoing *o = [MLOutgoing new];
  NSString *to = [m.replyToAddresses count] ? [m.replyToAddresses componentsJoinedByString:@", "]
                                            : addressLine(m.fromName, m.fromAddress);
  o.to = to;
  if (all) {
    // everyone else, not me twice
    NSMutableArray *cc = [NSMutableArray array];
    NSString *me = [_account.address lowercaseString];
    NSArray *already = [MLOutgoing addressesIn:to bad:NULL] ?: @[];
    for (NSString *list in @[m.to ?: @"", m.cc ?: @""]) {
      for (NSString *item in [MLOutgoing itemsIn:list]) {
        NSString *t = [item stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSArray *a = [MLOutgoing addressesIn:t bad:NULL];
        NSString *addr = [[a firstObject] lowercaseString];
        if (addr == nil || [addr isEqualToString:me]) continue;
        BOOL dup = NO;
        for (NSString *x in already) if ([[x lowercaseString] isEqualToString:addr]) dup = YES;
        if (!dup && ![cc containsObject:t]) [cc addObject:t];
      }
    }
    o.cc = [cc componentsJoinedByString:@", "];
  }
  o.subject = withPrefix(m.subject, @"Re");
  NSString *mid = messageID(m);
  if ([mid length]) {
    o.inReplyTo = mid;
    NSString *refs = [[[m headerValues:@"References"] firstObject]
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    o.references = [refs length] ? [NSString stringWithFormat:@"%@ %@", refs, mid] : mid;
  }
  static NSDateFormatter *df;
  if (df == nil) {
    df = [NSDateFormatter new];
    [df setDateFormat:@"yyyy/MM/dd HH:mm"];
  }
  NSString *who = [m.fromName length] ? m.fromName : m.fromAddress;
  NSMutableString *body = [NSMutableString stringWithString:@"\n\n"];
  [body appendFormat:_(@"On %@, %@ wrote:\n"), m.date ? [df stringFromDate:m.date] : @"", who ?: @""];
  for (NSString *line in [bodyText(m) componentsSeparatedByString:@"\n"]) {
    [body appendFormat:@">%@%@\n", [line hasPrefix:@">"] ? @"" : @" ", line];
  }
  o.body = body;
  [MLComposeController composeOutgoing:o account:_account imap:_imap];
}

- (void) replyToMessage: (id)sender { [self replyAll:NO]; }
- (void) replyToAll: (id)sender { [self replyAll:YES]; }

- (void) forwardMessage: (id)sender
{
  MLMessage *m = [self shownMessage];
  if (m == nil) return;
  MLOutgoing *o = [MLOutgoing new];
  o.subject = withPrefix(m.subject, @"Fwd");
  NSMutableString *body = [NSMutableString stringWithString:@"\n\n"];
  [body appendString:_(@"---------- Forwarded message ----------\n")];
  [body appendFormat:@"%@%@\n", _(@"From: "), addressLine(m.fromName, m.fromAddress)];
  if (m.date) [body appendFormat:@"%@%@\n", _(@"Date: "), [m.date descriptionWithCalendarFormat:@"%Y/%m/%d %H:%M" timeZone:nil locale:nil]];
  [body appendFormat:@"%@%@\n", _(@"Subject: "), m.subject ?: @""];
  if ([m.to length]) [body appendFormat:@"%@%@\n", _(@"To: "), m.to];
  [body appendString:@"\n"];
  [body appendString:bodyText(m)];
  o.body = body;
  o.attachments = m.attachments;
  [MLComposeController composeOutgoing:o account:_account imap:_imap];
}

- (void) compose: (id)sender
{
  [MLComposeController composeOutgoing:[MLOutgoing new] account:_account imap:_imap];
}

- (void) getMail: (id)sender
{
  [_imap checkForNewMail];
}

- (void) findMessages: (id)sender
{
  [_window makeKeyAndOrderFront:nil];
  [_window makeFirstResponder:_find];
}

// --- the mailboxes ---------------------------------------------------------------

- (void) showMailboxes: (id)sender
{
  if (_mailboxes == nil) {
    // over the left of the list, below the buttons
    NSRect wf = [_window frame];
    _mailboxes = [[NSPanel alloc] initWithContentRect:NSMakeRect(NSMinX(wf) + 20, NSMaxY(wf) - 420, 240, 320)
                                            styleMask:NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask
                                              backing:NSBackingStoreBuffered defer:NO];
    [_mailboxes setTitle:_(@"Mailboxes")];
    [_mailboxes setFrameAutosaveName:@"MailboxesPanel"];
    [_mailboxes setReleasedWhenClosed:NO];
    [_mailboxes setBecomesKeyOnlyIfNeeded:NO];
    NSScrollView *sv = [[NSScrollView alloc] initWithFrame:[[_mailboxes contentView] bounds]];
    [sv setHasVerticalScroller:YES];
    [sv setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
    _mailboxTable = [[NSTableView alloc] initWithFrame:[[sv contentView] bounds]];
    NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    [[c headerCell] setStringValue:_(@"Mailbox")];
    [c setWidth:220];
    [c setEditable:NO];
    [_mailboxTable addTableColumn:c];
    [_mailboxTable setDataSource:self];
    [_mailboxTable setDelegate:self];
    [sv setDocumentView:_mailboxTable];
    [[_mailboxes contentView] addSubview:sv];
  }
  [self selectOpenFolder];
  [_mailboxes makeKeyAndOrderFront:nil];
}

- (void) selectOpenFolder
{
  [_mailboxTable reloadData];
  NSUInteger i = _imap.folderName ? [_imap.folders indexOfObject:_imap.folderName] : NSNotFound;
  if (i != NSNotFound) [_mailboxTable selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
}

// --- the connection --------------------------------------------------------------

- (void) imap: (MLIMAP *)imap status: (NSString *)status
{
  [_status setStringValue:status ?: @""];
  [[_buttons objectForKey:@(MLIconGetMail)] setBusy:[status length] > 0];
}

- (void) imap: (MLIMAP *)imap failed: (NSString *)why
{
  [_status setStringValue:why ?: @""];
  [[_buttons objectForKey:@(MLIconGetMail)] setBusy:NO];
  NSRunAlertPanel(_(@"Mail"), @"%@", _(@"OK"), nil, nil, why);
}

- (void) imapFoldersChanged: (MLIMAP *)imap
{
  [self selectOpenFolder];
}

- (void) imapMessagesChanged: (MLIMAP *)imap
{
  [self reloadRows];
  if (_mailboxes) [self selectOpenFolder];
}

@end
