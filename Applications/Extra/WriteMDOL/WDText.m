/*
  WDText.m
  WriteMDOL: the text of a document with its layout.  See WDText.h.
*/

#import "WDText.h"
#import "WDStyler.h"

@implementation WDText

+ (NSDictionary *) plain
{
  static NSDictionary *d;
  if (!d) d = @{NSFontAttributeName: [WDStyler bodyFont], NSParagraphStyleAttributeName: [NSParagraphStyle defaultParagraphStyle]};
  return d;
}
+ (NSFont *) textFont
{
  CGFloat z = [[NSUserDefaults standardUserDefaults] floatForKey:@"WDTextSize"];
  return [NSFont userFixedPitchFontOfSize:z >= 6 && z <= 72 ? z : 13];
}
+ (NSMutableAttributedString *) text: (NSString *)s
{
  return [[NSMutableAttributedString alloc] initWithString:s attributes:[self plain]];
}

/* -------------------------------------------------------- slanted fonts */

+ (BOOL) isSlanted: (NSFont *)f
{
  return f && ([f matrix][2] != 0 || ([[NSFontManager sharedFontManager] traitsOfFont:f] & NSItalicFontMask));
}
+ (NSFont *) slanted: (NSFont *)f
{
  if ([self isSlanted:f]) return f;
  NSFont *i = [[NSFontManager sharedFontManager] convertFont:f toHaveTrait:NSItalicFontMask];
  if ([self isSlanted:i]) return i;
  /* Japanese fonts have no italic */
  CGFloat s = [f pointSize], m[6] = {s, 0, s * 0.22, s, 0, 0};
  i = [NSFont fontWithName:[f fontName] matrix:m];
  return i ? i : f;
}

/* --------------------------------------------------------------- layout */

static BOOL isBlack(NSColor *c)
{
  c = [c colorUsingColorSpaceName:NSCalibratedRGBColorSpace];
  return !c || [c redComponent] + [c greenComponent] + [c blueComponent] < 0.02;
}
static BOOL near(CGFloat a, CGFloat b) { return fabs(a - b) < 0.6; }

+ (BOOL) hasLayout: (NSAttributedString *)s
{
  NSFont *body = [WDStyler bodyFont];
  NSParagraphStyle *q = [NSParagraphStyle defaultParagraphStyle];
  for (NSUInteger x = 0; x < [s length]; ) {
    NSRange r;
    NSDictionary *a = [s attributesAtIndex:x effectiveRange:&r];
    NSFont *f = a[NSFontAttributeName];
    NSParagraphStyle *p = a[NSParagraphStyleAttributeName];
    x = NSMaxRange(r);
    if (a[NSAttachmentAttributeName] || [a[NSUnderlineStyleAttributeName] intValue] || [a[NSSuperscriptAttributeName] intValue]
        || a[NSBackgroundColorAttributeName] || !isBlack(a[NSForegroundColorAttributeName])) return YES;
    if (f && (![[f fontName] isEqualToString:[body fontName]] || !near([f pointSize], [body pointSize]) || [self isSlanted:f])) return YES;
    if (!p) continue;
    if (([p alignment] != NSNaturalTextAlignment && [p alignment] != NSLeftTextAlignment) || !near([p headIndent], 0)
        || !near([p firstLineHeadIndent], 0) || !near([p tailIndent], 0) || !near([p lineSpacing], 0)
        || !near([p paragraphSpacing], 0) || !near([p paragraphSpacingBefore], 0)) return YES;
    NSArray *t = [p tabStops], *u = [q tabStops];
    if ([t count] && [t count] != [u count]) return YES;
    for (NSUInteger i = 0; i < [t count]; i++)
      if (!near([t[i] location], [u[i] location]) || [t[i] tabStopType] != [u[i] tabStopType]) return YES;
  }
  return NO;
}

