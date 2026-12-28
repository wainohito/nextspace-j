/*
  WDStyler.m
  WriteMDOL: how the text looks.  See WDStyler.h.
*/

#import "WDStyler.h"

static const CGFloat STEP = 22;

/* ---------------------------------------------------------------- tables */

@implementation WDTableCell
{
  NSArray *rows, *aligns;     /* rows of attributed strings */
  NSMutableArray *natural;    /* the widths of the columns */
  NSString *source;
}

- (id) initWithSource: (NSString *)s
{
  if (!(self = [super init])) return nil;
  NSArray *al, *text = WDTableRows(s, &al);
  NSMutableArray *rs = [NSMutableArray array];
  WDStyler *st = [WDStyler new];
  source = s;
  aligns = al;
  natural = [NSMutableArray array];
  for (NSUInteger c = 0; c < [al count]; c++) [natural addObject:@20];
  for (NSArray *t in text) {
    NSMutableArray *r = [NSMutableArray array];
    for (NSUInteger c = 0; c < [t count]; c++) {
      NSMutableAttributedString *a = [[WDMarkdown readInline:t[c]] mutableCopy];
      if (![rs count]) [a addAttribute:WDStrongKey value:@YES range:NSMakeRange(0, [a length])];
      [st style:NSMakeRange(0, [a length]) of:a];
      NSMutableParagraphStyle *p = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
      int k = [al[c] intValue];
      [p setAlignment:k < 0 ? NSLeftTextAlignment : k > 0 ? NSRightTextAlignment : NSCenterTextAlignment];
      [a addAttribute:NSParagraphStyleAttributeName value:p range:NSMakeRange(0, [a length])];
      natural[c] = @(MAX([natural[c] doubleValue], ceil([a size].width) + 14));
      [r addObject:a];
    }
    [rs addObject:r];
  }
  rows = rs;
  return self;
}

- (id) copyWithZone: (NSZone *)z { return [[WDTableCell alloc] initWithSource:source]; }

/* The columns in a width: the wide ones give way */
- (NSArray *) widthsIn: (CGFloat)w
{
  NSUInteger n = [natural count], left = n;
  CGFloat rest = w;
  NSMutableArray *out = [natural mutableCopy];
  NSMutableIndexSet *fixed = [NSMutableIndexSet indexSet];
  BOOL again = YES;
  while (again && left) {
    again = NO;
    CGFloat fair = rest / left;
    for (NSUInteger c = 0; c < n; c++)
      if (![fixed containsIndex:c] && [natural[c] doubleValue] <= fair) {
        [fixed addIndex:c];
        rest -= [natural[c] doubleValue];
        left--;
        again = YES;
      }
  }
  for (NSUInteger c = 0; c < n; c++)
    if (![fixed containsIndex:c]) out[c] = @(floor(rest / left));
  return out;
}

- (NSArray *) heightsFor: (NSArray *)ws
{
  NSMutableArray *hs = [NSMutableArray array];
  for (NSArray *r in rows) {
    CGFloat h = [[WDStyler bodyFont] defaultLineHeightForFont];
    for (NSUInteger c = 0; c < [r count]; c++)
      if ([natural[c] doubleValue] > [ws[c] doubleValue])
        h = MAX(h, [r[c] boundingRectWithSize:NSMakeSize([ws[c] doubleValue] - 12, 1e5)
                                      options:NSStringDrawingUsesLineFragmentOrigin].size.height);
    [hs addObject:@(ceil(h) + 6)];
  }
  return hs;
}

static CGFloat sum(NSArray *a)
{
  CGFloat s = 0;
  for (NSNumber *n in a) s += [n doubleValue];
  return s;
}

- (NSRect) cellFrameForTextContainer: (NSTextContainer *)tc proposedLineFragment: (NSRect)lf
                       glyphPosition: (NSPoint)p characterIndex: (NSUInteger)i
{
  NSArray *ws = [self widthsIn:NSWidth(lf) - 2];
  CGFloat h = sum([self heightsFor:ws]) + 2, max = [tc containerSize].height - 30;
  return NSMakeRect(0, 0, sum(ws) + 1, MIN(h, max));
}
- (NSSize) cellSize
{
  return NSMakeSize(sum(natural) + 1, sum([self heightsFor:natural]) + 2);
}
- (NSPoint) cellBaselineOffset { return NSZeroPoint; }
- (BOOL) wantsToTrackMouse { return NO; }

