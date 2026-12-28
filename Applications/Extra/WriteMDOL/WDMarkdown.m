/*
  WDMarkdown.m
  WriteMDOL: the Markdown reader and writer.  See WDMarkdown.h.
*/

#import "WDMarkdown.h"

NSString *WDParaKey = @"WDPara", *WDStrongKey = @"WDStrong", *WDEmphKey = @"WDEmph";
NSString *WDCodeKey = @"WDCode", *WDStrikeKey = @"WDStrike", *WDLinkKey = @"WDLink";
NSString *WDImageKey = @"WDImage", *WDTableKey = @"WDTable", *WDVerbatimKey = @"WDVerbatim";
NSString *WDSourceKey = @"WDSource";

@implementation WDSource
@end

/* ----------------------------------------------------------- paragraphs */

NSDictionary *WDPara(NSString *style, int level)
{
  return level ? @{@"s": style, @"l": @(level)} : @{@"s": style};
}
NSString *WDParaStyle(NSDictionary *p) { return p[@"s"] ? p[@"s"] : @"body"; }
int WDParaLevel(NSDictionary *p) { return [p[@"l"] intValue]; }
int WDHeadingLevel(NSDictionary *p)
{
  NSString *s = p[@"s"];
  return [s length] == 2 && [s characterAtIndex:0] == 'h' ? [s characterAtIndex:1] - '0' : 0;
}
BOOL WDIsList(NSDictionary *p)
{
  NSString *s = p[@"s"];
  return [s isEqualToString:@"ul"] || [s isEqualToString:@"ol"] || [s isEqualToString:@"task"];
}
NSDictionary *WDParaWith(NSDictionary *p, NSString *key, id value)
{
  NSMutableDictionary *d = p ? [p mutableCopy] : [NSMutableDictionary dictionary];
  if (value) d[key] = value; else [d removeObjectForKey:key];
  return [d copy];
}
NSNumber *WDNewBlock(void)
{
  static int n;
  return @(++n);
}

/* ---------------------------------------------------------------- lines */

/* Only spaces and tabs: the Japanese space (U+3000) is text */
static BOOL sp(unichar c) { return c == ' ' || c == '\t'; }

static NSUInteger lead(NSString *s)
{
  NSUInteger i = 0;
  while (i < [s length] && [s characterAtIndex:i] == ' ') i++;
  return i;
}
static NSString *trim(NSString *s)
{
  NSUInteger a = 0, b = [s length];
  while (a < b && sp([s characterAtIndex:a])) a++;
  while (b > a && sp([s characterAtIndex:b - 1])) b--;
  return [s substringWithRange:NSMakeRange(a, b - a)];
}
static BOOL blank(NSString *s) { return [trim(s) length] == 0; }
static NSString *drop(NSString *s, NSUInteger n)
{
  return [s substringFromIndex:MIN(n, lead(s))];
}
static NSString *expandTabs(NSString *s)
{
  if ([s rangeOfString:@"\t"].location == NSNotFound)
    return s;
  NSMutableString *r = [NSMutableString string];
  NSUInteger i;
  BOOL leading = YES;
  for (i = 0; i < [s length]; i++) {
    unichar c = [s characterAtIndex:i];
    if (c == '\t' && leading)
      do [r appendString:@" "]; while ([r length] % 4);
    else {
      if (c != ' ' && c != '>' && c != '-' && c != '*' && c != '+') leading = NO;
      [r appendFormat:@"%C", c];
    }
  }
  return r;
}
static BOOL digit(unichar c) { return c >= '0' && c <= '9'; }
static BOOL isRule(NSString *s)
{
  if (lead(s) > 3) return NO;
  NSString *t = trim(s);
  if ([t length] < 3) return NO;
  unichar m = [t characterAtIndex:0];
  int n = 0;
  if (m != '-' && m != '*' && m != '_') return NO;
  for (NSUInteger i = 0; i < [t length]; i++) {
    unichar c = [t characterAtIndex:i];
    if (c == m) n++; else if (!sp(c)) return NO;
  }
  return n >= 3;
}
static int atx(NSString *s, NSString **text)
{
  if (lead(s) > 3) return 0;
  NSString *t = trim(s);
  int n = 0;
  while (n < (int)[t length] && [t characterAtIndex:n] == '#') n++;
  if (n < 1 || n > 6 || (n < (int)[t length] && !sp([t characterAtIndex:n]))) return 0;
  t = trim([t substringFromIndex:n]);
  /* the closing #s */
  NSUInteger e = [t length];
  while (e > 0 && [t characterAtIndex:e - 1] == '#') e--;
  if (e == 0) t = @"";
  else if (e < [t length] && sp([t characterAtIndex:e - 1])) t = trim([t substringToIndex:e]);
  if (text) *text = t;
  return n;
}
static int setext(NSString *s)
{
  if (lead(s) > 3) return 0;
  NSString *t = trim(s);
  if (![t length]) return 0;
  unichar m = [t characterAtIndex:0];
  if (m != '=' && m != '-') return 0;
  for (NSUInteger i = 0; i < [t length]; i++)
    if ([t characterAtIndex:i] != m) return 0;
  return m == '=' ? 1 : 2;
}
/* ``` or ~~~: the fence and its info string */
static NSString *fence(NSString *s, NSString **info)
{
  if (lead(s) > 3) return nil;
  NSString *t = trim(s);
  if ([t length] < 3) return nil;
  unichar m = [t characterAtIndex:0];
  if (m != '`' && m != '~') return nil;
  NSUInteger n = 0;
  while (n < [t length] && [t characterAtIndex:n] == m) n++;
  if (n < 3) return nil;
  NSString *i = trim([t substringFromIndex:n]);
  if (m == '`' && [i rangeOfString:@"`"].location != NSNotFound) return nil;
  if (info) *info = i;
  return [t substringToIndex:n];
}
/* The marker of an item: its style, number and where its text starts */
static NSString *item(NSString *s, NSUInteger *content, int *number, unichar *mark)
{
  NSUInteger i = lead(s), n = [s length], m = i;
  NSString *style;
  int num = 0;
  if (i > 3 || i >= n) return nil;
  unichar c = [s characterAtIndex:i];
  if (c == '-' || c == '*' || c == '+') {
    style = @"ul";
    i++;
  } else {
    while (i < n && i - m < 9 && digit([s characterAtIndex:i])) num = num * 10 + [s characterAtIndex:i++] - '0';
    if (i == m || i >= n) return nil;
    c = [s characterAtIndex:i++];
    if (c != '.' && c != ')') return nil;
    style = @"ol";
  }
  if (i < n && !sp([s characterAtIndex:i])) return nil;
  if (isRule(s)) return nil;
  NSUInteger t = i;
  while (t < n && [s characterAtIndex:t] == ' ') t++;
  if (t >= n || t - i > 4) t = i + 1;
  if (content) *content = t;
  if (number) *number = num;
  if (mark) *mark = c;
  return style;
}
static NSString *from(NSString *s, NSUInteger i) { return i < [s length] ? [s substringFromIndex:i] : @""; }

