/*
  MLIMAP.m
  Mail: the connection to the IMAP server. Pantomime works with the run
  loop: each step's answer comes as a delegate method.

  connect -> (TLS) -> serviceInitialized -> (STARTTLS -> serviceInitialized)
  -> LOGIN -> LIST -> SELECT -> (cache) -> prefetch -> messages
*/

#import "MLIMAP.h"
#import "MLAccount.h"
#import <Pantomime/CWIMAPStore.h>
#import <Pantomime/CWIMAPFolder.h>
#import <Pantomime/CWIMAPMessage.h>
#import <Pantomime/CWIMAPCacheManager.h>
#import <Pantomime/CWTCPConnection.h>
#import <Pantomime/CWFlags.h>
#import <Pantomime/CWConstants.h>

@interface MLIMAP ()
{
  CWIMAPStore *_store;
  CWIMAPFolder *_folder;
  NSString *_pendingFolder;
  NSMutableSet *_pendingFetches;      // UIDs asked for
  NSArray *_pendingDelete;            // copied to the trash, to delete when the copy is done
  NSString *_searching;               // -searchBodiesFor:, waiting for the server
  BOOL _tlsStarted, _closing, _failed;
}
@end

@implementation MLIMAP

- (instancetype) initWithAccount: (MLAccount *)account
{
  if ((self = [super init])) {
    _account = account;
    _folders = @[];
    _messages = @[];
    _pendingFetches = [NSMutableSet set];
  }
  return self;
}

- (void) status: (NSString *)s
{
  [self.delegate imap:self status:s];
}

- (void) fail: (NSString *)why
{
  if (_failed) return;
  _failed = YES;
  _connected = NO;
  [self status:@""];
  [self.delegate imap:self failed:why];
  [_store setDelegate:nil];
  [_store close];
  _store = nil;
  _folder = nil;
}

- (void) connectAndOpen: (NSString *)folder
{
  NSString *password = [self.account password];

  _pendingFolder = folder ?: @"INBOX";
  if (_store != nil) {
    if (_connected) [self openFolder:_pendingFolder];
    return;
  }
  if ([password length] == 0) {
    [self.delegate imap:self failed:_(@"No password: set it up in Preferences.")];
    return;
  }
  _failed = _closing = _tlsStarted = NO;
  _store = [[CWIMAPStore alloc] initWithName:self.account.imapHost port:self.account.imapPort];
  [_store setDelegate:self];
  [self status:[NSString stringWithFormat:_(@"Connecting to %@..."), self.account.imapHost]];
  [_store connectInBackgroundAndNotify];
}

- (void) close
{
  _closing = YES;
  _connected = NO;
  [_store setDelegate:nil];
  [_folder close];
  [_store close];
  _store = nil;
  _folder = nil;
}

// --- connecting -----------------------------------------------------------

- (void) connectionEstablished: (NSNotification *)n
{
  if (self.account.imapSecurity == MLSecurityTLS) {
    if ([(CWTCPConnection *)[_store connection] startSSL] != 0) {
      [self fail:[NSString stringWithFormat:_(@"Could not make a secure connection to %@ (%@)."),
                  self.account.imapHost, [CWTCPConnection lastSSLFailure] ?: @"TLS"]];
      return;
    }
    _tlsStarted = YES;
  }
}

- (void) serviceInitialized: (NSNotification *)n
{
  if (!_tlsStarted && self.account.imapSecurity == MLSecuritySTARTTLS) {
    _tlsStarted = YES;
    [_store startTLS];
    return;
  }
  // never the password over a connection without TLS
  if (![(CWTCPConnection *)[_store connection] isSSL]) {
    [self fail:[NSString stringWithFormat:_(@"Could not make a secure connection to %@ (%@)."),
                self.account.imapHost, [CWTCPConnection lastSSLFailure] ?: @"STARTTLS"]];
    return;
  }
  [self status:_(@"Logging in...")];
  NSString *password = [self.account password];
  if ([self.account isGmail]) {   // app passwords are shown in groups of four
    password = [password stringByReplacingOccurrencesOfString:@" " withString:@""];
  }
  [_store authenticate:self.account.username password:password mechanism:nil];
}