- (void) drawWithFrame: (NSRect)f inView: (NSView *)v
{
  NSArray *ws = [self widthsIn:NSWidth(f) - 1], *hs = [self heightsFor:ws];
  CGFloat y = NSMinY(f) + 1, total = sum(ws);
  for (NSUInteger r = 0; r < [rows count]; r++) {
    CGFloat x = NSMinX(f), h = [hs[r] doubleValue];
    if (y + h > NSMaxY(f) + 1) break;
    if (r == 0) {
      [[NSColor colorWithCalibratedWhite:0.88 alpha:1] set];
      NSRectFill(NSMakeRect(x, y, total, h));
    }
    for (NSUInteger c = 0; c < [ws count]; c++) {
      CGFloat w = [ws[c] doubleValue];
      [(NSAttributedString *)rows[r][c] drawInRect:NSMakeRect(x + 6, y + 3, w - 11, h - 4)];
      [[NSColor grayColor] set];
      NSFrameRect(NSMakeRect(x, y, w + 1, h + 1));
      x += w;
    }
    y += h;
  }
}
- (void) drawWithFrame: (NSRect)f inView: (NSView *)v characterIndex: (NSUInteger)i { [self drawWithFrame:f inView:v]; }
@end

/* -------------------------------------------------------------- pictures */

@implementation WDImageCell
{
  NSImage *picture;
  NSString *text;
}
- (id) initWithPicture: (NSImage *)i text: (NSString *)t
{
  if (!(self = [super init])) return nil;
  picture = i;
  text = t;
  return self;
}
- (NSSize) fit: (NSSize)max
{
  if (!picture) {
    NSSize s = [text sizeWithAttributes:@{NSFontAttributeName: [WDStyler bodyFont]}];
    return NSMakeSize(MIN(ceil(s.width) + 14, max.width), ceil(s.height) + 8);
  }
  NSSize s = [picture size];
  CGFloat k = MIN(1, MIN(max.width / MAX(s.width, 1), max.height / MAX(s.height, 1)));
  return NSMakeSize(MAX(1, floor(s.width * k)), MAX(1, floor(s.height * k)));
}
- (NSRect) cellFrameForTextContainer: (NSTextContainer *)tc proposedLineFragment: (NSRect)lf
                       glyphPosition: (NSPoint)p characterIndex: (NSUInteger)i
{
  NSRect r = NSZeroRect;
  r.size = [self fit:NSMakeSize(NSWidth(lf) - 1, [tc containerSize].height - 40)];
  return r;
}
- (NSSize) cellSize { return [self fit:NSMakeSize(450, 600)]; }
- (NSPoint) cellBaselineOffset { return NSZeroPoint; }
- (BOOL) wantsToTrackMouse { return NO; }
- (void) drawWithFrame: (NSRect)f inView: (NSView *)v
{
  if (picture) {
    [picture drawInRect:f fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:YES hints:nil];
    return;
  }
  [[NSColor grayColor] set];
  NSFrameRect(NSInsetRect(f, 1, 1));
  [text drawInRect:NSInsetRect(f, 7, 4) withAttributes:@{NSFontAttributeName: [WDStyler bodyFont],
                                                         NSForegroundColorAttributeName: [NSColor darkGrayColor]}];
}
- (void) drawWithFrame: (NSRect)f inView: (NSView *)v characterIndex: (NSUInteger)i { [self drawWithFrame:f inView:v]; }
@end

/* ---------------------------------------------------------------- styles */

@implementation WDStyler
{
  NSMutableDictionary *cache;
}

- (id) init
{
  if ((self = [super init])) cache = [NSMutableDictionary dictionary];
  return self;
}

+ (NSFont *) bodyFont
{
  static NSFont *f;
  if (!f) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    CGFloat size = [d floatForKey:@"WDBodyFontSize"];
    if (size < 6) size = 12;
    if ([d stringForKey:@"WDBodyFont"]) f = [NSFont fontWithName:[d stringForKey:@"WDBodyFont"] size:size];
    if (!f) f = [NSFont userFontOfSize:size];
  }
  return f;
}

