/*
  WDTablePanel.h
  WriteMDOL: a Markdown table as a grid to type in.
*/

#import <AppKit/AppKit.h>

@interface WDTablePanel : NSPanel
/* rows (the first has the names) and alignments as from WDTableRows() */
- (id) initWithRows: (NSArray *)rows alignments: (NSArray *)a;
- (BOOL) run;                    /* NO: cancelled */
- (NSString *) source;           /* Markdown */

- (void) addRow: (id)sender;     /* after the one with the insertion point,
                                    from the names: at the end */
- (void) addColumn: (id)sender;
- (void) removeRow: (id)sender;
- (void) removeColumn: (id)sender;
- (void) align: (id)sender;      /* the column; tag: -1 left, 0, 1 right */
- (NSTextField *) cell: (NSUInteger)row : (NSUInteger)column;
@end
