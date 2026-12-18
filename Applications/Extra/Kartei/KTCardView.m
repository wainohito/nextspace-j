/*
  KTCardView.m
*/

#import "KTCardView.h"
#import "KTDocument.h"

#define MARGIN 16.0
#define HANDLE 7.0
#define GRID 2.0

static CGFloat snap(CGFloat v)
{
  return round(v / GRID) * GRID;
}

@implementation KTCardView

- (id) initWithDocument: (KTDocument *)d
{
  self = [super initWithFrame:NSMakeRect(0, 0, 400, 300)];
  doc = d;
  controls = [NSMutableArray array];
  controlItems = [NSMutableArray array];
  selection = [NSMutableArray array];
  return self;
}

- (BOOL) isFlipped { return YES; }
- (BOOL) acceptsFirstResponder { return mode == KTDesign; }
- (KTLayout *) layout { return layout; }
- (NSArray *) selection { return selection; }

/* ------------------------------------------------------------- drawing */

+ (NSFont *) fontOfItem: (KTItem *)i
{
  CGFloat s = i.fontSize > 4 ? i.fontSize : 12;
  return i.bold ? [NSFont boldSystemFontOfSize:s] : [NSFont userFontOfSize:s];
}

static NSDictionary *attrs(KTItem *i, NSColor *color, BOOL wrap)
{
  NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
  [p setAlignment:i.align == 1 ? NSCenterTextAlignment : i.align == 2 ? NSRightTextAlignment : NSLeftTextAlignment];
  [p setLineBreakMode:wrap ? NSLineBreakByWordWrapping : NSLineBreakByClipping];
  return [NSDictionary dictionaryWithObjectsAndKeys:[KTCardView fontOfItem:i], NSFontAttributeName,
                       color, NSForegroundColorAttributeName, p, NSParagraphStyleAttributeName, nil];
}

static void drawText(NSString *s, NSRect r, KTItem *i, NSColor *color, BOOL wrap)
{
  NSDictionary *a = attrs(i, color, wrap);
  [NSGraphicsContext saveGraphicsState];
  NSRectClip(r);
  if (wrap) {
    [s drawInRect:NSInsetRect(r, 2, 1) withAttributes:a];
  } else {
    /* one line, in the middle of the height */
    NSSize sz = [s sizeWithAttributes:a];
    NSRect t = NSMakeRect(r.origin.x + 2, r.origin.y + MAX(0, (r.size.height - sz.height) / 2),
                          r.size.width - 4, sz.height);
    [s drawInRect:t withAttributes:a];
  }
  [NSGraphicsContext restoreGraphicsState];
}

