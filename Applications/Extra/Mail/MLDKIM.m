/*
  MLDKIM.m
  Mail: checking DKIM signatures (RFC 6376; rsa-sha256, rsa-sha1 and
  ed25519-sha256 of RFC 8463). The keys are TXT records in the DNS
  (selector._domainkey.domain).

  For tests, NSJ_DKIM_KEYS names a file of lines
  "selector._domainkey.domain TXT-text" used instead of the DNS.
*/

#import "MLDKIM.h"
#include <string.h>
#include <netinet/in.h>
#include <arpa/nameser.h>
#include <resolv.h>
#include <netdb.h>
#include <openssl/evp.h>
#include <openssl/sha.h>
#include <openssl/x509.h>

@implementation MLDKIMResult
@end


// --- bytes -----------------------------------------------------------------

static BOOL isWSP(unsigned char c) { return c == ' ' || c == '\t'; }

// the message with every line ending CRLF
static NSData *withCRLF(NSData *raw)
{
  const unsigned char *b = [raw bytes];
  NSUInteger n = [raw length];
  NSMutableData *out = [NSMutableData dataWithCapacity:n + n / 30];

  for (NSUInteger i = 0; i < n; i++) {
    if (b[i] == '\n' && (i == 0 || b[i - 1] != '\r')) {
      [out appendBytes:"\r\n" length:2];
    } else if (b[i] == '\r' && (i + 1 >= n || b[i + 1] != '\n')) {
      [out appendBytes:"\r\n" length:2];
    } else {
      [out appendBytes:b + i length:1];
    }
  }
  return out;
}

// A header field: its name (lower case) and its bytes, folding and the
// final CRLF included.
@interface MLField : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSData *raw;
@property (nonatomic) BOOL used;
@end
@implementation MLField
@end

static NSArray *splitHeader(NSData *msg, NSData **body)
{
  const unsigned char *b = [msg bytes];
  NSUInteger n = [msg length], i = 0;
  NSMutableArray *fields = [NSMutableArray array];

  *body = [NSData data];
  while (i < n) {
    NSUInteger start = i;
    if (i + 1 < n && b[i] == '\r' && b[i + 1] == '\n') {   // the empty line
      *body = [msg subdataWithRange:NSMakeRange(i + 2, n - i - 2)];
      break;
    }
    // to the end of the field: a CRLF not followed by WSP
    while (i < n) {
      if (b[i] == '\r' && i + 1 < n && b[i + 1] == '\n') {
        i += 2;
        if (i >= n || !isWSP(b[i])) break;
      } else {
        i++;
      }
    }
    NSData *raw = [msg subdataWithRange:NSMakeRange(start, i - start)];
    const unsigned char *r = [raw bytes];
    NSUInteger colon = 0;
    while (colon < [raw length] && r[colon] != ':') colon++;
    if (colon < [raw length]) {
      NSString *name = [[NSString alloc] initWithBytes:r length:colon encoding:NSASCIIStringEncoding];
      MLField *f = [MLField new];
      f.name = [[name stringByTrimmingCharactersInSet:
                        [NSCharacterSet whitespaceCharacterSet]] lowercaseString];
      f.raw = raw;
      [fields addObject:f];
    }
  }
  return fields;
}

// relaxed header canonicalization: "name:value\r\n", the value unfolded,
// white space runs made one space, none at the ends
static NSData *relaxedHeader(NSData *raw)
{
  const unsigned char *r = [raw bytes];
  NSUInteger n = [raw length], colon = 0;
  NSMutableData *out = [NSMutableData data];
  BOOL space = NO, started = NO;

  while (colon < n && r[colon] != ':') colon++;
  for (NSUInteger i = 0; i < colon; i++) {
    unsigned char c = r[i];
    if (isWSP(c)) continue;
    if (c >= 'A' && c <= 'Z') c += 32;
    [out appendBytes:&c length:1];
  }
  [out appendBytes:":" length:1];
  for (NSUInteger i = colon + 1; i < n; i++) {
    unsigned char c = r[i];
    if (c == '\r' || c == '\n') continue;
    if (isWSP(c)) {
      space = started;
      continue;
    }
    if (space) {
      [out appendBytes:" " length:1];
      space = NO;
    }
    [out appendBytes:&c length:1];
    started = YES;
  }
  [out appendBytes:"\r\n" length:2];
  return out;
}

static NSData *canonHeader(NSData *raw, BOOL relaxed)
{
  return relaxed ? relaxedHeader(raw) : raw;
}