+ (CGFloat) indentOf: (NSDictionary *)p
{
  NSString *s = WDParaStyle(p);
  CGFloat i = WDParaLevel(p) * STEP;
  if ([s isEqualToString:@"code"] || [s isEqualToString:@"raw"]) i += 8;
  return i;
}

static NSFont *bold(NSFont *f)
{
  NSFont *b = [[NSFontManager sharedFontManager] convertFont:f toHaveTrait:NSBoldFontMask];
  return b ? b : f;
}
static NSFont *italic(NSFont *f)
{
  NSFontManager *fm = [NSFontManager sharedFontManager];
  NSFont *i = [fm convertFont:f toHaveTrait:NSItalicFontMask];
  if (i && ([fm traitsOfFont:i] & NSItalicFontMask)) return i;
  /* Japanese fonts have no italic: slanted */
  CGFloat s = [f pointSize], m[6] = {s, 0, s * 0.22, s, 0, 0};
  i = [NSFont fontWithName:[f fontName] matrix:m];
  return i ? i : f;
}

- (NSDictionary *) attributesFor: (NSDictionary *)wd
{
  NSDictionary *p = wd[WDParaKey];
  NSString *s = WDParaStyle(p), *mark = [NSString stringWithFormat:@"%@ %d %d%d%d%d%d", s, WDParaLevel(p),
    wd[WDStrongKey] != nil, wd[WDEmphKey] != nil, wd[WDCodeKey] != nil, wd[WDLinkKey] != nil, wd[WDVerbatimKey] != nil];
  NSDictionary *look = cache[mark];
  if (!look) {
    static const CGFloat sizes[] = {1, 1.8, 1.45, 1.2, 1.1, 1, 0.95};
    int h = WDHeadingLevel(p);
    BOOL code = [s isEqualToString:@"code"], raw = [s isEqualToString:@"raw"], quote = [s isEqualToString:@"quote"];
    NSFont *f = [WDStyler bodyFont];
    CGFloat z = [f pointSize];
    NSColor *c = [NSColor blackColor];
    if (h) f = bold([NSFont fontWithName:[f fontName] size:rint(z * sizes[h])]);
    if (code || raw || wd[WDCodeKey] || wd[WDVerbatimKey]) {
      NSFont *m = [NSFont userFixedPitchFontOfSize:rint([f pointSize] * (raw ? 0.85 : 0.95))];
      if (m) f = m;
    }
    if (wd[WDStrongKey]) f = bold(f);
    if (wd[WDEmphKey]) f = italic(f);
    if (raw || quote || wd[WDVerbatimKey]) c = [NSColor darkGrayColor];
    if (wd[WDLinkKey]) c = [NSColor colorWithCalibratedRed:0.05 green:0.15 blue:0.6 alpha:1];
    CGFloat in = [WDStyler indentOf:p];
    NSMutableParagraphStyle *ps = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
    [ps setHeadIndent:in];
    [ps setFirstLineHeadIndent:in];
    [ps setLineSpacing:h || code || raw ? 0 : rint(z * 0.2)];
    [ps setParagraphSpacing:h ? z * 0.35 : code || raw ? 0 : WDIsList(p) ? z * 0.2 : z * 0.6];
    [ps setParagraphSpacingBefore:h ? z * (h < 3 ? 0.9 : 0.6) : 0];
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObjectsAndKeys:f, NSFontAttributeName,
      [ps copy], NSParagraphStyleAttributeName, c, NSForegroundColorAttributeName, nil];
    if (wd[WDCodeKey]) d[NSBackgroundColorAttributeName] = [NSColor colorWithCalibratedWhite:0.92 alpha:1];
    if (wd[WDLinkKey]) d[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
    look = cache[mark] = [d copy];
  }
  NSMutableDictionary *d = [look mutableCopy];
  [d addEntriesFromDictionary:wd];
  return d;
}

+ (NSDictionary *) marksOf: (NSDictionary *)attrs
{
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (NSString *k in @[WDParaKey, WDStrongKey, WDEmphKey, WDCodeKey, WDStrikeKey, WDLinkKey, WDImageKey, WDTableKey, WDVerbatimKey, WDSourceKey])
    if (attrs[k]) d[k] = attrs[k];
  return d;
}

