/*
  MLHTML.m
  Mail: an HTML message shown as text, with libxml2's HTML parser
  (HTML_PARSE_NONET: no network). Scripts, styles and images are not
  run or loaded; an image shows its alt text.
*/

#import "MLHTML.h"
#import "MLMessage.h"
#include <libxml/HTMLparser.h>
#include <libxml/tree.h>

@implementation MLLink
@end

// --- punycode (RFC 3492), for showing xn-- host names ---------------------

static NSString *punyDecode(NSString *label)
{
  const NSUInteger base = 36, tmin = 1, tmax = 26, skew = 38, damp = 700;
  NSUInteger n = 128, i = 0, bias = 72;
  NSMutableArray *out = [NSMutableArray array];
  NSString *input = [label substringFromIndex:4];   // after "xn--"
  NSRange dash = [input rangeOfString:@"-" options:NSBackwardsSearch];
  NSUInteger pos = 0;
  BOOL first = YES;

  if (dash.location != NSNotFound) {
    for (NSUInteger k = 0; k < dash.location; k++) {
      [out addObject:@([input characterAtIndex:k])];
    }
    pos = dash.location + 1;
  }
  while (pos < [input length]) {
    NSUInteger oldi = i, w = 1;
    for (NSUInteger k = base;; k += base) {
      if (pos >= [input length]) return nil;
      unichar c = [input characterAtIndex:pos++];
      NSUInteger digit;
      if (c >= '0' && c <= '9') digit = c - '0' + 26;
      else if (c >= 'a' && c <= 'z') digit = c - 'a';
      else if (c >= 'A' && c <= 'Z') digit = c - 'A';
      else return nil;
      i += digit * w;
      NSUInteger t = k <= bias ? tmin : (k >= bias + tmax ? tmax : k - bias);
      if (digit < t) break;
      w *= base - t;
      if (w > 0x10FFFF) return nil;
    }
    // adapt the bias
    NSUInteger delta = first ? (i - oldi) / damp : (i - oldi) / 2;
    first = NO;
    NSUInteger count = [out count] + 1;
    delta += delta / count;
    NSUInteger k = 0;
    while (delta > ((base - tmin) * tmax) / 2) {
      delta /= base - tmin;
      k += base;
    }
    bias = k + (base - tmin + 1) * delta / (delta + skew);
    n += i / count;
    i %= count;
    if (n > 0x10FFFF) return nil;
    [out insertObject:@(n) atIndex:i];
    i++;
  }
  NSMutableString *s = [NSMutableString string];
  for (NSNumber *c in out) {
    uint32_t v = [c unsignedIntValue];
    if (v > 0xFFFF) {
      v -= 0x10000;
      unichar pair[2] = { (unichar)(0xD800 + (v >> 10)), (unichar)(0xDC00 + (v & 0x3FF)) };
      [s appendString:[NSString stringWithCharacters:pair length:2]];
    } else {
      unichar u = (unichar)v;
      [s appendString:[NSString stringWithCharacters:&u length:1]];
    }
  }
  return s;
}


// --- the walk ------------------------------------------------------------------

@interface MLHTMLWriter : NSObject
{
@public
  NSMutableAttributedString *out;
  NSMutableArray *links;
  NSUInteger images;
  NSFont *font, *bold, *italic, *fixed, *big;
  int boldDepth, italicDepth, preDepth, listDepth, quoteDepth;
  NSString *linkHref;
  NSMutableString *linkText;
  BOOL pendingSpace;
}
@end

@implementation MLHTMLWriter

- (BOOL) atLineStart
{
  NSString *s = [out string];
  return [s length] == 0 || [s hasSuffix:@"\n"];
}

- (NSDictionary *) attributes
{
  NSFont *f = font;
  if (preDepth > 0) f = fixed;
  else if (boldDepth > 0) f = bold;
  else if (italicDepth > 0) f = italic;
  NSMutableDictionary *a = [NSMutableDictionary dictionaryWithObject:f forKey:NSFontAttributeName];
  if (linkHref != nil) {
    [a setObject:linkHref forKey:NSLinkAttributeName];
    [a setObject:[NSColor blueColor] forKey:NSForegroundColorAttributeName];
    [a setObject:@(NSUnderlineStyleSingle) forKey:NSUnderlineStyleAttributeName];
  }
  if (quoteDepth > 0) {
    [a setObject:[NSColor darkGrayColor] forKey:NSForegroundColorAttributeName];
  }
  return a;
}

