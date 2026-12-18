/*
  KTDocument.m
*/

#import "KTDocument.h"

#define MM (72.0 / 25.4)

/* the buttons of a modal panel */
@interface KTModal : NSObject
@end
@implementation KTModal
- (void) ok: (id)sender { [NSApp stopModalWithCode:1]; }
- (void) cancel: (id)sender { [NSApp stopModalWithCode:0]; }
@end

static KTModal *modal;

static NSButton *button(NSView *v, NSRect r, NSString *title, id target, SEL action)
{
  NSButton *b = [[NSButton alloc] initWithFrame:r];
  [b setTitle:title];
  [b setTarget:target];
  [b setAction:action];
  [b setBezelStyle:NSRoundedBezelStyle];
  [v addSubview:b];
  return b;
}

static NSTextField *label(NSView *v, NSRect r, NSString *text)
{
  NSTextField *t = [[NSTextField alloc] initWithFrame:r];
  [t setStringValue:text];
  [t setEditable:NO];
  [t setSelectable:NO];
  [t setBezeled:NO];
  [t setDrawsBackground:NO];
  [v addSubview:t];
  return t;
}

static NSTextField *field(NSView *v, NSRect r, NSString *text)
{
  NSTextField *t = [[NSTextField alloc] initWithFrame:r];
  [t setStringValue:text ? text : @""];
  [v addSubview:t];
  return t;
}

/* a modal panel with OK and Cancel; build fills it, returns YES on OK */
static BOOL runPanel(NSString *title, NSSize size, void (^build)(NSView *))
{
  if (!modal)
    modal = [[KTModal alloc] init];
  NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height + 44)
                                          styleMask:NSTitledWindowMask backing:NSBackingStoreBuffered defer:NO];
  [p setTitle:title];
  NSView *c = [p contentView];
  build(c);
  NSButton *ok = button(c, NSMakeRect(size.width - 96, 8, 88, 26), _(@"OK"), modal, @selector(ok:));
  [ok setKeyEquivalent:@"\r"];
  button(c, NSMakeRect(size.width - 190, 8, 88, 26), _(@"Cancel"), modal, @selector(cancel:));
  [p center];
  NSInteger r = [NSApp runModalForWindow:p];
  [p orderOut:nil];
  return r == 1;
}

@implementation KTDocument

- (id) init
{
  self = [super init];
  db = [KTDatabase addressBook];
  found = [NSMutableArray array];
  sortUp = YES;
  return self;
}

- (KTDatabase *) database { return db; }

- (KTLayout *) layout
{
  if (layoutIndex >= [db.layouts count])
    layoutIndex = 0;
  return [db.layouts count] ? [db.layouts objectAtIndex:layoutIndex] : nil;
}

- (NSMutableDictionary *) currentRecord
{
  return (current >= 0 && current < (NSInteger)[found count]) ? [found objectAtIndex:current] : nil;
}

/* ---------------------------------------------------------------- window */

