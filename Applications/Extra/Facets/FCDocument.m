/*
  FCDocument.m
*/

#import "FCDocument.h"
#import "FCWorksheetView.h"
#import "MXSeries.h"
#import "FCChart.h"

/* ---------------------------------------------------------------- formats */

@implementation FCFormat

/* 1234567.891 -> "1,234,567.89" (decimals: -1 automatic, up to 4) */
static NSString *grouped(double d, int decimals, BOOL comma)
{
  NSString *s;
  if (decimals < 0) {
    s = [NSString stringWithFormat:@"%.4f", d];
    while ([s hasSuffix:@"0"])
      s = [s substringToIndex:[s length] - 1];
    if ([s hasSuffix:@"."])
      s = [s substringToIndex:[s length] - 1];
    if ([s isEqualToString:@"-0"])
      s = @"0";
    if (fabs(d) >= 1e15 || (fabs(d) < 1e-4 && d != 0))
      return [NSString stringWithFormat:@"%.6g", d];
  } else {
    s = [NSString stringWithFormat:@"%.*f", decimals, d];
  }
  if (!comma)
    return s;
  NSRange dot = [s rangeOfString:@"."];
  NSString *intPart = dot.location == NSNotFound ? s : [s substringToIndex:dot.location];
  NSString *rest = dot.location == NSNotFound ? @"" : [s substringFromIndex:dot.location];
  BOOL neg = [intPart hasPrefix:@"-"];
  if (neg)
    intPart = [intPart substringFromIndex:1];
  NSMutableString *g = [NSMutableString string];
  NSUInteger i, n = [intPart length];
  for (i = 0; i < n; i++) {
    if (i && (n - i) % 3 == 0)
      [g appendString:@","];
    [g appendFormat:@"%C", [intPart characterAtIndex:i]];
  }
  return [NSString stringWithFormat:@"%@%@%@", neg ? @"-" : @"", g, rest];
}

+ (NSString *) string: (id)v format: (NSDictionary *)f
{
  if (v == nil)
    return @"";
  if ([v isKindOfClass:[NSNumber class]]) {
    double d = [v doubleValue];
    int decimals = f && [f objectForKey:@"decimals"] ? [[f objectForKey:@"decimals"] intValue] : -1;
    BOOL comma = f && [f objectForKey:@"comma"] ? [[f objectForKey:@"comma"] boolValue] : YES;
    if (f && [[f objectForKey:@"percent"] boolValue])
      return [grouped(d * 100, decimals < 0 ? 1 : decimals, comma) stringByAppendingString:@"%"];
    return grouped(d, decimals, comma);
  }
  return [v description];
}
@end

/* --------------------------------------------------------------- document */

@interface FCDocument (Private) <NSTableViewDataSource, NSTableViewDelegate>
@end

/* OK and Cancel of a modal panel */
@interface FCModal : NSObject
@end
@implementation FCModal
- (void) ok: (id)sender { [NSApp stopModalWithCode:1]; }
- (void) cancel: (id)sender { [NSApp stopModalWithCode:0]; }
@end

@implementation FCDocument

- (id) init
{
  self = [super init];
  sheet = [[MXWorksheet alloc] init];
  [sheet setName:_(@"Worksheet 1")];
  MXCategory *a = [sheet addCategoryNamed:_(@"Category A") itemName:_(@"Item A1")];
  MXCategory *b = [sheet addCategoryNamed:_(@"Category B") itemName:_(@"Item B1")];
  rowCats = [NSMutableArray arrayWithObject:a];
  colCats = [NSMutableArray arrayWithObject:b];
  pageCats = [NSMutableArray array];
  pageItems = [NSMapTable strongToStrongObjectsMapTable];
  formats = [NSMutableDictionary dictionary];
  hidden = [NSMutableSet set];
  collapsed = [NSMutableSet set];
  charts = [NSMutableArray array];
  return self;
}

- (MXWorksheet *) sheet { return sheet; }
- (NSArray *) rowCategories { return rowCats; }
- (NSArray *) columnCategories { return colCats; }
- (NSArray *) pageCategories { return pageCats; }

- (MXItem *) pageItemOf: (MXCategory *)c
{
  MXItem *i = [pageItems objectForKey:c];
  if (i == nil || [[c items] indexOfObjectIdenticalTo:i] == NSNotFound) {
    i = [[c items] objectAtIndex:0];
    [pageItems setObject:i forKey:c];
  }
  return i;
}

- (void) setPageItem: (MXItem *)i of: (MXCategory *)c
{
  [pageItems setObject:i forKey:c];
  [view rebuild];
}

- (int) areaOf: (MXCategory *)c
{
  if ([rowCats indexOfObjectIdenticalTo:c] != NSNotFound) return FCRows;
  if ([colCats indexOfObjectIdenticalTo:c] != NSNotFound) return FCColumns;
  return FCPages;
}

static NSNumber *uidOf(MXItem *i)
{
  return [NSNumber numberWithUnsignedInteger:[i uid]];
}

- (BOOL) isCollapsed: (MXItem *)group
{
  return [group isGroup] && [group summaryItem] && [collapsed containsObject:uidOf(group)];
}

- (NSArray *) visibleItemsOf: (MXCategory *)c
{
  NSArray *all = [c items];
  if ([hidden count] == 0 && [collapsed count] == 0)
    return all;
  NSMutableArray *a = [NSMutableArray array];
  for (MXItem *i in all) {
    if ([hidden containsObject:uidOf(i)])
      continue;
    /* the outermost collapsed group above it shows only its summary */
    MXItem *g = [i parent], *top = nil;
    for (; g; g = [g parent])
      if ([self isCollapsed:g])
        top = g;
    if (top && [top summaryItem] != i)
      continue;
    [a addObject:i];
  }
  return [a count] ? a : all;
}

- (BOOL) formulaOverlaps: (MXFormula *)f
{
  if (!overlapping) {
    overlapping = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    NSArray *fs = [sheet formulas];
    if ([fs count] <= 200)
      for (MXFormula *g in fs)
        if (![overlapping containsObject:g])
          for (MXFormula *o in [sheet formulasOverlapping:g]) {
            [overlapping addObject:g];
            [overlapping addObject:o];
          }
  }
  return [overlapping containsObject:f];
}

- (NSMutableArray *) area: (int)a
{
  return a == FCRows ? rowCats : a == FCColumns ? colCats : pageCats;
}

- (void) moveCategory: (MXCategory *)c toArea: (int)area index: (NSUInteger)index
{
  [rowCats removeObjectIdenticalTo:c];
  [colCats removeObjectIdenticalTo:c];
  [pageCats removeObjectIdenticalTo:c];
  NSMutableArray *a = [self area:area];
  [a insertObject:c atIndex:MIN(index, [a count])];
  [self updateChangeCount:NSChangeDone];
  [view rebuild];
}

/* ---------------------------------------------------------------- formats */

- (NSDictionary *) formatOfCell: (MXCell *)cell
{
  for (MXItem *i in cell) {
    NSDictionary *f = [formats objectForKey:[NSString stringWithFormat:@"%lu", (unsigned long)[i uid]]];
    if (f)
      return f;
  }
  return nil;
}

- (void) setFormat: (NSDictionary *)f ofItems: (NSArray *)items
{
  for (MXItem *i in items)
    for (MXItem *leaf in [i leaves]) {
      NSString *k = [NSString stringWithFormat:@"%lu", (unsigned long)[leaf uid]];
      if (f)
        [formats setObject:f forKey:k];
      else
        [formats removeObjectForKey:k];
    }
  [self updateChangeCount:NSChangeDone];
  [view rebuild];
}

