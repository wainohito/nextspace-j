/*
  FCWorksheetView.m
*/

#import "FCWorksheetView.h"
#import "FCDocument.h"

#define TILE_H 18.0
#define PAD 6.0
#define SCROLLER 18.0

/* a header column (rows) or row (columns) */
@interface FCHead : NSObject
{
@public
  MXCategory *cat;
  NSUInteger  index;   /* of the category in its area */
  NSUInteger  level;   /* 0..levels-1; the last: items */
  NSUInteger  levels;
  CGFloat     size;    /* width (rows' header columns) */
}
@end
@implementation FCHead
@end

/* the groups above an item, from the top, then the item */
static NSArray *pathOf(MXItem *item)
{
  NSMutableArray *p = [NSMutableArray array];
  MXItem *i = item;
  while (i && [i parent]) {
    [p insertObject:i atIndex:0];
    i = [i parent];
  }
  return p;
}

static NSUInteger levelsOf(NSArray *items)
{
  NSUInteger m = 1;
  for (MXItem *i in items)
    m = MAX(m, [pathOf(i) count]);
  return m;
}

/* what a header shows for an item at a level: a group, the item, or nothing */
static MXItem *labelAt(MXItem *item, NSUInteger level, NSUInteger levels)
{
  NSArray *p = pathOf(item);
  if (level == levels - 1)
    return item;
  if (level < [p count] - 1)
    return [p objectAtIndex:level];
  return nil;
}

static NSArray *product(NSArray *cats, FCDocument *doc)
{
  NSMutableArray *out = [NSMutableArray arrayWithObject:[NSArray array]];
  for (MXCategory *c in cats) {
    NSMutableArray *next = [NSMutableArray array];
    NSArray *items = [doc visibleItemsOf:c];
    for (NSArray *prefix in out)
      for (MXItem *i in items)
        [next addObject:[prefix arrayByAddingObject:i]];
    out = next;
  }
  return out;
}

@implementation FCWorksheetView

