/*
  WDMarkdown.h
  WriteMDOL: Markdown to and from the document's text (Foundation only).

  The text of a document is a sequence of paragraphs.  What a paragraph is
  (a heading, an item of a list...) and what its words are (strong, code,
  a link...) are attributes of the text; the marks of Markdown are not in
  the text.  WDStyler gives the attributes their fonts and indents.

  A block that was not edited is written as it was read, byte for byte
  (WDSourceKey); an edited block is written anew.  What the document can
  not show as formatted text (HTML, footnotes, lists in quotes...) is kept
  as raw text and never lost.
*/

#import <Foundation/Foundation.h>

/* WDParaKey: a dictionary on the whole paragraph (with its newline):
   s  the style: h1..h6 body quote ul ol task code raw table rule
   l  the level: of a list (1...) or a quote (1...); of body and code: the
      item they belong to (0: none)
   c  a task that is done (YES)
   n  the number an ol starts with (its first item)
   o  a loose list (an empty line between its items)
   b  code, raw: the block (its lines have the same), i: the info string */
extern NSString *WDParaKey;
extern NSString *WDStrongKey, *WDEmphKey, *WDCodeKey, *WDStrikeKey;
extern NSString *WDLinkKey;     /* {u: url, t: title, r: reference, a: automatic} */
extern NSString *WDImageKey;    /* {u: url, t: title, alt: text}, on U+FFFC */
extern NSString *WDTableKey;    /* the source of a table, on U+FFFC */
extern NSString *WDVerbatimKey; /* inline HTML, entities, footnotes: written as they are */
extern NSString *WDSourceKey;   /* WDSource */

/* a block as it was read */
@interface WDSource : NSObject
@property (copy) NSString *original;    /* its lines */
@property (copy) NSString *canonical;   /* what the writer makes of it */
@property (copy) NSString *gap;         /* the empty lines after it */
@property (weak) WDSource *next;
@end

NSDictionary *WDPara(NSString *style, int level);
NSString *WDParaStyle(NSDictionary *p);
int WDParaLevel(NSDictionary *p);
int WDHeadingLevel(NSDictionary *p);        /* 1...6, 0: not a heading */
BOOL WDIsList(NSDictionary *p);
NSDictionary *WDParaWith(NSDictionary *p, NSString *key, id value);
NSNumber *WDNewBlock(void);

/* the cells of a table's source: an array of rows (arrays of strings), the
   first is the header; alignments: -1 left, 0 center, 1 right (or nil) */
NSArray *WDTableRows(NSString *source, NSArray **alignments);

@interface WDMarkdown : NSObject
+ (NSMutableAttributedString *) read: (NSString *)markdown;
+ (NSString *) write: (NSAttributedString *)text;
/* the inline marks of one line (a cell of a table) */
+ (NSAttributedString *) readInline: (NSString *)s;
@end