+ (NSArray *) extrasOf: (NSAttributedString *)s
{
  NSMutableArray *a = [NSMutableArray array];
  for (NSUInteger x = 0; x < [s length]; ) {
    NSRange r;
    NSDictionary *d = [s attributesAtIndex:x effectiveRange:&r];
    NSParagraphStyle *p = d[NSParagraphStyleAttributeName];
    NSFont *f = d[NSFontAttributeName];
    [a addObject:@[@(r.length), @([p lineSpacing]), @([p paragraphSpacing]), @([p paragraphSpacingBefore]), @([f matrix][2] != 0),
                   @([p firstLineHeadIndent]), @([p headIndent]), @([p tailIndent])]];
    x = NSMaxRange(r);
  }
  return a;
}
+ (void) setExtras: (NSArray *)a of: (NSMutableAttributedString *)s
{
  NSUInteger x = 0, n = [s length];
  if (![a isKindOfClass:[NSArray class]]) return;
  for (NSArray *e in a) {
    if (![e isKindOfClass:[NSArray class]] || [e count] != 8) return;
    for (id v in e) if (![v isKindOfClass:[NSNumber class]]) return;
    NSUInteger l = [e[0] unsignedIntegerValue];
    if (!l || l > n - x) return;
    for (NSUInteger y = x; y < x + l; ) {
      NSRange r;
      NSDictionary *d = [s attributesAtIndex:y longestEffectiveRange:&r inRange:NSMakeRange(x, l)];
      NSMutableParagraphStyle *p = [d[NSParagraphStyleAttributeName] mutableCopy];
      if (!p) p = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
      [p setLineSpacing:[e[1] doubleValue]];
      [p setParagraphSpacing:[e[2] doubleValue]];
      [p setParagraphSpacingBefore:[e[3] doubleValue]];
      [p setFirstLineHeadIndent:[e[5] doubleValue]];
      [p setHeadIndent:[e[6] doubleValue]];
      [p setTailIndent:[e[7] doubleValue]];
      [s addAttribute:NSParagraphStyleAttributeName value:p range:r];
      if ([e[4] boolValue] && d[NSFontAttributeName])
        [s addAttribute:NSFontAttributeName value:[self slanted:d[NSFontAttributeName]] range:r];
      y = NSMaxRange(r);
    }
    x += l;
  }
}

+ (void) fitPictures: (NSMutableAttributedString *)s
{
  for (NSUInteger x = 0; x < [s length]; ) {
    NSRange r;
    NSTextAttachment *t = [s attribute:NSAttachmentAttributeName atIndex:x effectiveRange:&r];
    NSFileWrapper *w = [t fileWrapper];
    if ([w isRegularFile] && ![[t attachmentCell] isKindOfClass:[WDImageCell class]]) {
      NSImage *i = [[NSImage alloc] initWithData:[w regularFileContents]];
      if (i) [t setAttachmentCell:[[WDImageCell alloc] initWithPicture:i text:[w preferredFilename]]];
    }
    x = NSMaxRange(r);
  }
}

/* -------------------------------------------------------------- merging */

+ (NSString *) shown: (NSAttributedString *)s
{
  return [[s string] stringByReplacingOccurrencesOfString:@"\uFFFC" withString:[NSString stringWithFormat:@"%C", (unichar)WDPictureChar]];
}

static NSArray *linesOf(NSString *s)
{
  NSMutableArray *a = [NSMutableArray array];
  NSUInteger n = [s length], x = 0;
  while (x < n) {
    NSRange r = [s rangeOfString:@"\n" options:NSLiteralSearch range:NSMakeRange(x, n - x)];
    NSUInteger e = r.length ? NSMaxRange(r) : n;
    [a addObject:[NSValue valueWithRange:NSMakeRange(x, e - x)]];
    x = e;
  }
  return a;
}
static BOOL isLow(NSString *s, NSUInteger i) { return i < [s length] && ([s characterAtIndex:i] & 0xFC00) == 0xDC00; }