- (void) authenticationCompleted: (NSNotification *)n
{
  _connected = YES;
  [self status:_(@"Reading the list of mailboxes...")];
  NSEnumerator *e = [_store folderEnumerator];
  if (e != nil) [self listed:e];
}

- (void) authenticationFailed: (NSNotification *)n
{
  if ([self.account isGmail]) {
    [self fail:_(@"Gmail did not accept the user name or the app password. Use an app password (16 letters) made in your Google account, not your usual password.")];
  } else {
    [self fail:_(@"The server did not accept the user name or the password.")];
  }
}

- (void) connectionLost: (NSNotification *)n
{
  if (!_closing) [self fail:_(@"The connection to the server was lost.")];
}

- (void) connectionTimedOut: (NSNotification *)n
{
  if (!_closing) [self fail:_(@"The server did not answer.")];
}

- (void) connectionTerminated: (NSNotification *)n
{
  _connected = NO;
}

// --- folders --------------------------------------------------------------------

- (void) folderListCompleted: (NSNotification *)n
{
  [self listed:[[n userInfo] objectForKey:@"NSEnumerator"]];
}

- (void) listed: (NSEnumerator *)e
{
  NSMutableArray *names = [NSMutableArray array];
  for (NSString *name in e) {
    // folders that only hold folders can't be opened ([Gmail])
    PantomimeFolderType t = [_store folderTypeForFolderName:name];
    if ((t & PantomimeNoSelect) == 0) [names addObject:name];
  }
  [names sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
    if ([a caseInsensitiveCompare:@"INBOX"] == NSOrderedSame) return NSOrderedAscending;
    if ([b caseInsensitiveCompare:@"INBOX"] == NSOrderedSame) return NSOrderedDescending;
    return [a localizedCaseInsensitiveCompare:b];
  }];
  _folders = names;
  [self.delegate imapFoldersChanged:self];
  if (_pendingFolder) {
    NSString *f = _pendingFolder;
    _pendingFolder = nil;
    [self openFolder:f];
  }
}

static NSString *flatName(NSString *s)
{
  NSMutableString *m = [NSMutableString string];
  for (NSUInteger i = 0; i < [s length]; i++) {
    unichar c = [s characterAtIndex:i];
    // (\\ too: a path separator for GNUstep, the cache of "a\\b" could
    // not be made, and Mail stopped)
    if (c == '/' || c == '\\' || c == '.' || c == ' ' || c == '[' || c == ']') [m appendString:@"_"];
    else [m appendString:[NSString stringWithCharacters:&c length:1]];
  }
  return m;
}

- (void) openFolder: (NSString *)name
{
  if (!_connected) {
    _pendingFolder = name;
    return;
  }
  if (_folder != nil && [[_folder name] isEqualToString:name]) {
    [self checkForNewMail];
    return;
  }
  if (_folder != nil) {
    [_folder close];
    _folder = nil;
  }
  _messages = @[];
  _folderName = name;
  _searching = nil;
  [_pendingFetches removeAllObjects];
  [self.delegate imapMessagesChanged:self];
  [self status:[NSString stringWithFormat:_(@"Opening %@..."), [MLIMAP displayNameOfFolder:name]]];

  _folder = [_store folderForName:name mode:PantomimeReadWriteMode prefetch:NO];
  NSString *path = [[self.account cacheDirectory] stringByAppendingPathComponent:flatName(name)];
  CWIMAPCacheManager *cache = [[CWIMAPCacheManager alloc] initWithPath:path folder:_folder];
  [_folder setCacheManager:cache];
  [cache readAllMessages];
}

// --- searching ------------------------------------------------------------

- (void) searchBodiesFor: (NSString *)text
{
  if (!_connected || _folder == nil || [text length] == 0) {
    if ([self.delegate respondsToSelector:@selector(imap:found:inBodiesFor:)])
      [self.delegate imap:self found:nil inBodiesFor:text];
    return;
  }
  _searching = [text copy];
  [_folder search:text mask:PantomimeContent options:0];
}

