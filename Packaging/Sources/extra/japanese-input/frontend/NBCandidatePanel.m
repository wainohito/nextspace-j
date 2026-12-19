#import "NBCandidatePanel.h"

#define PAD 6.0
#define MAX_SHOWN 9

@interface NBCandidateView : NSView
@property (nonatomic, copy) NSString *preedit;
@property (nonatomic, copy) NSArray *candidates;
@property (nonatomic) NSInteger selected;
- (NSSize) neededSize;
@end

@implementation NBCandidateView

- (BOOL) isFlipped { return YES; }

static NSDictionary *
text_attrs(BOOL underline)
{
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  [a setObject: [NSFont systemFontOfSize: 15] forKey: NSFontAttributeName];
  [a setObject: [NSColor controlTextColor] forKey: NSForegroundColorAttributeName];
  if (underline)
    [a setObject: [NSNumber numberWithInt: NSUnderlineStyleSingle]
	  forKey: NSUnderlineStyleAttributeName];
  return a;
}

- (NSString *) _label: (NSInteger)i
{
  return [NSString stringWithFormat: @"%ld  %@", (long)(i + 1),
		   [_candidates objectAtIndex: i]];
}

- (CGFloat) _lineHeight
{
  return [@"あA" sizeWithAttributes: text_attrs(NO)].height + 4;
}

- (NSSize) neededSize
{
  CGFloat lh = [self _lineHeight];
  BOOL hasPreedit = [_preedit length] > 0;
  CGFloat w = hasPreedit ? [_preedit sizeWithAttributes: text_attrs(YES)].width : 0;
  NSUInteger n = MIN([_candidates count], MAX_SHOWN);
  for (NSUInteger i = 0; i < n; i++)
    w = MAX(w, [[self _label: i] sizeWithAttributes: text_attrs(NO)].width);
  /* A page number when the list is longer than one page. */
  if ([_candidates count] > MAX_SHOWN)
    w = MAX(w, 60);
  CGFloat h = (hasPreedit ? lh + PAD : 0) + n * lh
    + ([_candidates count] > MAX_SHOWN ? lh : 0);
  return NSMakeSize(ceil(w + 2 * PAD), ceil(h + 2 * PAD));
}

- (void) drawRect: (NSRect)r
{
  NSRect b = [self bounds];
  CGFloat lh = [self _lineHeight];

  /* Theme colours, as a menu would use. */
  [[NSColor controlBackgroundColor] set];
  NSRectFill(b);
  [[NSColor controlHighlightColor] set];
  NSFrameRect(b);

  CGFloat y = PAD;
  if ([_preedit length] > 0)
    {
      [_preedit drawAtPoint: NSMakePoint(PAD, PAD + 2) withAttributes: text_attrs(YES)];
      y = PAD + lh + PAD / 2;
      if ([_candidates count] > 0)
	{
	  [[NSColor gridColor] set];
	  NSRectFill(NSMakeRect(PAD, y - PAD / 2, b.size.width - 2 * PAD, 1));
	}
    }

  NSUInteger n = MIN([_candidates count], MAX_SHOWN);
  if (n == 0)
    return;
  /* Page the list so the selection is always visible. */
  NSInteger first = (_selected / MAX_SHOWN) * MAX_SHOWN;
  for (NSUInteger i = 0; i < n && first + i < [_candidates count]; i++)
    {
      NSInteger idx = first + i;
      NSRect row = NSMakeRect(1, y + i * lh, b.size.width - 2, lh);
      NSMutableDictionary *a = [text_attrs(NO) mutableCopy];
      if (idx == _selected)
	{
	  [[NSColor selectedMenuItemColor] set];
	  NSRectFill(row);
	  [a setObject: [NSColor selectedMenuItemTextColor] forKey: NSForegroundColorAttributeName];
	}
      NSString *label = [NSString stringWithFormat: @"%lu  %@",
				  (unsigned long)(i + 1),
				  [_candidates objectAtIndex: idx]];
      [label drawAtPoint: NSMakePoint(PAD, y + i * lh + 2) withAttributes: a];
    }
  if ([_candidates count] > MAX_SHOWN)
    {
      NSMutableDictionary *a = [text_attrs(NO) mutableCopy];
      [a setObject: [NSColor disabledControlTextColor] forKey: NSForegroundColorAttributeName];
      NSString *page = [NSString stringWithFormat: @"%ld / %lu", (long)(_selected + 1),
				 (unsigned long)[_candidates count]];
      [page drawAtPoint: NSMakePoint(PAD, y + n * lh + 2) withAttributes: a];
    }
}

@end

@implementation NBCandidatePanel
{
  NBCandidateView *_view;
}

+ (instancetype) sharedPanel
{
  static NBCandidatePanel *panel;
  if (panel == nil)
    panel = [[NBCandidatePanel alloc]
	      initWithContentRect: NSMakeRect(0, 0, 100, 30)
			styleMask: NSBorderlessWindowMask
			  backing: NSBackingStoreBuffered
			    defer: NO];
  return panel;
}

- (instancetype) initWithContentRect: (NSRect)r
			   styleMask: (NSUInteger)m
			     backing: (NSBackingStoreType)b
			       defer: (BOOL)d
{
  if ((self = [super initWithContentRect: r styleMask: m backing: b defer: d]) != nil)
    {
      _view = [[NBCandidateView alloc] initWithFrame: r];
      [self setContentView: _view];
      [self setLevel: NSPopUpMenuWindowLevel];
      [self setTitle: @"NBInputMethod"];
      [self setHidesOnDeactivate: YES];
      [self setReleasedWhenClosed: NO];
    }
  return self;
}

- (BOOL) canBecomeKeyWindow { return NO; }
- (BOOL) canBecomeMainWindow { return NO; }

- (void) showPreedit: (NSString *)preedit
	  candidates: (NSArray *)candidates
	    selected: (NSInteger)selected
	     atCaret: (NSRect)caret
{
  [_view setPreedit: preedit];
  [_view setCandidates: candidates];
  [_view setSelected: selected];
  NSSize s = [_view neededSize];
  /* Screen coordinates grow upwards: the panel's top at the caret's
     bottom. Keep it on the screen. */
  NSRect screen = [[NSScreen mainScreen] visibleFrame];
  NSPoint o = NSMakePoint(caret.origin.x, caret.origin.y - s.height - 2);
  if (o.y < NSMinY(screen))
    o.y = NSMaxY(caret) + 2;
  if (o.x + s.width > NSMaxX(screen))
    o.x = NSMaxX(screen) - s.width;
  if (o.x < NSMinX(screen))
    o.x = NSMinX(screen);
  [self setFrame: NSMakeRect(o.x, o.y, s.width, s.height) display: NO];
  [_view setNeedsDisplay: YES];
  if (![self isVisible])
    [self orderFront: nil];
  [self display];
}

- (void) hidePanel
{
  if ([self isVisible])
    [self orderOut: nil];
}

@end
