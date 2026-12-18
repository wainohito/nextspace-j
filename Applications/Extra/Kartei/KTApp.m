/*
  KTApp.m
  Kartei: a database of cards that are easy to lay out and print
  (address books, collections, lists).  The application and its menus.
*/

#import <AppKit/AppKit.h>
#import "KTDocument.h"

@interface KTApp : NSObject
@end

@implementation KTApp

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
  NSMenu *main = [[NSMenu alloc] initWithTitle:@"Kartei"];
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
  add(m, @"Import CSV...", @selector(importCSV:), nil);
  add(m, @"Export CSV...", @selector(exportCSV:), nil);
  add(m, @"Close", @selector(performClose:), @"w");

  m = submenu(main, @"Edit");
  add(m, @"Cut", @selector(cut:), @"x");
  add(m, @"Copy", @selector(copy:), @"c");
  add(m, @"Paste", @selector(paste:), @"v");
  add(m, @"Select All", @selector(selectAll:), @"a");

  m = submenu(main, @"Records");
  add(m, @"New Record", @selector(newRecord:), @"r");
  add(m, @"Duplicate Record", @selector(duplicateRecord:), @"d");
  add(m, @"Delete Record...", @selector(deleteRecord:), nil);
  add(m, @"Next Record", @selector(nextRecord:), @"]");
  add(m, @"Previous Record", @selector(previousRecord:), @"[");
  add(m, @"Find", @selector(showFind:), @"f");
  add(m, @"Show All", @selector(showAllRecords:), @"j");
  add(m, @"Sort...", @selector(sortRecords:), @"k");

  m = submenu(main, @"View");
  add(m, @"Browse", @selector(showBrowse:), @"1");
  add(m, @"List", @selector(showList:), @"2");
  add(m, @"Find Mode", @selector(showFind:), @"3");
  add(m, @"Layout Mode", @selector(showDesign:), @"4");

  m = submenu(main, @"Layout");
  add(m, @"Define Fields...", @selector(defineFields:), @"D");
  add(m, @"New Layout...", @selector(newLayout:), nil);
  add(m, @"Rename Layout...", @selector(renameLayout:), nil);
  add(m, @"Delete Layout...", @selector(deleteLayout:), nil);
  add(m, @"Labels on the Page...", @selector(labelSettings:), nil);
  add(m, @"Duplicate Items", @selector(duplicateItems:), nil);
  add(m, @"Bring to Front", @selector(bringToFront:), nil);
  add(m, @"Send to Back", @selector(sendToBack:), nil);

  m = submenu(main, @"Windows");
  add(m, @"Arrange in Front", @selector(arrangeInFront:), nil);
  add(m, @"Miniaturize Window", @selector(performMiniaturize:), @"m");
  add(m, @"Close Window", @selector(performClose:), @"W");
  [NSApp setWindowsMenu:m];

  m = submenu(main, @"Print");
  add(m, @"Print Records Found...", @selector(printDocument:), @"p");
  add(m, @"Print This Record...", @selector(printCurrentRecord:), nil);
  add(m, @"Page Layout...", @selector(runPageLayout:), @"P");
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

static KTApp *delegate;   /* NSApp does not keep its delegate */

int main(int argc, const char **argv)
{
  @autoreleasepool {
    [NSApplication sharedApplication];
    delegate = [[KTApp alloc] init];
    [NSApp setDelegate:delegate];
  }
  return NSApplicationMain(argc, argv);
}
