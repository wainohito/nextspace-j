/*
  WDOutline.m
  WriteMDOL: the outline mode.  See WDOutline.h.
*/

#import "WDOutline.h"
#import "WDStyler.h"
#import "WDText.h"

@implementation WDKeyView
- (void) keyDown: (NSEvent *)e
{
  NSString *s = [e charactersIgnoringModifiers];
  unichar c = [s length] ? [s characterAtIndex:0] : 0;
  if (([e modifierFlags] & NSCommandKeyMask) && c >= 32 && c != 127 && c < 0xF700) { NSBeep(); return; }
  [super keyDown:e];
}
/* The input method.  GNUstep takes the text being composed for a part of
   the text when it registers what an undo is to bring back, and forgets a
   selection that it replaced */
- (void) setMarkedText: (id)s selectedRange: (NSRange)r
{
  if (![self hasMarkedText] && [s length] && [self selectedRange].length) [self insertText:@""];
  [super setMarkedText:s selectedRange:r];
}
- (void) insertText: (id)s
{
  if ([self hasMarkedText]) [super setMarkedText:@"" selectedRange:NSMakeRange(0, 0)];
  [super insertText:s];
}
@end

#define Handle 18          /* the room for it, left of the text */

/* on every line: how deep it is, or that it is folded away */
static NSString *LookKey = @"WDOutlineLook";

@implementation WDOutline
{
  WDBlocks *blocks;
  NSMutableIndexSet *folded;       /* blocks */
  CGFloat unit;                    /* the width of a character */
  NSRect mark;                     /* where a dragged block would go */
  BOOL own;
}

- (id) initWithFrame: (NSRect)f
{
  if ((self = [super initWithFrame:f])) {
    folded = [NSMutableIndexSet indexSet];
    blocks = [[WDBlocks alloc] initWithText:@""];
  }
  return self;
}

/* ------------------------------------------------------------- the lines */

- (BOOL) hasChildren: (NSUInteger)i { return [((WDBlock *)blocks.all[i]).children count] > 0; }

/* the text after the line of block i, as far as its last child's line */
- (NSRange) under: (NSUInteger)i
{
  NSUInteger e = [blocks end:i];
  if (e == i + 1) return NSMakeRange(0, 0);
  WDBlock *last = blocks.all[e - 1];
  NSUInteger a = NSMaxRange([[self string] lineRangeForRange:NSMakeRange(((WDBlock *)blocks.all[i]).start, 0)]);
  return NSMakeRange(a, NSMaxRange([[self string] lineRangeForRange:NSMakeRange(last.start, 0)]) - a);
}

- (NSDictionary *) look: (int)width
{
  NSMutableParagraphStyle *p = [[NSParagraphStyle defaultParagraphStyle] mutableCopy];
  if (width < 0) {
    [p setMaximumLineHeight:0.01];
    return @{NSFontAttributeName: [NSFont userFixedPitchFontOfSize:1], NSForegroundColorAttributeName: [NSColor clearColor],
             NSParagraphStyleAttributeName: p, LookKey: @(-1)};
  }
  [p setTabStops:@[]];
  [p setDefaultTabInterval:4 * unit];
  [p setHeadIndent:width * unit];
  [p setParagraphSpacing:3];
  return @{NSFontAttributeName: [WDText textFont], NSForegroundColorAttributeName: [NSColor blackColor],
           NSParagraphStyleAttributeName: p, LookKey: @(width)};
}