- (void) makeWindowControllers
{
  window = [[NSWindow alloc] initWithContentRect:NSMakeRect(140, 100, 760, 560)
                                       styleMask:NSTitledWindowMask | NSClosableWindowMask
                                                 | NSMiniaturizableWindowMask | NSResizableWindowMask
                                         backing:NSBackingStoreBuffered defer:NO];
  [window setMinSize:NSMakeSize(560, 320)];
  NSView *c = [window contentView];
  NSRect b = [c bounds];
  CGFloat W = b.size.width, H = b.size.height;

  NSView *bar = [[NSView alloc] initWithFrame:NSMakeRect(0, H - 66, W, 66)];
  [bar setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
  [c addSubview:bar];
  modeButtons = [NSMutableArray array];
  NSArray *titles = @[_(@"Browse"), _(@"List"), _(@"Find"), _(@"Layout")];
  SEL actions[] = {@selector(showBrowse:), @selector(showList:), @selector(showFind:), @selector(showDesign:)};
  int k;
  for (k = 0; k < 4; k++) {
    NSButton *m = button(bar, NSMakeRect(6 + k * 78, 36, 76, 26), [titles objectAtIndex:k], self, actions[k]);
    [m setButtonType:NSPushOnPushOffButton];
    [modeButtons addObject:m];
  }
  layoutPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(326, 36, 180, 26) pullsDown:NO];
  [layoutPopup setTarget:self];
  [layoutPopup setAction:@selector(layoutChosen:)];
  [bar addSubview:layoutPopup];
  prevButton = button(bar, NSMakeRect(514, 36, 30, 26), @"◀", self, @selector(previousRecord:));
  nextButton = button(bar, NSMakeRect(546, 36, 30, 26), @"▶", self, @selector(nextRecord:));
  countLabel = label(bar, NSMakeRect(582, 40, 176, 18), @"");

  /* the second row: one bar a mode */
  browseBar = [[NSView alloc] initWithFrame:NSMakeRect(0, 4, W, 28)];
  button(browseBar, NSMakeRect(6, 1, 84, 26), _(@"New Record"), self, @selector(newRecord:));
  button(browseBar, NSMakeRect(92, 1, 60, 26), _(@"Duplicate"), self, @selector(duplicateRecord:));
  button(browseBar, NSMakeRect(154, 1, 60, 26), _(@"Delete"), self, @selector(deleteRecord:));
  button(browseBar, NSMakeRect(216, 1, 84, 26), _(@"Show All"), self, @selector(showAllRecords:));
  button(browseBar, NSMakeRect(302, 1, 84, 26), _(@"Sort..."), self, @selector(sortRecords:));
  label(browseBar, NSMakeRect(394, 5, 74, 18), _(@"Quick find:"));
  quickField = field(browseBar, NSMakeRect(470, 3, 200, 22), @"");
  [quickField setDelegate:self];
  [bar addSubview:browseBar];

  findBar = [[NSView alloc] initWithFrame:NSMakeRect(0, 4, W, 28)];
  NSButton *fb = button(findBar, NSMakeRect(6, 1, 84, 26), _(@"Find"), self, @selector(performFind:));
  [fb setKeyEquivalent:@"\r"];
  button(findBar, NSMakeRect(92, 1, 84, 26), _(@"Cancel"), self, @selector(showBrowse:));
  NSTextField *hint = label(findBar, NSMakeRect(182, 5, W - 186, 18),
                            _(@"Words: all in it   =abc: the same   !abc: not in it   =: empty   *: not empty   >10  10..20  2026/4..2026/6"));
  [hint setFont:[NSFont systemFontOfSize:10]];
  [bar addSubview:findBar];

  designBar = [[NSView alloc] initWithFrame:NSMakeRect(0, 4, W, 28)];
  placePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(6, 1, 128, 26) pullsDown:YES];
  [placePopup setTarget:self];
  [placePopup setAction:@selector(placeField:)];
  [designBar addSubview:placePopup];
  button(designBar, NSMakeRect(136, 1, 58, 26), _(@"Label"), self, @selector(addLabel:));
  button(designBar, NSMakeRect(196, 1, 44, 26), _(@"Box"), self, @selector(addBox:));
  button(designBar, NSMakeRect(242, 1, 44, 26), _(@"Line"), self, @selector(addLine:));
  button(designBar, NSMakeRect(288, 1, 52, 26), _(@"Delete"), self, @selector(deleteItems:));
  sizeField = field(designBar, NSMakeRect(348, 3, 36, 22), @"");
  [sizeField setTarget:self];
  [sizeField setAction:@selector(itemChanged:)];
  label(designBar, NSMakeRect(386, 5, 20, 18), @"pt");
  boldCheck = [[NSButton alloc] initWithFrame:NSMakeRect(408, 3, 56, 22)];
  [boldCheck setButtonType:NSSwitchButton];
  [boldCheck setTitle:_(@"Bold")];
  [boldCheck setTarget:self];
  [boldCheck setAction:@selector(itemChanged:)];
  [designBar addSubview:boldCheck];
  alignPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(466, 1, 72, 26) pullsDown:NO];
  [alignPopup addItemsWithTitles:@[_(@"Left"), _(@"Center"), _(@"Right")]];
  [alignPopup setTarget:self];
  [alignPopup setAction:@selector(itemChanged:)];
  [designBar addSubview:alignPopup];
  borderCheck = [[NSButton alloc] initWithFrame:NSMakeRect(542, 3, 62, 22)];
  [borderCheck setButtonType:NSSwitchButton];
  [borderCheck setTitle:_(@"Frame")];
  [borderCheck setTarget:self];
  [borderCheck setAction:@selector(itemChanged:)];
  [designBar addSubview:borderCheck];
  textField = field(designBar, NSMakeRect(606, 3, W - 612, 22), @"");
  [textField setAutoresizingMask:NSViewWidthSizable];
  [textField setTarget:self];
  [textField setAction:@selector(itemChanged:)];
  [bar addSubview:designBar];

  status = label(c, NSMakeRect(6, 2, W - 12, 18), @"");
  [status setFont:[NSFont systemFontOfSize:11]];
  [status setAutoresizingMask:NSViewWidthSizable];

  scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 22, W, H - 66 - 22)];
  [scroll setHasVerticalScroller:YES];
  [scroll setHasHorizontalScroller:YES];
  [scroll setBorderType:NSBezelBorder];
  [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [c addSubview:scroll];
  card = [[KTCardView alloc] initWithDocument:self];
  table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, W, 200)];
  [table setDataSource:self];
  [table setDelegate:self];
  [table setTarget:self];
  [table setDoubleAction:@selector(openFromList:)];
  [table setAllowsMultipleSelection:NO];

  NSWindowController *wc = [[NSWindowController alloc] initWithWindow:window];
  [self addWindowController:wc];
  if ([found count] == 0 && [db.records count])
    [found setArray:db.records];
  current = [found count] ? 0 : -1;
  [self rebuildLayoutPopup];
  [self rebuildTable];
  [self setMode:KTBrowse];
}

- (void) setStatus: (NSString *)s
{
  [status setStringValue:s ? s : @""];
}

- (void) updateCount
{
  if (mode == KTFind)
    [countLabel setStringValue:_(@"Find mode")];
  else if (mode == KTDesign)
    [countLabel setStringValue:[NSString stringWithFormat:_(@"Layout: %@"), [self layout].name]];
  else if ([found count] == 0)
    [countLabel setStringValue:[NSString stringWithFormat:_(@"No records (of %lu)"), (unsigned long)[db.records count]]];
  else
    [countLabel setStringValue:[NSString stringWithFormat:_(@"%ld / %lu (of %lu)"), (long)current + 1,
                                         (unsigned long)[found count], (unsigned long)[db.records count]]];
  [prevButton setEnabled:mode != KTFind && mode != KTDesign && current > 0];
  [nextButton setEnabled:mode != KTFind && mode != KTDesign && current + 1 < (NSInteger)[found count]];
}

- (void) rebuildLayoutPopup
{
  [layoutPopup removeAllItems];
  for (KTLayout *l in db.layouts)
    [layoutPopup addItemWithTitle:l.name];
  if ([db.layouts count])
    [layoutPopup selectItemAtIndex:layoutIndex];
}

- (void) rebuildPlacePopup
{
  [placePopup removeAllItems];
  [placePopup addItemWithTitle:_(@"Place Field")];
  for (KTField *f in db.fields) {
    [placePopup addItemWithTitle:f.name];
    [[placePopup lastItem] setRepresentedObject:f.uid];
  }
}

/* the card, the list or the find request */
- (void) show
{
  KTLayout *l = [self layout];
  if (mode == KTList) {
    if ([scroll documentView] != table)
      [scroll setDocumentView:table];
    [table reloadData];
    if (current >= 0) {
      [table selectRow:current byExtendingSelection:NO];
      [table scrollRowToVisible:current];
    }
  } else {
    if ([scroll documentView] != card)
      [scroll setDocumentView:card];
    if (mode == KTFind)
      [card showLayout:l record:request mode:KTFind];
    else if (mode == KTDesign)
      [card showLayout:l record:nil mode:KTDesign];
    else
      [card showLayout:l record:[self currentRecord] mode:KTBrowse];
  }
  [self updateCount];
  if (mode == KTBrowse && [found count] == 0)
    [self setStatus:[db.records count] ? _(@"No records are found: Show All shows every record")
                                       : _(@"No records yet: New Record adds one")];
}