static NSData *canonBody(NSData *body, BOOL relaxed)
{
  const unsigned char *b = [body bytes];
  NSUInteger n = [body length];
  NSMutableData *out = [NSMutableData dataWithCapacity:n];

  if (relaxed) {
    NSUInteger i = 0;
    while (i < n) {
      NSUInteger e = i;
      while (e < n && !(b[e] == '\r' && e + 1 < n && b[e + 1] == '\n')) e++;
      // the line [i, e): runs of WSP to one space, none at the end
      NSUInteger end = e;
      while (end > i && isWSP(b[end - 1])) end--;
      BOOL space = NO;
      for (NSUInteger k = i; k < end; k++) {
        if (isWSP(b[k])) {
          space = YES;
          continue;
        }
        if (space) {
          [out appendBytes:" " length:1];
          space = NO;
        }
        [out appendBytes:b + k length:1];
      }
      if (e < n) {
        [out appendBytes:"\r\n" length:2];
        i = e + 2;
      } else {
        if (end > i) [out appendBytes:"\r\n" length:2];  // a last line without CRLF
        i = e;
      }
    }
  } else {
    [out appendData:body];
    if (n > 0 && !(n >= 2 && b[n - 2] == '\r' && b[n - 1] == '\n')) {
      [out appendBytes:"\r\n" length:2];
    }
  }
  // no empty lines at the end
  while ([out length] >= 4 &&
         memcmp((const char *)[out bytes] + [out length] - 4, "\r\n\r\n", 4) == 0) {
    [out setLength:[out length] - 2];
  }
  if (relaxed) {
    if ([out length] == 2 && memcmp([out bytes], "\r\n", 2) == 0) [out setLength:0];
  } else if ([out length] == 0) {
    [out appendBytes:"\r\n" length:2];
  }
  return out;
}

// the tags of a DKIM-Signature or a key record: tag -> value (white space
// out of b, bh and p; trimmed otherwise)
static NSDictionary *tagList(NSString *s)
{
  NSMutableDictionary *tags = [NSMutableDictionary dictionary];
  NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];

  for (NSString *part in [s componentsSeparatedByString:@";"]) {
    NSRange eq = [part rangeOfString:@"="];
    if (eq.location == NSNotFound) continue;
    NSString *tag = [[part substringToIndex:eq.location] stringByTrimmingCharactersInSet:ws];
    NSString *value = [[part substringFromIndex:eq.location + 1] stringByTrimmingCharactersInSet:ws];
    if ([tag isEqualToString:@"b"] || [tag isEqualToString:@"bh"] || [tag isEqualToString:@"p"]) {
      value = [[value componentsSeparatedByCharactersInSet:ws] componentsJoinedByString:@""];
    }
    if ([tag length] > 0 && [tags objectForKey:tag] == nil) {
      [tags setObject:value forKey:tag];
    }
  }
  return tags;
}

// the DKIM-Signature field with the value of b= taken out
static NSData *withoutSignature(NSData *raw)
{
  const unsigned char *r = [raw bytes];
  NSUInteger n = [raw length], i = 0;
  NSMutableData *out = [NSMutableData dataWithCapacity:n];

  while (i < n && r[i] != ':') i++;
  i++;
  [out appendBytes:r length:MIN(i, n)];
  while (i < n) {
    NSUInteger end = i;
    while (end < n && r[end] != ';') end++;
    // the tag of [i, end)
    NSUInteger t = i, eq;
    while (t < end && (isWSP(r[t]) || r[t] == '\r' || r[t] == '\n')) t++;
    eq = t;
    while (eq < end && r[eq] != '=') eq++;
    NSUInteger te = eq;
    while (te > t && (isWSP(r[te - 1]) || r[te - 1] == '\r' || r[te - 1] == '\n')) te--;
    if (eq < end && te - t == 1 && r[t] == 'b') {
      [out appendBytes:r + i length:eq + 1 - i];     // "  b=" kept, the value not
      // keep the CRLF that ends the field
      if (end == n && n >= 2 && r[n - 2] == '\r') [out appendBytes:"\r\n" length:2];
    } else {
      [out appendBytes:r + i length:end - i];
    }
    if (end < n) [out appendBytes:";" length:1];
    i = end + 1;
  }
  return out;
}


// --- keys --------------------------------------------------------------------