/* items of the selection: the selected items, or the items of the selected
   cells' columns (rows if there is one column) */
- (NSArray *) itemsForFormat
{
  if ([[view selectedItems] count])
    return [view selectedItems];
  NSMutableArray *a = [NSMutableArray array];
  NSArray *cats = [colCats count] ? colCats : rowCats;
  for (MXCell *cell in [view selectedCells])
    for (MXItem *i in cell)
      if ([cats indexOfObjectIdenticalTo:[i category]] != NSNotFound && [a indexOfObjectIdenticalTo:i] == NSNotFound)
        [a addObject:i];
  return a;
}

- (void) setNumberFormat: (id)sender
{
  NSDictionary *f = nil;
  switch ([sender tag]) {
  case 1: f = @{@"decimals": @0}; break;
  case 2: f = @{@"decimals": @2}; break;
  case 3: f = @{@"decimals": @0, @"percent": @YES}; break;
  case 4: f = @{@"decimals": @1, @"percent": @YES}; break;
  case 5: f = @{@"decimals": @-1, @"comma": @NO}; break;
  default: f = nil; break;
  }
  NSArray *items = [self itemsForFormat];
  if ([items count] == 0) {
    NSBeep();
    return;
  }
  [self setFormat:f ofItems:items];
}

/* ----------------------------------------------------------------- window */

- (void) makeWindowControllers
{
  NSRect frame = NSMakeRect(120, 120, 760, 520);
  window = [[NSWindow alloc] initWithContentRect:frame
                                       styleMask:NSTitledWindowMask | NSClosableWindowMask
                                                 | NSMiniaturizableWindowMask | NSResizableWindowMask
                                         backing:NSBackingStoreBuffered defer:NO];
  [window setMinSize:NSMakeSize(360, 260)];
  NSView *content = [window contentView];
  NSRect b = [content bounds];

  status = [[NSTextField alloc] initWithFrame:NSMakeRect(4, 2, b.size.width - 8, 18)];
  [status setEditable:NO];
  [status setBezeled:NO];
  [status setDrawsBackground:NO];
  [status setFont:[NSFont systemFontOfSize:11]];
  [status setAutoresizingMask:NSViewWidthSizable];
  [content addSubview:status];

  split = [[NSSplitView alloc] initWithFrame:NSMakeRect(0, 22, b.size.width, b.size.height - 22)];
  [split setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  view = [[FCWorksheetView alloc] initWithFrame:NSMakeRect(0, 0, b.size.width, 360) document:self];

  NSScrollView *fs = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, b.size.width, 130)];
  [fs setHasVerticalScroller:YES];
  [fs setBorderType:NSBezelBorder];
  formulaTable = [[NSTableView alloc] initWithFrame:[[fs contentView] bounds]];
  NSTableColumn *c0 = [[NSTableColumn alloc] initWithIdentifier:@"state"];
  [c0 setWidth:24];
  [c0 setMinWidth:24];
  [c0 setMaxWidth:24];
  [c0 setResizingMask:NSTableColumnNoResizing];
  [c0 setEditable:NO];
  [[c0 headerCell] setStringValue:@""];
  NSTableColumn *c1 = [[NSTableColumn alloc] initWithIdentifier:@"text"];
  [c1 setWidth:b.size.width - 50];
  [c1 setEditable:YES];
  [[c1 headerCell] setStringValue:_(@"Formulas (the later one wins where two compute a cell)")];
  [formulaTable addTableColumn:c0];
  [formulaTable addTableColumn:c1];
  [formulaTable setColumnAutoresizingStyle:NSTableViewLastColumnOnlyAutoresizingStyle];
  [formulaTable setDataSource:(id)self];
  [formulaTable setDelegate:(id)self];
  [formulaTable setAllowsEmptySelection:YES];
  [fs setDocumentView:formulaTable];
  [split addSubview:view];
  [split addSubview:fs];
  [content addSubview:split];

  NSWindowController *wc = [[NSWindowController alloc] initWithWindow:window];
  [wc setShouldCloseDocument:YES];   /* not left open with only its graphs */
  [self addWindowController:wc];
  [window setDelegate:(id)self];
  if (pendingLayout)
    [self applyLayout:pendingLayout];
  [view rebuild];
  [window makeFirstResponder:view];
  [self showStatus:_(@"Select an item name and press Return to add items; drag the tiles to turn the view; = starts a formula")];
  [self openPendingCharts];
}

- (void) windowDidResize: (NSNotification *)n
{
  [view setNeedsDisplay:YES];
}

- (void) showStatus: (NSString *)text
{
  [status setStringValue:text ? text : @""];
  [status setNeedsDisplay:YES];
}

- (void) changed
{
  overlapping = nil;
  [self updateChangeCount:NSChangeDone];
  [sheet invalidate];
  [formulaTable reloadData];
  [view rebuild];
  [charts makeObjectsPerformSelector:@selector(refresh)];
}

- (void) dataChanged
{
  [self updateChangeCount:NSChangeDone];
  [formulaTable reloadData];
  [view rebuild];
  [charts makeObjectsPerformSelector:@selector(refresh)];
}

/* ------------------------------------------------------------------ graphs */

static NSArray *idsOf(NSArray *entries)
{
  NSMutableArray *a = [NSMutableArray array];
  for (NSArray *e in entries) {
    NSMutableArray *ids = [NSMutableArray array];
    for (MXItem *i in e)
      [ids addObject:uidOf(i)];
    [a addObject:ids];
  }
  return a;
}

/* the ids of the items the pages show */
- (NSArray *) pageIds
{
  NSMutableArray *a = [NSMutableArray array];
  for (MXCategory *c in pageCats)
    [a addObject:uidOf([self pageItemOf:c])];
  return a;
}

- (BOOL) graphSelection: (NSArray **)s points: (NSArray **)p
{
  NSArray *se = nil, *pe = nil;
  [view graphSeries:&se points:&pe];
  if ([se count] == 0 || [pe count] == 0) {
    NSBeep();
    [self showStatus:_(@"Select the cells (or the items) to show in a graph first")];
    return NO;
  }
  if ([se count] > 50) {
    NSRunAlertPanel(_(@"Graph"), _(@"A graph shows 50 series at most: select fewer rows or columns."),
                    _(@"OK"), nil, nil);
    return NO;
  }
  *s = idsOf(se);
  *p = idsOf(pe);
  return YES;
}

- (void) newGraph: (id)sender
{
  NSArray *s, *p;
  if (![self graphSelection:&s points:&p])
    return;
  NSUInteger n = 1;
  for (FCChart *c in charts)
    n = MAX(n, [c number] + 1);
  FCChart *c = [[FCChart alloc] initWithDocument:self number:n series:s points:p base:[self pageIds]];
  [charts addObject:c];
  lastChart = c;
  [self updateChangeCount:NSChangeDone];
  [c show];
}

- (FCChart *) targetChart
{
  if (lastChart && [charts indexOfObjectIdenticalTo:lastChart] != NSNotFound)
    return lastChart;
  return [charts lastObject];
}

- (void) replaceGraph: (id)sender
{
  FCChart *c = [self targetChart];
  NSArray *s, *p;
  if (!c || ![self graphSelection:&s points:&p])
    return;
  [c setSeries:s points:p base:[self pageIds]];
  [c show];
}

- (void) addSeriesToGraph: (id)sender
{
  FCChart *c = [self targetChart];
  NSArray *s, *p;
  if (!c || ![self graphSelection:&s points:&p])
    return;
  [c addSeries:s];
  [c show];
}

- (void) chartBecameKey: (id)chart
{
  lastChart = chart;
}