static BOOL htmlBlock(NSString *s, NSString **end)
{
  NSString *t = trim(s);
  if (lead(s) > 3 || [t length] < 2 || [t characterAtIndex:0] != '<') return NO;
  if ([t hasPrefix:@"<!--"]) { *end = @"-->"; return YES; }
  unichar c = [t characterAtIndex:1];
  if (c == '?' || c == '!') { *end = @">"; return YES; }
  NSString *l = [t lowercaseString];
  for (NSString *k in @[@"script", @"pre", @"style", @"textarea"])
    if ([l hasPrefix:[@"<" stringByAppendingString:k]]) { *end = [NSString stringWithFormat:@"</%@>", k]; return YES; }
  *end = nil;
  if ([l hasPrefix:@"<http:"] || [l hasPrefix:@"<https:"] || [l hasPrefix:@"<mailto:"]) return NO;
  NSUInteger i = c == '/' ? 2 : 1, b = i;
  while (i < [l length] && isalnum([l characterAtIndex:i]) ) i++;
  if (i == b || (i < [l length] && !strchr(" \t>/", [l characterAtIndex:i] < 128 ? [l characterAtIndex:i] : 'x'))) return NO;
  static NSSet *tags;
  if (!tags)
    tags = [NSSet setWithArray:[@"address article aside blockquote body caption center col colgroup dd details dialog dir div dl dt fieldset figcaption figure footer form frame h1 h2 h3 h4 h5 h6 head header hr html iframe legend li link main menu nav noframes ol optgroup option p param section summary table tbody td tfoot th thead title tr track ul" componentsSeparatedByString:@" "]];
  if ([tags containsObject:[l substringWithRange:NSMakeRange(b, i - b)]]) return YES;
  /* any other tag alone on its line */
  return [l hasSuffix:@">"] && [l rangeOfString:@">"].location == [l length] - 1;
}
static BOOL definition(NSString *s)
{
  NSString *t = trim(s);
  if (lead(s) > 3 || ![t hasPrefix:@"["]) return NO;
  NSRange r = [t rangeOfString:@"]:"];
  return r.location != NSNotFound && r.location > 1;
}

/* ---------------------------------------------------------------- tables */

static NSArray *cells(NSString *s)
{
  NSString *t = trim(s);
  NSMutableArray *a = [NSMutableArray array];
  NSMutableString *c = [NSMutableString string];
  NSUInteger i = [t hasPrefix:@"|"] ? 1 : 0, n = [t length];
  for (; i < n; i++) {
    unichar ch = [t characterAtIndex:i];
    if (ch == '\\' && i + 1 < n && [t characterAtIndex:i + 1] == '|') {
      [c appendString:@"|"];
      i++;
    } else if (ch == '|') {
      [a addObject:trim(c)];
      c = [NSMutableString string];
    } else
      [c appendFormat:@"%C", ch];
  }
  if (![t hasSuffix:@"|"] || [t hasSuffix:@"\\|"] || [trim(c) length]) [a addObject:trim(c)];
  return a;
}
static NSArray *aligns(NSString *s)
{
  if ([s rangeOfString:@"-"].location == NSNotFound || [s rangeOfString:@"|"].location == NSNotFound) return nil;
  NSMutableArray *a = [NSMutableArray array];
  for (NSString *c in cells(s)) {
    NSUInteger n = [c length], i;
    if (!n) return nil;
    BOOL l = [c hasPrefix:@":"], r = n > 1 && [c hasSuffix:@":"];
    for (i = l; i < n - r; i++)
      if ([c characterAtIndex:i] != '-') return nil;
    if (n - r <= (NSUInteger)l) return nil;
    [a addObject:@(l && r ? 0 : r ? 1 : -1)];
  }
  return [a count] ? a : nil;
}
NSArray *WDTableRows(NSString *source, NSArray **al)
{
  NSArray *ls = [source componentsSeparatedByString:@"\n"];
  NSArray *a = [ls count] > 1 ? aligns(ls[1]) : nil;
  if (!a || [cells(ls[0]) count] != [a count]) return nil;
  NSMutableArray *rows = [NSMutableArray array];
  for (NSUInteger i = 0; i < [ls count]; i++) {
    if (i == 1 || blank(ls[i])) continue;
    NSMutableArray *r = [cells(ls[i]) mutableCopy];
    while ([r count] < [a count]) [r addObject:@""];
    [rows addObject:[r subarrayWithRange:NSMakeRange(0, [a count])]];
  }
  if (al) *al = a;
  return rows;
}

/* ---------------------------------------------------------------- inline */

static BOOL cjk(unichar c) { return c >= 0x2E80 && !(c >= 0xD800 && c <= 0xF8FF) && c != 0xFFFC; }
static BOOL punct(unichar c)
{
  return (c > 32 && c < 127 && !isalnum(c)) || (c >= 0x2010 && c <= 0x2027) || (c >= 0x3001 && c <= 0x3003)
    || (c >= 0x3008 && c <= 0x3011) || (c >= 0xFF01 && c <= 0xFF0F);
}
static BOOL white(unichar c) { return c == 0 || sp(c) || c == '\n' || c == 0x2028 || c == 0x3000 || c == 0xA0; }

/* a piece of text, or a run of delimiters (* _ ~) */
@interface WDPiece : NSObject
{
@public
  NSMutableString *text;
  NSMutableDictionary *attrs;
  unichar delim;
  int count;
  BOOL opens, closes;
}
@end
@implementation WDPiece
@end

@interface WDReader : NSObject
{
@public
  NSMutableDictionary *refs;   /* lower case label -> {u, t} */
}
- (NSAttributedString *) inlines: (NSString *)s base: (NSDictionary *)base;
@end

@implementation WDReader

static NSString *unescape(NSString *s)
{
  NSMutableString *r = [NSMutableString string];
  for (NSUInteger i = 0; i < [s length]; i++) {
    unichar c = [s characterAtIndex:i];
    if (c == '\\' && i + 1 < [s length] && [s characterAtIndex:i + 1] < 128 && ispunct([s characterAtIndex:i + 1]))
      c = [s characterAtIndex:++i];
    [r appendFormat:@"%C", c];
  }
  return r;
}

/* (url "title") at i: the end (after the parenthesis) or NSNotFound */
static NSUInteger destination(NSString *s, NSUInteger i, NSMutableDictionary *d, unichar close)
{
  NSUInteger n = [s length], b;
  while (i < n && white([s characterAtIndex:i])) i++;
  if (i < n && [s characterAtIndex:i] == '<') {
    b = ++i;
    while (i < n && [s characterAtIndex:i] != '>') i++;
    if (i >= n) return NSNotFound;
    d[@"u"] = unescape([s substringWithRange:NSMakeRange(b, i - b)]);
    i++;
  } else {
    int depth = 0;
    b = i;
    while (i < n) {
      unichar c = [s characterAtIndex:i];
      if (c == '\\' && i + 1 < n) { i += 2; continue; }
      if (white(c)) break;
      if (c == '(') depth++;
      if (c == ')' && close && depth-- == 0) break;
      i++;
    }
    d[@"u"] = unescape([s substringWithRange:NSMakeRange(b, MIN(i, n) - b)]);
  }
  while (i < n && white([s characterAtIndex:i])) i++;
  if (i < n && ([s characterAtIndex:i] == '"' || [s characterAtIndex:i] == '\'')) {
    unichar q = [s characterAtIndex:i++];
    b = i;
    while (i < n && [s characterAtIndex:i] != q) i += [s characterAtIndex:i] == '\\' ? 2 : 1;
    if (i >= n) return NSNotFound;
    d[@"t"] = unescape([s substringWithRange:NSMakeRange(b, i - b)]);
    i++;
    while (i < n && white([s characterAtIndex:i])) i++;
  }
  if (close) return i < n && [s characterAtIndex:i] == close ? i + 1 : NSNotFound;
  return i == n ? n : NSNotFound;
}