static NSArray *txtRecords(NSString *name, BOOL *temporary)
{
  NSString *testFile = [[[NSProcessInfo processInfo] environment] objectForKey:@"NSJ_DKIM_KEYS"];
  NSMutableArray *records = [NSMutableArray array];

  *temporary = NO;
  if (testFile != nil) {
    NSString *all = [NSString stringWithContentsOfFile:testFile encoding:NSUTF8StringEncoding error:NULL];
    for (NSString *line in [all componentsSeparatedByString:@"\n"]) {
      NSRange sp = [line rangeOfString:@" "];
      if (sp.location != NSNotFound &&
          [[line substringToIndex:sp.location] caseInsensitiveCompare:name] == NSOrderedSame) {
        [records addObject:[line substringFromIndex:sp.location + 1]];
      }
    }
    return records;
  }

  struct __res_state rs;
  // (the largest DNS message: a key does not fit in 8 KB for some)
  static const int answerSize = 65536;
  unsigned char *answer = malloc(answerSize);
  int len;

  if (answer == NULL) {
    *temporary = YES;
    return records;
  }

  memset(&rs, 0, sizeof(rs));
  if (res_ninit(&rs) != 0) {
    *temporary = YES;
    free(answer);
    return records;
  }
  len = res_nquery(&rs, [name UTF8String], ns_c_in, ns_t_txt, answer, answerSize);
  if (len < 0) {
    // no such name: no key; other errors: try again later
    *temporary = (rs.res_h_errno == TRY_AGAIN || rs.res_h_errno == NO_RECOVERY);
    res_nclose(&rs);
    free(answer);
    return records;
  }
  // a cut answer: res_nquery gives the length it should have had (more
  // than the buffer: ns_initparse read past it)
  if (len > answerSize) {
    *temporary = YES;
    res_nclose(&rs);
    free(answer);
    return records;
  }
  ns_msg msg;
  if (ns_initparse(answer, len, &msg) == 0) {
    int count = ns_msg_count(msg, ns_s_an);
    for (int i = 0; i < count; i++) {
      ns_rr rr;
      if (ns_parserr(&msg, ns_s_an, i, &rr) != 0 || ns_rr_type(rr) != ns_t_txt) continue;
      const unsigned char *d = ns_rr_rdata(rr);
      int dl = ns_rr_rdlen(rr), k = 0;
      NSMutableData *txt = [NSMutableData data];
      while (k < dl) {           // character-strings, each with its length first
        int l = d[k++];
        if (k + l > dl) break;
        [txt appendBytes:d + k length:l];
        k += l;
      }
      NSString *s = [[NSString alloc] initWithData:txt encoding:NSUTF8StringEncoding];
      if (s) [records addObject:s];
    }
  }
  res_nclose(&rs);
  free(answer);
  return records;
}

static NSData *base64(NSString *s)
{
  return [[NSData alloc] initWithBase64EncodedString:s
                                             options:NSDataBase64DecodingIgnoreUnknownCharacters];
}

static NSString *b64String(const unsigned char *b, NSUInteger n)
{
  return [[NSData dataWithBytes:b length:n] base64EncodedStringWithOptions:0];
}


// --- verifying ---------------------------------------------------------------