- (void) chartClosed: (id)chart
{
  if (lastChart == chart)
    lastChart = nil;
  [charts removeObjectIdenticalTo:chart];
  if (!closing)
    [self updateChangeCount:NSChangeDone];
}

- (BOOL) isClosing
{
  return closing;
}

- (void) close
{
  closing = YES;
  [super close];
}

- (void) openPendingCharts
{
  for (NSDictionary *pl in pendingCharts)
    if ([pl isKindOfClass:[NSDictionary class]]) {
      FCChart *c = [[FCChart alloc] initWithDocument:self propertyList:pl];
      [charts addObject:c];
      [c show];
    }
  pendingCharts = nil;
  [window makeKeyAndOrderFront:nil];
  /* tests: -FCGraphImages DIR writes each graph as DIR/graph-N.tiff */
  if ([[NSUserDefaults standardUserDefaults] stringForKey:@"FCGraphImages"] && [charts count])
    [self performSelector:@selector(writeGraphImages) withObject:nil afterDelay:2.0];
}

- (void) writeGraphImages
{
  NSString *dir = [[NSUserDefaults standardUserDefaults] stringForKey:@"FCGraphImages"];
  for (FCChart *c in charts)
    [[c picture] writeToFile:[dir stringByAppendingPathComponent:
                                    [NSString stringWithFormat:@"graph-%lu.tiff", (unsigned long)[c number]]]
                  atomically:YES];
}

/* --------------------------------------------------------------- formulas */

- (NSInteger) numberOfRowsInTableView: (NSTableView *)t
{
  return [[sheet formulas] count] + 1;   /* + a line for a new formula */
}

- (id) tableView: (NSTableView *)t objectValueForTableColumn: (NSTableColumn *)c row: (NSInteger)row
{
  NSArray *fs = [sheet formulas];
  if (row >= (NSInteger)[fs count])
    return [[c identifier] isEqual:@"text"] ? @"" : @"";
  MXFormula *f = [fs objectAtIndex:row];
  if ([[c identifier] isEqual:@"state"])
    return [f error] ? @"×" : [self formulaOverlaps:f] ? @"△" : @"○";
  return [f text];
}