/* the ] of the [ at i */
static NSUInteger closing(NSString *s, NSUInteger i)
{
  int depth = 0;
  for (; i < [s length]; i++) {
    unichar c = [s characterAtIndex:i];
    if (c == '\\') i++;
    else if (c == '`') {
      NSUInteger b = i;
      while (i < [s length] && [s characterAtIndex:i] == '`') i++;
      NSString *t = [s substringWithRange:NSMakeRange(b, i - b)];
      NSRange r = [s rangeOfString:t options:0 range:NSMakeRange(i, [s length] - i)];
      i = r.location == NSNotFound ? i - 1 : NSMaxRange(r) - 1;
    }
    else if (c == '[') depth++;
    else if (c == ']' && --depth == 0) return i;
  }
  return NSNotFound;
}

/* an HTML tag, comment or <url> at i: its end */
static NSUInteger tag(NSString *s, NSUInteger i, BOOL *isURL)
{
  NSUInteger n = [s length];
  *isURL = NO;
  if (i + 2 >= n) return NSNotFound;
  unichar c = [s characterAtIndex:i + 1];
  if (!(c < 128 && isalpha(c)) && c != '/' && c != '!') return NSNotFound;
  NSRange e = [s rangeOfString:[[s substringWithRange:NSMakeRange(i, MIN(n - i, 4))] isEqualToString:@"<!--"] ? @"-->" : @">" options:0 range:NSMakeRange(i, n - i)];
  if (e.location == NSNotFound) return NSNotFound;
  NSString *in = [s substringWithRange:NSMakeRange(i + 1, e.location - i - 1)];
  if ([in rangeOfString:@" "].location == NSNotFound
      && ([in rangeOfString:@"://"].location != NSNotFound || [in hasPrefix:@"mailto:"]
          || ([in rangeOfString:@"@"].location != NSNotFound && [in rangeOfString:@"="].location == NSNotFound)))
    *isURL = YES;
  else {
    NSUInteger k = c == '/' ? 1 : 0;
    if (c != '!')
      for (; k < [in length]; k++) {
        unichar x = [in characterAtIndex:k];
        if (sp(x) || x == '/' || x == '\n') break;
        if (!(x < 128 && (isalnum(x) || x == '-'))) return NSNotFound;
      }
  }
  return NSMaxRange(e);
}

static NSUInteger entity(NSString *s, NSUInteger i)
{
  NSUInteger j = i + 1, n = [s length];
  if (j < n && [s characterAtIndex:j] == '#') j++;
  NSUInteger b = j;
  while (j < n && j - b < 32 && [s characterAtIndex:j] < 128 && isalnum([s characterAtIndex:j])) j++;
  return j > b && j < n && [s characterAtIndex:j] == ';' ? j + 1 : NSNotFound;
}

- (void) add: (NSString *)t attrs: (NSDictionary *)a to: (NSMutableArray *)out
{
  WDPiece *l = [out lastObject];
  if (l && !l->delim && [l->attrs isEqual:a]) { [l->text appendString:t]; return; }
  WDPiece *p = [WDPiece new];
  p->text = [t mutableCopy];
  p->attrs = [a mutableCopy];
  [out addObject:p];
}

static NSDictionary *plus(NSDictionary *a, NSString *k, id v)
{
  NSMutableDictionary *d = [a mutableCopy];
  d[k] = v;
  return d;
}

- (void) scan: (NSString *)s attrs: (NSDictionary *)a into: (NSMutableArray *)out
{
  NSUInteger i = 0, n = [s length];
  while (i < n) {
    unichar c = [s characterAtIndex:i], nx = i + 1 < n ? [s characterAtIndex:i + 1] : 0;
    unichar before = i ? [s characterAtIndex:i - 1] : 0;
    if (c == '\\' && nx < 128 && nx && ispunct(nx)) {
      [self add:[s substringWithRange:NSMakeRange(i + 1, 1)] attrs:a to:out];
      i += 2;
      continue;
    }
    if (c == '`') {
      NSUInteger b = i, e;
      while (i < n && [s characterAtIndex:i] == '`') i++;
      NSUInteger k = i - b;
      for (e = i; e < n; ) {
        if ([s characterAtIndex:e] != '`') { e++; continue; }
        NSUInteger f = e;
        while (f < n && [s characterAtIndex:f] == '`') f++;
        if (f - e == k) break;
        e = f;
      }
      if (e >= n) { [self add:[s substringWithRange:NSMakeRange(b, k)] attrs:a to:out]; continue; }
      NSString *t = [s substringWithRange:NSMakeRange(i, e - i)];
      if ([t length] > 2 && [t hasPrefix:@" "] && [t hasSuffix:@" "] && !blank(t))
        t = [t substringWithRange:NSMakeRange(1, [t length] - 2)];
      [self add:t attrs:plus(a, WDCodeKey, @YES) to:out];
      i = e + k;
      continue;
    }
    if (c == '<') {
      BOOL url;
      NSUInteger e = tag(s, i, &url);
      if (e != NSNotFound) {
        if (url) {
          NSString *u = [s substringWithRange:NSMakeRange(i + 1, e - i - 2)];
          NSString *h = [u rangeOfString:@":"].location == NSNotFound ? [@"mailto:" stringByAppendingString:u] : u;
          [self add:u attrs:plus(a, WDLinkKey, @{@"u": h, @"a": @1}) to:out];
        } else
          [self add:[s substringWithRange:NSMakeRange(i, e - i)] attrs:plus(a, WDVerbatimKey, @YES) to:out];
        i = e;
        continue;
      }
    }
    if (c == '&') {
      NSUInteger e = entity(s, i);
      if (e != NSNotFound) {
        [self add:[s substringWithRange:NSMakeRange(i, e - i)] attrs:plus(a, WDVerbatimKey, @YES) to:out];
        i = e;
        continue;
      }
    }
    if (c == '[' || (c == '!' && nx == '[')) {
      BOOL img = c == '!';
      NSUInteger b = i + img, e = closing(s, b);
      if (e != NSNotFound) {
        NSString *inner = [s substringWithRange:NSMakeRange(b + 1, e - b - 1)];
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        NSUInteger end = NSNotFound;
        unichar f = e + 1 < n ? [s characterAtIndex:e + 1] : 0;
        if (!img && [inner hasPrefix:@"^"]) {      /* a footnote */
          [self add:[s substringWithRange:NSMakeRange(i, e + 1 - i)] attrs:plus(a, WDVerbatimKey, @YES) to:out];
          i = e + 1;
          continue;
        }
        if (f == '(') end = destination(s, e + 2, d, ')');
        if (end == NSNotFound) {
          NSString *label = inner, *r = @"";
          NSUInteger le = e;
          [d removeAllObjects];
          if (f == '[' && (le = closing(s, e + 1)) != NSNotFound) {
            r = [s substringWithRange:NSMakeRange(e + 1, le - e)];
            if (le > e + 2) label = [s substringWithRange:NSMakeRange(e + 2, le - e - 2)];
          } else
            le = e;
          NSDictionary *ref = refs[[label lowercaseString]];
          if (ref) {
            [d addEntriesFromDictionary:ref];
            d[@"r"] = r;
            end = le + 1;
          }
        }
        if (end != NSNotFound) {
          if (img) {
            d[@"alt"] = inner;
            [self add:@"\uFFFC" attrs:plus(a, WDImageKey, [d copy]) to:out];
          } else if ([inner length]) {
            NSMutableArray *sub = [NSMutableArray array];
            [self scan:inner attrs:plus(a, WDLinkKey, [d copy]) into:sub];
            [self emphasis:sub];
            [out addObjectsFromArray:sub];
          } else
            [self add:[s substringWithRange:NSMakeRange(i, end - i)] attrs:plus(a, WDVerbatimKey, @YES) to:out];
          i = end;
          continue;
        }
      }
    }
    if (c == 'h' && !a[WDLinkKey] && !(before < 128 && isalnum(before))) {
      NSString *t = [s substringWithRange:NSMakeRange(i, MIN(n - i, 8))];
      if ([t hasPrefix:@"http://"] || [t hasPrefix:@"https://"]) {
        NSUInteger e = i;
        while (e < n && [s characterAtIndex:e] > 32 && [s characterAtIndex:e] < 127
               && !strchr("<>\"`\\", [s characterAtIndex:e])) e++;
        while (e > i && strchr(".,:;!?'*_~)]", [s characterAtIndex:e - 1])) {
          if ([s characterAtIndex:e - 1] == ')') {
            NSString *u = [s substringWithRange:NSMakeRange(i, e - i)];
            if ([[u componentsSeparatedByString:@"("] count] >= [[u componentsSeparatedByString:@")"] count]) break;
          }
          e--;
        }
        if (e > i + 8) {
          NSString *u = [s substringWithRange:NSMakeRange(i, e - i)];
          [self add:u attrs:plus(a, WDLinkKey, @{@"u": u, @"a": @2}) to:out];
          i = e;
          continue;
        }
      }
    }
    if (c == '*' || c == '_' || (c == '~' && nx == '~')) {
      NSUInteger b = i;
      while (i < n && [s characterAtIndex:i] == c) i++;
      unichar after = i < n ? [s characterAtIndex:i] : 0;
      BOOL lf = !white(after) && (!punct(after) || white(before) || punct(before));
      BOOL rf = !white(before) && (!punct(before) || white(after) || punct(after));
      /* Japanese has no spaces between words: the mark works next to it */
      if (c != '_' && cjk(before)) { lf = lf || !white(after); rf = YES; }
      if (c != '_' && cjk(after)) { rf = rf || !white(before); lf = YES; }
      WDPiece *p = [WDPiece new];
      p->text = [[s substringWithRange:NSMakeRange(b, i - b)] mutableCopy];
      p->attrs = [a mutableCopy];
      p->delim = c;
      p->count = i - b;
      p->opens = c == '_' ? lf && (!rf || punct(before)) : lf;
      p->closes = c == '_' ? rf && (!lf || punct(after)) : rf;
      [out addObject:p];
      continue;
    }
    /* plain text up to the next character that may be a mark */
    NSUInteger e = i + 1;
    while (e < n) {
      unichar x = [s characterAtIndex:e];
      if (x < 128 && strchr("\\`<&[!*_~h", x)) break;
      e++;
    }
    [self add:[s substringWithRange:NSMakeRange(i, e - i)] attrs:a to:out];
    i = e;
  }
}

