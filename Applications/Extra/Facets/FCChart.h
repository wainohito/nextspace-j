/*
  FCChart.h
  A graph of a worksheet (Improv's Graph menu): series and points are
  entries of the worksheet (items of the row or the column categories,
  kept by their ids), so the graph follows the data as it changes and the
  names as they are renamed.  It is shown in a window of its own, saved
  with the document.

  Types: vertical bars, horizontal bars, stacked bars, 3-D bars, lines,
  areas, pie, scatter (the first series gives x), high-low-close (the
  first three series).
*/

#import <AppKit/AppKit.h>
#import "MXModel.h"

@class FCDocument, FCChartView;

enum {
  FCChartBars = 0, FCChartHorizontalBars, FCChartStackedBars, FCChart3DBars,
  FCChartLines, FCChartAreas, FCChartPie, FCChartScatter, FCChartStock,
  FCChartTypeCount
};

/* the tools of the palette: text and shapes drawn over the graph (as in
   Improv's Presentation Builder) */
enum { FCToolSelect = 0, FCToolText, FCToolLine, FCToolArrow, FCToolRect, FCToolOval, FCToolCount };

@interface FCChart : NSObject
{
  __unsafe_unretained FCDocument *doc;
  int            type;
  NSString       *title;
  NSMutableArray *series, *points;   /* entries: arrays of item ids (NSNumber) */
  NSArray        *base;              /* ids of the items fixed for the cells (pages) */
  NSUInteger     number;             /* "Graph 2" */
  NSString       *frame;             /* of the window, when read from a file */
  /* the window */
  NSWindow       *window;
  FCChartView    *view;
  NSPopUpButton  *typePopup;
  NSTextField    *titleField;
  NSMatrix       *toolMatrix;
  int            tool;
  /* text and shapes over the graph: dictionaries with kind (text, line,
     arrow, rect, oval), x1 y1 x2 y2 (fractions of the graph's size, so
     they follow its size), text, size, width, filled, color "r g b" */
  NSMutableArray *shapes;
  /* resolved while drawing */
  NSMutableDictionary *itemsById;
}

+ (NSArray *) typeNames;

- (id) initWithDocument: (FCDocument *)d number: (NSUInteger)n
                 series: (NSArray *)s points: (NSArray *)p base: (NSArray *)b;
- (id) initWithDocument: (FCDocument *)d propertyList: (NSDictionary *)pl;
- (NSDictionary *) propertyList;

- (NSUInteger) number;
- (NSString *) title;
- (int) type;
- (void) setType: (int)t;
- (NSWindow *) window;

/* replace the entries (Replace Graph), add series (Add Series to Graph) */
- (void) setSeries: (NSArray *)s points: (NSArray *)p base: (NSArray *)b;
- (void) addSeries: (NSArray *)s;
/* series become points and points series */
- (void) swap: (id)sender;

/* the window: shown, drawn again (the worksheet changed), closed */
- (void) show;
- (void) refresh;
- (void) close;
/* the graph as a TIFF picture (Copy, tests) */
- (NSData *) picture;

/* the text and the shapes over the graph */
- (NSMutableArray *) shapes;
- (int) tool;
- (void) setTool: (int)t;
- (void) shapesChanged;

/* what is drawn: the names of the series and the points, the values
   (NSNumber, nil: not a number) */
- (NSArray *) seriesNames;
- (NSArray *) pointNames;
- (NSNumber *) valueOfSeries: (NSUInteger)s point: (NSUInteger)p;
- (NSDictionary *) format;
- (NSString *) string: (double)v;
@end

@interface FCChartView : NSView
{
  __unsafe_unretained FCChart *chart;
  NSMutableDictionary *selected;    /* the shape selected */
  int                 dragMode;     /* 0 none, 1 move, 2 first point, 3 second point, 4 new */
  NSPoint             dragFrom;
  NSDictionary        *before;      /* the shape as it was when the drag began */
  NSTextField         *editor;      /* a text being written */
  NSMutableDictionary *editing;
}
- (id) initWithFrame: (NSRect)r chart: (FCChart *)c;
- (NSData *) picture;
@end
