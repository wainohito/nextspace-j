/*
  MarkdownRenderer.h
  TextEdit (NEXTSPACE-J): Markdown text as formatted (rich) text, for the
  Markdown view of a plain text document (Format > Show Markdown).

  The common part of CommonMark and GitHub's extensions: headings (# and
  underlined), paragraphs, line breaks, emphasis, strong, strikethrough,
  code (inline, fenced, indented), block quotes, lists (nested, numbered,
  task lists), tables, rules, links (inline, reference, automatic), images
  (local files) and backslash escapes.  HTML is shown as text, except <br>.
*/

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>

/* The anchor (#name) of a heading, on its text */
extern NSString *MarkdownAnchorAttributeName;

@interface MarkdownRenderer : NSObject
{
  NSFont       *baseFont;
  NSString     *baseDirectory;   /* for relative images and links */
  NSMutableDictionary *references; /* [label]: url */
  CGFloat      size;
}

/*
  The formatted text of the Markdown source.  font: the body text's font;
  directory: where the document is (nil: untitled).
*/
+ (NSAttributedString *) attributedStringFromMarkdown: (NSString *)source
                                                 font: (NSFont *)font
                                            directory: (NSString *)directory;

/* The file name extensions of Markdown documents */
+ (BOOL) isMarkdownPath: (NSString *)path;

@end