- (void) tableView: (NSTableView *)t setObjectValue: (id)v forTableColumn: (NSTableColumn *)c row: (NSInteger)row
{
  NSString *text = [v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  NSArray *fs = [sheet formulas];
  MXFormula *f = nil;
  if (row >= (NSInteger)[fs count]) {
    if ([text length] == 0)
      return;
    f = [sheet addFormula:text];
  } else {
    f = [fs objectAtIndex:row];
    if ([text length] == 0) {
      [sheet removeFormula:f];
      f = nil;
    } else if (![text isEqualToString:[f text]]) {
      [sheet setText:text ofFormula:f];
    }
  }
  [self updateChangeCount:NSChangeDone];
  [sheet invalidate];
  overlapping = nil;
  [formulaTable reloadData];
  if (f) {
    NSUInteger i = [[sheet formulas] indexOfObjectIdenticalTo:f];
    [formulaTable selectRow:i byExtendingSelection:NO];
  }
  [view rebuild];
  [self selectedFormulaChanged];
  [self performSelector:@selector(endFormulaEditing) withObject:nil afterDelay:0];
}

- (void) endFormulaEditing
{
  if ([formulaTable editedRow] >= 0)
    [formulaTable abortEditing];
  [window makeFirstResponder:view];
  [window displayIfNeeded];
}

- (BOOL) tableView: (NSTableView *)t shouldEditTableColumn: (NSTableColumn *)c row: (NSInteger)row
{
  return [[c identifier] isEqual:@"text"];
}

- (void) tableViewSelectionDidChange: (NSNotification *)n
{
  [self selectedFormulaChanged];
}

- (MXFormula *) selectedFormula
{
  NSInteger r = [formulaTable selectedRow];
  if (r < 0 || r >= (NSInteger)[[sheet formulas] count])
    return nil;
  return [[sheet formulas] objectAtIndex:r];
}

- (void) selectedFormulaChanged
{
  MXFormula *f = [self selectedFormula];
  if (f) {
    if ([f error])
      [self showStatus:[NSString stringWithFormat:_(@"Formula error: %@"), [f error]]];
    else if ([self formulaOverlaps:f])
      [self showStatus:[NSString stringWithFormat:_(@"Computes %lu cells (shown in yellow); it overlaps formulas %@ (Worksheet > Resolve Overlaps...)"),
                                 (unsigned long)[f countOfTargets], [self numbersOfFormulas:[sheet formulasOverlapping:f]]]];
    else
      [self showStatus:[NSString stringWithFormat:_(@"Computes %lu cells (shown in yellow)"),
                                 (unsigned long)[f countOfTargets]]];
  }
  [view setNeedsDisplay:YES];
}

/* "2, 5" */
- (NSString *) numbersOfFormulas: (NSArray *)fs
{
  NSMutableArray *a = [NSMutableArray array];
  for (MXFormula *g in fs)
    [a addObject:[NSString stringWithFormat:@"%lu", (unsigned long)[[sheet formulas] indexOfObjectIdenticalTo:g] + 1]];
  return [a componentsJoinedByString:@", "];
}

static NSString *cellName(MXCell *cell, FCDocument *d)
{
  NSMutableArray *names = [NSMutableArray array];
  for (MXItem *i in cell)
    [names addObject:[MXFormula writtenName:[i name]]];
  return [names componentsJoinedByString:@":"];
}

- (void) showFormulasOfCell: (MXCell *)cell
{
  if (!cell)
    return;
  NSArray *fs = [sheet formulasOfCell:cell];
  MXFormula *f = [fs lastObject];
  id v = [sheet valueOfCell:cell];
  NSString *vs = v ? [FCFormat string:v format:[self formatOfCell:cell]] : _(@"(empty)");
  if (f) {
    NSUInteger i = [[sheet formulas] indexOfObjectIdenticalTo:f];
    [formulaTable selectRow:i byExtendingSelection:NO];
    [formulaTable scrollRowToVisible:i];
    if ([fs count] > 1)
      [self showStatus:[NSString stringWithFormat:_(@"%@ = %@ — %lu formulas compute it: the last one (%lu) wins"),
                                 cellName(cell, self), vs, (unsigned long)[fs count], (unsigned long)i + 1]];
    else
      [self showStatus:[NSString stringWithFormat:_(@"%@ = %@ — computed by formula %lu"),
                                 cellName(cell, self), vs, (unsigned long)i + 1]];
  } else {
    [formulaTable deselectAll:nil];
    [self showStatus:[NSString stringWithFormat:_(@"%@ = %@"), cellName(cell, self), vs]];
  }
  [view setNeedsDisplay:YES];
}

- (void) newFormulaWithLeftSide: (NSString *)lhs
{
  NSInteger row = [[sheet formulas] count];
  [window makeFirstResponder:formulaTable];
  [formulaTable reloadData];
  [formulaTable selectRow:row byExtendingSelection:NO];
  [formulaTable editColumn:1 row:row withEvent:nil select:YES];
  NSText *fe = [window fieldEditor:YES forObject:formulaTable];
  if (lhs && fe) {
    [fe setString:[NSString stringWithFormat:@"%@ = ", lhs]];
    [fe setSelectedRange:NSMakeRange([[fe string] length], 0)];
  }
  [self showStatus:_(@"Write the formula with names (Sales - Costs, sum(Jan..Mar), Balance:Month[PREV]) and press Return")];
}

- (void) newFormula: (id)sender
{
  NSString *lhs = nil;
  NSArray *items = [view selectedItems];
  if ([items count])
    lhs = [MXFormula writtenName:[[items objectAtIndex:0] name]];
  else if ([view selectedTile])
    lhs = [MXFormula writtenName:[[view selectedTile] name]];
  else if ([view selectedCell]) {
    /* the cell's row and column items */
    NSMutableArray *names = [NSMutableArray array];
    for (MXItem *i in [view selectedCell])
      if ([pageCats indexOfObjectIdenticalTo:[i category]] == NSNotFound)
        [names addObject:[MXFormula writtenName:[i name]]];
    lhs = [names componentsJoinedByString:@":"];
  }
  [self newFormulaWithLeftSide:lhs];
}

- (void) deleteFormula: (id)sender
{
  MXFormula *f = [self selectedFormula];
  if (!f) {
    NSBeep();
    return;
  }
  [sheet removeFormula:f];
  [self changed];
}

/* the formula to move: earlier (lower priority) or later */
- (void) moveFormula: (id)sender
{
  MXFormula *f = [self selectedFormula];
  if (!f) {
    NSBeep();
    return;
  }
  NSInteger i = [[sheet formulas] indexOfObjectIdenticalTo:f], j = i + ([sender tag] ? 1 : -1);
  if (j < 0 || j >= (NSInteger)[[sheet formulas] count])
    return;
  NSString *t = [f text];
  [sheet removeFormula:f];
  [sheet insertFormula:t atIndex:j];
  [self changed];
  [formulaTable selectRow:j byExtendingSelection:NO];
}

/* ------------------------------------------------------------ the model */

- (NSString *) uniqueName: (NSString *)base in: (MXCategory *)c
{
  NSString *n = base;
  int k = 2;
  while ([[sheet itemsNamed:n] count] || [sheet categoryNamed:n])
    n = [NSString stringWithFormat:@"%@ %d", base, k++];
  (void)c;
  return n;
}

/* the name of an item put after (before) "at" when "at" is in a series
   (1月 → 2月, 2026/12/19 → 2026/12/20); nil: none or the name is taken */
- (NSString *) seriesNameAfter: (MXItem *)at before: (BOOL)before
{
  if (!at || [at isGroup]) return nil;
  NSArray *sib = [([at parent] ? [at parent] : [[at category] root]) children];
  NSUInteger i = [sib indexOfObjectIdenticalTo:at];
  MXItem *other = nil;
  if (!before && i > 0) other = [sib objectAtIndex:i - 1];
  if (before && i + 1 < [sib count]) other = [sib objectAtIndex:i + 1];
  if ([other isGroup]) other = nil;
  /* before: the step from the item after, else one back */
  NSString *n = MXSeriesName([at name], [other name], other || !before ? 1 : -1);
  if (!n || [[at category] itemNamed:n] || [sheet categoryNamed:n]) return nil;
  return n;
}

- (void) addItemAfter: (BOOL)after
{
  NSArray *sel = [view selectedItems];
  MXItem *at = [sel count] ? (after ? [sel lastObject] : [sel objectAtIndex:0]) : nil;
  MXCategory *c = at ? [at category] : [view selectedTile];
  if (!c) {
    NSBeep();
    [self showStatus:_(@"Select an item name (or a tile) first")];
    return;
  }
  if (after && [at isSummary])
    after = NO;   /* the summary stays the last of its group */
  NSString *series = [self seriesNameAfter:at before:!after];
  NSString *base = [NSString stringWithFormat:_(@"%@ item"), [c name]];
  NSString *name = series ? series : [self uniqueName:base in:c];
  MXItem *n = after ? [c addItemNamed:name after:at] : [c addItemNamed:name before:at];
  [self changed];
  if (series) {
    /* the next of a series: selected, so Return again goes on (3月, 4月...) */
    [view selectItem:n];
    [self showStatus:[NSString stringWithFormat:_(@"Added %@ (the series goes on with Return; double-click renames)"), name]];
  } else
    [view editItem:n];
}

/* many items in a series at once (Improv's Create Items) */
- (void) addSeries: (id)sender
{
  NSArray *sel = [view selectedItems];
  MXItem *at = [sel count] ? [sel lastObject] : nil;
  if (!at || [at isGroup] || ![self seriesNameAfter:at before:NO]) {
    NSBeep();
    [self showStatus:_(@"Select an item named in a series (1月, Jan, 月曜日, Q1, 2026, 2026/12/19, 店1...) first")];
    return;
  }

  NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 340, 120)
                                          styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
  [p setTitle:_(@"Add Items in Series")];
  NSView *v = [p contentView];
  NSTextField *l = [[NSTextField alloc] initWithFrame:NSMakeRect(12, 78, 316, 22)];
  [l setStringValue:[NSString stringWithFormat:_(@"Items to add after %@:"), [at name]]];
  [l setEditable:NO]; [l setBezeled:NO]; [l setDrawsBackground:NO]; [l setSelectable:NO];
  [v addSubview:l];
  NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(12, 48, 80, 24)];
  [f setIntegerValue:11];
  [v addSubview:f];
  static id modal;
  if (!modal) modal = [[FCModal alloc] init];
  NSButton *ok = [[NSButton alloc] initWithFrame:NSMakeRect(240, 8, 88, 26)];
  [ok setTitle:_(@"Add")]; [ok setTarget:modal]; [ok setAction:@selector(ok:)];
  [ok setKeyEquivalent:@"\r"];
  [v addSubview:ok];
  NSButton *cancel = [[NSButton alloc] initWithFrame:NSMakeRect(146, 8, 88, 26)];
  [cancel setTitle:_(@"Cancel")]; [cancel setTarget:modal]; [cancel setAction:@selector(cancel:)];
  [v addSubview:cancel];
  [p setInitialFirstResponder:f];
  [p center];
  NSInteger r = [NSApp runModalForWindow:p];
  NSInteger count = [f integerValue];
  [p orderOut:nil];
  if (r != 1) return;
  if (count < 1 || count > 1000) {
    NSBeep();
    [self showStatus:_(@"Give a number from 1 to 1000")];
    return;
  }

  MXCategory *c = [at category];
  MXItem *last = at, *first = nil;
  NSInteger added = 0;
  for (NSInteger k = 0; k < count; k++) {
    NSString *n = [self seriesNameAfter:last before:NO];
    if (!n) break;           /* round (12月 → 1月 is there): stop */
    last = [c addItemNamed:n after:last];
    if (!first) first = last;
    added++;
  }
  [self changed];
  [view selectItem:last];
  [self showStatus:[NSString stringWithFormat:_(@"Added %ld items: %@ .. %@"), (long)added,
                    [first name], [last name]]];
}

- (void) addItem: (id)sender { [self addItemAfter:YES]; }
- (void) addItemBefore: (id)sender { [self addItemAfter:NO]; }

- (void) addCategory: (id)sender
{
  MXCategory *t = [view selectedTile];
  int area = t ? [self areaOf:t] : FCRows;
  NSMutableArray *a = [self area:area];
  NSUInteger index = t ? [a indexOfObjectIdenticalTo:t] + 1 : [a count];
  NSString *name = [self uniqueName:_(@"New Category") in:nil];
  MXCategory *c = [sheet addCategoryNamed:name itemName:[self uniqueName:[name stringByAppendingString:@" 1"] in:nil]];
  [a insertObject:c atIndex:MIN(index, [a count])];
  [self changed];
  [view editCategory:c];
}

