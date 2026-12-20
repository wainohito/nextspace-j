#import "NBCandidatePanel.h"

#define PAD 6.0
#define MAX_SHOWN 9

@interface NBCandidateView : NSView
@property (nonatomic, copy) NSString *preedit;
@property (nonatomic, copy) NSArray *candidates;
@property (nonatomic, copy) NSArray *notes;
@property (nonatomic, copy) NSString *badge;
@property (nonatomic) BOOL suggestions;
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

/* Candidate idx as its row shows it (the number on the page). */
- (NSString *) _label: (NSInteger)idx
{
  if (_suggestions)
    return [_candidates objectAtIndex: idx];
  return [NSString stringWithFormat: @"%ld  %@", (long)(idx % MAX_SHOWN + 1),
		   [_candidates objectAtIndex: idx]];
}

- (NSString *) _note: (NSInteger)idx
{
  return idx < (NSInteger)[_notes count] ? [_notes objectAtIndex: idx] : @"";
}

static NSDictionary *
note_attrs(NSString *note, BOOL selected)
{
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  [a setObject: [NSFont systemFontOfSize: 12] forKey: NSFontAttributeName];
  /* Mozlumi's colour for its typo fixes (typo_candidate_color) */
  NSColor *typo = [NSColor colorWithCalibratedRed: 0x8e / 255.0 green: 0x5c / 255.0
					     blue: 0xc4 / 255.0 alpha: 1];
  /* on the selection: light on a dark one, the colour on a light one
     (the NeXT theme's is white) */
  NSColor *bg = [[NSColor selectedMenuItemColor]
		  colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
  BOOL dark = bg != nil && [bg brightnessComponent] < 0.6;
  NSColor *c = [note isEqual: @"補正"]
    ? (selected && dark ? [NSColor colorWithCalibratedRed: 0.92 green: 0.86 blue: 1 alpha: 1] : typo)
    : (selected ? [NSColor selectedMenuItemTextColor] : [NSColor disabledControlTextColor]);
  [a setObject: c forKey: NSForegroundColorAttributeName];
  return a;
}

/* The line under the list. */
- (NSString *) _footer
{
  if (_suggestions && [_candidates count] > 0)
    return @"Tab で選択";
  if ([_candidates count] > MAX_SHOWN)
    return [NSString stringWithFormat: @"%ld / %lu", (long)(_selected + 1),
		     (unsigned long)[_candidates count]];
  return nil;
}

- (NSInteger) _first
{
  return _selected < 0 ? 0 : (_selected / MAX_SHOWN) * MAX_SHOWN;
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
  BOOL hasBadge = [_badge length] > 0;
  if (hasBadge)
    w = MAX(w, [_badge sizeWithAttributes: text_attrs(NO)].width + 8);
  NSInteger first = [self _first];
  NSUInteger n = MIN([_candidates count] - first, MAX_SHOWN);
  if ([_candidates count] == 0)
    n = 0;
  for (NSUInteger i = 0; i < n; i++)
    {
      NSString *note = [self _note: first + i];
      CGFloat nw = [note length] ? [note sizeWithAttributes: note_attrs(note, NO)].width + 12 : 0;
      w = MAX(w, [[self _label: first + i] sizeWithAttributes: text_attrs(NO)].width + nw);
    }
  /* A page number when the list is longer than one page. */
  NSString *footer = [self _footer];
  if (footer != nil)
    w = MAX(w, MAX(60, [footer sizeWithAttributes: text_attrs(NO)].width));
  CGFloat h = (hasPreedit ? lh + PAD : 0) + (hasBadge ? lh + PAD : 0) + n * lh
    + (footer != nil ? lh : 0);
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
      if ([_candidates count] > 0 || [_badge length] > 0)
	{
	  [[NSColor gridColor] set];
	  NSRectFill(NSMakeRect(PAD, y - PAD / 2, b.size.width - 2 * PAD, 1));
	}
    }
  if ([_badge length] > 0)
    {
      /* Mozlumi's badge: white on its colour */
      NSMutableDictionary *a = [text_attrs(NO) mutableCopy];
      [a setObject: [NSColor whiteColor] forKey: NSForegroundColorAttributeName];
      NSSize bs = [_badge sizeWithAttributes: a];
      [[NSColor colorWithCalibratedRed: 0x8e / 255.0 green: 0x5c / 255.0
				  blue: 0xc4 / 255.0 alpha: 1] set];
      NSRectFill(NSMakeRect(PAD, y + 1, bs.width + 8, lh - 2));
      [_badge drawAtPoint: NSMakePoint(PAD + 4, y + 2) withAttributes: a];
      y += lh + PAD / 2;
      if ([_candidates count] > 0)
	{
	  [[NSColor gridColor] set];
	  NSRectFill(NSMakeRect(PAD, y - PAD / 2, b.size.width - 2 * PAD, 1));
	}
    }

  if ([_candidates count] == 0)
    return;
  /* Page the list so the selection is always visible. */
  NSInteger first = [self _first];
  NSUInteger n = MIN([_candidates count] - first, MAX_SHOWN);
  for (NSUInteger i = 0; i < n; i++)
    {
      NSInteger idx = first + i;
      NSRect row = NSMakeRect(1, y + i * lh, b.size.width - 2, lh);
      NSMutableDictionary *a = [text_attrs(NO) mutableCopy];
      BOOL sel = idx == _selected;
      if (sel)
	{
	  [[NSColor selectedMenuItemColor] set];
	  NSRectFill(row);
	  [a setObject: [NSColor selectedMenuItemTextColor] forKey: NSForegroundColorAttributeName];
	}
      NSString *label = [self _label: idx];
      [label drawAtPoint: NSMakePoint(PAD, y + i * lh + 2) withAttributes: a];
      NSString *note = [self _note: idx];
      if ([note length] > 0)
	{
	  CGFloat x = PAD + [label sizeWithAttributes: a].width + 12;
	  [note drawAtPoint: NSMakePoint(x, y + i * lh + 4) withAttributes: note_attrs(note, sel)];
	}
    }
  NSString *footer = [self _footer];
  if (footer != nil)
    {
      NSMutableDictionary *a = [text_attrs(NO) mutableCopy];
      [a setObject: [NSColor disabledControlTextColor] forKey: NSForegroundColorAttributeName];
      [footer drawAtPoint: NSMakePoint(PAD, y + n * lh + 2) withAttributes: a];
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
  [self showPreedit: preedit candidates: candidates notes: nil selected: selected
	      badge: nil suggestions: NO atCaret: caret];
}

- (void) showPreedit: (NSString *)preedit
	  candidates: (NSArray *)candidates
	       notes: (NSArray *)notes
	    selected: (NSInteger)selected
	       badge: (NSString *)badge
	 suggestions: (BOOL)suggestions
	     atCaret: (NSRect)caret
{
  [_view setPreedit: preedit];
  [_view setCandidates: candidates];
  [_view setNotes: notes];
  [_view setBadge: badge];
  [_view setSuggestions: suggestions];
  [_view setSelected: selected];
  /* The view's size, in the window's frame (GNUstep scales it when
     GSScaleFactor is not 1: HiDPI). */
  NSSize s = [self frameRectForContentRect:
		     (NSRect){NSZeroPoint, [_view neededSize]}].size;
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
