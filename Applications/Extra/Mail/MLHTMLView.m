/*
  MLHTMLView.m
  Mail: HTML drawn with its layout. The HTML (libxml2, no network) becomes
  a tree of boxes: blocks, tables (rows, cells) and runs of text; the
  text with its images is laid out by the text system, the boxes here.
  What mail uses: tables with widths, padding, spacing and alignment;
  colours, borders and rounded corners; font sizes, weights and colours;
  images with their sizes. Not: scripts, forms, floats, positioning,
  background images, most of CSS (only simple selectors of <style>).
*/

#import "MLHTMLView.h"
#import "MLHTML.h"
#import "MLMessage.h"
#include <libxml/HTMLparser.h>

// the runs of an attribute (GNUstep has no -enumerateAttribute:...)
static void eachRun(NSAttributedString *s, NSString *name, void (^f)(id value, NSRange r))
{
  NSUInteger i = 0, n = [s length];
  while (i < n) {
    NSRange r;
    id v = [s attribute:name atIndex:i effectiveRange:&r];
    if (r.length == 0) r = NSMakeRange(i, 1);
    f(v, r);
    i = NSMaxRange(r);
  }
}

// --- lengths ---------------------------------------------------------------

typedef struct {
  CGFloat v;
  char unit;   // 0: none (auto), 'p': points (CSS px), '%': percent
} Len;

static Len noLen(void) { Len l = {0, 0}; return l; }

// the size of the view, for vw and vh (set when a message is read)
static CGFloat viewportWidth = 600, viewportHeight = 600;

static CGFloat resolve(Len l, CGFloat of)
{
  if (l.unit == 'p') return l.v;
  if (l.unit == '%') return of * l.v / 100.0;
  return -1;
}

