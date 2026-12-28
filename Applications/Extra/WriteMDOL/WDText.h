/*
  WDText.h
  WriteMDOL: the text of a document with its layout.  All modes work on
  this text: the text mode shows its characters, the layout mode its fonts
  and rulers; the Markdown and outline modes read it as Markdown and give a
  new text back, which takes over the layout of the old one.
*/

#import <AppKit/AppKit.h>

/* a picture of the layout, where only characters are shown (one for one) */
#define WDPictureChar 0xF8FC

@interface WDText : NSObject
/* what a text without a layout looks like */
+ (NSDictionary *) plain;
+ (NSFont *) textFont;             /* of the text mode */
+ (NSMutableAttributedString *) text: (NSString *)s;
/* fonts, rulers, pictures...: something that a text file can not keep */
+ (BOOL) hasLayout: (NSAttributedString *)s;

/* the characters for the other modes, and back */
+ (NSString *) shown: (NSAttributedString *)s;
/* a new text, with the layout of the paragraphs and words that stayed
   (also of paragraphs that moved) */
+ (NSMutableAttributedString *) merge: (NSString *)shown into: (NSAttributedString *)old;

/* the place in another view of the same text */
+ (NSUInteger) place: (NSUInteger)i of: (NSString *)from in: (NSString *)to;

/* what RTF does not keep (line spacing, slanted fonts): for a property list */
+ (NSArray *) extrasOf: (NSAttributedString *)s;
+ (void) setExtras: (NSArray *)a of: (NSMutableAttributedString *)s;
/* pictures no wider than the page */
+ (void) fitPictures: (NSMutableAttributedString *)s;
+ (NSFont *) slanted: (NSFont *)f;
+ (BOOL) isSlanted: (NSFont *)f;
@end
