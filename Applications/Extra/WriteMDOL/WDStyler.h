/*
  WDStyler.h
  WriteMDOL: how the text looks.  The fonts, indents and colours of what
  WDMarkdown.h's attributes say; tables and pictures as attachments.
*/

#import <AppKit/AppKit.h>
#import "WDMarkdown.h"

#undef _
#define _(s) NSLocalizedString(s, nil)

/* a table: drawn from its source, edited in a panel */
@interface WDTableCell : NSTextAttachmentCell
- (id) initWithSource: (NSString *)s;
@end

/* a picture, no wider than the text */
@interface WDImageCell : NSTextAttachmentCell
- (id) initWithPicture: (NSImage *)i text: (NSString *)t;
@end

@interface WDStyler : NSObject
/* where relative pictures are */
@property (copy) NSString *directory;

+ (NSFont *) bodyFont;
+ (CGFloat) indentOf: (NSDictionary *)para;
/* everything of a piece of text with these WD attributes */
- (NSDictionary *) attributesFor: (NSDictionary *)wd;
/* style a range anew from its WD attributes */
- (void) style: (NSRange)r of: (NSMutableAttributedString *)s;
/* the WD attributes alone */
+ (NSDictionary *) marksOf: (NSDictionary *)attrs;
/* a table's text (its attachment and newline not included) */
- (NSAttributedString *) table: (NSString *)source;

/* the text of an RTF file or an RTFD package (nil: it is not one) */
+ (NSAttributedString *) readRTF: (NSFileWrapper *)w;
/* formatted Markdown for other applications: the marks of lists as text,
   tables as their source */
- (NSAttributedString *) exported: (NSAttributedString *)s;
@end
