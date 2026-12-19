/*
  MLMessage.m
  Mail: a message read from its raw bytes.
*/

#import "MLMessage.h"
#import <Pantomime/CWMessage.h>
#import <Pantomime/CWPart.h>
#import <Pantomime/CWMIMEMultipart.h>
#import <Pantomime/CWInternetAddress.h>
#import <Pantomime/CWMIMEUtility.h>
#import <Pantomime/NSString+Extensions.h>

@implementation MLAttachment
@end

@interface MLMessage ()
{
  NSArray *_fields;    // @[name (lower case), value] in order
  NSMutableString *_plain;
  NSString *_visiblePlain;
  NSMutableString *_htmlText;
  NSMutableArray *_attachments;
}
@end

@implementation MLMessage

// LF line ends (what Pantomime parses)
static NSData *withLF(NSData *raw)
{
  const unsigned char *b = [raw bytes];
  NSUInteger n = [raw length];
  NSMutableData *out = [NSMutableData dataWithCapacity:n];
  NSUInteger start = 0;

  for (NSUInteger i = 0; i < n; i++) {
    if (b[i] == '\r' && i + 1 < n && b[i + 1] == '\n') {
      [out appendBytes:b + start length:i - start];
      start = i + 1;
    }
  }
  [out appendBytes:b + start length:n - start];
  return out;
}

