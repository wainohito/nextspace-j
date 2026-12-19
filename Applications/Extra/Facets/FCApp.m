/*
  FCApp.m
  Facets: a worksheet of several dimensions in the way of NeXT's Improv
  (categories, items, formulas with names, tiles to turn the view).
  The application: its menus (built here, no Gorm file).
*/

#import <AppKit/AppKit.h>
#import "FCDocument.h"

@interface FCApp : NSObject
@end

@implementation FCApp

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

- (void) applicationWillFinishLaunching: (NSNotification *)n
{
  NSMenu *main = [[NSMenu alloc] initWithTitle:@"Facets"];
  NSMenu *m;

  m = submenu(main, @"Info");
  add(m, @"Info Panel...", @selector(orderFrontStandardInfoPanel:), nil);
  add(m, @"Help...", @selector(showHelp:), @"?");

  m = submenu(main, @"Document");
  add(m, @"Open...", @selector(openDocument:), @"o");
  add(m, @"New", @selector(newDocument:), @"n");
  add(m, @"Save", @selector(saveDocument:), @"s");
  add(m, @"Save As...", @selector(saveDocumentAs:), @"S");
  add(m, @"Revert to Saved", @selector(revertDocumentToSaved:), @"u");
  add(m, @"Export as Text...", @selector(exportText:), nil);
  add(m, @"Close", @selector(performClose:), @"w");

  m = submenu(main, @"Edit");
  add(m, @"Cut", @selector(cut:), @"x");
  add(m, @"Copy", @selector(copy:), @"c");
  add(m, @"Paste", @selector(paste:), @"v");
  add(m, @"Delete", @selector(deleteSelection:), nil);
  add(m, @"Select All", @selector(selectAll:), @"a");

  m = submenu(main, @"Worksheet");
  add(m, @"Add Item", @selector(addItem:), nil);
  add(m, @"Add Item Before", @selector(addItemBefore:), nil);
  add(m, @"Add Items in Series...", @selector(addSeries:), nil);
  add(m, @"Add Category", @selector(addCategory:), nil);
  add(m, @"Group Items", @selector(groupItems:), @"g");
  add(m, @"Ungroup", @selector(ungroupItems:), @"G");
  add(m, @"Sort Items by Name", @selector(sortItems:), nil);

  m = submenu(main, @"Formula");
  add(m, @"New Formula", @selector(newFormula:), @"=");
  add(m, @"Delete Formula", @selector(deleteFormula:), nil);
  [add(m, @"Move Formula Up", @selector(moveFormula:), nil) setTag:0];
  [add(m, @"Move Formula Down", @selector(moveFormula:), nil) setTag:1];

  m = submenu(main, @"Format");
  NSMenu *nf = submenu(m, @"Number");
  [add(nf, @"Automatic", @selector(setNumberFormat:), nil) setTag:0];
  [add(nf, @"1,234", @selector(setNumberFormat:), nil) setTag:1];
  [add(nf, @"1,234.56", @selector(setNumberFormat:), nil) setTag:2];
  [add(nf, @"12%", @selector(setNumberFormat:), nil) setTag:3];
  [add(nf, @"12.3%", @selector(setNumberFormat:), nil) setTag:4];
  [add(nf, @"1234.5 (no separators)", @selector(setNumberFormat:), nil) setTag:5];
  add(m, @"Page Layout...", @selector(runPageLayout:), @"P");

  m = submenu(main, @"Windows");
  add(m, @"Arrange in Front", @selector(arrangeInFront:), nil);
  add(m, @"Miniaturize Window", @selector(performMiniaturize:), @"m");
  add(m, @"Close Window", @selector(performClose:), @"W");
  [NSApp setWindowsMenu:m];

  add(main, @"Print...", @selector(printDocument:), @"p");
  m = submenu(main, @"Services");
  [NSApp setServicesMenu:m];
  add(main, @"Hide", @selector(hide:), @"h");
  add(main, @"Quit", @selector(terminate:), @"q");
  [NSApp setMainMenu:main];
}

- (BOOL) applicationShouldOpenUntitledFile: (NSApplication *)a
{
  return YES;
}

@end

static FCApp *delegate;   /* NSApp does not keep its delegate */

int main(int argc, const char **argv)
{
  @autoreleasepool {
    [NSApplication sharedApplication];
    delegate = [[FCApp alloc] init];
    [NSApp setDelegate:delegate];
  }
  return NSApplicationMain(argc, argv);
}
