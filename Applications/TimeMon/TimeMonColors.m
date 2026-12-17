// Copyright 1994, 1997 Scott Hess.  Permission to use, copy, modify,
// and distribute this software and its documentation for any
// purpose and without fee is hereby granted, provided that this
// copyright notice appear in all copies.
// 
// Scott Hess makes no representations about the suitability of
// this software for any purpose.  It is provided "as is" without
// express or implied warranty.
//
#import "TimeMonColors.h"
#import "TimeMonWraps.h"
#import "NSColorExtensions.h"

@interface NSTextFieldCell (TimeMonTextFieldCell)
- (void)setColor:(NSColor *)color;
@end

#define NUM_COLORS 6

@implementation TimeMonColors
// Have to set up the cells and stuff manually since we're a
// custom view.
- (id)initWithFrame:(NSRect)frameRect
{
  self = [super initWithFrame:frameRect mode:0 cellClass:[NSTextFieldCell class] numberOfRows:1 numberOfColumns:NUM_COLORS];
  if (self) 
    {
      NSSize size = { 1, frameRect.size.height};
      [self setIntercellSpacing:size];
      size.width = ((int)frameRect.size.width - (NUM_COLORS - 2)) / NUM_COLORS;
      [self setCellSize:size];
      [self setAutosizesCells:YES];
      [[self window] setAcceptsMouseMovedEvents:YES];
      [self registerForDraggedTypes:[NSArray arrayWithObject:NSColorPboardType]];
    }
  return self;
}

- (BOOL)isFlipped
{
    return NO;
}

// The defaults keys (<title>Color, <title>Gray) of the swatches, in the
// order the graph draws them (I/O wait after nice), and their labels.
static const id titles[] = {
    @"Idle", @"Nice", @"User", @"System", @"IOWait", @"Border"
};

static NSString *labelForTitle(NSString *title)
{
  if ([title isEqualToString:@"Idle"])
    return NSLocalizedString(@"Idle", @"color swatch");
  if ([title isEqualToString:@"Nice"])
    return NSLocalizedString(@"Nice", @"color swatch");
  if ([title isEqualToString:@"User"])
    return NSLocalizedString(@"User", @"color swatch");
  if ([title isEqualToString:@"System"])
    return NSLocalizedString(@"System", @"color swatch");
  if ([title isEqualToString:@"IOWait"])
    return NSLocalizedString(@"I/O Wait", @"color swatch");
  return NSLocalizedString(@"Border", @"color swatch");
}

// The system font has no CJK glyphs, so its metrics underestimate the
// width of Japanese text: count each non-ASCII character as one em.
static CGFloat labelWidth(NSString *label, NSFont *font)
{
  CGFloat w = 0;
  NSUInteger i;

  for (i = 0; i < [label length]; i++) {
    unichar c = [label characterAtIndex:i];
    if (c > 0x7f)
      w += [font pointSize] * 1.1;
    else
      w += [[NSString stringWithCharacters:&c length:1]
             sizeWithAttributes:@{NSFontAttributeName:font}].width;
  }
  return w;
}

// The system font has no Japanese glyphs; text drawn through font
// fallback is measured too narrow and clipped by the cell. Use a font
// that has them.
static NSFont *swatchFont(CGFloat size)
{
  NSFont *f = [NSFont fontWithName:@"NotoSansCJKjp-Regular" size:size];
  return f ? f : [NSFont systemFontOfSize:size];
}

// Read the colors for each field and stuff them into it.
- (void)readColors
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

  if ([self numberOfColumns] < NUM_COLORS) {
    // The nib made the matrix with 5 cells
    while ([self numberOfColumns] < NUM_COLORS)
      [self addColumn];
    [self setCellSize:NSMakeSize(((int)NSWidth([self frame]) - (NUM_COLORS - 2)) / NUM_COLORS,
                                 NSHeight([self frame]))];
  }

  for(int i = 0; i < NUM_COLORS; i++) {
    NSTextFieldCell *tCell = [self cellAtRow:0 column:i];
    
    [tCell setBezeled:YES];
    [tCell setAlignment:NSCenterTextAlignment];
    [tCell setRefusesFirstResponder:YES];
    [tCell setDrawsBackground:YES];
    
    {
      // Shrink the font until the label fits in the swatch.
      CGFloat fs = [NSFont smallSystemFontSize];
      CGFloat avail = [self cellSize].width - 16;
      NSFont *font = swatchFont(fs);
      while (fs > 8 &&
             labelWidth(labelForTitle(titles[i]), font) > avail) {
        fs -= 0.5;
        font = swatchFont(fs);
      }
      [tCell setFont:font];
      [tCell setWraps:NO];
      [tCell setLineBreakMode:NSLineBreakByClipping];
      [tCell setStringValue:labelForTitle(titles[i])];
    }
    if ([self drawsBackground] != NO) {
      NSString *key = [NSString stringWithFormat:@"%@Color",titles[i]];
      NSString *string = [defaults objectForKey:key];
      [tCell setColor:[NSColor colorFromStringRepresentation:string]];
      // Otherwise, load grayscale information.
    } 
    else {
      NSString *key = [NSString stringWithFormat:@"%@Gray",titles[i]];
      CGFloat color = [defaults floatForKey:key];
      [tCell setColor:[NSColor colorWithCalibratedWhite:color alpha:1.0]];
    }
  }
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
  return YES;
}

