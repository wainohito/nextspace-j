/*
  MarkdownRenderer.m
  TextEdit (NEXTSPACE-J): Markdown text as formatted (rich) text.

  A small renderer of its own (no library): blocks first (line by line),
  then the text of each block (emphasis, code, links...).  It does not
  have to be complete CommonMark: it shows the usual README, notes and
  documentation well and never fails (what it does not know is shown as
  text).
*/

#import "MarkdownRenderer.h"

/* The anchor (#name) of a heading, for links inside the document */
NSString *MarkdownAnchorAttributeName = @"MarkdownAnchor";

/* A horizontal line as a text attachment: the width of the text (or a given
   width) */
@interface MarkdownRuleCell : NSTextAttachmentCell
{
  CGFloat width, height;
  NSColor *color;
}
- (id) initWithWidth: (CGFloat)w height: (CGFloat)h color: (NSColor *)c;
@end

@implementation MarkdownRuleCell
- (id) initWithWidth: (CGFloat)w height: (CGFloat)h color: (NSColor *)c
{
  self = [super init];
  width = w, height = h;
  color = [c retain];
  return self;
}
- (void) dealloc
{
  [color release];
  [super dealloc];
}
- (NSSize) cellSize
{
  return NSMakeSize(width > 0 ? width : 400, height);
}
- (NSRect) cellFrameForTextContainer: (NSTextContainer *)container
                proposedLineFragment: (NSRect)fragment
                       glyphPosition: (NSPoint)position
                      characterIndex: (NSUInteger)index
{
  CGFloat w = width;
  if (w <= 0)
    w = MAX(10, NSMaxX(fragment) - [container lineFragmentPadding] * 2 - position.x - fragment.origin.x);
  return NSMakeRect(0, 0, w, height);
}
- (NSPoint) cellBaselineOffset
{
  return NSZeroPoint;
}
- (void) drawWithFrame: (NSRect)frame inView: (NSView *)view
{
  [color set];
  NSRectFill(NSMakeRect(frame.origin.x, NSMidY(frame), frame.size.width, 1));
}
- (BOOL) wantsToTrackMouse
{
  return NO;
}
@end

static NSAttributedString *ruleString(CGFloat width, CGFloat height, NSColor *color)
{
  NSTextAttachment *att = [[[NSTextAttachment alloc] init] autorelease];
  MarkdownRuleCell *cell = [[[MarkdownRuleCell alloc] initWithWidth:width height:height color:color] autorelease];
  [att setAttachmentCell:cell];
  return [NSAttributedString attributedStringWithAttachment:att];
}

/* --------------------------------------------------------------- lines */

static NSUInteger leadingSpaces(NSString *line)
{
  NSUInteger i = 0, n = [line length];
  while (i < n && [line characterAtIndex:i] == ' ')
    i++;
  return i;
}

static BOOL isBlank(NSString *line)
{
  return [[line stringByTrimmingCharactersInSet:
                  [NSCharacterSet whitespaceCharacterSet]] length] == 0;
}

