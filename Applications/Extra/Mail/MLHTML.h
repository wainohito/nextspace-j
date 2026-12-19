/*
  MLHTML.h
  Mail: an HTML message shown as text. Nothing is fetched from the
  network (images, style sheets, scripts); each link shows where it
  really goes.
*/

#import <AppKit/AppKit.h>

/** A link of a message: the text shown and where it goes. */
@interface MLLink : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *href;
@end

@interface MLHTML : NSObject

/** The text of html, with the font and size of font (bold, italic and
    fixed pitch made from it). Links get NSLinkAttributeName (the URL as
    a string) and the host they go to after them. links: the links;
    remoteImages: the images not loaded from the network. */
+ (NSAttributedString *) textOfHTML: (NSString *)html
                               font: (NSFont *)font
                              links: (NSMutableArray *)links
                       remoteImages: (NSUInteger *)remoteImages;

/** Letters the font of text has no picture for (✔, ➔, emoji with a
    Japanese font) in a font that has one, so they don't show as "?". */
+ (void) useFallbackFonts: (NSMutableAttributedString *)text;

/** html without Outlook's conditional comments (<!--[if mso]>...). */
+ (NSString *) withoutConditionalComments: (NSString *)html;

/** The host of a URL (unicode for punycode), or nil. */
+ (NSString *) hostOfURL: (NSString *)url;

/** Unicode for the xn-- labels of a host name. */
+ (NSString *) unicodeHost: (NSString *)host;

@end