- (void) setMode: (int)m
{
  [card commitEditing];
  [window makeFirstResponder:nil];
  mode = m;
  int k;
  for (k = 0; k < 4; k++)
    [[modeButtons objectAtIndex:k] setState:k == m ? NSOnState : NSOffState];
  [browseBar setHidden:!(m == KTBrowse || m == KTList)];
  [findBar setHidden:m != KTFind];
  [designBar setHidden:m != KTDesign];
  [layoutPopup setEnabled:m != KTList];
  [self setStatus:@""];
  if (m == KTFind)
    request = [NSMutableDictionary dictionary];
  if (m == KTDesign) {
    [self rebuildPlacePopup];
    [card selectItems:nil];
  }
  [self show];
  if (m == KTFind) {
    [card focusFirstField];
    [self setStatus:_(@"Type what to find in the fields and press Return")];
  } else if (m == KTDesign) {
    [window makeFirstResponder:card];
    [self setStatus:_(@"Drag the items; the handle at the lower right sizes them; the dark square sizes the card")];
  } else if (m == KTList) {
    [window makeFirstResponder:table];
  }
}

- (void) showBrowse: (id)sender { [self setMode:KTBrowse]; }
- (void) showList: (id)sender { [self setMode:KTList]; }
- (void) showFind: (id)sender { [self setMode:KTFind]; }
- (void) showDesign: (id)sender { [self setMode:KTDesign]; }

- (void) layoutChosen: (id)sender
{
  [card commitEditing];
  layoutIndex = [layoutPopup indexOfSelectedItem];
  if (mode == KTDesign)
    [card selectItems:nil];
  [self show];
}

/* --------------------------------------------------------------- records */

- (void) recordChanged
{
  [self updateChangeCount:NSChangeDone];
}

- (void) goTo: (NSInteger)k
{
  [card commitEditing];
  current = k;
  if (mode != KTBrowse && mode != KTList)
    [self setMode:KTBrowse];
  else
    [self show];
}

- (void) nextRecord: (id)sender
{
  if (current + 1 < (NSInteger)[found count])
    [self goTo:current + 1];
}

- (void) previousRecord: (id)sender
{
  if (current > 0)
    [self goTo:current - 1];
}

- (void) newRecord: (id)sender
{
  [card commitEditing];
  NSMutableDictionary *r = [db newRecord];
  [found addObject:r];
  current = [found count] - 1;
  if (mode != KTBrowse)
    [self setMode:KTBrowse];
  else
    [self show];
  [card focusFirstField];
  [self updateChangeCount:NSChangeDone];
  [self setStatus:_(@"A new record: type in the fields (Tab goes to the next one)")];
}

- (void) duplicateRecord: (id)sender
{
  NSMutableDictionary *r = [self currentRecord];
  if (!r)
    return;
  [card commitEditing];
  NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:r];
  [d setObject:[db newId:@"r"] forKey:@"_id"];
  [db.records insertObject:d atIndex:[db.records indexOfObjectIdenticalTo:r] + 1];
  [found insertObject:d atIndex:current + 1];
  current++;
  [self show];
  [self updateChangeCount:NSChangeDone];
}

- (void) deleteRecord: (id)sender
{
  NSMutableDictionary *r = [self currentRecord];
  if (!r)
    return;
  if (NSRunAlertPanel(_(@"Delete Record"), _(@"Delete this record? It cannot be undone."),
                      _(@"Delete"), _(@"Cancel"), nil) != NSAlertDefaultReturn)
    return;
  [db.records removeObjectIdenticalTo:r];
  [found removeObjectIdenticalTo:r];
  if (current >= (NSInteger)[found count])
    current = (NSInteger)[found count] - 1;
  [self show];
  [self updateChangeCount:NSChangeDone];
}

- (void) showAllRecords: (id)sender
{
  NSMutableDictionary *r = [self currentRecord];
  [found setArray:db.records];
  if (sortField)
    [found setArray:[db sort:found by:sortField ascending:sortUp]];
  NSUInteger k = r ? [found indexOfObjectIdenticalTo:r] : NSNotFound;
  current = k != NSNotFound ? (NSInteger)k : ([found count] ? 0 : -1);
  [quickField setStringValue:@""];
  if (mode != KTBrowse && mode != KTList)
    [self setMode:KTBrowse];
  else
    [self show];
  [self setStatus:[NSString stringWithFormat:_(@"All %lu records"), (unsigned long)[found count]]];
}

