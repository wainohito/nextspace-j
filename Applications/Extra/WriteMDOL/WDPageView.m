/*
  WDPageView.m
  WriteMDOL: the pages.  See WDPageView.h.
*/

#import "WDPageView.h"
#import <GNUstepGUI/GSHorizontalTypesetter.h>

/* ----------------------------------------------------------- typesetting */

@interface GSHorizontalTypesetter (WDLine)
- (int) layoutLineNewParagraph: (BOOL)newParagraph;
@end

/*
  GNUstep's typesetter does not know the space before and after paragraphs:
  this one adds it.  A heading also does not stay alone at the end of a
  page.
*/
@interface WDTypesetter : GSHorizontalTypesetter
@end

@implementation WDTypesetter
- (int) layoutLineNewParagraph: (BOOL)newParagraph
{
  if (newParagraph && curGlyph > 0 && curPoint.y > 0) {
    NSUInteger n = [curTextStorage length];
    NSUInteger i = [curLayoutManager characterRangeForGlyphRange:NSMakeRange(curGlyph - 1, 1) actualGlyphRange:NULL].location;
    if (i < n) {
      NSParagraphStyle *p = [curTextStorage attribute:NSParagraphStyleAttributeName atIndex:i effectiveRange:NULL];
      CGFloat space = [p paragraphSpacing];
      if (i + 1 < n) {
        p = [curTextStorage attribute:NSParagraphStyleAttributeName atIndex:i + 1 effectiveRange:NULL];
        space += [p paragraphSpacingBefore];
        if (WDHeadingLevel([curTextStorage attribute:WDParaKey atIndex:i + 1 effectiveRange:NULL])) {
          CGFloat h = [[curTextStorage attribute:NSFontAttributeName atIndex:i + 1 effectiveRange:NULL] defaultLineHeightForFont];
          CGFloat left = [curTextContainer containerSize].height - curPoint.y - space;
          if (left < h + 3 * [[WDStyler bodyFont] defaultLineHeightForFont]) return 1;
        }
      }
      curPoint.y += space;
    }
  }
  return [super layoutLineNewParagraph:newParagraph];
}
@end

@implementation WDLayoutManager

- (id) init
{
  if ((self = [super init])) [self setTypesetter:(id)[WDTypesetter new]];
  return self;
}

- (int) numberAt: (NSUInteger)i
{
  NSTextStorage *ts = [self textStorage];
  NSString *s = [ts string];
  NSDictionary *p = [ts attribute:WDParaKey atIndex:i effectiveRange:NULL];
  int l = WDParaLevel(p), n = 0, first = p[@"n"] ? [p[@"n"] intValue] : 1;
  NSRange r = [s paragraphRangeForRange:NSMakeRange(i, 0)];
  while (r.location > 0) {
    r = [s paragraphRangeForRange:NSMakeRange(r.location - 1, 0)];
    NSDictionary *q = [ts attribute:WDParaKey atIndex:r.location effectiveRange:NULL];
    int m = WDParaLevel(q);
    BOOL quote = [WDParaStyle(q) isEqualToString:@"quote"];
    if (m < l || quote) break;
    if (m == l && WDIsList(q)) {
      if (![WDParaStyle(q) isEqualToString:@"ol"]) break;
      n++;
      first = q[@"n"] ? [q[@"n"] intValue] : 1;
    }
  }
  return first + n;
}

