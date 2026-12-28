/*
  WDColumns.m
  WriteMDOL: the ruler of the text mode.  See WDColumns.h.
*/

#import "WDColumns.h"
#import "WDStyler.h"

@interface NSLayoutManager (WDInsertionPoint)      /* GNUstep's own */
- (NSRect) insertionPointRectForCharacterIndex: (NSUInteger)i inTextContainer: (NSTextContainer *)tc;
@end

@implementation WDColumns
{
  __weak NSTextView *text;
}

- (id) initWithFrame: (NSRect)f text: (NSTextView *)t
{
  if ((self = [super initWithFrame:f])) text = t;
  return self;
}
- (BOOL) isFlipped { return YES; }
- (BOOL) isOpaque { return YES; }

+ (BOOL) full { return ![[NSUserDefaults standardUserDefaults] boolForKey:@"WDHalfColumns"]; }
+ (void) setFull: (BOOL)f { [[NSUserDefaults standardUserDefaults] setBool:!f forKey:@"WDHalfColumns"]; }

- (void) drawRect: (NSRect)r
{
  [[NSColor controlBackgroundColor] set];
  NSRectFill(r);
  if (!text) return;
  NSTextContainer *tc = [text textContainer];
  NSPoint o = [text textContainerOrigin];
  o.x += [tc lineFragmentPadding];
  CGFloat x0 = [self convertPoint:[text convertPoint:o toView:nil] fromView:nil].x;
  CGFloat w = [tc containerSize].width - 2 * [tc lineFragmentPadding];
  NSDictionary *a = @{NSFontAttributeName: [text font]};
  CGFloat unit = [([WDColumns full] ? @"\u3042\u3042\u3042\u3042\u3042\u3042\u3042\u3042\u3042\u3042" : @"0000000000") sizeWithAttributes:a].width / 10;
  if (unit < 2) return;
  [[NSColor whiteColor] set];
  NSRectFill(NSMakeRect(x0, 2, w, WDColumnsHeight - 5));

  /* where the insertion point is */
  NSUInteger i = [text selectedRange].location;
  NSRect c = [[text layoutManager] insertionPointRectForCharacterIndex:i inTextContainer:tc];
  CGFloat cx = x0 + NSMinX(c) - [tc lineFragmentPadding];
  [[NSColor lightGrayColor] set];
  NSRectFill(NSMakeRect(rint(cx), 2, MIN(unit, x0 + w - cx), WDColumnsHeight - 5));

  NSDictionary *n = @{NSFontAttributeName: [NSFont systemFontOfSize:9]};
  [[NSColor blackColor] set];
  for (int k = 0; k * unit <= w + 1; k++) {
    CGFloat x = rint(x0 + k * unit), h = k % 10 == 0 ? 17 : k % 5 == 0 ? 7 : 4;
    if (unit < 5 && k % 5) continue;
    NSRectFill(NSMakeRect(x, WDColumnsHeight - 3 - h, 1, h));
    if (k && k % 10 == 0) [[NSString stringWithFormat:@"%d", k] drawAtPoint:NSMakePoint(x + 2, 1) withAttributes:n];
  }
  [[NSColor darkGrayColor] set];
  NSRectFill(NSMakeRect(0, WDColumnsHeight - 1, [self bounds].size.width, 1));
}

/* characters as one counts them, not UTF-16's */
static NSUInteger count(NSString *s, NSRange r)
{
  __block NSUInteger n = 0;
  for (NSUInteger i = r.location; i < NSMaxRange(r); ) {
    NSRange c = [s rangeOfComposedCharacterSequenceAtIndex:i];
    n++;
    i = MAX(i + 1, NSMaxRange(c));
  }
  return n;
}
- (NSString *) place
{
  NSString *s = [text string];
  NSUInteger i = MIN([text selectedRange].location, [s length]), a, e, line = 1;
  [s getLineStart:&a end:NULL contentsEnd:&e forRange:NSMakeRange(i, 0)];
  for (NSUInteger x = 0; x < a; line++) {
    NSRange r = [s rangeOfString:@"\n" options:NSLiteralSearch range:NSMakeRange(x, a - x)];
    if (!r.length) break;
    x = NSMaxRange(r);
  }
  return [NSString stringWithFormat:_(@"line %lu    character %lu of %lu"), (unsigned long)line,
           (unsigned long)count(s, NSMakeRange(a, i - a)), (unsigned long)count(s, NSMakeRange(a, e - a))];
}
@end