- (NSTextAttachment *) attachmentFor: (NSDictionary *)wd
{
  NSTextAttachment *a = [NSTextAttachment new];
  if (wd[WDTableKey]) {
    [a setAttachmentCell:[[WDTableCell alloc] initWithSource:wd[WDTableKey]]];
    return a;
  }
  NSDictionary *d = wd[WDImageKey];
  NSString *u = d[@"u"];
  NSImage *i = nil;
  if ([u hasPrefix:@"file://"]) u = [u substringFromIndex:7];
  if ([u length] && [u rangeOfString:@"://"].location == NSNotFound) {
    NSString *plain = [u stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    for (NSString *n in @[u, plain ? plain : u]) {
      NSString *path = [n isAbsolutePath] ? n : [self.directory stringByAppendingPathComponent:n];
      if (path && [[NSFileManager defaultManager] isReadableFileAtPath:path] && (i = [[NSImage alloc] initWithContentsOfFile:path])) {
        NSFileWrapper *w = [[NSFileWrapper alloc] initWithPath:path];
        if (w) a = [[NSTextAttachment alloc] initWithFileWrapper:w];
        break;
      }
    }
  }
  NSString *t = [d[@"alt"] length] ? d[@"alt"] : [u length] ? u : @"?";
  [a setAttachmentCell:[[WDImageCell alloc] initWithPicture:i text:t]];
  return a;
}

- (void) style: (NSRange)r of: (NSMutableAttributedString *)s
{
  NSUInteger x = r.location, end = NSMaxRange(r);
  while (x < end) {
    NSRange er;
    NSDictionary *a = [s attributesAtIndex:x effectiveRange:&er];
    er = NSIntersectionRange(er, r);
    NSMutableDictionary *n = [[self attributesFor:[WDStyler marksOf:a]] mutableCopy];
    if (a[NSAttachmentAttributeName]) n[NSAttachmentAttributeName] = a[NSAttachmentAttributeName];
    else if (a[WDTableKey] || a[WDImageKey]) n[NSAttachmentAttributeName] = [self attachmentFor:a];
    [s setAttributes:n range:er];
    x = NSMaxRange(er);
  }
  /* the last line of code has the space of a paragraph after it */
  x = r.location;
  while (x < end) {
    NSRange pr = [[s string] paragraphRangeForRange:NSMakeRange(x, 0)];
    NSDictionary *p = [s attribute:WDParaKey atIndex:x effectiveRange:NULL];
    NSString *st = WDParaStyle(p);
    if ([st isEqualToString:@"code"] || [st isEqualToString:@"raw"]) {
      NSDictionary *q = NSMaxRange(pr) < [s length] ? [s attribute:WDParaKey atIndex:NSMaxRange(pr) effectiveRange:NULL] : nil;
      if (![q isEqual:p]) {
        NSMutableParagraphStyle *ps = [[s attribute:NSParagraphStyleAttributeName atIndex:x effectiveRange:NULL] mutableCopy];
        [ps setParagraphSpacing:[[WDStyler bodyFont] pointSize] * 0.6];
        NSRange all = NSIntersectionRange(pr, NSMakeRange(0, [s length]));
        [s addAttribute:NSParagraphStyleAttributeName value:ps range:all];
      }
    }
    x = MAX(NSMaxRange(pr), x + 1);
  }
}

- (NSAttributedString *) table: (NSString *)source
{
  NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:@"\uFFFC"
    attributes:@{WDParaKey: WDPara(@"table", 0), WDTableKey: source}];
  [self style:NSMakeRange(0, 1) of:a];
  return a;
}

/* ------------------------------------------------------------------- RTF */

/* After \uN an RTF file has the character once more for readers without
   Unicode ("?" or \'xx, as many as \ucN says: 1 unless it says so).
   GNUstep's reader takes them for text (it writes \uc0 itself) */