- (void) emphasis: (NSMutableArray *)ps
{
  for (NSUInteger c = 0; c < [ps count]; c++) {
    WDPiece *cl = ps[c];
    while (cl->delim && cl->closes && cl->count > 0) {
      NSInteger o;
      WDPiece *op = nil;
      for (o = (NSInteger)c - 1; o >= 0; o--) {
        op = ps[o];
        if (op->delim != cl->delim || !op->opens || op->count == 0) continue;
        if (op->delim == '~' && (op->count < 2 || cl->count < 2)) continue;
        if ((op->closes || cl->opens) && (op->count + cl->count) % 3 == 0
            && (op->count % 3 || cl->count % 3)) continue;
        break;
      }
      if (o < 0) break;
      int k = cl->delim == '~' ? 2 : (op->count >= 2 && cl->count >= 2 ? 2 : 1);
      NSString *key = cl->delim == '~' ? WDStrikeKey : k == 2 ? WDStrongKey : WDEmphKey;
      for (NSUInteger j = o + 1; j < c; j++) {
        WDPiece *p = ps[j];
        p->attrs[key] = @YES;
        p->opens = p->closes = NO;    /* what did not match between is text */
      }
      op->count -= k;
      cl->count -= k;
    }
  }
  for (WDPiece *p in ps)
    if (p->delim) {
      [p->text setString:[p->text substringToIndex:p->count]];
      p->delim = 0;
    }
}

- (NSAttributedString *) inlines: (NSString *)s base: (NSDictionary *)base
{
  NSMutableArray *ps = [NSMutableArray array];
  NSMutableAttributedString *r = [NSMutableAttributedString new];
  [self scan:s attrs:@{} into:ps];
  [self emphasis:ps];
  for (WDPiece *p in ps)
    if ([p->text length]) {
      [p->attrs addEntriesFromDictionary:base];
      [r appendAttributedString:[[NSAttributedString alloc] initWithString:p->text attributes:p->attrs]];
    }
  return r;
}

/* The lines of a paragraph as one (Japanese lines join without a space); a
   line that ends with two spaces or a backslash breaks (U+2028) */
static NSString *join(NSArray *lines)
{
  NSMutableString *s = [NSMutableString string];
  for (NSUInteger i = 0; i < [lines count]; i++) {
    NSString *l = lines[i], *t = trim(l);
    BOOL last = i + 1 == [lines count];
    if (last) { [s appendString:t]; break; }
    if ([t hasSuffix:@"\\"] && ![t hasSuffix:@"\\\\"]) {
      [s appendFormat:@"%@\u2028", trim([t substringToIndex:[t length] - 1])];
      continue;
    }
    [s appendString:t];
    if ([l hasSuffix:@"  "]) { [s appendString:@"\u2028"]; continue; }
    NSString *nx = trim(lines[i + 1]);
    if (!([t length] && [nx length] && cjk([t characterAtIndex:[t length] - 1]) && cjk([nx characterAtIndex:0])))
      [s appendString:@" "];
  }
  return s;
}

/* ---------------------------------------------------------------- blocks */

- (void) para: (NSString *)s dict: (NSDictionary *)p into: (NSMutableAttributedString *)out
{
  NSDictionary *b = @{WDParaKey: p};
  [out appendAttributedString:[self inlines:s base:b]];
  [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:b]];
}

- (void) lines: (NSArray *)ls dict: (NSDictionary *)p into: (NSMutableAttributedString *)out
{
  p = WDParaWith(p, @"b", WDNewBlock());
  for (NSString *l in ls)
    [out appendAttributedString:[[NSAttributedString alloc] initWithString:[l stringByAppendingString:@"\n"]
                                                                attributes:@{WDParaKey: p}]];
}

/* does the line end a paragraph? */
static BOOL interrupts(NSString *l)
{
  NSString *e;
  int num;
  NSUInteger c;
  NSString *st = item(l, &c, &num, NULL);
  return atx(l, NULL) || fence(l, NULL) || isRule(l) || (lead(l) < 4 && [trim(l) hasPrefix:@">"])
    || (st && !blank(from(l, c)) && ([st isEqualToString:@"ul"] || num == 1))
    || (htmlBlock(l, &e) && !([l rangeOfString:@">"].location == NSNotFound));
}

/* The end of the block at line i (its text goes to out).  level: the list
   the lines are in.  NO in *ok: the block can not be shown as formatted
   text (raw: only at the top level, by the caller) */
