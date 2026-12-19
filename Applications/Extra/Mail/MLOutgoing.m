/*
  MLOutgoing.m
  Mail: a message to send. The text is made here (not by Pantomime):
  UTF-8 in base64 (7bit for plain ASCII), headers with RFC 2047 encoded
  words, attachment names by RFC 2231 (and RFC 2047 for old readers).
*/

#import "MLOutgoing.h"
#import "MLAccount.h"
#import "MLMessage.h"
#import <Pantomime/CWSMTP.h>
#import <Pantomime/CWTCPConnection.h>
#import <Pantomime/CWInternetAddress.h>
#import <Pantomime/CWConstants.h>
#include <stdlib.h>

// --- encoding ------------------------------------------------------------------

static BOOL isASCII(NSString *s)
{
  return [s canBeConvertedToEncoding:NSASCIIStringEncoding];
}

// a header value on one line: line ends and the other control letters as
// spaces. What goes in a header comes also from received mail (the subject
// and the names of a reply, the "To" of a mailto: link with %0D%0A): a line
// end in it started a header (or the text) of the sender's choosing, in a
// message sent and signed by the user.
static NSString *oneLine(NSString *s)
{
  if (s == nil) return nil;
  NSMutableString *m = [NSMutableString stringWithCapacity:[s length]];
  for (NSUInteger i = 0; i < [s length]; i++) {
    unichar c = [s characterAtIndex:i];
    if (c < 0x20 || c == 0x7F || c == 0x85 || c == 0x2028 || c == 0x2029) c = ' ';
    [m appendString:[NSString stringWithCharacters:&c length:1]];
  }
  return m;
}

// "=?UTF-8?B?...?=" words (at most 75 characters each), folded
static NSString *encodedWords(NSString *s)
{
  s = oneLine(s);
  if (isASCII(s)) return s;
  NSMutableArray *words = [NSMutableArray array];
  NSUInteger i = 0, n = [s length];
  while (i < n) {
    // as many characters as fit in 45 bytes of UTF-8 (60 of base64)
    NSUInteger j = i, bytes = 0;
    while (j < n) {
      NSRange r = [s rangeOfComposedCharacterSequenceAtIndex:j];
      NSUInteger b = [[s substringWithRange:r] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
      if (bytes + b > 45 && j > i) break;
      bytes += b;
      j = NSMaxRange(r);
    }
    NSData *d = [[s substringWithRange:NSMakeRange(i, j - i)] dataUsingEncoding:NSUTF8StringEncoding];
    [words addObject:[NSString stringWithFormat:@"=?UTF-8?B?%@?=", [d base64EncodedStringWithOptions:0]]];
    i = j;
  }
  return [words componentsJoinedByString:@"\n "];
}

// the items of an address list, split at commas outside quotes and <>
static NSArray *addressItems(NSString *list)
{
  NSMutableArray *items = [NSMutableArray array];
  NSMutableString *cur = [NSMutableString string];
  BOOL quoted = NO;
  int angle = 0;
  for (NSUInteger i = 0; i < [list length]; i++) {
    unichar c = [list characterAtIndex:i];
    if (c == '"') quoted = !quoted;
    else if (c == '<' && !quoted) angle++;
    else if (c == '>' && !quoted && angle > 0) angle--;
    if ((c == ',' || c == ';' || c == 0x3001 /* 、 */ || c == 0xFF0C /* ， */) && !quoted && angle == 0) {
      [items addObject:[cur copy]];
      [cur setString:@""];
    } else {
      [cur appendString:[NSString stringWithCharacters:&c length:1]];
    }
  }
  [items addObject:cur];
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *s in items) {
    NSString *t = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([t length] > 0) [out addObject:t];
  }
  return out;
}

// name and address of an item
static void splitItem(NSString *item, NSString **name, NSString **address)
{
  NSRange lt = [item rangeOfString:@"<" options:NSBackwardsSearch];
  NSRange gt = [item rangeOfString:@">" options:NSBackwardsSearch];
  if (lt.location != NSNotFound && gt.location != NSNotFound && gt.location > lt.location) {
    *address = [[item substringWithRange:NSMakeRange(lt.location + 1, gt.location - lt.location - 1)]
                  stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *n = [[item substringToIndex:lt.location] stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceCharacterSet]];
    if ([n hasPrefix:@"\""] && [n hasSuffix:@"\""] && [n length] >= 2) {
      n = [n substringWithRange:NSMakeRange(1, [n length] - 2)];
    }
    *name = n;
  } else {
    *address = item;
    *name = @"";
  }
}

