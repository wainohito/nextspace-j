/*
  WDApp.m
  WriteMDOL: a simple text editor in the way of WriteNow whose text can be
  laid out, or seen as Markdown or as blocks.  The application: its
  menus (built here, no Gorm file).  Those between "Mode" and "Windows" are
  the ones of the mode that the main window is in.
*/

#import <AppKit/AppKit.h>
#import "WDDocument.h"

@interface WDApp : NSObject
@end

@implementation WDApp
{
  NSMenu *mainMenu;
  NSArray *sets[4];        /* the items of each mode */
  int shown;
}

static NSMenuItem *add(NSMenu *m, NSString *title, SEL action, NSString *key)
{
  return (NSMenuItem *)[m addItemWithTitle:_(title) action:action keyEquivalent:key ? key : @""];
}
static NSMenu *submenu(NSMenu *m, NSString *title)
{
  NSMenu *s = [[NSMenu alloc] initWithTitle:_(title)];
  NSMenuItem *i = (NSMenuItem *)[m addItemWithTitle:_(title) action:NULL keyEquivalent:@""];
  [m setSubmenu:s forItem:i];
  return s;
}

/* a menu of its own, not in the main menu yet */
static NSMenu *apart(NSMutableArray *set, NSString *title)
{
  NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:_(title) action:NULL keyEquivalent:@""];
  NSMenu *s = [[NSMenu alloc] initWithTitle:_(title)];
  [i setSubmenu:s];
  [set addObject:i];
  return s;
}

- (NSArray *) textMenus
{
  NSMutableArray *a = [NSMutableArray array];
  NSMenu *m = apart(a, @"Mode");
  add(m, @"Layout", @selector(layoutMode:), @"1");
  add(m, @"Markdown", @selector(markdownMode:), @"2");
  add(m, @"Outline", @selector(outlineMode:), @"3");
  m = apart(a, @"Text");
  add(m, @"Bigger Characters", @selector(biggerText:), @"+");
  add(m, @"Smaller Characters", @selector(smallerText:), @"-");
  add(m, @"Hide Ruler", @selector(textColumns:), @"R");
  add(m, @"Ruler in Half Widths", @selector(textHalf:), nil);
  return a;
}
- (NSMutableArray *) otherMenus
{
  NSMutableArray *a = [NSMutableArray array];
  add(apart(a, @"Mode"), @"Back to Text", @selector(textMode:), @"T");
  return a;
}
- (NSArray *) layoutMenus
{
  NSMutableArray *a = [self otherMenus];
  NSFontManager *fm = [NSFontManager sharedFontManager];
  NSMenu *m = apart(a, @"Font");
  [add(m, @"Font Panel...", @selector(orderFrontFontPanel:), @"t") setTarget:fm];
  add(m, @"Bold", @selector(layoutBold:), @"b");
  add(m, @"Italic", @selector(layoutItalic:), @"i");
  add(m, @"Underline", @selector(underline:), @"u");
  add(m, @"Bigger", @selector(layoutBigger:), @"+");
  add(m, @"Smaller", @selector(layoutSmaller:), @"-");
  add(m, @"Colors...", @selector(orderFrontColorPanel:), nil);

  m = apart(a, @"Paragraph");
  static NSString *align[] = {@"Align Left", @"Center", @"Align Right", @"Justify"}, *ak[] = {@"{", @"|", @"}", @""};
  for (int i = 0; i < 4; i++) [add(m, align[i], @selector(layoutAlign:), ak[i]) setTag:i];
  NSMenu *f = submenu(m, @"Line Spacing");
  for (NSNumber *k in @[@10, @12, @15, @20]) {
    NSMenuItem *i = add(f, @"", @selector(layoutSpacing:), nil);
    [i setTitle:[NSString stringWithFormat:_(@"%.1f lines"), [k intValue] / 10.0]];
    [i setTag:[k intValue]];
  }
  add(m, @"Hide Ruler", @selector(layoutRuler:), @"R");
  add(m, @"Copy Ruler", @selector(copyRuler:), nil);
  add(m, @"Paste Ruler", @selector(pasteRuler:), nil);
  add(m, @"Remove Layout", @selector(layoutPlain:), nil);

  m = apart(a, @"Page");
  add(m, @"Page Layout...", @selector(runPageLayout:), @"P");
  add(m, @"Page Numbers", @selector(togglePageNumbers:), nil);
  add(m, @"Insert Picture...", @selector(layoutPicture:), nil);
  return a;
}
- (NSArray *) markdownMenus
{
  NSMutableArray *a = [self otherMenus];
  NSMenu *m = apart(a, @"Style");
  NSArray *styles = @[@"Body", @"Heading 1", @"Heading 2", @"Heading 3", @"Heading 4", @"Heading 5", @"Heading 6",
                      @"Quote", @"Bulleted List", @"Numbered List", @"Task List", @"Code Block"];
  NSArray *keys = @[@"0", @"1", @"2", @"3", @"4", @"5", @"6", @"", @"8", @"7", @"9", @""];
  for (NSUInteger i = 0; i < [styles count]; i++) [add(m, styles[i], @selector(setParagraphStyle:), keys[i]) setTag:i];

  m = apart(a, @"Words");
  add(m, @"Bold", @selector(toggleStrong:), @"b");
  add(m, @"Emphasis", @selector(toggleEmphasis:), @"i");
  add(m, @"Strikethrough", @selector(toggleStrike:), nil);
  add(m, @"Code", @selector(toggleCode:), @"k");
  add(m, @"Link...", @selector(makeLink:), @"l");

  m = apart(a, @"Insert");
  add(m, @"Insert Table...", @selector(insertTable:), nil);
  add(m, @"Edit Table...", @selector(editTable:), nil);
  add(m, @"Insert Picture...", @selector(insertPicture:), nil);
  add(m, @"Insert Rule", @selector(insertRule:), nil);
  add(m, @"Copy as Markdown", @selector(copyMarkdown:), @"C");
  add(m, @"Paste Markdown", @selector(pasteMarkdown:), @"V");
  return a;
}
- (NSArray *) outlineMenus
{
  NSMutableArray *a = [self otherMenus];
  NSMenu *m = apart(a, @"Block");
  add(m, @"New Line", @selector(newBlock:), nil);
  add(m, @"Promote", @selector(promote:), @"[");
  add(m, @"Demote", @selector(demote:), @"]");
  add(m, @"Move Up", @selector(moveUp:), @"{");
  add(m, @"Move Down", @selector(moveDown:), @"}");
  m = apart(a, @"View");
  add(m, @"Expand All", @selector(expandAll:), nil);
  add(m, @"Collapse All", @selector(collapseAll:), nil);
  return a;
}