/* gives every line its look; only those that have another are touched */
- (void) dress
{
  NSTextStorage *ts = [self textStorage];
  NSUInteger n = [ts length], hidden = 0, c = [blocks.all count];
  NSMutableDictionary *looks = [NSMutableDictionary dictionary];
  NSDictionary *(^look)(int) = ^(int w) {
    NSDictionary *a = looks[@(w)];
    if (!a) looks[@(w)] = a = [self look:w];
    return a;
  };
  own = YES;
  [ts beginEditing];
  void (^set)(NSUInteger, NSUInteger, int) = ^(NSUInteger a, NSUInteger b, int w) {
    NSRange r;
    if (a >= b) return;
    NSNumber *v = [ts attribute:LookKey atIndex:a longestEffectiveRange:&r inRange:NSMakeRange(a, b - a)];
    if (!v || [v intValue] != w || NSMaxRange(r) < b) [ts setAttributes:look(w) range:NSMakeRange(a, b - a)];
  };
  if (c) set(0, ((WDBlock *)blocks.all[0]).start, 0);
  else set(0, n, 0);
  for (NSUInteger i = 0; i < c; i++) {
    WDBlock *b = blocks.all[i];
    NSUInteger e = i + 1 < c ? ((WDBlock *)blocks.all[i + 1]).start : n;
    if (b.start < hidden) {
      set(b.start, MIN(e, hidden), -1);
      set(MIN(e, hidden), e, 0);
      continue;
    }
    if ([folded containsIndex:i]) hidden = MAX(hidden, NSMaxRange([self under:i]));
    NSUInteger line = MIN(e, b.start + [b.indent length] + [b.title length] + 1);
    set(b.start, line, b.width);
    set(line, e, 0);                 /* the empty lines */
  }
  [ts endEditing];
  own = NO;
  [self setTypingAttributes:look([self depthOfLine])];
  [self setNeedsDisplay:YES];
}

- (void) setFont: (NSFont *)f
{
  [super setFont:f];
  unit = [@"0000000000" sizeWithAttributes:@{NSFontAttributeName: f}].width / 10;
  NSTextStorage *ts = [self textStorage];
  if (![ts length]) return;
  [ts removeAttribute:LookKey range:NSMakeRange(0, [ts length])];
  [self dress];
}

- (void) textChanged
{
  if (own) return;
  NSArray *old = blocks.all;
  blocks = [[WDBlocks alloc] initWithText:[self string]];
  if ([folded count]) {
    /* the same ones stay folded: those before and after what was changed,
       and in it those with the same title */
    NSArray *new = blocks.all;
    NSUInteger n = [new count], m = [old count], a = 0, b = 0;
    BOOL (^same)(NSUInteger, NSUInteger) = ^(NSUInteger i, NSUInteger k) {
      return [((WDBlock *)old[i]).title isEqualToString:((WDBlock *)new[k]).title];
    };
    while (a < n && a < m && same(a, a)) a++;
    while (b < n - a && b < m - a && same(m - 1 - b, n - 1 - b)) b++;
    NSMutableIndexSet *f = [NSMutableIndexSet indexSet];
    for (NSUInteger i = [folded firstIndex]; i != NSNotFound; i = [folded indexGreaterThanIndex:i]) {
      NSUInteger k = i;
      if (i >= m) break;
      if (i >= m - b) k = i + n - m;
      else if (i >= a) {
        for (k = a; k < n - b && !same(i, k); k++) ;
        if (k == n - b) k = n == m ? i : NSNotFound;
      }
      if (k != NSNotFound && [self hasChildren:k]) [f addIndex:k];
    }
    folded = f;
  }
  [self dress];
}
- (void) setString: (NSString *)s
{
  [super setString:s];
  [self textChanged];
}

/* the block whose line character c is in; NSNotFound: an empty line */
- (NSUInteger) blockAt: (NSUInteger)c
{
  NSUInteger i = [blocks indexAt:c];
  if (i == NSNotFound) return i;
  NSRange r = [[self string] lineRangeForRange:NSMakeRange(((WDBlock *)blocks.all[i]).start, 0)];
  NSUInteger n = [[self string] length];
  if (c >= r.location && (c < NSMaxRange(r) || (c == n && NSMaxRange(r) == n && ![[self string] hasSuffix:@"\n"]))) return i;
  return NSNotFound;
}
static int widthOf(NSString *s)
{
  WDBlock *b = [WDBlock new];
  b.indent = s;
  return b.width;
}
/* the line with the insertion point, without its end */
- (NSRange) line
{
  NSUInteger a, e;
  [[self string] getLineStart:&a end:NULL contentsEnd:&e forRange:NSMakeRange([self selectedRange].location, 0)];
  return NSMakeRange(a, e - a);
}
- (int) depthOfLine
{
  NSUInteger i = [self blockAt:[self selectedRange].location];
  return i == NSNotFound ? widthOf([[self string] substringWithRange:[self line]]) : ((WDBlock *)blocks.all[i]).width;
}