static NSData *withoutFallbacks(NSData *d)
{
  const char *b = [d bytes];
  NSUInteger n = [d length], i = 0;
  NSMutableData *out = [NSMutableData dataWithCapacity:n];
  NSMutableArray *outer = [NSMutableArray array];
  int uc = 1;
  while (i < n) {
    NSUInteger j = i + 1;
    if (b[i] == '{') [outer addObject:@(uc)];
    else if (b[i] == '}') {
      if ([outer count]) { uc = [[outer lastObject] intValue]; [outer removeLastObject]; }
    } else if (b[i] == '\\' && j < n) {
      NSUInteger w = j;
      while (j < n && isalpha((unsigned char)b[j])) j++;
      if (j == w) j++;                           /* \' \{ \~ ... */
      else {
        NSUInteger l = j - w, p = j;
        if (j < n && b[j] == '-') j++;
        while (j < n && isdigit((unsigned char)b[j])) j++;
        BOOL number = j > p && isdigit((unsigned char)b[j - 1]);
        long v = number ? strtol([[[NSString alloc] initWithBytes:b + p length:MIN(j - p, 12) encoding:NSASCIIStringEncoding] UTF8String], NULL, 10) : 0;
        if (j < n && b[j] == ' ') j++;
        if (l == 2 && !strncmp(b + w, "uc", 2) && number) uc = MAX(0, MIN(v, 100));
        else if (l == 3 && !strncmp(b + w, "bin", 3) && v > 0) j = MIN(n, j + v);
        else if (l == 1 && b[w] == 'u' && number) {
          [out appendData:[[NSString stringWithFormat:@"\\u%ld ", v] dataUsingEncoding:NSASCIIStringEncoding]];
          for (int k = 0; k < uc && j < n; ) {
            if (b[j] == '{' || b[j] == '}') break;
            if (b[j] == '\r' || b[j] == '\n') { j++; continue; }
            if (b[j] != '\\') j++;
            else if (j + 1 < n && b[j + 1] == '\'') j = MIN(n, j + 4);
            else if (j + 1 < n && isalpha((unsigned char)b[j + 1])) break;      /* (not one: the text goes on) */
            else j = MIN(n, j + 2);
            k++;
          }
          i = j;
          continue;
        }
      }
    }
    [out appendBytes:b + i length:j - i];
    i = j;
  }
  return out;
}

/* GNUstep's RTF reader drops the characters over U+FFFF (written as two
   \\u): they are read as characters of the private use area, then put back */
static NSData *withoutPairs(NSData *d, NSMutableArray *pairs)
{
  const char *b = [d bytes];
  NSUInteger n = [d length], i = 0, from = 0;
  NSMutableData *out = [NSMutableData data];
  while (i + 4 < n) {
    if (b[i] != '\\') { i++; continue; }
    if (b[i + 1] != 'u' || !(b[i + 2] == '-' || isdigit(b[i + 2]))) { i += 2; continue; }
    int v[2] = {0, 0}, k;
    NSUInteger j = i;
    for (k = 0; k < 2; k++) {
      if (j + 3 >= n || b[j] != '\\' || b[j + 1] != 'u') break;
      NSUInteger e = j + 2;
      BOOL minus = b[e] == '-';
      if (minus) e++;
      NSUInteger s = e;
      while (e < n && e - s < 6 && isdigit(b[e])) v[k] = v[k] * 10 + b[e++] - '0';
      if (e == s) break;
      if (minus) v[k] = 65536 - v[k];
      if (e < n && b[e] == ' ') e++;
      j = e;
    }
    if (k == 2 && v[0] >= 0xD800 && v[0] < 0xDC00 && v[1] >= 0xDC00 && v[1] < 0xE000) {
      unichar c[2] = {v[0], v[1]};
      NSString *p = [NSString stringWithCharacters:c length:2];
      NSUInteger x = [pairs indexOfObject:p];
      if (x == NSNotFound) { x = [pairs count]; [pairs addObject:p]; }
      if (x < 6000) {
        [out appendBytes:b + from length:i - from];
        [out appendData:[[NSString stringWithFormat:@"\\u%d ", (int)(0xE000 + x) - 65536] dataUsingEncoding:NSASCIIStringEncoding]];
        i = from = j;
        continue;
      }
    }
    i += 2;
  }
  [out appendBytes:b + from length:n - from];
  return out;
}

