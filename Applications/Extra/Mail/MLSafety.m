/*
  MLSafety.m
  Mail: signs that a message may be a fraud. Each check gives findings;
  the report's level is the worst of them. The checks only look at the
  message (and its DKIM result): nothing is sent anywhere.
*/

#import "MLSafety.h"
#import "MLMessage.h"
#import "MLDKIM.h"
#import "MLHTML.h"

@implementation MLFinding
@end

@implementation MLSafetyReport
@end

// Senders often imitated: words in a display name -> their domains
static NSArray *brands(void)
{
  static NSArray *list = nil;
  if (list == nil) {
    list = @[
      @[@[@"amazon", @"アマゾン"], @[@"amazon.co.jp", @"amazon.com", @"amazon.jp", @"amazonses.com"]],
      @[@[@"apple", @"icloud", @"アップル"], @[@"apple.com", @"icloud.com", @"me.com"]],
      @[@[@"google", @"gmail", @"グーグル"], @[@"google.com", @"gmail.com", @"youtube.com", @"google.co.jp"]],
      @[@[@"microsoft", @"outlook", @"office 365", @"マイクロソフト"],
        @[@"microsoft.com", @"outlook.com", @"live.com", @"office.com", @"hotmail.com", @"microsoftonline.com"]],
      @[@[@"rakuten", @"楽天"], @[@"rakuten.co.jp", @"rakuten.com", @"rakuten-card.co.jp", @"rakuten-bank.co.jp", @"rakuten-sec.co.jp"]],
      @[@[@"paypay"], @[@"paypay.ne.jp", @"paypay-card.co.jp", @"paypay-bank.co.jp"]],
      @[@[@"paypal", @"ペイパル"], @[@"paypal.com", @"paypal.jp"]],
      @[@[@"mercari", @"メルカリ"], @[@"mercari.com", @"mercari.jp"]],
      @[@[@"line"], @[@"line.me", @"linecorp.com", @"lycorp.co.jp", @"line-apps.com"]],
      @[@[@"ゆうちょ", @"japan post bank"], @[@"jp-bank.japanpost.jp", @"japanpost.jp"]],
      @[@[@"日本郵便", @"japan post"], @[@"japanpost.jp", @"post.japanpost.jp"]],
      @[@[@"ヤマト運輸", @"クロネコ", @"yamato"], @[@"kuronekoyamato.co.jp", @"yamato-hd.co.jp"]],
      @[@[@"佐川", @"sagawa"], @[@"sagawa-exp.co.jp"]],
      @[@[@"三井住友", @"smbc"], @[@"smbc.co.jp", @"smbc-card.com", @"vpass.ne.jp", @"smbcnikko.co.jp"]],
      @[@[@"三菱ufj", @"mufg"], @[@"mufg.jp"]],
      @[@[@"みずほ", @"mizuho"], @[@"mizuhobank.co.jp", @"mizuho-fg.co.jp", @"mizuho-sc.com"]],
      @[@[@"りそな", @"resona"], @[@"resonabank.co.jp", @"resona-gr.co.jp"]],
      @[@[@"イオン", @"aeon"], @[@"aeon.co.jp", @"aeon.com", @"aeonbank.co.jp", @"aeon.jp"]],
      @[@[@"jcb"], @[@"jcb.co.jp", @"jcb.jp", @"jcb.com"]],
      @[@[@"visa"], @[@"visa.co.jp", @"visa.com"]],
      @[@[@"american express", @"amex", @"アメックス"], @[@"americanexpress.com", @"aexp.com", @"americanexpress.co.jp"]],
      @[@[@"国税庁", @"e-tax"], @[@"nta.go.jp", @"e-tax.nta.go.jp"]],
      @[@[@"docomo", @"ドコモ"], @[@"docomo.ne.jp", @"nttdocomo.co.jp", @"docomo.co.jp"]],
      @[@[@"softbank", @"ソフトバンク"], @[@"softbank.jp", @"softbank.co.jp"]],
      @[@[@"kddi"], @[@"kddi.com", @"au.com", @"auone.jp"]],
      @[@[@"netflix"], @[@"netflix.com"]],
      @[@[@"えきねっと", @"eki-net"], @[@"eki-net.com", @"jreast.co.jp"]],
      @[@[@"東京電力", @"tepco"], @[@"tepco.co.jp"]],
      @[@[@"etc利用照会", @"etcマイレージ"], @[@"etc-meisai.jp", @"smile-etc.jp"]],
    ];
  }
  return list;
}