static NSString *trimmed(NSString *s)
{
  return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

/* At most n spaces off the start */
static NSString *dropIndent(NSString *line, NSUInteger n)
{
  NSUInteger sp = leadingSpaces(line);
  return [line substringFromIndex:MIN(sp, n)];
}

/* Tabs as spaces (to the next multiple of 4) */
static NSString *expandTabs(NSString *line)
{
  if ([line rangeOfString:@"\t"].location == NSNotFound)
    return line;
  NSMutableString *s = [NSMutableString string];
  NSUInteger col = 0, i, n = [line length];
  for (i = 0; i < n; i++) {
    unichar c = [line characterAtIndex:i];
    if (c == '\t') {
      do { [s appendString:@" "]; col++; } while (col % 4);
    } else {
      [s appendFormat:@"%C", c];
      col++;
    }
  }
  return s;
}

/* "---", "***", "___" (spaces between allowed) */
static BOOL isRule(NSString *line)
{
  NSString *t = trimmed(line);
  if (leadingSpaces(line) > 3 || [t length] < 3)
    return NO;
  unichar c = [t characterAtIndex:0];
  if (c != '-' && c != '*' && c != '_')
    return NO;
  NSUInteger i, count = 0;
  for (i = 0; i < [t length]; i++) {
    unichar d = [t characterAtIndex:i];
    if (d == c)
      count++;
    else if (d != ' ' && d != '\t')
      return NO;
  }
  return count >= 3;
}

/* "# Heading": the level (0: none) and its text */
static int atxHeading(NSString *line, NSString **text)
{
  if (leadingSpaces(line) > 3)
    return 0;
  NSString *t = trimmed(line);
  int level = 0;
  while (level < (int)[t length] && [t characterAtIndex:level] == '#')
    level++;
  if (level < 1 || level > 6)
    return 0;
  if ((int)[t length] > level && [t characterAtIndex:level] != ' ' && [t characterAtIndex:level] != '\t')
    return 0;
  NSString *rest = trimmed([t substringFromIndex:level]);
  /* closing #s */
  NSUInteger e = [rest length];
  while (e > 0 && [rest characterAtIndex:e - 1] == '#')
    e--;
  if (e == 0 || [rest characterAtIndex:e - 1] == ' ')
    rest = trimmed([rest substringToIndex:e]);
  if (text)
    *text = rest;
  return level;
}

/* "```" or "~~~": the fence (nil: none) */
static NSString *fenceOf(NSString *line)
{
  if (leadingSpaces(line) > 3)
    return nil;
  NSString *t = trimmed(line);
  if ([t length] < 3)
    return nil;
  unichar c = [t characterAtIndex:0];
  if (c != '`' && c != '~')
    return nil;
  NSUInteger n = 0;
  while (n < [t length] && [t characterAtIndex:n] == c)
    n++;
  if (n < 3)
    return nil;
  if (c == '`' && [[t substringFromIndex:n] rangeOfString:@"`"].location != NSNotFound)
    return nil;
  return [t substringToIndex:n];
}

/* A list item: its marker; *content: the column of its text; *number: of
   an ordered list (-1: bullet) */
static BOOL listItem(NSString *line, NSUInteger *content, long *number, unichar *bullet)
{
  NSUInteger sp = leadingSpaces(line), n = [line length], i = sp;
  if (i >= n)
    return NO;
  unichar c = [line characterAtIndex:i];
  if (c == '-' || c == '*' || c == '+') {
    i++;
    if (number) *number = -1;
    if (bullet) *bullet = c;
  } else if (c >= '0' && c <= '9') {
    long v = 0;
    NSUInteger digits = 0;
    while (i < n && [line characterAtIndex:i] >= '0' && [line characterAtIndex:i] <= '9' && digits < 9) {
      v = v * 10 + ([line characterAtIndex:i] - '0');
      i++, digits++;
    }
    if (i >= n || ([line characterAtIndex:i] != '.' && [line characterAtIndex:i] != ')'))
      return NO;
    if (bullet) *bullet = [line characterAtIndex:i];
    i++;
    if (number) *number = v;
  } else {
    return NO;
  }
  if (i < n && [line characterAtIndex:i] != ' ')
    return NO;
  /* the text starts after 1-4 spaces */
  NSUInteger j = i;
  while (j < n && [line characterAtIndex:j] == ' ' && j - i < 4)
    j++;
  if (j >= n)            /* empty item */
    j = i + 1;
  if (content) *content = j;
  return YES;
}

/* The cells of a table row (| a | b |) */
static NSArray *tableCells(NSString *line)
{
  NSString *t = trimmed(line);
  NSMutableArray *cells = [NSMutableArray array];
  NSMutableString *cell = [NSMutableString string];
  NSUInteger i, n = [t length];
  BOOL code = NO;
  if (n && [t characterAtIndex:0] == '|')
    t = [t substringFromIndex:1], n--;
  for (i = 0; i < n; i++) {
    unichar c = [t characterAtIndex:i];
    if (c == '\\' && i + 1 < n && [t characterAtIndex:i + 1] == '|') {
      [cell appendString:@"|"];
      i++;
    } else if (c == '`') {
      code = !code;
      [cell appendString:@"`"];
    } else if (c == '|' && !code) {
      [cells addObject:trimmed(cell)];
      cell = [NSMutableString string];
    } else {
      [cell appendFormat:@"%C", c];
    }
  }
  if ([trimmed(cell) length] || ![t hasSuffix:@"|"])
    [cells addObject:trimmed(cell)];
  return cells;
}

/* "|---|:---:|": the alignment of each column (nil: not such a row) */
static NSArray *tableAlignments(NSString *line)
{
  if ([line rangeOfString:@"-"].location == NSNotFound)
    return nil;
  NSArray *cells = tableCells(line);
  if (![cells count] || ([cells count] == 1 && [line rangeOfString:@"|"].location == NSNotFound))
    return nil;
  NSMutableArray *a = [NSMutableArray array];
  for (NSString *c in cells) {
    NSUInteger i, n = [c length];
    if (n == 0)
      return nil;
    for (i = 0; i < n; i++) {
      unichar d = [c characterAtIndex:i];
      if (d != '-' && d != ':' && !(i > 0 && i < n - 1 && d == ' '))
        return nil;
    }
    BOOL left = [c hasPrefix:@":"], right = [c hasSuffix:@":"];
    [a addObject:[NSNumber numberWithInt:(left && right) ? NSCenterTextAlignment
                                         : right ? NSRightTextAlignment : NSLeftTextAlignment]];
  }
  return a;
}

/* Width in columns of a monospaced font (East Asian characters: 2) */
static NSUInteger columns(NSString *s)
{
  NSUInteger w = 0, i;
  for (i = 0; i < [s length]; i++) {
    unichar c = [s characterAtIndex:i];
    w += (c >= 0x1100 && !(c >= 0xFF61 && c <= 0xFFDC) && !(c >= 0xD800 && c <= 0xDFFF)) ? 2 : 1;
  }
  return w;
}

static BOOL isCJK(unichar c)
{
  return c >= 0x2E80 && !(c >= 0xD800 && c <= 0xDFFF);
}

/* The anchor of a heading as GitHub makes it */
static NSString *anchorOf(NSString *text)
{
  NSMutableString *s = [NSMutableString string];
  NSString *l = [text lowercaseString];
  NSUInteger i;
  for (i = 0; i < [l length]; i++) {
    unichar c = [l characterAtIndex:i];
    if (c == ' ')
      [s appendString:@"-"];
    else if (c == '-' || c == '_' || [[NSCharacterSet alphanumericCharacterSet] characterIsMember:c])
      [s appendFormat:@"%C", c];
  }
  return s;
}

/* ----------------------------------------------------------- the renderer */

@interface MarkdownRenderer (Private)
- (id) initWithFont: (NSFont *)font directory: (NSString *)directory;
- (void) blocks: (NSArray *)lines into: (NSMutableAttributedString *)out
         indent: (CGFloat)indent quote: (int)quote depth: (int)depth tight: (BOOL)tight;
- (NSMutableAttributedString *) inlines: (NSString *)s attributes: (NSDictionary *)attrs;
@end

@implementation MarkdownRenderer

+ (BOOL) isMarkdownPath: (NSString *)path
{
  NSString *e = [[path pathExtension] lowercaseString];
  return [e isEqualToString:@"md"] || [e isEqualToString:@"markdown"]
    || [e isEqualToString:@"mdown"] || [e isEqualToString:@"mkd"]
    || [e isEqualToString:@"mkdn"];
}

+ (NSAttributedString *) attributedStringFromMarkdown: (NSString *)source
                                                 font: (NSFont *)font
                                            directory: (NSString *)directory
{
  MarkdownRenderer *r = [[self alloc] initWithFont:font directory:directory];
  NSMutableAttributedString *out = [[[NSMutableAttributedString alloc] init] autorelease];
  NSMutableArray *lines = [NSMutableArray array];
  NSString *text = [[source stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
                     stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
  NSString *fence = nil;

  /* the link references ([label]: url "title") are taken out first */
  for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
    line = expandTabs(line);
    if (fence == nil && fenceOf(line))
      fence = fenceOf(line);
    else if (fence && [trimmed(line) hasPrefix:fence])
      fence = nil;
    else if (fence == nil && leadingSpaces(line) < 4) {
      NSString *t = trimmed(line);
      NSRange close = [t rangeOfString:@"]:"];
      if ([t hasPrefix:@"["] && close.location != NSNotFound && close.location > 1
          && ![t hasPrefix:@"[^"]) {
        NSString *label = [[t substringWithRange:NSMakeRange(1, close.location - 1)] lowercaseString];
        NSArray *parts = [trimmed([t substringFromIndex:NSMaxRange(close)])
                             componentsSeparatedByString:@" "];
        NSString *url = [parts count] ? [parts objectAtIndex:0] : @"";
        if ([url hasPrefix:@"<"] && [url hasSuffix:@">"] && [url length] >= 2)
          url = [url substringWithRange:NSMakeRange(1, [url length] - 2)];
        if ([url length]) {
          [r->references setObject:url forKey:label];
          continue;
        }
      }
    }
    [lines addObject:line];
  }
  /* front matter (--- ... --- at the start, as Jekyll and Hugo use) */
  if ([lines count] > 2 && [[lines objectAtIndex:0] isEqualToString:@"---"]) {
    NSUInteger i;
    for (i = 1; i < [lines count]; i++)
      if ([[lines objectAtIndex:i] isEqualToString:@"---"] || [[lines objectAtIndex:i] isEqualToString:@"..."])
        break;
    if (i < [lines count] && i < 60) {
      NSArray *meta = [lines subarrayWithRange:NSMakeRange(0, i + 1)];
      [lines removeObjectsInRange:NSMakeRange(0, i + 1)];
      [lines insertObject:@"```" atIndex:0];
      [lines insertObjects:[meta subarrayWithRange:NSMakeRange(1, [meta count] - 2)]
                 atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, [meta count] - 2)]];
      [lines insertObject:@"```" atIndex:[meta count] - 1];
    }
  }
  [r blocks:lines into:out indent:0 quote:0 depth:0 tight:NO];
  /* no empty line at the end */
  while ([out length] && [[out string] characterAtIndex:[out length] - 1] == '\n')
    [out deleteCharactersInRange:NSMakeRange([out length] - 1, 1)];
  [r release];
  return out;
}