- (void) performFind: (id)sender
{
  [card commitEditing];
  NSMutableDictionary *req = [NSMutableDictionary dictionary];
  for (NSString *k in request)
    if ([[[request objectForKey:k] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length])
      [req setObject:[request objectForKey:k] forKey:k];
  if ([req count] == 0) {
    [self showAllRecords:nil];
    return;
  }
  NSArray *r = [db find:req in:db.records];
  if ([r count] == 0) {
    NSRunAlertPanel(_(@"Find"), _(@"No records match."), _(@"OK"), nil, nil);
    return;
  }
  [found setArray:r];
  if (sortField)
    [found setArray:[db sort:found by:sortField ascending:sortUp]];
  current = 0;
  [self setMode:KTBrowse];
  [self setStatus:[NSString stringWithFormat:_(@"%lu records found"), (unsigned long)[found count]]];
}

/* quick find: every word in some field */
- (void) controlTextDidChange: (NSNotification *)n
{
  if ([n object] != quickField)
    return;
  NSString *q = [[[quickField stringValue] precomposedStringWithCompatibilityMapping] lowercaseString];
  NSArray *words = [q componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  NSMutableArray *out = [NSMutableArray array];
  for (NSDictionary *r in db.records) {
    NSMutableString *all = [NSMutableString string];
    for (KTField *f in db.fields)
      if ([r objectForKey:f.uid])
        [all appendFormat:@"%@\n", [r objectForKey:f.uid]];
    NSString *t = [[all precomposedStringWithCompatibilityMapping] lowercaseString];
    BOOL ok = YES;
    for (NSString *w in words)
      if ([w length] && [t rangeOfString:w].location == NSNotFound)
        ok = NO;
    if (ok)
      [out addObject:r];
  }
  [found setArray:sortField ? [db sort:out by:sortField ascending:sortUp] : out];
  current = [found count] ? 0 : -1;
  [self show];
  [self setStatus:[NSString stringWithFormat:_(@"%lu records found"), (unsigned long)[found count]]];
}

- (void) sortRecords: (id)sender
{
  __block NSPopUpButton *which, *order;
  BOOL ok = runPanel(_(@"Sort Records"), NSMakeSize(340, 80), ^(NSView *v) {
      label(v, NSMakeRect(12, 92, 80, 18), _(@"Field:"));
      which = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(96, 88, 230, 26) pullsDown:NO];
      for (KTField *f in db.fields) {
        [which addItemWithTitle:f.name];
        [[which lastItem] setRepresentedObject:f.uid];
        if ([f.uid isEqualToString:sortField])
          [which selectItem:[which lastItem]];
      }
      [v addSubview:which];
      label(v, NSMakeRect(12, 58, 80, 18), _(@"Order:"));
      order = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(96, 54, 230, 26) pullsDown:NO];
      [order addItemsWithTitles:@[_(@"Ascending (A to Z, small to large)"), _(@"Descending")]];
      [order selectItemAtIndex:sortUp ? 0 : 1];
      [v addSubview:order];
    });
  if (!ok || [which selectedItem] == nil)
    return;
  [card commitEditing];
  sortField = [[which selectedItem] representedObject];
  sortUp = [order indexOfSelectedItem] == 0;
  [self applySort];
}

- (void) applySort
{
  NSMutableDictionary *r = [self currentRecord];
  [found setArray:[db sort:found by:sortField ascending:sortUp]];
  NSUInteger k = r ? [found indexOfObjectIdenticalTo:r] : NSNotFound;
  current = k != NSNotFound ? (NSInteger)k : 0;
  [self show];
  KTField *f = [db fieldWithId:sortField];
  [self setStatus:[NSString stringWithFormat:sortUp ? _(@"Sorted by %@") : _(@"Sorted by %@, descending"), f.name]];
}

/* ------------------------------------------------------------------ list */

- (void) rebuildTable
{
  for (NSTableColumn *c in [[table tableColumns] copy])
    [table removeTableColumn:c];
  for (KTField *f in db.fields) {
    NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:f.uid];
    [[c headerCell] setStringValue:f.name];
    CGFloat w = [f.type isEqualToString:KTCheck] ? 50 : [f.type isEqualToString:KTNumber] ? 80
              : [f.type isEqualToString:KTMultiline] ? 200 : 120;
    [c setWidth:w];
    [c setEditable:YES];
    [table addTableColumn:c];
  }
  [table sizeToFit];
  [table reloadData];
}

- (NSInteger) numberOfRowsInTableView: (NSTableView *)t
{
  return t == fieldsTable ? [db.fields count] : [found count];
}