+ (void) drawItem: (KTItem *)i record: (NSDictionary *)r database: (KTDatabase *)db
           origin: (NSPoint)o design: (BOOL)design
{
  NSRect f = NSOffsetRect(i.frame, o.x, o.y);
  if ([i.kind isEqualToString:KTItemBox]) {
    [[NSColor blackColor] set];
    NSFrameRect(f);
  } else if ([i.kind isEqualToString:KTItemLine]) {
    [[NSColor blackColor] set];
    if (f.size.width >= f.size.height)
      NSRectFill(NSMakeRect(f.origin.x, NSMidY(f) - 0.5, f.size.width, 1));
    else
      NSRectFill(NSMakeRect(NSMidX(f) - 0.5, f.origin.y, 1, f.size.height));
  } else if ([i.kind isEqualToString:KTItemLabel]) {
    drawText(i.text, f, i, [NSColor blackColor], f.size.height > [[KTCardView fontOfItem:i] defaultLineHeightForFont] * 1.8);
  } else {
    KTField *field = [db fieldWithId:i.fieldId];
    if (design) {
      [[NSColor colorWithCalibratedRed:0.93 green:0.95 blue:1.0 alpha:1] set];
      NSRectFill(f);
      [[NSColor colorWithCalibratedRed:0.55 green:0.62 blue:0.8 alpha:1] set];
      NSFrameRect(f);
      drawText([NSString stringWithFormat:@"«%@»", field ? field.name : @"?"], f, i,
               [NSColor colorWithCalibratedRed:0.2 green:0.3 blue:0.6 alpha:1], NO);
      return;
    }
    if (i.border) {
      [[NSColor blackColor] set];
      NSFrameRect(f);
    }
    if (!field)
      return;
    NSString *v = [r objectForKey:field.uid];
    if ([field.type isEqualToString:KTCheck]) {
      CGFloat s = MIN(12, f.size.height - 2);
      NSRect b = NSMakeRect(f.origin.x + 2, NSMidY(f) - s / 2, s, s);
      [[NSColor blackColor] set];
      NSFrameRect(b);
      if ([KTDisplay(field, v) length]) {
        NSBezierPath *p = [NSBezierPath bezierPath];
        [p moveToPoint:NSMakePoint(b.origin.x + 2, NSMidY(b))];
        [p lineToPoint:NSMakePoint(b.origin.x + s * 0.4, NSMaxY(b) - 2)];
        [p lineToPoint:NSMakePoint(NSMaxX(b) - 2, b.origin.y + 2)];
        [p setLineWidth:1.5];
        [p stroke];
      }
      return;
    }
    if ([v length])
      drawText(v, f, i, [NSColor blackColor], [field.type isEqualToString:KTMultiline]
               || f.size.height > [[KTCardView fontOfItem:i] defaultLineHeightForFont] * 1.8);
  }
}

- (NSRect) cardRect
{
  return NSMakeRect(MARGIN, MARGIN, layout.size.width, layout.size.height);
}

- (void) drawRect: (NSRect)dirty
{
  [[NSColor colorWithCalibratedWhite:mode == KTFind ? 0.55 : 0.6 alpha:1] set];
  NSRectFill([self bounds]);
  if (!layout)
    return;
  NSRect card = [self cardRect];
  [[NSColor colorWithCalibratedWhite:0.3 alpha:1] set];
  NSRectFill(NSOffsetRect(card, 3, 3));
  [(mode == KTFind ? [NSColor colorWithCalibratedRed:1 green:0.98 blue:0.88 alpha:1] : [NSColor whiteColor]) set];
  NSRectFill(card);
  [[NSColor blackColor] set];
  NSFrameRect(NSInsetRect(card, -1, -1));
  if (mode == KTDesign) {
    /* a grid of 10 mm */
    [[NSColor colorWithCalibratedWhite:0.92 alpha:1] set];
    CGFloat mm = 72.0 / 25.4 * 10, x, y;
    for (x = card.origin.x + mm; x < NSMaxX(card); x += mm)
      NSRectFill(NSMakeRect(round(x), card.origin.y, 1, card.size.height));
    for (y = card.origin.y + mm; y < NSMaxY(card); y += mm)
      NSRectFill(NSMakeRect(card.origin.x, round(y), card.size.width, 1));
  }
  NSPoint o = card.origin;
  [NSGraphicsContext saveGraphicsState];
  NSRectClip(card);
  for (KTItem *i in layout.items) {
    if (mode != KTDesign && [i.kind isEqualToString:KTItemField])
      continue;   /* a control shows it */
    [KTCardView drawItem:i record:record database:[doc database] origin:o design:mode == KTDesign];
  }
  [NSGraphicsContext restoreGraphicsState];
  if (mode == KTDesign) {
    for (KTItem *i in selection) {
      NSRect f = NSOffsetRect(i.frame, o.x, o.y);
      [[NSColor colorWithCalibratedRed:0.1 green:0.3 blue:0.9 alpha:1] set];
      NSFrameRectWithWidth(NSInsetRect(f, -2, -2), 1);
      NSRectFill(NSMakeRect(NSMaxX(f) - HANDLE / 2, NSMaxY(f) - HANDLE / 2, HANDLE, HANDLE));
    }
    /* the corner to size the card */
    [[NSColor darkGrayColor] set];
    NSRectFill(NSMakeRect(NSMaxX(card) - 4, NSMaxY(card) - 4, 8, 8));
  }
}