- (id) initWithFont: (NSFont *)font directory: (NSString *)directory
{
  self = [super init];
  baseFont = [font retain];
  size = [font pointSize];
  baseDirectory = [directory copy];
  references = [[NSMutableDictionary alloc] init];
  return self;
}

- (void) dealloc
{
  [baseFont release];
  [baseDirectory release];
  [references release];
  [super dealloc];
}

/* ----------------------------------------------------------- fonts, styles */

static NSFont *withTrait(NSFont *font, NSFontTraitMask trait)
{
  NSFontManager *fm = [NSFontManager sharedFontManager];
  NSFont *f = [fm convertFont:font toHaveTrait:trait];
  return f ? f : font;
}

- (NSFont *) monoFontOfSize: (CGFloat)s
{
  NSFont *f = [NSFont userFixedPitchFontOfSize:s];
  return f ? f : baseFont;
}

- (NSDictionary *) textAttributes: (int)quote
{
  NSColor *color = quote ? [NSColor darkGrayColor] : [NSColor blackColor];
  return [NSDictionary dictionaryWithObjectsAndKeys:
                         baseFont, NSFontAttributeName,
                         color, NSForegroundColorAttributeName, nil];
}

- (NSMutableParagraphStyle *) styleIndent: (CGFloat)indent
                                    first: (CGFloat)first
                                    after: (CGFloat)after
{
  NSMutableParagraphStyle *p = [[[NSParagraphStyle defaultParagraphStyle] mutableCopy] autorelease];
  [p setHeadIndent:indent];
  [p setFirstLineHeadIndent:first];
  [p setParagraphSpacing:after];
  [p setTabStops:[NSArray array]];
  [p setLineSpacing:size * 0.15];
  return p;
}

/* A paragraph: the text and the end of the line in its style */
- (void) emit: (NSMutableAttributedString *)text style: (NSParagraphStyle *)style
         into: (NSMutableAttributedString *)out
{
  NSUInteger start = [out length];
  [out appendAttributedString:text];
  NSDictionary *last = [text length] ? [text attributesAtIndex:[text length] - 1 effectiveRange:NULL]
                                     : [NSDictionary dictionaryWithObject:baseFont forKey:NSFontAttributeName];
  NSMutableDictionary *nl = [[last mutableCopy] autorelease];
  [nl removeObjectForKey:NSLinkAttributeName];
  [nl removeObjectForKey:NSUnderlineStyleAttributeName];
  [nl removeObjectForKey:NSBackgroundColorAttributeName];
  [out appendAttributedString:[[[NSAttributedString alloc] initWithString:@"\n" attributes:nl] autorelease]];
  [out addAttribute:NSParagraphStyleAttributeName value:style
              range:NSMakeRange(start, [out length] - start)];
}

/* ------------------------------------------------------------------ blocks */

/* The prefix of a list item (its bullet or number), put before the first
   paragraph of the item */
static NSMutableAttributedString *pendingPrefix;
static CGFloat pendingFirst;
static BOOL prefixTaken;

/* The tab after a list item's bullet: at the item's text */
static void prefixTab(NSMutableParagraphStyle *p, CGFloat indent)
{
  if (prefixTaken)
    [p setTabStops:[NSArray arrayWithObject:
                              [[[NSTextTab alloc] initWithType:NSLeftTabStopType location:indent] autorelease]]];
  prefixTaken = NO;
}

- (NSMutableAttributedString *) takePrefix: (NSMutableAttributedString *)text first: (CGFloat *)first
{
  prefixTaken = NO;
  if (pendingPrefix) {
    prefixTaken = YES;
    [text insertAttributedString:pendingPrefix atIndex:0];
    *first = pendingFirst;
    [pendingPrefix release];
    pendingPrefix = nil;
  }
  return text;
}

/* A list item's bullet before a block that is not a paragraph: alone */
- (void) flushPrefix: (NSMutableAttributedString *)out indent: (CGFloat)indent
{
  if (pendingPrefix) {
    CGFloat first = indent;
    NSMutableAttributedString *t = [self takePrefix:[[[NSMutableAttributedString alloc] init] autorelease]
                                              first:&first];
    NSMutableParagraphStyle *p = [self styleIndent:indent first:first after:0];
    prefixTab(p, indent);
    [self emit:t style:p into:out];
  }
}