- (id) tableView: (NSTableView *)t objectValueForTableColumn: (NSTableColumn *)c row: (NSInteger)row
{
  if (t == fieldsTable) {
    KTField *f = [db.fields objectAtIndex:row];
    if ([[c identifier] isEqual:@"name"])
      return f.name;
    NSString *type = _([KTField typeTitle:f.type]);
    if ([f.choices count])
      type = [NSString stringWithFormat:@"%@ (%@)", type, [f.choices componentsJoinedByString:@", "]];
    return type;
  }
  KTField *f = [db fieldWithId:[c identifier]];
  NSString *v = [[found objectAtIndex:row] objectForKey:[c identifier]];
  v = KTDisplay(f, v);
  return [[v componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
}

- (void) tableView: (NSTableView *)t setObjectValue: (id)v forTableColumn: (NSTableColumn *)c row: (NSInteger)row
{
  if (t != table)
    return;
  NSMutableDictionary *r = [found objectAtIndex:row];
  NSString *s = [v description];
  if ([s length])
    [r setObject:s forKey:[c identifier]];
  else
    [r removeObjectForKey:[c identifier]];
  [self updateChangeCount:NSChangeDone];
}

- (void) tableViewSelectionDidChange: (NSNotification *)n
{
  if ([n object] == fieldsTable) {
    KTField *f = [self selectedField];
    if (f) {
      [fieldName setStringValue:f.name];
      [fieldType selectItemAtIndex:[[KTField types] indexOfObject:f.type]];
      [fieldChoices setStringValue:[f.choices count] ? [f.choices componentsJoinedByString:@", "] : @""];
    }
    return;
  }
  if ([table selectedRow] >= 0) {
    current = [table selectedRow];
    [self updateCount];
  }
}

- (void) tableView: (NSTableView *)t didClickTableColumn: (NSTableColumn *)c
{
  if (t != table)
    return;
  if ([sortField isEqualToString:[c identifier]])
    sortUp = !sortUp;
  else
    sortField = [c identifier], sortUp = YES;
  [self applySort];
}

- (void) openFromList: (id)sender
{
  if ([table clickedRow] >= 0) {
    current = [table clickedRow];
    [self setMode:KTBrowse];
  }
}

/* ---------------------------------------------------------------- design */

- (void) layoutChanged
{
  [self updateChangeCount:NSChangeDone];
  [card setNeedsDisplay:YES];
}

- (void) designSelectionChanged
{
  NSArray *sel = [card selection];
  KTItem *i = [sel count] ? [sel objectAtIndex:0] : nil;
  BOOL text = i && ([i.kind isEqualToString:KTItemLabel] || [i.kind isEqualToString:KTItemField]);
  [sizeField setEnabled:text];
  [boldCheck setEnabled:text];
  [alignPopup setEnabled:text];
  [borderCheck setEnabled:i && [i.kind isEqualToString:KTItemField]];
  [textField setEnabled:i && [i.kind isEqualToString:KTItemLabel]];
  [sizeField setStringValue:text ? [NSString stringWithFormat:@"%g", i.fontSize] : @""];
  [boldCheck setState:i.bold ? NSOnState : NSOffState];
  [alignPopup selectItemAtIndex:i ? i.align : 0];
  [borderCheck setState:i.border ? NSOnState : NSOffState];
  [textField setStringValue:i && [i.kind isEqualToString:KTItemLabel] ? i.text : @""];
  if ([sel count] == 1) {
    NSRect f = i.frame;
    NSString *what = [i.kind isEqualToString:KTItemField] ? [db fieldWithId:i.fieldId].name
                   : [i.kind isEqualToString:KTItemLabel] ? i.text
                   : [i.kind isEqualToString:KTItemBox] ? _(@"Box") : _(@"Line");
    [self setStatus:[NSString stringWithFormat:_(@"%@: x %.1f  y %.1f  width %.1f  height %.1f mm"), what,
                              f.origin.x / MM, f.origin.y / MM, f.size.width / MM, f.size.height / MM]];
  } else if ([sel count] > 1) {
    [self setStatus:[NSString stringWithFormat:_(@"%lu items selected"), (unsigned long)[sel count]]];
  } else {
    NSSize s = [self layout].size;
    [self setStatus:[NSString stringWithFormat:_(@"Card: %.1f x %.1f mm"), s.width / MM, s.height / MM]];
  }
}

- (void) itemChanged: (id)sender
{
  for (KTItem *i in [card selection]) {
    if (sender == sizeField && [sizeField doubleValue] >= 4)
      i.fontSize = [sizeField doubleValue];
    else if (sender == boldCheck)
      i.bold = [boldCheck state] == NSOnState;
    else if (sender == alignPopup)
      i.align = (int)[alignPopup indexOfSelectedItem];
    else if (sender == borderCheck)
      i.border = [borderCheck state] == NSOnState;
    else if (sender == textField && [i.kind isEqualToString:KTItemLabel])
      i.text = [textField stringValue];
  }
  [self layoutChanged];
  [window makeFirstResponder:card];
}

- (void) editItemText: (KTItem *)i
{
  if ([i.kind isEqualToString:KTItemLabel]) {
    [window makeFirstResponder:textField];
    [textField selectText:nil];
  }
}

/* a new item, below the others */
- (CGFloat) freeY
{
  CGFloat y = 12;
  for (KTItem *i in [self layout].items)
    y = MAX(y, NSMaxY(i.frame) + 6);
  return y;
}

- (void) addItems: (NSArray *)items
{
  KTLayout *l = [self layout];
  for (KTItem *i in items) {
    [l.items addObject:i];
    if (NSMaxY(i.frame) + 8 > l.size.height)
      l.size = NSMakeSize(l.size.width, NSMaxY(i.frame) + 8);
  }
  [card showLayout:l record:nil mode:KTDesign];
  [card selectItems:items];
  [self layoutChanged];
}

static KTItem *newItem(NSString *kind, NSRect r)
{
  KTItem *i = [[KTItem alloc] init];
  i.kind = kind;
  i.frame = r;
  return i;
}

- (void) placeField: (id)sender
{
  NSString *uid = [[placePopup selectedItem] representedObject];
  KTField *f = [db fieldWithId:uid];
  if (!f)
    return;
  CGFloat y = [self freeY];
  KTItem *lab = newItem(KTItemLabel, NSMakeRect(16, y + 2, 80, 20));
  lab.text = f.name;
  lab.fontSize = 11;
  KTItem *fi = newItem(KTItemField, NSMakeRect(100, y, [f.type isEqualToString:KTCheck] ? 22 : 200,
                                               [f.type isEqualToString:KTMultiline] ? 60 : 22));
  fi.fieldId = uid;
  [self addItems:@[lab, fi]];
}

- (void) addLabel: (id)sender
{
  KTItem *i = newItem(KTItemLabel, NSMakeRect(16, [self freeY], 120, 20));
  i.text = _(@"Label");
  [self addItems:@[i]];
  [self editItemText:i];
}

- (void) addBox: (id)sender
{
  [self addItems:@[newItem(KTItemBox, NSMakeRect(16, [self freeY], 160, 60))]];
}

- (void) addLine: (id)sender
{
  [self addItems:@[newItem(KTItemLine, NSMakeRect(16, [self freeY], 200, 4))]];
}

- (void) deleteItems: (id)sender
{
  [card removeSelection];
}

- (void) duplicateItems: (id)sender
{
  NSMutableArray *copies = [NSMutableArray array];
  for (KTItem *i in [card selection]) {
    KTItem *c = [i copy];
    c.frame = NSOffsetRect(i.frame, 10, 10);
    [copies addObject:c];
  }
  if ([copies count])
    [self addItems:copies];
}

- (void) bringToFront: (id)sender
{
  NSArray *sel = [[card selection] copy];
  [[self layout].items removeObjectsInArray:sel];
  [[self layout].items addObjectsFromArray:sel];
  [self layoutChanged];
}

- (void) sendToBack: (id)sender
{
  NSArray *sel = [[card selection] copy];
  [[self layout].items removeObjectsInArray:sel];
  [[self layout].items insertObjects:sel atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, [sel count])]];
  [self layoutChanged];
}

