/*
  WDBlocks.h
  WriteMDOL: a text as blocks, for the outline mode (Foundation only).
  A line is a block; the lines under it that are indented more belong to
  it.  Nothing else has a meaning here: a "#" is a character.  Empty lines
  are not blocks but the space between two of them.
*/

#import <Foundation/Foundation.h>

@interface WDBlock : NSObject
@property (copy) NSString *indent;         /* the tabs and spaces before it */
@property (copy) NSString *title;          /* the rest of the line */
@property (copy) NSString *space;          /* the empty lines after it */
@property NSUInteger index, start;         /* in the text: where the line begins */
@property (strong) NSMutableArray *children;
@property (weak) WDBlock *parent;
@property (readonly) int width;            /* of the indent; a tab is 4 */
@end

@interface WDBlocks : NSObject
- (id) initWithText: (NSString *)s;
@property (readonly) NSMutableArray *all, *roots;
- (NSString *) text;
- (NSUInteger) end: (NSUInteger)i;         /* after the blocks that belong to i */
- (NSUInteger) indexAt: (NSUInteger)character;
- (NSString *) step;                       /* what one more indent is here */
- (int) indentUnder: (WDBlock *)b except: (NSRange)r;    /* how wide, for a child of b */

/* All of them give NO if there is nothing to do.  Afterwards the blocks
   are those of the new text; at: where the first one of r is */
/* r (whole blocks with what belongs to them) before the block k, as a child
   of parent (nil: of none) */
- (BOOL) move: (NSRange)r before: (NSUInteger)k under: (WDBlock *)parent at: (NSUInteger *)at;
- (BOOL) move: (NSRange)r by: (int)d at: (NSUInteger *)at;       /* past a neighbour */
- (BOOL) shift: (NSRange)r by: (int)d;                           /* deeper, less deep */
@end