/* ------------------------------------------------------------ controls */

- (void) removeControls
{
  for (NSView *v in controls)
    [v removeFromSuperview];
  [controls removeAllObjects];
  [controlItems removeAllObjects];
}

- (NSString *) valueOf: (KTItem *)i
{
  return [record objectForKey:i.fieldId];
}

- (void) setValue: (NSString *)v ofItem: (KTItem *)i
{
  if ([v length])
    [record setObject:v forKey:i.fieldId];
  else
    [record removeObjectForKey:i.fieldId];
  if (mode == KTBrowse)
    [doc recordChanged];
}

- (void) makeControls
{
  NSPoint o = [self cardRect].origin;
  KTDatabase *db = [doc database];
  for (KTItem *i in layout.items) {
    if (![i.kind isEqualToString:KTItemField])
      continue;
    KTField *f = [db fieldWithId:i.fieldId];
    if (!f)
      continue;
    NSRect r = NSOffsetRect(i.frame, o.x, o.y);
    NSString *v = [self valueOf:i];
    NSView *c;
    if (mode == KTBrowse && [f.type isEqualToString:KTCheck]) {
      NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(r.origin.x, r.origin.y, MAX(r.size.width, 20), r.size.height)];
      [b setButtonType:NSSwitchButton];
      [b setTitle:@""];
      [b setState:[KTDisplay(f, v) length] ? NSOnState : NSOffState];
      [b setTarget:self];
      [b setAction:@selector(checkChanged:)];
      c = b;
    } else if (mode == KTBrowse && [f.type isEqualToString:KTMultiline]) {
      NSScrollView *s = [[NSScrollView alloc] initWithFrame:r];
      [s setHasVerticalScroller:r.size.height > 40];
      [s setBorderType:NSBezelBorder];
      NSTextView *t = [[NSTextView alloc] initWithFrame:[[s contentView] bounds]];
      [t setRichText:NO];
      [t setFont:[KTCardView fontOfItem:i]];
      [t setString:v ? v : @""];
      [t setDelegate:self];
      [t setVerticallyResizable:YES];
      [t setAutoresizingMask:NSViewWidthSizable];
      [[t textContainer] setWidthTracksTextView:YES];
      [s setDocumentView:t];
      c = s;
    } else if (mode == KTBrowse && [f.type isEqualToString:KTChoice] && [f.choices count]) {
      NSComboBox *b = [[NSComboBox alloc] initWithFrame:NSMakeRect(r.origin.x, r.origin.y, r.size.width, MAX(r.size.height, 22))];
      [b addItemsWithObjectValues:f.choices];
      [b setStringValue:v ? v : @""];
      [b setFont:[KTCardView fontOfItem:i]];
      [b setDelegate:(id)self];
      [b setTarget:self];
      [b setAction:@selector(comboChanged:)];
      c = b;
    } else {
      NSTextField *t = [[NSTextField alloc] initWithFrame:r];
      [t setFont:[KTCardView fontOfItem:i]];
      [t setAlignment:i.align == 1 ? NSCenterTextAlignment : i.align == 2 ? NSRightTextAlignment : NSLeftTextAlignment];
      [t setStringValue:v ? v : @""];
      [t setDelegate:self];
      if (mode == KTFind) {
        [t setBackgroundColor:[NSColor colorWithCalibratedRed:1 green:1 blue:0.8 alpha:1]];
        [t setTarget:doc];
        [t setAction:@selector(performFind:)];
      }
      c = t;
    }
    [self addSubview:c];
    [controls addObject:c];
    [controlItems addObject:i];
  }
  /* Tab: from top to bottom, left to right */
  NSArray *order = [controls sortedArrayUsingComparator:^NSComparisonResult(NSView *a, NSView *b) {
      NSRect x = [a frame], y = [b frame];
      if (fabs(x.origin.y - y.origin.y) > 4)
        return x.origin.y < y.origin.y ? NSOrderedAscending : NSOrderedDescending;
      return x.origin.x < y.origin.x ? NSOrderedAscending : x.origin.x > y.origin.x ? NSOrderedDescending : NSOrderedSame;
    }];
  NSUInteger k, n = [order count];
  for (k = 0; k < n; k++) {
    NSView *a = [order objectAtIndex:k], *b = [order objectAtIndex:(k + 1) % n];
    if ([a isKindOfClass:[NSScrollView class]]) a = [(NSScrollView *)a documentView];
    if ([b isKindOfClass:[NSScrollView class]]) b = [(NSScrollView *)b documentView];
    [a setNextKeyView:b];
  }
}