/* a card with every field, one under the other */
- (void) arrangeAllFields: (KTLayout *)l
{
  CGFloat y = 12;
  for (KTField *f in db.fields) {
    KTItem *lab = newItem(KTItemLabel, NSMakeRect(16, y + 2, 90, 20));
    lab.text = f.name;
    lab.fontSize = 11;
    CGFloat h = [f.type isEqualToString:KTMultiline] ? 60 : 22;
    KTItem *fi = newItem(KTItemField, NSMakeRect(110, y, [f.type isEqualToString:KTCheck] ? 22 : 340, h));
    fi.fieldId = f.uid;
    [l.items addObject:lab];
    [l.items addObject:fi];
    y += h + 4;
  }
  l.size = NSMakeSize(470, MAX(120, y + 8));
}

- (void) newLayout: (id)sender
{
  __block NSTextField *name;
  __block NSPopUpButton *kind;
  BOOL ok = runPanel(_(@"New Layout"), NSMakeSize(360, 80), ^(NSView *v) {
      label(v, NSMakeRect(12, 92, 80, 18), _(@"Name:"));
      name = field(v, NSMakeRect(96, 90, 250, 22), _(@"Layout"));
      label(v, NSMakeRect(12, 58, 80, 18), _(@"Kind:"));
      kind = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(96, 54, 250, 26) pullsDown:NO];
      [kind addItemsWithTitles:@[_(@"Card (every field)"), _(@"Card (empty)"), _(@"Labels")]];
      [v addSubview:kind];
    });
  if (!ok || [[name stringValue] length] == 0)
    return;
  KTLayout *l = [[KTLayout alloc] init];
  l.name = [name stringValue];
  NSInteger k = [kind indexOfSelectedItem];
  if (k == 0)
    [self arrangeAllFields:l];
  if (k == 2) {
    l.kind = KTLayoutLabels;
    l.size = NSMakeSize(245, 120);
  }
  [db.layouts addObject:l];
  layoutIndex = [db.layouts count] - 1;
  [self rebuildLayoutPopup];
  [self updateChangeCount:NSChangeDone];
  [self setMode:KTDesign];
}

- (void) renameLayout: (id)sender
{
  KTLayout *l = [self layout];
  __block NSTextField *name;
  BOOL ok = runPanel(_(@"Rename Layout"), NSMakeSize(360, 46), ^(NSView *v) {
      label(v, NSMakeRect(12, 58, 80, 18), _(@"Name:"));
      name = field(v, NSMakeRect(96, 56, 250, 22), l.name);
    });
  if (!ok || [[name stringValue] length] == 0)
    return;
  l.name = [name stringValue];
  [self rebuildLayoutPopup];
  [self updateCount];
  [self updateChangeCount:NSChangeDone];
}

- (void) deleteLayout: (id)sender
{
  if ([db.layouts count] < 2) {
    NSRunAlertPanel(_(@"Delete Layout"), _(@"A file keeps one layout at least."), _(@"OK"), nil, nil);
    return;
  }
  if (NSRunAlertPanel(_(@"Delete Layout"), _(@"Delete the layout %@? The records stay."),
                      _(@"Delete"), _(@"Cancel"), nil, [self layout].name) != NSAlertDefaultReturn)
    return;
  [db.layouts removeObjectAtIndex:layoutIndex];
  layoutIndex = 0;
  [self rebuildLayoutPopup];
  [self show];
  [self updateChangeCount:NSChangeDone];
}

- (void) labelSettings: (id)sender
{
  KTLayout *l = [self layout];
  NSArray *titles = @[_(@"Columns:"), _(@"Rows:"), _(@"Label width (mm):"), _(@"Label height (mm):"),
                      _(@"Top margin (mm):"), _(@"Left margin (mm):"), _(@"Gap across (mm):"), _(@"Gap down (mm):")];
  NSArray *values = @[@(l.columns), @(l.rows), @(l.size.width / MM), @(l.size.height / MM),
                      @(l.top / MM), @(l.left / MM), @(l.gapX / MM), @(l.gapY / MM)];
  NSMutableArray *fields = [NSMutableArray array];
  BOOL ok = runPanel(_(@"Labels on the Page"), NSMakeSize(320, 8 * 28 + 30), ^(NSView *v) {
      label(v, NSMakeRect(12, 44 + 8 * 28, 300, 18), _(@"Printed from the upper left of the paper."));
      NSUInteger k;
      for (k = 0; k < 8; k++) {
        CGFloat y = 44 + (7 - k) * 28;
        label(v, NSMakeRect(12, y + 2, 170, 18), [titles objectAtIndex:k]);
        [fields addObject:field(v, NSMakeRect(186, y, 80, 22),
                                [NSString stringWithFormat:@"%.4g", [[values objectAtIndex:k] doubleValue]])];
      }
    });
  if (!ok)
    return;
  double v[8];
  NSUInteger k;
  for (k = 0; k < 8; k++)
    v[k] = [[fields objectAtIndex:k] doubleValue];
  l.kind = KTLayoutLabels;
  l.columns = MAX(1, (int)v[0]);
  l.rows = MAX(1, (int)v[1]);
  if (v[2] > 5 && v[3] > 5)
    l.size = NSMakeSize(v[2] * MM, v[3] * MM);
  l.top = v[4] * MM, l.left = v[5] * MM, l.gapX = v[6] * MM, l.gapY = v[7] * MM;
  [self show];
  [self updateChangeCount:NSChangeDone];
}

/* ---------------------------------------------------------------- fields */