- (NSUInteger) block: (NSArray *)L at: (NSUInteger)i level: (int)level ok: (BOOL *)ok
                into: (NSMutableAttributedString *)out
{
  NSUInteger n = [L count], j = i, c;
  NSString *l = L[i], *t, *info = nil, *f, *end;
  int h, num;
  unichar mark;

  if ((f = fence(l, &info))) {
    NSUInteger ind = lead(l);
    NSMutableArray *code = [NSMutableArray array];
    BOOL closed = NO;
    for (j = i + 1; j < n; j++) {
      NSString *g = trim(L[j]);
      if (lead(L[j]) < 4 && [g length] >= [f length] && [g hasPrefix:f]
          && [[g stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:[f substringToIndex:1]]] length] == 0) {
        closed = YES;
        break;
      }
      [code addObject:drop(L[j], ind)];
    }
    if (!closed && level) *ok = NO;
    if (![code count]) [code addObject:@""];
    NSDictionary *p = WDPara(@"code", level);
    if ([info length]) p = WDParaWith(p, @"i", info);
    [self lines:code dict:p into:out];
    return MIN(j + 1, n);
  }
  if (lead(l) >= 4) {
    NSMutableArray *code = [NSMutableArray array];
    NSUInteger last = i;
    for (j = i; j < n && (lead(L[j]) >= 4 || blank(L[j])); j++)
      if (!blank(L[j])) last = j;
    for (j = i; j <= last; j++) [code addObject:drop(L[j], 4)];
    [self lines:code dict:WDPara(@"code", level) into:out];
    return last + 1;
  }
  if ((h = atx(l, &t))) {
    if (level) *ok = NO;
    [self para:t dict:WDPara([NSString stringWithFormat:@"h%d", h], 0) into:out];
    return i + 1;
  }
  if (isRule(l)) {
    if (level) *ok = NO;
    [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\u00A0\n" attributes:@{WDParaKey: WDPara(@"rule", 0)}]];
    return i + 1;
  }
  if ([trim(l) hasPrefix:@">"]) {
    NSMutableArray *in = [NSMutableArray array];
    for (j = i; j < n && !blank(L[j]); j++) {
      t = trim(L[j]);
      if (![t hasPrefix:@">"]) {
        if (interrupts(L[j])) break;
        [in addObject:t];
        continue;
      }
      t = [t substringFromIndex:1];
      [in addObject:[t hasPrefix:@" "] ? [t substringFromIndex:1] : t];
    }
    if (level) *ok = NO;
    [self quote:in depth:1 ok:ok into:out];
    return j;
  }
  if (item(l, &c, &num, &mark)) {
    /* a list: its items, with what is indented under them */
    BOOL loose = NO, first = YES;
    NSUInteger at = [out length];
    while (i < n) {
      unichar m;
      NSString *st = item(L[i], &c, &num, &m);
      if (!st || m != mark) break;
      NSMutableArray *in = [NSMutableArray arrayWithObject:from(L[i], c)];
      BOOL gap = NO;
      for (j = i + 1; j < n; j++) {
        NSString *x = L[j];
        if (blank(x)) { gap = YES; [in addObject:@""]; continue; }
        if (lead(x) >= c) { [in addObject:[x substringFromIndex:c]]; gap = NO; continue; }
        if (gap || interrupts(x) || item(x, NULL, NULL, NULL)) break;
        [in addObject:trim(x)];        /* a lazy line of the paragraph */
      }
      NSUInteger e = j;
      BOOL trailing = NO;
      while ([in count] > 1 && blank([in lastObject])) { [in removeLastObject]; e--; trailing = YES; }
      NSDictionary *p = WDPara(st, level + 1);
      t = in[0];
      if ([t length] > 3 && [t characterAtIndex:0] == '[' && [t characterAtIndex:2] == ']' && sp([t characterAtIndex:3])
          && strchr(" xX", [t characterAtIndex:1] < 128 ? [t characterAtIndex:1] : '?') && [st isEqualToString:@"ul"]) {
        p = WDPara(@"task", level + 1);
        if ([t characterAtIndex:1] != ' ') p = WDParaWith(p, @"c", @1);
        in[0] = [t substringFromIndex:4];
      }
      if (first && num != 1 && [st isEqualToString:@"ol"]) p = WDParaWith(p, @"n", @(num));
      first = NO;
      /* its first paragraph */
      NSUInteger k = 0;
      NSMutableArray *pl = [NSMutableArray array];
      if (!blank(in[0]) && (interrupts(in[0]) || lead(in[0]) >= 4)) *ok = NO;  /* "- # x", "- - x" */
      while (k < [in count] && !blank(in[k]) && (k == 0 || !(interrupts(in[k]) || item(in[k], NULL, NULL, NULL)))) [pl addObject:in[k++]];
      if (k < [in count] && setext(in[k]) && [pl count]) *ok = NO;
      [self para:join(pl) dict:p into:out];
      while (k < [in count]) {
        if (blank(in[k])) {
          k++;
          if (k < [in count] && !blank(in[k]) && !item(in[k], NULL, NULL, NULL)) continue;
          loose = YES;
          continue;
        }
        NSUInteger k2 = [self block:in at:k level:level + 1 ok:ok into:out];
        k = k2;
      }
      i = e;
      if (trailing && j < n) {
        unichar m2;
        if (item(L[j], NULL, NULL, &m2) && m2 == mark) { loose = YES; i = j; }
      } else
        i = j;
    }
    if (loose) {
      /* on the items of this list */
      NSUInteger x = at;
      while (x < [out length]) {
        NSRange r = [[out string] paragraphRangeForRange:NSMakeRange(x, 0)];
        NSDictionary *p = [out attribute:WDParaKey atIndex:x effectiveRange:NULL];
        if (WDIsList(p) && WDParaLevel(p) == level + 1)
          [out addAttribute:WDParaKey value:WDParaWith(p, @"o", @1) range:r];
        x = NSMaxRange(r);
      }
    }
    return i;
  }
  /* a table */
  if (i + 1 < n && [l rangeOfString:@"|"].location != NSNotFound) {
    NSArray *a = aligns(L[i + 1]);
    if (a && [a count] == [cells(l) count]) {
      for (j = i + 2; j < n && !blank(L[j]) && !interrupts(L[j]); j++) ;
      if (level) *ok = NO;
      NSString *src = [[L subarrayWithRange:NSMakeRange(i, j - i)] componentsJoinedByString:@"\n"];
      if (j - i > 42) *ok = NO;        /* longer than a page: as text */
      NSDictionary *b = @{WDParaKey: WDPara(@"table", 0)};
      [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\uFFFC"
         attributes:@{WDParaKey: b[WDParaKey], WDTableKey: src}]];
      [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:b]];
      return j;
    }
  }
  if (htmlBlock(l, &end)) {
    *ok = NO;
    if (end) {
      for (j = i; j < n && [[L[j] lowercaseString] rangeOfString:end].location == NSNotFound; j++) ;
      return MIN(j + 1, n);
    }
    for (j = i; j < n && !blank(L[j]); j++) ;
    return j;
  }
  if (definition(l)) {
    *ok = NO;
    BOOL note = [trim(l) hasPrefix:@"[^"];
    for (j = i + 1; j < n; j++) {
      if (note && blank(L[j]) && j + 1 < n && lead(L[j + 1]) >= 4) continue;
      if (blank(L[j]) || !(definition(L[j]) || lead(L[j]) >= 2)) break;
    }
    return j;
  }
  /* a paragraph, or a heading with a line under it */
  NSMutableArray *pl = [NSMutableArray arrayWithObject:l];
  for (j = i + 1; j < n && !blank(L[j]); j++) {
    int s = setext(L[j]);
    if (s) {
      if (level) *ok = NO;
      [self para:join(pl) dict:WDPara(s == 1 ? @"h1" : @"h2", 0) into:out];
      return j + 1;
    }
    if (interrupts(L[j])) break;
    [pl addObject:L[j]];
  }
  [self para:join(pl) dict:WDPara(@"body", level) into:out];
  return j;
}