- (id) initWithFrame: (NSRect)frame document: (FCDocument *)d
{
  self = [super initWithFrame:frame];
  doc = d;
  font = [NSFont userFontOfSize:12];
  boldFont = [NSFont boldSystemFontOfSize:12];
  tileFont = [NSFont boldSystemFontOfSize:11];
  rowHeight = ceil([font defaultLineHeightForFont]) + 6;
  pageHeight = TILE_H + 10;
  tileRowHeight = TILE_H + 6;
  selItems = [NSMutableArray array];
  selRow = selCol = anchorRow = anchorCol = 0;
  vScroller = [[NSScroller alloc] initWithFrame:NSMakeRect(0, 0, SCROLLER, 100)];
  [vScroller setTarget:self];
  [vScroller setAction:@selector(scrolled:)];
  [vScroller setEnabled:YES];
  [self addSubview:vScroller];
  hScroller = [[NSScroller alloc] initWithFrame:NSMakeRect(0, 0, 100, SCROLLER)];
  [hScroller setTarget:self];
  [hScroller setAction:@selector(scrolled:)];
  [hScroller setEnabled:YES];
  [self addSubview:hScroller];
  [self setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  return self;
}

- (BOOL) isFlipped { return YES; }
- (BOOL) acceptsFirstResponder { return YES; }
- (BOOL) acceptsFirstMouse: (NSEvent *)e { return YES; }

/* ----------------------------------------------------------------- layout */

- (CGFloat) textWidth: (NSString *)s font: (NSFont *)f
{
  return [s sizeWithAttributes:[NSDictionary dictionaryWithObject:f forKey:NSFontAttributeName]].width;
}

- (CGFloat) tileWidth: (MXCategory *)c
{
  return [self textWidth:[c name] font:tileFont] + 2 * PAD + 4;
}

- (void) rebuild
{
  MXWorksheet *sheet = [doc sheet];
  rows = product([doc rowCategories], doc);
  cols = product([doc columnCategories], doc);
  /* header columns of the rows: each category, each of its levels */
  rowHeads = [NSMutableArray array];
  NSUInteger k = 0;
  for (MXCategory *c in [doc rowCategories]) {
    NSArray *items = [doc visibleItemsOf:c];
    NSUInteger lv = levelsOf(items), l;
    for (l = 0; l < lv; l++) {
      FCHead *h = [[FCHead alloc] init];
      h->cat = c, h->index = k, h->level = l, h->levels = lv;
      CGFloat w = (l == 0) ? [self tileWidth:c] : 30;
      for (MXItem *i in items) {
        MXItem *lab = labelAt(i, l, lv);
        if (lab)
          w = MAX(w, [self textWidth:[self labelOf:lab] font:[lab isGroup] || [lab isSummary] ? boldFont : font] + 2 * PAD);
      }
      h->size = MIN(ceil(w), 240);
      [rowHeads addObject:h];
    }
    k++;
  }
  headWidth = 0;
  for (FCHead *h in rowHeads)
    headWidth += h->size;
  /* the column tiles are in the corner: as wide as the widest */
  CGFloat tiles = 0;
  for (MXCategory *c in [doc columnCategories])
    tiles = MAX(tiles, [self tileWidth:c] + 8);
  headWidth = MAX(headWidth, MAX(tiles, 90));
  colHeads = [NSMutableArray array];
  k = 0;
  for (MXCategory *c in [doc columnCategories]) {
    NSUInteger lv = levelsOf([doc visibleItemsOf:c]), l;
    for (l = 0; l < lv; l++) {
      FCHead *h = [[FCHead alloc] init];
      h->cat = c, h->index = k, h->level = l, h->levels = lv;
      [colHeads addObject:h];
    }
    k++;
  }
  headHeight = MAX(1, [colHeads count]) * rowHeight;
  /* column widths: the names and the values */
  colWidths = [NSMutableArray array];
  NSHashTable *visible = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
  for (MXCategory *vc in [doc columnCategories])
    for (MXItem *i in [doc visibleItemsOf:vc])
      [visible addObject:i];
  NSUInteger c;
  for (c = 0; c < [cols count]; c++) {
    CGFloat w = 70;
    for (MXItem *i in [cols objectAtIndex:c]) {
      w = MAX(w, [self textWidth:[i name] font:[i isSummary] ? boldFont : font] + 2 * PAD);
      /* a group over this one column only (collapsed): its name fits */
      for (MXItem *g in pathOf(i)) {
        if (g == i || ![g isGroup])
          continue;
        NSUInteger shown = 0;
        for (MXItem *l in [g leaves])
          if ([visible containsObject:l])
            shown++;
        if (shown == 1)
          w = MAX(w, [self textWidth:[g name] font:boldFont] + 2 * PAD + ([doc isCollapsed:g] ? 14 : 0));
      }
    }
    NSUInteger r, n = MIN([rows count], 200);
    for (r = 0; r < n; r++) {
      MXCell *cell = [self cellAtRow:r column:c];
      id v = [sheet valueOfCell:cell];
      if (v)
        w = MAX(w, [self textWidth:[FCFormat string:v format:[doc formatOfCell:cell]] font:font] + 2 * PAD);
    }
    [colWidths addObject:[NSNumber numberWithDouble:MIN(ceil(w), 260)]];
  }
  if (selRow >= (NSInteger)[rows count]) selRow = anchorRow = [rows count] - 1;
  if (selCol >= (NSInteger)[cols count]) selCol = anchorCol = [cols count] - 1;
  if (firstRow >= [rows count]) firstRow = 0;
  if (firstCol >= [cols count]) firstCol = 0;
  [self tile];
  [self setNeedsDisplay:YES];
}

- (CGFloat) dataTop { return pageHeight + headHeight + tileRowHeight; }

- (NSSize) fullSize
{
  CGFloat w = headWidth + SCROLLER + 2;
  for (NSNumber *n in colWidths)
    w += [n doubleValue];
  return NSMakeSize(w, [self dataTop] + [rows count] * rowHeight + SCROLLER + 2);
}

- (void) setPrinting: (BOOL)flag
{
  [vScroller setHidden:flag];
  [hScroller setHidden:flag];
}

- (NSUInteger) visibleRows
{
  CGFloat h = [self bounds].size.height - [self dataTop] - SCROLLER;
  return MAX(1, (NSUInteger)(h / rowHeight));
}

- (NSUInteger) visibleCols
{
  CGFloat x = headWidth, w = [self bounds].size.width - SCROLLER;
  NSUInteger c = firstCol, n = 0;
  while (c < [cols count] && x < w) {
    x += [[colWidths objectAtIndex:c] doubleValue];
    c++, n++;
  }
  return MAX(1, n);
}

- (void) tile
{
  NSRect b = [self bounds];
  [vScroller setFrame:NSMakeRect(b.size.width - SCROLLER, [self dataTop], SCROLLER,
                                 MAX(10, b.size.height - [self dataTop] - SCROLLER))];
  [hScroller setFrame:NSMakeRect(headWidth, b.size.height - SCROLLER,
                                 MAX(10, b.size.width - headWidth - SCROLLER), SCROLLER)];
  NSUInteger vr = [self visibleRows], vc = [self visibleCols];
  CGFloat nr = [rows count], nc = [cols count];
  [vScroller setFloatValue:nr > vr ? firstRow / (nr - vr) : 0
            knobProportion:nr > 0 ? MIN(1.0, vr / nr) : 1.0];
  [hScroller setFloatValue:nc > vc ? firstCol / (nc - vc) : 0
            knobProportion:nc > 0 ? MIN(1.0, vc / nc) : 1.0];
  [vScroller setEnabled:nr > vr];
  [hScroller setEnabled:nc > vc];
}

- (void) setFrameSize: (NSSize)s
{
  [super setFrameSize:s];
  [self tile];
}

- (void) scrolled: (NSScroller *)s
{
  BOOL v = (s == vScroller);
  NSUInteger n = v ? [rows count] : [cols count];
  NSUInteger vis = v ? [self visibleRows] : [self visibleCols];
  NSUInteger first = v ? firstRow : firstCol;
  NSUInteger max = n > vis ? n - vis : 0;
  switch ([s hitPart]) {
  case NSScrollerDecrementLine: first = first > 0 ? first - 1 : 0; break;
  case NSScrollerIncrementLine: first = MIN(first + 1, max); break;
  case NSScrollerDecrementPage: first = first > vis ? first - vis : 0; break;
  case NSScrollerIncrementPage: first = MIN(first + vis, max); break;
  default: first = (NSUInteger)round([s floatValue] * max); break;
  }
  if (v) firstRow = first; else firstCol = first;
  [self tile];
  [self setNeedsDisplay:YES];
}

- (void) scrollWheel: (NSEvent *)e
{
  CGFloat d = [e deltaY];
  NSUInteger max = [rows count] > [self visibleRows] ? [rows count] - [self visibleRows] : 0;
  if (d > 0)
    firstRow = firstRow > 3 ? firstRow - 3 : 0;
  else if (d < 0)
    firstRow = MIN(firstRow + 3, max);
  [self tile];
  [self setNeedsDisplay:YES];
}

/* make the selected cell visible */
- (void) reveal
{
  if (selRow < 0)
    return;
  if ((NSUInteger)selRow < firstRow)
    firstRow = selRow;
  while ((NSUInteger)selRow >= firstRow + [self visibleRows])
    firstRow++;
  if ((NSUInteger)selCol < firstCol)
    firstCol = selCol;
  while ((NSUInteger)selCol >= firstCol + [self visibleCols] && firstCol < (NSUInteger)selCol)
    firstCol++;
  [self tile];
}

/* ------------------------------------------------------------------ cells */

- (MXCell *) cellAtRow: (NSUInteger)r column: (NSUInteger)c
{
  NSMutableArray *cell = [NSMutableArray array];
  NSArray *ri = r < [rows count] ? [rows objectAtIndex:r] : nil;
  NSArray *ci = c < [cols count] ? [cols objectAtIndex:c] : nil;
  for (MXCategory *cat in [[doc sheet] categories]) {
    NSUInteger k;
    if ((k = [[doc rowCategories] indexOfObjectIdenticalTo:cat]) != NSNotFound && ri)
      [cell addObject:[ri objectAtIndex:k]];
    else if ((k = [[doc columnCategories] indexOfObjectIdenticalTo:cat]) != NSNotFound && ci)
      [cell addObject:[ci objectAtIndex:k]];
    else
      [cell addObject:[doc pageItemOf:cat]];
  }
  return cell;
}

- (NSRect) rectOfRow: (NSUInteger)r column: (NSUInteger)c
{
  CGFloat x = headWidth;
  NSUInteger k;
  for (k = firstCol; k < c && k < [colWidths count]; k++)
    x += [[colWidths objectAtIndex:k] doubleValue];
  return NSMakeRect(x, [self dataTop] + ((CGFloat)r - firstRow) * rowHeight,
                    c < [colWidths count] ? [[colWidths objectAtIndex:c] doubleValue] : 70, rowHeight);
}

/* ---------------------------------------------------------------- drawing */

static void bevel(NSRect r, BOOL raised)
{
  [[NSColor colorWithCalibratedWhite:raised ? 1.0 : 0.33 alpha:1] set];
  NSRectFill(NSMakeRect(r.origin.x, r.origin.y, r.size.width, 1));
  NSRectFill(NSMakeRect(r.origin.x, r.origin.y, 1, r.size.height));
  [[NSColor colorWithCalibratedWhite:raised ? 0.33 : 1.0 alpha:1] set];
  NSRectFill(NSMakeRect(r.origin.x, NSMaxY(r) - 1, r.size.width, 1));
  NSRectFill(NSMakeRect(NSMaxX(r) - 1, r.origin.y, 1, r.size.height));
}

- (void) drawText: (NSString *)s in: (NSRect)r font: (NSFont *)f color: (NSColor *)color align: (int)align
{
  NSDictionary *a = [NSDictionary dictionaryWithObjectsAndKeys:f, NSFontAttributeName,
                                  color, NSForegroundColorAttributeName, nil];
  NSSize sz = [s sizeWithAttributes:a];
  CGFloat x = align < 0 ? r.origin.x + PAD : align > 0 ? NSMaxX(r) - PAD - sz.width
                                          : NSMidX(r) - sz.width / 2;
  if (sz.width > r.size.width - 2 * PAD)
    x = r.origin.x + PAD;
  NSRect clip = NSInsetRect(r, 2, 0);
  [NSGraphicsContext saveGraphicsState];
  NSRectClip(clip);
  [s drawAtPoint:NSMakePoint(x, r.origin.y + (r.size.height - sz.height) / 2) withAttributes:a];
  [NSGraphicsContext restoreGraphicsState];
}

/* the rectangles of the tiles */
- (NSRect) rectOfTile: (MXCategory *)c
{
  int area = [doc areaOf:c];
  if (area == FCPages) {
    CGFloat x = PAD;
    for (MXCategory *p in [doc pageCategories]) {
      CGFloat w = [self tileWidth:p] + [self textWidth:[[doc pageItemOf:p] name] font:font] + 3 * PAD + 12;
      if (p == c)
        return NSMakeRect(x, 5, w, TILE_H);
      x += w + PAD;
    }
  } else if (area == FCColumns) {
    /* in the corner, by the category's first header row */
    NSUInteger r = 0;
    for (FCHead *h in colHeads) {
      if (h->cat == c) {
        CGFloat w = [self tileWidth:c];
        return NSMakeRect(headWidth - w - 4, pageHeight + r * rowHeight + (rowHeight - TILE_H) / 2, w, TILE_H);
      }
      r++;
    }
  } else {
    /* above the category's header columns */
    CGFloat x = 0;
    for (FCHead *h in rowHeads) {
      if (h->cat == c && h->level == 0)
        return NSMakeRect(x + 2, pageHeight + headHeight + 3, [self tileWidth:c], TILE_H);
      x += h->size;
    }
  }
  return NSZeroRect;
}

- (void) drawTile: (MXCategory *)c in: (NSRect)r ghost: (BOOL)ghost
{
  BOOL sel = (c == selTile);
  NSColor *bg = sel ? [NSColor whiteColor] : [NSColor colorWithCalibratedWhite:0.75 alpha:ghost ? 0.7 : 1];
  NSRect t = r;
  if ([doc areaOf:c] == FCPages && !ghost)
    t.size.width = [self tileWidth:c];
  [bg set];
  NSRectFill(t);
  bevel(t, YES);
  [self drawText:[c name] in:t font:tileFont color:[NSColor blackColor] align:0];
  if ([doc areaOf:c] == FCPages && !ghost) {
    /* the page shown, and a mark to choose another */
    NSRect p = NSMakeRect(NSMaxX(t), r.origin.y, r.size.width - t.size.width, r.size.height);
    [[NSColor whiteColor] set];
    NSRectFill(p);
    bevel(p, NO);
    [self drawText:[[doc pageItemOf:c] name] in:NSMakeRect(p.origin.x, p.origin.y, p.size.width - 12, p.size.height)
              font:font color:[NSColor blackColor] align:-1];
    NSBezierPath *tri = [NSBezierPath bezierPath];
    CGFloat mx = NSMaxX(p) - 9, my = NSMidY(p);
    [tri moveToPoint:NSMakePoint(mx - 4, my - 2)];
    [tri lineToPoint:NSMakePoint(mx + 4, my - 2)];
    [tri lineToPoint:NSMakePoint(mx, my + 3)];
    [tri closePath];
    [[NSColor darkGrayColor] set];
    [tri fill];
  }
}

/* a header's text (a collapsed group gets room for its mark) */
- (NSString *) labelOf: (MXItem *)i
{
  if ([doc isCollapsed:i])
    return [NSString stringWithFormat:@"%@    ", [i name]];
  return [i name];
}

/* a collapsed group: a small triangle at the right of its header */
- (void) drawCollapsedMark: (NSRect)r
{
  NSBezierPath *t = [NSBezierPath bezierPath];
  CGFloat x = NSMaxX(r) - 12, y = r.origin.y + r.size.height / 2;
  [t moveToPoint:NSMakePoint(x, y - 4)];
  [t lineToPoint:NSMakePoint(x + 6, y)];
  [t lineToPoint:NSMakePoint(x, y + 4)];
  [t closePath];
  [[NSColor darkGrayColor] set];
  [t fill];
}

- (BOOL) itemSelected: (MXItem *)i
{
  return i && [selItems indexOfObjectIdenticalTo:i] != NSNotFound;
}

/* is the row (or column) of the selected items? */
- (BOOL) entrySelected: (NSArray *)items
{
  for (MXItem *s in selItems)
    for (MXItem *i in items)
      if (i == s || ([s isGroup] && [[s leaves] indexOfObjectIdenticalTo:i] != NSNotFound))
        return YES;
  return NO;
}

- (void) drawRect: (NSRect)dirty
{
  NSRect b = [self bounds];
  MXWorksheet *sheet = [doc sheet];
  NSColor *headBg = [NSColor colorWithCalibratedWhite:0.82 alpha:1];
  NSColor *grid = [NSColor colorWithCalibratedWhite:0.72 alpha:1];
  CGFloat top = [self dataTop];
  NSUInteger vr = [self visibleRows], vc = [self visibleCols];
  NSUInteger lastRow = MIN([rows count], firstRow + vr + 1);
  NSUInteger lastCol = MIN([cols count], firstCol + vc + 1);
  MXFormula *formula = [doc selectedFormula];

  [[NSColor colorWithCalibratedWhite:0.66 alpha:1] set];
  NSRectFill(b);

  /* page strip */
  [[NSColor colorWithCalibratedWhite:0.6 alpha:1] set];
  NSRectFill(NSMakeRect(0, 0, b.size.width, pageHeight));
  if ([[doc pageCategories] count] == 0)
    [self drawText:_(@"Drop a tile here to see the worksheet by pages")
                in:NSMakeRect(0, 0, b.size.width, pageHeight)
              font:[NSFont systemFontOfSize:10] color:[NSColor colorWithCalibratedWhite:0.4 alpha:1] align:-1];

  /* corner */
  [[NSColor colorWithCalibratedWhite:0.7 alpha:1] set];
  NSRectFill(NSMakeRect(0, pageHeight, headWidth, headHeight + tileRowHeight));

  /* column headers */
  NSUInteger hr = 0;
  for (FCHead *h in colHeads) {
    CGFloat y = pageHeight + hr * rowHeight;
    NSUInteger c = firstCol;
    while (c < lastCol) {
      NSArray *items = [cols objectAtIndex:c];
      MXItem *lab = labelAt([items objectAtIndex:h->index], h->level, h->levels);
      /* the span: the same label and the same outer items */
      NSUInteger e = c + 1;
      while (e < lastCol) {
        NSArray *o = [cols objectAtIndex:e];
        BOOL same = labelAt([o objectAtIndex:h->index], h->level, h->levels) == lab && lab != nil;
        NSUInteger k;
        for (k = 0; same && k < h->index; k++)
          same = [o objectAtIndex:k] == [items objectAtIndex:k];
        if (!same)
          break;
        e++;
      }
      NSRect r1 = [self rectOfRow:firstRow column:c], r2 = [self rectOfRow:firstRow column:e - 1];
      NSRect r = NSMakeRect(r1.origin.x, y, NSMaxX(r2) - r1.origin.x, rowHeight);
      BOOL sel = [self itemSelected:lab];
      [(sel ? [NSColor whiteColor] : headBg) set];
      NSRectFill(r);
      bevel(r, YES);
      if (lab)
        [self drawText:[lab name] in:r font:[lab isGroup] || [lab isSummary] ? boldFont : font
                 color:[NSColor blackColor] align:0];
      if ([doc isCollapsed:lab])
        [self drawCollapsedMark:r];
      c = e;
    }
    hr++;
  }
  /* row headers */
  CGFloat x = 0;
  for (FCHead *h in rowHeads) {
    NSUInteger r = firstRow;
    while (r < lastRow) {
      NSArray *items = [rows objectAtIndex:r];
      MXItem *lab = labelAt([items objectAtIndex:h->index], h->level, h->levels);
      NSUInteger e = r + 1;
      while (e < lastRow) {
        NSArray *o = [rows objectAtIndex:e];
        BOOL same = labelAt([o objectAtIndex:h->index], h->level, h->levels) == lab && lab != nil;
        NSUInteger k;
        for (k = 0; same && k < h->index; k++)
          same = [o objectAtIndex:k] == [items objectAtIndex:k];
        if (!same)
          break;
        e++;
      }
      NSRect rr = NSMakeRect(x, top + (r - firstRow) * rowHeight, h->size, (e - r) * rowHeight);
      BOOL sel = [self itemSelected:lab];
      [(sel ? [NSColor whiteColor] : headBg) set];
      NSRectFill(rr);
      bevel(rr, YES);
      if (lab)
        [self drawText:[lab name] in:NSMakeRect(rr.origin.x, rr.origin.y, rr.size.width, rowHeight)
                  font:[lab isGroup] || [lab isSummary] ? boldFont : font color:[NSColor blackColor] align:-1];
      if ([doc isCollapsed:lab])
        [self drawCollapsedMark:NSMakeRect(rr.origin.x, rr.origin.y, rr.size.width, rowHeight)];
      r = e;
    }
    x += h->size;
  }

  /* cells */
  NSInteger r0 = MIN(selRow, anchorRow), r1 = MAX(selRow, anchorRow);
  NSInteger c0 = MIN(selCol, anchorCol), c1 = MAX(selCol, anchorCol);
  NSUInteger r, c;
  [NSGraphicsContext saveGraphicsState];
  NSRectClip(NSMakeRect(headWidth, top, b.size.width - headWidth - SCROLLER, b.size.height - top - SCROLLER));
  for (r = firstRow; r < lastRow; r++) {
    BOOL rowSel = [self entrySelected:[rows objectAtIndex:r]];
    for (c = firstCol; c < lastCol; c++) {
      NSRect cr = [self rectOfRow:r column:c];
      MXCell *cell = [self cellAtRow:r column:c];
      NSArray *fs = [sheet formulasOfCell:cell];
      BOOL computed = [fs count] > 0;
      BOOL inSel = [selItems count] == 0 && selRow >= 0 && (NSInteger)r >= r0 && (NSInteger)r <= r1
                   && (NSInteger)c >= c0 && (NSInteger)c <= c1;
      NSColor *bg = [NSColor whiteColor];
      if (formula && [formula targetsCell:cell])
        bg = [NSColor colorWithCalibratedRed:1.0 green:0.96 blue:0.75 alpha:1];
      else if (computed)
        bg = [NSColor colorWithCalibratedRed:0.94 green:0.95 blue:0.98 alpha:1];
      if (inSel || rowSel || [self entrySelected:[cols objectAtIndex:c]])
        bg = [NSColor colorWithCalibratedRed:0.75 green:0.84 blue:0.95 alpha:1];
      [bg set];
      NSRectFill(cr);
      [grid set];
      NSRectFill(NSMakeRect(cr.origin.x, NSMaxY(cr) - 1, cr.size.width, 1));
      NSRectFill(NSMakeRect(NSMaxX(cr) - 1, cr.origin.y, 1, cr.size.height));
      id v = [sheet valueOfCell:cell];
      if (v) {
        BOOL isNum = [v isKindOfClass:[NSNumber class]];
        BOOL isErr = [v isKindOfClass:[MXError class]];
        NSColor *fg = isErr ? [NSColor colorWithCalibratedRed:0.75 green:0 blue:0 alpha:1]
                    : computed ? [NSColor blackColor] : [NSColor colorWithCalibratedRed:0 green:0.15 blue:0.5 alpha:1];
        [self drawText:[FCFormat string:v format:[doc formatOfCell:cell]] in:cr font:font color:fg
                 align:isNum || isErr ? 1 : -1];
      }
      if ([fs count] > 1) {
        /* an overlap: two formulas compute the cell (Improv's overlap mark) */
        NSBezierPath *t = [NSBezierPath bezierPath];
        [t moveToPoint:NSMakePoint(cr.origin.x, cr.origin.y)];
        [t lineToPoint:NSMakePoint(cr.origin.x + 7, cr.origin.y)];
        [t lineToPoint:NSMakePoint(cr.origin.x, cr.origin.y + 7)];
        [t closePath];
        [[NSColor colorWithCalibratedRed:0.85 green:0.45 blue:0.0 alpha:1] set];
        [t fill];
      }
      if ((NSInteger)r == selRow && (NSInteger)c == selCol && [selItems count] == 0 && !selTile) {
        [[NSColor blackColor] set];
        NSFrameRectWithWidth(NSInsetRect(cr, -1, -1), 2);
      }
    }
  }
  [NSGraphicsContext restoreGraphicsState];

  /* tiles */
  for (MXCategory *cat in [[doc sheet] categories])
    if (cat != dragCat)
      [self drawTile:cat in:[self rectOfTile:cat] ghost:NO];
  if (dragCat) {
    /* where it goes */
    NSRect d = [self dropMarkFor:dropArea index:dropIndex];
    [[NSColor colorWithCalibratedRed:0.1 green:0.3 blue:0.8 alpha:1] set];
    NSRectFill(d);
    NSRect g = NSMakeRect(dragPoint.x - 20, dragPoint.y - TILE_H / 2, [self tileWidth:dragCat], TILE_H);
    [self drawTile:dragCat in:g ghost:YES];
  }
}

/* --------------------------------------------------------------- dragging */

/* where a tile dropped at p goes: area and index */
- (void) dropAt: (NSPoint)p area: (int *)area index: (NSUInteger *)index
{
  if (p.y < pageHeight) {
    *area = FCPages;
    NSUInteger i = 0;
    for (MXCategory *c in [doc pageCategories]) {
      if (c != dragCat && p.x < NSMidX([self rectOfTile:c]))
        break;
      if (c != dragCat)
        i++;
    }
    *index = i;
  } else if (p.y < pageHeight + headHeight || (p.x > headWidth && p.y >= [self dataTop])) {
    *area = FCColumns;
    NSUInteger i = 0;
    for (MXCategory *c in [doc columnCategories]) {
      if (c != dragCat && p.y < NSMidY([self rectOfTile:c]))
        break;
      if (c != dragCat)
        i++;
    }
    *index = i;
  } else {
    *area = FCRows;
    NSUInteger i = 0;
    for (MXCategory *c in [doc rowCategories]) {
      if (c != dragCat && p.x < NSMidX([self rectOfTile:c]))
        break;
      if (c != dragCat)
        i++;
    }
    *index = i;
  }
}

- (NSRect) dropMarkFor: (int)area index: (NSUInteger)index
{
  NSArray *cats = area == FCPages ? [doc pageCategories] : area == FCColumns ? [doc columnCategories]
                                                                              : [doc rowCategories];
  NSMutableArray *others = [NSMutableArray array];
  for (MXCategory *c in cats)
    if (c != dragCat)
      [others addObject:c];
  if (area == FCColumns) {
    CGFloat y = pageHeight + 1;
    if (index < [others count])
      y = [self rectOfTile:[others objectAtIndex:index]].origin.y - 2;
    else if ([others count])
      y = NSMaxY([self rectOfTile:[others lastObject]]) + 2;
    return NSMakeRect(headWidth - 100, y, 96, 3);
  }
  CGFloat x = 4, y = area == FCPages ? 4 : pageHeight + headHeight + 2;
  if (index < [others count])
    x = [self rectOfTile:[others objectAtIndex:index]].origin.x - 3;
  else if ([others count])
    x = NSMaxX([self rectOfTile:[others lastObject]]) + 2;
  return NSMakeRect(x, y, 3, TILE_H + 2);
}

/* ------------------------------------------------------------------ mouse */

- (MXCategory *) tileAt: (NSPoint)p
{
  for (MXCategory *c in [[doc sheet] categories])
    if (NSPointInRect(p, [self rectOfTile:c]))
      return c;
  return nil;
}

/* the item of a header at a point (nil: none) */
- (MXItem *) headerItemAt: (NSPoint)p
{
  CGFloat top = [self dataTop];
  if (p.x < headWidth && p.y >= top) {
    NSUInteger r = firstRow + (NSUInteger)((p.y - top) / rowHeight);
    if (r >= [rows count])
      return nil;
    CGFloat x = 0;
    for (FCHead *h in rowHeads) {
      if (p.x < x + h->size)
        return labelAt([[rows objectAtIndex:r] objectAtIndex:h->index], h->level, h->levels);
      x += h->size;
    }
  } else if (p.x >= headWidth && p.y >= pageHeight && p.y < pageHeight + headHeight) {
    NSUInteger hr = (NSUInteger)((p.y - pageHeight) / rowHeight);
    NSUInteger c = [self columnAt:p.x];
    if (hr < [colHeads count] && c != NSNotFound) {
      FCHead *h = [colHeads objectAtIndex:hr];
      return labelAt([[cols objectAtIndex:c] objectAtIndex:h->index], h->level, h->levels);
    }
  }
  return nil;
}

- (NSUInteger) columnAt: (CGFloat)px
{
  CGFloat x = headWidth;
  NSUInteger c;
  for (c = firstCol; c < [cols count]; c++) {
    CGFloat w = [[colWidths objectAtIndex:c] doubleValue];
    if (px >= x && px < x + w)
      return c;
    x += w;
  }
  return NSNotFound;
}

- (void) choosePageOf: (MXCategory *)c at: (NSRect)r
{
  NSMenu *m = [[NSMenu alloc] initWithTitle:[c name]];
  for (MXItem *i in [c items]) {
    NSMenuItem *mi = (NSMenuItem *)[m addItemWithTitle:[i name] action:@selector(pageChosen:) keyEquivalent:@""];
    [mi setTarget:self];
    [mi setRepresentedObject:i];
    if (i == [doc pageItemOf:c])
      [mi setState:NSOnState];
  }
  NSEvent *e = [NSEvent mouseEventWithType:NSLeftMouseDown
                                  location:[self convertPoint:NSMakePoint(NSMaxX(r) - 20, NSMaxY(r)) toView:nil]
                             modifierFlags:0 timestamp:0 windowNumber:[[self window] windowNumber]
                                   context:nil eventNumber:0 clickCount:1 pressure:1];
  [NSMenu popUpContextMenu:m withEvent:e forView:self];
}

- (void) pageChosen: (NSMenuItem *)mi
{
  MXItem *i = [mi representedObject];
  [doc setPageItem:i of:[i category]];
}

- (void) mouseDown: (NSEvent *)e
{
  NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
  pressTile = nil;
  dragCat = nil;
  cellDrag = NO;
  [self endEditing:YES];
  [[self window] makeFirstResponder:self];

  MXCategory *tile = [self tileAt:p];
  if (tile) {
    NSRect tr = [self rectOfTile:tile];
    if ([doc areaOf:tile] == FCPages && p.x > tr.origin.x + [self tileWidth:tile]) {
      [self choosePageOf:tile at:tr];
      return;
    }
    if ([e clickCount] == 2) {
      [self editCategory:tile];
      return;
    }
    [self selectTile:tile];
    /* dragging the tile: mouseDragged:, mouseUp: */
    pressTile = tile;
    pressPoint = p;
    return;
  }

  MXItem *item = [self headerItemAt:p];
  if (item) {
    if ([e clickCount] == 2) {
      [self editItem:item];
      return;
    }
    selTile = nil;
    if (([e modifierFlags] & NSShiftKeyMask) && [selItems count]
        && [[selItems objectAtIndex:0] category] == [item category]) {
      /* items from the first selected to this one, same parent */
      MXItem *first = [selItems objectAtIndex:0];
      NSArray *sib = [[first parent] children];
      NSUInteger a = [sib indexOfObjectIdenticalTo:first], b = [sib indexOfObjectIdenticalTo:item];
      if (a != NSNotFound && b != NSNotFound) {
        [selItems removeAllObjects];
        NSUInteger k;
        for (k = MIN(a, b); k <= MAX(a, b); k++)
          [selItems addObject:[sib objectAtIndex:k]];
        if (a > b)
          [selItems exchangeObjectAtIndex:0 withObjectAtIndex:[selItems count] - 1];
      }
    } else if ([e modifierFlags] & NSCommandKeyMask) {
      if ([self itemSelected:item])
        [selItems removeObjectIdenticalTo:item];
      else
        [selItems addObject:item];
    } else {
      [selItems removeAllObjects];
      [selItems addObject:item];
    }
    [self selectionChanged];
    return;
  }

  /* cells */
  CGFloat top = [self dataTop];
  if (p.y >= top && p.x >= headWidth) {
    NSUInteger r = firstRow + (NSUInteger)((p.y - top) / rowHeight);
    NSUInteger c = [self columnAt:p.x];
    if (r < [rows count] && c != NSNotFound) {
      if ([e clickCount] == 2) {
        [self editCellWith:nil];
        return;
      }
      selTile = nil;
      [selItems removeAllObjects];
      selRow = r, selCol = c;
      if (!([e modifierFlags] & NSShiftKeyMask))
        anchorRow = r, anchorCol = c;
      [self selectionChanged];
      cellDrag = YES;   /* a range: mouseDragged: */
    }
  }
}

/* the mouse is followed in these, not in a loop in mouseDown: a loop waits
   for ever when the mouse up is lost (it happens without a window manager,
   and GNUstep cannot tell whether the button is still down) */
- (void) mouseDragged: (NSEvent *)e
{
  NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
  if (pressTile) {
    if (!dragCat && (fabs(p.x - pressPoint.x) > 4 || fabs(p.y - pressPoint.y) > 4))
      dragCat = pressTile;
    if (dragCat) {
      dragPoint = p;
      [self dropAt:p area:&dropArea index:&dropIndex];
      [self setNeedsDisplay:YES];
    }
  } else if (cellDrag) {
    CGFloat top = [self dataTop];
    NSInteger r2 = firstRow + (NSInteger)floor((p.y - top) / rowHeight);
    NSUInteger c2 = [self columnAt:p.x];
    if (r2 >= 0 && r2 < (NSInteger)[rows count] && c2 != NSNotFound
        && (r2 != selRow || (NSInteger)c2 != selCol)) {
      selRow = r2, selCol = c2;
      [self setNeedsDisplay:YES];
    }
  }
}

- (void) mouseUp: (NSEvent *)e
{
  MXCategory *moved = dragCat;
  pressTile = nil;
  dragCat = nil;
  if (moved)
    [doc moveCategory:moved toArea:dropArea index:dropIndex];
  if (cellDrag) {
    cellDrag = NO;
    [self selectionChanged];
  }
  [self setNeedsDisplay:YES];
}

- (void) selectionChanged
{
  [self setNeedsDisplay:YES];
  if ([selItems count] == 0 && !selTile && selRow >= 0)
    [doc showFormulasOfCell:[self selectedCell]];
  else if ([selItems count])
    [doc showStatus:[NSString stringWithFormat:_(@"%@ (%@) selected: Return adds an item after it, Shift-Return before it, = starts a formula"),
                              [[selItems objectAtIndex:0] name], [[[selItems objectAtIndex:0] category] name]]];
  else if (selTile)
    [doc showStatus:[NSString stringWithFormat:_(@"Category %@: drag the tile to turn the view, Return adds a category, double-click renames it"),
                              [selTile name]]];
}

/* --------------------------------------------------------------- keyboard */

/* after a key the window is not drawn until the next event: draw it now */
- (void) keyDown: (NSEvent *)e
{
  [self handleKey:e];
  [[self window] displayIfNeeded];
  [[self window] flushWindow];
}

- (void) handleKey: (NSEvent *)e
{
  NSString *chars = [e characters];
  unichar k = [chars length] ? [chars characterAtIndex:0] : 0;
  BOOL shift = ([e modifierFlags] & NSShiftKeyMask) != 0;

  if (k == NSUpArrowFunctionKey || k == NSDownArrowFunctionKey || k == NSLeftArrowFunctionKey
      || k == NSRightArrowFunctionKey) {
    if ([selItems count] || selTile) {
      [selItems removeAllObjects];
      selTile = nil;
    } else {
      if (k == NSUpArrowFunctionKey && selRow > 0) selRow--;
      if (k == NSDownArrowFunctionKey && selRow + 1 < (NSInteger)[rows count]) selRow++;
      if (k == NSLeftArrowFunctionKey && selCol > 0) selCol--;
      if (k == NSRightArrowFunctionKey && selCol + 1 < (NSInteger)[cols count]) selCol++;
      if (!shift)
        anchorRow = selRow, anchorCol = selCol;
    }
    [self reveal];
    [self selectionChanged];
    return;
  }
  if (k == NSCarriageReturnCharacter || k == NSEnterCharacter || k == '\n') {
    if ([selItems count])
      shift ? [doc addItemBefore:self] : [doc addItem:self];
    else if (selTile)
      [doc addCategory:self];
    else
      [self editCellWith:nil];
    return;
  }
  if (k == NSDeleteCharacter || k == NSBackspaceCharacter || k == NSDeleteFunctionKey) {
    [doc deleteSelection:self];
    return;
  }
  if (k == '=' || k == 0xFF1D) {
    [doc newFormula:self];
    return;
  }
  if (k == '\t') {
    if (selCol + 1 < (NSInteger)[cols count])
      selCol++, anchorCol = selCol;
    [self reveal];
    [self selectionChanged];
    return;
  }
  if (k >= ' ' && k < 0xF700 && ([e modifierFlags] & NSCommandKeyMask) == 0
      && [selItems count] == 0 && !selTile) {
    [self editCellWith:chars];
    return;
  }
  [super keyDown:e];
}

/* -------------------------------------------------------------- selection */

- (NSArray *) selectedItems { return selItems; }
- (MXCategory *) selectedTile { return selTile; }

- (MXCell *) selectedCell
{
  if (selRow < 0 || selCol < 0 || [rows count] == 0)
    return nil;
  return [self cellAtRow:selRow column:selCol];
}

- (NSArray *) selectedCells
{
  NSMutableArray *a = [NSMutableArray array];
  if ([selItems count] || selTile || selRow < 0)
    return a;
  NSInteger r, c;
  for (r = MIN(selRow, anchorRow); r <= MAX(selRow, anchorRow); r++)
    for (c = MIN(selCol, anchorCol); c <= MAX(selCol, anchorCol); c++)
      [a addObject:[self cellAtRow:r column:c]];
  return a;
}

- (void) selectedRows: (NSUInteger *)nr columns: (NSUInteger *)nc
{
  *nr = *nc = 0;
  if ([selItems count] || selTile || selRow < 0)
    return;
  *nr = MAX(selRow, anchorRow) - MIN(selRow, anchorRow) + 1;
  *nc = MAX(selCol, anchorCol) - MIN(selCol, anchorCol) + 1;
}

/* the entries (rows or columns) across a category of an area: the
   columns for a row category, the rows for a column category */
- (NSArray *) entryNamesAcross: (int)area
{
  NSArray *entries = area == FCRows ? cols : rows;
  NSMutableArray *names = [NSMutableArray array];
  for (NSArray *e in entries)
    [names addObject:[[e valueForKey:@"name"] componentsJoinedByString:@":"]];
  return names;
}

- (NSInteger) selectedEntryAcross: (int)area
{
  if ([selItems count] || selTile)
    return 0;
  return area == FCRows ? selCol : selRow;
}

/* the value of an item at an entry across (the other categories of its
   area: as the first row or column shows them) */
- (id) valueOfItem: (MXItem *)item across: (int)area entry: (NSUInteger)k
{
  NSArray *cats = area == FCRows ? [doc rowCategories] : [doc columnCategories];
  NSArray *mine = area == FCRows ? rows : cols, *other = area == FCRows ? cols : rows;
  NSUInteger ci = [cats indexOfObjectIdenticalTo:[item category]];
  if (ci == NSNotFound || [mine count] == 0 || k >= [other count])
    return nil;
  NSMutableArray *entry = [[mine objectAtIndex:0] mutableCopy];
  [entry replaceObjectAtIndex:ci withObject:item];
  NSArray *across = [other objectAtIndex:k];
  NSMutableArray *cell = [NSMutableArray array];
  for (MXCategory *cat in [[doc sheet] categories]) {
    NSUInteger j;
    if ((j = [cats indexOfObjectIdenticalTo:cat]) != NSNotFound)
      [cell addObject:[entry objectAtIndex:j]];
    else if ((j = [(area == FCRows ? [doc columnCategories] : [doc rowCategories]) indexOfObjectIdenticalTo:cat]) != NSNotFound)
      [cell addObject:[across objectAtIndex:j]];
    else
      [cell addObject:[doc pageItemOf:cat]];
  }
  return [[doc sheet] valueOfCell:cell];
}

- (void) graphSeries: (NSArray **)series points: (NSArray **)points
{
  NSArray *s = rows, *p = cols;
  if ([selItems count]) {
    /* the rows (columns) of the selected items, over all the columns (rows) */
    int area = [doc areaOf:[[selItems objectAtIndex:0] category]];
    if (area != FCPages) {
      NSArray *mine = area == FCRows ? rows : cols;
      NSMutableArray *chosen = [NSMutableArray array];
      for (NSArray *e in mine)
        if ([self entrySelected:e])
          [chosen addObject:e];
      s = chosen;
      p = area == FCRows ? cols : rows;
    }
  } else if (!selTile && selRow >= 0 && (selRow != anchorRow || selCol != anchorCol)) {
    /* a block of cells */
    NSInteger r0 = MIN(selRow, anchorRow), r1 = MAX(selRow, anchorRow);
    NSInteger c0 = MIN(selCol, anchorCol), c1 = MAX(selCol, anchorCol);
    s = [rows subarrayWithRange:NSMakeRange(r0, r1 - r0 + 1)];
    p = [cols subarrayWithRange:NSMakeRange(c0, c1 - c0 + 1)];
  }
  /* the longer side gives the points (months along the axis) */
  if ([s count] > [p count] && [selItems count] == 0) {
    NSArray *t = s;
    s = p;
    p = t;
  }
  *series = s;
  *points = p;
}

- (void) selectItem: (MXItem *)item
{
  [selItems removeAllObjects];
  if (item)
    [selItems addObject:item];
  selTile = nil;
  [self selectionChanged];
}

- (void) selectTile: (MXCategory *)c
{
  [selItems removeAllObjects];
  selTile = c;
  [self selectionChanged];
}

/* ---------------------------------------------------------------- editing */

- (NSRect) rectOfItem: (MXItem *)item
{
  /* the first header showing the item */
  CGFloat top = [self dataTop];
  NSUInteger r, c, hr = 0;
  CGFloat x = 0;
  for (FCHead *h in rowHeads) {
    for (r = firstRow; r < MIN([rows count], firstRow + [self visibleRows]); r++)
      if (labelAt([[rows objectAtIndex:r] objectAtIndex:h->index], h->level, h->levels) == item)
        return NSMakeRect(x, top + (r - firstRow) * rowHeight, MAX(h->size, 120), rowHeight);
    x += h->size;
  }
  for (FCHead *h in colHeads) {
    for (c = firstCol; c < MIN([cols count], firstCol + [self visibleCols]); c++)
      if (labelAt([[cols objectAtIndex:c] objectAtIndex:h->index], h->level, h->levels) == item) {
        NSRect cr = [self rectOfRow:firstRow column:c];
        return NSMakeRect(cr.origin.x, pageHeight + hr * rowHeight, MAX(cr.size.width, 120), rowHeight);
      }
    hr++;
  }
  return NSZeroRect;
}

- (void) startEditor: (NSRect)r text: (NSString *)t select: (BOOL)select
{
  if (NSIsEmptyRect(r))
    return;
  editor = [[NSTextField alloc] initWithFrame:NSInsetRect(r, -1, -1)];
  [editor setFont:font];
  [editor setStringValue:t ? t : @""];
  [editor setDelegate:(id)self];
  [editor setBezeled:NO];
  [editor setBordered:YES];
  [self addSubview:editor];
  [[self window] makeFirstResponder:editor];
  NSText *fe = [[self window] fieldEditor:YES forObject:editor];
  if (select)
    [fe selectAll:nil];
  else
    [fe setSelectedRange:NSMakeRange([[fe string] length], 0)];
}

- (void) editCellWith: (NSString *)first
{
  MXCell *cell = [self selectedCell];
  if (!cell)
    return;
  MXFormula *f = [[doc sheet] formulaOfCell:cell];
  if (f) {
    [doc showFormulasOfCell:cell];
    [doc showStatus:[NSString stringWithFormat:_(@"A calculated cell is a calculated cell: it is computed by %@"), [f text]]];
    return;
  }
  [self reveal];
  editKind = 1;
  editTarget = cell;
  id v = [[doc sheet] dataOfCell:cell];
  [self startEditor:[self rectOfRow:selRow column:selCol]
               text:first ? first : (v ? [FCFormat string:v format:nil] : @"")
             select:first == nil];
}

- (void) editItem: (MXItem *)item
{
  [self selectItem:item];
  editKind = 2;
  editTarget = item;
  [self startEditor:[self rectOfItem:item] text:[item name] select:YES];
}

- (void) editCategory: (MXCategory *)c
{
  [self selectTile:c];
  editKind = 3;
  editTarget = c;
  NSRect r = [self rectOfTile:c];
  r.size.width = MAX(r.size.width, 120);
  [self startEditor:r text:[c name] select:YES];
}

/* a cell's text: a number (1,234 / 12% / -3.5e2) or text */
static id parseValue(NSString *s)
{
  NSString *t = [[s precomposedStringWithCompatibilityMapping]
                   stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  if ([t length] == 0)
    return nil;
  NSString *n = [t stringByReplacingOccurrencesOfString:@"," withString:@""];
  BOOL percent = [n hasSuffix:@"%"];
  if (percent)
    n = [n substringToIndex:[n length] - 1];
  if ([n hasPrefix:@"¥"] || [n hasPrefix:@"$"])
    n = [n substringFromIndex:1];
  NSScanner *sc = [NSScanner scannerWithString:n];
  double d;
  if ([sc scanDouble:&d] && [sc isAtEnd])
    return [NSNumber numberWithDouble:percent ? d / 100 : d];
  return s;
}

- (void) endEditing: (BOOL)commit
{
  if (!editor)
    return;
  NSString *t = [editor stringValue];
  NSTextField *ed = editor;
  editor = nil;
  [ed removeFromSuperview];
  if (commit) {
    NSString *trim = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (editKind == 1) {
      [[doc sheet] setData:parseValue(t) ofCell:editTarget];
      [doc dataChanged];
    } else if (editKind == 2 && [trim length] && ![trim isEqualToString:[editTarget name]]) {
      [[doc sheet] renameItem:editTarget to:trim];
      [doc changed];
    } else if (editKind == 3 && [trim length] && ![trim isEqualToString:[editTarget name]]) {
      [[doc sheet] renameCategory:editTarget to:trim];
      [doc changed];
    }
  }
  editTarget = nil;
  [[self window] makeFirstResponder:self];
  [self setNeedsDisplay:YES];
}

- (void) controlTextDidEndEditing: (NSNotification *)n
{
  if (!editor)
    return;
  int move = [[[n userInfo] objectForKey:@"NSTextMovement"] intValue];
  int kind = editKind;
  [self endEditing:YES];
  if (kind == 1) {
    if (move == NSReturnTextMovement && selRow + 1 < (NSInteger)[rows count])
      selRow++, anchorRow = selRow;
    else if (move == NSTabTextMovement && selCol + 1 < (NSInteger)[cols count])
      selCol++, anchorCol = selCol;
    else if (move == NSBacktabTextMovement && selCol > 0)
      selCol--, anchorCol = selCol;
    [self reveal];
    [self selectionChanged];
  }
}

- (BOOL) control: (NSControl *)c textView: (NSTextView *)tv doCommandBySelector: (SEL)sel
{
  if (sel == @selector(cancelOperation:) || sel == @selector(complete:)) {
    [self endEditing:NO];
    return YES;
  }
  return NO;
}

/* ------------------------------------------------------------------- text */

- (NSString *) tableText: (BOOL)selectionOnly
{
  NSMutableString *s = [NSMutableString string];
  MXWorksheet *sheet = [doc sheet];
  NSUInteger r, c, r0 = 0, r1 = [rows count], c0 = 0, c1 = [cols count];
  if (selectionOnly && [self selectedCells].count) {
    r0 = MIN(selRow, anchorRow), r1 = MAX(selRow, anchorRow) + 1;
    c0 = MIN(selCol, anchorCol), c1 = MAX(selCol, anchorCol) + 1;
  }
  if (!selectionOnly) {
    /* the column names */
    NSUInteger k;
    for (k = 0; k < [[doc columnCategories] count]; k++) {
      NSUInteger j;
      for (j = 0; j < [[doc rowCategories] count]; j++)
        [s appendString:@"\t"];
      for (c = 0; c < [cols count]; c++)
        [s appendFormat:@"%@%@", c ? @"\t" : @"", [[[cols objectAtIndex:c] objectAtIndex:k] name]];
      [s appendString:@"\n"];
    }
  }
  for (r = r0; r < r1; r++) {
    if (!selectionOnly)
      for (MXItem *i in [rows objectAtIndex:r])
        [s appendFormat:@"%@\t", [i name]];
    for (c = c0; c < c1; c++) {
      MXCell *cell = [self cellAtRow:r column:c];
      id v = [sheet valueOfCell:cell];
      [s appendFormat:@"%@%@", c > c0 ? @"\t" : @"",
         v ? ([v isKindOfClass:[NSNumber class]] ? [FCFormat string:v format:nil] : [v description]) : @""];
    }
    [s appendString:@"\n"];
  }
  return s;
}

- (void) copy: (id)sender
{
  NSPasteboard *pb = [NSPasteboard generalPasteboard];
  [pb declareTypes:[NSArray arrayWithObject:NSStringPboardType] owner:nil];
  [pb setString:[self tableText:YES] forType:NSStringPboardType];
}

/* tab separated text into the cells from the selected one */
- (void) paste: (id)sender
{
  NSString *t = [[NSPasteboard generalPasteboard] stringForType:NSStringPboardType];
  if (!t || selRow < 0)
    return;
  NSInteger r = MIN(selRow, anchorRow), c0 = MIN(selCol, anchorCol);
  for (NSString *line in [t componentsSeparatedByString:@"\n"]) {
    if ([line length] == 0 || r >= (NSInteger)[rows count])
      continue;
    NSInteger c = c0;
    for (NSString *v in [line componentsSeparatedByString:@"\t"]) {
      if (c < (NSInteger)[cols count]) {
        MXCell *cell = [self cellAtRow:r column:c];
        if (![[doc sheet] formulaOfCell:cell])
          [[doc sheet] setData:parseValue(v) ofCell:cell];
      }
      c++;
    }
    r++;
  }
  [doc dataChanged];
}

- (void) cut: (id)sender
{
  [self copy:sender];
  for (MXCell *cell in [self selectedCells])
    [[doc sheet] setData:nil ofCell:cell];
  [doc dataChanged];
}

- (void) selectAll: (id)sender
{
  [selItems removeAllObjects];
  selTile = nil;
  anchorRow = anchorCol = 0;
  selRow = [rows count] - 1;
  selCol = [cols count] - 1;
  [self selectionChanged];
}

- (BOOL) validateMenuItem: (NSMenuItem *)m
{
  SEL a = [m action];
  if (a == @selector(copy:) || a == @selector(cut:))
    return [[self selectedCells] count] > 0;
  return YES;
}
@end