- (void) showLayout: (KTLayout *)l record: (NSMutableDictionary *)r mode: (int)m
{
  [self commitEditing];
  layout = l;
  record = r;
  mode = m;
  if (m != KTDesign)
    [selection removeAllObjects];
  [self removeControls];
  [self setFrameSize:NSMakeSize(l.size.width + 2 * MARGIN + 6, l.size.height + 2 * MARGIN + 6)];
  if (m == KTBrowse || m == KTFind)
    if (r || m == KTFind)
      [self makeControls];
  [self setNeedsDisplay:YES];
}

- (KTItem *) itemOfControl: (id)c
{
  NSUInteger k = [controls indexOfObjectIdenticalTo:c];
  if (k == NSNotFound && [c isKindOfClass:[NSTextView class]])
    k = [controls indexOfObjectIdenticalTo:[c enclosingScrollView]];
  return k == NSNotFound ? nil : [controlItems objectAtIndex:k];
}

- (void) controlTextDidChange: (NSNotification *)n
{
  KTItem *i = [self itemOfControl:[n object]];
  if (i)
    [self setValue:[[n object] stringValue] ofItem:i];
}

- (void) controlTextDidEndEditing: (NSNotification *)n
{
  [self controlTextDidChange:n];
}

- (void) comboChanged: (id)sender
{
  KTItem *i = [self itemOfControl:sender];
  if (i)
    [self setValue:[sender stringValue] ofItem:i];
}

- (void) comboBoxSelectionDidChange: (NSNotification *)n
{
  NSComboBox *b = [n object];
  KTItem *i = [self itemOfControl:b];
  NSInteger k = [b indexOfSelectedItem];
  if (i && k >= 0)
    [self setValue:[b itemObjectValueAtIndex:k] ofItem:i];
}

- (void) textDidChange: (NSNotification *)n
{
  KTItem *i = [self itemOfControl:[n object]];
  if (i)
    [self setValue:[[n object] string] ofItem:i];
}

- (void) checkChanged: (NSButton *)b
{
  KTItem *i = [self itemOfControl:b];
  if (i)
    [self setValue:[b state] == NSOnState ? @"1" : @"" ofItem:i];
}

- (void) commitEditing
{
  NSResponder *fr = [[self window] firstResponder];
  if ([fr isKindOfClass:[NSTextView class]] && [(NSTextView *)fr isFieldEditor]) {
    id c = [(NSTextView *)fr delegate];
    KTItem *i = [self itemOfControl:c];
    if (i)
      [self setValue:[(NSTextView *)fr string] ofItem:i];
  }
}

- (void) focusFirstField
{
  for (NSView *c in controls)
    if ([c isKindOfClass:[NSTextField class]] || [c isKindOfClass:[NSScrollView class]]) {
      NSView *t = [c isKindOfClass:[NSScrollView class]] ? [(NSScrollView *)c documentView] : c;
      [[self window] makeFirstResponder:t];
      return;
    }
}

/* -------------------------------------------------------------- design */

