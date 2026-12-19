/*
  MLPreferences.m
  Mail: the Preferences panel. Only connections over TLS can be set up
  (from the start, or STARTTLS): a password never goes over the network
  in the clear.
*/

#import "MLPreferences.h"
#import "MLAccount.h"

@interface MLPreferences ()
{
  MLAccount *_account;
  void (^_done)(MLAccount *);
  NSPanel *_panel;
  NSTextField *_name, *_address, *_user, *_imapHost, *_imapPort, *_smtpHost, *_smtpPort;
  NSSecureTextField *_password;
  NSPopUpButton *_imapSecurity, *_smtpSecurity;
  NSTextField *_gmailNote;
}
@end

@implementation MLPreferences

- (instancetype) initWithAccount: (MLAccount *)account done: (void (^)(MLAccount *))done
{
  self = [super init];
  if (self) {
    _account = account ?: [MLAccount new];
    _done = done;
    [self makePanel];
    [self fill];
  }
  return self;
}

static NSTextField *text(NSView *v, NSString *s, NSRect r, BOOL editable)
{
  NSTextField *t = [[NSTextField alloc] initWithFrame:r];
  [t setStringValue:s ?: @""];
  if (!editable) {
    [t setEditable:NO];
    [t setSelectable:NO];
    [t setBordered:NO];
    [t setBezeled:NO];
    [t setDrawsBackground:NO];
    [t setAlignment:NSRightTextAlignment];
  }
  [v addSubview:t];
  return t;
}

static NSPopUpButton *security(NSView *v, NSRect r)
{
  NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:r pullsDown:NO];
  [p addItemWithTitle:_(@"TLS (SSL)")];
  [[p lastItem] setTag:MLSecurityTLS];
  [p addItemWithTitle:_(@"STARTTLS")];
  [[p lastItem] setTag:MLSecuritySTARTTLS];
  [v addSubview:p];
  return p;
}

static NSBox *box(NSView *v, NSString *title, NSRect r)
{
  NSBox *b = [[NSBox alloc] initWithFrame:r];
  [b setTitle:title];
  [v addSubview:b];
  return b;
}