- (BOOL)acceptsFirstResponder
{
  return YES;
}

- (BOOL)shouldDelayWindowOrderingForEvent:(NSEvent *)theEvent
{
  return YES;
}

// Intercept the mousedown and cause it to drag a color.  If
// double-click, pull up the color panel.
- (void)mouseDown:(NSEvent *)e 
{
  NSPoint   loc = [e locationInWindow];
  NSInteger row, col;
  NSColor   *color;
    
  // Find the color of the cell the click is in.
  loc = [self convertPoint:loc fromView:nil];
  [self getRow:&row column:&col forPoint:loc];
  color = [[self cellAtRow:row column:col] backgroundColor];
    
  // If it's a double-click, load the color into the color
  // panel and bring that panel up.
  if ([e clickCount] > 1) {
    id newVar = [NSColorPanel sharedColorPanel];
    [newVar setColor:color];
    [newVar orderFront:nil];
  }
  else {
    NSEvent *theEvent = e;
	
    // Get the next mouse up or dragged event.
    e = [[self window]
          nextEventMatchingMask:(NSLeftMouseUpMask|NSLeftMouseDraggedMask)];
	
    // If it was a drag, initiate the color drag from ourselves.
    if (e) {
      if ([e type] == NSLeftMouseDragged) {
        [NSColorPanel dragColor:color withEvent:theEvent fromView:self];
      }
    }
  }
}

- (NSDragOperation)draggingEntered:(id <NSDraggingInfo>)sender
{
    NSPasteboard *pboard;

    pboard = [sender draggingPasteboard];
    if ([[pboard types] indexOfObject:NSColorPboardType] != NSNotFound) 
      {
        return NSDragOperationAll;
      }
    return NSDragOperationNone;
}

- (NSDragOperation)draggingSourceOperationMaskForLocal:(BOOL)isLocal
{
  return NSDragOperationGeneric;
}

- (BOOL)performDragOperation:(id <NSDraggingInfo>)sender
{
  NSInteger		row, col;
  NSPoint		loc = [sender draggingLocation];
  NSTextFieldCell	*tCell;
  NSUserDefaults	*defaults = [NSUserDefaults standardUserDefaults];
  NSPasteboard		*pasteboard = [sender draggingPasteboard];
  NSColor		*color = nil;

  if ([[pasteboard types] containsObject:NSColorPboardType]) {
    color = [NSColor colorFromPasteboard:pasteboard];
  }
  else {
    NSLog(@"No color");
    return NO;
  }

  // Find the cell for the point.
  loc = [self convertPoint:loc fromView:nil];
  [self getRow:&row column:&col forPoint:loc];
  if (row < 0 || col < 0 || col >= NUM_COLORS) {
    return NO;
  }
  tCell = [self cellAtRow:row column:col];

  // Set the color for the cell and redraw it.
  [tCell setColor:color];
  [self lockFocus];
  [self drawCellInside:tCell];
  [[self window] flushWindow];
  [self unlockFocus];

  // If self is in a color window, save color information.
  if ([self shouldDrawColor]) {
    [defaults setObject:[color stringRepresentation]
                 forKey:[NSString stringWithFormat:@"%@Color",titles[col]]];
    // Otherwise, save grayscale information.
  } 
  else {
    CGFloat gray, alpha;
    [[color colorUsingColorSpaceName:NSCalibratedWhiteColorSpace]
      getWhite:&gray
         alpha:&alpha];
    [defaults setFloat:gray
                forKey:[NSString stringWithFormat:@"%@Gray",titles[col]]];
  }
  [defaults synchronize];
    
  return YES;
}

- (void)concludeDragOperation:(id <NSDraggingInfo>)sender
{
  [[NSApp delegate] display];
}
@end

@implementation NSTextFieldCell (TimeMonTextFieldCell)
// Set the colors for the field.  Adjust the foreground color
// so that it's visible against the background.
- (void)setColor:(NSColor *)color
{
  CGFloat gray, white;
  CGFloat r, g, b;
    
  // Remove any alpha component.
  color = [color colorWithAlphaComponent:1.0];
    
  // Get the grayscale version.
  gray = [[color colorUsingColorSpaceName:NSCalibratedWhiteColorSpace]
           whiteComponent];

  // Set the text to be visible.
  white = (gray <= 0.30 ? NSWhite : NSBlack);
  [self setTextColor:[NSColor colorWithCalibratedWhite:white alpha:1.0]];
    
  // Set the color and gray for the field.
  [self setBackgroundColor:color];
    
  // Tell the windowserver code that we want to use this
  // color for drawing the appropriate element.  [Note that
  // stringValue should be one of "Idle", "Nice", "User", or
  // "System".]
  [[color colorUsingColorSpaceName:NSCalibratedRGBColorSpace] getRed:&r
                                                               green:&g
                                                                blue:&b
                                                               alpha:NULL];
}
@end