static void drawMarker(NSDictionary *p, int number, NSRect lf, CGFloat baseline, NSPoint o)
{
  NSString *s = WDParaStyle(p);
  NSFont *f = [WDStyler bodyFont];
  CGFloat x = o.x + NSMinX(lf), y = o.y + NSMinY(lf) + baseline, z = [f pointSize];
  [[NSColor blackColor] set];
  if ([s isEqualToString:@"ol"]) {
    NSDictionary *a = @{NSFontAttributeName: f};
    NSString *t = [NSString stringWithFormat:@"%d.", number];
    [t drawAtPoint:NSMakePoint(x - 4 - [t sizeWithAttributes:a].width, y - [f ascender]) withAttributes:a];
  } else if ([s isEqualToString:@"ul"]) {
    CGFloat d = rint(z * 0.36);
    NSRect r = NSMakeRect(x - 12, y - z * 0.36 - d / 2, d, d);
    if (WDParaLevel(p) % 3 == 1) [[NSBezierPath bezierPathWithOvalInRect:r] fill];
    else if (WDParaLevel(p) % 3 == 2) [[NSBezierPath bezierPathWithOvalInRect:r] stroke];
    else NSRectFill(r);
  } else {
    NSRect r = NSMakeRect(rint(x - 17), rint(y - z * 0.82), rint(z * 0.85), rint(z * 0.85));
    NSFrameRect(r);
    if (p[@"c"]) {
      NSBezierPath *b = [NSBezierPath bezierPath];
      [b setLineWidth:1.6];
      [b moveToPoint:NSMakePoint(NSMinX(r) + 2, NSMidY(r))];
      [b lineToPoint:NSMakePoint(NSMinX(r) + NSWidth(r) * 0.42, NSMaxY(r) - 2.5)];
      [b lineToPoint:NSMakePoint(NSMaxX(r) - 1.5, NSMinY(r) + 1.5)];
      [b stroke];
    }
  }
}

- (void) drawBackgroundForGlyphRange: (NSRange)g atPoint: (NSPoint)o
{
  NSTextStorage *ts = [self textStorage];
  NSUInteger x = g.location, end = NSMaxRange(g);
  /* under the selection and the text */
  while (x < end) {
    NSRange lg;
    NSRect lf = [self lineFragmentRectForGlyphAtIndex:x effectiveRange:&lg];
    if (!lg.length) break;
    NSUInteger c = [self characterIndexForGlyphAtIndex:lg.location];
    NSDictionary *p = [ts attribute:WDParaKey atIndex:c effectiveRange:NULL];
    NSString *s = WDParaStyle(p);
    NSTextContainer *tc = [self textContainerForGlyphAtIndex:lg.location effectiveRange:NULL];
    CGFloat right = [tc containerSize].width;
    BOOL start = c == 0 || [[ts string] characterAtIndex:c - 1] == '\n';
    if ([s isEqualToString:@"code"] || [s isEqualToString:@"raw"]) {
      BOOL raw = [s isEqualToString:@"raw"];
      CGFloat l = MAX(NSMinX(lf), [tc lineFragmentPadding]) - 6;
      [[NSColor colorWithCalibratedWhite:raw ? 0.96 : 0.92 alpha:1] set];
      NSRectFill(NSMakeRect(o.x + l, o.y + NSMinY(lf), right - l - 4, NSHeight(lf)));
      if (raw) {
        [[NSColor grayColor] set];
        NSRectFill(NSMakeRect(o.x + l, o.y + NSMinY(lf), 2, NSHeight(lf)));
      }
    } else if ([s isEqualToString:@"quote"]) {
      [[NSColor lightGrayColor] set];
      for (int k = 0; k < MAX(1, WDParaLevel(p)); k++)
        NSRectFill(NSMakeRect(o.x + 9 + k * 22, o.y + NSMinY(lf), 3, NSHeight(lf)));
    } else if ([s isEqualToString:@"rule"]) {
      [[NSColor grayColor] set];
      NSRectFill(NSMakeRect(o.x + 5, o.y + rint(NSMidY(lf)), right - 10, 1));
    } else if (WDIsList(p) && start)
      drawMarker(p, [s isEqualToString:@"ol"] ? [self numberAt:c] : 0, lf, [self locationForGlyphAtIndex:lg.location].y, o);
    x = NSMaxRange(lg);
  }
  [super drawBackgroundForGlyphRange:g atPoint:o];
}

