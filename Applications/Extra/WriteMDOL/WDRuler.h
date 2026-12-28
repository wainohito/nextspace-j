/*
  WDRuler.h
  WriteMDOL: the ruler of the layout mode: centimetres from the left of the
  text, the margins of the paragraph, its first line, its tabs.  (GNUstep's
  own has only tabs.)
*/

#import <AppKit/AppKit.h>
@class WDDocument;

#define WDRulerHeight 36

@interface WDRuler : NSView
@property (weak) WDDocument *document;
/* tabs chosen by hand (not those every text has) */
+ (NSArray *) tabsOf: (NSParagraphStyle *)p;
@end