- (void) deleteSelection: (id)sender
{
  NSArray *items = [view selectedItems];
  MXCategory *tile = [view selectedTile];
  if ([items count]) {
    MXCategory *c = [[items objectAtIndex:0] category];
    NSUInteger total = 0;
    for (MXItem *i in items)
      total += [[i leaves] count];
    if (total >= [[c items] count]) {
      NSRunAlertPanel(_(@"Delete"), _(@"A category keeps one item at least."), _(@"OK"), nil, nil);
      return;
    }
    NSString *names = [[items valueForKey:@"name"] componentsJoinedByString:@", "];
    if (NSRunAlertPanel(_(@"Delete"), _(@"Delete %@ and the data of its cells?"), _(@"Delete"), _(@"Cancel"), nil,
                        names) != NSAlertDefaultReturn)
      return;
    for (MXItem *i in items) {
      if ([i isSummary])
        for (MXFormula *f in [[sheet formulas] copy])
          if ([MXNameKey([f leftSideText]) isEqualToString:MXNameKey([MXFormula writtenName:[i name]])])
            [sheet removeFormula:f];
      [c removeItem:i];
    }
    [view selectItem:nil];
    [self changed];
  } else if (tile) {
    if ([[sheet categories] count] <= 2) {
      NSRunAlertPanel(_(@"Delete"), _(@"A worksheet keeps two categories at least."), _(@"OK"), nil, nil);
      return;
    }
    MXItem *keep = [self pageItemOf:tile];
    if (NSRunAlertPanel(_(@"Delete"), _(@"Delete the category %@? The data of its item %@ is kept, the rest goes."),
                        _(@"Delete"), _(@"Cancel"), nil, [tile name], [keep name]) != NSAlertDefaultReturn)
      return;
    [rowCats removeObjectIdenticalTo:tile];
    [colCats removeObjectIdenticalTo:tile];
    [pageCats removeObjectIdenticalTo:tile];
    [sheet removeCategory:tile keepItem:keep];
    [view selectTile:nil];
    [self changed];
  } else {
    for (MXCell *cell in [view selectedCells])
      if (![sheet formulaOfCell:cell])
        [sheet setData:nil ofCell:cell];
    [self dataChanged];
  }
}

- (void) groupItems: (id)sender
{
  NSArray *items = [view selectedItems];
  if ([items count] == 0) {
    NSBeep();
    return;
  }
  MXCategory *c = [[items objectAtIndex:0] category];
  MXItem *g = [c groupItems:items named:[self uniqueName:_(@"Group") in:c]];
  if (!g) {
    NSRunAlertPanel(_(@"Group"), _(@"Select adjacent items of the same group."), _(@"OK"), nil, nil);
    return;
  }
  [self changed];
  [view editItem:g];
}

- (void) ungroupItems: (id)sender
{
  NSArray *items = [view selectedItems];
  MXItem *g = [items count] ? [items objectAtIndex:0] : nil;
  if (![g isGroup]) {
    NSBeep();
    return;
  }
  [[g category] ungroup:g];
  [view selectItem:nil];
  [self changed];
}

/* the group whose items are sorted: the selected item's, or the tile's top */
- (MXItem *) parentToSort
{
  NSArray *items = [view selectedItems];
  return [items count] ? [(MXItem *)[items objectAtIndex:0] parent] : [[view selectedTile] root];
}

/* put the children of parent in the order of sorted (the summary last) */
- (void) reorder: (MXItem *)parent as: (NSArray *)sorted
{
  NSMutableArray *order = [NSMutableArray array];
  for (MXItem *it in sorted)
    if (![it isSummary])
      [order addObject:it];
  if ([parent summaryItem])
    [order addObject:[parent summaryItem]];
  NSUInteger i = 0;
  for (MXItem *it in order)
    [[it category] moveItem:it toParent:parent index:i++];
  [self changed];
}

- (void) sortItemsByName: (id)sender
{
  MXItem *parent = [self parentToSort];
  if (!parent) {
    NSBeep();
    [self showStatus:_(@"Select an item name (or a tile) first")];
    return;
  }
  BOOL down = [sender tag] == 1;
  NSArray *sorted = [[parent children] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
      NSComparisonResult r = [[a name] compare:[b name] options:NSNumericSearch | NSCaseInsensitiveSearch];
      return down ? -r : r;
    }];
  [self reorder:parent as:sorted];
}

/* -------------------------------------------------------------- panels */

static NSTextField *label(NSView *v, NSRect r, NSString *text)
{
  NSTextField *l = [[NSTextField alloc] initWithFrame:r];
  [l setStringValue:text];
  [l setEditable:NO]; [l setBezeled:NO]; [l setDrawsBackground:NO]; [l setSelectable:NO];
  [v addSubview:l];
  return l;
}

static NSMatrix *radios(NSView *v, NSRect r, NSArray *titles, NSInteger rows)
{
  NSButtonCell *proto = [[NSButtonCell alloc] init];
  [proto setButtonType:NSRadioButton];
  NSInteger cols = ([titles count] + rows - 1) / rows;
  NSMatrix *m = [[NSMatrix alloc] initWithFrame:r mode:NSRadioModeMatrix prototype:proto
                                   numberOfRows:rows numberOfColumns:cols];
  [m setCellSize:NSMakeSize(r.size.width / cols, r.size.height / rows)];
  NSUInteger i;
  for (i = 0; i < [titles count]; i++)
    [[m cellAtRow:i % rows column:i / rows] setTitle:[titles objectAtIndex:i]];
  for (; i < (NSUInteger)(rows * cols); i++)
    [[m cellAtRow:i % rows column:i / rows] setTransparent:YES];
  [m setAllowsEmptySelection:NO];
  [m selectCellAtRow:0 column:0];
  [[m cellAtRow:0 column:0] setState:NSOnState];
  [v addSubview:m];
  return m;
}

/* the index of the selected radio (rows first) */
static NSInteger chosen(NSMatrix *m)
{
  return [m selectedColumn] * [m numberOfRows] + [m selectedRow];
}

/* a panel of the given size, its OK and Cancel buttons: run it modally */
static NSPanel *panel(NSString *title, NSSize size)
{
  NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                          styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
  [p setTitle:title];
  return p;
}

static BOOL runPanel(NSPanel *p, NSString *okTitle, NSView *first)
{
  static id modal;
  if (!modal) modal = [[FCModal alloc] init];
  NSView *v = [p contentView];
  CGFloat w = [v bounds].size.width;
  NSButton *ok = [[NSButton alloc] initWithFrame:NSMakeRect(w - 100, 8, 88, 26)];
  [ok setTitle:okTitle]; [ok setTarget:modal]; [ok setAction:@selector(ok:)];
  [ok setKeyEquivalent:@"\r"];
  [v addSubview:ok];
  NSButton *cancel = [[NSButton alloc] initWithFrame:NSMakeRect(w - 194, 8, 88, 26)];
  [cancel setTitle:_(@"Cancel")]; [cancel setTarget:modal]; [cancel setAction:@selector(cancel:)];
  [v addSubview:cancel];
  if (first)
    [p setInitialFirstResponder:first];
  [p center];
  NSInteger r = [NSApp runModalForWindow:p];
  [p orderOut:nil];
  return r == 1;
}

/* ------------------------------------------------------- group summary */

/* the group of the selection: a selected group, or the group of a selected item */
- (MXItem *) selectedGroup
{
  NSArray *items = [view selectedItems];
  if ([items count] == 0)
    return nil;
  MXItem *i = [items objectAtIndex:0];
  if ([i isGroup])
    return i;
  return [[i parent] parent] ? [i parent] : nil;
}