/* a quote: paragraphs and quotes in it */
- (void) quote: (NSArray *)in depth: (int)d ok: (BOOL *)ok into: (NSMutableAttributedString *)out
{
  NSUInteger i = 0, n = [in count];
  while (i < n) {
    if (blank(in[i])) { i++; continue; }
    NSMutableArray *pl = [NSMutableArray array];
    if ([trim(in[i]) hasPrefix:@">"]) {
      for (; i < n && [trim(in[i]) hasPrefix:@">"]; i++) {
        NSString *t = [trim(in[i]) substringFromIndex:1];
        [pl addObject:[t hasPrefix:@" "] ? [t substringFromIndex:1] : t];
      }
      [self quote:pl depth:d + 1 ok:ok into:out];
      continue;
    }
    if (interrupts(in[i]) || lead(in[i]) >= 4 || item(in[i], NULL, NULL, NULL) || definition(in[i])) *ok = NO;
    for (; i < n && !blank(in[i]) && ![trim(in[i]) hasPrefix:@">"]; i++) {
      if ([pl count] && (interrupts(in[i]) || setext(in[i]) || aligns(in[i]))) *ok = NO;
      [pl addObject:in[i]];
    }
    [self para:join(pl) dict:WDPara(@"quote", d) into:out];
  }
}

- (void) references: (NSArray *)L
{
  refs = [NSMutableDictionary dictionary];
  BOOL code = NO;
  for (NSString *l in L) {
    if (fence(l, NULL)) code = !code;
    if (code || !definition(l)) continue;
    NSString *t = trim(l);
    NSRange r = [t rangeOfString:@"]:"];
    NSString *k = [[t substringWithRange:NSMakeRange(1, r.location - 1)] lowercaseString];
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (![k hasPrefix:@"^"] && !refs[k] && destination(t, NSMaxRange(r), d, 0) != NSNotFound) refs[k] = [d copy];
  }
}

@end

/* ---------------------------------------------------------------- writer */

/* a paragraph to write */
@interface WDOut : NSObject
{
@public
  NSRange range;             /* without its newline */
  NSDictionary *p;
  WDSource *src;
}
@end
@implementation WDOut
@end

static BOOL has(NSDictionary *a, NSString *k) { return a[k] != nil; }

static NSString *escaped(NSString *s, NSUInteger from, NSUInteger to)
{
  NSMutableString *r = [NSMutableString string];
  NSUInteger n = [s length], done = from;
  for (NSUInteger i = from; i < to; i++) {
    unichar c = [s characterAtIndex:i];
    unichar b = i ? [s characterAtIndex:i - 1] : 0, a = i + 1 < n ? [s characterAtIndex:i + 1] : 0;
    BOOL e = NO, url;
    switch (c) {
      case '\\': e = (a < 128 && a && ispunct(a)) || a == 0x2028 || a == 0 || a == '\n'; break;
      case '`': e = YES; break;
      case '*': e = !(white(b) && white(a)); break;
      case '_': e = !(white(b) && white(a)) && !((b < 128 ? isalnum(b) : YES) && (a < 128 ? isalnum(a) : YES) && !white(a) && !white(b)); break;
      case '~': e = a == '~' || b == '~'; break;
      case '<': e = tag(s, i, &url) != NSNotFound; break;
      case '&': e = entity(s, i) != NSNotFound; break;
      case '[': {
        NSUInteger k = closing(s, i);
        unichar f = k != NSNotFound && k + 1 < n ? [s characterAtIndex:k + 1] : 0;
        e = f == '(' || f == '[' || (k != NSNotFound && a == '^');
        break;
      }
    }
    if (e) {
      [r appendString:[s substringWithRange:NSMakeRange(done, i - done)]];
      [r appendString:@"\\"];
      done = i;
    }
  }
  [r appendString:[s substringWithRange:NSMakeRange(done, to - done)]];
  return r;
}

static NSString *target(NSDictionary *d)
{
  NSString *u = d[@"u"] ? d[@"u"] : @"";
  if ([u rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" ()"]].location != NSNotFound)
    u = [NSString stringWithFormat:@"<%@>", u];
  if ([d[@"t"] length])
    u = [NSString stringWithFormat:@"%@ \"%@\"", u, [d[@"t"] stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]];
  return u;
}

/* The text of a paragraph with its inline marks */
static NSString *inlineText(NSAttributedString *as, NSRange r)
{
  NSString *str = [[as string] substringWithRange:r];
  NSMutableString *out = [NSMutableString string];
  NSMutableArray *stack = [NSMutableArray array];   /* open: [key, value] */
  NSArray *keys = @[WDStrongKey, WDEmphKey, WDStrikeKey, WDLinkKey];
  NSDictionary *marks = @{WDStrongKey: @"**", WDEmphKey: @"*", WDStrikeKey: @"~~"};
  NSUInteger x = r.location, end = NSMaxRange(r);

  while (x <= end) {
    NSRange er = NSMakeRange(end, 0);
    NSDictionary *a = @{};
    if (x < end) {
      a = [as attributesAtIndex:x effectiveRange:&er];
      er = NSIntersectionRange(er, r);
      er = NSMakeRange(x, NSMaxRange(er) - x);
    }
    NSDictionary *link = a[WDLinkKey];
    /* close what ends here, and what is inside of it */
    NSUInteger keep = 0;
    for (; keep < [stack count]; keep++)
      if (![a[stack[keep][0]] isEqual:stack[keep][1]]) break;
    NSUInteger tail = [out length];
    if (keep < [stack count])
      while (tail > 0 && sp([out characterAtIndex:tail - 1]) ) tail--;
    NSString *spaces = [out substringFromIndex:tail];
    if (keep < [stack count]) [out setString:[out substringToIndex:tail]];
    else spaces = @"";
    while ([stack count] > keep) {
      NSArray *o = [stack lastObject];
      if (marks[o[0]]) {
        /* nothing between: take the opening mark away */
        [out appendString:marks[o[0]]];
      } else {
        NSDictionary *d = o[1];
        int au = [d[@"a"] intValue];
        NSUInteger b = [o[2] unsignedIntegerValue];
        NSString *t = [out substringFromIndex:b + 1];
        NSString *u = d[@"u"];
        if (au && ([t isEqualToString:u] || [[@"mailto:" stringByAppendingString:t] isEqualToString:u])) {
          [out setString:[out substringToIndex:b]];
          [out appendFormat:au == 1 ? @"<%@>" : @"%@", t];
        } else if (d[@"r"] && ([d[@"r"] length] || YES)) {
          if ([d[@"r"] length] > 2 ) [out appendFormat:@"]%@", d[@"r"]];
          else [out appendFormat:@"](%@)", target(d)];
        } else
          [out appendFormat:@"](%@)", target(d)];
      }
      [stack removeLastObject];
    }
    [out appendString:spaces];
    if (x >= end) break;

    NSUInteger tb = er.location - r.location, te = NSMaxRange(er) - r.location;
    /* open what starts here: the longest first */
    NSMutableArray *open = [NSMutableArray array];
    for (NSString *k in keys) {
      BOOL isOpen = NO;
      for (NSArray *o in stack) if ([o[0] isEqualToString:k]) isOpen = YES;
      if (!has(a, k) || isOpen) continue;
      NSUInteger y = NSMaxRange(er);
      while (y < end) {
        NSRange z;
        if (![[as attribute:k atIndex:y effectiveRange:&z] isEqual:a[k]]) break;
        y = MIN(end, NSMaxRange(z));
      }
      [open addObject:@[k, a[k], @(y)]];
    }
    if ([open count]) {
      while (tb < te && sp([str characterAtIndex:tb])) [out appendFormat:@"%C", [str characterAtIndex:tb++]];
      if (tb == te) { x = NSMaxRange(er); continue; }
    }
    [open sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSArray *p, NSArray *q) {
      return [q[2] compare:p[2]];
    }];
    for (NSArray *o in open) {
      [stack addObject:@[o[0], o[1], @([out length])]];
      [out appendString:marks[o[0]] ? marks[o[0]] : @"["];
    }
    NSString *t = [str substringWithRange:NSMakeRange(tb, te - tb)];
    if (has(a, WDImageKey)) {
      NSDictionary *d = a[WDImageKey];
      for (NSUInteger i = tb; i < te; i++) {
        if ([d[@"r"] length] > 2) [out appendFormat:@"![%@]%@", d[@"alt"], d[@"r"]];
        else [out appendFormat:@"![%@](%@)", d[@"alt"] ? d[@"alt"] : @"", target(d)];
      }
    } else if (has(a, WDCodeKey)) {
      int run = 0, most = 0;
      for (NSUInteger i = 0; i < [t length]; i++) {
        run = [t characterAtIndex:i] == '`' ? run + 1 : 0;
        most = MAX(most, run);
      }
      NSString *q = [@"" stringByPaddingToLength:most + 1 withString:@"`" startingAtIndex:0];
      BOOL pad = [t hasPrefix:@"`"] || [t hasSuffix:@"`"] || ([t hasPrefix:@" "] && [t hasSuffix:@" "] && !blank(t));
      [out appendFormat:pad ? @"%@ %@ %@" : @"%@%@%@", q, t, q];
    } else if (has(a, WDVerbatimKey) || [link[@"a"] intValue])
      [out appendString:t];
    else {
      t = escaped(str, tb, te);
      [out appendString:[t stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""]];
    }
    x = NSMaxRange(er);
  }
  return out;
}