- (void) folderSearchCompleted: (NSNotification *)n
{
  NSString *text = [[n userInfo] objectForKey:@"SearchString"];
  if (_searching == nil || ![text isEqualToString:_searching]) return;   // (an older one)
  _searching = nil;
  NSArray *found = [[n userInfo] objectForKey:@"Results"] ?: @[];
  if ([self.delegate respondsToSelector:@selector(imap:found:inBodiesFor:)])
    [self.delegate imap:self found:found inBodiesFor:text];
}

- (void) folderSearchFailed: (NSNotification *)n
{
  NSString *text = _searching;
  if (text == nil) return;
  _searching = nil;
  if ([self.delegate respondsToSelector:@selector(imap:found:inBodiesFor:)])
    [self.delegate imap:self found:nil inBodiesFor:text];
}

- (void) folderOpenCompleted: (NSNotification *)n
{
  [self status:_(@"Reading the list of messages...")];
  [_folder prefetch];
}

- (void) folderOpenFailed: (NSNotification *)n
{
  [self status:@""];
  [self.delegate imap:self failed:[NSString stringWithFormat:_(@"Could not open %@."),
                                   [MLIMAP displayNameOfFolder:_folderName]]];
  _folder = nil;
}

- (void) refreshMessages
{
  NSMutableArray *list = [NSMutableArray array];
  for (CWIMAPMessage *m in [_folder messages]) {
    if (![[m flags] contain:PantomimeDeleted]) [list addObject:m];
  }
  _messages = list;
  [self.delegate imapMessagesChanged:self];
}

- (void) folderPrefetchCompleted: (NSNotification *)n
{
  [self status:@""];
  [(CWIMAPCacheManager *)[_folder cacheManager] synchronize];
  [self refreshMessages];
}

- (void) folderExpungeCompleted: (NSNotification *)n
{
  [(CWIMAPCacheManager *)[_folder cacheManager] synchronize];
  [self status:@""];
  [self refreshMessages];
}

- (void) messageExpunged: (NSNotification *)n
{
  [self refreshMessages];
}

- (void) messageChanged: (NSNotification *)n
{
  [self refreshMessages];
}

// --- messages -------------------------------------------------------------------

- (void) fetchRaw: (CWIMAPMessage *)message
{
  if (message == nil || _folder == nil) return;
  [_pendingFetches addObject:@([message UID])];
  NSData *raw = nil;
  @try {
    raw = [message rawSource];   // nil: asked for (UID FETCH RFC822)
  } @catch (NSException *e) {
    raw = nil;
  }
  if (raw != nil) {
    [_pendingFetches removeObject:@([message UID])];
    [self.delegate imap:self fetched:message raw:raw];
  } else {
    [self status:_(@"Reading the message...")];
  }
}

- (void) messageFetchCompleted: (NSNotification *)n
{
  CWIMAPMessage *m = [[n userInfo] objectForKey:@"Message"];
  if (m == nil || ![_pendingFetches containsObject:@([m UID])]) return;
  [_pendingFetches removeObject:@([m UID])];
  [self status:@""];
  // reading it (RFC822, not BODY.PEEK) marked it read on the server
  [[m flags] add:PantomimeSeen];
  NSData *raw = [m rawSource];
  if (raw != nil) [self.delegate imap:self fetched:m raw:raw];
}

- (void) checkForNewMail
{
  if (!_connected) {
    [self connectAndOpen:_folderName];
    return;
  }
  [self status:_(@"Checking for new mail...")];
  [_store noop];
  [self performSelector:@selector(idleStatus) withObject:nil afterDelay:2.0];
}

- (void) idleStatus
{
  [self status:@""];
}

// NSJ_MAIL_DEBUG=1: what the server says (never what is sent: the password)
- (void) service: (id)service receivedData: (NSData *)data
{
  static int debug = -1;
  if (debug < 0) debug = getenv("NSJ_MAIL_DEBUG") != NULL;
  if (debug) fprintf(stderr, "S: %.*s\n", (int)MIN([data length], 300), (const char *)[data bytes]);
}

- (void) commandCompleted: (NSNotification *)n
{
}

- (void) setRead: (BOOL)read messages: (NSArray *)messages
{
  if (_folder == nil || [messages count] == 0) return;
  for (CWIMAPMessage *m in messages) {
    CWFlags *f = [[m flags] copy];
    if (read) [f add:PantomimeSeen];
    else [f remove:PantomimeSeen];
    [_folder setFlags:f messages:@[m]];
  }
  [self refreshMessages];
}