- (void) addGroupSummary: (id)sender
{
  MXItem *g = [self selectedGroup];
  if (!g) {
    NSBeep();
    [self showStatus:_(@"Select a group (or an item of a group) first: Group Items makes one")];
    return;
  }
  if ([g summaryItem]) {
    NSRunAlertPanel(_(@"Add Group Summary"), _(@"The group %@ has a summary item: %@."), _(@"OK"), nil, nil,
                    [g name], [[g summaryItem] name]);
    return;
  }
  NSArray *types = [NSArray arrayWithObjects:_(@"Total"), _(@"Average"), _(@"Minimum"), _(@"Maximum"),
                            _(@"Count"), _(@"Standard Deviation"), _(@"Custom"), nil];
  NSArray *functions = [NSArray arrayWithObjects:@"groupsum", @"groupavg", @"groupmin", @"groupmax",
                                @"groupcount", @"groupstd", @"", nil];
  NSPanel *p = panel(_(@"Add Group Summary"), NSMakeSize(360, 230));
  NSView *v = [p contentView];
  label(v, NSMakeRect(12, 190, 336, 22), [NSString stringWithFormat:_(@"Summary item of %@:"), [g name]]);
  NSMatrix *m = radios(v, NSMakeRect(24, 48, 320, 136), types, 4);
  if (!runPanel(p, _(@"Add"), m))
    return;
  NSInteger t = chosen(m);
  if (t < 0 || t >= (NSInteger)[types count])
    return;
  MXCategory *c = [g category];
  NSString *base = [types objectAtIndex:t];
  NSString *name = base;
  if ([[sheet itemsNamed:name] count] || [sheet categoryNamed:name])
    name = [self uniqueName:[NSString stringWithFormat:@"%@ %@", [g name], base] in:c];
  MXItem *s = [c addItemNamed:name after:[[g children] lastObject]];
  [s setSummary:YES];
  NSString *lhs = [MXFormula writtenName:name];
  NSString *fn = [functions objectAtIndex:t];
  if ([fn length]) {
    [sheet addFormula:[NSString stringWithFormat:@"%@ = %@(%@)", lhs, fn, [MXFormula writtenName:[g name]]]];
    [self changed];
    [view selectItem:s];
    [self showStatus:[NSString stringWithFormat:_(@"Added %@: View > Collapse Group shows only it"), name]];
  } else {
    [self changed];
    [view selectItem:s];
    [self newFormulaWithLeftSide:lhs];
  }
}

/* ------------------------------------------------------------- view menu */

- (void) hideSelection: (id)sender
{
  NSArray *items = [view selectedItems];
  if ([items count] == 0) {
    NSBeep();
    [self showStatus:_(@"Select item names to hide first")];
    return;
  }
  MXCategory *c = [[items objectAtIndex:0] category];
  NSMutableSet *h = [hidden mutableCopy];
  for (MXItem *i in items)
    for (MXItem *leaf in [i leaves])
      [h addObject:uidOf(leaf)];
  NSUInteger shown = 0;
  for (MXItem *i in [c items])
    if (![h containsObject:uidOf(i)])
      shown++;
  if (shown == 0) {
    NSRunAlertPanel(_(@"Hide Selection"), _(@"A category shows one item at least."), _(@"OK"), nil, nil);
    return;
  }
  hidden = h;
  [view selectItem:nil];
  [self updateChangeCount:NSChangeDone];
  [view rebuild];
  [self showStatus:_(@"Hidden in this view only (the formulas still use them): View > Show All shows them")];
}

- (void) showAll: (id)sender
{
  [hidden removeAllObjects];
  [self updateChangeCount:NSChangeDone];
  [view rebuild];
}

- (void) collapseGroup: (id)sender
{
  MXItem *g = [self selectedGroup];
  if (!g) {
    NSBeep();
    [self showStatus:_(@"Select a group first")];
    return;
  }
  if (![g summaryItem]) {
    NSRunAlertPanel(_(@"Collapse Group"), _(@"A group is collapsed to its summary item: add one first (Worksheet > Add Group Summary...)."),
                    _(@"OK"), nil, nil);
    return;
  }
  [collapsed addObject:uidOf(g)];
  [view selectItem:g];
  [self updateChangeCount:NSChangeDone];
  [view rebuild];
}

- (void) expandGroup: (id)sender
{
  MXItem *g = [self selectedGroup];
  if (!g) {
    NSBeep();
    return;
  }
  for (; g; g = [g parent])
    [collapsed removeObject:uidOf(g)];
  [self updateChangeCount:NSChangeDone];
  [view rebuild];
}

- (void) swapRowsAndColumns: (id)sender
{
  NSMutableArray *r = rowCats;
  rowCats = colCats;
  colCats = r;
  [self updateChangeCount:NSChangeDone];
  [view rebuild];
}

/* -------------------------------------------------------------- data fill */