/* a paragraph's first characters must not start another block */
static NSString *guarded(NSString *s)
{
  if (![s length]) return s;
  unichar c = [s characterAtIndex:0];
  NSString *l = s;
  NSUInteger e;
  int num;
  if (sp(c)) return guarded(trim(s));
  NSRange nl = [s rangeOfString:@"\n"];
  if (nl.location != NSNotFound) l = [s substringToIndex:nl.location];
  if (atx(l, NULL) || c == '>' || fence(l, NULL) || isRule(l) || setext(l) || ([l length] < 3 && (c == '-' || c == '=')))
    return [@"\\" stringByAppendingString:s];
  NSString *st = item(l, &e, &num, NULL);
  if ([st isEqualToString:@"ul"]) return [@"\\" stringByAppendingString:s];
  if (st) {
    NSUInteger k = 0;
    while (digit([s characterAtIndex:k])) k++;
    return [NSString stringWithFormat:@"%@\\%@", [s substringToIndex:k], [s substringFromIndex:k]];
  }
  if (definition(l) && ![s hasPrefix:@"\\"]) return [@"\\" stringByAppendingString:s];
  return s;
}

static NSString *indented(NSString *s, NSString *pre)
{
  NSMutableArray *a = [NSMutableArray array];
  for (NSString *l in [s componentsSeparatedByString:@"\n"])
    [a addObject:[l length] ? [pre stringByAppendingString:l] : l];
  return [a componentsJoinedByString:@"\n"];
}
static NSString *spaces(NSUInteger n) { return [@"" stringByPaddingToLength:n withString:@" " startingAtIndex:0]; }

/* Paragraphs written anew, without the last newline */
static NSString *canonical(NSAttributedString *as, NSArray *ps)
{
  NSMutableString *out = [NSMutableString string];
  int count[16] = {0};
  NSUInteger offset[17] = {0};
  int depth = 0;                 /* the levels of the list that are open */
  NSString *kinds[17] = {nil};
  BOOL alt = NO;                 /* two lists one after the other: * for - */
  NSDictionary *prev = nil;

  for (NSUInteger i = 0; i < [ps count]; i++) {
    WDOut *o = ps[i];
    NSDictionary *p = o->p;
    NSString *s = WDParaStyle(p), *text = nil;
    int lv = MIN(15, WDParaLevel(p)), h = WDHeadingLevel(p);
    NSString *str = [[as string] substringWithRange:o->range];
    NSString *sep = prev ? @"\n\n" : @"";
    BOOL list = WDIsList(p);

    if ([s isEqualToString:@"rule"] && [[str stringByReplacingOccurrencesOfString:@"\u00A0" withString:@""] length]) {
      s = @"body";
      lv = 0;
    }
    if (!list && !([s isEqualToString:@"body"] || [s isEqualToString:@"code"])) {
      if (![s isEqualToString:@"quote"]) lv = 0;
    }
    if (!list && ([s isEqualToString:@"body"] || [s isEqualToString:@"code"])) {
      lv = MIN(lv, depth);
      if (lv) depth = lv;
    }

    if ([s isEqualToString:@"code"] || [s isEqualToString:@"raw"]) {
      NSMutableArray *ls = [NSMutableArray arrayWithObject:str];
      while (i + 1 < [ps count]) {
        WDOut *q = ps[i + 1];
        if (![WDParaStyle(q->p) isEqualToString:s] || !(q->p[@"b"] == p[@"b"] || [q->p[@"b"] isEqual:p[@"b"]])) break;
        [ls addObject:[[as string] substringWithRange:q->range]];
        i++;
      }
      text = [ls componentsJoinedByString:@"\n"];
      if ([s isEqualToString:@"code"]) {
        NSString *f = @"```";
        while ([text rangeOfString:f].location != NSNotFound) f = [f stringByAppendingString:@"`"];
        text = [NSString stringWithFormat:@"%@%@\n%@\n%@", f, p[@"i"] ? p[@"i"] : @"", text, f];
      }
      if (lv) text = indented(text, spaces(offset[lv]));
      else depth = 0;
    } else if ([s isEqualToString:@"table"]) {
      text = nil;
      for (NSUInteger x = o->range.location; x < NSMaxRange(o->range) && !text; x++)
        text = [as attribute:WDTableKey atIndex:x effectiveRange:NULL];
      NSString *rest = [inlineText(as, o->range) stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""];
      if (!text) text = guarded(rest);
      else if (!blank(rest)) text = [NSString stringWithFormat:@"%@\n\n%@", text, guarded(rest)];
      depth = 0;
    } else if ([s isEqualToString:@"rule"]) {
      text = @"---";
      depth = 0;
    } else {
      text = inlineText(as, o->range);
      if (h) {
        text = trim([text stringByReplacingOccurrencesOfString:@"\u2028" withString:@" "]);
        if ([text hasSuffix:@"#"]) text = [[text substringToIndex:[text length] - 1] stringByAppendingString:@"\\#"];
        text = trim([NSString stringWithFormat:@"%@ %@", [@"######" substringToIndex:h], text]);
        depth = 0;
      } else {
        NSMutableArray *ls = [NSMutableArray array];
        for (NSString *l in [text componentsSeparatedByString:@"\u2028"]) [ls addObject:guarded(trim(l))];
        while ([ls count] > 1 && ![[ls lastObject] length]) [ls removeLastObject];
        text = [ls componentsJoinedByString:@"\\\n"];
        if (!list && !blank(text) == NO) continue;      /* an empty paragraph */
      }
      if (list) {
        if (lv < 1) lv = 1;
        if (lv > depth + 1) lv = depth + 1;
        BOOL task = [s isEqualToString:@"task"];
        NSString *kind = [s isEqualToString:@"ol"] ? @"ol" : @"ul";
        BOOL cont = lv <= depth;       /* another item of an open list */
        if (cont && ![kinds[lv] isEqualToString:kind]) cont = NO;
        if (!cont) {
          count[lv] = p[@"n"] ? [p[@"n"] intValue] : 1;
          alt = NO;
        } else
          count[lv]++;
        kinds[lv] = kind;
        depth = lv;
        NSString *m = [kind isEqualToString:@"ol"] ? [NSString stringWithFormat:@"%d. ", count[lv]] : (alt ? @"* " : @"- ");
        NSUInteger base = lv > 1 ? offset[lv - 1] : 0;
        offset[lv] = base + [m length];
        if (task) m = [m stringByAppendingString:p[@"c"] ? @"[x] " : @"[ ] "];
        NSString *in = indented(text, spaces(offset[lv]));
        text = [NSString stringWithFormat:@"%@%@%@", spaces(base), m,
                         [in length] >= offset[lv] ? [in substringFromIndex:offset[lv]] : @""];
        BOOL after = WDIsList(prev) || (prev && WDParaLevel(prev) && ![WDParaStyle(prev) isEqualToString:@"quote"]);
        if (after && !(p[@"o"] && (cont || !p[@"n"]) && cont)) sep = @"\n";
      } else if ([s isEqualToString:@"quote"]) {
        if (lv < 1) lv = 1;
        NSString *q = [@"" stringByPaddingToLength:lv * 2 withString:@"> " startingAtIndex:0];
        text = indented(text, q);
        if (prev && [WDParaStyle(prev) isEqualToString:@"quote"]) {
          int m = MIN(lv, MAX(1, WDParaLevel(prev)));
          sep = [NSString stringWithFormat:@"\n%@\n", trim([@"" stringByPaddingToLength:m * 2 withString:@"> " startingAtIndex:0])];
        }
        depth = 0;
      } else if (lv)
        text = indented(text, spaces(offset[lv]));
      else
        depth = 0;
    }
    [out appendString:sep];
    [out appendString:text];
    prev = p;
  }
  return out;
}