+ (NSAttributedString *) readRTF: (NSFileWrapper *)w
{
  NSMutableArray *pairs = [NSMutableArray array];
  NSAttributedString *a;
  if ([w isDirectory]) {
    NSMutableDictionary *d = [[w fileWrappers] mutableCopy];
    NSString *k = @"TXT.rtf";
    NSData *t = [d[k] regularFileContents];
    if (!t) return nil;
    NSFileWrapper *f = [[NSFileWrapper alloc] initRegularFileWithContents:withoutPairs(withoutFallbacks(t), pairs)];
    [f setPreferredFilename:k];
    d[k] = f;
    a = [[NSAttributedString alloc] initWithRTFDFileWrapper:[[NSFileWrapper alloc] initDirectoryWithFileWrappers:d] documentAttributes:NULL];
  } else {
    NSData *t = [w regularFileContents];
    if ([t length] < 5 || memcmp([t bytes], "{\\rtf", 5)) return nil;
    a = [[NSAttributedString alloc] initWithRTF:withoutPairs(withoutFallbacks(t), pairs) documentAttributes:NULL];
  }
  if (![pairs count] || !a) return a;
  NSMutableAttributedString *m = [a mutableCopy];
  for (NSUInteger i = [m length]; i-- > 0; ) {
    unichar c = [[m string] characterAtIndex:i];
    if (c >= 0xE000 && c < 0xE000 + [pairs count]) [m replaceCharactersInRange:NSMakeRange(i, 1) withString:pairs[c - 0xE000]];
  }
  return m;
}

static NSString *markerOf(NSDictionary *p, int number)
{
  NSString *s = WDParaStyle(p);
  if ([s isEqualToString:@"ul"]) return @"\u2022\t";
  if ([s isEqualToString:@"ol"]) return [NSString stringWithFormat:@"%d.\t", number];
  if ([s isEqualToString:@"task"]) return p[@"c"] ? @"\u2611\t" : @"\u2610\t";
  return nil;
}

- (NSAttributedString *) exported: (NSAttributedString *)src
{
  NSMutableAttributedString *s = [src mutableCopy];
  NSUInteger x = 0;
  int count[16] = {0}, depth = 0;
  while (x < [s length]) {
    NSRange pr = [[s string] paragraphRangeForRange:NSMakeRange(x, 0)];
    NSDictionary *a = [s attributesAtIndex:x effectiveRange:NULL], *p = a[WDParaKey];
    if (a[WDTableKey]) {
      NSString *t = [a[WDTableKey] stringByReplacingOccurrencesOfString:@"\n" withString:@"\u2028"];
      NSMutableDictionary *d = [[self attributesFor:@{WDParaKey: WDPara(@"raw", 0)}] mutableCopy];
      d[WDParaKey] = p;
      [s replaceCharactersInRange:NSMakeRange(x, 1) withAttributedString:[[NSAttributedString alloc] initWithString:t attributes:d]];
      x += NSMaxRange(pr) - pr.location - 1 + [t length];
      continue;
    }
    if (WDIsList(p)) {
      int l = MIN(15, MAX(1, WDParaLevel(p)));
      if (l > depth) count[l] = p[@"n"] ? [p[@"n"] intValue] : 1; else count[l]++;
      depth = l;
      NSString *m = markerOf(p, count[l]);
      NSMutableDictionary *d = [a mutableCopy];
      [d removeObjectForKey:NSAttachmentAttributeName];
      NSMutableParagraphStyle *ps = [a[NSParagraphStyleAttributeName] mutableCopy];
      [ps setFirstLineHeadIndent:MAX(0, [ps headIndent] - 16)];
      [ps setTabStops:@[[[NSTextTab alloc] initWithType:NSLeftTabStopType location:[ps headIndent]]]];
      [s insertAttributedString:[[NSAttributedString alloc] initWithString:m attributes:d] atIndex:x];
      pr.length += [m length];
      [s addAttribute:NSParagraphStyleAttributeName value:ps range:pr];
    } else if (!WDParaLevel(p) || [WDParaStyle(p) isEqualToString:@"quote"])
      depth = 0;
    x = NSMaxRange(pr);
  }
  /* the links as RTF has them */
  for (x = 0; x < [s length]; ) {
    NSRange r;
    NSDictionary *l = [s attribute:WDLinkKey atIndex:x effectiveRange:&r];
    if (l[@"u"]) [s addAttribute:NSLinkAttributeName value:l[@"u"] range:r];
    x = NSMaxRange(r);
  }
  /* ours are not RTF's */
  for (NSString *k in @[WDParaKey, WDStrongKey, WDEmphKey, WDCodeKey, WDStrikeKey, WDLinkKey, WDImageKey, WDTableKey, WDVerbatimKey, WDSourceKey])
    [s removeAttribute:k range:NSMakeRange(0, [s length])];
  return s;
}

@end
