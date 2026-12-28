/*
  WDColumns.h
  WriteMDOL: the ruler of the text mode: how many characters a line has.
*/

#import <AppKit/AppKit.h>

#define WDColumnsHeight 22

@interface WDColumns : NSView
- (id) initWithFrame: (NSRect)f text: (NSTextView *)t;
/* counts characters of full width (NO: of half width) */
+ (BOOL) full;
+ (void) setFull: (BOOL)f;
/* "line 3, character 12 of 40" */
- (NSString *) place;
@end