/* the blocks with a part in the selection, and all that belongs to them.
   From a child on into what comes after its parent: with the parent, so
   that nobody gets another one's children */
- (NSRange) selection
{
  NSRange s = [self selectedRange];
  NSArray *all = blocks.all;
  NSUInteger i = [self blockAt:s.location], k;
  if (!s.length && i == NSNotFound) return NSMakeRange(NSNotFound, 0);
  if (s.length) {
    k = [blocks indexAt:NSMaxRange(s) - 1];
    if (i == NSNotFound) { i = [blocks indexAt:s.location]; if (i != NSNotFound && ((WDBlock *)all[i]).start < s.location) i++; }
    if (i == NSNotFound || k == NSNotFound || i > k) return NSMakeRange(NSNotFound, 0);
  } else k = i;
  WDBlock *a = all[i];
  for (NSUInteger x = i; x <= k; x++)
    while (a.parent && ((WDBlock *)all[x]).width < a.width) a = a.parent;
  NSUInteger e = [blocks end:k];
  for (NSUInteger x = a.index; x < e; x++) e = MAX(e, [blocks end:x]);
  return NSMakeRange(a.index, e - a.index);
}

/* The insertion point does not go into what is folded away: past it, or
   back to the line it belongs to */
- (void) setSelectedRange: (NSRange)r affinity: (NSSelectionAffinity)f stillSelecting: (BOOL)still
{
  if (!r.length && [folded count] && !own) {
    NSUInteger from = [self selectedRange].location;
    for (NSUInteger i = [folded firstIndex]; i != NSNotFound; i = [folded indexGreaterThanIndex:i]) {
      if (i >= [blocks.all count]) break;
      NSRange u = [self under:i];
      if (r.location < u.location || r.location >= NSMaxRange(u)) continue;
      r.location = from < u.location && NSMaxRange(u) < [[self string] length] ? NSMaxRange(u) : u.location - 1;
      break;
    }
  }
  [super setSelectedRange:r affinity:f stillSelecting:still];
  if (![self hasMarkedText]) [self setNeedsDisplay:YES];
}

/* ------------------------------------------------------------- the edits */

/* (nobody is told of the text being composed) */
- (void) setMarkedText: (id)s selectedRange: (NSRange)r
{
  [super setMarkedText:s selectedRange:r];
  [self textChanged];
}

- (BOOL) put: (NSString *)s in: (NSRange)r name: (NSString *)name
{
  [self breakUndoCoalescing];      /* (typing after it is another step) */
  if (![self shouldChangeTextInRange:r replacementString:s]) return NO;
  [self replaceCharactersInRange:r withString:s];
  [self didChangeText];
  [self breakUndoCoalescing];
  if (name) [[self undoManager] setActionName:_(name)];
  return YES;
}
/* the text of the blocks into the view: only what is different */
- (void) write: (NSString *)name
{
  NSString *new = [blocks text], *old = [[self string] copy];
  NSUInteger n = [new length], m = [old length], a = 0, b = 0;
  while (a < n && a < m && [new characterAtIndex:a] == [old characterAtIndex:a]) a++;
  while (b < n - a && b < m - a && [new characterAtIndex:n - 1 - b] == [old characterAtIndex:m - 1 - b]) b++;
  /* not between the halves of a character */
  if (a && ([new characterAtIndex:a - 1] & 0xFC00) == 0xD800) a--;
  if (b && ([new characterAtIndex:n - b] & 0xFC00) == 0xDC00) b--;
  if (a == n && a == m) return;
  [self put:[new substringWithRange:NSMakeRange(a, n - a - b)] in:NSMakeRange(a, m - a - b) name:name];
}

