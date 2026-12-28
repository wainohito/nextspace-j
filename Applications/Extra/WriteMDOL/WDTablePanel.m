/*
  WDTablePanel.m
  WriteMDOL: a Markdown table as a grid to type in.  See WDTablePanel.h.
*/

#import "WDTablePanel.h"
#import "WDStyler.h"

@interface WDTablePanel ()
- (void) at: (NSUInteger)row : (NSUInteger)column;
- (void) leave: (NSUInteger)row : (NSUInteger)column by: (int)movement;
@end

@interface WDGrid : NSView
@end
@implementation WDGrid
- (BOOL) isFlipped { return YES; }
@end

@interface WDGridCell : NSTextField
@property NSUInteger row, column;
@end
@implementation WDGridCell
- (BOOL) becomeFirstResponder
{
  BOOL ok = [super becomeFirstResponder];
  if (ok) [(WDTablePanel *)[self window] at:_row :_column];
  return ok;
}
- (void) mouseDown: (NSEvent *)e
{
  [(WDTablePanel *)[self window] at:_row :_column];
  [super mouseDown:e];
}
/* Return goes down, Tab to the next one; the panel knows which that is */
- (void) textDidEndEditing: (NSNotification *)x
{
  int m = [[x userInfo][@"NSTextMovement"] intValue];
  WDTablePanel *p = (WDTablePanel *)[self window];
  NSUInteger r = _row, c = _column;
  [super textDidEndEditing:[NSNotification notificationWithName:[x name] object:[x object]
                                                       userInfo:@{@"NSTextMovement": @(NSIllegalTextMovement)}]];
  if (m == NSReturnTextMovement || m == NSTabTextMovement || m == NSBacktabTextMovement) [p leave:r :c by:m];
}
@end

@implementation WDTablePanel
{
  NSMutableArray *rows, *alignments;   /* strings, numbers */
  NSMutableArray *fields;              /* the same as rows */
  NSScrollView *scroll;
  NSUInteger row, column;              /* where the insertion point is */
}

static NSButton *button(NSView *v, CGFloat *x, CGFloat y, CGFloat w, NSString *t, id target, SEL a)
{
  NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(*x, y, w, 24)];
  [b setTitle:_(t)];
  [b setTarget:target];
  [b setAction:a];
  [b setRefusesFirstResponder:YES];
  [v addSubview:b];
  *x += w + 4;
  return b;
}

- (id) initWithRows: (NSArray *)rs alignments: (NSArray *)a
{
  CGFloat w = 620, h = 360, x = 12;
  if (!(self = [super initWithContentRect:NSMakeRect(0, 0, w, h) styleMask:NSTitledWindowMask | NSResizableWindowMask
                                  backing:NSBackingStoreBuffered defer:YES])) return nil;
  [self setReleasedWhenClosed:NO];
  [self setTitle:_(@"Table")];
  [self setMinSize:NSMakeSize(560, 240)];
  rows = [NSMutableArray array];
  for (NSArray *r in rs) [rows addObject:[r mutableCopy]];
  alignments = [a mutableCopy];
  NSView *cv = [self contentView];
  button(cv, &x, h - 34, 84, @"Add Row", self, @selector(addRow:));
  button(cv, &x, h - 34, 84, @"Delete Row", self, @selector(removeRow:));
  x += 8;
  button(cv, &x, h - 34, 84, @"Add Column", self, @selector(addColumn:));
  button(cv, &x, h - 34, 84, @"Delete Column", self, @selector(removeColumn:));
  x += 8;
  [button(cv, &x, h - 34, 60, @"Left", self, @selector(align:)) setTag:-1];
  [button(cv, &x, h - 34, 60, @"Center", self, @selector(align:)) setTag:0];
  [button(cv, &x, h - 34, 60, @"Right", self, @selector(align:)) setTag:1];
  for (NSView *v in [cv subviews]) [v setAutoresizingMask:NSViewMinYMargin];
  scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(12, 48, w - 24, h - 92)];
  [scroll setHasVerticalScroller:YES];
  [scroll setHasHorizontalScroller:YES];
  [scroll setBorderType:NSBezelBorder];
  [scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [cv addSubview:scroll];
  x = w - 176;
  NSButton *no = button(cv, &x, 12, 80, @"Cancel", self, @selector(cancel:));
  [no setKeyEquivalent:@"\e"];
  NSButton *ok = button(cv, &x, 12, 80, @"OK", self, @selector(ok:));
  [no setAutoresizingMask:NSViewMinXMargin];
  [ok setAutoresizingMask:NSViewMinXMargin];
  [self build];
  return self;
}

