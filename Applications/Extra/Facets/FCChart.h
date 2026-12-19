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
}
- (id) initWithFrame: (NSRect)r chart: (FCChart *)c;
- (NSData *) picture;
@end