static const int FIRST = 3;      /* after Info, Document, Edit */

- (void) showMenus: (int)mode
{
  if (mode == shown) return;
  if (shown >= 0)
    for (NSMenuItem *i in sets[shown]) {
      if ([mainMenu attachedMenu] == [i submenu]) [[i submenu] close];
      [[[i submenu] window] orderOut:nil];        /* (one that was torn off) */
      [mainMenu removeItem:i];
    }
  shown = mode;
  int at = FIRST;
  for (NSMenuItem *i in sets[mode]) [mainMenu insertItem:i atIndex:at++];
  [mainMenu sizeToFit];
  [mainMenu update];
}
- (void) follow: (NSNotification *)n
{
  id d = [n object];
  if ([d isKindOfClass:[NSWindow class]]) d = [[NSDocumentController sharedDocumentController] documentForWindow:d];
  else {
    NSDocument *front = [[NSDocumentController sharedDocumentController] documentForWindow:[NSApp mainWindow]];
    if (front && front != d) return;
  }
  if ([d isKindOfClass:[WDDocument class]]) [self showMenus:[d mode]];
}
- (void) closed: (NSNotification *)n
{
  if ([[[NSDocumentController sharedDocumentController] documents] count] < 2
      && [[NSDocumentController sharedDocumentController] documentForWindow:[n object]]) [self showMenus:WDTextMode];
}

