/*
  WDLayout.m
  WriteMDOL: what the layout mode does with the text: fonts, rulers,
  pictures.  Nothing here knows Markdown.
*/

#import "WDDocument.h"
#import "WDText.h"

@implementation WDDocument (Layout)

/* new attributes for the selection (or for what is typed next) */
- (void) font: (NSFont *(^)(NSFont *f))f name: (NSString *)name
{
  NSTextView *tv = [self textView];
  NSTextStorage *ts = [tv textStorage];
  NSRange r = [tv selectedRange];
  if (r.length && [tv shouldChangeTextInRange:r replacementString:nil]) {
    [ts beginEditing];
    for (NSUInteger x = r.location; x < NSMaxRange(r); ) {
      NSRange q;
      NSFont *o = [ts attribute:NSFontAttributeName atIndex:x longestEffectiveRange:&q inRange:r];
      [ts addAttribute:NSFontAttributeName value:f(o ? o : [WDStyler bodyFont]) range:q];
      x = NSMaxRange(q);
    }
    [ts endEditing];
    [tv didChangeText];
    [[self undoManager] setActionName:_(name)];
  }
  NSMutableDictionary *t = [[tv typingAttributes] mutableCopy];
  NSFont *o = t[NSFontAttributeName];
  t[NSFontAttributeName] = f(o ? o : [WDStyler bodyFont]);
  [tv setTypingAttributes:t];
  [[NSFontManager sharedFontManager] setSelectedFont:t[NSFontAttributeName] isMultiple:NO];
}
- (void) rulers: (void (^)(NSMutableParagraphStyle *p, NSFont *f))f name: (NSString *)name
{
  NSTextView *tv = [self textView];
  NSTextStorage *ts = [tv textStorage];
  NSRange r = [[ts string] paragraphRangeForRange:[tv selectedRange]];
  NSParagraphStyle *none = [NSParagraphStyle defaultParagraphStyle];
  if (r.length && [tv shouldChangeTextInRange:r replacementString:nil]) {
    [ts beginEditing];
    for (NSUInteger x = r.location; x < NSMaxRange(r); ) {
      NSRange q = [[ts string] paragraphRangeForRange:NSMakeRange(x, 0)];
      NSParagraphStyle *o = [ts attribute:NSParagraphStyleAttributeName atIndex:x effectiveRange:NULL];
      NSMutableParagraphStyle *p = [o ? o : none mutableCopy];
      f(p, [ts attribute:NSFontAttributeName atIndex:x effectiveRange:NULL]);
      [ts addAttribute:NSParagraphStyleAttributeName value:p range:q];
      x = NSMaxRange(q);
    }
    [ts endEditing];
    [tv didChangeText];
    [[self undoManager] setActionName:_(name)];
  }
  NSMutableDictionary *t = [[tv typingAttributes] mutableCopy];
  NSParagraphStyle *o = t[NSParagraphStyleAttributeName];
  NSMutableParagraphStyle *p = [o ? o : none mutableCopy];
  f(p, t[NSFontAttributeName]);
  t[NSParagraphStyleAttributeName] = p;
  [tv setTypingAttributes:t];
  [tv updateRuler];
  [self layoutMoved];
}

- (NSDictionary *) here
{
  NSTextView *tv = [self textView];
  NSRange r = [tv selectedRange];
  if (r.length && NSMaxRange(r) <= [[tv textStorage] length]) return [[tv textStorage] attributesAtIndex:r.location effectiveRange:NULL];
  return [tv typingAttributes];
}

- (void) layoutBold: (id)s
{
  NSFontManager *fm = [NSFontManager sharedFontManager];
  BOOL on = ([fm traitsOfFont:[self here][NSFontAttributeName]] & NSBoldFontMask) != 0;
  [self font:^NSFont *(NSFont *f) {
    BOOL sl = [WDText isSlanted:f];
    NSFont *n = [fm convertFont:sl ? [NSFont fontWithName:[f fontName] size:[f pointSize]] : f
                    toHaveTrait:on ? NSUnboldFontMask : NSBoldFontMask];
    return sl ? [WDText slanted:n] : n;
  } name:@"Bold"];
}
- (void) layoutItalic: (id)s
{
  NSFontManager *fm = [NSFontManager sharedFontManager];
  BOOL on = [WDText isSlanted:[self here][NSFontAttributeName]];
  [self font:^NSFont *(NSFont *f) {
    if (!on) return [WDText slanted:f];
    return [fm convertFont:[NSFont fontWithName:[f fontName] size:[f pointSize]] toHaveTrait:NSUnitalicFontMask];
  } name:@"Italic"];
}
- (void) setSize: (CGFloat (^)(CGFloat z))g
{
  [self font:^NSFont *(NSFont *f) {
    CGFloat z = MAX(6, MIN(200, g([f pointSize])));
    NSFont *n = [NSFont fontWithName:[f fontName] size:z];
    return [WDText isSlanted:f] ? [WDText slanted:n] : n;
  } name:@"Size"];
  [self layoutMoved];
}
- (void) layoutSize: (id)s { CGFloat z = [[s selectedItem] tag]; [self setSize:^CGFloat (CGFloat o) { return z; }]; [self backToText]; }
- (void) layoutBigger: (id)s { [self setSize:^CGFloat (CGFloat o) { return rint(o) + (o < 24 ? 1 : 4); }]; }
- (void) layoutSmaller: (id)s { [self setSize:^CGFloat (CGFloat o) { return rint(o) - (o <= 24 ? 1 : 4); }]; }
- (void) backToText { [[[self textView] window] makeFirstResponder:[self textView]]; }

