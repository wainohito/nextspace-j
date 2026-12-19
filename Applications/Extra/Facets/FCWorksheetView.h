/*
  FCWorksheetView.h
  The worksheet as Improv shows it: the category tiles (pages above, the
  columns' in the corner, the rows' above the row names), the item names
  (groups spanning their items), the cells.  Drag a tile to another place
  to turn the view.  Items: Return adds one after the selected item
  (Shift: before); double-click renames.
*/

#import <AppKit/AppKit.h>
#import "MXModel.h"

@class FCDocument;

enum { FCRows = 0, FCColumns = 1, FCPages = 2 };

@interface FCWorksheetView : NSView
{
  FCDocument     *doc;            /* weak */
  /* what is shown */
  NSArray        *rows, *cols;    /* of arrays of items (one per category of the area) */
  NSMutableArray *rowHeads;       /* header columns: {cat, level, width} */
  NSMutableArray *colHeads;       /* header rows: {cat, level} */
  NSMutableArray *colWidths;      /* per column */
  CGFloat        rowHeight, pageHeight, tileRowHeight, headWidth, headHeight;
  NSUInteger     firstRow, firstCol;
  NSScroller     *vScroller, *hScroller;
  NSFont         *font, *boldFont, *tileFont;
  /* selection */
  NSInteger      selRow, selCol, anchorRow, anchorCol;  /* cells (-1: none) */
  NSMutableArray *selItems;       /* item names selected */
  MXCategory     *selTile;
  /* editing */
  NSTextField    *editor;
  int            editKind;        /* 1 cell, 2 item, 3 category */
  id             editTarget;
  /* dragging a tile */
  MXCategory     *dragCat;
  NSPoint        dragPoint;
  int            dropArea;
  NSUInteger     dropIndex;
  MXCategory     *pressTile;   /* the tile under the mouse, until it is up */
  NSPoint        pressPoint;
  BOOL           cellDrag;     /* selecting cells with the mouse */
}

- (id) initWithFrame: (NSRect)frame document: (FCDocument *)d;
/* the model or the layout changed */
- (void) rebuild;
- (MXCell *) cellAtRow: (NSUInteger)r column: (NSUInteger)c;
/* the selection, for the document's actions */
- (NSArray *) selectedItems;
- (MXCategory *) selectedTile;
- (NSArray *) selectedCells;
/* the size of the selected block of cells (0: none) */
- (void) selectedRows: (NSUInteger *)nr columns: (NSUInteger *)nc;
/* for sorting the items of a category in an area by values */
- (NSArray *) entryNamesAcross: (int)area;
- (NSInteger) selectedEntryAcross: (int)area;
- (id) valueOfItem: (MXItem *)item across: (int)area entry: (NSUInteger)k;
/* what a graph of the selection shows: the series and the points, each
   an entry (array of items) of the rows or the columns */
- (void) graphSeries: (NSArray **)series points: (NSArray **)points;
- (MXCell *) selectedCell;
- (void) selectItem: (MXItem *)item;
- (void) selectTile: (MXCategory *)c;
- (void) editItem: (MXItem *)item;
- (void) editCategory: (MXCategory *)c;
/* the size showing every row and column (printing) */
- (NSSize) fullSize;
- (void) setPrinting: (BOOL)flag;
/* the text of the shown table (tab separated) */
- (NSString *) tableText: (BOOL)selectionOnly;
@end