/* An edit of the blocks r; afterwards they begin at the block it gives.
   The insertion point stays at its character, a selection becomes that of
   the blocks */
- (void) edit: (NSRange)r name: (NSString *)name with: (BOOL (^)(NSUInteger *at))edit
{
  if ([self hasMarkedText]) return;
  if (r.location == NSNotFound || !r.length) { NSBeep(); return; }
  NSRange s = [self selectedRange];
  WDBlock *b = blocks.all[[blocks indexAt:s.location] == NSNotFound ? r.location : MAX(r.location, [blocks indexAt:s.location])];
  NSUInteger in = b.index - r.location, first = b.start + [b.indent length], at = r.location;
  NSUInteger into = s.location > first ? s.location - first : 0;
  /* which of them are folded, wherever they go */
  NSMutableArray *f = [NSMutableArray array];
  for (NSUInteger i = [folded firstIndex]; i != NSNotFound; i = [folded indexGreaterThanIndex:i]) [f addObject:blocks.all[i]];
  NSArray *was = [blocks.all copy];
  if (!edit(&at)) { NSBeep(); return; }
  NSUInteger k = at;
  NSMutableIndexSet *g = [NSMutableIndexSet indexSet];
  for (WDBlock *o in f) {
    NSUInteger i = [was indexOfObjectIdenticalTo:o];
    if (NSLocationInRange(i, r)) i = i - r.location + k;
    else {
      if (i >= NSMaxRange(r)) i -= r.length;
      if (i >= k) i += r.length;
    }
    [g addIndex:i];
  }
  [folded removeAllIndexes];
  [self write:name];
  for (NSUInteger i = [g firstIndex]; i != NSNotFound; i = [g indexGreaterThanIndex:i])
    if (i < [blocks.all count] && [self hasChildren:i]) [folded addIndex:i];
  /* not folded away under a new parent */
  for (WDBlock *p = ((WDBlock *)blocks.all[k]).parent; p; p = p.parent) [folded removeIndex:p.index];
  [self dress];
  if (s.length) [self selectBlocks:NSMakeRange(k, r.length)];
  else {
    b = blocks.all[k + in];
    [self setSelectedRange:NSMakeRange(b.start + [b.indent length] + MIN(into, [b.title length]), 0)];
  }
  [self scrollRangeToVisible:NSMakeRange([self selectedRange].location, 0)];
}
- (void) selectBlocks: (NSRange)r
{
  NSUInteger a = ((WDBlock *)blocks.all[r.location]).start;
  NSRange l = [[self string] lineRangeForRange:NSMakeRange(((WDBlock *)blocks.all[NSMaxRange(r) - 1]).start, 0)];
  [self setSelectedRange:NSMakeRange(a, NSMaxRange(l) - a)];
}

- (void) moveBy: (int)d
{
  NSRange r = [self selection];
  [self edit:r name:@"Move" with:^(NSUInteger *at) { return [self->blocks move:r by:d at:at]; }];
}
- (void) shiftBy: (int)d
{
  NSRange r = [self selection];
  if (r.location == NSNotFound && ![self selectedRange].length) { [self shiftEmpty:d]; return; }
  [self edit:r name:d > 0 ? @"Demote" : @"Promote" with:^(NSUInteger *at) { return [self->blocks shift:r by:d]; }];
}
/* a line nothing is typed in yet */
- (void) shiftEmpty: (int)d
{
  NSRange l = [self line];
  NSUInteger i = l.location ? [blocks indexAt:l.location - 1] : NSNotFound;
  int w = widthOf([[self string] substringWithRange:l]);
  WDBlock *b = i == NSNotFound ? nil : blocks.all[i];
  NSString *to = nil;
  if (d > 0) {
    while (b && b.width > w) b = b.parent;
    if (b) to = [b.children count] ? ((WDBlock *)b.children[0]).indent : [b.indent stringByAppendingString:[blocks step]];
  } else if (w) {
    while (b && b.width >= w) b = b.parent;
    to = b ? b.indent : @"";
  }
  if (!to) { NSBeep(); return; }
  [self put:to in:l name:d > 0 ? @"Demote" : @"Promote"];
}