@implementation WDMarkdown

static NSArray *paragraphs(NSAttributedString *as)
{
  NSMutableArray *a = [NSMutableArray array];
  NSString *s = [as string];
  NSUInteger x = 0, n = [s length];
  while (x < n) {
    NSRange r = [s rangeOfString:@"\n" options:0 range:NSMakeRange(x, n - x)];
    NSUInteger e = r.location == NSNotFound ? n : r.location;
    WDOut *o = [WDOut new];
    o->range = NSMakeRange(x, e - x);
    o->p = [as attribute:WDParaKey atIndex:x effectiveRange:NULL];
    if (!o->p) o->p = WDPara(@"body", 0);
    o->src = [as attribute:WDSourceKey atIndex:x effectiveRange:NULL];
    [a addObject:o];
    x = e + 1;
  }
  return a;
}

+ (NSMutableAttributedString *) read: (NSString *)md
{
  WDReader *rd = [WDReader new];
  NSMutableAttributedString *out = [NSMutableAttributedString new];
  NSMutableArray *raw = [[md componentsSeparatedByString:@"\n"] mutableCopy], *L = [NSMutableArray array];
  if ([raw count] && ![[raw lastObject] length]) [raw removeLastObject];
  for (NSString *l in raw) [L addObject:expandTabs(l)];
  NSUInteger i = 0, n = [L count];
  WDSource *prev = nil;
  [rd references:L];

  while (i < n) {
    if (blank(L[i])) { i++; continue; }
    NSMutableAttributedString *b = [NSMutableAttributedString new];
    BOOL ok = YES;
    NSUInteger j = 0;
    if (i == 0 && [trim(L[0]) isEqualToString:@"---"]) {     /* front matter (YAML) */
      for (j = 1; j < n && ![trim(L[j]) isEqualToString:@"---"]; j++) ;
      if (j < n && j > 1 && [L[1] rangeOfString:@":"].location != NSNotFound) { j++; ok = NO; } else j = 0;
    }
    if (!j) j = [rd block:L at:i level:0 ok:&ok into:b];
    if (j <= i) j = i + 1;
    NSArray *lines = [raw subarrayWithRange:NSMakeRange(i, j - i)];
    if (!ok) {
      b = [NSMutableAttributedString new];
      [rd lines:lines dict:WDPara(@"raw", 0) into:b];
    }
    WDSource *s = [WDSource new];
    s.original = [lines componentsJoinedByString:@"\n"];
    s.canonical = canonical(b, paragraphs(b));
    for (i = j; i < n && blank(L[i]); i++) ;
    s.gap = [[raw subarrayWithRange:NSMakeRange(j, i - j)] componentsJoinedByString:@"\n"];
    s.gap = i > j ? [s.gap stringByAppendingString:@"\n"] : @"";
    prev.next = s;
    prev = s;
    [b addAttribute:WDSourceKey value:s range:NSMakeRange(0, [b length])];
    [out appendAttributedString:b];
  }
  /* the last newline goes, but not where it is all of a paragraph */
  n = [out length];
  if (n > 1 && [[out string] characterAtIndex:n - 2] != '\n') [out deleteCharactersInRange:NSMakeRange(n - 1, 1)];
  return out;
}

+ (NSAttributedString *) readInline: (NSString *)s
{
  WDReader *r = [WDReader new];
  return [r inlines:s base:@{}];
}

+ (NSString *) write: (NSAttributedString *)text
{
  NSArray *ps = paragraphs(text);
  NSMutableString *out = [NSMutableString string];
  NSUInteger i = 0, n = [ps count];
  WDSource *last = nil, *before = nil;
  BOOL some = NO, lastList = NO;

  /* what is original stays; the neighbours that are not are written together
     (a list goes on where it was cut) */
  while (i < n) {
    NSUInteger j = i;
    WDSource *s = ((WDOut *)ps[i])->src;
    NSString *t = nil;
    if (s) {
      while (j < n && ((WDOut *)ps[j])->src == s) j++;
      NSArray *g = [ps subarrayWithRange:NSMakeRange(i, j - i)];
      if ([canonical(text, g) isEqualToString:s.canonical]) t = s.original;
    }
    if (!t) {
      WDSource *cur = s;
      if (!s) j = i + 1;
      while (j < n) {
        WDSource *q = ((WDOut *)ps[j])->src;
        if (q && q != cur) {
          NSUInteger k = j;
          while (k < n && ((WDOut *)ps[k])->src == q) k++;
          if ([canonical(text, [ps subarrayWithRange:NSMakeRange(j, k - j)]) isEqualToString:q.canonical]) break;
        }
        cur = q;
        j++;
      }
      t = canonical(text, [ps subarrayWithRange:NSMakeRange(i, j - i)]);
      s = nil;
    }
    if ([t length]) {
      BOOL list = WDIsList(((WDOut *)ps[i])->p);
      if (some) {
        /* the empty lines that were there; edited blocks have one at least,
           but for a list that goes on after one that was not edited */
        WDSource *f = ((WDOut *)ps[i])->src;
        NSString *gap = @"\n";
        if (before && before.next == f && f && (([before.gap length] || (last && s)))) gap = before.gap;
        else if (list && lastList) gap = @"";
        [out appendString:@"\n"];
        [out appendString:gap];
      }
      [out appendString:t];
      some = YES;
      last = s;
      before = ((WDOut *)ps[j - 1])->src;
      lastList = WDIsList(((WDOut *)ps[j - 1])->p);
    }
    i = j;
  }
  if (some) [out appendString:@"\n"];
  return out;
}

@end