- (void) heading: (NSString *)text level: (int)level into: (NSMutableAttributedString *)out
          indent: (CGFloat)indent quote: (int)quote
{
  static const CGFloat scale[] = {0, 1.8, 1.5, 1.25, 1.1, 1.0, 0.9};
  NSFont *font = withTrait([NSFont fontWithName:[baseFont fontName] size:size * scale[level]], NSBoldFontMask);
  NSMutableDictionary *a = [[[self textAttributes:quote] mutableCopy] autorelease];
  if (font)
    [a setObject:font forKey:NSFontAttributeName];
  if (level == 6)
    [a setObject:[NSColor darkGrayColor] forKey:NSForegroundColorAttributeName];
  NSMutableAttributedString *t = [self inlines:text attributes:a];
  [t addAttribute:MarkdownAnchorAttributeName value:anchorOf([t string]) range:NSMakeRange(0, [t length])];
  CGFloat first = indent;
  [self takePrefix:t first:&first];
  NSMutableParagraphStyle *p = [self styleIndent:indent first:first after:size * (level <= 2 ? 0.5 : 0.35)];
  prefixTab(p, indent);
  if ([out length])
    [p setParagraphSpacingBefore:size * (level <= 2 ? 1.0 : 0.6)];
  [self emit:t style:p into:out];
  if (level <= 2) {
    /* a thin line under the large headings */
    NSMutableParagraphStyle *rp = [self styleIndent:indent first:indent after:size * 0.6];
    [rp setLineSpacing:0];
    [self emit:[[ruleString(0, size * 0.5, [NSColor lightGrayColor]) mutableCopy] autorelease] style:rp into:out];
    /* (the paragraph spacing after the heading itself is the line) */
    [p setParagraphSpacing:0];
  }
}

- (void) rule: (NSMutableAttributedString *)out indent: (CGFloat)indent
{
  NSMutableParagraphStyle *rp = [self styleIndent:indent first:indent after:size * 0.9];
  [rp setParagraphSpacingBefore:size * 0.3];
  [self emit:[[ruleString(0, size * 0.6, [NSColor grayColor]) mutableCopy] autorelease] style:rp into:out];
}

- (void) code: (NSArray *)lines into: (NSMutableAttributedString *)out indent: (CGFloat)indent
{
  NSFont *mono = [self monoFontOfSize:size * 0.92];
  NSColor *bg = [NSColor colorWithCalibratedWhite:0.93 alpha:1.0];
  NSUInteger width = 0, i;
  for (NSString *l in lines)
    width = MAX(width, columns(l));
  width = MIN(width + 1, 100);
  [self flushPrefix:out indent:indent];
  NSMutableArray *ls = [[lines mutableCopy] autorelease];
  while ([ls count] && isBlank([ls lastObject]))
    [ls removeLastObject];
  if ([ls count] == 0)
    [ls addObject:@""];
  for (i = 0; i < [ls count]; i++) {
    NSMutableString *l = [NSMutableString stringWithFormat:@" %@", [ls objectAtIndex:i]];
    NSUInteger w = columns(l);
    while (w < width + 1) {
      [l appendString:@" "];
      w++;
    }
    NSDictionary *a = [NSDictionary dictionaryWithObjectsAndKeys:mono, NSFontAttributeName,
                                    [NSColor blackColor], NSForegroundColorAttributeName,
                                    bg, NSBackgroundColorAttributeName, nil];
    NSMutableAttributedString *t = [[[NSMutableAttributedString alloc] initWithString:l attributes:a] autorelease];
    NSMutableParagraphStyle *p = [self styleIndent:indent + size * 0.6 first:indent + size * 0.6
                                             after:(i + 1 == [ls count]) ? size * 0.8 : 0];
    [p setLineSpacing:0];
    if (i == 0)
      [p setParagraphSpacingBefore:size * 0.2];
    [self emit:t style:p into:out];
  }
}

- (void) table: (NSArray *)rows alignments: (NSArray *)align into: (NSMutableAttributedString *)out
        indent: (CGFloat)indent quote: (int)quote
{
  NSUInteger ncol = [align count], r, c;
  NSMutableArray *cells = [NSMutableArray array];   /* of rows of attributed strings */
  CGFloat *w = calloc(ncol, sizeof(CGFloat));
  [self flushPrefix:out indent:indent];
  for (r = 0; r < [rows count]; r++) {
    NSArray *texts = tableCells([rows objectAtIndex:r]);
    NSMutableDictionary *a = [[[self textAttributes:quote] mutableCopy] autorelease];
    if (r == 0)
      [a setObject:withTrait(baseFont, NSBoldFontMask) forKey:NSFontAttributeName];
    NSMutableArray *row = [NSMutableArray array];
    for (c = 0; c < ncol; c++) {
      NSString *s = c < [texts count] ? [texts objectAtIndex:c] : @"";
      NSMutableAttributedString *t = [self inlines:s attributes:a];
      w[c] = MAX(w[c], [t size].width);
      [row addObject:t];
    }
    [cells addObject:row];
  }
  /* the columns: tab stops at their left, center or right */
  CGFloat gap = size * 1.5, x = indent + size * 0.5;
  NSMutableArray *tabs = [NSMutableArray array];
  for (c = 0; c < ncol; c++) {
    int al = [[align objectAtIndex:c] intValue];
    if (al == NSRightTextAlignment)
      [tabs addObject:[[[NSTextTab alloc] initWithType:NSRightTabStopType location:x + w[c]] autorelease]];
    else if (al == NSCenterTextAlignment)
      [tabs addObject:[[[NSTextTab alloc] initWithType:NSCenterTabStopType location:x + w[c] / 2] autorelease]];
    else
      [tabs addObject:[[[NSTextTab alloc] initWithType:NSLeftTabStopType location:x] autorelease]];
    x += w[c] + gap;
  }
  CGFloat total = x - gap;
  for (r = 0; r < [cells count]; r++) {
    NSMutableAttributedString *line = [[[NSMutableAttributedString alloc] init] autorelease];
    NSDictionary *ta = [self textAttributes:quote];
    for (c = 0; c < ncol; c++) {
      [line appendAttributedString:[[[NSAttributedString alloc] initWithString:@"\t" attributes:ta] autorelease]];
      [line appendAttributedString:[[cells objectAtIndex:r] objectAtIndex:c]];
    }
    NSMutableParagraphStyle *p = [self styleIndent:indent first:indent after:size * 0.25];
    [p setTabStops:tabs];
    if (r == 0)
      [p setParagraphSpacingBefore:size * 0.2];
    if (r + 1 == [cells count])
      [p setParagraphSpacing:size * 0.8];
    [self emit:line style:p into:out];
    if (r == 0) {
      /* a line under the header */
      NSMutableParagraphStyle *rp = [self styleIndent:indent first:indent + size * 0.3 after:size * 0.2];
      [rp setLineSpacing:0];
      [self emit:[[ruleString(total - indent, size * 0.4, [NSColor grayColor]) mutableCopy] autorelease]
           style:rp into:out];
    }
  }
  free(w);
}