static MLDKIMResult *verifyOne(MLField *sigField, NSArray *fields, NSData *body,
                               NSMutableDictionary *keyCache, NSDate *arrived)
{
  MLDKIMResult *res = [MLDKIMResult new];
  NSString *value;
  NSDictionary *tags;
  const unsigned char *r = [sigField.raw bytes];
  NSUInteger colon = 0;

  while (colon < [sigField.raw length] && r[colon] != ':') colon++;
  value = [[NSString alloc] initWithData:[sigField.raw subdataWithRange:
                                             NSMakeRange(colon + 1, [sigField.raw length] - colon - 1)]
                                encoding:NSUTF8StringEncoding];
  tags = tagList(value ?: @"");
  res.domain = [[tags objectForKey:@"d"] lowercaseString];
  res.selector = [tags objectForKey:@"s"];
  res.algorithm = [[tags objectForKey:@"a"] lowercaseString];
  res.status = MLDKIMPermError;

  if (![[tags objectForKey:@"v"] isEqualToString:@"1"] || res.domain == nil || res.selector == nil ||
      res.algorithm == nil || [tags objectForKey:@"b"] == nil || [tags objectForKey:@"bh"] == nil ||
      [tags objectForKey:@"h"] == nil) {
    res.reason = @"bad signature header";
    return res;
  }

  // the signature's times (t= when signed, x= until when): numbers, x
  // after t (RFC 6376 3.5)
  long long signedAt = -1, expires = -1;
  for (NSString *k in @[@"t", @"x"]) {
    NSString *v = [[tags objectForKey:k] stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (v == nil) continue;
    if ([v length] == 0 || [v length] > 12 ||
        [v rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location != NSNotFound) {
      res.reason = @"bad signature header";
      return res;
    }
    if ([k isEqualToString:@"t"]) signedAt = [v longLongValue]; else expires = [v longLongValue];
  }
  if (signedAt >= 0 && expires >= 0 && expires < signedAt) {
    res.reason = @"bad signature header";
    return res;
  }

  BOOL sha1 = [res.algorithm isEqualToString:@"rsa-sha1"];
  BOOL ed25519 = [res.algorithm isEqualToString:@"ed25519-sha256"];
  if (!sha1 && !ed25519 && ![res.algorithm isEqualToString:@"rsa-sha256"]) {
    res.reason = @"unsupported algorithm";
    return res;
  }
  const EVP_MD *md = sha1 ? EVP_sha1() : EVP_sha256();

  // canonicalization: header/body, "simple" when not given
  NSString *c = [[tags objectForKey:@"c"] lowercaseString] ?: @"simple/simple";
  NSArray *cs = [c componentsSeparatedByString:@"/"];
  BOOL relaxedHeaders = [[cs objectAtIndex:0] isEqualToString:@"relaxed"];
  BOOL relaxedBody = [cs count] > 1 && [[cs objectAtIndex:1] isEqualToString:@"relaxed"];

  // the From field must be signed
  NSArray *signedNames = [[tags objectForKey:@"h"] componentsSeparatedByString:@":"];
  NSMutableArray *names = [NSMutableArray array];
  for (NSString *h in signedNames) {
    [names addObject:[[h stringByTrimmingCharactersInSet:
                           [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString]];
  }
  if (![names containsObject:@"from"]) {
    res.reason = @"From not signed";
    return res;
  }

  // the body hash
  NSData *cb = canonBody(body, relaxedBody);
  NSString *l = [tags objectForKey:@"l"];
  if (l != nil) {
    unsigned long long limit = strtoull([l UTF8String], NULL, 10);
    if (limit > [cb length]) {
      res.status = MLDKIMFail;
      res.reason = @"body shorter than signed";
      return res;
    }
    // what comes after the signed part can be anything (added on the way)
    res.partial = limit < [cb length];
    cb = [cb subdataWithRange:NSMakeRange(0, (NSUInteger)limit)];
  }
  res.subjectUnsigned = ![names containsObject:@"subject"];
  unsigned char hash[EVP_MAX_MD_SIZE];
  unsigned int hlen = 0;
  EVP_Digest([cb bytes], [cb length], hash, &hlen, md, NULL);
  if (![b64String(hash, hlen) isEqualToString:[tags objectForKey:@"bh"]]) {
    res.status = MLDKIMFail;
    res.reason = @"body changed";
    return res;
  }

  // the signed header fields, each from the bottom up, then the signature
  NSMutableData *signedData = [NSMutableData data];
  for (MLField *f in fields) f.used = NO;
  for (NSString *name in names) {
    for (NSInteger k = (NSInteger)[fields count] - 1; k >= 0; k--) {
      MLField *f = [fields objectAtIndex:k];
      if (!f.used && f != sigField && [f.name isEqualToString:name]) {
        f.used = YES;
        [signedData appendData:canonHeader(f.raw, relaxedHeaders)];
        break;
      }
    }
  }
  NSData *own = canonHeader(withoutSignature(sigField.raw), relaxedHeaders);
  NSUInteger ol = [own length];
  if (ol >= 2 && memcmp((const char *)[own bytes] + ol - 2, "\r\n", 2) == 0) ol -= 2;
  [signedData appendBytes:[own bytes] length:ol];

  // the key
  NSString *keyName = [NSString stringWithFormat:@"%@._domainkey.%@", res.selector, res.domain];
  NSArray *records = [keyCache objectForKey:keyName];
  BOOL temporary = NO;
  if (records == nil) {
    records = txtRecords(keyName, &temporary);
    if (!temporary) [keyCache setObject:records forKey:keyName];
  }
  if (temporary) {
    res.status = MLDKIMTempError;
    res.reason = @"key lookup failed";
    return res;
  }
  NSDictionary *key = nil;
  for (NSString *rec in records) {
    NSDictionary *t = tagList(rec);
    if ([t objectForKey:@"p"] != nil) {
      key = t;
      break;
    }
  }
  // (the body was found unchanged above; the senders change their keys
  // and take the old ones away, so old messages end here)
  if (key == nil) {
    res.reason = @"no key";
    res.keyGone = YES;
    return res;
  }
  if ([[key objectForKey:@"p"] length] == 0) {
    res.reason = @"key revoked";
    res.keyGone = YES;
    return res;
  }
  NSString *k = [[key objectForKey:@"k"] lowercaseString] ?: @"rsa";
  if (([k isEqualToString:@"ed25519"]) != ed25519) {
    res.reason = @"key of another kind";
    return res;
  }

  NSData *p = base64([key objectForKey:@"p"]);
  NSData *sig = base64([tags objectForKey:@"b"]);
  EVP_PKEY *pkey = NULL;
  if (ed25519) {
    if ([p length] == 32) {
      pkey = EVP_PKEY_new_raw_public_key(EVP_PKEY_ED25519, NULL, [p bytes], 32);
    }
  } else {
    const unsigned char *d = [p bytes];
    pkey = d2i_PUBKEY(NULL, &d, (long)[p length]);
    if (pkey == NULL) {
      d = [p bytes];
      pkey = d2i_PublicKey(EVP_PKEY_RSA, NULL, &d, (long)[p length]);
    }
  }
  if (pkey == NULL) {
    res.reason = @"bad key";
    return res;
  }
  if (!ed25519 && EVP_PKEY_bits(pkey) < 1024) {
    EVP_PKEY_free(pkey);
    res.reason = @"key too short";
    return res;
  }

  EVP_MD_CTX *ctx = EVP_MD_CTX_new();
  int ok;
  if (ed25519) {
    unsigned char h[SHA256_DIGEST_LENGTH];
    SHA256([signedData bytes], [signedData length], h);
    ok = EVP_DigestVerifyInit(ctx, NULL, NULL, NULL, pkey) == 1 &&
         EVP_DigestVerify(ctx, [sig bytes], [sig length], h, sizeof(h)) == 1;
  } else {
    ok = EVP_DigestVerifyInit(ctx, NULL, md, NULL, pkey) == 1 &&
         EVP_DigestVerify(ctx, [sig bytes], [sig length], [signedData bytes], [signedData length]) == 1;
  }
  EVP_MD_CTX_free(ctx);
  EVP_PKEY_free(pkey);

  if (ok && sha1) {
    // RFC 8301: rsa-sha1 is not to be taken as valid (it can be forged)
    res.status = MLDKIMPermError;
    res.reason = @"weak hash (SHA-1)";
  } else if (ok && expires >= 0 && arrived != nil && [arrived timeIntervalSince1970] > (double)expires) {
    // a good signature, but sent again after its time (the server's clock)
    res.status = MLDKIMPermError;
    res.reason = @"signature expired";
    res.expired = YES;
  } else if (ok) {
    res.status = MLDKIMPass;
    res.reason = nil;
  } else {
    res.status = MLDKIMFail;
    res.reason = @"signature mismatch";
  }
  return res;
}

@implementation MLDKIM

+ (NSArray *) verifyMessage: (NSData *)raw
{
  return [self verifyMessage:raw arrived:nil];
}

+ (NSArray *) verifyMessage: (NSData *)raw arrived: (NSDate *)arrived
{
  NSData *body = nil;
  NSArray *fields = splitHeader(withCRLF(raw), &body);
  NSMutableArray *results = [NSMutableArray array];
  NSMutableDictionary *keyCache = [NSMutableDictionary dictionary];

  for (MLField *f in fields) {
    if ([f.name isEqualToString:@"dkim-signature"] && [results count] < 5) {
      [results addObject:verifyOne(f, fields, body, keyCache, arrived)];
    }
  }
  return results;
}

+ (NSString *) organizationalDomain: (NSString *)domain
{
  NSArray *labels = [[domain lowercaseString] componentsSeparatedByString:@"."];
  NSUInteger n = [labels count];
  static NSSet *second = nil;

  if (second == nil) {
    second = [NSSet setWithObjects:@"co", @"or", @"ne", @"ac", @"go", @"ed", @"lg", @"gr", @"ad",
                    @"com", @"net", @"org", @"gov", @"edu", @"ltd", @"plc", @"me", nil];
  }
  if (n <= 2) return [domain lowercaseString];
  NSUInteger keep = 2;
  if ([[labels lastObject] length] == 2 && [second containsObject:[labels objectAtIndex:n - 2]]) {
    keep = 3;   // example.co.jp, example.com.au
  }
  return [[labels subarrayWithRange:NSMakeRange(n - keep, keep)] componentsJoinedByString:@"."];
}

+ (BOOL) domain: (NSString *)signer alignsWith: (NSString *)fromDomain
{
  if (signer == nil || fromDomain == nil) return NO;
  return [[self organizationalDomain:signer] isEqualToString:[self organizationalDomain:fromDomain]];
}

@end