- (void) selectItems: (NSArray *)items
{
  [selection setArray:items ? items : @[]];
  [self setNeedsDisplay:YES];
  [doc designSelectionChanged];
}

- (void) removeSelection
{
  [layout.items removeObjectsInArray:selection];
  [self selectItems:nil];
  [doc layoutChanged];
}

- (KTItem *) itemAt: (NSPoint)p
{
  NSEnumerator *e = [layout.items reverseObjectEnumerator];
  KTItem *i;
  while ((i = [e nextObject]))
    if (NSPointInRect(p, NSInsetRect(i.frame, -2, -2)))
      return i;
  return nil;
}

/* the mouse is followed in mouseDragged: and mouseUp:, not in a loop
   (GNUstep cannot tell whether the button is still down) */
- (void) mouseDown: (NSEvent *)e
{
  if (mode != KTDesign) {
    [super mouseDown:e];
    return;
  }
  [[self window] makeFirstResponder:self];
  NSPoint w = [self convertPoint:[e locationInWindow] fromView:nil];
  NSRect card = [self cardRect];
  NSPoint p = NSMakePoint(w.x - card.origin.x, w.y - card.origin.y);
  dragStart = p;
  dragMoved = NO;
  drag = 0;
  for (KTItem *i in selection) {
    NSRect f = i.frame;
    if (fabs(p.x - NSMaxX(f)) <= HANDLE && fabs(p.y - NSMaxY(f)) <= HANDLE) {
      drag = 2;
      [selection setArray:@[i]];
      break;
    }
  }
  if (!drag && fabs(w.x - NSMaxX(card)) <= 6 && fabs(w.y - NSMaxY(card)) <= 6) {
    drag = 3;
    dragSize = layout.size;
    return;
  }
  if (!drag) {
    KTItem *i = [self itemAt:p];
    if (i) {
      if ([e modifierFlags] & NSShiftKeyMask) {
        if ([selection indexOfObjectIdenticalTo:i] != NSNotFound)
          [selection removeObjectIdenticalTo:i];
        else
          [selection addObject:i];
      } else if ([selection indexOfObjectIdenticalTo:i] == NSNotFound) {
        [selection setArray:@[i]];
      }
      drag = 1;
      if ([e clickCount] == 2)
        [doc editItemText:i];
    } else {
      [selection removeAllObjects];
    }
  }
  dragFrames = [NSMutableArray array];
  for (KTItem *i in selection)
    [dragFrames addObject:[NSValue valueWithRect:i.frame]];
  [self setNeedsDisplay:YES];
  [doc designSelectionChanged];
}

- (void) mouseDragged: (NSEvent *)e
{
  if (mode != KTDesign || drag == 0)
    return;
  NSPoint w = [self convertPoint:[e locationInWindow] fromView:nil];
  NSRect card = [self cardRect];
  NSPoint p = NSMakePoint(w.x - card.origin.x, w.y - card.origin.y);
  CGFloat dx = p.x - dragStart.x, dy = p.y - dragStart.y;
  if (!dragMoved && fabs(dx) < 2 && fabs(dy) < 2)
    return;
  dragMoved = YES;
  if (drag == 3) {
    layout.size = NSMakeSize(MAX(40, snap(dragSize.width + dx)), MAX(20, snap(dragSize.height + dy)));
    [self setFrameSize:NSMakeSize(layout.size.width + 2 * MARGIN + 6, layout.size.height + 2 * MARGIN + 6)];
  } else {
    NSUInteger k = 0;
    for (KTItem *i in selection) {
      NSRect f = [[dragFrames objectAtIndex:k++] rectValue];
      if (drag == 1)
        i.frame = NSMakeRect(snap(f.origin.x + dx), snap(f.origin.y + dy), f.size.width, f.size.height);
      else
        i.frame = NSMakeRect(f.origin.x, f.origin.y, MAX(1, snap(f.size.width + dx)), MAX(1, snap(f.size.height + dy)));
    }
    [doc designSelectionChanged];
  }
  [self setNeedsDisplay:YES];
}