static NSString *org(NSString *domain)
{
  return domain ? [MLDKIM organizationalDomain:domain] : nil;
}

static BOOL sameOrg(NSString *a, NSString *b)
{
  return a != nil && b != nil && [org(a) isEqualToString:org(b)];
}

static BOOL inDomains(NSString *domain, NSArray *domains)
{
  for (NSString *d in domains) {
    if ([domain isEqualToString:d] || [domain hasSuffix:[@"." stringByAppendingString:d]]) return YES;
  }
  return NO;
}

static BOOL isIPAddress(NSString *host)
{
  if ([host hasPrefix:@"["]) return YES;
  NSCharacterSet *notIP = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789."] invertedSet];
  return [host length] > 0 && [host rangeOfCharacterFromSet:notIP].location == NSNotFound &&
         [[host componentsSeparatedByString:@"."] count] == 4;
}

// what a lookalike domain imitates: amaz0n -> amazon, rnercari -> mercari
/* The organizations whose servers may write the results of the checks of
   a message read from the IMAP server imapHost: its own, the mail servers
   of the same provider under another name (Gmail's mx.google.com), and the
   server of the top Received: line (written by the server that received
   the message, never by the sender; Gmail's has no name: "by 2002:a05:..."). */
static NSSet *receiverOrgs(NSString *imapHost, NSArray *received)
{
  static NSDictionary *aliases;
  if (aliases == nil)
    aliases = @{
      @"gmail.com": @[@"google.com"],
      @"googlemail.com": @[@"google.com"],
      @"me.com": @[@"icloud.com", @"apple.com"],
      @"mac.com": @[@"icloud.com", @"apple.com"],
      @"icloud.com": @[@"apple.com"],
      @"fastmail.com": @[@"messagingengine.com"],
    };
  NSMutableSet *orgs = [NSMutableSet set];
  NSString *o = org([imapHost lowercaseString]);
  if (o != nil) {
    [orgs addObject:o];
    [orgs addObjectsFromArray:aliases[o] ?: @[]];
  }
  NSString *top = [[received firstObject] lowercaseString], *byHost = nil;
  NSRange r = top ? [top rangeOfString:@"by "] : NSMakeRange(NSNotFound, 0);
  while (r.location != NSNotFound && r.location > 0 &&
         ![[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:[top characterAtIndex:r.location - 1]])
    r = [top rangeOfString:@"by " options:0 range:NSMakeRange(NSMaxRange(r), [top length] - NSMaxRange(r))];
  if (r.location != NSNotFound) {
    NSScanner *sc = [NSScanner scannerWithString:[top substringFromIndex:NSMaxRange(r)]];
    [sc scanUpToCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\r\n;()"] intoString:&byHost];
    if (byHost != nil && [byHost rangeOfString:@"."].location != NSNotFound &&
        !isIPAddress(byHost) && [byHost rangeOfString:@":"].location == NSNotFound && org(byHost) != nil)
      [orgs addObject:org(byHost)];
  }
  return orgs;
}

static NSString *unconfused(NSString *label)
{
  NSMutableString *s = [[label lowercaseString] mutableCopy];
  NSDictionary *map = @{@"0": @"o", @"1": @"l", @"3": @"e", @"4": @"a", @"5": @"s", @"7": @"t",
                        @"rn": @"m", @"vv": @"w", @"-": @""};
  for (NSString *k in map) {
    [s replaceOccurrencesOfString:k withString:[map objectForKey:k] options:0 range:NSMakeRange(0, [s length])];
  }
  return s;
}

static NSString *firstLabel(NSString *domain)
{
  return [[org(domain) componentsSeparatedByString:@"."] firstObject];
}

@implementation MLSafety

+ (NSArray *) URLsInText: (NSString *)text
{
  NSMutableArray *urls = [NSMutableArray array];
  NSCharacterSet *stop = [NSCharacterSet characterSetWithCharactersInString:
                            @" \t\r\n<>\"'）」』】、。，"];
  NSUInteger i = 0, n = [text length];

  while (i < n) {
    NSRange r = [text rangeOfString:@"http" options:NSCaseInsensitiveSearch range:NSMakeRange(i, n - i)];
    NSRange w = [text rangeOfString:@"www." options:NSCaseInsensitiveSearch range:NSMakeRange(i, n - i)];
    if (w.location != NSNotFound && (r.location == NSNotFound || w.location < r.location)) r = w;
    if (r.location == NSNotFound) break;
    if (r.location > 0) {   // inside a word: not a link
      unichar before = [text characterAtIndex:r.location - 1];
      if ([[NSCharacterSet alphanumericCharacterSet] characterIsMember:before] || before == '/' || before == '.') {
        i = NSMaxRange(r);
        continue;
      }
    }
    NSRange end = [text rangeOfCharacterFromSet:stop options:0
                                          range:NSMakeRange(r.location, n - r.location)];
    NSUInteger e = end.location == NSNotFound ? n : end.location;
    NSString *u = [text substringWithRange:NSMakeRange(r.location, e - r.location)];
    while ([u hasSuffix:@"."] || [u hasSuffix:@","] || [u hasSuffix:@")"]) {
      u = [u substringToIndex:[u length] - 1];
    }
    if ([MLHTML hostOfURL:u] != nil) [urls addObject:u];
    i = e;
  }
  return urls;
}

+ (MLSafetyReport *) reportOn: (MLMessage *)m dkim: (NSArray *)dkim links: (NSArray *)links
{
  return [self reportOn:m dkim:dkim links:links receiver:nil];
}

+ (MLSafetyReport *) reportOn: (MLMessage *)m dkim: (NSArray *)dkim links: (NSArray *)links
                     receiver: (NSString *)receiver
{
  NSMutableArray *findings = [NSMutableArray array];
  MLSafetyReport *report = [MLSafetyReport new];
  NSString *from = m.fromDomain;

  void (^add)(MLSafetyLevel, NSString *) = ^(MLSafetyLevel level, NSString *text) {
    for (MLFinding *f in findings) {
      if ([f.text isEqualToString:text]) return;
    }
    MLFinding *f = [MLFinding new];
    f.level = level;
    f.text = text;
    [findings addObject:f];
  };

  // --- the sender ---
  // (a second From: or Subject: line: programs show one or the other, and
  // the servers may check the one not shown)
  NSUInteger froms = [[m headerValues:@"From"] count], subjects = [[m headerValues:@"Subject"] count];
  if (froms != 1) {
    add(MLSafetyDanger, [NSString stringWithFormat:
        _(@"This message has %lu From: lines: the sender shown may not be the one that was checked."), (unsigned long)froms]);
  }
  if (subjects > 1) {
    add(MLSafetyWarning, [NSString stringWithFormat:
        _(@"This message has %lu Subject: lines: the subject shown may not be the one that was signed."), (unsigned long)subjects]);
  }
  NSString *name = [m.fromName lowercaseString];
  NSArray *brandDomains = nil;
  NSString *brandName = nil;
  for (NSArray *b in brands()) {
    if (inDomains(from, [b objectAtIndex:1])) {
      brandDomains = [b objectAtIndex:1];   // a real one
      brandName = nil;
      break;
    }
    for (NSString *word in [b objectAtIndex:0]) {
      // whole words for the latin ones ("line" isn't in "online")
      NSRange r = [name rangeOfString:word];
      if (r.location == NSNotFound) continue;
      BOOL latin = [word canBeConvertedToEncoding:NSASCIIStringEncoding];
      if (latin) {
        NSCharacterSet *letters = [NSCharacterSet letterCharacterSet];
        BOOL before = r.location > 0 && [letters characterIsMember:[name characterAtIndex:r.location - 1]];
        BOOL after = NSMaxRange(r) < [name length] && [letters characterIsMember:[name characterAtIndex:NSMaxRange(r)]];
        if (before || after) continue;
      }
      brandName = m.fromName;
      brandDomains = [b objectAtIndex:1];
    }
    if (brandName) break;
  }

  // an address in the display name that isn't the sender's
  NSString *nameAddress = [MLMessage domainOfAddress:m.fromName];
  if (nameAddress != nil && ![nameAddress isEqualToString:from] &&
      [m.fromName rangeOfString:@"@"].location != NSNotFound) {
    add(MLSafetyDanger, [NSString stringWithFormat:
        _(@"The sender's name shows the address of %@, but the mail comes from %@."), nameAddress, from]);
  }

  // a domain that looks like a known one
  if (from != nil && brandName == nil) {
    NSString *label = firstLabel(from);
    for (NSArray *b in brands()) {
      if (inDomains(from, [b objectAtIndex:1])) break;
      for (NSString *d in [b objectAtIndex:1]) {
        NSString *real = firstLabel(d);
        if ([real length] < 4) continue;
        if ([unconfused(label) isEqualToString:real] && ![label isEqualToString:real]) {
          add(MLSafetyDanger, [NSString stringWithFormat:
              _(@"The sender's domain %@ looks like %@ but is not."), from, d]);
        } else if ([label rangeOfString:real].location != NSNotFound && ![label isEqualToString:real]) {
          add(MLSafetyWarning, [NSString stringWithFormat:
              _(@"The sender's domain %@ contains the name %@ but does not belong to it."), from, real]);
        }
      }
    }
  }
  if (from != nil && [from rangeOfString:@"xn--"].location != NSNotFound) {
    add(MLSafetyWarning, [NSString stringWithFormat:
        _(@"The sender's domain uses international letters: %@ (letters that look alike can imitate another domain)."),
        // both: the letters look like a known name, the xn-- form shows it is not
        [NSString stringWithFormat:@"%@ = %@", [MLHTML unicodeHost:from], from]]);
  }

  // replies to another domain
  for (NSString *r in m.replyToAddresses) {
    NSString *d = [MLMessage domainOfAddress:r];
    if (d != nil && from != nil && !sameOrg(d, from)) {
      add(MLSafetyWarning, [NSString stringWithFormat:
          _(@"Replies go to another domain (%@) than the sender's."), d]);
    }
  }

  // --- signatures ---
  MLDKIMResult *aligned = nil, *other = nil, *failed = nil, *temp = nil, *perm = nil, *gone = nil;
  for (MLDKIMResult *r in dkim) {
    if (r.status == MLDKIMPass && [MLDKIM domain:r.domain alignsWith:from]) aligned = aligned ?: r;
    else if (r.status == MLDKIMPass) other = other ?: r;
    else if (r.status == MLDKIMFail) failed = failed ?: r;
    else if (r.status == MLDKIMTempError) temp = temp ?: r;
    else if (r.keyGone) gone = gone ?: r;
    else perm = perm ?: r;
  }
  // a key taken away (an old message): what the receiving server found
  // when it arrived, below
  BOOL goneDecided = NO;
  if (aligned != nil && aligned.partial) {
    report.signedBy = aligned.domain;
    add(MLSafetyWarning, [NSString stringWithFormat:
        _(@"Signed by %@ (DKIM), but only the start of the text: what comes after it may have been added on the way."), aligned.domain]);
  } else if (aligned != nil) {
    report.signedBy = aligned.domain;
    add(MLSafetyGood, [NSString stringWithFormat:_(@"Signed by %@ (DKIM): it was sent by them and not changed on the way."), aligned.domain]);
  } else if (failed != nil) {
    add(MLSafetyDanger, [NSString stringWithFormat:
        _(@"The signature of %@ (DKIM) does not match: the message was changed on the way, or the signature is false."), failed.domain]);
  } else if (other != nil) {
    add(MLSafetyInfo, [NSString stringWithFormat:
        _(@"Signed by %@ (DKIM), not by the sender's domain (a mailing service, perhaps)."), other.domain]);
  } else if (temp != nil) {
    add(MLSafetyInfo, _(@"The signature (DKIM) could not be checked now: the key could not be looked up."));
  } else if (gone != nil) {
    // (told with the receiving server's results, below)
  } else if (perm != nil && perm.expired) {
    add(MLSafetyWarning, [NSString stringWithFormat:
        _(@"The signature of %@ (DKIM) had expired when the message arrived: it may be an old message sent again."), perm.domain]);
  } else if (perm != nil) {
    add(MLSafetyWarning, [NSString stringWithFormat:_(@"The signature of %@ (DKIM) cannot be checked."), perm.domain]);
  } else if (brandDomains != nil && brandName == nil) {
    add(MLSafetyWarning, _(@"No signature (DKIM), though this sender signs its mail."));
  } else {
    add(MLSafetyInfo, _(@"No signature (DKIM)."));
  }

  if (aligned != nil && aligned.subjectUnsigned) {
    add(MLSafetyInfo, [NSString stringWithFormat:
        _(@"The subject is not covered by the signature of %@: it may have been changed on the way."), aligned.domain]);
  }

  report.dkim = aligned ? MLCheckPass : failed ? MLCheckFail : MLCheckNone;

  // a known name with an address that isn't theirs (only a warning when the
  // sender's own domain signed it: "Apple Valley Farm" may be real)
  if (brandName != nil && from != nil) {
    add(aligned ? MLSafetyWarning : MLSafetyDanger, [NSString stringWithFormat:
        _(@"The sender's name is \"%@\", but the address (%@) is not one of theirs."), brandName, from]);
  }

  // what the receiving server found (the top Authentication-Results)
  NSString *ar = [[m headerValues:@"Authentication-Results"] firstObject];
  if (ar != nil) {
    NSString *server = [[[ar componentsSeparatedByString:@";"] firstObject]
                          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    // only the receiving server's: anyone can write this header, and when
    // the server adds none the sender's is the top one ("dmarc=pass" from
    // the sender made a forged mail look checked). Its name (authserv-id)
    // must be of the organization of the account's IMAP server or of the
    // server of the top Received: line (see receiverOrgs: the Received:
    // lines below the top one may be the sender's, it was the top 3). The
    // receiving server removes the forged ones with its own name (RFC 8601
    // 5), but not all do: only a hint.
    NSString *serverName = [[[server componentsSeparatedByCharactersInSet:
                               [NSCharacterSet whitespaceCharacterSet]] firstObject] lowercaseString];
    BOOL byReceiver = serverName != nil && org(serverName) != nil &&
      [receiverOrgs(receiver, [m headerValues:@"Received"]) containsObject:org(serverName)];
    if (!byReceiver) {
      add(MLSafetyInfo, [NSString stringWithFormat:
          _(@"The results of the checks (%@) were not written by the receiving server: not used."), server]);
      // (what failed is still told: a false "fail" harms only the sender)
      NSMutableString *t = [ar mutableCopy];
      for (NSString *ok in @[@"=pass", @"=Pass", @"=PASS"])
        [t replaceOccurrencesOfString:ok withString:@"=untrusted" options:0 range:NSMakeRange(0, [t length])];
      ar = t;
    }
  }
  if (ar != nil) {
    NSString *server = [[[ar componentsSeparatedByString:@";"] firstObject]
                          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSString *(^result)(NSString *) = ^NSString *(NSString *method) {
      NSRange r = [[ar lowercaseString] rangeOfString:[method stringByAppendingString:@"="]];
      if (r.location == NSNotFound) return nil;
      NSScanner *s = [NSScanner scannerWithString:[[ar lowercaseString] substringFromIndex:NSMaxRange(r)]];
      NSString *v = nil;
      [s scanCharactersFromSet:[NSCharacterSet lowercaseLetterCharacterSet] intoString:&v];
      return v;
    };
    NSString *dmarc = result(@"dmarc"), *spf = result(@"spf"), *dk = result(@"dkim");
    MLCheck (^mark)(NSString *) = ^MLCheck(NSString *v) {
      if (v == nil) return MLCheckUnknown;
      if ([v isEqualToString:@"pass"]) return MLCheckPass;
      if ([v isEqualToString:@"fail"]) return MLCheckFail;
      return MLCheckNone;
    };
    report.spf = mark(spf);
    report.dmarc = mark(dmarc);
    // no signature checked here (none, or no DNS): the server's word
    if (report.dkim == MLCheckNone && aligned == nil && failed == nil && other == nil && dk != nil &&
        mark(dk) != MLCheckUnknown && temp != nil)
      report.dkim = mark(dk);
    // the key of the signature taken away since: the server's check when
    // it arrived (only its own results: "pass" of another is not read
    // here), for the same domain (header.d= or header.i=)
    if (gone != nil && aligned == nil && failed == nil && other == nil && temp == nil) {
      NSString *lower = [ar lowercaseString];
      NSString *domain = [gone.domain lowercaseString];
      NSUInteger at = 0;
      while (!goneDecided && at < [lower length]) {
        NSRange r = [lower rangeOfString:@"dkim=pass" options:0 range:NSMakeRange(at, [lower length] - at)];
        if (r.location == NSNotFound) break;
        NSRange end = [lower rangeOfString:@";" options:0 range:NSMakeRange(NSMaxRange(r), [lower length] - NSMaxRange(r))];
        NSString *clause = [lower substringWithRange:NSMakeRange(NSMaxRange(r),
                             (end.location == NSNotFound ? [lower length] : end.location) - NSMaxRange(r))];
        for (NSString *w in [clause componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
          NSString *d = nil;
          if ([w hasPrefix:@"header.d="]) d = [w substringFromIndex:9];
          else if ([w hasPrefix:@"header.i="]) {
            NSRange a = [w rangeOfString:@"@" options:NSBackwardsSearch];
            if (a.location != NSNotFound) d = [w substringFromIndex:NSMaxRange(a)];
          }
          if ([d isEqualToString:domain]) goneDecided = YES;
        }
        at = NSMaxRange(r);
      }
      if (goneDecided) {
        report.dkim = MLCheckPass;
        if ([MLDKIM domain:gone.domain alignsWith:from]) report.signedBy = gone.domain;
        add(MLSafetyGood, [NSString stringWithFormat:
            _(@"The key of the signature of %@ (DKIM) has been taken away since (an old message): the receiving server (%@) checked it when it arrived (pass)."),
            gone.domain, server]);
      }
    }
    if ([dmarc isEqualToString:@"fail"]) {
      add(MLSafetyDanger, [NSString stringWithFormat:
          _(@"The receiving server (%@) found that the sender's domain did not send it (DMARC fail)."), server]);
    } else if ([spf isEqualToString:@"fail"]) {
      add(MLSafetyWarning, [NSString stringWithFormat:
          _(@"The receiving server (%@) found it came from a server the sender's domain does not use (SPF fail)."), server]);
    } else if ([spf isEqualToString:@"softfail"]) {
      add(MLSafetyInfo, [NSString stringWithFormat:
          _(@"The receiving server (%@): the sending server is not known to the sender's domain (SPF softfail)."), server]);
    }
    if ([dk isEqualToString:@"fail"] && failed == nil && aligned == nil) {
      add(MLSafetyWarning, [NSString stringWithFormat:
          _(@"The receiving server (%@) found that the signature (DKIM) does not match."), server]);
    }
    // the domain the server checked (header.from=) must be the sender's
    // organization (Gmail writes the organizational domain: header.from=
    // claude.com for no-reply@email.claude.com, which DMARC passes too)
    NSString *checked = nil;
    {
      NSString *lower = [ar lowercaseString];
      NSRange d = [lower rangeOfString:@"dmarc="];
      NSRange h = d.location == NSNotFound ? d :
        [lower rangeOfString:@"header.from=" options:0 range:NSMakeRange(d.location, [lower length] - d.location)];
      if (h.location != NSNotFound) {
        NSScanner *s = [NSScanner scannerWithString:[lower substringFromIndex:NSMaxRange(h)]];
        [s scanUpToCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@" \t;)"] intoString:&checked];
      }
    }
    if ([dmarc isEqualToString:@"pass"] && checked != nil && from != nil && !sameOrg(checked, from)) {
      add(MLSafetyDanger, [NSString stringWithFormat:
          _(@"The receiving server (%@) checked %@, but the sender shown is %@."), server, checked, from]);
    } else if ([dmarc isEqualToString:@"pass"] && aligned == nil && froms == 1) {
      add(MLSafetyGood, [NSString stringWithFormat:
          _(@"The receiving server (%@) found that the sender's domain sent it (DMARC pass)."), server]);
    }
  }

  if (gone != nil && !goneDecided && aligned == nil && failed == nil && other == nil && temp == nil) {
    add(MLSafetyWarning, [NSString stringWithFormat:
        _(@"The key of the signature of %@ (DKIM) has been taken away: it cannot be checked now (an old message, perhaps)."),
        gone.domain]);
  }

  // --- links ---
  NSMutableArray *all = [NSMutableArray arrayWithArray:links ?: @[]];
  for (NSString *u in [self URLsInText:m.plainText ?: @""]) {
    MLLink *l = [MLLink new];
    l.text = u;
    l.href = u;
    [all addObject:l];
  }
  static NSSet *shorteners = nil;
  if (shorteners == nil) {
    shorteners = [NSSet setWithObjects:@"bit.ly", @"t.co", @"tinyurl.com", @"goo.gl", @"is.gd",
                    @"ow.ly", @"buff.ly", @"rebrand.ly", @"cutt.ly", @"shorturl.at", @"t.ly",
                    @"x.gd", @"tiny.cc", @"rb.gy", @"v.gd", @"qr.paps.jp", @"00m.in", nil];
  }
  for (MLLink *l in all) {
    NSString *href = [l.href lowercaseString];
    if ([href hasPrefix:@"mailto:"] || [href hasPrefix:@"tel:"]) continue;
    NSString *host = [MLHTML hostOfURL:l.href];
    if (host == nil) continue;
    NSString *shownHost = [MLHTML hostOfURL:l.text];
    if (shownHost == nil) {
      // the text is a bare domain ("www.example.com", "example.co.jp")
      NSString *t = [[l.text lowercaseString] stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];
      if ([t rangeOfString:@" "].location == NSNotFound && [t rangeOfString:@"."].location != NSNotFound &&
          [t canBeConvertedToEncoding:NSASCIIStringEncoding] && [t length] < 80 &&
          [[[t componentsSeparatedByString:@"."] lastObject] length] >= 2) {
        shownHost = [MLHTML hostOfURL:[@"http://" stringByAppendingString:t]];
      }
    }
    if (shownHost != nil && !sameOrg(shownHost, host) && !isIPAddress(shownHost)) {
      add(MLSafetyDanger, [NSString stringWithFormat:
          _(@"A link shows %@ but goes to %@."), shownHost, host]);
    }
    if (isIPAddress(host)) {
      add(MLSafetyDanger, [NSString stringWithFormat:_(@"A link goes to a numeric address (%@), not to a named site."), host]);
    }
    if ([shorteners containsObject:host]) {
      add(MLSafetyWarning, [NSString stringWithFormat:_(@"A link goes through a short URL service (%@), which hides where it goes."), host]);
    }
    if ([[MLHTML hostOfURL:l.href] isEqualToString:host] &&
        [[l.href lowercaseString] rangeOfString:@"xn--"].location != NSNotFound) {
      add(MLSafetyWarning, [NSString stringWithFormat:
          _(@"A link goes to a domain with international letters: %@."),
          [NSString stringWithFormat:@"%@ = %@", host,
                    [[[NSURL URLWithString:l.href] host] lowercaseString] ?: @"xn--"]]);
    }
    if ([l.href rangeOfString:@"@"].location != NSNotFound && [href hasPrefix:@"http"]) {
      NSString *before = [[[l.href componentsSeparatedByString:@"@"] firstObject] lowercaseString];
      if ([before rangeOfString:@"/"].location != NSNotFound &&
          [[before componentsSeparatedByString:@"/"] count] <= 3) {
        add(MLSafetyDanger, [NSString stringWithFormat:_(@"A link hides where it goes with an @ (it goes to %@)."), host]);
      }
    }
  }

  // --- words ---
  NSString *text = [[MLMessage visibleText:[NSString stringWithFormat:@"%@\n%@\n%@", m.subject ?: @"",
                      m.plainText ?: @"", m.html ?: @""]] lowercaseString];
  NSArray *urgent = @[@"停止", @"凍結", @"利用制限", @"ロック", @"至急", @"緊急", @"24時間以内",
                      @"48時間以内", @"本日中", @"本人確認", @"確認しない場合", @"永久に", @"削除されます",
                      @"パスワード", @"クレジットカード", @"カード情報", @"暗証番号", @"セキュリティコード",
                      @"支払い方法", @"未払い", @"不正アクセス", @"不審なログイン", @"当選",
                      @"suspended", @"locked", @"verify your account", @"urgent", @"within 24 hours",
                      @"confirm your identity", @"unusual activity", @"password", @"credit card",
                      @"payment method", @"unauthorized"];
  NSMutableArray *found = [NSMutableArray array];
  for (NSString *w in urgent) {
    if ([text rangeOfString:w].location != NSNotFound) [found addObject:[NSString stringWithFormat:@"「%@」", w]];
  }
  if ([found count] >= 2) {
    add(MLSafetyWarning, [NSString stringWithFormat:
        _(@"Words that hurry you or ask for personal information: %@."), [found componentsJoinedByString:@""]]);
  }
  NSArray *payment = @[@"振込先", @"振込口座", @"口座が変わ", @"口座を変更", @"口座変更", @"送金先",
                       @"new bank account", @"bank details have changed", @"updated bank details"];
  for (NSString *w in payment) {
    if ([text rangeOfString:w].location != NSNotFound) {
      add(MLSafetyWarning, _(@"It tells of a new account to pay to: check it by telephone or another way before you pay."));
      break;
    }
  }

  // --- attachments ---
  static NSSet *programs = nil, *macros = nil, *archives = nil;
  if (programs == nil) {
    programs = [NSSet setWithObjects:@"exe", @"scr", @"com", @"bat", @"cmd", @"js", @"jse", @"vbs",
                  @"vbe", @"jar", @"msi", @"ps1", @"lnk", @"hta", @"iso", @"img", @"vhd", @"html",
                  @"htm", @"shtml", @"svg", @"apk", @"dll", @"reg", @"wsf", @"cpl", @"pif", @"one",
                  @"desktop", @"sh", @"appimage", nil];
    macros = [NSSet setWithObjects:@"docm", @"xlsm", @"pptm", @"dotm", @"xlam", @"xls", @"doc", nil];
    archives = [NSSet setWithObjects:@"zip", @"rar", @"7z", @"cab", @"gz", @"lzh", nil];
  }
  for (MLAttachment *a in m.attachments) {
    NSString *f = [a.filename lowercaseString];
    NSString *ext = [f pathExtension];
    NSString *inner = [[f stringByDeletingPathExtension] pathExtension];
    if ([programs containsObject:ext] && [inner length] > 0 && [inner length] <= 4) {
      add(MLSafetyDanger, [NSString stringWithFormat:
          _(@"The attachment %@ pretends to be a .%@ but is a .%@ (it can run as a program)."), a.filename, inner, ext]);
    } else if ([programs containsObject:ext]) {
      add(MLSafetyDanger, [NSString stringWithFormat:
          _(@"The attachment %@ can run as a program or open a web page: do not open it unless you expected it."), a.filename]);
    } else if ([macros containsObject:ext]) {
      add(MLSafetyWarning, [NSString stringWithFormat:
          _(@"The attachment %@ can hold macros: do not allow them."), a.filename]);
    } else if ([archives containsObject:ext]) {
      add(MLSafetyInfo, [NSString stringWithFormat:
          _(@"The attachment %@ is an archive: check what is in it before you open those files."), a.filename]);
    }
    // (all the letters that change the direction, not only U+202E)
    static NSCharacterSet *bidi;
    if (bidi == nil) {
      NSMutableCharacterSet *b = [NSMutableCharacterSet characterSetWithRange:NSMakeRange(0x202A, 5)];
      [b addCharactersInRange:NSMakeRange(0x2066, 4)];
      [b addCharactersInRange:NSMakeRange(0x200E, 2)];
      [b addCharactersInRange:NSMakeRange(0x061C, 1)];
      bidi = b;
    }
    if (a.filename && [a.filename rangeOfCharacterFromSet:bidi].location != NSNotFound) {
      add(MLSafetyDanger, [NSString stringWithFormat:
          _(@"The name of the attachment %@ is written backwards in part to hide what it is."), a.filename]);
    }
  }

  // --- the summary ---
  MLSafetyLevel level = MLSafetyInfo;
  for (MLFinding *f in findings) level = MAX(level, f.level);
  [findings sortUsingComparator:^NSComparisonResult(MLFinding *a, MLFinding *b) {
    return a.level > b.level ? NSOrderedAscending : (a.level < b.level ? NSOrderedDescending : NSOrderedSame);
  }];
  report.level = level;
  report.findings = findings;
  if (level == MLSafetyDanger) {
    report.summary = _(@"This may be a fraud: do not open its links or attachments, and do not reply.");
  } else if (level == MLSafetyWarning) {
    report.summary = _(@"Be careful with this message.");
  } else if (report.signedBy != nil) {
    report.summary = [NSString stringWithFormat:_(@"Sent by %@ (signed)."), report.signedBy];
  } else {
    report.summary = _(@"Nothing suspicious found.");
  }
  return report;
}

@end
