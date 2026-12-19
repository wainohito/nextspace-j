/*
  MXFormula.h
  A formula of a worksheet, written with names:

      Profit = Sales - Costs
      Total = groupsum(Quarters)
      Balance:Month[THIS] = Balance:Month[PREV] + In - Out SKIP Jan
      In Store 3, Sales = Units * 1.2

  The left side names the cells it computes (all the cells of an item, a
  group, an intersection "Sales:Q1", a range "Jan..Mar"); the right side is
  computed for each of them, its names completed by the cell's items.
  SKIP (NeXT) and In (Windows) restrict the cells.  The later formula wins
  where two compute the same cell.

  Names: of items, groups ("Group.Item") and categories; names with spaces
  are fine, other characters and names that are numbers go in '...'.
  Full-width ＝：＋－＊／（）．［］ are read as their ASCII forms.
*/

#import <Foundation/Foundation.h>
#import "MXModel.h"

@interface MXFormula : NSObject
{
  NSString     *text;
  MXWorksheet  *sheet;          /* weak */
  /* parsed */
  BOOL         parsed;
  NSString     *error;          /* nil: fine */
  id           lhs, rhs, inRef;
  NSArray      *skips;
  BOOL         usesGroupFunction;
  NSSet        *groupCategories;  /* the categories its group functions sum over */
  NSArray      *targetSets;     /* per category: NSSet of uids, or NSNull (all) */
  NSArray      *inSets;
  NSArray      *skipSets;       /* of arrays like targetSets */
}
- (id) initWithText: (NSString *)t sheet: (MXWorksheet *)s;
- (NSString *) text;
- (void) setText: (NSString *)t;
/* parse again (the model's names or items changed) */
- (void) invalidate;
/* why it cannot be used (nil: it can) */
- (NSString *) error;
- (BOOL) usesGroupFunction;
/* the categories its group functions go over (groupsum(Q1): Q1's category) */
- (NSSet *) groupCategories;

/* does it compute the cell */
- (BOOL) targetsCell: (MXCell *)cell;
/* the number of cells it computes */
- (NSUInteger) countOfTargets;
/* the cells it computes (at most 20000) */
- (NSArray *) targetCells;
/* the left side as written (no In clause), e.g. "Sales:Q1" */
- (NSString *) leftSideText;
/* the text with "SKIP ref" added (", ref" to a SKIP it has) */
- (NSString *) textAddingSkip: (NSString *)ref;
/* its value for a cell (that it targets) */
- (id) valueForCell: (MXCell *)cell;

/* the text with a name replaced (rename of an item, group or category) */
- (NSString *) textReplacingName: (NSString *)oldName with: (NSString *)newName;

/* a name as it is written in a formula (quoted if needed) */
+ (NSString *) writtenName: (NSString *)name;
@end
