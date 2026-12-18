/*
  KTDocument.h
  A Kartei file: the database, the records found, the window with its modes
  (browse, list, find, layout).
*/

#import <AppKit/AppKit.h>
#import "KTModel.h"
#import "KTCardView.h"

@interface KTDocument : NSDocument <NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate>
{
  KTDatabase *db;
  NSMutableArray *found;
  NSInteger current;
  int mode;
  NSUInteger layoutIndex;
  NSMutableDictionary *request;
  NSString *sortField;
  BOOL sortUp;

  NSWindow *window;
  NSMutableArray *modeButtons;
  NSPopUpButton *layoutPopup;
  NSButton *prevButton, *nextButton;
  NSTextField *countLabel;
  NSView *browseBar, *findBar, *designBar;
  NSTextField *quickField;
  NSScrollView *scroll;
  KTCardView *card;
  NSTableView *table;
  NSTextField *status;
  /* design */
  NSPopUpButton *placePopup;
  NSTextField *sizeField, *textField;
  NSButton *boldCheck, *borderCheck;
  NSPopUpButton *alignPopup;
  /* fields panel */
  NSPanel *fieldsPanel;
  NSTableView *fieldsTable;
  NSTextField *fieldName, *fieldChoices;
  NSPopUpButton *fieldType;
}
- (KTDatabase *) database;
- (void) recordChanged;
- (void) layoutChanged;
- (void) designSelectionChanged;
- (void) editItemText: (KTItem *)i;

- (void) showBrowse: (id)sender;
- (void) showList: (id)sender;
- (void) showFind: (id)sender;
- (void) showDesign: (id)sender;
- (void) performFind: (id)sender;
- (void) showAllRecords: (id)sender;
- (void) newRecord: (id)sender;
- (void) duplicateRecord: (id)sender;
- (void) deleteRecord: (id)sender;
- (void) nextRecord: (id)sender;
- (void) previousRecord: (id)sender;
- (void) sortRecords: (id)sender;
- (void) defineFields: (id)sender;
- (void) newLayout: (id)sender;
- (void) renameLayout: (id)sender;
- (void) deleteLayout: (id)sender;
- (void) labelSettings: (id)sender;
- (void) duplicateItems: (id)sender;
- (void) bringToFront: (id)sender;
- (void) sendToBack: (id)sender;
- (void) importCSV: (id)sender;
- (void) exportCSV: (id)sender;
- (void) printCurrentRecord: (id)sender;
@end