- (void) applicationWillFinishLaunching: (NSNotification *)n
{
  NSMenu *main = [[NSMenu alloc] initWithTitle:@"WriteMDOL"], *m, *f;

  m = submenu(main, @"Info");
  add(m, @"Info Panel...", @selector(orderFrontStandardInfoPanel:), nil);
  add(m, @"Help...", @selector(showHelp:), @"?");

  m = submenu(main, @"Document");
  add(m, @"Open...", @selector(openDocument:), @"o");
  add(m, @"New", @selector(newDocument:), @"n");
  add(m, @"Save", @selector(saveDocument:), @"s");
  add(m, @"Save As...", @selector(saveDocumentAs:), @"S");
  add(m, @"Revert to Saved", @selector(revertDocumentToSaved:), nil);
  add(m, @"Close", @selector(performClose:), @"w");

  m = submenu(main, @"Edit");
  add(m, @"Undo", @selector(undo:), @"z");
  add(m, @"Redo", @selector(redo:), @"Z");
  add(m, @"Cut", @selector(cut:), @"x");
  add(m, @"Copy", @selector(copy:), @"c");
  add(m, @"Paste", @selector(paste:), @"v");
  add(m, @"Select All", @selector(selectAll:), @"a");
  f = submenu(m, @"Find");
  [add(f, @"Find Panel...", @selector(performFindPanelAction:), @"f") setTag:NSFindPanelActionShowFindPanel];
  [add(f, @"Find Next", @selector(performFindPanelAction:), @"g") setTag:NSFindPanelActionNext];
  [add(f, @"Find Previous", @selector(performFindPanelAction:), @"d") setTag:NSFindPanelActionPrevious];

  m = submenu(main, @"Windows");
  add(m, @"Arrange in Front", @selector(arrangeInFront:), nil);
  add(m, @"Miniaturize Window", @selector(performMiniaturize:), @"m");
  add(m, @"Close Window", @selector(performClose:), nil);
  [NSApp setWindowsMenu:m];

  add(main, @"Print...", @selector(printDocument:), @"p");
  add(main, @"Export as PDF...", @selector(exportPDF:), @"E");
  m = submenu(main, @"Services");
  [NSApp setServicesMenu:m];
  add(main, @"Hide", @selector(hide:), @"h");
  add(main, @"Quit", @selector(terminate:), @"q");

  mainMenu = main;
  sets[WDTextMode] = [self textMenus];
  sets[WDLayoutMode] = [self layoutMenus];
  sets[WDMarkdownMode] = [self markdownMenus];
  sets[WDOutlineMode] = [self outlineMenus];
  shown = -1;
  [self showMenus:WDTextMode];
  [NSApp setMainMenu:main];

  NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
  [nc addObserver:self selector:@selector(follow:) name:WDModeChanged object:nil];
  [nc addObserver:self selector:@selector(follow:) name:NSWindowDidBecomeMainNotification object:nil];
  [nc addObserver:self selector:@selector(closed:) name:NSWindowWillCloseNotification object:nil];
}

/* WriteMDOL file.md -WDExportPDF /path.pdf: writes the PDF and ends */
- (void) applicationDidFinishLaunching: (NSNotification *)n
{
  NSString *to = [[NSUserDefaults standardUserDefaults] stringForKey:@"WDExportPDF"];
  if (![to length]) return;
  [self performSelector:@selector(exportAndQuit:) withObject:to afterDelay:0];
}
- (void) exportAndQuit: (NSString *)to
{
  WDDocument *d = [[[NSDocumentController sharedDocumentController] documents] lastObject];
  if (![to isAbsolutePath]) to = [[[NSFileManager defaultManager] currentDirectoryPath] stringByAppendingPathComponent:to];
  /* as it is meant to look: a text with a layout laid out, others as Markdown
     (-WDMode text, layout, markdown, outline: as in that mode) */
  NSUInteger m = [@[@"text", @"layout", @"markdown", @"outline"] indexOfObject:
    [[[NSUserDefaults standardUserDefaults] stringForKey:@"WDMode"] lowercaseString] ?: @""];
  if (m == NSNotFound) m = [[d fileType] hasPrefix:@"RTF"] ? WDLayoutMode : [[d fileType] isEqualToString:@"Text"] ? WDTextMode : WDMarkdownMode;
  BOOL ok = [d fileName] && [d writePDF:to mode:(WDMode)m];
  if (!ok) NSLog(@"could not write %@", to);
  exit(ok ? 0 : 1);
}

- (BOOL) applicationShouldOpenUntitledFile: (NSApplication *)a { return YES; }

@end

static WDApp *delegate;   /* NSApp does not keep its delegate */

int main(int argc, const char **argv)
{
  @autoreleasepool {
    [NSApplication sharedApplication];
    delegate = [WDApp new];
    [NSApp setDelegate:(id)delegate];
  }
  return NSApplicationMain(argc, argv);
}
