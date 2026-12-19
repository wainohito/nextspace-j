/*
  MXModel.h
  The model of a multidimensional worksheet (Improv's way): a worksheet has
  categories (its dimensions); a category has items, which may be put in
  (nested) groups; a cell is one item of every category, named by them
  ("Sales:Q1:East").  The cells hold the data typed in; the formulas (by
  names: "Profit = Sales - Costs") compute the others.
*/

#import <Foundation/Foundation.h>

@class MXCategory, MXWorksheet, MXFormula;

/* An error value of a cell (shown as its text, e.g. "#循環") */
@interface MXError : NSObject
{
  NSString *message;
}
+ (MXError *) error: (NSString *)message;
- (NSString *) message;
@end

/* An item, or a group of items (children not nil) */
@interface MXItem : NSObject
{
  NSString       *name;
  MXCategory     *category;     /* weak */
  MXItem         *parent;       /* weak; nil: the category's top */
  NSMutableArray *children;     /* nil: an item (a leaf) */
  NSUInteger     uid;
  BOOL           summary;       /* the summary item of its group (Total...) */
}
- (NSString *) name;
- (void) setName: (NSString *)n;
- (MXCategory *) category;
- (MXItem *) parent;
- (NSArray *) children;
- (BOOL) isGroup;
- (NSUInteger) uid;
/* a group's summary item (Add Group Summary): shown when it is collapsed */
- (BOOL) isSummary;
- (void) setSummary: (BOOL)flag;
/* the summary item of a group (nil: none) */
- (MXItem *) summaryItem;
/* the items of a group, in order (an item: itself) */
- (NSArray *) leaves;
/* depth below the category's top (0: directly in the category) */
- (NSUInteger) depth;
@end

@interface MXCategory : NSObject
{
  NSString    *name;
  MXItem      *root;           /* a group without a name */
  MXWorksheet *sheet;          /* weak */
}
- (NSString *) name;
- (void) setName: (NSString *)n;
- (MXItem *) root;
- (MXWorksheet *) worksheet;
/* all items (not groups), in order */
- (NSArray *) items;
/* items and groups by name (case and width insensitive), nil: none */
- (MXItem *) itemNamed: (NSString *)n;
/* a new item after (or before) an item, or at the end (nil) */
- (MXItem *) addItemNamed: (NSString *)n after: (MXItem *)item;
- (MXItem *) addItemNamed: (NSString *)n before: (MXItem *)item;
- (void) removeItem: (MXItem *)item;
/* put the items (adjacent, same parent) into a new group */
- (MXItem *) groupItems: (NSArray *)items named: (NSString *)n;
- (void) ungroup: (MXItem *)group;
/* move an item (or group) to another place (index among its new parent's children) */
- (void) moveItem: (MXItem *)item toParent: (MXItem *)parent index: (NSUInteger)index;
@end

/* A cell: one item of each category, in the worksheet's category order */
typedef NSArray MXCell;

@interface MXWorksheet : NSObject
{
  NSString            *name;
  NSMutableArray      *categories;
  NSMutableDictionary *data;       /* cell key -> NSNumber / NSString */
  NSMutableArray      *formulas;   /* in priority order: later wins */
  NSUInteger          nextUid;
  /* computed values (cleared when anything changes) */
  NSMutableDictionary *cache;
  NSMutableSet        *computing;
}
- (NSString *) name;
- (void) setName: (NSString *)n;

- (NSArray *) categories;
- (MXCategory *) categoryNamed: (NSString *)n;
/* a new category with one item; existing data goes to that item */
- (MXCategory *) addCategoryNamed: (NSString *)n itemName: (NSString *)item;
/* remove a category: the data of its item "keep" stays (the rest goes) */
- (void) removeCategory: (MXCategory *)c keepItem: (MXItem *)keep;

/* data */
- (NSString *) keyOfCell: (MXCell *)cell;
- (id) dataOfCell: (MXCell *)cell;
- (void) setData: (id)value ofCell: (MXCell *)cell;   /* nil: clear */

/* formulas */
- (NSArray *) formulas;
- (MXFormula *) addFormula: (NSString *)text;            /* at the end */
- (MXFormula *) insertFormula: (NSString *)text atIndex: (NSUInteger)i;
- (void) removeFormula: (MXFormula *)f;
- (void) setText: (NSString *)text ofFormula: (MXFormula *)f;
/* the formula that computes the cell (the last one), nil: data */
- (MXFormula *) formulaOfCell: (MXCell *)cell;
/* the formulas competing for the cell (more than one: an overlap) */
- (NSArray *) formulasOfCell: (MXCell *)cell;
/* the other formulas computing some cell of f (an overlap) */
- (NSArray *) formulasOverlapping: (MXFormula *)f;

/* the value shown: computed or typed (nil: empty) */
- (id) valueOfCell: (MXCell *)cell;
- (void) invalidate;

/* names of the model changed: the formulas' text follows */
- (void) renameItem: (MXItem *)item to: (NSString *)n;
- (void) renameCategory: (MXCategory *)c to: (NSString *)n;

/* lookup of a name: item/group of any category, or a category */
- (NSArray *) itemsNamed: (NSString *)n;

/* a property list (saving) and back */
- (NSDictionary *) propertyList;
+ (MXWorksheet *) worksheetWithPropertyList: (NSDictionary *)plist;
/* text (tab separated, the given layout) */
- (NSUInteger) newUid;
@end

/* names compared as typed with either width and case */
NSString *MXNameKey(NSString *name);
