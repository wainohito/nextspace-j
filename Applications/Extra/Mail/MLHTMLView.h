/*
  MLHTMLView.h
  Mail: an HTML message drawn with its layout (blocks, tables, padding,
  colours, fonts, images), by Mail itself: no scripts, no forms, nothing
  from the network unless asked (loadRemoteImages). The text can be
  selected and copied; a click on a link goes to the delegate.
*/

#import <AppKit/AppKit.h>

@class MLHTMLView;

@protocol MLHTMLViewDelegate <NSObject>
- (void) htmlView: (MLHTMLView *)view clickedLink: (NSString *)href;
@end

@interface MLHTMLView : NSView

@property (nonatomic, weak) id<MLHTMLViewDelegate> delegate;

/** The images of the message itself (cid:): Content-ID (without <>) ->
    data. Set before setHeader:html:. */
@property (nonatomic, copy) NSDictionary *inlineImages;

/** The images on the network (http, https) of the shown HTML. */
@property (nonatomic, readonly) NSUInteger remoteImageCount;

/** Loads the images on the network (once asked, for this message). */
- (void) loadRemoteImages;
@property (nonatomic, readonly) BOOL remoteImagesLoaded;

/** Shows header (the From, To... lines; may be nil) over html. */
- (void) setHeader: (NSAttributedString *)header html: (NSString *)html;

/** The links as shown (MLLink: the text drawn, where it goes), for what
    Mail checks: what the reader sees, not what another reading of the
    HTML finds. */
@property (nonatomic, readonly) NSArray *links;

/** The links html shows (as -links), without laying it out or decoding
    its images. */
+ (NSArray *) linksOfHTML: (NSString *)html;

/** The selected text ("" if none). */
- (NSString *) selectedText;

@end