static BOOL looksLikeAddress(NSString *a)
{
  NSRange at = [a rangeOfString:@"@"];
  if (at.location == NSNotFound || at.location == 0 || NSMaxRange(at) >= [a length]) return NO;
  if ([a rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" \t<>()[],;:\"\\"]].location != NSNotFound) return NO;
  if ([a rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location != NSNotFound) return NO;   // (RCPT TO:)
  if (!isASCII(a)) return NO;
  NSString *domain = [a substringFromIndex:NSMaxRange(at)];
  return [domain rangeOfString:@"."].location != NSNotFound ||
         [domain caseInsensitiveCompare:@"localhost"] == NSOrderedSame;
}

static NSString *headerAddresses(NSString *list)
{
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *item in addressItems(oneLine(list))) {
    NSString *name, *address;
    splitItem(item, &name, &address);
    if ([name length] == 0) {
      [out addObject:address];
    } else if (isASCII(name)) {
      NSCharacterSet *special = [NSCharacterSet characterSetWithCharactersInString:@"()<>[]:;@\\,.\""];
      if ([name rangeOfCharacterFromSet:special].location != NSNotFound) {
        name = [NSString stringWithFormat:@"\"%@\"",
                [[name componentsSeparatedByString:@"\""] componentsJoinedByString:@"'"]];
      }
      [out addObject:[NSString stringWithFormat:@"%@ <%@>", name, address]];
    } else {
      [out addObject:[NSString stringWithFormat:@"%@ <%@>", encodedWords(name), address]];
    }
  }
  return [out componentsJoinedByString:@",\n "];
}

static NSString *base64Lines(NSData *d)
{
  return [d base64EncodedStringWithOptions:NSDataBase64Encoding76CharacterLineLength |
                                           NSDataBase64EncodingEndLineWithLineFeed];
}

static NSString *mimeTypeOf(NSString *filename)
{
  NSDictionary *types = @{@"pdf": @"application/pdf", @"txt": @"text/plain", @"jpg": @"image/jpeg",
                          @"jpeg": @"image/jpeg", @"png": @"image/png", @"gif": @"image/gif",
                          @"tif": @"image/tiff", @"tiff": @"image/tiff", @"zip": @"application/zip",
                          @"html": @"text/html", @"csv": @"text/csv", @"rtf": @"application/rtf",
                          @"doc": @"application/msword", @"xls": @"application/vnd.ms-excel",
                          @"docx": @"application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                          @"xlsx": @"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                          @"pptx": @"application/vnd.openxmlformats-officedocument.presentationml.presentation",
                          @"odt": @"application/vnd.oasis.opendocument.text",
                          @"ods": @"application/vnd.oasis.opendocument.spreadsheet",
                          @"mp3": @"audio/mpeg", @"mp4": @"video/mp4", @"eml": @"message/rfc822"};
  return [types objectForKey:[[filename pathExtension] lowercaseString]] ?: @"application/octet-stream";
}

// filename="..." (RFC 2047 for old readers) and filename*=UTF-8''... (RFC 2231)
static NSString *filenameParameters(NSString *name)
{
  name = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\"\\\r\n"]]
           componentsJoinedByString:@"_"];
  if (isASCII(name)) return [NSString stringWithFormat:@"filename=\"%@\"", name];
  NSMutableString *pct = [NSMutableString string];
  NSData *u = [name dataUsingEncoding:NSUTF8StringEncoding];
  const unsigned char *b = [u bytes];
  for (NSUInteger i = 0; i < [u length]; i++) {
    unsigned char c = b[i];
    if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
        c == '.' || c == '-' || c == '_') {
      [pct appendFormat:@"%c", c];
    } else {
      [pct appendFormat:@"%%%02X", c];
    }
  }
  return [NSString stringWithFormat:@"filename=\"%@\";\n filename*=UTF-8''%@",
          [encodedWords(name) stringByReplacingOccurrencesOfString:@"\n " withString:@" "], pct];
}