- (void) drawGlyphsForGlyphRange: (NSRange)g atPoint: (NSPoint)o
{
  [super drawGlyphsForGlyphRange:g atPoint:o];
  /* GNUstep does not draw strikethrough */
  NSTextStorage *ts = [self textStorage];
  NSRange cr = [self characterRangeForGlyphRange:g actualGlyphRange:NULL];
  for (NSUInteger x = cr.location; x < NSMaxRange(cr); ) {
    NSRange r;
    id v = [ts attribute:WDStrikeKey atIndex:x effectiveRange:&r];
    r = NSIntersectionRange(r, cr);
    if (v) {
      NSRange gr = [self glyphRangeForCharacterRange:r actualCharacterRange:NULL];
      for (NSUInteger y = gr.location; y < NSMaxRange(gr); ) {
        NSRange lg;
        NSRect lf = [self lineFragmentRectForGlyphAtIndex:y effectiveRange:&lg];
        lg = NSIntersectionRange(lg, gr);
        if (!lg.length) break;
        NSRect b = [self boundingRectForGlyphRange:lg inTextContainer:[self textContainerForGlyphAtIndex:y effectiveRange:NULL]];
        CGFloat z = [[ts attribute:NSFontAttributeName atIndex:r.location effectiveRange:NULL] pointSize];
        [[NSColor blackColor] set];
        NSRectFill(NSMakeRect(o.x + NSMinX(b), rint(o.y + NSMinY(lf) + [self locationForGlyphAtIndex:y].y - z * 0.33), NSWidth(b), 1));
        y = NSMaxRange(lg);
      }
    }
    x = NSMaxRange(r);
  }
}

@end

/* ----------------------------------------------------------------- pages */

static const CGFloat PAD = 5, GAP = 8;

@implementation WDPageView
{
  NSPrintInfo *info;
  Class viewClass;
  BOOL editable;
  __weak id textDelegate;
  NSMutableArray *containers;   /* a page each; on paper they have no text views */
  NSString *title;
}

- (id) initWithStorage: (NSTextStorage *)s printInfo: (NSPrintInfo *)pi textViewClass: (Class)c editable: (BOOL)e delegate: (id)d
{
  if (!(self = [super initWithFrame:NSMakeRect(0, 0, 600, 800)])) return nil;
  info = [pi copy];
  viewClass = c;
  editable = e;
  textDelegate = d;
  _zoom = 1;
  containers = [NSMutableArray array];
  _storage = s;
  _layout = [WDLayoutManager new];
  [_layout setDelegate:self];
  [_layout setBackgroundLayoutEnabled:YES];
  [s addLayoutManager:_layout];
  [self addPage];
  [self place];
  return self;
}

- (void) dealloc
{
  [_layout setDelegate:nil];
  [_storage removeLayoutManager:_layout];
}

- (BOOL) isFlipped { return YES; }
- (BOOL) isOpaque { return YES; }
- (NSUInteger) numberOfPages { return [containers count]; }
- (NSTextView *) firstTextView { return [containers[0] textView]; }

- (NSSize) textSize
{
  NSSize p = [info paperSize];
  return NSMakeSize(MAX(100, p.width - [info leftMargin] - [info rightMargin]) + 2 * PAD,
                    MAX(100, p.height - [info topMargin] - [info bottomMargin]));
}
- (CGFloat) left
{
  return editable ? MAX(GAP, floor(([self bounds].size.width - [info paperSize].width) / 2)) : 0;
}
- (NSRect) pageRect: (NSUInteger)i
{
  NSSize p = [info paperSize];
  CGFloat gap = editable ? GAP : 0;
  return NSMakeRect([self left], gap + i * (p.height + gap), p.width, p.height);
}
- (NSRect) textRect: (NSUInteger)i
{
  NSRect r = [self pageRect:i];
  NSSize t = [self textSize];
  return NSMakeRect(NSMinX(r) + [info leftMargin] - PAD, NSMinY(r) + [info topMargin], t.width, t.height);
}

