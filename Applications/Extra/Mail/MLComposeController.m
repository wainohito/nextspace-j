/*
  MLComposeController.m
  Mail: the compose window. Deliver checks the addresses, sends by SMTP
  over TLS and keeps a copy in the Sent mailbox (Gmail keeps its own).
*/

#import "MLComposeController.h"
#import "MLOutgoing.h"
#import "MLAccount.h"
#import "MLIMAP.h"
#import "MLMessage.h"
#import "MLToolButton.h"

static NSMutableSet *openWindows;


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

@interface MLComposeController ()
{
  MLOutgoing *_outgoing;
  MLAccount *_account;
  __weak MLIMAP *_imap;
  NSWindow *_window;
  NSTextField *_to, *_cc, *_bcc, *_subject, *_status;
  NSTextView *_text;
  NSPopUpButton *_attachments;
  MLToolButton *_deliverButton;
  NSMutableArray *_files;      // MLAttachment
  BOOL _sending, _changed;
}
@end

@implementation MLComposeController

+ (void) composeOutgoing: (MLOutgoing *)o account: (MLAccount *)account imap: (MLIMAP *)imap
{
  if (account == nil || ![account isComplete]) {
    NSRunAlertPanel(_(@"Compose"), _(@"Set up your mail account in Preferences first."), _(@"OK"), nil, nil);
    return;
  }
  MLComposeController *c = [[MLComposeController alloc] initWithOutgoing:o account:account imap:imap];
  if (openWindows == nil) openWindows = [NSMutableSet set];
  [openWindows addObject:c];
}

+ (BOOL) hasUnsentMessages
{
  for (MLComposeController *c in openWindows) {
    if (c->_changed || c->_sending) return YES;
  }
  return NO;
}

static NSTextField *label(NSView *v, NSString *s, NSRect r)
{
  NSTextField *t = [[NSTextField alloc] initWithFrame:r];
  [t setStringValue:s];
  [t setEditable:NO];
  [t setSelectable:NO];
  [t setBordered:NO];
  [t setBezeled:NO];
  [t setDrawsBackground:NO];
  [t setAlignment:NSRightTextAlignment];
  [t setAutoresizingMask:NSViewMinYMargin];
  [v addSubview:t];
  return t;
}