- (void) insertTab: (id)s { if (![self hasMarkedText]) [self shiftBy:1]; }
- (void) insertBacktab: (id)s { if (![self hasMarkedText]) [self shiftBy:-1]; }

/* A new line is beside this one; after the title of one with others under
   it, it is the first of those, or, if they are folded away, after them.
   On a line with nothing in it, it goes a step back first */
- (void) insertNewline: (id)sender
{
  if ([self hasMarkedText]) { [super insertNewline:sender]; return; }
  NSRange s = [self selectedRange], l = [self line];
  NSUInteger i = [self blockAt:s.location];
  if (i == NSNotFound) {
    if (!s.length && l.length) [self shiftEmpty:-1];
    else [super insertNewline:sender];
    return;
  }
  WDBlock *b = blocks.all[i];
  NSString *indent = b.indent;
  if (s.location < b.start + [indent length]) { [super insertNewline:sender]; return; }
  if (!s.length && s.location == NSMaxRange(l) && [b.children count]) {
    if ([folded containsIndex:i]) {
      NSUInteger e = NSMaxRange([self under:i]);
      BOOL last = ![[[self string] substringWithRange:NSMakeRange(0, e)] hasSuffix:@"\n"];
      if ([self put:last ? [@"\n" stringByAppendingString:indent] : [indent stringByAppendingString:@"\n"] in:NSMakeRange(e, 0) name:@"New Line"])
        [self setSelectedRange:NSMakeRange(e + last + [indent length], 0)];
      return;
    }
    indent = ((WDBlock *)b.children[0]).indent;
  }
  [self insertText:[@"\n" stringByAppendingString:indent]];
}
/* at the beginning of the title: a step back */
- (void) deleteBackward: (id)sender
{
  NSRange s = [self selectedRange];
  NSUInteger i = [self blockAt:s.location];
  if (!s.length && ![self hasMarkedText]) {
    if (i == NSNotFound) {
      NSRange l = [self line];
      if (l.length && s.location == NSMaxRange(l)) { [self shiftEmpty:-1]; return; }
    } else {
      WDBlock *b = blocks.all[i];
      if (b.parent && s.location == b.start + [b.indent length]) { [self shiftBy:-1]; return; }
    }
  }
  [super deleteBackward:sender];
}
- (void) keyDown: (NSEvent *)e
{
  NSString *s = [e charactersIgnoringModifiers];
  unichar c = [s length] ? [s characterAtIndex:0] : 0;
  if (([e modifierFlags] & (NSAlternateKeyMask | NSCommandKeyMask)) && (c == NSUpArrowFunctionKey || c == NSDownArrowFunctionKey))
    [self moveBy:c == NSUpArrowFunctionKey ? -1 : 1];
  else [super keyDown:e];
}

- (void) newBlock
{
  [[self window] makeFirstResponder:self];
  [self setSelectedRange:NSMakeRange(NSMaxRange([self line]), 0)];
  [self insertNewline:nil];
}

/* -------------------------------------------------------------- folding */

