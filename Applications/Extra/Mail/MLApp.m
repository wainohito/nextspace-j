/*
  MLApp.m
  Mail: a mail application in the way of NeXT's Mail, for IMAP and SMTP
  servers over TLS (Gmail with an app password). It checks DKIM
  signatures, shows HTML mail as text and points out signs of fraud.
  The application: its menus (built here, no Gorm file).
*/

#import <AppKit/AppKit.h>
#import "MLAccount.h"
#import "MLMailboxController.h"
#import "MLComposeController.h"
#import "MLPreferences.h"

@interface MLApp : NSObject
{
  MLMailboxController *_mailbox;
  MLPreferences *_preferences;
}
@end

@implementation MLApp

static NSMenuItem *add(NSMenu *m, NSString *title, SEL action, NSString *key)
{
  return (NSMenuItem *)[m addItemWithTitle:_(title) action:action keyEquivalent:key ? key : @""];
}

static NSMenu *submenu(NSMenu *m, NSString *title)
{
  NSMenu *s = [[NSMenu alloc] initWithTitle:_(title)];
  NSMenuItem *i = (NSMenuItem *)[m addItemWithTitle:_(title) action:NULL keyEquivalent:@""];
  [m setSubmenu:s forItem:i];
  return s;
}

- (void) applicationWillFinishLaunching: (NSNotification *)n
{
  NSMenu *main = [[NSMenu alloc] initWithTitle:@"Mail"];
  NSMenu *m;

  m = submenu(main, @"Info");
  add(m, @"Info Panel...", @selector(orderFrontStandardInfoPanel:), nil);
  add(m, @"Preferences...", @selector(showPreferences:), nil);
  add(m, @"Help...", @selector(showHelp:), @"?");

  m = submenu(main, @"Mailbox");
  add(m, @"Mailboxes...", @selector(showMailboxes:), @"M");
  add(m, @"Get Mail", @selector(getMail:), @"g");
  add(m, @"Find...", @selector(findMessages:), @"f");

  m = submenu(main, @"Message");
  add(m, @"Next", @selector(nextMessage:), @"j");
  add(m, @"Previous", @selector(previousMessage:), @"k");
  add(m, @"Delete", @selector(deleteMessage:), @"d");
  add(m, @"Mark as Unread", @selector(markAsUnread:), @"U");
  add(m, @"Show HTML Version", @selector(toggleHTML:), @"H");
  add(m, @"Show Source", @selector(showRawSource:), nil);

  m = submenu(main, @"Compose");
  add(m, @"New Message", @selector(compose:), @"n");
  add(m, @"Reply", @selector(replyToMessage:), @"r");
  add(m, @"Reply All", @selector(replyToAll:), @"R");
  add(m, @"Forward", @selector(forwardMessage:), @"F");
  add(m, @"Attach File...", @selector(attachFile:), @"A");
  add(m, @"Deliver", @selector(deliver:), @"D");

  m = submenu(main, @"Edit");
  add(m, @"Cut", @selector(cut:), @"x");
  add(m, @"Copy", @selector(copy:), @"c");
  add(m, @"Paste", @selector(paste:), @"v");
  add(m, @"Select All", @selector(selectAll:), @"a");

  m = submenu(main, @"Format");
  add(m, @"Fonts...", @selector(orderFrontFontPanel:), @"t");

  m = submenu(main, @"Windows");
  add(m, @"Mailbox Window", @selector(showMailboxWindow:), @"0");
  add(m, @"Arrange in Front", @selector(arrangeInFront:), nil);
  add(m, @"Miniaturize Window", @selector(performMiniaturize:), @"m");
  add(m, @"Close Window", @selector(performClose:), @"w");
  [NSApp setWindowsMenu:m];

  add(main, @"Print...", @selector(print:), @"p");
  m = submenu(main, @"Services");
  [NSApp setServicesMenu:m];
  add(main, @"Hide", @selector(hide:), @"h");
  add(main, @"Quit", @selector(terminate:), @"q");
  [NSApp setMainMenu:main];
}

- (void) applicationDidFinishLaunching: (NSNotification *)n
{
  MLAccount *a = [MLAccount savedAccount];
  _mailbox = [[MLMailboxController alloc] initWithAccount:a];
  [_mailbox showWindow];
  if (a == nil || ![a isComplete]) [self showPreferences:nil];
}

- (void) showPreferences: (id)sender
{
  if (_preferences == nil) {
    __weak MLApp *weakSelf = self;
    _preferences = [[MLPreferences alloc] initWithAccount:[MLAccount savedAccount] done:^(MLAccount *a) {
      [weakSelf accountChanged:a];
    }];
  }
  [_preferences show];
}

- (void) accountChanged: (MLAccount *)a
{
  [_mailbox useAccount:a];
  [_mailbox showWindow];
}

- (void) showMailboxWindow: (id)sender
{
  [_mailbox showWindow];
}

// the mailbox's buttons from the menu, wherever the key window is
- (BOOL) respondsToSelector: (SEL)s
{
  if ([super respondsToSelector:s]) return YES;
  return [_mailbox respondsToSelector:s];
}

- (id) forwardingTargetForSelector: (SEL)s
{
  return [_mailbox respondsToSelector:s] ? _mailbox : nil;
}

- (NSMethodSignature *) methodSignatureForSelector: (SEL)s
{
  return [super methodSignatureForSelector:s] ?: [(NSObject *)_mailbox methodSignatureForSelector:s];
}

- (void) forwardInvocation: (NSInvocation *)inv
{
  if ([_mailbox respondsToSelector:[inv selector]]) [inv invokeWithTarget:_mailbox];
  else [super forwardInvocation:inv];
}

- (BOOL) validateMenuItem: (NSMenuItem *)item
{
  if ([_mailbox respondsToSelector:[item action]] && ![super respondsToSelector:[item action]])
    return [_mailbox validateMenuItem:item];
  return YES;
}

- (NSApplicationTerminateReply) applicationShouldTerminate: (NSApplication *)a
{
  if ([MLComposeController hasUnsentMessages] &&
      NSRunAlertPanel(_(@"Quit"), _(@"Some messages were not sent. Quit anyway?"),
                      _(@"Cancel"), _(@"Quit"), nil) != NSAlertAlternateReturn)
    return NSTerminateCancel;
  return NSTerminateNow;
}

- (void) applicationWillTerminate: (NSNotification *)n
{
  [[_mailbox imap] close];
}

@end

static MLApp *delegate;   /* NSApp does not keep its delegate */

int main(int argc, const char **argv)
{
  @autoreleasepool {
    [NSApplication sharedApplication];
    delegate = [[MLApp alloc] init];
    [NSApp setDelegate:delegate];
  }
  return NSApplicationMain(argc, argv);
}