static NSTextField *field(NSView *v, NSString *s, NSRect r)
{
  NSTextField *t = [[NSTextField alloc] initWithFrame:r];
  [t setStringValue:s ?: @""];
  [t setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  [v addSubview:t];
  return t;
}

- (instancetype) initWithOutgoing: (MLOutgoing *)o account: (MLAccount *)account imap: (MLIMAP *)imap
{
  self = [super init];
  if (!self) return nil;
  _outgoing = o;
  _account = account;
  _imap = imap;
  _files = [NSMutableArray arrayWithArray:o.attachments ?: @[]];

  NSRect vis = visibleScreen();
  CGFloat W = MIN(640, NSWidth(vis) - 200), H = MIN(560, NSHeight(vis) - 80);
  static int cascade = 0;
  _window = [[NSWindow alloc] initWithContentRect:NSMakeRect(NSMinX(vis) + 180 + 24 * (cascade % 6),
                                                             NSMaxY(vis) - H - 40 - 24 * (cascade % 6), W, H)
                                        styleMask:NSTitledWindowMask | NSClosableWindowMask |
                                                  NSMiniaturizableWindowMask | NSResizableWindowMask
                                          backing:NSBackingStoreBuffered defer:NO];
  cascade++;
  [_window setMinSize:NSMakeSize(480, 360)];
  [_window setReleasedWhenClosed:NO];
  [_window setDelegate:self];
  NSView *cv = [_window contentView];

  _deliverButton = [[MLToolButton alloc] initWithFrame:NSMakeRect(6, H - 62, 60, 58)
                                                  icon:MLIconDeliver title:_(@"Deliver")];
  [_deliverButton setTarget:self];
  [_deliverButton setAction:@selector(deliver:)];
  [_deliverButton setAutoresizingMask:NSViewMinYMargin];
  [cv addSubview:_deliverButton];
  MLToolButton *attach = [[MLToolButton alloc] initWithFrame:NSMakeRect(72, H - 62, 60, 58)
                                                        icon:MLIconAttach title:_(@"Attach")];
  [attach setTarget:self];
  [attach setAction:@selector(attachFile:)];
  [attach setAutoresizingMask:NSViewMinYMargin];
  [cv addSubview:attach];

  _attachments = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(142, H - 40, 240, 22) pullsDown:YES];
  [_attachments setTarget:self];
  [_attachments setAction:@selector(removeAttachment:)];
  [_attachments setAutoresizingMask:NSViewMinYMargin];
  [cv addSubview:_attachments];

  NSTextField *from = [[NSTextField alloc] initWithFrame:NSMakeRect(142, H - 62, W - 150, 18)];
  [from setStringValue:[NSString stringWithFormat:_(@"From: %@"), [account fromLine]]];
  [from setEditable:NO];
  [from setSelectable:NO];
  [from setBordered:NO];
  [from setBezeled:NO];
  [from setDrawsBackground:NO];
  [from setFont:[NSFont systemFontOfSize:11]];
  [from setTextColor:[NSColor darkGrayColor]];
  [from setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  [cv addSubview:from];

  CGFloat y = H - 94, lw = 70, fx = 80;
  label(cv, _(@"To:"), NSMakeRect(4, y + 2, lw, 18));
  _to = field(cv, o.to, NSMakeRect(fx, y, W - fx - 8, 22));
  y -= 28;
  label(cv, _(@"Cc:"), NSMakeRect(4, y + 2, lw, 18));
  _cc = field(cv, o.cc, NSMakeRect(fx, y, W - fx - 8, 22));
  y -= 28;
  label(cv, _(@"Bcc:"), NSMakeRect(4, y + 2, lw, 18));
  _bcc = field(cv, o.bcc, NSMakeRect(fx, y, W - fx - 8, 22));
  y -= 28;
  label(cv, _(@"Subject:"), NSMakeRect(4, y + 2, lw, 18));
  _subject = field(cv, o.subject, NSMakeRect(fx, y, W - fx - 8, 22));
  for (NSTextField *f in @[_to, _cc, _bcc, _subject]) [f setDelegate:(id)self];
  [_to setNextKeyView:_cc];
  [_cc setNextKeyView:_bcc];
  [_bcc setNextKeyView:_subject];

  NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 22, W, y - 28)];
  [sv setHasVerticalScroller:YES];
  [sv setBorderType:NSBezelBorder];
  [sv setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  NSSize cs = [sv contentSize];
  _text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, cs.width, cs.height)];
  [_text setRichText:NO];
  [_text setImportsGraphics:NO];
  [_text setFont:[NSFont userFontOfSize:0]];
  [_text setAutoresizingMask:NSViewWidthSizable];
  [[_text textContainer] setWidthTracksTextView:YES];
  [_text setTextContainerInset:NSMakeSize(6, 6)];
  [_text setString:o.body ?: @""];
  [_text setDelegate:(id)self];
  [sv setDocumentView:_text];
  [cv addSubview:sv];
  [_subject setNextKeyView:_text];

  _status = [[NSTextField alloc] initWithFrame:NSMakeRect(6, 2, W - 12, 18)];
  [_status setEditable:NO];
  [_status setSelectable:NO];
  [_status setBordered:NO];
  [_status setBezeled:NO];
  [_status setDrawsBackground:NO];
  [_status setFont:[NSFont systemFontOfSize:11]];
  [_status setAutoresizingMask:NSViewWidthSizable | NSViewMaxYMargin];
  [cv addSubview:_status];

  [self updateAttachments];
  [self updateTitle];
  [_window makeKeyAndOrderFront:nil];
  // a reply: in the text, at the top; a new message: in To
  if ([o.to length]) {
    [_window makeFirstResponder:_text];
    [_text setSelectedRange:NSMakeRange(0, 0)];
  } else {
    [_window makeFirstResponder:_to];
  }
  _changed = NO;
  return self;
}

- (void) updateTitle
{
  NSString *s = [_subject stringValue];
  [_window setTitle:[s length] ? s : _(@"New Message")];
}

- (void) controlTextDidChange: (NSNotification *)n
{
  _changed = YES;
  if ([n object] == _subject) [self updateTitle];
}

- (void) textDidChange: (NSNotification *)n
{
  _changed = YES;
}

- (void) updateAttachments
{
  [_attachments removeAllItems];
  if ([_files count] == 0) {
    [_attachments setHidden:YES];
    return;
  }
  NSUInteger total = 0;
  for (MLAttachment *a in _files) total += [a.data length];
  [_attachments addItemWithTitle:[NSString stringWithFormat:_(@"Attachments (%lu, %.1f MB)"),
                                  (unsigned long)[_files count], total / 1048576.0]];
  NSInteger tag = 0;
  for (MLAttachment *a in _files) {
    [_attachments addItemWithTitle:[NSString stringWithFormat:_(@"Remove %@"), a.filename]];
    [[_attachments lastItem] setTag:tag++];
  }
  [_attachments setHidden:NO];
}