- (void) folded: (NSIndexSet *)f
{
  folded = [f mutableCopy];
  [self dress];
  [self setSelectedRange:[self selectedRange]];
  [self sizeToFit];
}
- (void) fold: (NSUInteger)i
{
  NSMutableIndexSet *f = [folded mutableCopy];
  if (![self hasChildren:i]) return;
  if ([f containsIndex:i]) [f removeIndex:i]; else [f addIndex:i];
  [self folded:f];
}
- (void) expandAll { [self folded:[NSIndexSet indexSet]]; }
- (void) collapseAll
{
  NSMutableIndexSet *f = [NSMutableIndexSet indexSet];
  for (WDBlock *b in blocks.all) if ([b.children count]) [f addIndex:b.index];
  [self folded:f];
}

/* ---------------------------------------------------------- the handles */

/* what is shown of the title, all its lines */
- (NSRect) rectOf: (NSUInteger)i
{
  WDBlock *b = blocks.all[i];
  NSLayoutManager *lm = [self layoutManager];
  NSRange g = [lm glyphRangeForCharacterRange:NSMakeRange(b.start, [b.indent length] + [b.title length]) actualCharacterRange:NULL];
  NSRect r = [lm lineFragmentRectForGlyphAtIndex:g.location effectiveRange:NULL];
  r = NSUnionRect(r, [lm lineFragmentRectForGlyphAtIndex:NSMaxRange(g) - 1 effectiveRange:NULL]);
  NSPoint o = [self textContainerOrigin];
  return NSOffsetRect(r, o.x, o.y);
}
- (CGFloat) left: (int)width
{
  return [self textContainerOrigin].x + [[self textContainer] lineFragmentPadding] + width * unit;
}
- (BOOL) hidden: (NSUInteger)i
{
  for (WDBlock *p = ((WDBlock *)blocks.all[i]).parent; p; p = p.parent) if ([folded containsIndex:p.index]) return YES;
  return NO;
}
static NSRect handleAt(CGFloat left, NSRect line, CGFloat height)
{
  return NSMakeRect(left - Handle + 2, NSMinY(line) + rint((MIN(height, NSHeight(line)) - 12) / 2), 12, 12);
}
- (NSRect) handleOf: (NSUInteger)i
{
  if ([self hidden:i]) return NSZeroRect;
  WDBlock *b = blocks.all[i];
  NSRect r = [[self layoutManager] lineFragmentRectForGlyphAtIndex:
    [[self layoutManager] glyphRangeForCharacterRange:NSMakeRange(b.start, 1) actualCharacterRange:NULL].location effectiveRange:NULL];
  return handleAt([self left:b.width], NSOffsetRect(r, 0, [self textContainerOrigin].y), 1e4);
}
static void drawHandle(NSRect h, BOOL children, BOOL closed)
{
  NSBezierPath *p = [NSBezierPath bezierPath];
  CGFloat x = NSMidX(h), y = NSMidY(h);
  if (!children) p = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x - 2.5, y - 2.5, 5, 5)];
  else if (closed) {
    [p moveToPoint:NSMakePoint(x - 3, y - 5)]; [p lineToPoint:NSMakePoint(x + 5, y)]; [p lineToPoint:NSMakePoint(x - 3, y + 5)];
  } else {
    [p moveToPoint:NSMakePoint(x - 5, y - 3)]; [p lineToPoint:NSMakePoint(x + 5, y - 3)]; [p lineToPoint:NSMakePoint(x, y + 5)];
  }
  [p closePath];
  [p fill];
}
- (void) drawRect: (NSRect)rect
{
  [super drawRect:rect];
  NSLayoutManager *lm = [self layoutManager];
  NSPoint o = [self textContainerOrigin];
  NSUInteger n = [blocks.all count];
  [[NSColor darkGrayColor] set];
  if (n && [[self string] length]) {
    NSRange g = [lm glyphRangeForBoundingRect:NSOffsetRect(rect, -o.x, -o.y) inTextContainer:[self textContainer]];
    NSRange c = [lm characterRangeForGlyphRange:g actualGlyphRange:NULL];
    NSUInteger i = [blocks indexAt:c.location];
    while (i < n && ((WDBlock *)blocks.all[i]).start <= NSMaxRange(c)) {
      NSRect h = [self handleOf:i];
      if (!NSIsEmptyRect(h)) drawHandle(h, [self hasChildren:i], [folded containsIndex:i]);
      i = [folded containsIndex:i] ? [blocks end:i] : i + 1;
    }
  }
  /* the line that is about to be typed in */
  if (![self selectedRange].length && [self blockAt:[self selectedRange].location] == NSNotFound && ![self hasMarkedText]) {
    NSRange l = [self line];
    NSRect r = [[self string] length] == l.location ? [lm extraLineFragmentRect]
      : [lm lineFragmentRectForGlyphAtIndex:[lm glyphRangeForCharacterRange:NSMakeRange(l.location, 1) actualCharacterRange:NULL].location
                             effectiveRange:NULL];
    [[NSColor lightGrayColor] set];
    if (NSHeight(r) > 1) drawHandle(handleAt([self left:[self depthOfLine]], NSOffsetRect(r, 0, o.y), 1e4), NO, NO);
  }
  if (!NSIsEmptyRect(mark)) {
    [[NSColor blackColor] set];
    NSRectFill(mark);
    NSRectFill(NSMakeRect(NSMinX(mark), NSMinY(mark) - 2, 2, 6));
  }
}