- (void) append: (NSString *)s attributes: (NSDictionary *)a
{
  if ([s length] == 0) return;
  [out appendAttributedString:[[NSAttributedString alloc] initWithString:s attributes:a]];
}

- (void) text: (NSString *)s
{
  if (preDepth > 0) {
    [self append:s attributes:[self attributes]];
    if (linkText) [linkText appendString:s];
    return;
  }
  // collapse white space as a browser does
  NSMutableString *t = [NSMutableString string];
  NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
  for (NSUInteger i = 0; i < [s length]; i++) {
    unichar c = [s characterAtIndex:i];
    if ([ws characterIsMember:c] && c != 0xA0) {
      pendingSpace = YES;
    } else {
      if (pendingSpace && ([t length] > 0 || ![self atLineStart])) {
        [t appendString:@" "];
      }
      pendingSpace = NO;
      [t appendString:[NSString stringWithCharacters:&c length:1]];
    }
  }
  if ([t length] == 0) return;
  if ([self atLineStart]) [self indent];
  [self append:t attributes:[self attributes]];
  if (linkText) [linkText appendString:t];
}

- (void) indent
{
  if (quoteDepth > 0) {
    NSString *q = [@"" stringByPaddingToLength:quoteDepth withString:@">" startingAtIndex:0];
    [self append:[q stringByAppendingString:@" "] attributes:@{NSFontAttributeName: font,
        NSForegroundColorAttributeName: [NSColor grayColor]}];
  }
}

- (void) newline
{
  [self append:@"\n" attributes:@{NSFontAttributeName: font}];
  pendingSpace = NO;
}

- (void) block
{
  if (![self atLineStart]) [self newline];
  pendingSpace = NO;
}

- (void) paragraph
{
  [self block];
  NSString *s = [out string];
  if ([s length] > 0 && ![s hasSuffix:@"\n\n"]) [self newline];
}

- (void) gray: (NSString *)s
{
  [self append:s attributes:@{NSFontAttributeName: [NSFont systemFontOfSize:[font pointSize] - 1],
      NSForegroundColorAttributeName: [NSColor darkGrayColor]}];
}

static NSString *attr(xmlNode *n, const char *name)
{
  xmlChar *v = xmlGetProp(n, (const xmlChar *)name);
  if (v == NULL) return nil;
  NSString *s = [NSString stringWithUTF8String:(const char *)v];
  xmlFree(v);
  return s;
}