/* the fields into the rows */
- (void) take
{
  for (NSUInteger r = 0; r < [fields count]; r++)
    for (NSUInteger c = 0; c < [fields[r] count]; c++)
      rows[r][c] = [[fields[r][c] stringValue] copy];
}
- (void) build
{
  NSSize v = [scroll contentSize];
  NSUInteger n = [alignments count];
  CGFloat w = MAX(110, floor((v.width - 2) / n)), h = 25;
  WDGrid *g = [[WDGrid alloc] initWithFrame:NSMakeRect(0, 0, MAX(v.width, w * n + 2), MAX(v.height, h * [rows count] + 2))];
  fields = [NSMutableArray array];
  static const NSTextAlignment al[] = {NSLeftTextAlignment, NSCenterTextAlignment, NSRightTextAlignment};
  for (NSUInteger r = 0; r < [rows count]; r++) {
    NSMutableArray *a = [NSMutableArray array];
    for (NSUInteger c = 0; c < n; c++) {
      WDGridCell *f = [[WDGridCell alloc] initWithFrame:NSMakeRect(1 + c * w, 1 + r * h, w, h)];
      f.row = r;
      f.column = c;
      [f setStringValue:rows[r][c]];
      [f setFont:r ? [NSFont systemFontOfSize:12] : [NSFont boldSystemFontOfSize:12]];
      if (!r) [f setBackgroundColor:[NSColor colorWithCalibratedWhite:0.88 alpha:1]];
      [f setAlignment:al[[alignments[c] intValue] + 1]];
      [[f cell] setScrollable:YES];
      [g addSubview:f];
      [a addObject:f];
    }
    [fields addObject:a];
  }
  [scroll setDocumentView:g];
}
- (void) go: (NSUInteger)r : (NSUInteger)c
{
  row = MIN(r, [rows count] - 1);
  column = MIN(c, [alignments count] - 1);
  NSTextField *f = fields[row][column];
  [[f superview] scrollRectToVisible:[f frame]];
  [f selectText:nil];
}
- (NSTextField *) cell: (NSUInteger)r : (NSUInteger)c { return fields[r][c]; }
- (void) at: (NSUInteger)r : (NSUInteger)c { row = r; column = c; }

- (void) leave: (NSUInteger)r : (NSUInteger)c by: (int)m
{
  NSUInteger n = [alignments count];
  if (m == NSBacktabTextMovement) {
    if (c) c--;
    else if (r) { r--; c = n - 1; }
  } else {
    if (m == NSReturnTextMovement) r++;
    else if (++c == n) { c = 0; r++; }
    if (r == [rows count]) {                   /* on from the last row: one more */
      row = r - 1;
      column = c;
      [self addRow:nil];
      return;
    }
  }
  [self go:r :c];
}

/* a change of the grid: what is typed is kept */
- (void) change: (void (^)(void))b
{
  NSUInteger r = row, c = column;
  [self makeFirstResponder:nil];
  row = r;
  column = c;
  [self take];
  b();
  [self build];
}
- (void) addRow: (id)s
{
  NSUInteger at = row ? row + 1 : [rows count];     /* from the names: at the end */
  [self change:^{
    NSMutableArray *a = [NSMutableArray array];
    for (NSUInteger i = 0; i < [self->alignments count]; i++) [a addObject:@""];
    [self->rows insertObject:a atIndex:at];
  }];
  [self go:at :s ? 0 : column];
}
- (void) addColumn: (id)s
{
  [self change:^{
    for (NSMutableArray *r in self->rows) [r insertObject:@"" atIndex:self->column + 1];
    [self->alignments insertObject:@(-1) atIndex:self->column + 1];
  }];
  [self go:0 :column + 1];
}
/* (the row of the names stays) */
- (void) removeRow: (id)s
{
  if (!row) { NSBeep(); return; }
  [self change:^{ [self->rows removeObjectAtIndex:self->row]; }];
  [self go:row :column];
}
- (void) removeColumn: (id)s
{
  if ([alignments count] < 2) { NSBeep(); return; }
  [self change:^{
    for (NSMutableArray *r in self->rows) [r removeObjectAtIndex:self->column];
    [self->alignments removeObjectAtIndex:self->column];
  }];
  [self go:row :column];
}
- (void) align: (id)s
{
  [self change:^{ self->alignments[self->column] = @([s tag]); }];
  [self go:row :column];
}

- (NSString *) source
{
  NSMutableArray *ls = [NSMutableArray array];
  for (NSArray *r in rows) {
    NSMutableArray *cs = [NSMutableArray array];
    for (NSString *t in r) {
      NSString *c = [[t componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
      [cs addObject:[c stringByReplacingOccurrencesOfString:@"|" withString:@"\\|"]];
    }
    [ls addObject:[NSString stringWithFormat:@"| %@ |", [cs componentsJoinedByString:@" | "]]];
  }
  NSMutableArray *d = [NSMutableArray array];
  for (NSNumber *a in alignments) [d addObject:[a intValue] < 0 ? @"---" : [a intValue] ? @"---:" : @":---:"];
  [ls insertObject:[NSString stringWithFormat:@"| %@ |", [d componentsJoinedByString:@" | "]] atIndex:1];
  return [ls componentsJoinedByString:@"\n"];
}

- (void) ok: (id)s { [NSApp stopModalWithCode:NSOKButton]; }
- (void) cancel: (id)s { [NSApp stopModalWithCode:NSCancelButton]; }
- (BOOL) run
{
  [self center];
  [self makeKeyAndOrderFront:nil];
  [self go:0 :0];
  NSInteger k = [NSApp runModalForWindow:self];
  [self makeFirstResponder:nil];
  [self take];
  [self orderOut:nil];
  return k == NSOKButton;
}
@end