/* the lines of the first page */
- (NSRect) textArea { return NSInsetRect([self textRect:0], PAD, 0); }

- (void) addPage
{
  NSTextContainer *tc = [[NSTextContainer alloc] initWithContainerSize:[self textSize]];
  [tc setLineFragmentPadding:PAD];
  if (!editable) {
    /* drawn by -drawRect: (GNUstep clips the views in a printed view wrong) */
    [containers addObject:tc];
    [_layout addTextContainer:tc];
    return;
  }
  NSTextView *v = [[viewClass alloc] initWithFrame:[self textRect:[containers count]] textContainer:tc];
  [v setHorizontallyResizable:NO];
  [v setVerticallyResizable:NO];
  [v setDrawsBackground:NO];
  [v setRichText:YES];
  /* fonts, rulers and pictures by hand: only in the layout mode */
  BOOL free = [viewClass respondsToSelector:@selector(isFree)];
  [v setImportsGraphics:free];
  [v setUsesRuler:free];
  [v setAllowsUndo:YES];
  [v setUsesFontPanel:free];
  [v setUsesFindPanel:YES];
  if (![containers count]) [v setDelegate:textDelegate];
  [containers addObject:tc];
  [self addSubview:v];
  [_layout addTextContainer:tc];
}

- (void) place
{
  NSSize p = [info paperSize];
  NSUInteger n = [containers count];
  CGFloat gap = editable ? GAP : 0;
  NSSize s = NSMakeSize(p.width + 2 * gap, n * (p.height + gap) + gap);
  if (editable && [self superview]) {
    NSSize c = [[self superview] frame].size;
    s.width = MAX(s.width, floor(c.width / _zoom));
    s.height = MAX(s.height, floor(c.height / _zoom));
  }
  NSSize f = NSMakeSize(ceil(s.width * _zoom), ceil(s.height * _zoom));
  if (!NSEqualSizes([self frame].size, f) || !NSEqualSizes([self bounds].size, s)) {
    [self setFrameSize:f];
    [self setBoundsSize:s];
    [self setNeedsDisplay:YES];
  }
  for (NSUInteger i = 0; i < [containers count]; i++) {    /* (laying out may take some away) */
    NSRect r = [self textRect:i];
    NSTextView *v = [containers[i] textView];
    if (v && !NSEqualRects([v frame], r)) [v setFrame:r];
  }
}

- (void) setZoom: (CGFloat)z
{
  _zoom = z;
  [self place];
  [self setNeedsDisplay:YES];
}
- (void) setNumbersPages: (BOOL)f { _numbersPages = f; [self setNeedsDisplay:YES]; }

- (void) setPrintInfo: (NSPrintInfo *)pi
{
  info = [pi copy];
  for (NSTextContainer *c in [containers copy]) [c setContainerSize:[self textSize]];
  [self place];
  [self setNeedsDisplay:YES];
}

- (void) layoutManager: (NSLayoutManager *)lm didCompleteLayoutForTextContainer: (NSTextContainer *)tc atEnd: (BOOL)done
{
  NSArray *all = [lm textContainers];
  if (!done || !tc) {
    if (!tc || tc == [all lastObject]) {
      if ([containers count] > 5000) return;
      [self addPage];
      [self place];
    }
    return;
  }
  NSUInteger used = [all indexOfObjectIdenticalTo:tc] + 1;
  BOOL less = [containers count] > used;
  while ([containers count] > used && [containers count] > 1) {
    NSTextView *v = [[containers lastObject] textView];
    if (v && [[self window] firstResponder] == v) [[self window] makeFirstResponder:[containers[used - 1] textView]];
    [containers removeLastObject];
    [v removeFromSuperview];
    [lm removeTextContainerAtIndex:[containers count]];
  }
  if (less) {
    [self place];
    [self setNeedsDisplay:YES];
  }
}

- (void) layoutAll
{
  /* each page may add one more */
  for (NSUInteger i = 0; i < [containers count]; i++)
    [_layout glyphRangeForTextContainer:containers[i]];
}