/* The text of a paragraph: its lines joined (a line break where the line
   ends with two spaces or a backslash; Japanese lines join without a space) */
- (NSString *) joinLines: (NSArray *)lines
{
  NSMutableString *s = [NSMutableString string];
  NSUInteger i;
  for (i = 0; i < [lines count]; i++) {
    NSString *l = [lines objectAtIndex:i];
    NSString *t = trimmed(l);
    BOOL last = (i + 1 == [lines count]);
    if (!last && ([l hasSuffix:@"  "] || [t hasSuffix:@"\\"])) {
      if ([t hasSuffix:@"\\"])
        t = [t substringToIndex:[t length] - 1];
      [s appendString:t];
      [s appendString:@"\u2028"];
      continue;
    }
    [s appendString:t];
    if (!last && [t length]) {
      NSString *next = trimmed([lines objectAtIndex:i + 1]);
      if (![next length] || !(isCJK([t characterAtIndex:[t length] - 1]) && isCJK([next characterAtIndex:0])))
        [s appendString:@" "];
    }
  }
  return s;
}

- (void) paragraph: (NSArray *)lines into: (NSMutableAttributedString *)out
            indent: (CGFloat)indent quote: (int)quote tight: (BOOL)tight
{
  NSMutableAttributedString *t = [self inlines:[self joinLines:lines] attributes:[self textAttributes:quote]];
  CGFloat first = indent;
  [self takePrefix:t first:&first];
  NSMutableParagraphStyle *p = [self styleIndent:indent first:first after:size * (tight ? 0.3 : 0.75)];
  prefixTab(p, indent);
  [self emit:t style:p into:out];
}

/* Does the line start a block other than a paragraph? (it ends a paragraph) */
- (BOOL) startsBlock: (NSString *)line
{
  NSString *t = trimmed(line);
  long num;
  if (atxHeading(line, NULL) || fenceOf(line) || isRule(line) || [t hasPrefix:@">"])
    return YES;
  if (leadingSpaces(line) < 4 && listItem(line, NULL, &num, NULL) && (num < 0 || num == 1)
      && !isBlank([line substringFromIndex:MIN([line length], leadingSpaces(line) + 2)]))
    return YES;
  return NO;
}