/* ------------------------------------------------------------ the mouse */

/* the shown block at height y; its place: the one after is the next */
- (NSUInteger) blockNear: (CGFloat)y
{
  NSUInteger last = NSNotFound, n = [blocks.all count];
  if (!n) return last;
  NSPoint o = [self textContainerOrigin];
  NSUInteger g = [[self layoutManager] glyphIndexForPoint:NSMakePoint(1, y - o.y) inTextContainer:[self textContainer]];
  NSUInteger i = [blocks indexAt:[[self layoutManager] characterIndexForGlyphAtIndex:g]];
  while ([self hidden:i]) i = ((WDBlock *)blocks.all[i]).parent.index;
  return i;
}

/* where the blocks r go if let go at p */
- (BOOL) drop: (NSRange)r at: (NSPoint)p before: (NSUInteger *)k under: (WDBlock **)parent
{
  NSUInteger i = [self blockNear:p.y], n = [blocks.all count], next, before;
  if (i == NSNotFound) return NO;
  if (NSLocationInRange(i, r)) { next = NSMaxRange(r); before = r.location; }
  else {
    NSRect b = [self rectOf:i];
    if (p.y < NSMidY(b)) next = before = i;
    else next = before = [folded containsIndex:i] ? [blocks end:i] : i + 1;
    if (next > r.location && next <= NSMaxRange(r)) { next = NSMaxRange(r); before = r.location; }
    else if (next == r.location) next = NSMaxRange(r);
  }
  /* between the shown blocks up and down: as deep as the mouse is, from
     beside the one below to under the one above */
  WDBlock *down = next < n ? blocks.all[next] : nil, *up = nil;
  if (before) {
    up = blocks.all[before - 1];
    while ([self hidden:up.index]) up = up.parent;
  }
  WDBlock *best = nil;
  CGFloat d = 1e9;
  for (WDBlock *c = up; ; c = c.parent) {
    CGFloat x = c ? [self left:[blocks indentUnder:c except:r]] : [self left:0];
    CGFloat e = fabs(p.x + Handle / 2 - x);
    if (!(c == up && c && [folded containsIndex:c.index]) && e < d) { d = e; best = c; }
    if (!c || c == down.parent) break;
  }
  *k = next;
  *parent = best;
  /* the line that shows it */
  CGFloat y = before ? NSMaxY([self rectOf:up.index]) - 2 : NSMinY([self rectOf:0]) - 2;
  CGFloat x = best ? [self left:[blocks indentUnder:best except:r]] : [self left:0];
  mark = NSMakeRect(x - Handle + 2, y, NSWidth([self bounds]) - x, 2);
  return YES;
}

