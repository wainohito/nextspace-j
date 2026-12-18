/*
  KTModel.h
  Kartei: a database of cards.  The model: fields, records, layouts.

  A record is a dictionary: field id -> text (every value is kept as text;
  numbers and dates are read from it to sort and find).  A layout places
  items (a field's value, a label, a box, a line) on a card; the same layout
  draws the card on the screen and on paper.
*/

#import <Foundation/Foundation.h>

#define KTText      @"text"
#define KTMultiline @"multiline"
#define KTNumber    @"number"
#define KTDate      @"date"
#define KTCheck     @"check"
#define KTChoice    @"choice"

@interface KTField : NSObject
@property (copy) NSString *uid;
@property (copy) NSString *name;
@property (copy) NSString *type;
@property (copy) NSArray *choices;   /* KTChoice */
+ (NSArray *) types;
+ (NSString *) typeTitle: (NSString *)type;
- (id) propertyList;
+ (KTField *) fieldWithPropertyList: (NSDictionary *)pl;
@end

#define KTItemField @"field"
#define KTItemLabel @"label"
#define KTItemBox   @"box"
#define KTItemLine  @"line"

@interface KTItem : NSObject <NSCopying>
@property (copy) NSString *kind;
@property NSRect frame;
@property (copy) NSString *fieldId;   /* field */
@property (copy) NSString *text;      /* label */
@property CGFloat fontSize;
@property BOOL bold;
@property int align;                  /* 0 left, 1 center, 2 right */
@property BOOL border;                /* field: a frame on paper too */
- (id) propertyList;
+ (KTItem *) itemWithPropertyList: (NSDictionary *)pl;
@end

#define KTLayoutCard   @"card"
#define KTLayoutLabels @"labels"

@interface KTLayout : NSObject
@property (copy) NSString *name;
@property (copy) NSString *kind;
@property NSSize size;                /* a card, a label */
@property (strong) NSMutableArray *items;
/* labels: on the page */
@property int columns, rows;
@property CGFloat top, left, gapX, gapY;
- (id) propertyList;
+ (KTLayout *) layoutWithPropertyList: (NSDictionary *)pl;
@end

@interface KTDatabase : NSObject
@property (strong) NSMutableArray *fields;
@property (strong) NSMutableArray *records;
@property (strong) NSMutableArray *layouts;
+ (KTDatabase *) addressBook;   /* a new file: an address book */
- (KTField *) fieldWithId: (NSString *)uid;
- (KTField *) fieldNamed: (NSString *)name;
- (KTField *) addFieldNamed: (NSString *)name type: (NSString *)type;
- (void) removeField: (KTField *)f;
- (NSMutableDictionary *) newRecord;
- (NSString *) newId: (NSString *)prefix;
- (id) propertyList;
+ (KTDatabase *) databaseWithPropertyList: (NSDictionary *)pl;

/* records matching a request: field id -> condition */
- (NSArray *) find: (NSDictionary *)request in: (NSArray *)records;
- (NSArray *) sort: (NSArray *)records by: (NSString *)fieldId ascending: (BOOL)up;

/* CSV: the first line the names */
- (NSString *) csvOf: (NSArray *)records;
- (NSUInteger) importCSV: (NSString *)text;
@end

/* a value as text for the screen and paper */
NSString *KTDisplay(KTField *f, NSString *value);
/* a number in a value ("1,234" "¥500" "12%") or nil */
NSNumber *KTNumberOf(NSString *value);
/* "2026/12/19", "2026-12-19", "R8.12.19" ... -> yyyymmdd, or nil */
NSString *KTDateKey(NSString *value);
NSArray *KTParseCSV(NSString *text);
