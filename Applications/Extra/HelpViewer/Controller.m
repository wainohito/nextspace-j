/*
    This file is part of HelpViewer (http://www.roard.com/helpviewer)
    Copyright (C) 2003 Nicolas Roard (nicolas@roard.com)
                  2020 Riccardo Mottola <rm@gnu.org>

    This program is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program; if not, write to the
    Free Software Foundation, Inc.  
    51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA
*/

#include <AppKit/AppKit.h>
#include "Controller.h"


@implementation Controller

- (void) initButtons 
{
    [statusField setStringValue:@""];
}

- (void) awakeFromNib
{
    windowController = [[MainWindowController alloc] initWithTextView: textview
			    andBrowserView: tocview];
   
    [infoMenu setAction: @selector (orderFrontStandardInfoPanel:)];
    [helpMenu setTarget: self];
    [helpMenu setAction: @selector (showOwnHelp:)];

    [self initButtons];
    [self _addIndexButton];

    /* The window in the nib is small for the book; start larger
       until the user sets a size of their own. */
    if ([[NSUserDefaults standardUserDefaults]
          objectForKey: @"NSWindow Frame help_window"] == nil)
      {
        NSRect frame = [window frame];
        NSScreen *scr = [window screen] ? [window screen] : [NSScreen mainScreen];
        NSRect screen = [scr visibleFrame];

        frame.size.width = MIN (MAX (frame.size.width, 860), screen.size.width);
        frame.size.height = MIN (MAX (frame.size.height, 900), screen.size.height);
        [window setFrame: frame display: NO];
        [window center];
      }
    [window setFrameAutosaveName:@"help_window"];
    [window setTitle: NSLocalizedString(@"Help Viewer", @"")];
    [windowController setWindow: window];

    /* Return in the search field searches the whole book. */
    [searchField setTarget: self];
    [searchField setAction: @selector (search:)];

    [NSApp setDelegate: self];

    /* Other applications' Help menus (DesktopKit) ask a running
       HelpViewer to show their page with this notification. */
    [[NSDistributedNotificationCenter defaultCenter]
      addObserver: self
         selector: @selector (_showSectionNotification:)
             name: @"HelpViewerShowSection"
           object: nil];
}

- (void) _showSectionNotification: (NSNotification *) not
{
    NSString *name = [not object];

    if ([name isKindOfClass: [NSString class]] == NO)
      return;
    [self bookshelf: nil];
    [windowController showSectionNamed: name];
    [NSApp activateIgnoringOtherApps: YES];
}

/* The book shown at startup and by the bookshelf button: the
   "bookshelf_file" default, or the NEXTSPACE-J help in the app. */
- (NSString*) _bookshelfPath
{
    NSString* bfile = [[NSUserDefaults standardUserDefaults] stringForKey: @"bookshelf_file"];

    if (bfile != nil && [[NSFileManager defaultManager] fileExistsAtPath: bfile])
      return bfile;
    return [[NSBundle mainBundle] pathForResource: @"NEXTSPACE-J" ofType: @"help"];
}

- (void) applicationDidFinishLaunching: (NSNotification *) not {
    NSArray *args = [[NSProcessInfo processInfo] arguments];
    NSString *section;
    BOOL loaded = NO;
    NSUInteger i;

    if (_openedFile)
      return;

    /* The first argument that is an existing file, skipping -Key value
       pairs (user defaults given on the command line). */
    for (i = 1; i < [args count]; i++)
      {
        NSString* arg = [args objectAtIndex: i];
        if ([arg hasPrefix: @"-"])
          {
            i++;
            continue;
          }
        if ([[NSFileManager defaultManager] fileExistsAtPath: arg])
          {
            [self _updateStatus: arg];
            loaded = [windowController loadFile: arg];
            break;
          }
      }

    if (loaded == NO)
      [self bookshelf: nil];

    /* -HVSection <title>: open that chapter, e.g. from an app's Help menu. */
    section = [[NSUserDefaults standardUserDefaults] stringForKey: @"HVSection"];
    if (section != nil)
      [windowController showSectionNamed: section];
}

- (BOOL)application:(NSApplication *)theApplication openFile:(NSString *)filename {
    _openedFile = YES;
    [self _updateStatus: filename];
    return [windowController loadFile: filename];
}

- (void) dealloc 
{
  RELEASE (windowController);
  [super dealloc];
}

- (void) _updateStatus:(NSString*) aLocation
{
  [statusField setStringValue:@""];
}

- (void) openFile: (id) sender
{
    NSInteger ret;
    NSOpenPanel* panel = [NSOpenPanel openPanel];
    [panel setAllowsMultipleSelection: NO];
    ret = [panel runModalForTypes: [NSArray arrayWithObjects: @"help", @"xlp", nil]];
    if (ret == NSOKButton)
    {
        NSString* path = [[panel filenames] objectAtIndex: 0];
        [self _updateStatus: path];
	[windowController loadFile: path];
    }
}

/* Search the whole book for the text in the search field; with an
   empty field, open the Find panel for the page that is displayed. */
- (void) search: (id) sender
{
    NSString* text = [searchField stringValue];

    if ([[text stringByTrimmingCharactersInSet:
                 [NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0)
      {
        [windowController search: sender];
        return;
      }
    [windowController searchBookFor: text];
}

/* Index of the book: section titles and the terms in bold. */
- (void) index: (id) sender
{
    [windowController showIndex];
}

/* The window in the nib has no Index button: put one (Index.tiff)
   left of the Bookshelf button and shorten the search field. */
- (void) _addIndexButton
{
    NSView *bar = [searchField superview];
    NSEnumerator *e = [[bar subviews] objectEnumerator];
    NSView *v;
    NSButton *shelf = nil, *b;
    NSRect f, sf;

    while ((v = [e nextObject]) != nil)
      {
        if ([v isKindOfClass: [NSButton class]]
            && sel_isEqual ([(NSButton*)v action], @selector (bookshelf:)))
          shelf = (NSButton*)v;
      }
    if (shelf == nil)
      return;

    f = [shelf frame];
    f.origin.x -= f.size.width + 2;
    b = [[NSButton alloc] initWithFrame: f];
    [b setImage: [NSImage imageNamed: @"Index.tiff"]];
    [b setImagePosition: NSImageOnly];
    [b setButtonType: NSMomentaryPushInButton];
    [b setBordered: [shelf isBordered]];
    [b setBezelStyle: [shelf bezelStyle]];
    [b setRefusesFirstResponder: YES];
    [b setToolTip: NSLocalizedString(@"Index", @"")];
    [b setAutoresizingMask: [shelf autoresizingMask]];
    [b setTarget: self];
    [b setAction: @selector (index:)];
    [bar addSubview: b];
    [b release];

    sf = [searchField frame];
    if (NSMaxX (sf) > NSMinX (f) - 6)
      {
        sf.size.width = NSMinX (f) - 6 - sf.origin.x;
        [searchField setFrame: sf];
      }
}

- (void) back: (id) sender
{
    [windowController back: sender];
}

- (void) forward: (id) sender
{
    [windowController forward: sender];
}

- (void) bookshelf: (id) sender
{
    NSString* bfile = [self _bookshelfPath];
    if (bfile) {
      [self _updateStatus: bfile];
      [windowController loadFile: bfile];
    }
    else {
      NSLog (@"no bookshelf_file defined");
    }
}

/* Help menu: the HelpViewer chapter of the book. */
- (void) showOwnHelp: (id) sender
{
    [self bookshelf: sender];
    [windowController showSectionNamed: @"HelpViewer"];
}

- (void) print: (id) sender
{
    [windowController print: sender];
}

@end
