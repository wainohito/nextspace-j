/*
  FCDocument.h
  Facets: a document is a worksheet (MXWorksheet) and its view: which
  categories are in the rows, the columns and the pages (and the page
  shown), the number formats, the window with the worksheet view and the
  formulas.
*/

#import <AppKit/AppKit.h>
#import "MXModel.h"
#import "MXFormula.h"

#undef _
#define _(s) NSLocalizedString(s, nil)

@class FCWorksheetView;

/* how a number is shown */
@interface FCFormat : NSObject
+ (NSString *) string: (id)value format: (NSDictionary *)f;
@end

@interface FCDocument : NSDocument
{
  MXWorksheet         *sheet;
  NSMutableArray      *rowCats, *colCats, *pageCats;
  NSMapTable          *pageItems;   /* category -> item shown */
  NSMutableDictionary *formats;     /* item uid (string) -> {decimals, percent, comma} */
  NSWindow            *window;
  FCWorksheetView     *view;
  NSTableView         *formulaTable;
  NSTextField         *status;
  NSSplitView         *split;
  NSDictionary        *pendingLayout;   /* read before the window exists */
}

- (MXWorksheet *) sheet;
- (NSArray *) rowCategories;
- (NSArray *) columnCategories;
- (NSArray *) pageCategories;
- (MXItem *) pageItemOf: (MXCategory *)c;
- (void) setPageItem: (MXItem *)i of: (MXCategory *)c;
/* move a category's tile: area 0 rows, 1 columns, 2 pages */
- (void) moveCategory: (MXCategory *)c toArea: (int)area index: (NSUInteger)index;
- (int) areaOf: (MXCategory *)c;

- (NSDictionary *) formatOfCell: (MXCell *)cell;
- (void) setFormat: (NSDictionary *)f ofItems: (NSArray *)items;

/* everything changed (model, layout): views shown again */
- (void) changed;
- (void) dataChanged;
- (void) showStatus: (NSString *)text;
/* the formulas pane: select the formulas of a cell, or a new formula */
- (void) showFormulasOfCell: (MXCell *)cell;
- (void) newFormulaWithLeftSide: (NSString *)lhs;
- (void) selectedFormulaChanged;
- (MXFormula *) selectedFormula;

/* actions of the menus (also from the view) */
- (void) addItem: (id)sender;
- (void) addItemBefore: (id)sender;
- (void) addSeries: (id)sender;
- (void) addCategory: (id)sender;
- (void) deleteSelection: (id)sender;
- (void) groupItems: (id)sender;
- (void) ungroupItems: (id)sender;
- (void) newFormula: (id)sender;
- (void) deleteFormula: (id)sender;
- (void) sortItems: (id)sender;
- (void) exportText: (id)sender;
@end