static NSString *rfc2822Date(NSDate *d)
{
  NSDateFormatter *f = [NSDateFormatter new];
  [f setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
  [f setDateFormat:@"EEE, d MMM yyyy HH:mm:ss Z"];
  return [f stringFromDate:d];
}

// the body text as a MIME part (headers, empty line, content)
static NSString *textPart(NSString *body)
{
  // LF only, and a final LF
  body = [[body componentsSeparatedByString:@"\r\n"] componentsJoinedByString:@"\n"];
  if (![body hasSuffix:@"\n"]) body = [body stringByAppendingString:@"\n"];
  BOOL shortLines = YES;
  for (NSString *line in [body componentsSeparatedByString:@"\n"]) {
    if ([line length] > 900) shortLines = NO;
  }
  if (isASCII(body) && shortLines) {
    return [NSString stringWithFormat:@"Content-Type: text/plain; charset=US-ASCII\n"
                                       "Content-Transfer-Encoding: 7bit\n\n%@", body];
  }
  return [NSString stringWithFormat:@"Content-Type: text/plain; charset=UTF-8\n"
                                     "Content-Transfer-Encoding: base64\n\n%@\n",
          base64Lines([body dataUsingEncoding:NSUTF8StringEncoding])];
}

// --- sending ---------------------------------------------------------------------

// One SMTP conversation: connect -> (TLS) -> EHLO -> (STARTTLS -> EHLO) ->
// AUTH -> MAIL, RCPT, DATA. It keeps itself until it is done.
@interface MLSMTPSession : NSObject
{
  CWSMTP *_smtp;
  MLAccount *_account;
  NSData *_data;
  void (^_done)(NSString *, NSData *);
  BOOL _tlsStarted, _finished;
}
- (void) send: (NSData *)data to: (NSArray *)recipients account: (MLAccount *)account
         done: (void (^)(NSString *, NSData *))done;
@end

static NSMutableSet *sessions;

@implementation MLSMTPSession

- (void) send: (NSData *)data to: (NSArray *)recipients account: (MLAccount *)account
         done: (void (^)(NSString *, NSData *))done
{
  NSMutableArray *rcpts = [NSMutableArray array];

  if (sessions == nil) sessions = [NSMutableSet set];
  [sessions addObject:self];
  _account = account;
  _data = data;
  _done = done;
  for (NSString *a in recipients) {
    CWInternetAddress *ia = [[CWInternetAddress alloc] initWithString:a];
    [ia setType:PantomimeToRecipient];
    [rcpts addObject:ia];
  }
  if ([rcpts count] == 0) {
    [self finish:_(@"There is no one to send it to.")];
    return;
  }
  if ([[account password] length] == 0) {
    [self finish:_(@"No password: set it up in Preferences.")];
    return;
  }
  _smtp = [[CWSMTP alloc] initWithName:account.smtpHost port:account.smtpPort];
  [_smtp setDelegate:self];
  [_smtp setRecipients:rcpts];
  [_smtp setMessageData:data];
  [_smtp connectInBackgroundAndNotify];
}

- (void) finish: (NSString *)error
{
  if (_finished) return;
  _finished = YES;
  [_smtp setDelegate:nil];
  [_smtp close];
  _smtp = nil;
  if (_done) _done(error, error ? nil : _data);
  _done = nil;
  [sessions removeObject:self];
}

- (void) connectionEstablished: (NSNotification *)n
{
  if (_account.smtpSecurity == MLSecurityTLS) {
    if ([(CWTCPConnection *)[_smtp connection] startSSL] != 0) {
      [self finish:[NSString stringWithFormat:_(@"Could not make a secure connection to %@ (%@)."),
                    _account.smtpHost, [CWTCPConnection lastSSLFailure] ?: @"TLS"]];
      return;
    }
    _tlsStarted = YES;
  }
}

- (void) serviceInitialized: (NSNotification *)n
{
  if (!_tlsStarted && _account.smtpSecurity == MLSecuritySTARTTLS) {
    _tlsStarted = YES;
    [_smtp startTLS];
    return;
  }
  if (![(CWTCPConnection *)[_smtp connection] isSSL]) {
    [self finish:[NSString stringWithFormat:_(@"Could not make a secure connection to %@ (%@)."),
                  _account.smtpHost, [CWTCPConnection lastSSLFailure] ?: @"STARTTLS"]];
    return;
  }
  NSArray *mechanisms = [_smtp supportedMechanisms];
  NSString *mechanism = nil;
  for (NSString *m in @[@"PLAIN", @"LOGIN"]) {
    for (NSString *s in mechanisms) {
      if ([s caseInsensitiveCompare:m] == NSOrderedSame) {
        mechanism = m;
        break;
      }
    }
    if (mechanism) break;
  }
  if (mechanism == nil) {
    [self finish:_(@"The mail server for sending does not offer a way to log in that Mail knows.")];
    return;
  }
  NSString *password = [_account password];
  if ([_account isGmail]) {
    password = [password stringByReplacingOccurrencesOfString:@" " withString:@""];
  }
  [_smtp authenticate:_account.username password:password mechanism:mechanism];
}

- (void) authenticationCompleted: (NSNotification *)n
{
  [_smtp sendMessage];
}

- (void) authenticationFailed: (NSNotification *)n
{
  [self finish:[_account isGmail]
       ? _(@"Gmail did not accept the user name or the app password. Use an app password (16 letters) made in your Google account, not your usual password.")
       : _(@"The server did not accept the user name or the password.")];
}

- (void) messageSent: (NSNotification *)n
{
  [self finish:nil];
}

- (void) messageNotSent: (NSNotification *)n
{
  [self finish:[self serverSaid:_(@"The message was not sent.")]];
}

- (void) transactionInitiationFailed: (NSNotification *)n
{
  [self finish:[self serverSaid:_(@"The server did not take the message.")]];
}

- (void) recipientIdentificationFailed: (NSNotification *)n
{
  [self finish:[self serverSaid:_(@"The server did not take a recipient.")]];
}

- (NSString *) serverSaid: (NSString *)what
{
  NSData *r = [_smtp lastResponse];
  NSString *s = r ? [[NSString alloc] initWithData:r encoding:NSUTF8StringEncoding] : nil;
  return s ? [NSString stringWithFormat:@"%@ (%@)", what,
              [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]] : what;
}

- (void) connectionLost: (NSNotification *)n
{
  [self finish:_(@"The connection to the server was lost.")];
}

- (void) connectionTimedOut: (NSNotification *)n
{
  [self finish:_(@"The server did not answer.")];
}

- (void) connectionTerminated: (NSNotification *)n
{
}

@end

@implementation MLOutgoing

+ (NSArray *) itemsIn: (NSString *)list
{
  return addressItems(list ?: @"");
}

+ (NSArray *) addressesIn: (NSString *)list bad: (NSString **)bad
{
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *item in addressItems(list ?: @"")) {
    NSString *name, *address;
    splitItem(item, &name, &address);
    if (!looksLikeAddress(address)) {
      if (bad) *bad = item;
      return nil;
    }
    [out addObject:address];
  }
  return out;
}

