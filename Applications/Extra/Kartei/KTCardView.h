/*
  KTCardView.h
  A card: a layout with a record (browse), with a request (find), or the
  layout itself to arrange (layout).  KTPrintView: cards and labels on paper.
*/

#import <AppKit/AppKit.h>
#import "KTModel.h"

#undef _
#define _(s) NSLocalizedString(s, nil)

enum { KTBrowse = 0, KTList = 1, KTFind = 2, KTDesign = 3 };

@class KTDocument;

@interface KTCardView : NSView <NSTextFieldDelegate, NSTextViewDelegate>
{
  __weak KTDocument *doc;
  KTLayout *layout;
  NSMutableDictionary *record;   /* browse: the record; find: the request */
  int mode;
  NSMutableArray *controls;      /* the controls of the fields */
  NSMutableArray *controlItems;
  NSMutableArray *selection;     /* design: the items */
  /* design: the mouse */
  int drag;                      /* 0 none, 1 move, 2 resize item, 3 resize card */
  NSPoint dragStart;
  NSMutableArray *dragFrames;
  NSSize dragSize;
  BOOL dragMoved;
}
- (id) initWithDocument: (KTDocument *)d;
- (void) showLayout: (KTLayout *)l record: (NSMutableDictionary *)r mode: (int)m;
- (KTLayout *) layout;
- (NSArray *) selection;
- (void) selectItems: (NSArray *)items;
- (void) removeSelection;
/* the first control (to type in after a new record or in find) */
- (void) focusFirstField;
- (void) commitEditing;
/* the drawing of the items (also on paper) */
+ (void) drawItem: (KTItem *)i record: (NSDictionary *)r database: (KTDatabase *)db
           origin: (NSPoint)o design: (BOOL)design;
+ (NSFont *) fontOfItem: (KTItem *)i;
@end

@interface KTPrintView : NSView
{
  KTDatabase *db;
  KTLayout *layout;
  NSArray *records;
  NSSize page;          /* what is printed of a page */
  NSUInteger perPage;
}
- (id) initWithDatabase: (KTDatabase *)d layout: (KTLayout *)l records: (NSArray *)r
              printInfo: (NSPrintInfo *)pi;
@end