- (void) walk: (xmlNode *)node
{
  for (xmlNode *n = node; n != NULL; n = n->next) {
    if (n->type == XML_TEXT_NODE || n->type == XML_CDATA_SECTION_NODE) {
      if (n->content) [self text:[NSString stringWithUTF8String:(const char *)n->content]];
      continue;
    }
    if (n->type != XML_ELEMENT_NODE) continue;

    NSString *tag = [[NSString stringWithUTF8String:(const char *)n->name] lowercaseString];
    static NSSet *skip, *blocks, *headings;
    if (skip == nil) {
      skip = [NSSet setWithObjects:@"head", @"script", @"style", @"noscript", @"template",
                    @"title", @"meta", @"link", @"object", @"embed", @"iframe", @"svg", nil];
      blocks = [NSSet setWithObjects:@"div", @"section", @"article", @"header", @"footer",
                      @"nav", @"aside", @"main", @"form", @"table", @"tbody", @"thead",
                      @"tfoot", @"center", @"address", @"dl", @"dt", @"dd", @"figure",
                      @"figcaption", @"ul", @"ol", nil];
      headings = [NSSet setWithObjects:@"h1", @"h2", @"h3", @"h4", @"h5", @"h6", nil];
    }
    if ([skip containsObject:tag]) continue;
    // hidden (the preview text of mail lists, or text hidden from the reader)
    xmlChar *st = xmlGetProp(n, (const xmlChar *)"style");
    if (st) {
      NSString *style = [[[NSString stringWithUTF8String:(const char *)st] lowercaseString]
                          stringByReplacingOccurrencesOfString:@" " withString:@""];
      xmlFree(st);
      // (not mso-hide:all: Outlook's only)
      if ([style rangeOfString:@"display:none"].location != NSNotFound ||
          [style rangeOfString:@"visibility:hidden"].location != NSNotFound)
        continue;
    }
    xmlChar *hid = xmlGetProp(n, (const xmlChar *)"hidden");
    if (hid) {
      xmlFree(hid);
      continue;
    }

    if ([tag isEqualToString:@"br"]) {
      [self newline];
      continue;
    }
    if ([tag isEqualToString:@"hr"]) {
      [self block];
      [self gray:@"────────────────\n"];
      continue;
    }
    if ([tag isEqualToString:@"img"]) {
      NSString *src = attr(n, "src"), *alt = attr(n, "alt");
      NSString *w = attr(n, "width"), *h = attr(n, "height");
      if ([src hasPrefix:@"http:"] || [src hasPrefix:@"https:"] || [src hasPrefix:@"//"]) {
        images++;
      }
      BOOL pixel = ([w intValue] > 0 && [w intValue] <= 2) || ([h intValue] > 0 && [h intValue] <= 2);
      if (!pixel && [alt length] > 0) {
        [self gray:[NSString stringWithFormat:@"[%@]", alt]];
      }
      continue;
    }

    BOOL isBlock = [blocks containsObject:tag];
    BOOL isPara = [tag isEqualToString:@"p"] || [tag isEqualToString:@"blockquote"] ||
                  [tag isEqualToString:@"pre"] || [headings containsObject:tag];
    if (isPara) [self paragraph];
    else if (isBlock || [tag isEqualToString:@"tr"]) [self block];

    if ([tag isEqualToString:@"li"]) {
      [self block];
      NSString *pad = [@"" stringByPaddingToLength:(NSUInteger)MAX(0, listDepth - 1) * 2
                                         withString:@" " startingAtIndex:0];
      [self append:[pad stringByAppendingString:@"・"] attributes:@{NSFontAttributeName: font}];
    }
    if ([tag isEqualToString:@"td"] || [tag isEqualToString:@"th"]) {
      if (![self atLineStart]) [self append:@"   " attributes:@{NSFontAttributeName: font}];
    }

    BOOL b = [tag isEqualToString:@"b"] || [tag isEqualToString:@"strong"] ||
             [tag isEqualToString:@"th"] || [headings containsObject:tag];
    BOOL it = [tag isEqualToString:@"i"] || [tag isEqualToString:@"em"];
    BOOL pre = [tag isEqualToString:@"pre"] || [tag isEqualToString:@"code"] || [tag isEqualToString:@"tt"];
    BOOL list = [tag isEqualToString:@"ul"] || [tag isEqualToString:@"ol"];
    BOOL quote = [tag isEqualToString:@"blockquote"];
    BOOL link = NO;
    NSUInteger linkStart = [out length];

    if ([tag isEqualToString:@"a"] && linkHref == nil) {
      NSString *href = [attr(n, "href") stringByTrimmingCharactersInSet:
                                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
      if ([href length] > 0 && ![href hasPrefix:@"#"] &&
          ![[href lowercaseString] hasPrefix:@"javascript:"]) {
        link = YES;
        linkHref = href;
        linkText = [NSMutableString string];
      }
    }
    if (b) boldDepth++;
    if (it) italicDepth++;
    if (pre) preDepth++;
    if (list) listDepth++;
    if (quote) quoteDepth++;

    [self walk:n->children];

    if (b) boldDepth--;
    if (it) italicDepth--;
    if (pre) preDepth--;
    if (list) listDepth--;
    if (quote) quoteDepth--;

    if (link) {
      MLLink *l = [MLLink new];
      l.href = linkHref;
      l.text = [linkText stringByTrimmingCharactersInSet:
                           [NSCharacterSet whitespaceAndNewlineCharacterSet]];
      [links addObject:l];
      NSString *href = linkHref;
      linkHref = nil;
      linkText = nil;
      if ([out length] == linkStart) {
        // a link with no text (an image): show where it goes
        [self append:@"[link]" attributes:@{NSFontAttributeName: font, NSLinkAttributeName: href,
            NSForegroundColorAttributeName: [NSColor blueColor]}];
      }
      // where it really goes, after the text (unless the text is the URL)
      NSString *host = [MLHTML hostOfURL:href];
      if ([[href lowercaseString] hasPrefix:@"mailto:"]) {
        host = [href substringFromIndex:7];
      }
      if (host != nil && ![l.text isEqualToString:href] && ![l.text isEqualToString:host]) {
        [self gray:[NSString stringWithFormat:@" ‹%@›", host]];
      }
    }

    if (isPara || [headings containsObject:tag]) [self paragraph];
    else if (isBlock || [tag isEqualToString:@"li"]) [self block];
  }
}

@end


@implementation MLHTML

+ (NSString *) unicodeHost: (NSString *)host
{
  if ([host rangeOfString:@"xn--" options:NSCaseInsensitiveSearch].location == NSNotFound) {
    return host;
  }
  NSMutableArray *labels = [NSMutableArray array];
  for (NSString *label in [host componentsSeparatedByString:@"."]) {
    NSString *u = nil;
    if ([[label lowercaseString] hasPrefix:@"xn--"]) u = punyDecode([label lowercaseString]);
    [labels addObject:u ?: label];
  }
  return [labels componentsJoinedByString:@"."];
}

+ (NSString *) hostOfURL: (NSString *)url
{
  NSString *s = [url stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  // as a browser reads it (WHATWG URL): tabs and line ends taken out, and
  // for http(s) any number of / and \ after the colon ("https:/\\evil.example",
  // "https:///evil.example" and "https:evil.example" go to evil.example:
  // no host was found, and the link was not checked)
  s = [[s componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\t\r\n"]]
        componentsJoinedByString:@""];
  NSString *lower = [s lowercaseString];
  NSRange r = [s rangeOfString:@"://"];
  if ([lower hasPrefix:@"http:"] || [lower hasPrefix:@"https:"]) {
    NSUInteger i = [s rangeOfString:@":"].location + 1, n = [s length];
    while (i < n && ([s characterAtIndex:i] == '/' || [s characterAtIndex:i] == '\\')) i++;
    r = NSMakeRange(0, i);
  }

  if (r.location == NSNotFound) {
    if ([s hasPrefix:@"//"]) r = NSMakeRange(0, 2);
    else if ([[s lowercaseString] hasPrefix:@"www."]) r = NSMakeRange(0, 0);
    else return nil;
  }
  s = [s substringFromIndex:NSMaxRange(r)];
  NSRange end = [s rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#\\"]];
  if (end.location != NSNotFound) s = [s substringToIndex:end.location];
  NSRange at = [s rangeOfString:@"@" options:NSBackwardsSearch];   // user:pass@host
  if (at.location != NSNotFound) s = [s substringFromIndex:at.location + 1];
  if ([s hasPrefix:@"["]) {                                         // [IPv6]:port
    NSRange close = [s rangeOfString:@"]"];
    return close.location != NSNotFound ? [s substringToIndex:close.location + 1] : s;
  }
  NSRange colon = [s rangeOfString:@":"];
  if (colon.location != NSNotFound) s = [s substringToIndex:colon.location];
  s = [[s lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"."]];
  return [s length] > 0 ? [self unicodeHost:s] : nil;
}

/* Outlook's conditional comments: <!--[if mso]>...<![endif]--> is for
   Outlook only (taken away); <!--[if !mso]><!-->...<!--<![endif]--> is
   for the others (the markers taken away). libxml2 would leave some of the
   markers as text. */
+ (NSString *) withoutConditionalComments: (NSString *)html
{
  if ([html rangeOfString:@"[endif]" options:NSCaseInsensitiveSearch].location == NSNotFound &&
      [html rangeOfString:@"[if " options:NSCaseInsensitiveSearch].location == NSNotFound)
    return html;
  static NSArray *rules = nil;
  if (rules == nil) {
    NSArray *patterns = @[
      @"<!--\\[if [^\\]]*\\]><!-->",            // revealed: start
      @"<!--<!\\[endif\\]-->",                     // revealed: end
      @"<!--\\[if [^\\]]*\\]>.*?<!\\[endif\\]-->", // hidden: all
      @"<!\\[if [^\\]]*\\]>",                    // downlevel-revealed
      @"<!\\[endif\\]-?-?>",
    ];
    NSMutableArray *r = [NSMutableArray array];
    for (NSString *p in patterns)
      [r addObject:[NSRegularExpression regularExpressionWithPattern:p
                     options:NSRegularExpressionCaseInsensitive | NSRegularExpressionDotMatchesLineSeparators
                       error:NULL]];
    rules = r;
  }
  NSString *s = html;
  for (NSRegularExpression *re in rules)
    s = [re stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, [s length]) withTemplate:@""];
  return s;
}

+ (NSAttributedString *) textOfHTML: (NSString *)html
                               font: (NSFont *)font
                              links: (NSMutableArray *)links
                       remoteImages: (NSUInteger *)remoteImages
{
  NSData *data = [[self withoutConditionalComments:html] dataUsingEncoding:NSUTF8StringEncoding];
  htmlDocPtr doc = htmlReadMemory([data bytes], (int)[data length], NULL, "UTF-8",
                                  HTML_PARSE_RECOVER | HTML_PARSE_NOERROR | HTML_PARSE_NOWARNING |
                                  HTML_PARSE_NONET | HTML_PARSE_NOBLANKS);
  MLHTMLWriter *w = [MLHTMLWriter new];
  NSFontManager *fm = [NSFontManager sharedFontManager];

  w->out = [NSMutableAttributedString new];
  w->links = links ?: [NSMutableArray array];
  w->font = font;
  w->bold = [fm convertFont:font toHaveTrait:NSBoldFontMask] ?: font;
  w->italic = [fm convertFont:font toHaveTrait:NSItalicFontMask] ?: font;
  w->fixed = [NSFont userFixedPitchFontOfSize:[font pointSize]] ?: font;
  if (doc != NULL) {
    xmlNode *root = xmlDocGetRootElement(doc);
    if (root) [w walk:root];
    xmlFreeDoc(doc);
  }
  [MLMessage makeVisible:w->out];
  // no empty lines at the end
  while ([[w->out string] hasSuffix:@"\n\n"]) {
    [w->out deleteCharactersInRange:NSMakeRange([w->out length] - 1, 1)];
  }
  if (remoteImages) *remoteImages = w->images;
  return w->out;
}

static NSCharacterSet *coverageOf(NSFont *f)
{
  static NSMutableDictionary *cache;
  if (cache == nil) cache = [NSMutableDictionary dictionary];
  NSString *name = [f fontName];
  if (name == nil) return nil;
  id c = [cache objectForKey:name];
  if (c == nil) {
    c = [f coveredCharacterSet] ?: (id)[NSNull null];
    [cache setObject:c forKey:name];
  }
  return c == [NSNull null] ? nil : c;
}

+ (void) useFallbackFonts: (NSMutableAttributedString *)text
{
  static NSArray *fallbacks;
  if (fallbacks == nil) fallbacks = @[@"DejaVuSans", @"VL-PGothic-Regular", @"DejaVuSansMono"];
  NSString *s = [text string];
  NSUInteger n = [s length];
  [text beginEditing];
  for (NSUInteger i = 0; i < n; ) {
    unichar c = [s characterAtIndex:i];
    NSUInteger len = 1;
    UTF32Char cp = c;
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < n) {
      unichar lo = [s characterAtIndex:i + 1];
      if (lo >= 0xDC00 && lo <= 0xDFFF) {
        cp = 0x10000 + (((UTF32Char)c - 0xD800) << 10) + (lo - 0xDC00);
        len = 2;
      }
    }
    if (cp < 0x80 || cp == '\n') {
      i += len;
      continue;
    }
    NSFont *f = [text attribute:NSFontAttributeName atIndex:i effectiveRange:NULL] ?: [NSFont userFontOfSize:0];
    NSCharacterSet *has = coverageOf(f);
    if (has && ![has longCharacterIsMember:cp]) {
      for (NSString *name in fallbacks) {
        NSFont *g = [NSFont fontWithName:name size:[f pointSize]];
        NSCharacterSet *gc = g ? coverageOf(g) : nil;
        if (gc && [gc longCharacterIsMember:cp]) {
          [text addAttribute:NSFontAttributeName value:g range:NSMakeRange(i, len)];
          break;
        }
      }
    }
    i += len;
  }
  [text endEditing];
}

@end