- (void) defineFields: (id)sender
{
  if (!fieldsPanel) {
    fieldsPanel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 440, 360)
                                             styleMask:NSTitledWindowMask | NSClosableWindowMask
                                               backing:NSBackingStoreBuffered defer:NO];
    [fieldsPanel setTitle:[NSString stringWithFormat:_(@"Fields of %@"), [self displayName]]];
    NSView *v = [fieldsPanel contentView];
    NSScrollView *s = [[NSScrollView alloc] initWithFrame:NSMakeRect(10, 140, 420, 210)];
    [s setHasVerticalScroller:YES];
    [s setBorderType:NSBezelBorder];
    fieldsTable = [[NSTableView alloc] initWithFrame:[[s contentView] bounds]];
    NSTableColumn *c1 = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    [[c1 headerCell] setStringValue:_(@"Field")];
    [c1 setWidth:240];
    [c1 setEditable:NO];
    NSTableColumn *c2 = [[NSTableColumn alloc] initWithIdentifier:@"type"];
    [[c2 headerCell] setStringValue:_(@"Type")];
    [c2 setWidth:150];
    [c2 setEditable:NO];
    [fieldsTable addTableColumn:c1];
    [fieldsTable addTableColumn:c2];
    [fieldsTable setDataSource:self];
    [fieldsTable setDelegate:self];
    [s setDocumentView:fieldsTable];
    [v addSubview:s];
    label(v, NSMakeRect(10, 108, 70, 18), _(@"Name:"));
    fieldName = field(v, NSMakeRect(84, 106, 200, 22), @"");
    fieldType = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(290, 104, 140, 26) pullsDown:NO];
    for (NSString *t in [KTField types])
      [fieldType addItemWithTitle:_([KTField typeTitle:t])];
    [v addSubview:fieldType];
    label(v, NSMakeRect(10, 78, 70, 18), _(@"Choices:"));
    fieldChoices = field(v, NSMakeRect(84, 76, 346, 22), @"");
    NSTextField *h = label(v, NSMakeRect(84, 56, 346, 16), _(@"For Choice: the choices, separated by commas"));
    [h setFont:[NSFont systemFontOfSize:10]];
    button(v, NSMakeRect(10, 14, 70, 26), _(@"Add"), self, @selector(addField:));
    button(v, NSMakeRect(84, 14, 70, 26), _(@"Change"), self, @selector(changeField:));
    button(v, NSMakeRect(158, 14, 70, 26), _(@"Delete"), self, @selector(removeField:));
    button(v, NSMakeRect(250, 14, 86, 26), _(@"Move Up"), self, @selector(moveFieldUp:));
    button(v, NSMakeRect(340, 14, 90, 26), _(@"Move Down"), self, @selector(moveFieldDown:));
    [fieldsPanel center];
  }
  [fieldsTable reloadData];
  [fieldsPanel makeKeyAndOrderFront:nil];
}

- (KTField *) selectedField
{
  NSInteger r = [fieldsTable selectedRow];
  return r >= 0 && r < (NSInteger)[db.fields count] ? [db.fields objectAtIndex:r] : nil;
}

