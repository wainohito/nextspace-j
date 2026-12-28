/*
  WDOutline.h
  WriteMDOL: the outline mode: the text itself, typed in as in the text
  mode, with a handle before every block (WDBlocks.h) to move it by.
*/

#import <AppKit/AppKit.h>
#import "WDBlocks.h"

@interface WDKeyView : NSTextView      /* a Command key no menu has is not typed */
@end

@interface WDOutline : WDKeyView
- (void) textChanged;                  /* also by undo */

- (void) newBlock;
- (void) moveBy: (int)d;
- (void) shiftBy: (int)d;
- (void) expandAll;
- (void) collapseAll;

/* what the mouse does; for the tests, too */
- (NSRect) handleOf: (NSUInteger)block;            /* empty if it is folded away */
- (void) fold: (NSUInteger)block;
@end