- (void) blocks: (NSArray *)lines into: (NSMutableAttributedString *)out
         indent: (CGFloat)indent quote: (int)quote depth: (int)depth tight: (BOOL)tight
{
  NSUInteger i = 0, n = [lines count];
  long listNumber = 0;
  unichar listMarker = 0;

  while (i < n) {
    NSString *line = [lines objectAtIndex:i];
    NSString *text = nil;
    NSString *fence;
    int level;
    NSUInteger content;
    long number;
    unichar marker;

    if (isBlank(line)) {
      i++;
      continue;
    }
    if (!listItem(line, NULL, NULL, NULL) || leadingSpaces(line) >= 4)
      listMarker = 0;   /* the list ended */

    /* fenced code */
    if ((fence = fenceOf(line))) {
      NSUInteger ind = leadingSpaces(line);
      NSMutableArray *code = [NSMutableArray array];
      for (i++; i < n; i++) {
        NSString *l = [lines objectAtIndex:i];
        if (leadingSpaces(l) < 4 && [trimmed(l) hasPrefix:fence] && [trimmed(trimmed(l)) length] >= [fence length]
            && isBlank([trimmed(l) stringByTrimmingCharactersInSet:
                                     [NSCharacterSet characterSetWithCharactersInString:[fence substringToIndex:1]]])) {
          i++;
          break;
        }
        [code addObject:dropIndent(l, ind)];
      }
      [self code:code into:out indent:indent];
      continue;
    }
    /* indented code */
    if (leadingSpaces(line) >= 4) {
      NSMutableArray *code = [NSMutableArray array];
      while (i < n && (leadingSpaces([lines objectAtIndex:i]) >= 4 || isBlank([lines objectAtIndex:i]))) {
        [code addObject:dropIndent([lines objectAtIndex:i], 4)];
        i++;
      }
      [self code:code into:out indent:indent];
      continue;
    }
    if ((level = atxHeading(line, &text))) {
      [self heading:text level:level into:out indent:indent quote:quote];
      i++;
      continue;
    }
    if (isRule(line)) {
      [self flushPrefix:out indent:indent];
      [self rule:out indent:indent];
      i++;
      continue;
    }
    /* block quote */
    if ([trimmed(line) hasPrefix:@">"] && leadingSpaces(line) < 4) {
      NSMutableArray *q = [NSMutableArray array];
      while (i < n) {
        NSString *l = [lines objectAtIndex:i];
        NSString *t = trimmed(l);
        if ([t hasPrefix:@">"]) {
          t = [t substringFromIndex:1];
          if ([t hasPrefix:@" "])
            t = [t substringFromIndex:1];
          [q addObject:t];
        } else if (!isBlank(l) && [q count] && !isBlank([q lastObject]) && ![self startsBlock:l]) {
          [q addObject:l];   /* lazy continuation */
        } else {
          break;
        }
        i++;
      }
      [self flushPrefix:out indent:indent];
      [self blocks:q into:out indent:indent + size * 1.5 quote:quote + 1 depth:depth tight:NO];
      continue;
    }
    /* table */
    if (i + 1 < n && [line rangeOfString:@"|"].location != NSNotFound) {
      NSArray *align = tableAlignments([lines objectAtIndex:i + 1]);
      if (align && [align count] == [tableCells(line) count]) {
        NSMutableArray *rows = [NSMutableArray arrayWithObject:line];
        for (i += 2; i < n; i++) {
          NSString *l = [lines objectAtIndex:i];
          if (isBlank(l) || [l rangeOfString:@"|"].location == NSNotFound || [self startsBlock:l])
            break;
          [rows addObject:l];
        }
        [self table:rows alignments:align into:out indent:indent quote:quote];
        continue;
      }
    }
    /* list item */
    if (listItem(line, &content, &number, &marker)) {
      NSMutableArray *item = [NSMutableArray array];
      BOOL loose = NO;
      [item addObject:[line substringFromIndex:MIN(content, [line length])]];
      for (i++; i < n; i++) {
        NSString *l = [lines objectAtIndex:i];
        if (isBlank(l)) {
          /* the item goes on if the next text is indented to its text */
          NSUInteger j = i;
          while (j < n && isBlank([lines objectAtIndex:j]))
            j++;
          if (j < n && leadingSpaces([lines objectAtIndex:j]) >= content) {
            for (; i < j; i++)
              [item addObject:@""];
            loose = YES;
            i--;
            continue;
          }
          if (j < n && listItem([lines objectAtIndex:j], NULL, NULL, NULL)
              && leadingSpaces([lines objectAtIndex:j]) == leadingSpaces(line))
            loose = YES;
          break;
        }
        if (leadingSpaces(l) >= content) {
          [item addObject:dropIndent(l, content)];
        } else if (listItem(l, NULL, NULL, NULL) || [self startsBlock:l]) {
          break;
        } else if (!isBlank([item lastObject])) {
          [item addObject:trimmed(l)];   /* lazy continuation */
        } else {
          break;
        }
      }
      /* the bullet or number */
      NSString *prefix;
      CGFloat width = size * 1.6;
      BOOL ordered = number >= 0;
      if (ordered) {
        if (listMarker != marker)
          listNumber = number;
        else
          listNumber++;
        prefix = [NSString stringWithFormat:@"%ld%C", listNumber, marker];
        width = size * (listNumber >= 10 ? 2.2 : 1.8);
      } else {
        static NSString *bullets[] = {@"\u2022", @"\u25E6", @"\u25AA"};
        prefix = bullets[depth % 3];
      }
      listMarker = marker;
      /* task list: [ ] [x] */
      NSString *first = [item objectAtIndex:0];
      if ([first hasPrefix:@"[ ] "] || [first hasPrefix:@"[x] "] || [first hasPrefix:@"[X] "]) {
        BOOL done = ![first hasPrefix:@"[ ] "];
        prefix = done ? @"\u2611" : @"\u2610";
        if (![[baseFont coveredCharacterSet] characterIsMember:[prefix characterAtIndex:0]])
          prefix = done ? @"\u25A0" : @"\u25A1";
        [item replaceObjectAtIndex:0 withObject:[first substringFromIndex:4]];
      }
      NSMutableDictionary *pa = [[[self textAttributes:quote] mutableCopy] autorelease];
      if (!ordered)
        [pa setObject:[NSColor darkGrayColor] forKey:NSForegroundColorAttributeName];
      NSMutableAttributedString *p = [[[NSMutableAttributedString alloc]
                                         initWithString:[prefix stringByAppendingString:@"\t"] attributes:pa] autorelease];
      [self flushPrefix:out indent:indent];
      pendingPrefix = [p retain];
      pendingFirst = indent;
      [self blocks:item into:out indent:indent + width quote:quote depth:depth + 1 tight:!loose];
      [self flushPrefix:out indent:indent + width];
      continue;
    }
    /* paragraph (or a heading underlined with === or ---) */
    {
      NSMutableArray *para = [NSMutableArray arrayWithObject:line];
      for (i++; i < n; i++) {
        NSString *l = [lines objectAtIndex:i];
        NSString *t = trimmed(l);
        if (isBlank(l))
          break;
        if (leadingSpaces(l) < 4 && [t length] && ([[t stringByTrimmingCharactersInSet:
                                                         [NSCharacterSet characterSetWithCharactersInString:@"="]] length] == 0)) {
          [self heading:[self joinLines:para] level:1 into:out indent:indent quote:quote];
          para = nil;
          i++;
          break;
        }
        if (leadingSpaces(l) < 4 && [t length] >= 2 && ([[t stringByTrimmingCharactersInSet:
                                                              [NSCharacterSet characterSetWithCharactersInString:@"-"]] length] == 0)) {
          [self heading:[self joinLines:para] level:2 into:out indent:indent quote:quote];
          para = nil;
          i++;
          break;
        }
        if ([self startsBlock:l] || (i + 1 < n && [l rangeOfString:@"|"].location != NSNotFound
                                     && tableAlignments([lines objectAtIndex:i + 1])))
          break;
        [para addObject:l];
      }
      if (para)
        [self paragraph:para into:out indent:indent quote:quote tight:tight];
    }
  }
}

/* ----------------------------------------------------------------- inlines */

static BOOL isSpace(unichar c)
{
  return c == ' ' || c == '\t' || c == '\n' || c == 0x2028 || c == 0x3000;
}

static BOOL isAlnum(unichar c)
{
  return c < 128 && (isalnum(c));
}

/* The closing delimiter of an emphasis from index from (NSNotFound: none) */
static NSUInteger findClose(NSString *s, NSUInteger from, NSString *delim)
{
  NSUInteger n = [s length], dl = [delim length], j = from;
  unichar dc = [delim characterAtIndex:0];
  while (j + dl <= n) {
    unichar c = [s characterAtIndex:j];
    if (c == '\\') {
      j += 2;
      continue;
    }
    if (c == '`') {
      NSUInteger k = j;
      while (k < n && [s characterAtIndex:k] == '`')
        k++;
      NSRange close = [s rangeOfString:[s substringWithRange:NSMakeRange(j, k - j)]
                               options:0 range:NSMakeRange(k, n - k)];
      j = close.location == NSNotFound ? k : NSMaxRange(close);
      continue;
    }
    if (c == dc && [[s substringWithRange:NSMakeRange(j, dl)] isEqualToString:delim]
        && j > from && !isSpace([s characterAtIndex:j - 1])) {
      BOOL more = j + dl < n && [s characterAtIndex:j + dl] == dc;
      if (dl == 1 && more) {           /* "**" inside "*...*": skip it */
        NSUInteger k = j;
        while (k < n && [s characterAtIndex:k] == dc)
          k++;
        if (k - j == 2) {
          j = k;
          continue;
        }
      }
      if (dc == '_' && j + dl < n && isAlnum([s characterAtIndex:j + dl]))
        ;  /* intraword _ */
      else
        return j;
    }
    j++;
  }
  return NSNotFound;
}