- (void) drag: (NSRange)r from: (NSEvent *)e
{
  NSPoint from = [e locationInWindow];
  BOOL moved = NO, ok = NO;
  NSUInteger k = 0;
  WDBlock *parent = nil;
  [NSEvent startPeriodicEventsAfterDelay:0.1 withPeriod:0.05];
  NSPoint w = from;
  for (;;) {
    e = [[self window] nextEventMatchingMask:NSLeftMouseUpMask | NSLeftMouseDraggedMask | NSPeriodicMask | NSKeyDownMask];
    if ([e type] == NSKeyDown) {
      if ([[e characters] isEqualToString:@"\033"]) { moved = NO; break; }
      continue;
    }
    if ([e type] != NSPeriodic) w = [e locationInWindow];
    if (hypot(w.x - from.x, w.y - from.y) > 4) moved = YES;
    if ([e type] == NSLeftMouseUp) break;
    if (!moved) continue;
    NSPoint p = [self convertPoint:w fromView:nil];
    NSRect v = [self visibleRect];
    if ([e type] == NSPeriodic && (p.y < NSMinY(v) || p.y > NSMaxY(v))) {
      CGFloat y = MAX(0, MIN(NSMaxY([self bounds]) - NSHeight(v), NSMinY(v) + (p.y < NSMinY(v) ? p.y - NSMinY(v) : p.y - NSMaxY(v))));
      [self scrollPoint:NSMakePoint(NSMinX(v), y)];
    } else if ([e type] == NSPeriodic) continue;
    NSRect old = mark;
    ok = [self drop:r at:p before:&k under:&parent];
    if (!NSEqualRects(old, mark)) [self setNeedsDisplay:YES];
  }
  [NSEvent stopPeriodicEvents];
  mark = NSZeroRect;
  [self setNeedsDisplay:YES];
  if (!moved || !ok) return;
  WDBlock *b = blocks.all[r.location];
  if ((k == r.location || k == NSMaxRange(r)) && b.parent == parent) return;       /* where it was */
  [self edit:r name:@"Move" with:^(NSUInteger *at) { return [self->blocks move:r before:k under:parent at:at]; }];
}

/* left of a title: its handle.  A click on the triangle folds, else it
   selects the block; a drag moves it, or all that are selected */
- (void) mouseDown: (NSEvent *)e
{
  NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
  NSUInteger i = [self blockNear:p.y];
  if (i == NSNotFound || [self hasMarkedText]) { [super mouseDown:e]; return; }
  WDBlock *b = blocks.all[i];
  NSRect r = [self rectOf:i];
  if (p.y < NSMinY(r) || p.y >= NSMaxY(r) || p.x >= [self left:b.width] - 2) { [super mouseDown:e]; return; }
  [[self window] makeFirstResponder:self];
  if ([self hasChildren:i] && NSPointInRect(p, NSInsetRect([self handleOf:i], -2, -3))
      && !([e modifierFlags] & NSShiftKeyMask)) {
    /* folds if it is let go there, moves if it is dragged */
    NSEvent *n = [[self window] nextEventMatchingMask:NSLeftMouseUpMask | NSLeftMouseDraggedMask];
    while ([n type] == NSLeftMouseDragged && hypot([n locationInWindow].x - [e locationInWindow].x, [n locationInWindow].y - [e locationInWindow].y) <= 4)
      n = [[self window] nextEventMatchingMask:NSLeftMouseUpMask | NSLeftMouseDraggedMask];
    if ([n type] == NSLeftMouseUp) { [self fold:i]; return; }
  }
  NSRange s = [self selection], one = NSMakeRange(i, [blocks end:i] - i);
  if ([e modifierFlags] & NSShiftKeyMask) {
    if (s.location != NSNotFound) one = NSUnionRange(s, one);
    [self selectBlocks:one];
    one = [self selection];
  } else if ([self selectedRange].length && s.location != NSNotFound && NSLocationInRange(i, s)) one = s;
  [self selectBlocks:one];
  [self drag:one from:e];
}
@end