- (void) attachFile: (id)sender
{
  NSOpenPanel *p = [NSOpenPanel openPanel];
  [p setTitle:_(@"Attach")];
  [p setAllowsMultipleSelection:YES];
  [p setCanChooseDirectories:NO];
  if ([p runModalForDirectory:NSHomeDirectory() file:nil types:nil] != NSOKButton) return;
  for (NSString *path in [p filenames]) {
    NSData *d = [NSData dataWithContentsOfFile:path];
    if (d == nil) {
      NSRunAlertPanel(_(@"Attach"), _(@"Could not read %@."), _(@"OK"), nil, nil, path);
      continue;
    }
    MLAttachment *a = [MLAttachment new];
    a.filename = [path lastPathComponent];
    a.data = d;
    [_files addObject:a];
  }
  _changed = YES;
  [self updateAttachments];
}

- (void) removeAttachment: (id)sender
{
  NSInteger i = [_attachments indexOfSelectedItem];
  NSInteger tag = [[_attachments selectedItem] tag];
  if (i <= 0 || tag < 0 || tag >= (NSInteger)[_files count]) return;
  [_files removeObjectAtIndex:tag];
  _changed = YES;
  [self updateAttachments];
}

- (void) deliver: (id)sender
{
  if (_sending) return;
  MLOutgoing *o = [MLOutgoing new];
  o.to = [_to stringValue];
  o.cc = [_cc stringValue];
  o.bcc = [_bcc stringValue];
  o.subject = [_subject stringValue];
  o.body = [_text string];
  o.attachments = _files;
  o.inReplyTo = _outgoing.inReplyTo;
  o.references = _outgoing.references;

  for (NSTextField *f in @[_to, _cc, _bcc]) {
    NSString *bad = nil;
    if ([MLOutgoing addressesIn:[f stringValue] bad:&bad] == nil) {
      NSRunAlertPanel(_(@"Deliver"), _(@"\u201C%@\u201D is not a mail address."), _(@"OK"), nil, nil, bad);
      [_window makeFirstResponder:f];
      return;
    }
  }
  if ([[o recipients] count] == 0) {
    NSRunAlertPanel(_(@"Deliver"), _(@"Write who it is for in To."), _(@"OK"), nil, nil);
    [_window makeFirstResponder:_to];
    return;
  }
  if ([[o.subject stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length] == 0 &&
      NSRunAlertPanel(_(@"Deliver"), _(@"The message has no subject. Send it anyway?"),
                      _(@"Send"), _(@"Cancel"), nil) != NSAlertDefaultReturn)
    return;
  NSUInteger total = 0;
  for (MLAttachment *a in _files) total += [a.data length];
  if (total > 20 * 1048576 &&
      NSRunAlertPanel(_(@"Deliver"), _(@"The attachments are %.0f MB: many servers do not take more than 20 MB. Send it anyway?"),
                      _(@"Send"), _(@"Cancel"), nil, total / 1048576.0) != NSAlertDefaultReturn)
    return;

  _sending = YES;
  [_deliverButton setEnabled:NO];
  [_status setStringValue:_(@"Sending...")];
  __weak MLComposeController *weakSelf = self;
  [o sendWith:_account done:^(NSString *error, NSData *sent) {
    [weakSelf sent:sent error:error];
  }];
}

- (void) sent: (NSData *)data error: (NSString *)error
{
  _sending = NO;
  [_deliverButton setEnabled:YES];
  if (error) {
    [_status setStringValue:@""];
    NSRunAlertPanel(_(@"The message was not sent"), @"%@", _(@"OK"), nil, nil, error);
    return;
  }
  [_imap saveSentMessage:data];
  _changed = NO;
  [_window close];
}

- (BOOL) windowShouldClose: (id)w
{
  if (_sending) {
    NSRunAlertPanel(_(@"Compose"), _(@"The message is being sent."), _(@"OK"), nil, nil);
    return NO;
  }
  if (_changed &&
      NSRunAlertPanel(_(@"Compose"), _(@"Throw away this message? It was not sent."),
                      _(@"Cancel"), _(@"Throw Away"), nil) != NSAlertAlternateReturn)
    return NO;
  return YES;
}

- (void) windowWillClose: (NSNotification *)n
{
  [_window setDelegate:nil];
  // later: not while the window is still closing
  [openWindows performSelector:@selector(removeObject:) withObject:self afterDelay:0];
}

@end