/* for characters put in: as those beside them */
static NSDictionary *beside(NSAttributedString *a, NSUInteger i, NSDictionary *plain)
{
  if (i >= [a length]) return plain;
  NSMutableDictionary *d = [[a attributesAtIndex:i effectiveRange:NULL] mutableCopy];
  [d removeObjectForKey:NSAttachmentAttributeName];
  [d removeObjectForKey:NSLinkAttributeName];
  return d;
}

/* one line changed: its first and last characters keep what they had */
static NSAttributedString *mergeLine(NSString *new, NSAttributedString *old, NSString *shown, NSDictionary *plain)
{
  NSUInteger n = [new length], m = [shown length], a = 0, b = 0;
  while (a < n && a < m && [new characterAtIndex:a] == [shown characterAtIndex:a]) a++;
  if (isLow(new, a) || isLow(shown, a)) a -= a > 0;
  while (b < n - a && b < m - a && [new characterAtIndex:n - 1 - b] == [shown characterAtIndex:m - 1 - b]) b++;
  if (b && (isLow(new, n - b) || isLow(shown, m - b))) b--;
  NSMutableAttributedString *s = [[old attributedSubstringFromRange:NSMakeRange(0, a)] mutableCopy];
  if (n - a - b) {
    /* what is put in place of words looks as they did; else as the words before */
    NSUInteger from = m - a - b ? a : a ? a - 1 : 0;
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:[new substringWithRange:NSMakeRange(a, n - a - b)]
                                                              attributes:beside(old, from, plain)]];
  }
  [s appendAttributedString:[old attributedSubstringFromRange:NSMakeRange(m - b, b)]];
  return s;
}

