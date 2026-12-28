/*
  WDPageView.h
  WriteMDOL: the pages of a document, on the screen and on paper.
*/

#import <AppKit/AppKit.h>
#import "WDStyler.h"

/* draws what is not in the text: the marks of the lists, the bars of
   quotes, the grounds of code, rules, strikethrough */
@interface WDLayoutManager : NSLayoutManager
- (int) numberAt: (NSUInteger)character;
@end

/* text views whose text has fonts, rulers and pictures chosen by hand */
@protocol WDFree
+ (BOOL) isFree;
@end

@interface WDPageView : NSView
@property (readonly) NSTextStorage *storage;
@property (readonly) WDLayoutManager *layout;
@property (nonatomic) CGFloat zoom;
@property (nonatomic) BOOL numbersPages;
- (NSRect) textArea;

/* textViewClass: what the pages are; editable: for the screen */
- (id) initWithStorage: (NSTextStorage *)s printInfo: (NSPrintInfo *)pi textViewClass: (Class)c editable: (BOOL)e
              delegate: (id)d;
- (void) setPrintInfo: (NSPrintInfo *)pi;
- (NSUInteger) numberOfPages;
- (NSUInteger) pageOfCharacter: (NSUInteger)i;
- (NSTextView *) firstTextView;
/* the size changed (the scroll view's too) */
- (void) place;
/* all pages now, not only what is seen */
- (void) layoutAll;

/* prints the text, or writes it as PDF (path) */
+ (NSPrintOperation *) operationFor: (NSAttributedString *)s printInfo: (NSPrintInfo *)pi
                        numbersPages: (BOOL)n title: (NSString *)title pdf: (NSString *)path;
@end