- (void) mouseUp: (NSEvent *)e
{
  if (mode == KTDesign && drag && dragMoved)
    [doc layoutChanged];
  drag = 0;
  dragMoved = NO;
}

- (void) keyDown: (NSEvent *)e
{
  if (mode != KTDesign) {
    [super keyDown:e];
    return;
  }
  NSString *s = [e characters];
  unichar k = [s length] ? [s characterAtIndex:0] : 0;
  CGFloat step = ([e modifierFlags] & NSShiftKeyMask) ? 10 : 1;
  CGFloat dx = 0, dy = 0;
  if (k == NSLeftArrowFunctionKey) dx = -step;
  else if (k == NSRightArrowFunctionKey) dx = step;
  else if (k == NSUpArrowFunctionKey) dy = -step;
  else if (k == NSDownArrowFunctionKey) dy = step;
  else if (k == NSDeleteCharacter || k == NSBackspaceCharacter || k == NSDeleteFunctionKey) {
    [self removeSelection];
    return;
  } else {
    [super keyDown:e];
    return;
  }
  for (KTItem *i in selection)
    i.frame = NSOffsetRect(i.frame, dx, dy);
  [self setNeedsDisplay:YES];
  [doc designSelectionChanged];
  [doc layoutChanged];
}
@end

/* ------------------------------------------------------------------ paper */

@implementation KTPrintView

- (id) initWithDatabase: (KTDatabase *)d layout: (KTLayout *)l records: (NSArray *)r
              printInfo: (NSPrintInfo *)pi
{
  NSSize paper = [pi paperSize];
  BOOL labels = [l.kind isEqualToString:KTLayoutLabels];
  if (labels)
    page = paper;
  else
    page = NSMakeSize(paper.width - [pi leftMargin] - [pi rightMargin],
                      paper.height - [pi topMargin] - [pi bottomMargin]);
  if (labels)
    perPage = MAX(1, l.columns * l.rows);
  else
    perPage = MAX(1, (NSUInteger)floor((page.height + 8) / (l.size.height + 8)));
  NSUInteger pages = MAX(1, ([r count] + perPage - 1) / perPage);
  self = [super initWithFrame:NSMakeRect(0, 0, page.width, page.height * pages)];
  db = d;
  layout = l;
  records = r;
  return self;
}

- (BOOL) isFlipped { return YES; }

- (BOOL) knowsPageRange: (NSRangePointer)range
{
  range->location = 1;
  range->length = MAX(1, ([records count] + perPage - 1) / perPage);
  return YES;
}

- (NSRect) rectForPage: (NSInteger)n
{
  return NSMakeRect(0, (n - 1) * page.height, page.width, page.height);
}

- (NSPoint) originOf: (NSUInteger)k
{
  NSUInteger pageNo = k / perPage, at = k % perPage;
  CGFloat y0 = pageNo * page.height;
  if ([layout.kind isEqualToString:KTLayoutLabels]) {
    NSUInteger c = at % MAX(1, layout.columns), r = at / MAX(1, layout.columns);
    return NSMakePoint(layout.left + c * (layout.size.width + layout.gapX),
                       y0 + layout.top + r * (layout.size.height + layout.gapY));
  }
  return NSMakePoint(MAX(0, (page.width - layout.size.width) / 2), y0 + at * (layout.size.height + 8));
}

- (void) drawRect: (NSRect)dirty
{
  NSUInteger k;
  for (k = 0; k < [records count]; k++) {
    NSPoint o = [self originOf:k];
    NSRect r = NSMakeRect(o.x, o.y, layout.size.width, layout.size.height);
    if (!NSIntersectsRect(r, dirty))
      continue;
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(r);
    for (KTItem *i in layout.items)
      [KTCardView drawItem:i record:[records objectAtIndex:k] database:db origin:o design:NO];
    [NSGraphicsContext restoreGraphicsState];
  }
}
@end