- (void) dataFill: (id)sender
{
  NSArray *cells = [view selectedCells];
  if ([cells count] < 1) {
    NSBeep();
    [self showStatus:_(@"Select the cells to fill first")];
    return;
  }
  NSPanel *p = panel(_(@"Data Fill"), NSMakeSize(380, 210));
  NSView *v = [p contentView];
  label(v, NSMakeRect(12, 172, 80, 22), _(@"Fill"));
  NSMatrix *dir = radios(v, NSMakeRect(96, 172, 270, 22), @[_(@"By Row"), _(@"By Column")], 1);
  label(v, NSMakeRect(12, 142, 80, 22), _(@"Values"));
  NSMatrix *kind = radios(v, NSMakeRect(96, 142, 270, 22), @[_(@"Linear"), _(@"Geometric")], 1);
  label(v, NSMakeRect(12, 108, 80, 22), _(@"Start:"));
  NSTextField *start = [[NSTextField alloc] initWithFrame:NSMakeRect(96, 108, 120, 24)];
  id first = [sheet dataOfCell:[cells objectAtIndex:0]];
  [start setStringValue:[first isKindOfClass:[NSNumber class]] ? [first stringValue] : @"1"];
  [v addSubview:start];
  label(v, NSMakeRect(12, 78, 80, 22), _(@"Step:"));
  NSTextField *step = [[NSTextField alloc] initWithFrame:NSMakeRect(96, 78, 120, 24)];
  [step setStringValue:@"1"];
  [v addSubview:step];
  label(v, NSMakeRect(12, 48, 80, 22), _(@"End:"));
  NSTextField *end = [[NSTextField alloc] initWithFrame:NSMakeRect(96, 48, 120, 24)];
  [end setStringValue:@""];
  [v addSubview:end];
  label(v, NSMakeRect(222, 48, 150, 22), _(@"(empty: no end)"));
  [start setNextKeyView:step];
  [step setNextKeyView:end];
  [end setNextKeyView:start];
  if (!runPanel(p, _(@"Fill"), start))
    return;
  double x = [start doubleValue], d = [step doubleValue];
  BOOL hasEnd = [[[end stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length] > 0;
  double e = [end doubleValue];
  BOOL geometric = chosen(kind) == 1;
  /* the cells come row by row; by column: column by column */
  NSArray *order = cells;
  if (chosen(dir) == 1) {
    NSUInteger nr = 0, nc = 0;
    [view selectedRows:&nr columns:&nc];
    NSMutableArray *o = [NSMutableArray array];
    NSUInteger r, c;
    for (c = 0; c < nc; c++)
      for (r = 0; r < nr; r++)
        [o addObject:[cells objectAtIndex:r * nc + c]];
    order = o;
  }
  NSUInteger filled = 0, skipped = 0;
  for (MXCell *cell in order) {
    if (hasEnd && ((d >= 0 && !geometric && x > e + 1e-9) || (d < 0 && !geometric && x < e - 1e-9)
                   || (geometric && fabs(x) > fabs(e) + 1e-9)))
      break;
    if ([sheet formulaOfCell:cell]) {
      skipped++;
      continue;
    }
    [sheet setData:[NSNumber numberWithDouble:x] ofCell:cell];
    filled++;
    x = geometric ? x * d : x + d;
  }
  [self dataChanged];
  [sheet invalidate];
  [view rebuild];
  if (skipped)
    [self showStatus:[NSString stringWithFormat:_(@"Filled %lu cells (%lu calculated cells left as they are)"),
                      (unsigned long)filled, (unsigned long)skipped]];
  else
    [self showStatus:[NSString stringWithFormat:_(@"Filled %lu cells"), (unsigned long)filled]];
}

/* --------------------------------------------------------- sort by values */

static int valueRank(id v)
{
  if ([v isKindOfClass:[NSNumber class]]) return 0;
  if ([v isKindOfClass:[NSString class]]) return 1;
  return 2;   /* empty, errors: last */
}

- (void) sortItems: (id)sender
{
  MXItem *parent = [self parentToSort];
  if (!parent) {
    NSBeep();
    [self showStatus:_(@"Select an item name (or a tile) first")];
    return;
  }
  MXCategory *c = [parent category];
  int area = [self areaOf:c];
  NSArray *keys = area == FCPages ? nil : [view entryNamesAcross:area];
  if ([keys count] == 0) {
    NSRunAlertPanel(_(@"Sort Items"), _(@"Put the category in the rows or the columns to sort its items by values."),
                    _(@"OK"), nil, nil);
    return;
  }
  NSPanel *p = panel(_(@"Sort Items"), NSMakeSize(380, 170));
  NSView *v = [p contentView];
  label(v, NSMakeRect(12, 130, 356, 22), [NSString stringWithFormat:_(@"Sort the items of %@ by the values of:"),
                                          [parent parent] ? [parent name] : [c name]]);
  NSPopUpButton *key = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(24, 100, 330, 24) pullsDown:NO];
  [key addItemsWithTitles:keys];
  NSInteger cur = [view selectedEntryAcross:area];
  if (cur >= 0 && cur < (NSInteger)[keys count])
    [key selectItemAtIndex:cur];
  [v addSubview:key];
  NSMatrix *order = radios(v, NSMakeRect(24, 48, 330, 44), @[_(@"Ascending (small to large)"), _(@"Descending (large to small)")], 2);
  if (!runPanel(p, _(@"Sort"), key))
    return;
  NSInteger k = [key indexOfSelectedItem];
  BOOL down = chosen(order) == 1;
  NSMutableDictionary *vals = [NSMutableDictionary dictionary];
  for (MXItem *i in [parent children]) {
    id val = [i isGroup] ? nil : [view valueOfItem:i across:area entry:k];
    if (val)
      [vals setObject:val forKey:uidOf(i)];
  }
  NSArray *sorted = [[parent children] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
      id va = [vals objectForKey:uidOf(a)], vb = [vals objectForKey:uidOf(b)];
      int ra = valueRank(va), rb = valueRank(vb);
      if (ra != rb)
        return ra < rb ? NSOrderedAscending : NSOrderedDescending;
      NSComparisonResult r = NSOrderedSame;
      if (ra == 0)
        r = [va compare:vb];
      else if (ra == 1)
        r = [va compare:vb options:NSNumericSearch | NSCaseInsensitiveSearch];
      return down ? -r : r;
    }];
  [self reorder:parent as:sorted];
  [self showStatus:[NSString stringWithFormat:_(@"Sorted by %@"), [keys objectAtIndex:k]]];
}

/* ------------------------------------------------------ check, overlaps */

- (void) checkFormula: (id)sender
{
  [sheet invalidate];
  overlapping = nil;
  for (MXFormula *f in [sheet formulas])
    [f invalidate];
  [formulaTable reloadData];
  NSUInteger errors = 0, overlaps = 0;
  for (MXFormula *f in [sheet formulas]) {
    if ([f error]) errors++;
    else if ([self formulaOverlaps:f]) overlaps++;
  }
  [view rebuild];
  if ([self selectedFormula])
    [self selectedFormulaChanged];
  else if (errors || overlaps)
    [self showStatus:[NSString stringWithFormat:_(@"%lu formulas: %lu with errors (×), %lu overlapping (△)"),
                      (unsigned long)[[sheet formulas] count], (unsigned long)errors, (unsigned long)overlaps]];
  else
    [self showStatus:[NSString stringWithFormat:_(@"%lu formulas: all fine"), (unsigned long)[[sheet formulas] count]]];
}

/* the cells two formulas both compute, written as one reference: the
   wider left side first, so that the narrower one's names win where both
   name an item of the same category */
- (NSString *) overlapOf: (MXFormula *)f and: (MXFormula *)g
{
  BOOL fWider = [f countOfTargets] >= [g countOfTargets];
  NSString *a = [(fWider ? f : g) leftSideText], *b = [(fWider ? g : f) leftSideText];
  return [NSString stringWithFormat:@"%@:%@", a, b];
}

- (void) resolveOverlaps: (id)sender
{
  MXFormula *f = [self selectedFormula];
  if (!f) {
    for (MXFormula *g in [sheet formulas])
      if ([self formulaOverlaps:g]) {
        f = g;
        break;
      }
  }
  NSArray *others = f ? [sheet formulasOverlapping:f] : nil;
  if ([others count] == 0) {
    [self showStatus:f ? _(@"The formula overlaps no other formula") : _(@"No formulas overlap")];
    return;
  }
  NSUInteger n = [[sheet formulas] indexOfObjectIdenticalTo:f] + 1;
  [formulaTable selectRow:n - 1 byExtendingSelection:NO];
  NSString *nums = [self numbersOfFormulas:others];
  NSInteger r = NSRunAlertPanel(_(@"Formula Overlap"),
                                _(@"Formula %lu overlaps with formulas %@. Which formula(s) should calculate the overlapped cells? (SKIP clauses are added to the formulas that give way.)"),
                                [NSString stringWithFormat:_(@"Use formula %lu"), (unsigned long)n],
                                _(@"Cancel"), _(@"Use other formulas"), (unsigned long)n, nums);
  if (r == NSAlertAlternateReturn || r == NSAlertErrorReturn)
    return;
  NSArray *texts = [[sheet formulas] valueForKey:@"text"];
  if (r == NSAlertDefaultReturn) {
    for (MXFormula *g in others)
      [sheet setText:[g textAddingSkip:[self overlapOf:f and:g]] ofFormula:g];
  } else {
    NSString *t = [f text];
    for (MXFormula *g in others)
      t = [[[MXFormula alloc] initWithText:t sheet:sheet] textAddingSkip:[self overlapOf:f and:g]];
    [sheet setText:t ofFormula:f];
  }
  overlapping = nil;
  /* a SKIP that did not parse: back to the texts before */
  for (MXFormula *g in [sheet formulas])
    if ([g error] && ![[texts objectAtIndex:[[sheet formulas] indexOfObjectIdenticalTo:g]] isEqual:[g text]]) {
      NSUInteger i = 0;
      for (MXFormula *h in [sheet formulas])
        [sheet setText:[texts objectAtIndex:i++] ofFormula:h];
      [self changed];
      NSRunAlertPanel(_(@"Formula Overlap"), _(@"The overlap could not be written as a SKIP clause; change the formulas by hand."),
                      _(@"OK"), nil, nil);
      return;
    }
  [self changed];
  [formulaTable selectRow:n - 1 byExtendingSelection:NO];
  if ([self formulaOverlaps:f])
    [self showStatus:_(@"Some cells still overlap: the later formula computes them")];
  else
    [self showStatus:_(@"The overlap is resolved: see the SKIP clauses")];
}