- (NSMutableAttributedString *) inlines: (NSString *)s attributes: (NSDictionary *)attrs
{
  NSMutableAttributedString *out = [[[NSMutableAttributedString alloc] init] autorelease];
  NSMutableString *buf = [NSMutableString string];
  NSUInteger i = 0, n = [s length];

#define FLUSH() do { if ([buf length]) { \
    [out appendAttributedString:[[[NSAttributedString alloc] initWithString:buf attributes:attrs] autorelease]]; \
    [buf setString:@""]; } } while (0)

  while (i < n) {
    unichar c = [s characterAtIndex:i];

    /* backslash escapes */
    if (c == '\\' && i + 1 < n && ispunct([s characterAtIndex:i + 1]) && [s characterAtIndex:i + 1] < 128) {
      [buf appendFormat:@"%C", [s characterAtIndex:i + 1]];
      i += 2;
      continue;
    }
    /* code */
    if (c == '`') {
      NSUInteger k = i;
      while (k < n && [s characterAtIndex:k] == '`')
        k++;
      NSString *ticks = [s substringWithRange:NSMakeRange(i, k - i)];
      NSRange close = [s rangeOfString:ticks options:0 range:NSMakeRange(k, n - k)];
      while (close.location != NSNotFound && NSMaxRange(close) < n && [s characterAtIndex:NSMaxRange(close)] == '`')
        close = [s rangeOfString:ticks options:0
                           range:NSMakeRange(NSMaxRange(close) + 1, n - NSMaxRange(close) - 1)];
      if (close.location != NSNotFound) {
        NSString *code = [s substringWithRange:NSMakeRange(k, close.location - k)];
        if ([code length] > 2 && [code hasPrefix:@" "] && [code hasSuffix:@" "])
          code = [code substringWithRange:NSMakeRange(1, [code length] - 2)];
        FLUSH();
        NSMutableDictionary *a = [[attrs mutableCopy] autorelease];
        [a setObject:[self monoFontOfSize:[[attrs objectForKey:NSFontAttributeName] pointSize] * 0.92]
              forKey:NSFontAttributeName];
        [a setObject:[NSColor colorWithCalibratedWhite:0.90 alpha:1.0] forKey:NSBackgroundColorAttributeName];
        [out appendAttributedString:[[[NSAttributedString alloc]
                                       initWithString:[NSString stringWithFormat:@" %@ ", code]
                                           attributes:a] autorelease]];
        i = NSMaxRange(close);
        continue;
      }
      [buf appendString:ticks];
      i = k;
      continue;
    }
    /* emphasis, strong, strikethrough */
    if (c == '*' || c == '_' || c == '~') {
      NSUInteger k = i;
      while (k < n && [s characterAtIndex:k] == c)
        k++;
      NSUInteger run = k - i;
      BOOL opens = k < n && !isSpace([s characterAtIndex:k]);
      if (c == '_' && i > 0 && isAlnum([s characterAtIndex:i - 1]))
        opens = NO;
      if (c == '~' && run != 2)
        opens = NO;
      if (opens) {
        NSUInteger use = (c == '~') ? 2 : (run >= 3 ? 3 : run);
        while (use > 0) {
          NSString *delim = [s substringWithRange:NSMakeRange(i, use)];
          NSUInteger close = findClose(s, i + use, delim);
          if (close != NSNotFound) {
            FLUSH();
            NSMutableDictionary *a = [[attrs mutableCopy] autorelease];
            NSFont *f = [attrs objectForKey:NSFontAttributeName];
            if (c == '~') {
              [a setObject:[NSNumber numberWithInt:NSUnderlineStyleSingle] forKey:NSStrikethroughStyleAttributeName];
              /* (GNUstep does not draw the line: gray too) */
              [a setObject:[NSColor grayColor] forKey:NSForegroundColorAttributeName];
            } else {
              if (use >= 2)
                f = withTrait(f, NSBoldFontMask);
              if (use != 2) {
                NSFont *it = withTrait(f, NSItalicFontMask);
                if (it == f || [[it fontName] isEqualToString:[f fontName]])
                  [a setObject:[NSNumber numberWithFloat:0.2] forKey:NSObliquenessAttributeName];
                f = it;
              }
              [a setObject:f forKey:NSFontAttributeName];
            }
            [out appendAttributedString:[self inlines:[s substringWithRange:NSMakeRange(i + use, close - i - use)]
                                           attributes:a]];
            i = close + use;
            break;
          }
          use--;
          if (c == '~')
            use = 0;
        }
        if (use > 0)
          continue;
      }
      [buf appendString:[s substringWithRange:NSMakeRange(i, run)]];
      i = k;
      continue;
    }
    /* links and images */
    if (c == '[' || (c == '!' && i + 1 < n && [s characterAtIndex:i + 1] == '[')) {
      BOOL image = (c == '!');
      NSUInteger open = image ? i + 1 : i, j = open + 1;
      int nest = 1;
      while (j < n && nest) {
        unichar d = [s characterAtIndex:j];
        if (d == '\\')
          j++;
        else if (d == '[')
          nest++;
        else if (d == ']')
          nest--;
        j++;
      }
      if (nest == 0) {
        NSString *label = [s substringWithRange:NSMakeRange(open + 1, j - open - 2)];
        NSString *dest = nil;
        NSUInteger end = j;
        if (j < n && [s characterAtIndex:j] == '(') {
          int pn = 1;
          NSUInteger k = j + 1;
          while (k < n && pn) {
            unichar d = [s characterAtIndex:k];
            if (d == '(') pn++;
            else if (d == ')') pn--;
            k++;
          }
          if (pn == 0) {
            dest = trimmed([s substringWithRange:NSMakeRange(j + 1, k - j - 2)]);
            /* drop the title ("...") */
            NSRange q = [dest rangeOfString:@" \""];
            if (q.location == NSNotFound)
              q = [dest rangeOfString:@" '"];
            if (q.location != NSNotFound)
              dest = trimmed([dest substringToIndex:q.location]);
            if ([dest hasPrefix:@"<"] && [dest hasSuffix:@">"] && [dest length] >= 2)
              dest = [dest substringWithRange:NSMakeRange(1, [dest length] - 2)];
            end = k;
          }
        } else if (j < n && [s characterAtIndex:j] == '[') {
          NSRange close = [s rangeOfString:@"]" options:0 range:NSMakeRange(j, n - j)];
          if (close.location != NSNotFound) {
            NSString *ref = [[s substringWithRange:NSMakeRange(j + 1, close.location - j - 1)] lowercaseString];
            dest = [references objectForKey:[ref length] ? ref : [label lowercaseString]];
            if (dest)
              end = NSMaxRange(close);
          }
        } else {
          dest = [references objectForKey:[label lowercaseString]];
        }
        if (dest) {
          FLUSH();
          if (image) {
            NSString *path = dest;
            if (![path hasPrefix:@"/"] && baseDirectory)
              path = [baseDirectory stringByAppendingPathComponent:path];
            NSImage *img = nil;
            if ([dest rangeOfString:@"://"].location == NSNotFound
                && [[NSFileManager defaultManager] fileExistsAtPath:path])
              img = [[[NSImage alloc] initWithContentsOfFile:path] autorelease];
            if (img) {
              NSSize is = [img size];
              CGFloat maxw = 560;
              if (is.width > maxw) {
                [img setScalesWhenResized:YES];
                [img setSize:NSMakeSize(maxw, is.height * maxw / is.width)];
              }
              NSTextAttachment *att = [[[NSTextAttachment alloc] init] autorelease];
              NSTextAttachmentCell *cell = [[[NSTextAttachmentCell alloc] initImageCell:img] autorelease];
              [att setAttachmentCell:cell];
              [out appendAttributedString:[NSAttributedString attributedStringWithAttachment:att]];
            } else {
              NSMutableDictionary *a = [[attrs mutableCopy] autorelease];
              [a setObject:[NSColor grayColor] forKey:NSForegroundColorAttributeName];
              [out appendAttributedString:[[[NSAttributedString alloc]
                                             initWithString:[NSString stringWithFormat:@"[%@]", [label length] ? label : [dest lastPathComponent]]
                                                 attributes:a] autorelease]];
            }
          } else {
            NSMutableDictionary *a = [[attrs mutableCopy] autorelease];
            [a setObject:dest forKey:NSLinkAttributeName];
            [a setObject:[NSColor colorWithCalibratedRed:0.05 green:0.3 blue:0.75 alpha:1.0]
                  forKey:NSForegroundColorAttributeName];
            [a setObject:[NSNumber numberWithInt:NSUnderlineStyleSingle] forKey:NSUnderlineStyleAttributeName];
            [out appendAttributedString:[self inlines:label attributes:a]];
          }
          i = end;
          continue;
        }
      }
      [buf appendFormat:@"%C", c];
      i++;
      continue;
    }
    /* <https://...>, <user@host>, <br> */
    if (c == '<') {
      NSRange close = [s rangeOfString:@">" options:0 range:NSMakeRange(i, n - i)];
      if (close.location != NSNotFound) {
        NSString *inner = [s substringWithRange:NSMakeRange(i + 1, close.location - i - 1)];
        NSString *lower = [inner lowercaseString];
        if ([lower isEqualToString:@"br"] || [lower isEqualToString:@"br/"] || [lower isEqualToString:@"br /"]) {
          [buf appendString:@"\u2028"];
          i = NSMaxRange(close);
          continue;
        }
        if ([inner rangeOfString:@" "].location == NSNotFound
            && ([inner rangeOfString:@"://"].location != NSNotFound
                || ([inner rangeOfString:@"@"].location != NSNotFound && [inner rangeOfString:@"/"].location == NSNotFound))) {
          FLUSH();
          NSString *url = [inner rangeOfString:@"://"].location != NSNotFound ? inner
                            : [@"mailto:" stringByAppendingString:inner];
          NSMutableDictionary *a = [[attrs mutableCopy] autorelease];
          [a setObject:url forKey:NSLinkAttributeName];
          [a setObject:[NSColor colorWithCalibratedRed:0.05 green:0.3 blue:0.75 alpha:1.0]
                forKey:NSForegroundColorAttributeName];
          [a setObject:[NSNumber numberWithInt:NSUnderlineStyleSingle] forKey:NSUnderlineStyleAttributeName];
          [out appendAttributedString:[[[NSAttributedString alloc] initWithString:inner attributes:a] autorelease]];
          i = NSMaxRange(close);
          continue;
        }
      }
    }
    /* bare URLs (as GitHub) */
    if ((c == 'h' || c == 'w') && (i == 0 || !isAlnum([s characterAtIndex:i - 1]))
        && [attrs objectForKey:NSLinkAttributeName] == nil) {
      NSString *rest = [s substringFromIndex:i];
      if ([rest hasPrefix:@"https://"] || [rest hasPrefix:@"http://"] || [rest hasPrefix:@"www."]) {
        NSUInteger k = i;
        while (k < n && !isSpace([s characterAtIndex:k]) && [s characterAtIndex:k] != '<'
               && [s characterAtIndex:k] < 0x3000)
          k++;
        while (k > i && [@".,:;!?'\")*_~" rangeOfString:[s substringWithRange:NSMakeRange(k - 1, 1)]].location != NSNotFound)
          k--;
        NSString *url = [s substringWithRange:NSMakeRange(i, k - i)];
        if ([url length] > 8) {
          FLUSH();
          NSMutableDictionary *a = [[attrs mutableCopy] autorelease];
          [a setObject:[url hasPrefix:@"www."] ? [@"http://" stringByAppendingString:url] : url
                forKey:NSLinkAttributeName];
          [a setObject:[NSColor colorWithCalibratedRed:0.05 green:0.3 blue:0.75 alpha:1.0]
                forKey:NSForegroundColorAttributeName];
          [a setObject:[NSNumber numberWithInt:NSUnderlineStyleSingle] forKey:NSUnderlineStyleAttributeName];
          [out appendAttributedString:[[[NSAttributedString alloc] initWithString:url attributes:a] autorelease]];
          i = k;
          continue;
        }
      }
    }
    [buf appendFormat:@"%C", c];
    i++;
  }
  FLUSH();
#undef FLUSH
  return out;
}

@end