+ (NSMutableAttributedString *) merge: (NSString *)new into: (NSAttributedString *)old
{
  NSString *shown = [self shown:old];
  NSDictionary *plain = [self plain];
  if ([shown isEqualToString:new]) return [old mutableCopy];
  NSArray *nl = linesOf(new), *ol = linesOf(shown);
  NSUInteger n = [nl count], m = [ol count], a = 0, b = 0;
#define NEW(i) [new substringWithRange:[nl[i] rangeValue]]
#define OLD(i) [shown substringWithRange:[ol[i] rangeValue]]
  while (a < n && a < m && [NEW(a) isEqualToString:OLD(a)]) a++;
  while (b < n - a && b < m - a && [NEW(n - 1 - b) isEqualToString:OLD(m - 1 - b)]) b++;

  /* between them: lines that are there as they were, maybe elsewhere.
     (Empty lines say nothing of where they come from: they go by their
     neighbours) */
  NSMutableDictionary *where = [NSMutableDictionary dictionary];
  NSMutableIndexSet *used = [NSMutableIndexSet indexSet];
  NSInteger *from = malloc((n + 1) * sizeof *from);
  for (NSUInteger i = a; i < m - b; i++) {
    NSString *k = [OLD(i) stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    if (!where[k]) where[k] = [NSMutableArray array];
    [where[k] addObject:@(i)];
  }
  for (NSUInteger i = a; i < n - b; i++) {
    NSString *k = [NEW(i) stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSMutableArray *w = [k length] ? where[k] : nil;
    from[i] = -1;
    if ([w count]) {
      from[i] = [w[0] integerValue];
      [w removeObjectAtIndex:0];
      [used addIndex:from[i]];
    }
  }
  /* the others: the old line beside the one that the line before came from */
  for (NSUInteger i = a; i < n - b; i++) {
    if (from[i] >= 0) continue;
    NSInteger c = i > a ? (from[i - 1] >= 0 ? from[i - 1] + 1 : -1) : (NSInteger)a;
    if (c < (NSInteger)a || c >= (NSInteger)(m - b) || [used containsIndex:c]) {
      c = i + 1 < n - b && from[i + 1] > 0 ? from[i + 1] - 1 : -1;
      if (c < (NSInteger)a || [used containsIndex:c]) c = -1;
    }
    if (c >= 0) {
      BOOL e = [[NEW(i) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0;
      BOOL f = [[OLD(c) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0;
      if (e != f) c = -1;
    }
    from[i] = c;
    if (c >= 0) [used addIndex:c];
  }

  NSMutableAttributedString *s = [NSMutableAttributedString new];
  if (a) [s appendAttributedString:[old attributedSubstringFromRange:NSMakeRange(0, NSMaxRange([ol[a - 1] rangeValue]))]];
  for (NSUInteger i = a; i < n - b; i++) {
    if (from[i] >= 0) {
      [s appendAttributedString:mergeLine(NEW(i), [old attributedSubstringFromRange:[ol[from[i]] rangeValue]], OLD(from[i]), plain)];
      continue;
    }
    /* a new line: as the line before it */
    NSDictionary *d = [s length] ? beside(s, [s length] - 1, plain) : beside(old, 0, plain);
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:NEW(i) attributes:d]];
  }
  free(from);
  if (b) {
    NSUInteger x = [ol[m - b] rangeValue].location;
    [s appendAttributedString:[old attributedSubstringFromRange:NSMakeRange(x, [old length] - x)]];
  }
#undef NEW
#undef OLD
  /* a picture's character without a picture (copied as text) */
  for (NSUInteger i = [s length]; i-- > 0; ) {
    unichar c = [[s string] characterAtIndex:i];
    if (c == WDPictureChar || (c == 0xFFFC && ![s attribute:NSAttachmentAttributeName atIndex:i effectiveRange:NULL]))
      [s deleteCharactersInRange:NSMakeRange(i, 1)];
  }
  return s;
}

/* --------------------------------------------------------------- places */

/* the longest piece of a line without a mark of Markdown */
static NSRange wordsOf(NSString *s, NSRange line)
{
  static NSCharacterSet *marks;
  if (!marks) marks = [NSCharacterSet characterSetWithCharactersInString:@"#*_`[]()|<>!~\\\n\u2028\u00A0\uFFFC"];
  NSRange best = NSMakeRange(line.location, 0);
  NSUInteger x = line.location, e = NSMaxRange(line);
  while (x < e) {
    NSRange r = [s rangeOfCharacterFromSet:marks options:0 range:NSMakeRange(x, e - x)];
    NSUInteger y = r.length ? r.location : e, f = x;
    while (f < y && [s characterAtIndex:f] == ' ') f++;
    while (y > f && [s characterAtIndex:y - 1] == ' ') y--;
    if (y - f > best.length) best = NSMakeRange(f, y - f);
    x = r.length ? NSMaxRange(r) : e;
  }
  return best;
}

+ (NSUInteger) place: (NSUInteger)i of: (NSString *)from in: (NSString *)to
{
  NSUInteger n = [from length];
  if (i > n) i = n;
  if (i == 0) return 0;
  if (i == n) return [to length];
  if ([from isEqualToString:to]) return i;
  NSRange line = [from lineRangeForRange:NSMakeRange(i, 0)], w = wordsOf(from, line);
  /* an empty line: the text before it */
  while (!w.length && line.location > 0) {
    line = [from lineRangeForRange:NSMakeRange(line.location - 1, 0)];
    w = wordsOf(from, line);
  }
  if (!w.length) return 0;
  NSString *k = [from substringWithRange:w];
  /* which one of them */
  NSUInteger x = 0, found = 0, last = 0;
  int nth = 0;
  while (x < w.location) {
    NSRange r = [from rangeOfString:k options:NSLiteralSearch range:NSMakeRange(x, NSMaxRange(w) - x)];
    if (!r.length || r.location >= w.location) break;
    nth++;
    x = NSMaxRange(r);
  }
  BOOL any = NO;
  for (x = 0; nth >= 0 && x < [to length]; nth--) {
    NSRange r = [to rangeOfString:k options:NSLiteralSearch range:NSMakeRange(x, [to length] - x)];
    if (!r.length) break;
    any = YES;
    last = r.location;
    x = NSMaxRange(r);
  }
  if (!any) return MIN((NSUInteger)((double)i / n * [to length]), [to length]);
  found = last + (i > w.location ? MIN(i - w.location, w.length) : 0);
  return MIN(found, [to length]);
}

@end