- (NSString *) folderNamed: (NSArray *)candidates
{
  for (NSString *c in candidates) {
    for (NSString *f in self.folders) {
      if ([f caseInsensitiveCompare:c] == NSOrderedSame) return f;
    }
  }
  return nil;
}

- (NSString *) trashFolder
{
  return [self folderNamed:@[@"[Gmail]/Trash", @"[Gmail]/ゴミ箱", @"[Google Mail]/Trash",
                             @"[Google Mail]/ゴミ箱", @"Trash", @"INBOX.Trash", @"INBOX/Trash",
                             @"Deleted Items", @"Deleted Messages", @"ゴミ箱", @"Deleted"]];
}

- (NSString *) sentFolder
{
  return [self folderNamed:@[@"[Gmail]/Sent Mail", @"[Gmail]/送信済みメール", @"Sent",
                             @"INBOX.Sent", @"INBOX/Sent", @"Sent Items", @"Sent Messages",
                             @"送信済み", @"送信済みメール"]];
}

- (void) deleteMessages: (NSArray *)messages
{
  if (_folder == nil || [messages count] == 0) return;
  NSString *trash = [self trashFolder];
  if (trash != nil && ![trash isEqualToString:_folderName]) {
    // copied first; deleted here only when the copy is done
    _pendingDelete = messages;
    [self status:_(@"Moving to the trash...")];
    [_folder copyMessages:messages toFolder:trash];
  } else {
    [self markDeleted:messages];
  }
}

- (void) markDeleted: (NSArray *)messages
{
  for (CWIMAPMessage *m in messages) {
    CWFlags *f = [[m flags] copy];
    [f add:PantomimeDeleted];
    [_folder setFlags:f messages:@[m]];
  }
  [_folder expunge];
  [self refreshMessages];
}

- (void) messagesCopyCompleted: (NSNotification *)n
{
  if (_pendingDelete) {
    NSArray *d = _pendingDelete;
    _pendingDelete = nil;
    [self markDeleted:d];
  }
}

- (void) messagesCopyFailed: (NSNotification *)n
{
  _pendingDelete = nil;
  [self status:@""];
  [self.delegate imap:self failed:_(@"Could not move the message to the trash: it was not deleted.")];
}

- (void) saveSentMessage: (NSData *)raw
{
  if (!_connected || [self.account isGmail]) return;
  NSString *sent = [self sentFolder];
  if (sent == nil) return;
  CWIMAPFolder *f = [_store folderForName:sent select:NO];
  [f appendMessageFromRawSource:raw flags:[[CWFlags alloc] initWithFlags:PantomimeSeen]];
}

- (void) folderAppendCompleted: (NSNotification *)n
{
}

- (void) folderAppendFailed: (NSNotification *)n
{
  [self.delegate imap:self failed:_(@"The message was sent, but no copy could be kept in the Sent mailbox.")];
}

+ (NSString *) displayNameOfFolder: (NSString *)name
{
  if (name == nil) return @"";
  if ([name caseInsensitiveCompare:@"INBOX"] == NSOrderedSame) return _(@"Inbox");
  NSDictionary *known = @{@"sent": _(@"Sent"), @"sent mail": _(@"Sent"), @"sent items": _(@"Sent"),
                          @"sent messages": _(@"Sent"), @"trash": _(@"Trash"),
                          @"deleted items": _(@"Trash"), @"deleted messages": _(@"Trash"),
                          @"drafts": _(@"Drafts"), @"junk": _(@"Junk"), @"spam": _(@"Junk"),
                          @"all mail": _(@"All Mail"), @"starred": _(@"Starred"),
                          @"important": _(@"Important")};
  NSString *s = name;
  for (NSString *prefix in @[@"[Gmail]/", @"[Google Mail]/", @"INBOX.", @"INBOX/"]) {
    if ([s hasPrefix:prefix]) {
      s = [s substringFromIndex:[prefix length]];
      break;
    }
  }
  return [known objectForKey:[s lowercaseString]] ?: s;
}

@end