- (void) layoutAlign: (id)s
{
  static const NSTextAlignment k[] = {NSLeftTextAlignment, NSCenterTextAlignment, NSRightTextAlignment, NSJustifiedTextAlignment};
  NSTextAlignment a = k[[s tag] & 3];
  [self rulers:^(NSMutableParagraphStyle *p, NSFont *f) { [p setAlignment:a]; } name:@"Alignment"];
}
/* tag: tenths of a line */
- (void) layoutSpacing: (id)s
{
  int t = [s isKindOfClass:[NSPopUpButton class]] ? [[s selectedItem] tag] : [s tag];
  [self rulers:^(NSMutableParagraphStyle *p, NSFont *f) {
    [p setLineSpacing:rint((t - 10) / 10.0 * [(f ? f : [WDStyler bodyFont]) defaultLineHeightForFont])];
  } name:@"Line Spacing"];
  [self backToText];
}
- (int) spacingHere
{
  NSDictionary *a = [self here];
  NSFont *f = a[NSFontAttributeName];
  return rint(10 + 10 * [a[NSParagraphStyleAttributeName] lineSpacing] / [(f ? f : [WDStyler bodyFont]) defaultLineHeightForFont]);
}
/* the paragraph as at the beginning */
- (void) layoutPlain: (id)sender
{
  NSTextView *tv = [self textView];
  NSTextStorage *ts = [tv textStorage];
  NSRange r = [[ts string] paragraphRangeForRange:[tv selectedRange]];
  if (r.length && [tv shouldChangeTextInRange:r replacementString:nil]) {
    [ts beginEditing];
    for (NSUInteger x = r.location; x < NSMaxRange(r); ) {
      NSRange q;
      id t = [ts attribute:NSAttachmentAttributeName atIndex:x longestEffectiveRange:&q inRange:r];
      NSMutableDictionary *d = [[WDText plain] mutableCopy];
      if (t) d[NSAttachmentAttributeName] = t;
      [ts setAttributes:d range:q];
      x = NSMaxRange(q);
    }
    [ts endEditing];
    [tv didChangeText];
    [[self undoManager] setActionName:_(@"Remove Layout")];
  }
  [tv setTypingAttributes:[WDText plain]];
  [tv updateRuler];
  [self layoutMoved];
}

- (void) layoutPicture: (id)sender
{
  NSOpenPanel *p = [NSOpenPanel openPanel];
  [p setTitle:_(@"Insert Picture")];
  if ([p runModalForTypes:[NSImage imageFileTypes]] == NSOKButton) [self layoutPictureFile:[p filename]];
}
- (void) layoutPictureFile: (NSString *)path
{
  NSTextView *tv = [self textView];
  NSFileWrapper *w = [[NSFileWrapper alloc] initWithPath:path];
  if (![w isRegularFile]) { NSBeep(); return; }
  [w setPreferredFilename:[path lastPathComponent]];
  NSTextAttachment *t = [[NSTextAttachment alloc] initWithFileWrapper:w];
  NSMutableDictionary *d = [[tv typingAttributes] mutableCopy];
  d[NSAttachmentAttributeName] = t;
  NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"\uFFFC" attributes:d];
  [WDText fitPictures:s];
  NSRange r = [tv selectedRange];
  if (![tv shouldChangeTextInRange:r replacementString:[s string]]) return;
  [[tv textStorage] replaceCharactersInRange:r withAttributedString:s];
  [tv didChangeText];
  [[self undoManager] setActionName:_(@"Insert Picture")];
  [tv setSelectedRange:NSMakeRange(r.location + 1, 0)];
  [d removeObjectForKey:NSAttachmentAttributeName];
  [tv setTypingAttributes:d];
}

- (BOOL) validateLayoutItem: (NSMenuItem *)i
{
  SEL a = [i action];
  NSDictionary *d = [self here];
  NSFont *f = d[NSFontAttributeName];
  BOOL on = NO;
  if (a == @selector(layoutBold:)) on = ([[NSFontManager sharedFontManager] traitsOfFont:f] & NSBoldFontMask) != 0;
  else if (a == @selector(layoutItalic:)) on = [WDText isSlanted:f];
  else if (a == @selector(layoutSpacing:)) on = [self spacingHere] == [i tag];
  else if (a == @selector(layoutAlign:)) {
    NSTextAlignment t = [d[NSParagraphStyleAttributeName] alignment];
    int n = t == NSCenterTextAlignment ? 1 : t == NSRightTextAlignment ? 2 : t == NSJustifiedTextAlignment ? 3 : 0;
    on = n == [i tag];
  } else return YES;
  [i setState:on ? NSOnState : NSOffState];
  return YES;
}
@end