static NSArray *headerFields(NSData *lf)
{
  const char *b = [lf bytes];
  NSUInteger n = [lf length], i = 0;
  NSMutableArray *fields = [NSMutableArray array];

  while (i < n && b[i] != '\n') {
    NSUInteger start = i;
    while (i < n) {
      if (b[i] == '\n') {
        i++;
        if (i >= n || (b[i] != ' ' && b[i] != '\t')) break;
      } else {
        i++;
      }
    }
    NSData *d = [lf subdataWithRange:NSMakeRange(start, i - start)];
    NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    if (s == nil) s = [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
    NSRange colon = [s rangeOfString:@":"];
    if (colon.location == NSNotFound) continue;
    NSString *name = [[[s substringToIndex:colon.location] stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceCharacterSet]] lowercaseString];
    NSString *value = [s substringFromIndex:colon.location + 1];
    // unfold
    value = [[value componentsSeparatedByCharactersInSet:
                      [NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@""];
    value = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    [fields addObject:@[name, value]];
  }
  return fields;
}

+ (NSString *) decodedHeader: (NSString *)value
{
  if ([value rangeOfString:@"=?"].location == NSNotFound) return value;
  NSString *d = [CWMIMEUtility decodeHeader:[value dataUsingEncoding:NSUTF8StringEncoding]
                                    charset:nil];
  return d ?: value;
}

+ (NSString *) domainOfAddress: (NSString *)address
{
  NSRange at = [address rangeOfString:@"@" options:NSBackwardsSearch];
  if (at.location == NSNotFound) return nil;
  NSString *d = [[address substringFromIndex:at.location + 1] lowercaseString];
  d = [d stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" >.\t"]];
  return [d length] > 0 ? d : nil;
}

- (NSArray *) headerValues: (NSString *)name
{
  NSMutableArray *values = [NSMutableArray array];
  NSString *n = [name lowercaseString];
  for (NSArray *f in _fields) {
    if ([[f objectAtIndex:0] isEqualToString:n]) [values addObject:[f objectAtIndex:1]];
  }
  return values;
}

static NSString *textOfPart(CWPart *p)
{
  id c = [p content];
  if ([c isKindOfClass:[NSString class]]) return c;
  if (![c isKindOfClass:[NSData class]]) return nil;
  NSString *charset = [p charset];
  NSString *s = nil;
  if ([charset length] > 0) {
    s = [NSString stringWithData:c charset:[charset dataUsingEncoding:NSASCIIStringEncoding]];
  }
  if (s == nil) s = [[NSString alloc] initWithData:c encoding:NSUTF8StringEncoding];
  if (s == nil) s = [[NSString alloc] initWithData:c encoding:NSISO2022JPStringEncoding];
  if (s == nil) s = [[NSString alloc] initWithData:c encoding:NSShiftJISStringEncoding];
  if (s == nil) s = [[NSString alloc] initWithData:c encoding:NSISOLatin1StringEncoding];
  return s;
}

- (void) collect: (CWPart *)part alternative: (BOOL)inAlternative
{
  id c = [part content];

  if ([c isKindOfClass:[CWMIMEMultipart class]]) {
    BOOL alt = [part isMIMEType:@"multipart" subType:@"alternative"];
    for (NSUInteger i = 0; i < [c count]; i++) {
      [self collect:[c partAtIndex:i] alternative:alt];
    }
    return;
  }
  // no Content-Type: text/plain (RFC 2045 5.2; it was an attachment named
  // "attachment", the message looked empty)
  BOOL untyped = [[part contentType] length] == 0 && ![c isKindOfClass:[CWMessage class]];
  BOOL attached = [part contentDisposition] == PantomimeAttachmentDisposition ||
                  ([[part filename] length] > 0 && !untyped && ![part isMIMEType:@"text" subType:@"*"]);
  if (!attached && (untyped || [part isMIMEType:@"text" subType:@"plain"])) {
    NSString *t = textOfPart(part);
    if (t) {
      if ([_plain length] > 0 && !inAlternative) [_plain appendString:@"\n\n"];
      if (!inAlternative || [_plain length] == 0) [_plain appendString:t];
    }
    return;
  }
  if (!attached && [part isMIMEType:@"text" subType:@"html"]) {
    NSString *t = textOfPart(part);
    if (t) {
      if ([_htmlText length] > 0) [_htmlText appendString:@"<hr>"];
      [_htmlText appendString:t];
    }
    return;
  }
  // everything else is an attachment (a forwarded message too)
  MLAttachment *a = [MLAttachment new];
  a.contentType = [[part contentType] lowercaseString] ?: @"application/octet-stream";
  a.filename = [part filename];
  if ([a.filename length] == 0) {
    a.filename = [a.contentType isEqualToString:@"message/rfc822"] ? @"message.eml" : @"attachment";
  }
  NSString *cid = [[part contentID] stringByTrimmingCharactersInSet:
                    [NSCharacterSet characterSetWithCharactersInString:@"<> \t"]];
  if ([cid length] > 0) a.contentID = cid;
  if ([c isKindOfClass:[NSData class]]) a.data = c;
  else if ([c isKindOfClass:[CWMessage class]]) a.data = [(CWMessage *)c rawSource] ?: [(CWMessage *)c dataValue];
  else if ([c isKindOfClass:[NSString class]]) a.data = [c dataUsingEncoding:NSUTF8StringEncoding];
  [_attachments addObject:a];
}

+ (instancetype) messageWithData: (NSData *)raw
{
  // a message Pantomime can't read (an exception in its parser) is shown
  // as its source: the application quit, again on each start
  @try {
    return [[self alloc] initWithData:raw];
  } @catch (NSException *e) {
    NSLog(@"Mail: a message could not be read (%@: %@)", [e name], [e reason]);
    return [[self alloc] initUnreadable:raw];
  }
}

- (instancetype) initUnreadable: (NSData *)raw
{
  if ((self = [super init]) == nil) return nil;
  _raw = raw;
  NSData *lf = withLF(raw);
  _fields = headerFields(lf);
  NSString *from = [[self headerValues:@"From"] firstObject] ?: @"";
  NSRange lt = [from rangeOfString:@"<" options:NSBackwardsSearch];
  NSRange gt = [from rangeOfString:@">" options:NSBackwardsSearch];
  _fromAddress = (lt.location != NSNotFound && gt.location != NSNotFound && gt.location > lt.location)
    ? [from substringWithRange:NSMakeRange(lt.location + 1, gt.location - lt.location - 1)] : from;
  _fromName = @"";
  _fromDomain = [MLMessage domainOfAddress:_fromAddress];
  _subject = [MLMessage decodedHeader:[[self headerValues:@"Subject"] firstObject] ?: @""] ?: @"";
  _to = [[self headerValues:@"To"] componentsJoinedByString:@", "];
  _cc = [[self headerValues:@"Cc"] componentsJoinedByString:@", "];
  _replyToAddresses = @[];
  NSString *text = [[NSString alloc] initWithData:lf encoding:NSUTF8StringEncoding]
                   ?: [[NSString alloc] initWithData:lf encoding:NSISOLatin1StringEncoding];
  _plain = [NSMutableString stringWithFormat:@"%@\n\n%@",
            _(@"(Mail could not read this message: its source is shown.)"), text ?: @""];
  _htmlText = [NSMutableString string];
  _attachments = [NSMutableArray array];
  return self;
}

- (instancetype) initWithData: (NSData *)raw
{
  if ((self = [super init]) == nil) return nil;
  _raw = raw;
  NSData *lf = withLF(raw);
  _fields = headerFields(lf);
  _message = [[CWMessage alloc] initWithData:lf];

  CWInternetAddress *from = [_message from];
  _fromAddress = [from address] ?: @"";
  _fromName = [from personal] ?: @"";
  _fromDomain = [MLMessage domainOfAddress:_fromAddress];
  _subject = [_message subject] ?: @"";
  _date = [_message receivedDate];

  NSMutableArray *to = [NSMutableArray array], *cc = [NSMutableArray array];
  for (CWInternetAddress *a in [_message recipients]) {
    NSString *s = [a stringValue];
    if (s == nil) continue;
    if ([a type] == PantomimeCcRecipient) [cc addObject:s];
    else if ([a type] == PantomimeToRecipient) [to addObject:s];
  }
  _to = [to componentsJoinedByString:@", "];
  _cc = [cc componentsJoinedByString:@", "];

  NSMutableArray *replyTo = [NSMutableArray array];
  for (CWInternetAddress *a in [_message replyTo]) {
    if ([a address]) [replyTo addObject:[a address]];
  }
  _replyToAddresses = replyTo;

  _plain = [NSMutableString string];
  _htmlText = [NSMutableString string];
  _attachments = [NSMutableArray array];
  [self collect:_message alternative:NO];
  return self;
}

- (NSString *) plainText
{
  if ([_plain length] == 0) return nil;
  if (_visiblePlain == nil) _visiblePlain = [MLMessage visibleText:_plain];
  return _visiblePlain;
}

// letters that show nothing (or "?" when the font has no picture for them)
static BOOL invisible(unichar c)
{
  return c == 0x00AD || c == 0x034F || c == 0x061C || c == 0x115F || c == 0x1160 || c == 0x17B4 ||
         c == 0x17B5 || c == 0x180E || (c >= 0x200B && c <= 0x200F) || (c >= 0x202A && c <= 0x202E) ||
         (c >= 0x2060 && c <= 0x206F) || c == 0x3164 || c == 0xFEFF || c == 0xFFA0 ||
         (c >= 0xFE00 && c <= 0xFE0F);
}

static BOOL oddSpace(unichar c)
{
  return c == 0x00A0 || (c >= 0x2000 && c <= 0x200A) || c == 0x202F || c == 0x205F;
}

+ (void) makeVisible: (NSMutableAttributedString *)text
{
  NSMutableString *s = [text mutableString];
  for (NSInteger i = (NSInteger)[s length] - 1; i >= 0; i--) {
    unichar c = [s characterAtIndex:i];
    if (invisible(c)) [s deleteCharactersInRange:NSMakeRange(i, 1)];
    else if (oddSpace(c)) [s replaceCharactersInRange:NSMakeRange(i, 1) withString:@" "];
  }
  // blanks at the ends of lines, then at most one empty line
  NSUInteger i = 0;
  while (i < [s length]) {
    NSRange nl = [s rangeOfString:@"\n" options:0 range:NSMakeRange(i, [s length] - i)];
    NSUInteger end = nl.location == NSNotFound ? [s length] : nl.location;
    NSUInteger b = end;
    while (b > i && ([s characterAtIndex:b - 1] == ' ' || [s characterAtIndex:b - 1] == '\t')) b--;
    if (b < end) {
      [s deleteCharactersInRange:NSMakeRange(b, end - b)];
      end = b;
    }
    i = end + 1;
  }
  NSRange r;
  while ((r = [s rangeOfString:@"\n\n\n"]).location != NSNotFound) {
    [s deleteCharactersInRange:NSMakeRange(r.location, 1)];
  }
}

+ (NSString *) visibleText: (NSString *)text
{
  if (text == nil) return nil;
  NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:text];
  [self makeVisible:a];
  return [a string];
}
- (NSString *) html { return [_htmlText length] ? _htmlText : nil; }
- (NSArray *) attachments { return _attachments; }

@end