- (void) makePanel
{
  CGFloat W = 620, H = 440;
  _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(200, 120, W, H)
                                      styleMask:NSTitledWindowMask | NSClosableWindowMask
                                        backing:NSBackingStoreBuffered defer:NO];
  [_panel setTitle:_(@"Mail Preferences")];
  [_panel setReleasedWhenClosed:NO];
  NSView *cv = [_panel contentView];
  CGFloat lw = 120, fx = 124, fw = W - 16 - fx - 16;

  NSBox *you = box(cv, _(@"You"), NSMakeRect(8, H - 116, W - 16, 110));
  NSView *v = [you contentView];
  CGFloat y = 62;
  text(v, _(@"Name:"), NSMakeRect(0, y + 2, lw - 8, 18), NO);
  _name = text(v, nil, NSMakeRect(fx - 8, y, fw, 22), YES);
  y -= 28;
  text(v, _(@"Mail address:"), NSMakeRect(0, y + 2, lw - 8, 18), NO);
  _address = text(v, nil, NSMakeRect(fx - 8, y, fw - 130, 22), YES);
  NSButton *gmail = [[NSButton alloc] initWithFrame:NSMakeRect(fx - 8 + fw - 122, y, 122, 22)];
  [gmail setTitle:_(@"Use Gmail")];
  [gmail setTarget:self];
  [gmail setAction:@selector(useGmail:)];
  [v addSubview:gmail];
  y -= 28;
  text(v, _(@"User name:"), NSMakeRect(0, y + 2, lw - 8, 18), NO);
  _user = text(v, nil, NSMakeRect(fx - 8, y, fw, 22), YES);

  NSBox *pw = box(cv, _(@"Password"), NSMakeRect(8, H - 240, W - 16, 120));
  v = [pw contentView];
  y = 72;
  text(v, _(@"Password:"), NSMakeRect(0, y + 2, lw - 8, 18), NO);
  _password = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(fx - 8, y, fw, 22)];
  [v addSubview:_password];
  _gmailNote = [[NSTextField alloc] initWithFrame:NSMakeRect(4, 26, W - 40, 42)];
  [_gmailNote setEditable:NO];
  [_gmailNote setSelectable:NO];
  [_gmailNote setBordered:NO];
  [_gmailNote setBezeled:NO];
  [_gmailNote setDrawsBackground:NO];
  [_gmailNote setFont:[NSFont systemFontOfSize:10]];
  [_gmailNote setStringValue:_(@"For Gmail: an app password (16 letters), not your Google password. Turn on 2-Step Verification in your Google account, then make an app password for Mail. The password is kept in ~/Library/Mail, readable by you only.")];
  [[_gmailNote cell] setWraps:YES];
  [v addSubview:_gmailNote];
  NSButton *make = [[NSButton alloc] initWithFrame:NSMakeRect(4, 0, 220, 22)];
  [make setTitle:_(@"Make an App Password...")];
  [make setTarget:self];
  [make setAction:@selector(openAppPasswords:)];
  [v addSubview:make];

  // receiving and sending side by side
  CGFloat bw = (W - 24) / 2, sl = 70, sf = 74, sw = bw - sf - 16;
  NSBox *in = box(cv, _(@"Receiving (IMAP)"), NSMakeRect(8, H - 340, bw, 94));
  v = [in contentView];
  y = 44;
  text(v, _(@"Server:"), NSMakeRect(0, y + 2, sl, 18), NO);
  _imapHost = text(v, nil, NSMakeRect(sf, y, sw, 22), YES);
  y -= 28;
  text(v, _(@"Port:"), NSMakeRect(0, y + 2, sl, 18), NO);
  _imapPort = text(v, nil, NSMakeRect(sf, y, 64, 22), YES);
  _imapSecurity = security(v, NSMakeRect(sf + 70, y, sw - 70, 22));
  [_imapSecurity setTarget:self];
  [_imapSecurity setAction:@selector(securityChanged:)];

  NSBox *out = box(cv, _(@"Sending (SMTP)"), NSMakeRect(16 + bw, H - 340, bw, 94));
  v = [out contentView];
  y = 44;
  text(v, _(@"Server:"), NSMakeRect(0, y + 2, sl, 18), NO);
  _smtpHost = text(v, nil, NSMakeRect(sf, y, sw, 22), YES);
  y -= 28;
  text(v, _(@"Port:"), NSMakeRect(0, y + 2, sl, 18), NO);
  _smtpPort = text(v, nil, NSMakeRect(sf, y, 64, 22), YES);
  _smtpSecurity = security(v, NSMakeRect(sf + 70, y, sw - 70, 22));
  [_smtpSecurity setTarget:self];
  [_smtpSecurity setAction:@selector(securityChanged:)];

  NSTextField *tls = [[NSTextField alloc] initWithFrame:NSMakeRect(12, 46, W - 24, 34)];
  [tls setEditable:NO];
  [tls setSelectable:NO];
  [tls setBordered:NO];
  [tls setBezeled:NO];
  [tls setDrawsBackground:NO];
  [tls setFont:[NSFont systemFontOfSize:10]];
  [[tls cell] setWraps:YES];
  [tls setStringValue:_(@"Mail connects only over TLS, and only to a server whose certificate is good for its name.")];
  [cv addSubview:tls];

  NSButton *cancel = [[NSButton alloc] initWithFrame:NSMakeRect(W - 216, 12, 100, 26)];
  [cancel setTitle:_(@"Cancel")];
  [cancel setTarget:self];
  [cancel setAction:@selector(cancel:)];
  [cv addSubview:cancel];
  NSButton *save = [[NSButton alloc] initWithFrame:NSMakeRect(W - 110, 12, 100, 26)];
  [save setTitle:_(@"Save")];
  [save setTarget:self];
  [save setAction:@selector(save:)];
  [save setKeyEquivalent:@"\r"];
  [cv addSubview:save];

  [_name setNextKeyView:_address];
  [_address setNextKeyView:_user];
  [_user setNextKeyView:_password];
  [_password setNextKeyView:_imapHost];
  [_imapHost setNextKeyView:_imapPort];
  [_imapPort setNextKeyView:_smtpHost];
  [_smtpHost setNextKeyView:_smtpPort];
  [_smtpPort setNextKeyView:_name];
}

- (void) fill
{
  [_name setStringValue:_account.fullName ?: @""];
  [_address setStringValue:_account.address ?: @""];
  [_user setStringValue:_account.username ?: @""];
  [_password setStringValue:[_account password] ?: @""];
  [_imapHost setStringValue:_account.imapHost ?: @""];
  [_imapPort setStringValue:_account.imapPort ? [NSString stringWithFormat:@"%u", _account.imapPort] : @"993"];
  [_imapSecurity selectItemAtIndex:[_imapSecurity indexOfItemWithTag:_account.imapSecurity]];
  [_smtpHost setStringValue:_account.smtpHost ?: @""];
  [_smtpPort setStringValue:_account.smtpPort ? [NSString stringWithFormat:@"%u", _account.smtpPort] : @"465"];
  [_smtpSecurity selectItemAtIndex:[_smtpSecurity indexOfItemWithTag:_account.smtpSecurity]];
}