- (NSArray *) recipients
{
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *list in @[self.to ?: @"", self.cc ?: @"", self.bcc ?: @""]) {
    for (NSString *a in [MLOutgoing addressesIn:list bad:NULL] ?: @[]) {
      if (![all containsObject:a]) [all addObject:a];
    }
  }
  return all;
}

- (NSData *) dataFrom: (MLAccount *)account
{
  NSMutableString *m = [NSMutableString string];
  NSString *domain = [MLMessage domainOfAddress:account.address] ?: @"localhost";
  NSString *messageID = [NSString stringWithFormat:@"<%08x%08x.%lx@%@>", arc4random(), arc4random(),
                         (unsigned long)[[NSDate date] timeIntervalSince1970], domain];

  [m appendFormat:@"Date: %@\n", rfc2822Date([NSDate date])];
  [m appendFormat:@"From: %@\n", headerAddresses([account fromLine])];
  if ([[self.to stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length])
    [m appendFormat:@"To: %@\n", headerAddresses(self.to)];
  if ([[self.cc stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length])
    [m appendFormat:@"Cc: %@\n", headerAddresses(self.cc)];
  [m appendFormat:@"Subject: %@\n", encodedWords(self.subject ?: @"")];
  [m appendFormat:@"Message-ID: %@\n", messageID];
  if ([self.inReplyTo length]) [m appendFormat:@"In-Reply-To: %@\n", oneLine(self.inReplyTo)];
  if ([self.references length]) [m appendFormat:@"References: %@\n", oneLine(self.references)];
  [m appendString:@"MIME-Version: 1.0\n"];
  [m appendString:@"User-Agent: NEXTSPACE-J Mail\n"];

  if ([self.attachments count] == 0) {
    [m appendString:textPart(self.body ?: @"")];
  } else {
    NSString *boundary = [NSString stringWithFormat:@"=_NSJ_%08x%08x", arc4random(), arc4random()];
    [m appendFormat:@"Content-Type: multipart/mixed; boundary=\"%@\"\n\n", boundary];
    [m appendString:@"This is a message in MIME format.\n"];
    [m appendFormat:@"\n--%@\n%@", boundary, textPart(self.body ?: @"")];
    for (id a in self.attachments) {
      NSString *name = [a filename] ?: @"attachment";
      NSString *type = [[a contentType] length] ? oneLine([a contentType]) : mimeTypeOf(name);
      [m appendFormat:@"\n--%@\n", boundary];
      [m appendFormat:@"Content-Type: %@\n", type];
      [m appendString:@"Content-Transfer-Encoding: base64\n"];
      [m appendFormat:@"Content-Disposition: attachment;\n %@\n\n", filenameParameters(name)];
      [m appendString:base64Lines([a data] ?: [NSData data])];
      [m appendString:@"\n"];
    }
    [m appendFormat:@"\n--%@--\n", boundary];
  }
  return [m dataUsingEncoding:NSUTF8StringEncoding];
}

- (void) sendWith: (MLAccount *)account done: (void (^)(NSString *, NSData *))done
{
  // never send to only some of them
  for (NSString *list in @[self.to ?: @"", self.cc ?: @"", self.bcc ?: @""]) {
    NSString *bad = nil;
    if ([MLOutgoing addressesIn:list bad:&bad] == nil) {
      if (done) done([NSString stringWithFormat:_(@"\u201C%@\u201D is not a mail address."), bad], nil);
      return;
    }
  }
  MLSMTPSession *s = [[MLSMTPSession alloc] init];
  [s send:[self dataFrom:account] to:[self recipients] account:account done:done];
}

@end