- (void) recalculate: (id)sender
{
  [sheet invalidate];
  [view rebuild];
}

/* ------------------------------------------------------------- text, print */

- (void) exportText: (id)sender
{
  NSSavePanel *p = [NSSavePanel savePanel];
  [p setTitle:_(@"Export as Text")];
  [p setAllowedFileTypes:[NSArray arrayWithObjects:@"csv", @"txt", @"tsv", nil]];
  NSString *base = [[[self fileName] lastPathComponent] stringByDeletingPathExtension];
  if ([p runModalForDirectory:nil file:[(base ? base : _(@"Worksheet")) stringByAppendingPathExtension:@"csv"]]
      != NSOKButton)
    return;
  NSString *path = [p filename];
  NSString *t = [view tableText:NO];
  if ([[path pathExtension] isEqualToString:@"csv"]) {
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *line in [t componentsSeparatedByString:@"\n"]) {
      NSMutableArray *fields = [NSMutableArray array];
      for (NSString *__strong f in [line componentsSeparatedByString:@"\t"]) {
        if ([f rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@",\"\n"]].location != NSNotFound)
          f = [NSString stringWithFormat:@"\"%@\"", [f stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""]];
        [fields addObject:f];
      }
      [lines addObject:[fields componentsJoinedByString:@","]];
    }
    t = [lines componentsJoinedByString:@"\r\n"];
  }
  if (![t writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL])
    NSRunAlertPanel(_(@"Export"), _(@"Could not write %@."), _(@"OK"), nil, nil, path);
}

- (void) printDocument: (id)sender
{
  /* the whole table, not only what the window shows */
  FCWorksheetView *pv = [[FCWorksheetView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400) document:self];
  [pv rebuild];
  NSSize full = [pv fullSize];
  [pv setFrame:NSMakeRect(0, 0, full.width, full.height)];
  [pv rebuild];
  [pv setPrinting:YES];
  NSPrintOperation *op = [NSPrintOperation printOperationWithView:pv printInfo:[self printInfo]];
  [op runOperation];
}

/* ----------------------------------------------------------------- files */

- (NSDictionary *) layoutPlist
{
  NSMutableDictionary *pages = [NSMutableDictionary dictionary];
  for (MXCategory *c in pageCats)
    [pages setObject:[[self pageItemOf:c] name] forKey:[c name]];
  return [NSDictionary dictionaryWithObjectsAndKeys:
                         [rowCats valueForKey:@"name"], @"rows",
                       [colCats valueForKey:@"name"], @"columns",
                       [pageCats valueForKey:@"name"], @"pages",
                       pages, @"pageItems",
                       [hidden allObjects], @"hidden",
                       [collapsed allObjects], @"collapsed", nil];
}

- (void) applyLayout: (NSDictionary *)l
{
  [rowCats removeAllObjects];
  [colCats removeAllObjects];
  [pageCats removeAllObjects];
  for (NSString *n in [l objectForKey:@"rows"])
    if ([sheet categoryNamed:n]) [rowCats addObject:[sheet categoryNamed:n]];
  for (NSString *n in [l objectForKey:@"columns"])
    if ([sheet categoryNamed:n]) [colCats addObject:[sheet categoryNamed:n]];
  for (NSString *n in [l objectForKey:@"pages"])
    if ([sheet categoryNamed:n]) [pageCats addObject:[sheet categoryNamed:n]];
  /* categories not placed: in the pages */
  for (MXCategory *c in [sheet categories])
    if ([self areaOf:c] == FCPages && [pageCats indexOfObjectIdenticalTo:c] == NSNotFound)
      [pageCats addObject:c];
  NSDictionary *pi = [l objectForKey:@"pageItems"];
  for (NSString *n in pi) {
    MXCategory *c = [sheet categoryNamed:n];
    MXItem *i = [c itemNamed:[pi objectForKey:n]];
    if (c && i)
      [pageItems setObject:i forKey:c];
  }
  hidden = [NSMutableSet setWithArray:[l objectForKey:@"hidden"] ? [l objectForKey:@"hidden"] : @[]];
  collapsed = [NSMutableSet setWithArray:[l objectForKey:@"collapsed"] ? [l objectForKey:@"collapsed"] : @[]];
  pendingLayout = nil;
}

- (NSData *) dataOfType: (NSString *)type error: (NSError **)err
{
  NSDictionary *pl = [NSDictionary dictionaryWithObjectsAndKeys:
                                     @"Facets", @"application", @1, @"version",
                                   [sheet propertyList], @"worksheet",
                                   [self layoutPlist], @"layout",
                                   formats, @"formats",
                                   [charts valueForKey:@"propertyList"], @"graphs", nil];
  return [NSPropertyListSerialization dataWithPropertyList:pl format:NSPropertyListXMLFormat_v1_0
                                                   options:0 error:err];
}

- (NSData *) dataRepresentationOfType: (NSString *)type
{
  return [self dataOfType:type error:NULL];
}

- (BOOL) readFromData: (NSData *)data ofType: (NSString *)type error: (NSError **)err
{
  NSDictionary *pl = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:err];
  if (![pl isKindOfClass:[NSDictionary class]] || ![pl objectForKey:@"worksheet"])
    return NO;
  sheet = [MXWorksheet worksheetWithPropertyList:[pl objectForKey:@"worksheet"]];
  formats = [NSMutableDictionary dictionaryWithDictionary:[pl objectForKey:@"formats"]];
  pageItems = [NSMapTable strongToStrongObjectsMapTable];
  rowCats = [NSMutableArray array];
  colCats = [NSMutableArray array];
  pageCats = [NSMutableArray array];
  overlapping = nil;
  [self applyLayout:[pl objectForKey:@"layout"]];
  pendingCharts = [pl objectForKey:@"graphs"];
  if (view) {
    /* Revert: the graphs as they were saved */
    closing = YES;
    for (FCChart *c in [charts copy])
      [c close];
    closing = NO;
    [charts removeAllObjects];
    [formulaTable reloadData];
    [view rebuild];
    [self openPendingCharts];
  }
  return YES;
}

- (BOOL) loadDataRepresentation: (NSData *)data ofType: (NSString *)type
{
  return [self readFromData:data ofType:type error:NULL];
}

- (BOOL) validateMenuItem: (NSMenuItem *)m
{
  SEL a = [m action];
  if (a == @selector(deleteFormula:) || a == @selector(moveFormula:))
    return [self selectedFormula] != nil;
  if (a == @selector(ungroupItems:))
    return [[view selectedItems] count] == 1 && [[[view selectedItems] objectAtIndex:0] isGroup];
  if (a == @selector(groupItems:) || a == @selector(hideSelection:))
    return [[view selectedItems] count] > 0;
  if (a == @selector(addGroupSummary:))
    return [self selectedGroup] != nil && [[self selectedGroup] summaryItem] == nil;
  if (a == @selector(collapseGroup:))
    return [self selectedGroup] != nil && ![self isCollapsed:[self selectedGroup]];
  if (a == @selector(expandGroup:)) {
    for (MXItem *g = [self selectedGroup]; g; g = [g parent])
      if ([self isCollapsed:g])
        return YES;
    return NO;
  }
  if (a == @selector(replaceGraph:) || a == @selector(addSeriesToGraph:))
    return [self targetChart] != nil;
  if (a == @selector(showAll:))
    return [hidden count] > 0;
  if (a == @selector(dataFill:))
    return [[view selectedCells] count] > 0;
  if (a == @selector(sortItems:) || a == @selector(sortItemsByName:))
    return [self parentToSort] != nil;
  return [super validateMenuItem:m];
}
@end