- (NSUInteger) pageOfCharacter: (NSUInteger)i
{
  if (![_storage length]) return 0;
  NSRange g = [_layout glyphRangeForCharacterRange:NSMakeRange(MIN(i, [_storage length] - 1), 1) actualCharacterRange:NULL];
  NSTextContainer *tc = [_layout textContainerForGlyphAtIndex:g.location effectiveRange:NULL];
  NSUInteger p = [[_layout textContainers] indexOfObjectIdenticalTo:tc];
  return p == NSNotFound ? 0 : p;
}

- (void) drawRect: (NSRect)r
{
  if (editable) {
    [[NSColor grayColor] set];
    NSRectFill(r);
  }
  for (NSUInteger i = 0; i < [containers count]; i++) {
    NSRect p = [self pageRect:i];
    if (!NSIntersectsRect(p, r)) continue;
    if (editable) {
      [[NSColor whiteColor] set];
      NSRectFill(NSIntersectionRect(p, r));
      [[NSColor blackColor] set];
      NSFrameRect(NSInsetRect(p, -1, -1));
    }
    if (!editable) {
      NSRange g = [_layout glyphRangeForTextContainer:containers[i]];
      [_layout drawBackgroundForGlyphRange:g atPoint:[self textRect:i].origin];
      [_layout drawGlyphsForGlyphRange:g atPoint:[self textRect:i].origin];
    }
    if (_numbersPages) {
      NSDictionary *a = @{NSFontAttributeName: [NSFont userFontOfSize:9], NSForegroundColorAttributeName: [NSColor blackColor]};
      NSString *t = [NSString stringWithFormat:@"%lu", (unsigned long)i + 1];
      NSSize s = [t sizeWithAttributes:a];
      CGFloat m = [info bottomMargin];
      [t drawAtPoint:NSMakePoint(NSMidX(p) - s.width / 2, NSMaxY(p) - MAX(s.height + 2, m / 2 + s.height / 2)) withAttributes:a];
    }
  }
}

/* -------------------------------------------------------------- printing */

- (BOOL) knowsPageRange: (NSRange *)r
{
  *r = NSMakeRange(1, [containers count]);
  return YES;
}
- (NSRect) rectForPage: (NSInteger)p { return [self pageRect:p - 1]; }
- (NSString *) printJobTitle { return title ? title : [super printJobTitle]; }

+ (NSPrintOperation *) operationFor: (NSAttributedString *)s printInfo: (NSPrintInfo *)pi
                       numbersPages: (BOOL)n title: (NSString *)t pdf: (NSString *)path
{
  NSTextStorage *ts = [[NSTextStorage alloc] initWithAttributedString:s];
  WDPageView *v = [[WDPageView alloc] initWithStorage:ts printInfo:pi textViewClass:[NSTextView class] editable:NO delegate:nil];
  v->title = t;
  v.numbersPages = n;
  [v layoutAll];
  [v place];
  /* the pages have the margins in them */
  NSPrintInfo *p = [pi copy];
  NSSize paper = [pi paperSize];
  [p setTopMargin:0];
  [p setBottomMargin:0];
  [p setLeftMargin:0];
  [p setRightMargin:0];
  [p setHorizontallyCentered:NO];
  [p setVerticallyCentered:NO];
  if (path) {
    /* the page as wide as it is, not turned: -setPaperSize: would make it landscape */
    [p setPaperSize:paper];
    [[p dictionary] setObject:@(NSPortraitOrientation) forKey:NSPrintOrientation];
    [p setJobDisposition:NSPrintSaveJob];
    [[p dictionary] setObject:path forKey:NSPrintSavePath];
  }
  NSPrintOperation *op = [NSPrintOperation printOperationWithView:v printInfo:p];
  if (path) {
    [op setShowsPrintPanel:NO];
    [op setShowsProgressPanel:NO];
  }
  return op;
}

@end