- (NSArray *) choicesOfPanel
{
  NSMutableArray *a = [NSMutableArray array];
  NSString *t = [[fieldChoices stringValue] stringByReplacingOccurrencesOfString:@"、" withString:@","];
  t = [t stringByReplacingOccurrencesOfString:@"，" withString:@","];
  for (NSString *c in [t componentsSeparatedByString:@","]) {
    NSString *x = [c stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([x length])
      [a addObject:x];
  }
  return a;
}

- (void) fieldsChanged
{
  [fieldsTable reloadData];
  [self rebuildTable];
  [self rebuildPlacePopup];
  [self show];
  [self updateChangeCount:NSChangeDone];
}

- (void) addField: (id)sender
{
  NSString *name = [[fieldName stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  if ([name length] == 0 || [db fieldNamed:name]) {
    NSRunAlertPanel(_(@"Fields"), [name length] ? _(@"There is a field of that name.") : _(@"Type the field's name."),
                    _(@"OK"), nil, nil);
    return;
  }
  NSString *type = [[KTField types] objectAtIndex:[fieldType indexOfSelectedItem]];
  KTField *f = [db addFieldNamed:name type:type];
  f.choices = [self choicesOfPanel];
  /* on the cards too */
  for (KTLayout *l in db.layouts) {
    if (![l.kind isEqualToString:KTLayoutCard])
      continue;
    CGFloat y = 12;
    for (KTItem *i in l.items)
      y = MAX(y, NSMaxY(i.frame) + 4);
    KTItem *lab = newItem(KTItemLabel, NSMakeRect(16, y + 2, 80, 20));
    lab.text = name;
    lab.fontSize = 11;
    CGFloat h = [type isEqualToString:KTMultiline] ? 60 : 22;
    KTItem *fi = newItem(KTItemField, NSMakeRect(100, y, [type isEqualToString:KTCheck] ? 22 : 300, h));
    fi.fieldId = f.uid;
    [l.items addObject:lab];
    [l.items addObject:fi];
    if (y + h + 8 > l.size.height)
      l.size = NSMakeSize(l.size.width, y + h + 8);
  }
  [fieldName setStringValue:@""];
  [fieldChoices setStringValue:@""];
  [self fieldsChanged];
  [fieldsTable selectRow:[db.fields count] - 1 byExtendingSelection:NO];
}

- (void) changeField: (id)sender
{
  KTField *f = [self selectedField];
  NSString *name = [[fieldName stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  if (!f || [name length] == 0)
    return;
  KTField *other = [db fieldNamed:name];
  if (other && other != f) {
    NSRunAlertPanel(_(@"Fields"), _(@"There is a field of that name."), _(@"OK"), nil, nil);
    return;
  }
  /* labels that showed the old name follow it */
  for (KTLayout *l in db.layouts)
    for (KTItem *i in l.items)
      if ([i.kind isEqualToString:KTItemLabel] && [i.text isEqualToString:f.name])
        i.text = name;
  f.name = name;
  f.type = [[KTField types] objectAtIndex:[fieldType indexOfSelectedItem]];
  f.choices = [self choicesOfPanel];
  [self fieldsChanged];
}

- (void) removeField: (id)sender
{
  KTField *f = [self selectedField];
  if (!f)
    return;
  if (NSRunAlertPanel(_(@"Fields"), _(@"Delete the field %@ and its data in every record?"),
                      _(@"Delete"), _(@"Cancel"), nil, f.name) != NSAlertDefaultReturn)
    return;
  [db removeField:f];
  [self fieldsChanged];
}

- (void) moveField: (NSInteger)d
{
  KTField *f = [self selectedField];
  if (!f)
    return;
  NSInteger k = [db.fields indexOfObjectIdenticalTo:f], j = k + d;
  if (j < 0 || j >= (NSInteger)[db.fields count])
    return;
  [db.fields exchangeObjectAtIndex:k withObjectAtIndex:j];
  [self fieldsChanged];
  [fieldsTable selectRow:j byExtendingSelection:NO];
}

- (void) moveFieldUp: (id)sender { [self moveField:-1]; }
- (void) moveFieldDown: (id)sender { [self moveField:1]; }

/* ------------------------------------------- the two tables' data source */


/* -------------------------------------------------------------- CSV, print */

- (void) importCSV: (id)sender
{
  NSOpenPanel *p = [NSOpenPanel openPanel];
  [p setTitle:_(@"Import CSV")];
  if ([p runModalForTypes:@[@"csv", @"txt", @"tsv", @"CSV"]] != NSOKButton)
    return;
  NSData *d = [NSData dataWithContentsOfFile:[p filename]];
  NSString *t = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
  if (!t)
    t = [[NSString alloc] initWithData:d encoding:NSShiftJISStringEncoding];
  if (!t) {
    NSRunAlertPanel(_(@"Import CSV"), _(@"Could not read the text (UTF-8 or Shift_JIS)."), _(@"OK"), nil, nil);
    return;
  }
  [card commitEditing];
  NSUInteger n = [db importCSV:t];
  [self rebuildTable];
  [self rebuildPlacePopup];
  [self showAllRecords:nil];
  [self updateChangeCount:NSChangeDone];
  [self setStatus:[NSString stringWithFormat:_(@"%lu records imported; new columns are new fields (place them in Layout)"),
                            (unsigned long)n]];
}

- (void) exportCSV: (id)sender
{
  [card commitEditing];
  NSSavePanel *p = [NSSavePanel savePanel];
  [p setTitle:_(@"Export CSV")];
  [p setAllowedFileTypes:@[@"csv"]];
  NSString *base = [[[self fileName] lastPathComponent] stringByDeletingPathExtension];
  if ([p runModalForDirectory:nil file:[(base ? base : _(@"Records")) stringByAppendingPathExtension:@"csv"]]
      != NSOKButton)
    return;
  /* UTF-8 with its mark: spreadsheets then read it right */
  NSMutableData *d = [NSMutableData dataWithBytes:"\xEF\xBB\xBF" length:3];
  [d appendData:[[db csvOf:found] dataUsingEncoding:NSUTF8StringEncoding]];
  if (![d writeToFile:[p filename] atomically:YES])
    NSRunAlertPanel(_(@"Export CSV"), _(@"Could not write %@."), _(@"OK"), nil, nil, [p filename]);
  else
    [self setStatus:[NSString stringWithFormat:_(@"%lu records exported"), (unsigned long)[found count]]];
}

- (void) printRecords: (NSArray *)records
{
  [card commitEditing];
  KTLayout *l = [self layout];
  NSPrintInfo *pi = [[self printInfo] copy];
  if ([l.kind isEqualToString:KTLayoutLabels]) {
    /* the labels are placed from the edge of the paper */
    [pi setTopMargin:0];
    [pi setBottomMargin:0];
    [pi setLeftMargin:0];
    [pi setRightMargin:0];
  }
  [pi setHorizontalPagination:NSClipPagination];
  [pi setVerticalPagination:NSClipPagination];
  KTPrintView *v = [[KTPrintView alloc] initWithDatabase:db layout:l records:records printInfo:pi];
  /* for tests: -KTPrintToFile /path.ps writes PostScript without the panel */
  NSString *to = [[NSUserDefaults standardUserDefaults] stringForKey:@"KTPrintToFile"];
  if ([to length]) {
    [pi setJobDisposition:NSPrintSaveJob];
    [[pi dictionary] setObject:to forKey:NSPrintSavePath];
  }
  NSPrintOperation *op = [NSPrintOperation printOperationWithView:v printInfo:pi];
  if ([to length])
    [op setShowsPrintPanel:NO];
  [op runOperation];
}

- (void) printDocument: (id)sender
{
  [self printRecords:[found count] ? found : @[]];
}

- (void) printCurrentRecord: (id)sender
{
  if ([self currentRecord])
    [self printRecords:@[[self currentRecord]]];
}

/* ----------------------------------------------------------------- files */

- (NSData *) dataOfType: (NSString *)type error: (NSError **)err
{
  [card commitEditing];
  return [NSPropertyListSerialization dataWithPropertyList:[db propertyList]
                                                    format:NSPropertyListXMLFormat_v1_0 options:0 error:err];
}

- (NSData *) dataRepresentationOfType: (NSString *)type
{
  return [self dataOfType:type error:NULL];
}

- (BOOL) readFromData: (NSData *)data ofType: (NSString *)type error: (NSError **)err
{
  id pl = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:err];
  KTDatabase *d = [KTDatabase databaseWithPropertyList:pl];
  if (!d)
    return NO;
  db = d;
  found = [NSMutableArray arrayWithArray:db.records];
  current = [found count] ? 0 : -1;
  layoutIndex = 0;
  if (window) {
    [self rebuildLayoutPopup];
    [self rebuildTable];
    [self setMode:KTBrowse];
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
  BOOL rec = [self currentRecord] != nil;
  if (a == @selector(deleteRecord:) || a == @selector(duplicateRecord:) || a == @selector(printCurrentRecord:))
    return rec && mode != KTFind && mode != KTDesign;
  if (a == @selector(nextRecord:))
    return mode != KTFind && mode != KTDesign && current + 1 < (NSInteger)[found count];
  if (a == @selector(previousRecord:))
    return mode != KTFind && mode != KTDesign && current > 0;
  if (a == @selector(duplicateItems:) || a == @selector(bringToFront:) || a == @selector(sendToBack:))
    return mode == KTDesign && [[card selection] count] > 0;
  if (a == @selector(performFind:))
    return mode == KTFind;
  if (a == @selector(labelSettings:))
    return [[self layout].kind isEqualToString:KTLayoutLabels];
  return [super validateMenuItem:m];
}
@end
