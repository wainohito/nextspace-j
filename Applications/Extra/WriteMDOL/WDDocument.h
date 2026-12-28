/*
  WDDocument.h
  WriteMDOL: a document and its window.  The window shows the text in one
  of four modes; the way from one to another is always through the text.
*/

#import <AppKit/AppKit.h>
#import "WDPageView.h"

typedef enum { WDTextMode, WDLayoutMode, WDMarkdownMode, WDOutlineMode } WDMode;
/* object: the document.  The menus follow it */
extern NSString *WDModeChanged;

@interface WDDocument : NSDocument
- (WDMode) mode;
/* NO: there is no way from here to there */
- (BOOL) goTo: (WDMode)m;
- (void) textMode: (id)sender;
- (void) layoutMode: (id)sender;
- (void) markdownMode: (id)sender;
- (void) outlineMode: (id)sender;
- (NSTextView *) textView;
- (void) layoutMoved;
- (void) layoutRuler: (id)sender;
/* for the ruler: the left of the text in v, its width in points */
- (BOOL) ruler: (NSView *)v origin: (CGFloat *)x width: (CGFloat *)w zoom: (CGFloat *)z;
- (void) say: (NSString *)s;        /* below the text; nil: the counts again */

/* keys of the text (from WDTextView); NO: as usual */
- (BOOL) returnKeyIn: (NSTextView *)tv;
- (BOOL) tabKey: (BOOL)back in: (NSTextView *)tv;
- (BOOL) deleteKeyIn: (NSTextView *)tv;
- (BOOL) spaceTypedIn: (NSTextView *)tv;
- (BOOL) mouseDown: (NSEvent *)e in: (NSTextView *)tv;
- (NSDictionary *) paragraphAt: (NSUInteger)i;
- (void) insertStyled: (NSAttributedString *)s;

- (void) promote: (id)sender;
- (void) demote: (id)sender;
- (void) moveUp: (id)sender;
- (void) moveDown: (id)sender;
- (void) newBlock: (id)sender;
- (void) exportPDF: (id)sender;
- (BOOL) writePDF: (NSString *)path;
- (BOOL) writePDF: (NSString *)path mode: (WDMode)m;
@end

@interface WDDocument (Layout)
- (NSDictionary *) here;            /* attributes at the insertion point */
/* change the paragraphs of the selection: one undo */
- (void) rulers: (void (^)(NSMutableParagraphStyle *p, NSFont *f))f name: (NSString *)name;
- (int) spacingHere;                /* tenths of a line */
- (void) layoutBold: (id)sender;
- (void) layoutItalic: (id)sender;
- (void) layoutSize: (id)sender;
- (void) layoutBigger: (id)sender;
- (void) layoutSmaller: (id)sender;
- (void) layoutAlign: (id)sender;
- (void) layoutSpacing: (id)sender;
- (void) layoutPlain: (id)sender;
- (void) layoutPicture: (id)sender;
- (void) layoutPictureFile: (NSString *)path;
- (BOOL) validateLayoutItem: (NSMenuItem *)i;
- (void) backToText;
@end