- (void) show
{
  [_panel makeKeyAndOrderFront:nil];
  [_panel makeFirstResponder:[[_name stringValue] length] ? _password : _name];
}

// the usual port of the other way
- (void) securityChanged: (id)sender
{
  if (sender == _imapSecurity) {
    NSInteger port = [_imapPort integerValue];
    if ([[sender selectedItem] tag] == MLSecuritySTARTTLS && port == 993) [_imapPort setStringValue:@"143"];
    if ([[sender selectedItem] tag] == MLSecurityTLS && port == 143) [_imapPort setStringValue:@"993"];
  } else {
    NSInteger port = [_smtpPort integerValue];
    if ([[sender selectedItem] tag] == MLSecuritySTARTTLS && port == 465) [_smtpPort setStringValue:@"587"];
    if ([[sender selectedItem] tag] == MLSecurityTLS && port == 587) [_smtpPort setStringValue:@"465"];
  }
}

- (void) useGmail: (id)sender
{
  MLAccount *a = [MLAccount new];
  a.address = [[_address stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  [a setGmailDefaults];
  if ([a.address length] == 0) {
    [_panel makeFirstResponder:_address];
  }
  [_user setStringValue:[a.address length] ? a.address : @""];
  [_imapHost setStringValue:a.imapHost];
  [_imapPort setStringValue:[NSString stringWithFormat:@"%u", a.imapPort]];
  [_imapSecurity selectItemAtIndex:[_imapSecurity indexOfItemWithTag:a.imapSecurity]];
  [_smtpHost setStringValue:a.smtpHost];
  [_smtpPort setStringValue:[NSString stringWithFormat:@"%u", a.smtpPort]];
  [_smtpSecurity selectItemAtIndex:[_smtpSecurity indexOfItemWithTag:a.smtpSecurity]];
}

- (void) openAppPasswords: (id)sender
{
  NSString *url = @"https://myaccount.google.com/apppasswords";
  if (![[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:url]]) {
    @try {
      [NSTask launchedTaskWithLaunchPath:@"/usr/bin/xdg-open" arguments:@[url]];
    } @catch (NSException *e) {
      NSRunAlertPanel(_(@"Mail Preferences"), _(@"Open %@ in a web browser."), _(@"OK"), nil, nil, url);
    }
  }
}

- (void) cancel: (id)sender
{
  [_panel orderOut:nil];
}

static NSString *trimmed(NSTextField *f)
{
  return [[f stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (void) save: (id)sender
{
  MLAccount *a = [MLAccount new];
  a.fullName = trimmed(_name);
  a.address = trimmed(_address);
  a.username = [trimmed(_user) length] ? trimmed(_user) : a.address;
  a.imapHost = trimmed(_imapHost);
  a.imapPort = (unsigned)[_imapPort integerValue];
  a.imapSecurity = [[_imapSecurity selectedItem] tag];
  a.smtpHost = trimmed(_smtpHost);
  a.smtpPort = (unsigned)[_smtpPort integerValue];
  a.smtpSecurity = [[_smtpSecurity selectedItem] tag];

  if ([a.address rangeOfString:@"@"].location == NSNotFound) {
    NSRunAlertPanel(_(@"Mail Preferences"), _(@"Write your mail address."), _(@"OK"), nil, nil);
    [_panel makeFirstResponder:_address];
    return;
  }
  if ([a.imapHost length] == 0 || [a.smtpHost length] == 0 || a.imapPort == 0 || a.smtpPort == 0 ||
      a.imapPort > 65535 || a.smtpPort > 65535) {
    NSRunAlertPanel(_(@"Mail Preferences"), _(@"Write the servers and their ports."), _(@"OK"), nil, nil);
    return;
  }
  NSString *password = [_password stringValue];
  if ([a isGmail]) password = [password stringByReplacingOccurrencesOfString:@" " withString:@""];
  if (![a setPassword:password]) {
    NSRunAlertPanel(_(@"Mail Preferences"), _(@"Could not keep the password in ~/Library/Mail."), _(@"OK"), nil, nil);
    return;
  }
  [a save];
  _account = a;
  [_panel orderOut:nil];
  if (_done) _done(a);
}

@end
