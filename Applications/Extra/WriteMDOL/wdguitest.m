/*
  wdguitest.m
  WriteMDOL's tests of the document (they need a display): make guitest.
  Editing, undo, sections of the outline, RTFD and back, PDF.
*/

#import "WDDocument.h"
#import "WDText.h"
#import "WDStyler.h"
#import "WDRuler.h"
#import "WDOutline.h"
#import "WDTablePanel.h"

@interface WDDocument (Test)
- (void) setStyle: (NSString *)s;
- (void) toggleStrong: (id)s;
- (void) toggleBullets: (id)s;
- (void) pasteMarkdown: (id)s;
- (void) insertRule: (id)s;
- (void) insertBlock: (NSAttributedString *)b name: (NSString *)n;
@end

static int checks, failures;
static NSString *dir;

static void same(const char *what, NSString *got, NSString *want)
{
  checks++;
  if ([got isEqualToString:want]) return;
  failures++;
  printf("FAIL %s\n--- got\n%s\n--- want\n%s\n", what, [got UTF8String], [want UTF8String]);
}
static void yes(const char *what, BOOL ok)
{
  checks++;
  if (!ok) { failures++; printf("FAIL %s\n", what); }
}
static WDDocument *with(NSString *md)
{
  NSString *p = [dir stringByAppendingPathComponent:@"a.md"];
  [md writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  WDDocument *d = [[WDDocument alloc] initWithContentsOfURL:[NSURL fileURLWithPath:p] ofType:@"Markdown" error:NULL];
  [d makeWindowControllers];
  [[d undoManager] setGroupsByEvent:NO];
  [d goTo:WDMarkdownMode];
  return d;
}
static NSString *text(WDDocument *d)
{
  NSFileWrapper *w = [d fileWrapperOfType:@"Markdown" error:NULL];
  return [[NSString alloc] initWithData:[w regularFileContents] encoding:NSUTF8StringEncoding];
}
/* one action of the user: one undo */
static void act(WDDocument *d, void (^f)(NSTextView *tv))
{
  [[d undoManager] beginUndoGrouping];
  f([d textView]);
  [[d undoManager] endUndoGrouping];
}
static void caret(WDDocument *d, NSString *at)
{
  NSRange r = [[[d textView] string] rangeOfString:at];
  [[d textView] setSelectedRange:NSMakeRange(r.location, 0)];
}
/* the action gives want; undo what was, redo want again */
static void check(const char *what, NSString *md, NSString *at, NSString *want, void (^f)(WDDocument *d, NSTextView *tv))
{
  WDDocument *d = with(md);
  caret(d, at);
  act(d, ^(NSTextView *tv) { f(d, tv); });
  same(what, text(d), want);
  [[d undoManager] undo];
  same([[NSString stringWithFormat:@"%s: undo", what] UTF8String], text(d), md);
  [[d undoManager] redo];
  same([[NSString stringWithFormat:@"%s: redo", what] UTF8String], text(d), want);
  [d close];
}

static void raised(NSException *e)
{
  printf("EXCEPTION %s\n", [[e description] UTF8String]);
  exit(2);
}

int main(int argc, const char **argv)
{
  @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    [NSApplication sharedApplication];
    NSSetUncaughtExceptionHandler(raised);
    dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSProcessInfo processInfo] globallyUniqueString]];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];

    /* keys */
    check("return after heading", @"# A\n\nb\n", @"\n", @"# A\n\nx\n\nb\n", ^(WDDocument *d, NSTextView *tv) {
      [tv insertNewline:nil]; [tv insertText:@"x"]; });
    check("return in item", @"1. a\n2. b\n", @"\n", @"1. a\n2. x\n3. b\n", ^(WDDocument *d, NSTextView *tv) {
      [tv insertNewline:nil]; [tv insertText:@"x"]; });
    check("return in done task", @"- [x] a\n", @"zz", @"- [x] a\n- [ ] x\n", ^(WDDocument *d, NSTextView *tv) {
      [tv setSelectedRange:NSMakeRange(1, 0)]; [tv insertNewline:nil]; [tv insertText:@"x"]; });
    check("tab", @"- a\n- b\n", @"b", @"- a\n  - b\n", ^(WDDocument *d, NSTextView *tv) { [tv insertTab:nil]; });
    check("delete at item", @"- a\n- b\n", @"b", @"- a\n\nb\n", ^(WDDocument *d, NSTextView *tv) { [tv deleteBackward:nil]; });
    check("join heading and text", @"# A\n\nb *c*\n", @"b", @"# Ab *c*\n", ^(WDDocument *d, NSTextView *tv) { [tv deleteBackward:nil]; });
    check("join text and heading", @"a\n\n## B\n\nc\n", @"B", @"aB\n\nc\n", ^(WDDocument *d, NSTextView *tv) {
      [d setStyle:@"body"]; [tv deleteBackward:nil]; });
    check("markdown typed", @"a\n\nb\n", @"b", @"a\n\n### b\n", ^(WDDocument *d, NSTextView *tv) {
      [tv insertText:@"#"]; [tv insertText:@"#"]; [tv insertText:@"#"]; [tv insertText:@" "]; });

    /* styles and marks */
    check("bold", @"one two three\n", @"two", @"one **two** three\n", ^(WDDocument *d, NSTextView *tv) {
      [tv setSelectedRange:NSMakeRange(4, 3)]; [d toggleStrong:nil]; });
    check("bold off", @"one **two** three\n", @"two", @"one two three\n", ^(WDDocument *d, NSTextView *tv) {
      [tv setSelectedRange:NSMakeRange(4, 3)]; [d toggleStrong:nil]; });
    check("bullets", @"a\n\nb\n\nc\n", @"a", @"- a\n- b\n\nc\n", ^(WDDocument *d, NSTextView *tv) {
      [tv setSelectedRange:NSMakeRange(0, 3)]; [d toggleBullets:nil]; });
    check("rule", @"a\n\nb\n", @"b", @"a\n\nb\n\n---\n", ^(WDDocument *d, NSTextView *tv) { [d insertRule:nil]; });
    check("delete over blocks", @"# A\n\nab\n\n- c\n- d\n", @"b", @"# A\n\nad\n", ^(WDDocument *d, NSTextView *tv) {
      [tv setSelectedRange:NSMakeRange(3, 4)]; [tv delete:nil]; });

    /* sections */
    NSString *three = @"# A\n\na\n\n## A1\n\na1\n\n# B\n\nb\n";
    check("demote with its headings", three, @"A", @"## A\n\na\n\n### A1\n\na1\n\n# B\n\nb\n", ^(WDDocument *d, NSTextView *tv) { [d demote:nil]; });

    /* blocks: "from" with its children, moved; | is where it is dropped */
    {
      struct { const char *what, *text; int i, n, k, under; const char *want; } c[] = {
        {"line down", "a\nb\nc\n", 0, 1, 2, -1, "b\na\nc\n"},
        {"to the end, no newline there", "a\nb\nc", 0, 1, 3, -1, "b\nc\na"},
        {"to the beginning", "a\nb\nc", 2, 1, 0, -1, "c\na\nb"},
        {"apart stays apart", "a\n\nb\n\nc\n", 2, 1, 0, -1, "c\n\na\n\nb\n"},
        {"apart into lines", "a\nb\n\nc\n", 2, 1, 1, -1, "a\n\nc\n\nb\n"},
        {"with children", "a\n\ta1\n\ta2\nb\n", 0, 3, 4, -1, "b\na\n\ta1\n\ta2\n"},
        {"under another", "a\n\ta1\nb\n\tb1\n", 2, 2, 2, 0, "a\n\ta1\n\tb\n\t\tb1\n"},
        {"out of it", "a\n\ta1\nb\n", 1, 1, 3, -1, "a\nb\na1\n"},
        {"spaces", "a\n  a1\nb\n", 2, 1, 1, 0, "a\n  b\n  a1\n"},
        {"marks are characters", "# A\ntext\n# B\n", 0, 1, 3, -1, "text\n# B\n# A\n"},
        {"empty lines at both ends stay", "\n\na\nb\n\n\n", 0, 1, 2, -1, "\n\nb\na\n\n\n"},
      };
      for (int x = 0; x < (int)(sizeof c / sizeof *c); x++) {
        WDBlocks *b = [[WDBlocks alloc] initWithText:@(c[x].text)];
        same(c[x].what, [b text], @(c[x].text));
        [b move:NSMakeRange(c[x].i, c[x].n) before:c[x].k under:c[x].under < 0 ? nil : b.all[c[x].under] at:NULL];
        same(c[x].what, [b text], @(c[x].want));
      }
      /* any moves lose no line; there and back */
      srandom(1);
      WDBlocks *b = [[WDBlocks alloc] initWithText:@"a\n\nb\n\tc\n\t\td\n\te\n\nf\n  g\nh\n\n\ni"];
      NSArray *(^titles)(void) = ^{ return [[b.all valueForKey:@"title"] sortedArrayUsingSelector:@selector(compare:)]; };
      NSArray *was = titles();
      int moves = 0;
      BOOL ok = YES;
      for (int x = 0; x < 3000; x++) {
        NSUInteger i = random() % [b.all count], e = [b end:i], at;
        BOOL did = random() % 3 ? [b move:NSMakeRange(i, e - i) by:random() % 2 ? 1 : -1 at:&at]
                                : [b shift:NSMakeRange(i, e - i) by:random() % 2 ? 1 : -1];
        moves += did;
        ok = ok && [titles() isEqual:was] && ![[b text] hasSuffix:@"\n"];
      }
      printf("%d random moves\n", moves);
      yes("no line lost", ok);
    }

    /* files as they were: line endings, no last newline, a mark, Shift JIS */
    for (NSString *t in @[@"a\r\n\r\n* b\r\n", @"a\n\nlast", @"", @"\ufeffx\n", @"```\n\n```\n", @"| a | b |\n|---|---|\n| 1 | 2 |\n"]) {
      NSString *p = [dir stringByAppendingPathComponent:@"b.md"];
      NSData *in = [t dataUsingEncoding:NSUTF8StringEncoding];
      [in writeToFile:p atomically:YES];
      WDDocument *d = [[WDDocument alloc] initWithContentsOfURL:[NSURL fileURLWithPath:p] ofType:@"Markdown" error:NULL];
      [d makeWindowControllers];
      yes("saves", [d writeToURL:[NSURL fileURLWithPath:p] ofType:@"Markdown" error:NULL]);
      yes([[NSString stringWithFormat:@"same bytes: %@", t] UTF8String], [[NSData dataWithContentsOfFile:p] isEqualToData:in]);
      [d close];
    }

    /* RTFD and back */
    NSImage *im = [[NSImage alloc] initWithSize:NSMakeSize(20, 10)];
    [im addRepresentation:[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:20 pixelsHigh:10 bitsPerSample:8 samplesPerPixel:3
                             hasAlpha:NO isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0]];
    [[im TIFFRepresentation] writeToFile:[dir stringByAppendingPathComponent:@"p.tiff"] atomically:YES];
    NSString *all = @"# 見出し\n\n本文 **太字** *斜体* ~~x~~ `code` [link](http://a.b) \\*y\n\n- a\n  1. b\n  2. c\n- [x] d\n\n> q\n>\n> > r\n\n"
                     "```c\nint x;\n\ny\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n---\n\n![絵](p.tiff) end\n\n<div>raw</div>\n\nlast 𠮷\n";
    WDDocument *d = with(all);
    NSString *rp = [dir stringByAppendingPathComponent:@"c.rtfd"];

    /* ways: only through the text; nothing changes on them */
    yes("markdown to layout: no", ![d goTo:WDLayoutMode] && [d mode] == WDMarkdownMode);
    yes("markdown to outline: no", ![d goTo:WDOutlineMode] && [d mode] == WDMarkdownMode);
    yes("to text", [d goTo:WDTextMode]);
    same("as it was after Markdown", [[d textView] string], all);
    yes("to layout", [d goTo:WDLayoutMode]);
    same("the layout shows the characters", [[d textView] string], all);
    yes("no layout yet", ![WDText hasLayout:[[d textView] textStorage]]);

    /* a layout, kept through the other modes and in RTFD */
    NSTextView *tv = [d textView];
    [tv setSelectedRange:[[tv string] rangeOfString:@"見出し"]];
    act(d, ^(NSTextView *v) { [d layoutBold:nil]; });
    act(d, ^(NSTextView *v) { [d layoutBigger:nil]; });
    act(d, ^(NSTextView *v) { NSButton *b = [NSButton new]; [b setTag:1]; [d layoutAlign:b]; });
    [tv setSelectedRange:[[tv string] rangeOfString:@"太字"]];
    act(d, ^(NSTextView *v) { [d layoutItalic:nil]; });
    [tv setSelectedRange:[[tv string] rangeOfString:@"last"]];
    act(d, ^(NSTextView *v) { NSMenuItem *i = [NSMenuItem new]; [i setTag:20]; [d layoutSpacing:i]; });
    [tv setSelectedRange:NSMakeRange([[tv string] rangeOfString:@"end\n\n<div"].location, 0)];
    act(d, ^(NSTextView *v) { [d layoutPictureFile:[dir stringByAppendingPathComponent:@"p.tiff"]]; });
    NSString *(^looks)(WDDocument *) = ^(WDDocument *x) {
      NSTextStorage *s = [[x textView] textStorage];
      NSMutableString *o = [NSMutableString string];
      for (NSString *w in @[@"見出し", @"太字", @"本文", @"last", @"\uFFFC"]) {
        NSRange q = [[s string] rangeOfString:w];
        if (!q.length) { [o appendFormat:@"%@: none\n", w]; continue; }
        NSDictionary *y = [s attributesAtIndex:q.location effectiveRange:NULL];
        NSFont *f = y[NSFontAttributeName];
        NSParagraphStyle *p = y[NSParagraphStyleAttributeName];
        [o appendFormat:@"%@: %@ %g slanted %d align %d spacing %g picture %d\n", w, [f fontName], [f pointSize], [WDText isSlanted:f],
          (int)[p alignment] == NSCenterTextAlignment, [p lineSpacing], y[NSAttachmentAttributeName] != nil];
      }
      return o;
    };
    NSString *look = looks(d);
    printf("%s", [look UTF8String]);
    yes("has a layout", [WDText hasLayout:[tv textStorage]]);
    same("the text is the same", text(d), all);
    [d goTo:WDTextMode]; [d goTo:WDLayoutMode];
    same("layout after text", looks(d), look);
    [d goTo:WDTextMode]; [d goTo:WDMarkdownMode];
    caret(d, @"b\n");
    act(d, ^(NSTextView *v) { [v insertText:@"B"]; });
    [d goTo:WDTextMode];
    same("edited in Markdown", text(d), [all stringByReplacingOccurrencesOfString:@"1. b" withString:@"1. Bb"]);
    act(d, ^(NSTextView *v) { [v setSelectedRange:[[v string] rangeOfString:@"Bb"]]; [v insertText:@"b"]; });
    act(d, ^(NSTextView *v) { [v setSelectedRange:NSMakeRange(0, 0)]; [v insertText:@"first\n\n"]; });
    [d goTo:WDLayoutMode];
    same("layout after editing the text and the Markdown", looks(d), look);
    NSError *e = nil;
    yes("writes RTFD", [d writeToURL:[NSURL fileURLWithPath:rp] ofType:@"RTFD" error:&e]);
    [d close];
    d = [[WDDocument alloc] initWithContentsOfURL:[NSURL fileURLWithPath:rp] ofType:@"RTFD" error:NULL];
    [d makeWindowControllers];
    yes("opens as text", [d mode] == WDTextMode);
    same("RTFD: the text", text(d), [@"first\n\n" stringByAppendingString:all]);
    [d goTo:WDLayoutMode];
    same("RTFD: the layout", looks(d), look);
    [d goTo:WDTextMode];
    for (int m = WDTextMode; m <= WDOutlineMode; m++) {
      NSString *q = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"m%d.pdf", m]];
      yes("PDF of a mode", [d writePDF:q mode:m]);
    }
    [d close];

    /* the outline mode: lines of the text, whatever they are */
    d = with(three);
    [d goTo:WDTextMode]; [d goTo:WDLayoutMode];
    act(d, ^(NSTextView *v) { [v setSelectedRange:[[v string] rangeOfString:@"a1\n"]]; [d layoutBold:nil]; });
    [d goTo:WDTextMode];
    [[d textView] setSelectedRange:NSMakeRange([three rangeOfString:@"a1"].location, 0)];
    [d goTo:WDOutlineMode];
    act(d, ^(NSTextView *v) { [d moveUp:nil]; });
    NSString *up = @"# A\n\na\n\na1\n\n## A1\n\n# B\n\nb\n";
    same("line up", text(d), up);
    act(d, ^(NSTextView *v) { [d demote:nil]; });
    same("line deeper", text(d), @"# A\n\na\n\n\ta1\n\n## A1\n\n# B\n\nb\n");
    [[d undoManager] undo];
    same("deeper: undo", text(d), up);
    [[d undoManager] undo];
    same("up: undo", text(d), three);
    [[d undoManager] redo];
    same("up: redo", text(d), up);
    [d goTo:WDTextMode]; [d goTo:WDLayoutMode];
    {
      NSTextStorage *s = [[d textView] textStorage];
      NSUInteger i = [[s string] rangeOfString:@"a1"].location;
      yes("its layout moved too", [[NSFontManager sharedFontManager] traitsOfFont:[s attribute:NSFontAttributeName atIndex:i effectiveRange:NULL]] & NSBoldFontMask);
      yes("and only its", !([[NSFontManager sharedFontManager] traitsOfFont:[s attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL]] & NSBoldFontMask));
    }
    [d close];
    {
      NSMutableString *many = [NSMutableString string];
      for (int i = 0; i < 3000; i++) [many appendFormat:@"%@行 %d\n", i % 5 ? @"\t" : @"", i];
      d = with(@"");
      [d goTo:WDTextMode];
      act(d, ^(NSTextView *v) { [v insertText:many]; });
      NSDate *t1 = [NSDate date];
      [d goTo:WDOutlineMode];
      printf("3000 lines: %.2f s to the outline\n", -[t1 timeIntervalSinceNow]);
      t1 = [NSDate date];
      act(d, ^(NSTextView *v) { [d moveUp:nil]; });
      printf("%.2f s a move\n", -[t1 timeIntervalSinceNow]);
      t1 = [NSDate date];
      for (int i = 0; i < 20; i++) act(d, ^(NSTextView *w) { [w insertText:@"x"]; });
      printf("%.1f ms a character in the outline\n", -[t1 timeIntervalSinceNow] * 50);
      [d close];
    }

    /* typing in the outline */
    {
      d = with(@"");
      [d goTo:WDTextMode]; [d goTo:WDOutlineMode];
      WDOutline *v = (WDOutline *)[d textView];
      act(d, ^(NSTextView *w) { [(WDOutline *)w insertText:@"A"]; }); act(d, ^(NSTextView *w) { [(WDOutline *)w insertNewline:nil]; }); act(d, ^(NSTextView *w) { [(WDOutline *)w insertTab:nil]; }); act(d, ^(NSTextView *w) { [(WDOutline *)w insertText:@"a1"]; }); act(d, ^(NSTextView *w) { [(WDOutline *)w insertNewline:nil]; });
      act(d, ^(NSTextView *w) { [(WDOutline *)w insertText:@"a2"]; }); act(d, ^(NSTextView *w) { [(WDOutline *)w insertNewline:nil]; }); act(d, ^(NSTextView *w) { [(WDOutline *)w insertNewline:nil]; }); act(d, ^(NSTextView *w) { [(WDOutline *)w insertText:@"B"]; });
      same("outline: typed", [v string], @"A\n\ta1\n\ta2\nB");
      [v setSelectedRange:NSMakeRange(1, 0)]; act(d, ^(NSTextView *w) { [(WDOutline *)w insertNewline:nil]; }); act(d, ^(NSTextView *w) { [(WDOutline *)w insertText:@"a0"]; });
      same("outline: the first under it", [v string], @"A\n\ta0\n\ta1\n\ta2\nB");
      [v setSelectedRange:NSMakeRange(8, 0)]; act(d, ^(NSTextView *w) { [(WDOutline *)w insertNewline:nil]; });
      same("outline: split", [v string], @"A\n\ta0\n\ta\n\t1\n\ta2\nB");
      act(d, ^(NSTextView *w) { [(WDOutline *)w deleteBackward:nil]; });
      same("outline: a step back", [v string], @"A\n\ta0\n\ta\n1\n\ta2\nB");
      act(d, ^(NSTextView *w) { [(WDOutline *)w deleteBackward:nil]; });
      same("outline: joined", [v string], @"A\n\ta0\n\ta1\n\ta2\nB");
      yes("outline: the place stays", [v selectedRange].location == 8);
      act(d, ^(NSTextView *w) { [(WDOutline *)w moveBy:-1]; });
      same("outline: up", [v string], @"A\n\ta1\n\ta0\n\ta2\nB");
      yes("outline: the place goes with it", [v selectedRange].location == 4);
      [v fold:0];
      yes("outline: folded", NSIsEmptyRect([v handleOf:1]) && !NSIsEmptyRect([v handleOf:4]));
      yes("outline: not into it", [v selectedRange].location == 1);
      yes("outline: takes no room", NSMinY([v handleOf:4]) - NSMinY([v handleOf:0]) < 30);
      act(d, ^(NSTextView *w) { [(WDOutline *)w moveBy:1]; });
      same("outline: folded, down", [v string], @"B\nA\n\ta1\n\ta0\n\ta2");
      yes("outline: still folded", NSIsEmptyRect([v handleOf:2]) && !NSIsEmptyRect([v handleOf:1]));
      [v setSelectedRange:NSMakeRange(3, 0)]; act(d, ^(NSTextView *w) { [(WDOutline *)w insertNewline:nil]; }); act(d, ^(NSTextView *w) { [(WDOutline *)w insertText:@"C"]; });
      same("outline: after the folded", [v string], @"B\nA\n\ta1\n\ta0\n\ta2\nC");
      yes("outline: folded all the same", NSIsEmptyRect([v handleOf:2]) && !NSIsEmptyRect([v handleOf:5]));
      [v setSelectedRange:NSMakeRange(3, 0)]; act(d, ^(NSTextView *w) { [(WDOutline *)w insertText:@"x"]; });
      yes("outline: folded while typing", NSIsEmptyRect([v handleOf:2]));
      [v expandAll];
      yes("outline: all shown", NSHeight([v handleOf:2]) > 0 && NSMinY([v handleOf:3]) - NSMinY([v handleOf:2]) > 10);
      act(d, ^(NSTextView *w) { [(WDOutline *)w setMarkedText:@"かな" selectedRange:NSMakeRange(2, 0)]; }); act(d, ^(NSTextView *w) { [(WDOutline *)w insertText:@"仮名"]; });
      same("outline: input method", [v string], @"B\nAx仮名\n\ta1\n\ta0\n\ta2\nC");
      while ([[d undoManager] canUndo]) [[d undoManager] undo];
      same("outline: all undone", [v string], @"");
      while ([[d undoManager] canRedo]) [[d undoManager] redo];
      same("outline: all redone", [v string], @"B\nAx仮名\n\ta1\n\ta0\n\ta2\nC");
      [d goTo:WDTextMode];
      same("outline: in the text", text(d), @"B\nAx仮名\n\ta1\n\ta0\n\ta2\nC");
      [d close];
    }

    /* the input method: an undo brings back what was there before it */
    for (int m = WDTextMode; m <= WDOutlineMode; m++) {
      d = with(@"abc\n");
      [d goTo:WDTextMode]; [d goTo:m];
      NSString *w = [NSString stringWithFormat:@"input method, mode %d", m];
      act(d, ^(NSTextView *v) {
        [v setSelectedRange:NSMakeRange(1, 1)];
        [v setMarkedText:@"かな" selectedRange:NSMakeRange(2, 0)];
        [v setMarkedText:@"仮名" selectedRange:NSMakeRange(2, 0)];
        [v insertText:@"仮名"];
      });
      same([w UTF8String], [[[d textView] string] substringToIndex:4], @"a仮名c");
      [[d undoManager] undo];
      same([w UTF8String], [[[d textView] string] substringToIndex:3], @"abc");
      [d close];
    }

    /* RTF of other programs: what stands for the Unicode characters */
    {
      const char *r = "{\\rtf1\\ansi{\\fonttbl{\\f0\\fnil Helvetica;}}\\f0 a\\u31665?b {\\uc2 \\u26681\\'8d\\'aa c}\\u20908 ?d{\\uc0\\u26053 e}\\u-10179?\\u-8704?.}";
      NSFileWrapper *w = [[NSFileWrapper alloc] initRegularFileWithContents:[NSData dataWithBytes:r length:strlen(r)]];
      same("RTF: Unicode", [[WDStyler readRTF:w] string], @"a箱b 根 c冬d旅e😀.");
    }

    /* tables as a grid */
    {
      NSString *src = @"| a | b\\|c |\n| --- | ---: |\n| 1 | 2 |";
      NSArray *al, *rows = WDTableRows(src, &al);
      WDTablePanel *p = [[WDTablePanel alloc] initWithRows:rows alignments:al];
      same("table", [p source], src);
      [[p cell:1 :1] setStringValue:@"x|y"];
      [p addRow:nil];
      [p addColumn:@1];
      same("table: a row, a column", [p source], @"| a |  | b\\|c |\n| --- | --- | ---: |\n| 1 |  | x\\|y |\n|  |  |  |");
      yes("table: read again", [WDTableRows([p source], NULL) count] == 3);
    }

    /* the ruler: one undo, kept in RTFD */
    d = with(@"a\tb\nc\n");
    [d goTo:WDTextMode]; [d goTo:WDLayoutMode];
    act(d, ^(NSTextView *v) {
      [v setSelectedRange:NSMakeRange(0, 0)];
      [d rulers:^(NSMutableParagraphStyle *p, NSFont *f) {
        [p setHeadIndent:40]; [p setFirstLineHeadIndent:20]; [p setTailIndent:-60];
        [p setTabStops:@[[[NSTextTab alloc] initWithType:NSLeftTabStopType location:113.4]]];
      } name:@"Margin"];
    });
    NSString *(^rule)(WDDocument *, NSUInteger) = ^(WDDocument *x, NSUInteger i) {
      NSParagraphStyle *p = [[[x textView] textStorage] attribute:NSParagraphStyleAttributeName atIndex:i effectiveRange:NULL];
      return [NSString stringWithFormat:@"%.0f %.0f %.0f %@", [p firstLineHeadIndent], [p headIndent], [p tailIndent],
               [[WDRuler tabsOf:p] count] == 1 ? [NSString stringWithFormat:@"%.0f", [[WDRuler tabsOf:p][0] doubleValue]] : @"-"];
    };
    same("ruler", rule(d, 0), @"20 40 -60 113");
    same("ruler: the next paragraph", rule(d, 4), @"0 0 0 -");
    [d writeToURL:[NSURL fileURLWithPath:rp] ofType:@"RTFD" error:NULL];
    [[d undoManager] undo];
    same("ruler: undo", rule(d, 0), @"0 0 0 -");
    [d close];
    d = [[WDDocument alloc] initWithContentsOfURL:[NSURL fileURLWithPath:rp] ofType:@"RTFD" error:NULL];
    [d makeWindowControllers];
    [d goTo:WDLayoutMode];
    same("ruler: RTFD", rule(d, 0), @"20 40 -60 113");
    same("ruler: RTFD, the next paragraph", rule(d, 4), @"0 0 0 -");
    [d close];

    /* plain typing in the text mode */
    d = with(@"a\n");
    [d goTo:WDTextMode];
    act(d, ^(NSTextView *v) { [v setSelectedRange:NSMakeRange(2, 0)]; [v insertText:@"# x"]; [v insertNewline:nil]; [v insertText:@"- "]; });
    same("typed as it is", text(d), @"a\n# x\n- ");
    [[d undoManager] undo];
    same("text: undo", text(d), @"a\n");
    [d close];

    /* pages */
    NSMutableString *big = [NSMutableString string];
    for (int i = 0; i < 60; i++) [big appendFormat:@"## 第%d章\n\n　吾輩は猫である。名前はまだ無い。どこで生れたかとんと見当がつかぬ。何でも薄暗いじめじめした所でニャーニャー泣いていた事だけは記憶している。\n\n- あ\n- い\n\n", i + 1];
    NSDate *t0 = [NSDate date];
    d = with(big);
    printf("60 chapters: %.2f s to open\n", -[t0 timeIntervalSinceNow]);
    t0 = [NSDate date];
    NSString *pdf = [dir stringByAppendingPathComponent:@"big.pdf"];
    yes("writes PDF", [d writePDF:pdf]);
    printf("%.2f s to PDF, %llu bytes\n", -[t0 timeIntervalSinceNow], [[[NSFileManager defaultManager] attributesOfItemAtPath:pdf error:NULL] fileSize]);
    yes("PDF to nowhere fails", ![d writePDF:@"/nonexistent/x.pdf"]);
    t0 = [NSDate date];
    for (int i = 0; i < 50; i++) act(d, ^(NSTextView *tv) { [tv setSelectedRange:NSMakeRange(10, 0)]; [tv insertText:@"字"]; });
    printf("%.1f ms a character typed\n", -[t0 timeIntervalSinceNow] * 20);
    for (int i = 0; i < 50; i++) [[d undoManager] undo];
    same("50 undos", text(d), big);
    act(d, ^(NSTextView *tv) { [tv setSelectedRange:NSMakeRange(0, [[tv string] length])]; [tv delete:nil]; });
    same("all deleted", text(d), @"");
    [[d undoManager] undo];
    same("all back", text(d), big);
    [d close];

    [[NSFileManager defaultManager] removeItemAtPath:dir error:NULL];
    printf("%d checks, %d failures\n", checks, failures);
  }
  return failures != 0;
}