static Len parseLen(NSString *s, CGFloat em)
{
  Len l = noLen();
  s = [[s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
  if ([s length] == 0 || [s isEqualToString:@"auto"]) return l;
  NSScanner *sc = [NSScanner scannerWithString:s];
  double v;
  if (![sc scanDouble:&v]) return l;
  // (1e400 is inf, and height:99999999999px made a view 100 billion points
  // high: lengths are kept to what a page can use)
  if (!isfinite(v)) return l;
  v = MAX(-100000, MIN(100000, v));
  NSString *unit = [[s substringFromIndex:[sc scanLocation]]
                     stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  if ([unit hasPrefix:@"%"]) { l.v = v; l.unit = '%'; }
  else if ([unit hasPrefix:@"em"] || [unit hasPrefix:@"rem"]) { l.v = v * em; l.unit = 'p'; }
  else if ([unit hasPrefix:@"pt"]) { l.v = v * 4.0 / 3.0; l.unit = 'p'; }
  // (vw and vh were read as px: width:100vw was 100 points wide)
  else if ([unit hasPrefix:@"vw"]) { l.v = v * viewportWidth / 100.0; l.unit = 'p'; }
  else if ([unit hasPrefix:@"vh"]) { l.v = v * viewportHeight / 100.0; l.unit = 'p'; }
  else { l.v = v; l.unit = 'p'; }
  if (!isfinite(l.v)) return noLen();
  if (l.unit == 'p') l.v = MAX(-100000, MIN(100000, l.v));
  return l;
}

// --- colours ---------------------------------------------------------------

static NSColor *parseColor(NSString *s)
{
  s = [[s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
  if ([s length] == 0 || [s isEqualToString:@"transparent"] || [s hasPrefix:@"inherit"]) return nil;
  unsigned r = 0, g = 0, b = 0;
  CGFloat a = 1;
  if ([s hasPrefix:@"#"] || ([s length] == 6 && [[s stringByTrimmingCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"]] length] == 0)) {
    NSString *h = [s hasPrefix:@"#"] ? [s substringFromIndex:1] : s;
    unsigned v = 0;
    if (![[NSScanner scannerWithString:h] scanHexInt:&v]) return nil;
    if ([h length] == 3) {
      r = ((v >> 8) & 15) * 17; g = ((v >> 4) & 15) * 17; b = (v & 15) * 17;
    } else if ([h length] >= 6) {
      if ([h length] == 8) { a = (v & 255) / 255.0; v >>= 8; }
      r = (v >> 16) & 255; g = (v >> 8) & 255; b = v & 255;
    } else {
      return nil;
    }
  } else if ([s hasPrefix:@"rgb"]) {
    NSRange o = [s rangeOfString:@"("], c = [s rangeOfString:@")"];
    if (o.location == NSNotFound || c.location == NSNotFound || c.location < o.location) return nil;
    NSArray *p = [[s substringWithRange:NSMakeRange(NSMaxRange(o), c.location - NSMaxRange(o))]
                   componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@", /"]];
    NSMutableArray *n = [NSMutableArray array];
    for (NSString *x in p) if ([x length]) [n addObject:x];
    if ([n count] < 3) return nil;
    CGFloat (^comp)(NSString *) = ^CGFloat(NSString *x) {
      return [x hasSuffix:@"%"] ? [x doubleValue] * 2.55 : [x doubleValue];
    };
    r = comp(n[0]); g = comp(n[1]); b = comp(n[2]);
    if ([n count] > 3) a = [n[3] hasSuffix:@"%"] ? [n[3] doubleValue] / 100 : [n[3] doubleValue];
  } else {
    static NSDictionary *names;
    if (names == nil) {
      names = @{@"black": @"000000", @"white": @"ffffff", @"red": @"ff0000", @"green": @"008000",
                @"blue": @"0000ff", @"yellow": @"ffff00", @"gray": @"808080", @"grey": @"808080",
                @"silver": @"c0c0c0", @"maroon": @"800000", @"navy": @"000080", @"purple": @"800080",
                @"teal": @"008080", @"olive": @"808000", @"lime": @"00ff00", @"aqua": @"00ffff",
                @"fuchsia": @"ff00ff", @"orange": @"ffa500", @"darkgray": @"a9a9a9",
                @"lightgray": @"d3d3d3", @"lightgrey": @"d3d3d3", @"darkgrey": @"a9a9a9",
                @"whitesmoke": @"f5f5f5", @"gainsboro": @"dcdcdc", @"dimgray": @"696969"};
    }
    NSString *h = names[s];
    return h ? parseColor([@"#" stringByAppendingString:h]) : nil;
  }
  if (a <= 0.01) return nil;
  return [NSColor colorWithCalibratedRed:MIN(r, 255u) / 255.0 green:MIN(g, 255u) / 255.0
                                    blue:MIN(b, 255u) / 255.0 alpha:a];
}

// the colour in a "background" or "border" shorthand
static NSColor *colorIn(NSString *s)
{
  for (NSString *w in [s componentsSeparatedByString:@" "]) {
    if ([w hasPrefix:@"url("]) continue;
    NSColor *c = parseColor(w);
    if (c) return c;
  }
  // rgb(a, b, c) has spaces
  NSRange r = [s rangeOfString:@"rgb"];
  if (r.location != NSNotFound) {
    NSRange e = [s rangeOfString:@")" options:0 range:NSMakeRange(r.location, [s length] - r.location)];
    if (e.location != NSNotFound) return parseColor([s substringWithRange:NSMakeRange(r.location, NSMaxRange(e) - r.location)]);
  }
  return nil;
}

// --- images ----------------------------------------------------------------

/* The size an image says it has, from its first bytes (PNG, GIF, JPEG,
   WebP), before it is decoded: a small file can say 20000 x 20000 pixels
   (1.6 GB once decoded: four of them used all the memory). Other kinds
   (TIFF...) are not shown: less code that reads what anyone sends. */
static BOOL imageSize(NSData *d, unsigned long *w, unsigned long *h)
{
  const unsigned char *b = [d bytes];
  NSUInteger n = [d length];
  *w = *h = 0;
  if (n >= 24 && memcmp(b, "\x89PNG\r\n\x1a\n", 8) == 0 && memcmp(b + 12, "IHDR", 4) == 0) {
    *w = ((unsigned long)b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19];
    *h = ((unsigned long)b[20] << 24) | (b[21] << 16) | (b[22] << 8) | b[23];
    return YES;
  }
  if (n >= 10 && (memcmp(b, "GIF87a", 6) == 0 || memcmp(b, "GIF89a", 6) == 0)) {
    *w = b[6] | (b[7] << 8);
    *h = b[8] | (b[9] << 8);
    // (the frames are not larger than the screen in GIFs that work)
    return YES;
  }
  if (n >= 4 && b[0] == 0xFF && b[1] == 0xD8) {
    NSUInteger i = 2;
    while (i + 9 < n) {
      if (b[i] != 0xFF) { i++; continue; }
      unsigned char m = b[i + 1];
      if (m == 0xFF) { i++; continue; }
      if (m == 0xD8 || m == 0x01 || (m >= 0xD0 && m <= 0xD7)) { i += 2; continue; }
      NSUInteger len = (b[i + 2] << 8) | b[i + 3];
      if ((m >= 0xC0 && m <= 0xCF) && m != 0xC4 && m != 0xC8 && m != 0xCC) {
        *h = (b[i + 5] << 8) | b[i + 6];
        *w = (b[i + 7] << 8) | b[i + 8];
        return YES;
      }
      if (len < 2) return NO;
      i += 2 + len;
    }
    return NO;
  }
  if (n >= 30 && memcmp(b, "RIFF", 4) == 0 && memcmp(b + 8, "WEBP", 4) == 0) {
    if (memcmp(b + 12, "VP8 ", 4) == 0) {
      *w = (b[26] | (b[27] << 8)) & 0x3FFF;
      *h = (b[28] | (b[29] << 8)) & 0x3FFF;
      return YES;
    }
    if (memcmp(b + 12, "VP8L", 4) == 0 && n >= 25) {
      unsigned long v = b[21] | (b[22] << 8) | ((unsigned long)b[23] << 16) | ((unsigned long)b[24] << 24);
      *w = (v & 0x3FFF) + 1;
      *h = ((v >> 14) & 0x3FFF) + 1;
      return YES;
    }
    if (memcmp(b + 12, "VP8X", 4) == 0) {
      *w = (b[24] | (b[25] << 8) | ((unsigned long)b[26] << 16)) + 1;
      *h = (b[27] | (b[28] << 8) | ((unsigned long)b[29] << 16)) + 1;
      return YES;
    }
  }
  return NO;
}

// an image of a message, or nil if it is too large or of another kind
static NSImage *safeImage(NSData *d)
{
  unsigned long w, h;
  if (d == nil || [d length] > 16 * 1024 * 1024) return nil;
  if (!imageSize(d, &w, &h) || w == 0 || h == 0 || w > 10000 || h > 10000 || w * h > 25000000UL)
    return nil;
  return [[NSImage alloc] initWithData:d];
}

@interface MLImageCell : NSTextAttachmentCell
{
@public
  NSString *src;
  NSString *alt;
  Len w, h;
  NSImage *picture;
  BOOL remote;
  CGFloat containerWidth;
}
@end

@implementation MLImageCell

- (NSSize) cellSize
{
  CGFloat cw = containerWidth > 0 ? containerWidth : 600;
  CGFloat ww = resolve(w, cw), hh = h.unit == '%' ? -1 : resolve(h, 0);
  NSSize nat = NSZeroSize;
  if (picture) {
    NSImageRep *rep = [[picture representations] firstObject];
    nat = rep && [rep pixelsWide] > 0 ? NSMakeSize([rep pixelsWide], [rep pixelsHigh]) : [picture size];
  }
  if (nat.width > 0 && nat.height > 0) {
    if (ww < 0 && hh < 0) { ww = nat.width; hh = nat.height; }
    else if (ww < 0) ww = hh * nat.width / nat.height;
    else if (hh < 0) hh = ww * nat.height / nat.width;
  } else {
    if (ww < 0 && hh < 0) {
      if ([alt length] == 0) return NSZeroSize;
      NSSize ts = [alt sizeWithAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:11]}];
      ww = MIN(ts.width + 10, cw);
      hh = ts.height + 6;
    } else if (ww < 0) {
      ww = hh;
    } else if (hh < 0) {
      hh = [alt length] ? 20 : 1;
    }
  }
  if (ww > cw && cw > 0) { hh = hh * cw / ww; ww = cw; }
  return NSMakeSize(floor(ww), floor(hh));
}

- (NSPoint) cellBaselineOffset
{
  return NSZeroPoint;
}

- (void) drawWithFrame: (NSRect)frame inView: (NSView *)view
{
  if (NSWidth(frame) <= 2 || NSHeight(frame) <= 2) return;
  if (picture) {
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *t = [NSAffineTransform transform];
    if ([view isFlipped]) {
      [t translateXBy:0 yBy:NSMaxY(frame) + NSMinY(frame)];
      [t scaleXBy:1 yBy:-1];
      [t concat];
    }
    [[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationHigh];
    [picture drawInRect:frame fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    return;
  }
  [[NSColor colorWithCalibratedWhite:0.94 alpha:1] set];
  NSRectFill(frame);
  [[NSColor colorWithCalibratedWhite:0.75 alpha:1] set];
  NSFrameRect(frame);
  if ([alt length] && NSHeight(frame) >= 12) {
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSInsetRect(frame, 2, 2));
    [alt drawAtPoint:NSMakePoint(NSMinX(frame) + 5, NSMinY(frame) + 3)
      withAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:11],
                       NSForegroundColorAttributeName: [NSColor darkGrayColor]}];
    [NSGraphicsContext restoreGraphicsState];
  }
}

@end

// --- boxes -----------------------------------------------------------------

typedef enum { BoxBlock, BoxText, BoxTable, BoxRow, BoxCell, BoxRule } BoxKind;

@interface MLBox : NSObject
{
@public
  BoxKind kind;
  NSMutableArray *children;
  NSRect frame;                  // the border box (view coordinates, flipped)
  NSColor *bg;
  NSColor *borderColor;
  CGFloat border[4];             // top right bottom left
  CGFloat pad[4];
  CGFloat margin[4];
  BOOL autoLeft, autoRight;
  CGFloat radius;                // the largest of radii
  CGFloat radii[4];              // top left, top right, bottom right, bottom left
  Len width, height, maxWidth, minWidth;
  NSTextAlignment align;         // of the text in it; tables in it follow center, right
  int valign;                    // cells: 0 middle, 1 top, 2 bottom
  int colspan;
  CGFloat spacing;               // tables
  BOOL shrink;                   // inline-block: as wide as its content
  BOOL tableAlignSet;
  NSTextAlignment tableAlign;    // a table's own align
  int listCounter;
  // text
  NSTextStorage *storage;
  NSLayoutManager *lm;
  NSTextContainer *tc;
  // measures (cached)
  BOOL measured;
  CGFloat minW, maxW;
}
@end

@implementation MLBox
- (instancetype) initWithKind: (BoxKind)k
{
  if ((self = [super init])) {
    kind = k;
    children = [NSMutableArray array];
    colspan = 1;
    align = NSLeftTextAlignment;
  }
  return self;
}
@end

// --- the text style that is inherited -------------------------------------

@interface MLTextStyle : NSObject <NSCopying>
{
@public
  CGFloat size;
  BOOL bold, italic, mono, underline, strike, pre;
  NSColor *color;
  NSString *href;
  NSTextAlignment align;
  CGFloat lineHeight;
  CGFloat kern;        // letter-spacing
  int list;            // 0, 1 ul, 2 ol
}
@end

@implementation MLTextStyle
- (id) copyWithZone: (NSZone *)zone
{
  MLTextStyle *c = [MLTextStyle new];
  c->size = size; c->bold = bold; c->italic = italic; c->mono = mono;
  c->underline = underline; c->strike = strike; c->pre = pre; c->color = color;
  c->href = href; c->align = align; c->lineHeight = lineHeight; c->kern = kern; c->list = list;
  return c;
}
@end

static NSFont *fontFor(MLTextStyle *ts)
{
  static NSMutableDictionary *cache;
  if (cache == nil) cache = [NSMutableDictionary dictionary];
  CGFloat size = MAX(6, MIN(72, round(ts->size * 2) / 2));
  NSString *key = [NSString stringWithFormat:@"%g %d %d %d", size, ts->bold, ts->italic, ts->mono];
  NSFont *f = cache[key];
  if (f) return f;
  f = ts->mono ? [NSFont userFixedPitchFontOfSize:size] : [NSFont userFontOfSize:size];
  NSFontManager *fm = [NSFontManager sharedFontManager];
  if (ts->bold) f = [fm convertFont:f toHaveTrait:NSBoldFontMask] ?: f;
  if (ts->italic) f = [fm convertFont:f toHaveTrait:NSItalicFontMask] ?: f;
  cache[key] = f;
  return f;
}

// --- CSS -------------------------------------------------------------------

static NSMutableDictionary *parseDecls(NSString *s)
{
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (NSString *part in [s componentsSeparatedByString:@";"]) {
    NSRange c = [part rangeOfString:@":"];
    if (c.location == NSNotFound) continue;
    NSString *k = [[[part substringToIndex:c.location] stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    NSString *v = [[part substringFromIndex:NSMaxRange(c)] stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSRange imp = [v rangeOfString:@"!important" options:NSCaseInsensitiveSearch];
    if (imp.location != NSNotFound) v = [[v substringToIndex:imp.location] stringByTrimmingCharactersInSet:
                                          [NSCharacterSet whitespaceCharacterSet]];
    if ([k length] && [v length]) d[k] = v;
  }
  return d;
}

/* The rules of <style> whose selectors are made of tags, classes and ids,
   alone or with descendant and child combinators (".footer a", "td > p");
   the others (:hover, [attr], +, ~, *) and @media are left out. */
#define MAX_STYLE_RULES 5000
#define MAX_STYLE_LENGTH (1024 * 1024)

static void parseStyleSheet(NSString *css, NSMutableArray *rules)
{
  // comments (in one pass: a delete for each comment was slow for many)
  if ([css length] > MAX_STYLE_LENGTH) css = [css substringToIndex:MAX_STYLE_LENGTH];
  NSMutableString *s = [NSMutableString stringWithCapacity:[css length]];
  {
    NSUInteger i = 0, n = [css length];
    while (i < n) {
      NSRange r = [css rangeOfString:@"/*" options:0 range:NSMakeRange(i, n - i)];
      if (r.location == NSNotFound) {
        [s appendString:[css substringFromIndex:i]];
        break;
      }
      [s appendString:[css substringWithRange:NSMakeRange(i, r.location - i)]];
      NSRange e = [css rangeOfString:@"*/" options:0 range:NSMakeRange(NSMaxRange(r), n - NSMaxRange(r))];
      i = e.location == NSNotFound ? n : NSMaxRange(e);
    }
  }
  NSUInteger i = 0, n = [s length];
  while (i < n) {
    NSRange open = [s rangeOfString:@"{" options:0 range:NSMakeRange(i, n - i)];
    if (open.location == NSNotFound) break;
    NSString *sel = [[s substringWithRange:NSMakeRange(i, open.location - i)]
                      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    // the matching }
    NSUInteger depth = 0, j = open.location;
    for (; j < n; j++) {
      unichar c = [s characterAtIndex:j];
      if (c == '{') depth++;
      else if (c == '}' && --depth == 0) break;
    }
    if ([sel hasPrefix:@"@"]) { i = j + 1; continue; }   // @media, @font-face...
    NSString *body = [s substringWithRange:NSMakeRange(NSMaxRange(open), MIN(j, n) - NSMaxRange(open))];
    NSDictionary *decls = parseDecls(body);
    for (NSString *one in [sel componentsSeparatedByString:@","]) {
      NSString *t = [[one stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
      if ([t length] == 0 || [t rangeOfCharacterFromSet:
            [NSCharacterSet characterSetWithCharactersInString:@"+~:[*"]].location != NSNotFound) continue;
      if ([rules count] >= MAX_STYLE_RULES) return;
      [rules addObject:@[t, decls]];
    }
    i = j + 1;
  }
}

// --- selectors -------------------------------------------------------------

/* A selector compiled: @[compound, combinator, compound, ...] from the
   left, a compound @{@"tag": t, @"classes": @[...], @"id": i} (each may be
   missing), a combinator @" " (descendant) or @">" (child). nil if it is
   not made of tags, classes and ids. */
static NSArray *compileSelector(NSString *sel)
{
  NSMutableString *t = [[sel lowercaseString] mutableCopy];
  [t replaceOccurrencesOfString:@">" withString:@" > " options:0 range:NSMakeRange(0, [t length])];
  NSMutableArray *out = [NSMutableArray array];
  NSCharacterSet *name = [NSCharacterSet characterSetWithCharactersInString:
                           @"abcdefghijklmnopqrstuvwxyz0123456789-_"];
  BOOL child = NO;
  for (NSString *w in [t componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
    if ([w length] == 0) continue;
    if ([w isEqualToString:@">"]) {
      if ([out count] == 0 || child) return nil;
      child = YES;
      continue;
    }
    if ([out count]) [out addObject:child ? @">" : @" "];
    child = NO;
    NSMutableDictionary *c = [NSMutableDictionary dictionary];
    NSMutableArray *classes = [NSMutableArray array];
    NSScanner *sc = [NSScanner scannerWithString:w];
    [sc setCharactersToBeSkipped:nil];
    NSString *part = nil;
    if ([sc scanCharactersFromSet:name intoString:&part]) c[@"tag"] = part;
    while (![sc isAtEnd]) {
      unichar k = [w characterAtIndex:[sc scanLocation]];
      if (k != '.' && k != '#') return nil;
      [sc setScanLocation:[sc scanLocation] + 1];
      if (![sc scanCharactersFromSet:name intoString:&part]) return nil;
      if (k == '.') [classes addObject:part];
      else if (c[@"id"] == nil) c[@"id"] = part;
      else return nil;
    }
    if ([classes count]) c[@"classes"] = classes;
    if ([c count] == 0) return nil;
    [out addObject:c];
    if ([out count] > 2 * 16) return nil;   // (a long chain: too slow to match)
  }
  if ([out count] == 0 || child) return nil;
  return out;
}

// CSS specificity: ids, classes, tags
static NSUInteger specificityOf(NSArray *compiled)
{
  NSUInteger s = 0;
  for (id c in compiled) {
    if (![c isKindOfClass:[NSDictionary class]]) continue;
    if (c[@"id"]) s += 10000;
    s += 100 * [c[@"classes"] count];
    if (c[@"tag"]) s += 1;
  }
  return s;
}

static BOOL compoundMatches(NSDictionary *c, xmlNode *n)
{
  if (n == NULL || n->type != XML_ELEMENT_NODE) return NO;
  NSString *tag = c[@"tag"];
  if (tag && xmlStrcasecmp(n->name, (const xmlChar *)[tag UTF8String]) != 0) return NO;
  NSString *ident = c[@"id"];
  if (ident) {
    xmlChar *v = xmlGetProp(n, (const xmlChar *)"id");
    BOOL ok = v && xmlStrcasecmp(v, (const xmlChar *)[ident UTF8String]) == 0;
    if (v) xmlFree(v);
    if (!ok) return NO;
  }
  NSArray *classes = c[@"classes"];
  if ([classes count]) {
    xmlChar *v = xmlGetProp(n, (const xmlChar *)"class");
    if (v == NULL) return NO;
    NSString *s = [[NSString stringWithUTF8String:(const char *)v] lowercaseString];
    xmlFree(v);
    NSArray *have = [s componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    for (NSString *k in classes) if (![have containsObject:k]) return NO;
  }
  return YES;
}

static xmlNode *parentElement(xmlNode *n)
{
  for (n = n ? n->parent : NULL; n; n = n->parent)
    if (n->type == XML_ELEMENT_NODE) return n;
  return NULL;
}

// whether the compounds 0...last of compiled match n and its ancestors
// (budget: the compounds tried, "div div div div a" in a deep message
// would be tried along every path of ancestors)
static BOOL selectorMatchesIn(NSArray *compiled, NSInteger last, xmlNode *n, NSUInteger *budget)
{
  if (*budget == 0) return NO;
  (*budget)--;
  if (!compoundMatches(compiled[last], n)) return NO;
  if (last == 0) return YES;
  NSString *comb = compiled[last - 1];
  xmlNode *p = parentElement(n);
  if ([comb isEqualToString:@">"]) return p && selectorMatchesIn(compiled, last - 2, p, budget);
  for (; p && *budget; p = parentElement(p))
    if (selectorMatchesIn(compiled, last - 2, p, budget)) return YES;
  return NO;
}

static BOOL selectorMatches(NSArray *compiled, NSInteger last, xmlNode *n)
{
  NSUInteger budget = 2000;
  return selectorMatchesIn(compiled, last, n, &budget);
}

// --- the builder -----------------------------------------------------------

static NSString *attr(xmlNode *n, const char *name)
{
  xmlChar *v = xmlGetProp(n, (const xmlChar *)name);
  if (v == NULL) return nil;
  NSString *s = [NSString stringWithUTF8String:(const char *)v];
  xmlFree(v);
  return s;
}

@interface MLHTMLView ()
{
  MLBox *_root;
  NSMutableArray *_texts;          // the text boxes, in order
  NSMutableArray *_cells;          // MLImageCell
  NSMutableArray *_rules;          // <style>: @[selector, decls]
  NSMutableDictionary *_ruleIndex; // "t:tag", ".:class", "#:id", "tc:tag.class" -> @[@[order, decls]...]
  BOOL _remoteLoaded;
  BOOL _linksOnly;                 // +linksOfHTML: no images decoded, no layout
  CGFloat _laidOutWidth;
  // the pending text of the block being built
  NSMutableAttributedString *_pending;
  BOOL _lastSpace;
  // the selection: (text box index, character index)
  NSInteger _anchorBox, _anchorChar, _focusBox, _focusChar;
  BOOL _dragged;
  NSPoint _downPoint;
}
@end

@implementation MLHTMLView

- (instancetype) initWithFrame: (NSRect)frame
{
  if ((self = [super initWithFrame:frame])) {
    _texts = [NSMutableArray array];
    _cells = [NSMutableArray array];
    _anchorBox = _focusBox = -1;
  }
  return self;
}

- (BOOL) isFlipped { return YES; }
- (BOOL) acceptsFirstResponder { return YES; }

- (NSUInteger) remoteImageCount
{
  NSUInteger n = 0;
  for (MLImageCell *c in _cells) if (c->remote) n++;
  return n;
}

- (BOOL) remoteImagesLoaded { return _remoteLoaded; }

+ (NSArray *) linksOfHTML: (NSString *)html
{
  MLHTMLView *v = [[MLHTMLView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
  v->_linksOnly = YES;
  [v setHeader:nil html:html];
  return [v links];
}

- (NSArray *) links
{
  NSMutableArray *out = [NSMutableArray array];
  NSString *attachment = [NSString stringWithFormat:@"%C", (unichar)NSAttachmentCharacter];
  for (MLBox *t in _texts) {
    __block NSString *href = nil;
    __block NSMutableString *text = nil;
    void (^done)(void) = ^{
      if (href == nil) return;
      MLLink *l = [MLLink new];
      l.href = href;
      l.text = [[text stringByReplacingOccurrencesOfString:attachment withString:@""]
                 stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
      [out addObject:l];
    };
    eachRun(t->storage, NSLinkAttributeName, ^(id v, NSRange r) {
      NSString *h = [v isKindOfClass:[NSURL class]] ? [v absoluteString] : v;
      if (h != nil && [h isEqual:href]) {
        [text appendString:[[t->storage string] substringWithRange:r]];
        return;
      }
      done();
      href = h;
      text = h ? [[[t->storage string] substringWithRange:r] mutableCopy] : nil;
    });
    done();
  }
  return out;
}

// the declarations of an element: its tag, its attributes, <style>, style=
- (NSMutableDictionary *) declsFor: (xmlNode *)n tag: (NSString *)tag
{
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  static NSDictionary *defaults;
  if (defaults == nil) {
    defaults = @{
      @"p": @"margin-top:1em;margin-bottom:1em",
      @"h1": @"font-size:2em;font-weight:bold;margin-top:0.67em;margin-bottom:0.67em",
      @"h2": @"font-size:1.5em;font-weight:bold;margin-top:0.83em;margin-bottom:0.83em",
      @"h3": @"font-size:1.17em;font-weight:bold;margin-top:1em;margin-bottom:1em",
      @"h4": @"font-weight:bold;margin-top:1.33em;margin-bottom:1.33em",
      @"h5": @"font-size:0.83em;font-weight:bold;margin-top:1.67em;margin-bottom:1.67em",
      @"h6": @"font-size:0.67em;font-weight:bold;margin-top:2.33em;margin-bottom:2.33em",
      @"ul": @"margin-top:1em;margin-bottom:1em;padding-left:30px",
      @"ol": @"margin-top:1em;margin-bottom:1em;padding-left:30px",
      @"blockquote": @"margin:1em 30px",
      @"pre": @"margin-top:1em;margin-bottom:1em;font-family:monospace;white-space:pre",
      @"center": @"text-align:center",
      @"th": @"font-weight:bold;text-align:center",
      @"b": @"font-weight:bold", @"strong": @"font-weight:bold",
      @"i": @"font-style:italic", @"em": @"font-style:italic", @"cite": @"font-style:italic",
      @"u": @"text-decoration:underline", @"ins": @"text-decoration:underline",
      @"s": @"text-decoration:line-through", @"strike": @"text-decoration:line-through",
      @"del": @"text-decoration:line-through",
      @"code": @"font-family:monospace", @"tt": @"font-family:monospace", @"kbd": @"font-family:monospace",
      @"small": @"font-size:0.83em", @"big": @"font-size:1.2em",
      @"sub": @"font-size:0.83em", @"sup": @"font-size:0.83em",
      @"a": @"color:#1a4fb4;text-decoration:underline",
      @"body": @"margin:8px",
    };
  }
  NSString *def = defaults[tag];
  if (def) [d addEntriesFromDictionary:parseDecls(def)];

  // attributes
  NSString *v;
  if ((v = attr(n, "bgcolor"))) d[@"background-color"] = v;
  if (![tag isEqualToString:@"img"]) {
    if ((v = attr(n, "width"))) d[@"width"] = [v hasSuffix:@"%"] ? v : [v stringByAppendingString:@"px"];
    if ((v = attr(n, "height"))) d[@"height"] = [v hasSuffix:@"%"] ? v : [v stringByAppendingString:@"px"];
  }
  if ((v = [attr(n, "align") lowercaseString])) {
    if ([tag isEqualToString:@"table"] || [tag isEqualToString:@"img"]) d[@"-table-align"] = v;
    else d[@"text-align"] = v;
  }
  if ((v = attr(n, "valign"))) d[@"vertical-align"] = v;
  if ([tag isEqualToString:@"font"]) {
    if ((v = attr(n, "color"))) d[@"color"] = v;
    if ((v = attr(n, "size"))) {
      static const int sizes[] = {10, 13, 16, 18, 24, 32, 48};
      int k = [v intValue];
      if ([v hasPrefix:@"+"] || [v hasPrefix:@"-"]) k = 3 + k;
      d[@"font-size"] = [NSString stringWithFormat:@"%dpx", sizes[MAX(1, MIN(7, k)) - 1]];
    }
    if ((v = [attr(n, "face") lowercaseString]) && ([v rangeOfString:@"mono"].location != NSNotFound ||
                                                     [v rangeOfString:@"courier"].location != NSNotFound))
      d[@"font-family"] = @"monospace";
  }
  if ([tag isEqualToString:@"table"]) {
    if ((v = attr(n, "border")) && [v intValue] > 0)
      d[@"border"] = [NSString stringWithFormat:@"%dpx solid #808080", [v intValue]];
    if ((v = attr(n, "background"))) {} // images: not shown
  }
  // <style>
  // (looked up by tag, class and id, then in the order of the style
  // sheet: each element went through every rule, rules x elements was
  // minutes for a large message)
  if ([_ruleIndex count]) {
    NSString *cls = attr(n, "class"), *ident = [attr(n, "id") lowercaseString];
    NSArray *classes = cls ? [[cls lowercaseString] componentsSeparatedByCharactersInSet:
                               [NSCharacterSet whitespaceCharacterSet]] : @[];
    NSMutableArray *keys = [NSMutableArray arrayWithObject:[@"t:" stringByAppendingString:tag]];
    NSUInteger k = 0;
    for (NSString *c in classes) {
      if ([c length] == 0 || ++k > 32) continue;
      [keys addObject:[@".:" stringByAppendingString:c]];
    }
    if ([ident length]) [keys addObject:[@"#:" stringByAppendingString:ident]];
    NSMutableArray *found = [NSMutableArray array];
    for (NSString *key in keys) {
      for (NSArray *rule in _ruleIndex[key])
        if (selectorMatches(rule[2], [rule[2] count] - 1, n)) [found addObject:rule];
    }
    // by specificity, then in the order of the style sheet
    if ([found count] > 1) {
      [found sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
        NSComparisonResult r = [a[3] compare:b[3]];
        return r != NSOrderedSame ? r : [a[0] compare:b[0]];
      }];
    }
    NSNumber *last = nil;
    for (NSArray *rule in found) {
      if ([rule[0] isEqual:last]) continue;   // (a class given twice)
      last = rule[0];
      [d addEntriesFromDictionary:rule[1]];
    }
  }
  if ((v = attr(n, "style"))) [d addEntriesFromDictionary:parseDecls(v)];
  return d;
}

static BOOL hiddenBy(NSDictionary *d, xmlNode *n)
{
  NSString *display = [d[@"display"] lowercaseString];
  if ([display isEqualToString:@"none"]) return YES;
  if ([[d[@"visibility"] lowercaseString] isEqualToString:@"hidden"]) return YES;
  if ([d[@"opacity"] length] && [d[@"opacity"] doubleValue] <= 0.01) return YES;
  NSString *mh = d[@"max-height"];
  if (mh && [mh doubleValue] <= 0 && [[d[@"overflow"] lowercaseString] isEqualToString:@"hidden"]) return YES;
  NSString *fs = d[@"font-size"];
  if (fs && [fs doubleValue] <= 1 && [fs rangeOfString:@"%"].location == NSNotFound &&
      [fs rangeOfString:@"em"].location == NSNotFound) return YES;
  xmlChar *h = xmlGetProp(n, (const xmlChar *)"hidden");
  if (h) { xmlFree(h); return YES; }
  return NO;
}

// the inherited text style of an element
static MLTextStyle *textStyle(MLTextStyle *parent, NSDictionary *d)
{
  MLTextStyle *ts = [parent copy];
  NSString *v;
  if ((v = [d[@"font-size"] lowercaseString])) {
    static NSDictionary *words;
    if (words == nil) words = @{@"xx-small": @9, @"x-small": @10, @"small": @13, @"medium": @16,
                                @"large": @18, @"x-large": @24, @"xx-large": @32};
    if (words[v]) ts->size = [words[v] doubleValue];
    else if ([v isEqualToString:@"smaller"]) ts->size = parent->size * 0.83;
    else if ([v isEqualToString:@"larger"]) ts->size = parent->size * 1.2;
    else {
      Len l = parseLen(v, parent->size);
      CGFloat s = resolve(l, parent->size);
      if (s > 0) ts->size = s;
    }
  }
  if ((v = [d[@"font-weight"] lowercaseString]))
    ts->bold = [v isEqualToString:@"bold"] || [v isEqualToString:@"bolder"] || [v intValue] >= 600;
  if ((v = [d[@"font-style"] lowercaseString])) ts->italic = [v hasPrefix:@"italic"] || [v hasPrefix:@"oblique"];
  if ((v = [d[@"font-family"] lowercaseString]))
    ts->mono = [v rangeOfString:@"mono"].location != NSNotFound || [v rangeOfString:@"courier"].location != NSNotFound ||
               [v rangeOfString:@"consolas"].location != NSNotFound;
  if ((v = d[@"color"])) { NSColor *c = parseColor(v); if (c) ts->color = c; }
  if ((v = [d[@"text-decoration"] lowercaseString] ?: [d[@"text-decoration-line"] lowercaseString])) {
    ts->underline = [v rangeOfString:@"underline"].location != NSNotFound;
    ts->strike = [v rangeOfString:@"line-through"].location != NSNotFound;
  }
  if ((v = [d[@"text-align"] lowercaseString])) {
    if ([v hasPrefix:@"center"] || [v hasSuffix:@"center"]) ts->align = NSCenterTextAlignment;
    else if ([v hasPrefix:@"right"] || [v isEqualToString:@"end"]) ts->align = NSRightTextAlignment;
    else if ([v hasPrefix:@"justify"]) ts->align = NSJustifiedTextAlignment;
    else if ([v hasPrefix:@"left"] || [v isEqualToString:@"start"]) ts->align = NSLeftTextAlignment;
  }
  if ((v = [d[@"line-height"] lowercaseString])) {
    if ([v isEqualToString:@"normal"]) ts->lineHeight = 0;
    else {
      double x = [v doubleValue];
      if ([v rangeOfCharacterFromSet:[NSCharacterSet letterCharacterSet]].location == NSNotFound &&
          [v rangeOfString:@"%"].location == NSNotFound)
        ts->lineHeight = x * ts->size;
      else
        ts->lineHeight = resolve(parseLen(v, ts->size), ts->size);
      if (!isfinite(ts->lineHeight) || ts->lineHeight > 500) ts->lineHeight = 0;
    }
  }
  if ((v = [d[@"white-space"] lowercaseString])) ts->pre = [v hasPrefix:@"pre"];
  if ((v = [d[@"letter-spacing"] lowercaseString])) {
    CGFloat k = [v isEqualToString:@"normal"] ? 0 : resolve(parseLen(v, ts->size), ts->size);
    if (isfinite(k) && k > -ts->size / 2 && k < ts->size * 2) ts->kern = k;
  }
  return ts;
}

static void edges(NSDictionary *d, NSString *name, CGFloat em, CGFloat out[4], BOOL *autoL, BOOL *autoR)
{
  NSString *all = d[name];
  if (all) {
    NSArray *p = [[all stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
                   componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSMutableArray *v = [NSMutableArray array];
    for (NSString *x in p) if ([x length]) [v addObject:x];
    if ([v count] == 1) [v addObjectsFromArray:@[v[0], v[0], v[0]]];
    else if ([v count] == 2) [v addObjectsFromArray:@[v[0], v[1]]];
    else if ([v count] == 3) [v addObject:v[1]];
    for (int k = 0; k < 4 && k < (int)[v count]; k++) {
      if (autoL && [[v[k] lowercaseString] isEqualToString:@"auto"]) {
        if (k == 3) *autoL = YES;
        if (k == 1) *autoR = YES;
        out[k] = 0;
        continue;
      }
      out[k] = MAX(0, resolve(parseLen(v[k], em), 0));
    }
  }
  NSString *sides[] = {@"-top", @"-right", @"-bottom", @"-left"};
  for (int k = 0; k < 4; k++) {
    NSString *x = d[[name stringByAppendingString:sides[k]]];
    if (x == nil) continue;
    if (autoL && [[x lowercaseString] isEqualToString:@"auto"]) {
      if (k == 3) *autoL = YES;
      if (k == 1) *autoR = YES;
      out[k] = 0;
    } else {
      out[k] = MAX(0, resolve(parseLen(x, em), 0));
    }
  }
}

// a border shorthand: its width (0 for none)
static CGFloat borderWidth(NSString *s, NSColor **color)
{
  s = [s lowercaseString];
  if (color && [s rangeOfString:@"transparent"].location != NSNotFound) *color = [NSColor clearColor];
  if ([s rangeOfString:@"none"].location != NSNotFound || [s rangeOfString:@"hidden"].location != NSNotFound) return 0;
  CGFloat w = -1;
  for (NSString *x in [s componentsSeparatedByString:@" "]) {
    if ([x length] && (isdigit([x characterAtIndex:0]) || [x characterAtIndex:0] == '.')) {
      w = resolve(parseLen(x, 16), 0);
      break;
    }
    if ([x isEqualToString:@"thin"]) w = 1;
    if ([x isEqualToString:@"medium"]) w = 3;
    if ([x isEqualToString:@"thick"]) w = 5;
  }
  NSColor *c = colorIn(s);
  if (c && color) *color = c;
  if (w < 0) w = ([s rangeOfString:@"solid"].location != NSNotFound ||
                  [s rangeOfString:@"dotted"].location != NSNotFound ||
                  [s rangeOfString:@"dashed"].location != NSNotFound) ? 3 : 0;
  return w;
}

- (void) applyBox: (MLBox *)b decls: (NSDictionary *)d style: (MLTextStyle *)ts
{
  NSString *v;
  if ((v = d[@"background-color"])) b->bg = parseColor(v);
  else if ((v = d[@"background"])) b->bg = colorIn(v);
  b->borderColor = ts->color;
  if ((v = d[@"border"])) {
    NSColor *c = nil;
    CGFloat w = borderWidth(v, &c);
    for (int k = 0; k < 4; k++) b->border[k] = w;
    if (c) b->borderColor = c;
  }
  NSString *sides[] = {@"border-top", @"border-right", @"border-bottom", @"border-left"};
  for (int k = 0; k < 4; k++) {
    if ((v = d[sides[k]])) {
      NSColor *c = nil;
      b->border[k] = borderWidth(v, &c);
      if (c) b->borderColor = c;
    }
  }
  if ((v = d[@"border-width"])) {
    CGFloat w = resolve(parseLen(v, ts->size), 0);
    if (w >= 0) for (int k = 0; k < 4; k++) if (b->border[k] > 0 || d[@"border-style"]) b->border[k] = w;
  }
  if ((v = d[@"border-color"])) {
    NSColor *c = [[v lowercaseString] hasPrefix:@"transparent"] ? [NSColor clearColor] : (parseColor(v) ?: colorIn(v));
    if (c) b->borderColor = c;
  }
  if ((v = d[@"border-radius"])) {
    NSString *first = [[v componentsSeparatedByString:@"/"] firstObject];
    NSMutableArray *p = [NSMutableArray array];
    for (NSString *x in [first componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]])
      if ([x length]) [p addObject:x];
    if ([p count] == 1) [p addObjectsFromArray:@[p[0], p[0], p[0]]];
    else if ([p count] == 2) [p addObjectsFromArray:@[p[0], p[1]]];
    else if ([p count] == 3) [p addObject:p[1]];
    for (int k = 0; k < 4 && k < (int)[p count]; k++) b->radii[k] = MAX(0, resolve(parseLen(p[k], ts->size), 0));
  }
  NSString *corners[] = {@"border-top-left-radius", @"border-top-right-radius",
                         @"border-bottom-right-radius", @"border-bottom-left-radius"};
  for (int k = 0; k < 4; k++)
    if ((v = d[corners[k]])) b->radii[k] = MAX(0, resolve(parseLen([[v componentsSeparatedByString:@" "] firstObject], ts->size), 0));
  b->radius = MAX(MAX(b->radii[0], b->radii[1]), MAX(b->radii[2], b->radii[3]));
  edges(d, @"padding", ts->size, b->pad, NULL, NULL);
  edges(d, @"margin", ts->size, b->margin, &b->autoLeft, &b->autoRight);
  if ((v = d[@"width"])) b->width = parseLen(v, ts->size);
  if ((v = d[@"height"])) b->height = parseLen(v, ts->size);
  if ((v = d[@"max-width"])) b->maxWidth = parseLen(v, ts->size);
  if ((v = d[@"min-width"])) b->minWidth = parseLen(v, ts->size);
  if ((v = [d[@"vertical-align"] lowercaseString])) b->valign = [v isEqualToString:@"top"] ? 1 : [v isEqualToString:@"bottom"] ? 2 : 0;
  if ((v = d[@"-table-align"])) {
    b->tableAlignSet = YES;
    b->tableAlign = [v isEqualToString:@"center"] ? NSCenterTextAlignment :
                    [v isEqualToString:@"right"] ? NSRightTextAlignment : NSLeftTextAlignment;
  }
  b->align = ts->align;
}

// --- building -------------------------------------------------------------

- (void) flushInto: (MLBox *)container align: (NSTextAlignment)align
{
  if (_pending == nil) return;
  NSString *s = [_pending string];
  BOOL empty = [[s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0;
  if (!empty) {
    // no space at the start and the end of the block
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    while ([_pending length] && [ws characterIsMember:[[_pending string] characterAtIndex:0]])
      [_pending deleteCharactersInRange:NSMakeRange(0, 1)];
    while ([_pending length] && [ws characterIsMember:[[_pending string] characterAtIndex:[_pending length] - 1]])
      [_pending deleteCharactersInRange:NSMakeRange([_pending length] - 1, 1)];
    [MLMessage makeVisible:_pending];
    [MLHTML useFallbackFonts:_pending];
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    [ps setAlignment:align];
    eachRun(_pending, @"MLLineHeight", ^(id value, NSRange r) {
      if (value && [value doubleValue] > 0) {
        NSMutableParagraphStyle *p = [ps mutableCopy];
        [p setMinimumLineHeight:[value doubleValue]];
        [_pending addAttribute:NSParagraphStyleAttributeName value:p range:r];
      } else {
        [_pending addAttribute:NSParagraphStyleAttributeName value:ps range:r];
      }
    });
    MLBox *t = [[MLBox alloc] initWithKind:BoxText];
    t->storage = [[NSTextStorage alloc] initWithAttributedString:_pending];
    t->lm = [NSLayoutManager new];
    t->tc = [[NSTextContainer alloc] initWithContainerSize:NSMakeSize(100, 1e7)];
    [t->tc setLineFragmentPadding:0];
    [t->lm addTextContainer:t->tc];
    [t->storage addLayoutManager:t->lm];
    t->align = align;
    [container->children addObject:t];
  }
  _pending = nil;
  _lastSpace = YES;
}

- (NSDictionary *) attributesFor: (MLTextStyle *)ts
{
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  a[NSFontAttributeName] = fontFor(ts);
  a[NSForegroundColorAttributeName] = ts->color ?: [NSColor blackColor];
  if (ts->underline) a[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
  if (ts->strike) a[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
  if (ts->href) a[NSLinkAttributeName] = ts->href;
  if (ts->lineHeight > 0) a[@"MLLineHeight"] = @(ts->lineHeight);
  if (ts->kern != 0) a[NSKernAttributeName] = @(ts->kern);
  return a;
}

- (void) appendText: (NSString *)text style: (MLTextStyle *)ts
{
  if (_pending == nil) {
    _pending = [NSMutableAttributedString new];
    _lastSpace = YES;
  }
  NSString *t = text;
  if (!ts->pre) {
    NSMutableString *m = [NSMutableString stringWithCapacity:[text length]];
    for (NSUInteger i = 0; i < [text length]; i++) {
      unichar c = [text characterAtIndex:i];
      if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f') {
        if (!_lastSpace) [m appendString:@" "];
        _lastSpace = YES;
      } else {
        [m appendFormat:@"%C", c];
        _lastSpace = NO;
      }
    }
    t = m;
  } else if ([t length]) {
    _lastSpace = [[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:[t characterAtIndex:[t length] - 1]];
  }
  if ([t length] == 0) return;
  [_pending appendAttributedString:[[NSAttributedString alloc] initWithString:t attributes:[self attributesFor:ts]]];
}

- (void) appendImage: (xmlNode *)n decls: (NSDictionary *)d style: (MLTextStyle *)ts
{
  MLImageCell *cell = [MLImageCell new];
  cell->src = attr(n, "src") ?: @"";
  cell->alt = [attr(n, "alt") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  NSString *v;
  if ((v = attr(n, "width"))) cell->w = parseLen([v hasSuffix:@"%"] ? v : [v stringByAppendingString:@"px"], ts->size);
  if ((v = attr(n, "height"))) cell->h = parseLen([v hasSuffix:@"%"] ? v : [v stringByAppendingString:@"px"], ts->size);
  if ((v = d[@"width"])) { Len l = parseLen(v, ts->size); if (l.unit) cell->w = l; }
  if ((v = d[@"height"])) { Len l = parseLen(v, ts->size); if (l.unit) cell->h = l; }
  NSString *lower = [cell->src lowercaseString];
  if (_linksOnly) {
    // (only the links are wanted)
  } else if ([lower hasPrefix:@"cid:"]) {
    NSString *cid = [[cell->src substringFromIndex:4] lowercaseString];
    for (NSString *k in _inlineImages) {
      if ([[k lowercaseString] isEqualToString:cid]) {
        cell->picture = safeImage(_inlineImages[k]);
        break;
      }
    }
  } else if ([lower hasPrefix:@"data:image/"]) {
    NSRange comma = [cell->src rangeOfString:@","];
    if (comma.location != NSNotFound && [[lower substringToIndex:comma.location] hasSuffix:@";base64"] &&
        [cell->src length] < 8 * 1024 * 1024) {
      NSData *data = [[NSData alloc] initWithBase64EncodedString:[cell->src substringFromIndex:NSMaxRange(comma)]
                                                         options:NSDataBase64DecodingIgnoreUnknownCharacters];
      if (data) cell->picture = safeImage(data);
    }
  } else if ([lower hasPrefix:@"http://"] || [lower hasPrefix:@"https://"] || [lower hasPrefix:@"//"]) {
    cell->remote = YES;
    if ([lower hasPrefix:@"//"]) cell->src = [@"https:" stringByAppendingString:cell->src];
  }
  [_cells addObject:cell];
  NSTextAttachment *att = [[NSTextAttachment alloc] initWithFileWrapper:nil];
  [att setAttachmentCell:cell];
  NSMutableAttributedString *s = [[NSAttributedString attributedStringWithAttachment:att] mutableCopy];
  if (ts->href) [s addAttribute:NSLinkAttributeName value:ts->href range:NSMakeRange(0, [s length])];
  if (_pending == nil) _pending = [NSMutableAttributedString new];
  [_pending appendAttributedString:s];
  _lastSpace = NO;
}

- (void) walk: (xmlNode *)node style: (MLTextStyle *)parentStyle into: (MLBox *)container
{
  for (xmlNode *n = node; n; n = n->next) {
    if (n->type == XML_TEXT_NODE || n->type == XML_CDATA_SECTION_NODE) {
      xmlChar *c = xmlNodeGetContent(n);
      if (c) {
        [self appendText:[NSString stringWithUTF8String:(const char *)c] ?: @"" style:parentStyle];
        xmlFree(c);
      }
      continue;
    }
    if (n->type != XML_ELEMENT_NODE) continue;
    NSString *tag = [[NSString stringWithUTF8String:(const char *)n->name] lowercaseString];
    static NSSet *skip, *blocks;
    if (skip == nil) {
      skip = [NSSet setWithObjects:@"head", @"script", @"style", @"noscript", @"template", @"title",
                @"meta", @"link", @"iframe", @"object", @"embed", @"applet", @"svg", @"math", @"video",
                @"audio", @"canvas", @"input", @"select", @"textarea", @"map", @"area", @"base", nil];
      blocks = [NSSet setWithObjects:@"div", @"p", @"h1", @"h2", @"h3", @"h4", @"h5", @"h6", @"ul",
                @"ol", @"li", @"blockquote", @"center", @"pre", @"section", @"article", @"header",
                @"footer", @"nav", @"main", @"aside", @"form", @"dl", @"dt", @"dd", @"address",
                @"figure", @"figcaption", @"fieldset", @"body", @"html", @"caption", @"details",
                @"summary", nil];
    }
    if ([skip containsObject:tag]) continue;
    NSMutableDictionary *d = [self declsFor:n tag:tag];
    if (hiddenBy(d, n)) continue;
    MLTextStyle *ts = textStyle(parentStyle, d);
    if ([tag isEqualToString:@"a"]) {
      NSString *href = [attr(n, "href") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
      if ([href length] && ![[href lowercaseString] hasPrefix:@"javascript:"]) ts->href = href;
    }
    NSString *display = [d[@"display"] lowercaseString];

    if ([tag isEqualToString:@"br"]) {
      if (_pending == nil) _pending = [NSMutableAttributedString new];
      [_pending appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"
                                                                       attributes:[self attributesFor:ts]]];
      _lastSpace = YES;
      continue;
    }
    if ([tag isEqualToString:@"img"]) {
      BOOL block = [display isEqualToString:@"block"];
      if (block) [self flushInto:container align:parentStyle->align];
      [self appendImage:n decls:d style:ts];
      if (block) {
        NSTextAlignment a = parentStyle->align;
        MLBox *tmp = [MLBox new];
        [self applyBox:tmp decls:d style:ts];
        if (tmp->autoLeft && tmp->autoRight) a = NSCenterTextAlignment;
        [self flushInto:container align:a];
      }
      continue;
    }
    if ([tag isEqualToString:@"hr"]) {
      [self flushInto:container align:parentStyle->align];
      MLBox *r = [[MLBox alloc] initWithKind:BoxRule];
      [self applyBox:r decls:d style:ts];
      r->margin[0] = r->margin[2] = 8;
      if (r->bg == nil) r->bg = [NSColor colorWithCalibratedWhite:0.75 alpha:1];
      [container->children addObject:r];
      continue;
    }
    if ([tag isEqualToString:@"table"]) {
      [self flushInto:container align:parentStyle->align];
      [container->children addObject:[self tableFrom:n decls:d style:ts]];
      continue;
    }
    BOOL inlineBlock = [display hasPrefix:@"inline-block"] || [display isEqualToString:@"inline-table"];
    BOOL block = [blocks containsObject:tag] || [display isEqualToString:@"block"] ||
                 [display isEqualToString:@"list-item"] || [display isEqualToString:@"table"] ||
                 [display isEqualToString:@"flex"] || inlineBlock;
    if ([display isEqualToString:@"inline"]) block = NO;
    if (block) {
      [self flushInto:container align:parentStyle->align];
      MLBox *b = [[MLBox alloc] initWithKind:BoxBlock];
      [self applyBox:b decls:d style:ts];
      b->shrink = inlineBlock;
      if (inlineBlock) b->tableAlign = parentStyle->align, b->tableAlignSet = YES;
      if ([tag isEqualToString:@"ul"]) ts->list = 1;
      if ([tag isEqualToString:@"ol"]) ts->list = 2;
      [container->children addObject:b];
      if ([tag isEqualToString:@"li"]) {
        NSString *mark = parentStyle->list == 2 ? [NSString stringWithFormat:@"%d. ", ++container->listCounter] : @"• ";
        MLTextStyle *ms = [ts copy];
        ms->pre = YES;
        [self appendText:mark style:ms];
      }
      [self walk:n->children style:ts into:b];
      [self flushInto:b align:ts->align];
      continue;
    }
    // inline
    [self walk:n->children style:ts into:container];
  }
}

- (MLBox *) tableFrom: (xmlNode *)n decls: (NSDictionary *)d style: (MLTextStyle *)ts
{
  MLBox *t = [[MLBox alloc] initWithKind:BoxTable];
  [self applyBox:t decls:d style:ts];
  NSString *v;
  t->spacing = (v = attr(n, "cellspacing")) ? MAX(0, MIN(100, [v doubleValue])) : 2;
  if (!isfinite(t->spacing)) t->spacing = 2;
  if ([[d[@"border-collapse"] lowercaseString] isEqualToString:@"collapse"]) t->spacing = 0;
  CGFloat padding = (v = attr(n, "cellpadding")) ? MAX(0, MIN(100, [v doubleValue])) : 1;
  if (!isfinite(padding)) padding = 1;
  xmlChar *bv = xmlGetProp(n, (const xmlChar *)"border");
  CGFloat cellBorder = bv ? MIN(1, MAX(0, atof((const char *)bv))) : 0;
  if (bv) xmlFree(bv);
  // a table does not take the alignment of its text from outside, but
  // an align=center cell centers the tables in it (quirks)
  MLTextStyle *inner = [ts copy];
  // (quirks, as most mail: the text of a table starts at the left)
  if (d[@"text-align"] == nil) inner->align = NSLeftTextAlignment;
  NSMutableArray *rows = [NSMutableArray array];
  for (xmlNode *c = n->children; c; c = c->next) {
    if (c->type != XML_ELEMENT_NODE) continue;
    NSString *ct = [[NSString stringWithUTF8String:(const char *)c->name] lowercaseString];
    if ([ct isEqualToString:@"tr"]) [rows addObject:[NSValue valueWithPointer:c]];
    else if ([ct isEqualToString:@"thead"] || [ct isEqualToString:@"tbody"] || [ct isEqualToString:@"tfoot"]) {
      NSDictionary *gd = [self declsFor:c tag:ct];
      if (hiddenBy(gd, c)) continue;
      for (xmlNode *r = c->children; r; r = r->next)
        if (r->type == XML_ELEMENT_NODE && xmlStrcasecmp(r->name, (const xmlChar *)"tr") == 0)
          [rows addObject:[NSValue valueWithPointer:r]];
    } else if ([ct isEqualToString:@"caption"]) {
      // shown over the table, as a row of one cell
    }
  }
  for (NSValue *rv in rows) {
    xmlNode *r = [rv pointerValue];
    NSMutableDictionary *rd = [self declsFor:r tag:@"tr"];
    if (hiddenBy(rd, r)) continue;
    MLTextStyle *rs = textStyle(inner, rd);
    MLBox *row = [[MLBox alloc] initWithKind:BoxRow];
    [self applyBox:row decls:rd style:rs];
    for (xmlNode *c = r->children; c; c = c->next) {
      if (c->type != XML_ELEMENT_NODE) continue;
      NSString *ct = [[NSString stringWithUTF8String:(const char *)c->name] lowercaseString];
      if (![ct isEqualToString:@"td"] && ![ct isEqualToString:@"th"]) continue;
      NSMutableDictionary *cd = [self declsFor:c tag:ct];
      if (hiddenBy(cd, c)) continue;
      [cd removeObjectForKey:@"display"];
      MLTextStyle *cs = textStyle(rs, cd);
      MLBox *cell = [[MLBox alloc] initWithKind:BoxCell];
      for (int k = 0; k < 4; k++) cell->pad[k] = padding, cell->border[k] = cellBorder;
      cell->borderColor = [NSColor grayColor];
      [self applyBox:cell decls:cd style:cs];
      if (cell->bg == nil) cell->bg = nil;
      NSString *span = attr(c, "colspan");
      cell->colspan = MAX(1, MIN(50, span ? [span intValue] : 1));
      if (!cd[@"vertical-align"] && rd[@"vertical-align"]) cell->valign = row->valign;
      _pending = nil;
      [self walk:c->children style:cs into:cell];
      [self flushInto:cell align:cs->align];
      [row->children addObject:cell];
    }
    if ([row->children count]) [t->children addObject:row];
  }
  return t;
}

- (void) setHeader: (NSAttributedString *)header html: (NSString *)html
{
  _root = [[MLBox alloc] initWithKind:BoxBlock];
  [_texts removeAllObjects];
  [_cells removeAllObjects];
  _rules = [NSMutableArray array];
  _ruleIndex = nil;
  {
    NSScrollView *sv = [self enclosingScrollView];
    NSSize vs = sv ? [sv contentSize] : [self frame].size;
    if (vs.width > 50) viewportWidth = vs.width;
    if (vs.height > 50) viewportHeight = vs.height;
  }
  _remoteLoaded = NO;
  _anchorBox = _focusBox = -1;
  _pending = nil;

  if ([header length]) {
    MLBox *hb = [[MLBox alloc] initWithKind:BoxBlock];
    hb->pad[0] = hb->pad[1] = hb->pad[3] = 8;
    hb->pad[2] = 6;
    hb->border[2] = 1;
    hb->borderColor = [NSColor colorWithCalibratedWhite:0.75 alpha:1];
    hb->bg = [NSColor colorWithCalibratedWhite:0.97 alpha:1];
    _pending = [header mutableCopy];
    [self flushInto:hb align:NSLeftTextAlignment];
    [_root->children addObject:hb];
  }

  NSString *clean = [MLHTML withoutConditionalComments:html ?: @""];
  NSData *data = [clean dataUsingEncoding:NSUTF8StringEncoding];
  htmlDocPtr doc = htmlReadMemory([data bytes], (int)[data length], NULL, "UTF-8",
                                  HTML_PARSE_NOERROR | HTML_PARSE_NOWARNING | HTML_PARSE_NONET |
                                  HTML_PARSE_RECOVER | HTML_PARSE_NOBLANKS);
  if (doc) {
    xmlNode *top = xmlDocGetRootElement(doc);
    // <style> anywhere
    NSMutableArray *stack = [NSMutableArray arrayWithObject:[NSValue valueWithPointer:top]];
    while ([stack count]) {
      xmlNode *s = [[stack lastObject] pointerValue];
      [stack removeLastObject];
      for (xmlNode *c = s ? s->children : NULL; c; c = c->next) {
        if (c->type != XML_ELEMENT_NODE) continue;
        if (xmlStrcasecmp(c->name, (const xmlChar *)"style") == 0) {
          xmlChar *css = xmlNodeGetContent(c);
          if (css) {
            if ([_rules count] < MAX_STYLE_RULES)
              parseStyleSheet([NSString stringWithUTF8String:(const char *)css] ?: @"", _rules);
            xmlFree(css);
          }
        } else {
          [stack addObject:[NSValue valueWithPointer:c]];
        }
      }
    }
    // the rules by what they select
    _ruleIndex = [NSMutableDictionary dictionary];
    NSUInteger order = 0;
    for (NSArray *rule in _rules) {
      // (by the rightmost compound: its id, else its first class, else its tag)
      NSArray *compiled = compileSelector(rule[0]);
      if (compiled == nil) continue;
      NSDictionary *right = [compiled lastObject];
      NSString *key = right[@"id"] ? [@"#:" stringByAppendingString:right[@"id"]] :
                      [right[@"classes"] count] ? [@".:" stringByAppendingString:right[@"classes"][0]] :
                      [@"t:" stringByAppendingString:right[@"tag"]];
      NSMutableArray *list = _ruleIndex[key];
      if (list == nil) _ruleIndex[key] = list = [NSMutableArray array];
      [list addObject:@[@(order++), rule[1], compiled, @(specificityOf(compiled))]];
    }

    MLTextStyle *ts = [MLTextStyle new];
    ts->size = 14;
    ts->color = [NSColor blackColor];
    ts->align = NSLeftTextAlignment;
    MLBox *page = [[MLBox alloc] initWithKind:BoxBlock];
    page->pad[0] = page->pad[1] = page->pad[2] = page->pad[3] = 8;
    [_root->children addObject:page];
    // the body's background is the page's
    for (xmlNode *c = top ? top->children : NULL; c; c = c->next) {
      if (c->type == XML_ELEMENT_NODE && xmlStrcasecmp(c->name, (const xmlChar *)"body") == 0) {
        NSDictionary *bd = [self declsFor:c tag:@"body"];
        NSString *v = bd[@"background-color"] ?: bd[@"background"];
        if (v) page->bg = parseColor(v) ?: colorIn(v);
      }
    }
    [self walk:top style:ts into:page];
    [self flushInto:page align:ts->align];
    xmlFreeDoc(doc);
  }
  [self collectTexts:_root];
  _laidOutWidth = -1;
  if (!_linksOnly) [self relayout];
}

- (void) collectTexts: (MLBox *)b
{
  if (b->kind == BoxText) [_texts addObject:b];
  for (MLBox *c in b->children) [self collectTexts:c];
}

// --- measuring --------------------------------------------------------------

static CGFloat hsum(CGFloat *e) { return e[1] + e[3]; }

// min-width: the box is at least as wide (over max-width, as in CSS)
- (void) measure: (MLBox *)b
{
  if (b->measured) return;
  [self measureBox:b];
  if (b->minWidth.unit == 'p' && b->kind != BoxText) {
    CGFloat w = b->minWidth.v + (b->kind == BoxCell || b->kind == BoxTable ? 0 :
                                 hsum(b->pad) + hsum(b->border));
    b->minW = MAX(b->minW, w);
    b->maxW = MAX(b->maxW, b->minW);
  }
}

- (void) measureBox: (MLBox *)b
{
  if (b->measured) return;
  b->measured = YES;
  CGFloat extra = hsum(b->pad) + hsum(b->border);
  if (b->kind == BoxText) {
    for (MLImageCell *c in [self cellsIn:b]) c->containerWidth = 0;
    [b->tc setContainerSize:NSMakeSize(1e6, 1e7)];
    [b->lm glyphRangeForTextContainer:b->tc];
    b->maxW = ceil(NSWidth([b->lm usedRectForTextContainer:b->tc])) + 1;
    // the longest word (letters of Chinese and Japanese break anywhere)
    NSString *s = [b->storage string];
    CGFloat longest = 0;
    NSUInteger i = 0, n = [s length];
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    while (i < n) {
      while (i < n && [ws characterIsMember:[s characterAtIndex:i]]) i++;
      NSUInteger j = i;
      while (j < n && ![ws characterIsMember:[s characterAtIndex:j]] && [s characterAtIndex:j] < 0x2e80) j++;
      if (j == i && i < n) j = i + 1;
      if (j > i) {
        NSAttributedString *w = [b->storage attributedSubstringFromRange:NSMakeRange(i, MIN(j - i, 60))];
        CGFloat ww = [w size].width;
        id att = [b->storage attribute:NSAttachmentAttributeName atIndex:i effectiveRange:NULL];
        if (att) {
          MLImageCell *c = (MLImageCell *)[att attachmentCell];
          ww = c->w.unit == 'p' ? c->w.v : (c->picture ? [c cellSize].width : 0);
        }
        longest = MAX(longest, ww);
      }
      i = j;
    }
    b->minW = MIN(ceil(longest) + 1, b->maxW);
    return;
  }
  if (b->kind == BoxRule) { b->minW = b->maxW = extra; return; }
  if (b->kind == BoxTable) {
    NSMutableArray *mins = [NSMutableArray array], *maxs = [NSMutableArray array];
    [self columnsOf:b mins:mins maxs:maxs fixed:nil percent:nil];
    CGFloat mn = 0, mx = 0;
    for (NSNumber *x in mins) mn += [x doubleValue];
    for (NSNumber *x in maxs) mx += [x doubleValue];
    CGFloat sp = b->spacing * ([mins count] + 1);
    b->minW = mn + sp + extra;
    b->maxW = MAX(b->minW, mx + sp + extra);
    if (b->width.unit == 'p') b->minW = b->maxW = MAX(b->width.v, b->minW);
    return;
  }
  CGFloat mn = 0, mx = 0;
  for (MLBox *c in b->children) {
    [self measure:c];
    CGFloat m = hsum(c->margin);
    mn = MAX(mn, c->minW + m);
    mx = MAX(mx, c->maxW + m);
  }
  b->minW = mn + extra;
  b->maxW = mx + extra;
  if (b->width.unit == 'p') {
    CGFloat w = b->kind == BoxCell ? b->width.v : b->width.v + extra;
    b->minW = MAX(b->minW, w);
    b->maxW = MAX(b->minW, w);
  }
  if (b->maxWidth.unit == 'p') b->maxW = MIN(b->maxW, MAX(b->minW, b->maxWidth.v + extra));
}

- (NSArray *) cellsIn: (MLBox *)t
{
  NSMutableArray *a = [NSMutableArray array];
  eachRun(t->storage, NSAttachmentAttributeName, ^(id v, NSRange r) {
    if (v && [[v attachmentCell] isKindOfClass:[MLImageCell class]]) [a addObject:[v attachmentCell]];
  });
  return a;
}

static int columnCount(MLBox *t)
{
  int n = 0;
  for (MLBox *row in t->children) {
    int k = 0;
    for (MLBox *c in row->children) k += c->colspan;
    n = MAX(n, k);
  }
  return n;
}

- (void) columnsOf: (MLBox *)t mins: (NSMutableArray *)mins maxs: (NSMutableArray *)maxs
             fixed: (NSMutableArray *)fixed percent: (NSMutableArray *)percent
{
  int n = columnCount(t);
  for (int k = 0; k < n; k++) {
    [mins addObject:@0];
    [maxs addObject:@0];
    [fixed addObject:@(-1)];
    [percent addObject:@(-1)];
  }
  // one column first, then the spans
  for (int pass = 0; pass < 2; pass++) {
    for (MLBox *row in t->children) {
      int col = 0;
      for (MLBox *c in row->children) {
        if ((c->colspan == 1) == (pass == 0)) {
          [self measure:c];
          if (c->colspan == 1) {
            mins[col] = @(MAX([mins[col] doubleValue], c->minW));
            maxs[col] = @(MAX([maxs[col] doubleValue], c->maxW));
            if (c->width.unit == 'p') fixed[col] = @(MAX([fixed[col] doubleValue], MAX(c->width.v, c->minW)));
            if (c->width.unit == '%') percent[col] = @(MAX([percent[col] doubleValue], c->width.v));
          } else {
            CGFloat smin = 0, smax = 0;
            for (int k = col; k < col + c->colspan && k < n; k++) {
              smin += [mins[k] doubleValue];
              smax += [maxs[k] doubleValue];
            }
            CGFloat gap = t->spacing * (c->colspan - 1);
            int cnt = MIN(c->colspan, n - col);
            if (c->minW > smin + gap && cnt > 0)
              for (int k = col; k < col + cnt; k++) mins[k] = @([mins[k] doubleValue] + (c->minW - smin - gap) / cnt);
            if (c->maxW > smax + gap && cnt > 0)
              for (int k = col; k < col + cnt; k++) maxs[k] = @([maxs[k] doubleValue] + (c->maxW - smax - gap) / cnt);
          }
        }
        col += c->colspan;
      }
    }
  }
  for (int k = 0; k < n; k++) if ([maxs[k] doubleValue] < [mins[k] doubleValue]) maxs[k] = mins[k];
}

// --- layout ------------------------------------------------------------------

static void shift(MLBox *b, CGFloat dy)
{
  b->frame.origin.y += dy;
  for (MLBox *c in b->children) shift(c, dy);
}

// the width of a block child in avail (its border box)
- (CGFloat) widthOf: (MLBox *)c in: (CGFloat)avail
{
  CGFloat room = MAX(0, avail - hsum(c->margin));
  CGFloat extra = hsum(c->pad) + hsum(c->border);
  CGFloat w = resolve(c->width, avail);
  if (w >= 0 && c->kind != BoxTable && c->kind != BoxCell) w += extra;
  if (w < 0) {
    if (c->kind == BoxTable || c->shrink) {
      [self measure:c];
      w = MIN(room, c->maxW);
    } else {
      w = room;
    }
  }
  CGFloat mw = resolve(c->maxWidth, avail);
  if (mw >= 0) w = MIN(w, mw + (c->kind == BoxTable ? 0 : extra));
  CGFloat mnw = resolve(c->minWidth, avail);
  if (mnw >= 0) w = MAX(w, mnw + (c->kind == BoxTable || c->kind == BoxCell ? 0 : extra));
  return floor(MIN(w, room));
}

- (CGFloat) layoutChildrenOf: (MLBox *)b x: (CGFloat)x y: (CGFloat)y width: (CGFloat)w
{
  CGFloat cy = y, prevBottom = 0;
  BOOL first = YES;
  for (MLBox *c in b->children) {
    CGFloat top = first ? c->margin[0] : MAX(prevBottom, c->margin[0]);
    cy += top;
    CGFloat cw = [self widthOf:c in:w];
    CGFloat cx = x + c->margin[3];
    CGFloat free = w - hsum(c->margin) - cw;
    NSTextAlignment place = NSLeftTextAlignment;
    if (c->autoLeft && c->autoRight) place = NSCenterTextAlignment;
    else if (c->autoLeft) place = NSRightTextAlignment;
    else if (c->tableAlignSet) place = c->tableAlign;
    else if (c->kind == BoxTable && b->align != NSJustifiedTextAlignment) place = b->align;
    if (free > 0 && place == NSCenterTextAlignment) cx += floor(free / 2);
    else if (free > 0 && place == NSRightTextAlignment) cx += free;
    CGFloat h = [self layout:c x:cx y:cy width:cw];
    cy += h;
    prevBottom = c->margin[2];
    first = NO;
  }
  return cy - y + prevBottom;
}

// lays b out with its border box at x, y, w wide: its height
- (CGFloat) layout: (MLBox *)b x: (CGFloat)x y: (CGFloat)y width: (CGFloat)w
{
  if (b->kind == BoxText) {
    for (MLImageCell *c in [self cellsIn:b]) c->containerWidth = w;
    [b->tc setContainerSize:NSMakeSize(MAX(1, w), 1e7)];
    [b->lm invalidateLayoutForCharacterRange:NSMakeRange(0, [b->storage length]) actualCharacterRange:NULL];
    [b->lm glyphRangeForTextContainer:b->tc];
    CGFloat h = ceil(NSHeight([b->lm usedRectForTextContainer:b->tc]));
    b->frame = NSMakeRect(x, y, w, h);
    return h;
  }
  if (b->kind == BoxRule) {
    CGFloat h = MAX(1, resolve(b->height, 0) > 0 ? resolve(b->height, 0) : 1);
    b->frame = NSMakeRect(x, y, w, h);
    return h;
  }
  CGFloat ix = x + b->pad[3] + b->border[3], iy = y + b->pad[0] + b->border[0];
  CGFloat iw = MAX(0, w - hsum(b->pad) - hsum(b->border));
  CGFloat h;
  if (b->kind == BoxTable) h = [self layoutTable:b x:ix y:iy width:iw];
  else h = [self layoutChildrenOf:b x:ix y:iy width:iw];
  h += b->pad[0] + b->pad[2] + b->border[0] + b->border[2];
  CGFloat spec = resolve(b->height, 0);
  if (spec > h && b->kind != BoxCell) h = spec;
  b->frame = NSMakeRect(x, y, w, h);
  return h;
}

- (CGFloat) layoutTable: (MLBox *)t x: (CGFloat)x y: (CGFloat)y width: (CGFloat)w
{
  NSMutableArray *mins = [NSMutableArray array], *maxs = [NSMutableArray array];
  NSMutableArray *fixed = [NSMutableArray array], *percent = [NSMutableArray array];
  [self columnsOf:t mins:mins maxs:maxs fixed:fixed percent:percent];
  int n = (int)[mins count];
  if (n == 0) return 0;
  CGFloat inner = MAX(0, w - t->spacing * (n + 1));
  CGFloat *cw = calloc(n, sizeof(CGFloat));
  BOOL *isAuto = calloc(n, sizeof(BOOL));
  CGFloat total = 0;
  for (int k = 0; k < n; k++) {
    CGFloat mn = [mins[k] doubleValue];
    if ([fixed[k] doubleValue] >= 0) cw[k] = MAX(mn, [fixed[k] doubleValue]);
    else if ([percent[k] doubleValue] >= 0) cw[k] = MAX(mn, inner * [percent[k] doubleValue] / 100);
    else { cw[k] = [maxs[k] doubleValue]; isAuto[k] = YES; }
    total += cw[k];
  }
  if (total > inner) {
    // narrower: the auto columns toward their minimum, then all
    for (int pass = 0; pass < 2 && total > inner; pass++) {
      CGFloat slack = 0;
      for (int k = 0; k < n; k++) if (isAuto[k] || pass) slack += cw[k] - [mins[k] doubleValue];
      if (slack <= 0) continue;
      CGFloat cut = MIN(slack, total - inner);
      for (int k = 0; k < n; k++) {
        if (!(isAuto[k] || pass)) continue;
        CGFloat s = cw[k] - [mins[k] doubleValue];
        cw[k] -= cut * s / slack;
      }
      total = 0;
      for (int k = 0; k < n; k++) total += cw[k];
    }
    if (total > inner && total > 0) for (int k = 0; k < n; k++) cw[k] *= inner / total;
  } else if (total < inner && (t->width.unit || [self tableFills:t])) {
    CGFloat grow = inner - total, base = 0;
    int autos = 0;
    for (int k = 0; k < n; k++) if (isAuto[k]) { base += cw[k]; autos++; }
    if (autos == 0) { for (int k = 0; k < n; k++) base += cw[k]; }
    for (int k = 0; k < n; k++) {
      if (autos && !isAuto[k]) continue;
      cw[k] += base > 0 ? grow * cw[k] / base : grow / (autos ? autos : n);
    }
  }
  for (int k = 0; k < n; k++) cw[k] = floor(cw[k]);

  CGFloat cy = y + t->spacing;
  for (MLBox *row in t->children) {
    CGFloat cx = x + t->spacing, rowH = MAX(0, resolve(row->height, 0));
    int col = 0;
    for (MLBox *c in row->children) {
      CGFloat width = 0;
      for (int k = col; k < col + c->colspan && k < n; k++) width += cw[k];
      width += t->spacing * (MIN(c->colspan, n - col) - 1);
      if (c->bg == nil && row->bg) c->bg = row->bg;
      CGFloat h = [self layout:c x:cx y:cy width:width];
      rowH = MAX(rowH, MAX(h, resolve(c->height, 0)));
      cx += width + t->spacing;
      col += c->colspan;
    }
    for (MLBox *c in row->children) {
      CGFloat h = NSHeight(c->frame);
      CGFloat free = rowH - h;
      if (free > 0) {
        CGFloat dy = c->valign == 1 ? 0 : c->valign == 2 ? free : floor(free / 2);
        for (MLBox *k in c->children) shift(k, dy);
      }
      c->frame.size.height = rowH;
    }
    row->frame = NSMakeRect(x, cy, w, rowH);
    cy += rowH + t->spacing;
  }
  free(cw);
  free(isAuto);
  return cy - y;
}

// a table with no width that holds a % width cell grows to fill
- (BOOL) tableFills: (MLBox *)t
{
  for (MLBox *row in t->children)
    for (MLBox *c in row->children)
      if (c->width.unit == '%') return YES;
  return NO;
}

- (void) relayout
{
  CGFloat w = NSWidth([[self superview] bounds]);
  if (w <= 0) w = NSWidth([self frame]);
  [self clearMeasures:_root];
  CGFloat h = [self layout:_root x:0 y:0 width:w];
  _laidOutWidth = w;
  NSSize size = NSMakeSize(w, MAX(h, NSHeight([[self superview] bounds])));
  if (!NSEqualSizes(size, [self frame].size)) [super setFrameSize:size];
  [[self window] invalidateCursorRectsForView:self];
  [self setNeedsDisplay:YES];
}

- (void) clearMeasures: (MLBox *)b
{
  b->measured = NO;
  for (MLBox *c in b->children) [self clearMeasures:c];
}

- (void) setFrameSize: (NSSize)size
{
  [super setFrameSize:size];
  if (_root && fabs(size.width - _laidOutWidth) > 0.5) [self relayout];
}

// --- drawing -----------------------------------------------------------------

- (void) drawRect: (NSRect)dirty
{
  [[NSColor whiteColor] set];
  NSRectFill(dirty);
  if (_root) [self draw:_root in:dirty];
}

static NSBezierPath *rounded(NSRect f, const CGFloat *r)
{
  CGFloat m = MIN(NSWidth(f), NSHeight(f)) / 2;
  CGFloat tl = MIN(r[0], m), tr = MIN(r[1], m), br = MIN(r[2], m), bl = MIN(r[3], m);
  // flipped: top is the minimum y
  NSBezierPath *p = [NSBezierPath bezierPath];
  [p moveToPoint:NSMakePoint(NSMinX(f) + tl, NSMinY(f))];
  [p appendBezierPathWithArcFromPoint:NSMakePoint(NSMaxX(f), NSMinY(f)) toPoint:NSMakePoint(NSMaxX(f), NSMaxY(f)) radius:tr];
  [p appendBezierPathWithArcFromPoint:NSMakePoint(NSMaxX(f), NSMaxY(f)) toPoint:NSMakePoint(NSMinX(f), NSMaxY(f)) radius:br];
  [p appendBezierPathWithArcFromPoint:NSMakePoint(NSMinX(f), NSMaxY(f)) toPoint:NSMakePoint(NSMinX(f), NSMinY(f)) radius:bl];
  [p appendBezierPathWithArcFromPoint:NSMakePoint(NSMinX(f), NSMinY(f)) toPoint:NSMakePoint(NSMaxX(f), NSMinY(f)) radius:tl];
  [p closePath];
  return p;
}

- (void) draw: (MLBox *)b in: (NSRect)dirty
{
  NSRect f = b->frame;
  if (NSMaxY(f) < NSMinY(dirty) - 1 || NSMinY(f) > NSMaxY(dirty) + 1) {
    if (b->kind != BoxRow) return;
  }
  if (b->kind == BoxRule) {
    [b->bg set];
    NSRectFill(f);
    return;
  }
  if (b->bg && b->kind != BoxRow) {
    [b->bg set];
    if (b->radius > 0) [rounded(f, b->radii) fill];
    else NSRectFillUsingOperation(f, NSCompositeSourceOver);
  }
  if (b->border[0] + b->border[1] + b->border[2] + b->border[3] > 0 && b->borderColor &&
      [[b->borderColor colorUsingColorSpaceName:NSCalibratedRGBColorSpace] alphaComponent] > 0.01) {
    [b->borderColor set];
    if (b->radius > 0 && b->border[0] == b->border[2] && b->border[0] == b->border[1] && b->border[1] == b->border[3]) {
      NSBezierPath *p = rounded(NSInsetRect(f, b->border[0] / 2, b->border[0] / 2), b->radii);
      [p setLineWidth:b->border[0]];
      [p stroke];
    } else {
      NSRectFill(NSMakeRect(NSMinX(f), NSMinY(f), NSWidth(f), b->border[0]));
      NSRectFill(NSMakeRect(NSMinX(f), NSMaxY(f) - b->border[2], NSWidth(f), b->border[2]));
      NSRectFill(NSMakeRect(NSMinX(f), NSMinY(f), b->border[3], NSHeight(f)));
      NSRectFill(NSMakeRect(NSMaxX(f) - b->border[1], NSMinY(f), b->border[1], NSHeight(f)));
    }
  }
  if (b->kind == BoxText) {
    NSRange glyphs = [b->lm glyphRangeForTextContainer:b->tc];
    NSRange sel = [self selectionIn:b];
    if (sel.length) {
      NSUInteger count = 0;
      NSRectArray rects = [b->lm rectArrayForCharacterRange:sel withinSelectedCharacterRange:sel
                                            inTextContainer:b->tc rectCount:&count];
      [[NSColor selectedTextBackgroundColor] set];
      for (NSUInteger i = 0; i < count; i++) NSRectFill(NSOffsetRect(rects[i], NSMinX(f), NSMinY(f)));
    }
    [b->lm drawGlyphsForGlyphRange:glyphs atPoint:f.origin];
    return;
  }
  for (MLBox *c in b->children) [self draw:c in:dirty];
}

// --- the selection -------------------------------------------------------------

- (NSRange) selectionIn: (MLBox *)t
{
  if (_anchorBox < 0 || _focusBox < 0) return NSMakeRange(0, 0);
  NSInteger i = [_texts indexOfObjectIdenticalTo:t];
  NSInteger b0 = _anchorBox, c0 = _anchorChar, b1 = _focusBox, c1 = _focusChar;
  if (b1 < b0 || (b1 == b0 && c1 < c0)) { NSInteger x = b0; b0 = b1; b1 = x; x = c0; c0 = c1; c1 = x; }
  if (i < b0 || i > b1) return NSMakeRange(0, 0);
  NSUInteger len = [t->storage length];
  NSUInteger s = i == b0 ? MIN((NSUInteger)c0, len) : 0;
  NSUInteger e = i == b1 ? MIN((NSUInteger)c1, len) : len;
  return e > s ? NSMakeRange(s, e - s) : NSMakeRange(0, 0);
}

// the text box and character at p (the nearest)
- (BOOL) position: (NSPoint)p box: (NSInteger *)box index: (NSInteger *)index
{
  NSInteger best = -1;
  CGFloat bestD = 1e9;
  for (NSInteger i = 0; i < (NSInteger)[_texts count]; i++) {
    NSRect f = ((MLBox *)_texts[i])->frame;
    CGFloat dx = p.x < NSMinX(f) ? NSMinX(f) - p.x : p.x > NSMaxX(f) ? p.x - NSMaxX(f) : 0;
    CGFloat dy = p.y < NSMinY(f) ? NSMinY(f) - p.y : p.y > NSMaxY(f) ? p.y - NSMaxY(f) : 0;
    CGFloat d = dy * 4 + dx;
    if (d < bestD) { bestD = d; best = i; }
  }
  if (best < 0) return NO;
  MLBox *t = _texts[best];
  NSPoint q = NSMakePoint(p.x - NSMinX(t->frame), p.y - NSMinY(t->frame));
  CGFloat frac = 0;
  NSUInteger g = [t->lm glyphIndexForPoint:q inTextContainer:t->tc fractionOfDistanceThroughGlyph:&frac];
  NSUInteger c = [t->lm characterIndexForGlyphAtIndex:g];
  if (frac > 0.5) c++;
  if (q.y > NSHeight(t->frame)) c = [t->storage length];
  if (q.y < 0) c = 0;
  *box = best;
  *index = MIN(c, [t->storage length]);
  return YES;
}

- (NSString *) linkAt: (NSPoint)p
{
  for (MLBox *t in _texts) {
    if (!NSPointInRect(p, t->frame)) continue;
    NSPoint q = NSMakePoint(p.x - NSMinX(t->frame), p.y - NSMinY(t->frame));
    CGFloat frac = 0;
    NSUInteger g = [t->lm glyphIndexForPoint:q inTextContainer:t->tc fractionOfDistanceThroughGlyph:&frac];
    NSRect r = [t->lm boundingRectForGlyphRange:NSMakeRange(g, 1) inTextContainer:t->tc];
    if (!NSPointInRect(q, NSInsetRect(r, -1, -1))) return nil;
    NSUInteger c = [t->lm characterIndexForGlyphAtIndex:g];
    if (c >= [t->storage length]) return nil;
    id link = [t->storage attribute:NSLinkAttributeName atIndex:c effectiveRange:NULL];
    return [link isKindOfClass:[NSURL class]] ? [link absoluteString] : link;
  }
  return nil;
}

- (void) mouseDown: (NSEvent *)e
{
  [[self window] makeFirstResponder:self];
  NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
  _downPoint = p;
  _dragged = NO;
  NSInteger b, c;
  if ([self position:p box:&b index:&c]) {
    if ([e clickCount] == 2) {
      // a word
      MLBox *t = _texts[b];
      NSRange w = [t->storage doubleClickAtIndex:MIN((NSUInteger)c, [t->storage length] ? [t->storage length] - 1 : 0)];
      _anchorBox = _focusBox = b;
      _anchorChar = w.location;
      _focusChar = NSMaxRange(w);
      _dragged = YES;
    } else if ([e modifierFlags] & NSShiftKeyMask && _anchorBox >= 0) {
      _focusBox = b;
      _focusChar = c;
      _dragged = YES;
    } else {
      _anchorBox = _focusBox = b;
      _anchorChar = _focusChar = c;
    }
  }
  [self setNeedsDisplay:YES];
}

- (void) mouseDragged: (NSEvent *)e
{
  NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
  if (fabs(p.x - _downPoint.x) + fabs(p.y - _downPoint.y) > 3) _dragged = YES;
  NSInteger b, c;
  if (_anchorBox >= 0 && [self position:p box:&b index:&c]) {
    _focusBox = b;
    _focusChar = c;
    [self setNeedsDisplay:YES];
  }
  [self autoscroll:e];
}

- (void) mouseUp: (NSEvent *)e
{
  if (_dragged) return;
  NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
  NSString *link = [self linkAt:p];
  if (link) {
    _anchorBox = _focusBox = -1;
    [self setNeedsDisplay:YES];
    [_delegate htmlView:self clickedLink:link];
  }
}

- (void) resetCursorRects
{
  NSRect visible = [self visibleRect];
  for (MLBox *t in _texts) {
    if (!NSIntersectsRect(t->frame, visible)) continue;
    eachRun(t->storage, NSLinkAttributeName, ^(id v, NSRange r) {
      if (v == nil) return;
      NSUInteger count = 0;
      NSRectArray rects = [t->lm rectArrayForCharacterRange:r withinSelectedCharacterRange:NSMakeRange(NSNotFound, 0)
                                            inTextContainer:t->tc rectCount:&count];
      for (NSUInteger i = 0; i < count; i++)
        [self addCursorRect:NSIntersectionRect(NSOffsetRect(rects[i], NSMinX(t->frame), NSMinY(t->frame)), visible)
                     cursor:[NSCursor pointingHandCursor]];
    });
  }
}

- (NSString *) selectedText
{
  NSMutableString *s = [NSMutableString string];
  for (MLBox *t in _texts) {
    NSRange r = [self selectionIn:t];
    if (r.length == 0) continue;
    if ([s length]) [s appendString:@"\n"];
    [s appendString:[[t->storage string] substringWithRange:r]];
  }
  return [s stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"%C", (unichar)NSAttachmentCharacter]
                                      withString:@""];
}

- (void) copy: (id)sender
{
  NSString *s = [self selectedText];
  if ([s length] == 0) return;
  NSPasteboard *pb = [NSPasteboard generalPasteboard];
  [pb declareTypes:@[NSStringPboardType] owner:nil];
  [pb setString:s forType:NSStringPboardType];
}

- (void) selectAll: (id)sender
{
  if ([_texts count] == 0) return;
  _anchorBox = 0;
  _anchorChar = 0;
  _focusBox = [_texts count] - 1;
  _focusChar = [((MLBox *)[_texts lastObject])->storage length];
  [self setNeedsDisplay:YES];
}

- (BOOL) validateMenuItem: (NSMenuItem *)item
{
  if ([item action] == @selector(copy:)) return [[self selectedText] length] > 0;
  return YES;
}

// --- images on the network -----------------------------------------------------

- (void) loadRemoteImages
{
  if (_remoteLoaded) return;
  _remoteLoaded = YES;
  // at most 100 images, 4 at a time (a thread for each of thousands)
  static NSOperationQueue *queue;
  if (queue == nil) {
    queue = [NSOperationQueue new];
    [queue setMaxConcurrentOperationCount:4];
  }
  NSMutableOrderedSet *urls = [NSMutableOrderedSet orderedSet];
  for (MLImageCell *c in _cells) {
    if (c->remote && c->picture == nil) [urls addObject:c->src];
    if ([urls count] >= 100) break;
  }
  for (NSString *u in urls) {
    [queue addOperation:[[NSInvocationOperation alloc] initWithTarget:self selector:@selector(fetch:) object:u]];
  }
}

- (void) fetch: (NSString *)u
{
  @autoreleasepool {
    NSURL *url = [NSURL URLWithString:u];
    NSString *scheme = [[url scheme] lowercaseString];
    if (url == nil || !([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"])) return;
    // (not -dataWithContentsOfURL:: GNUstep's URL handles give the data of
    // the first URL of a host for the others)
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url
                                                       cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                   timeoutInterval:20];
    [req setHTTPShouldHandleCookies:NO];
    NSURLResponse *resp = nil;
    NSData *data = [NSURLConnection sendSynchronousRequest:req returningResponse:&resp error:NULL];
    if (data == nil || [data length] > 10 * 1024 * 1024) return;
    // (not where a redirection went if it is not on the network: file:...)
    NSString *got = [[[resp URL] scheme] lowercaseString];
    if (got != nil && !([got isEqualToString:@"http"] || [got isEqualToString:@"https"])) return;
    [self performSelectorOnMainThread:@selector(fetched:) withObject:@[u, data] waitUntilDone:NO];
  }
}

- (void) fetched: (NSArray *)result
{
  NSImage *image = safeImage(result[1]);
  if (image == nil) return;
  for (MLImageCell *c in _cells) if (c->remote && [c->src isEqualToString:result[0]]) c->picture = image;
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(relayoutForImages) object:nil];
  [self performSelector:@selector(relayoutForImages) withObject:nil afterDelay:0.15];
}

- (void) relayoutForImages
{
  _laidOutWidth = -1;
  [self relayout];
}

@end
