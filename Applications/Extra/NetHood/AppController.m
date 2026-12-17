/* 
   Project: NetHood

   Author: Ondrej Florian,,,

   Created: 2023-09-06 23:21:19 +0200 by oflorian
   
   Application Controller
*/

#import "AppController.h"

@implementation AppController

+ (void) initialize
{
  NSMutableDictionary *defaults = [NSMutableDictionary dictionary];
  
  [[NSUserDefaults standardUserDefaults] registerDefaults: defaults];
  [[NSUserDefaults standardUserDefaults] synchronize];
}

- (id) init
{
  if ((self = [super init])) {
    networkServices = [[NetworkServices alloc]init];
  }
  return self;
}

- (void) dealloc
{
  [networkServices release];
  [super dealloc];
}

- (void) awakeFromNib
{
  [panel setFrameAutosaveName:@"main_browser"];

  // NEXTSPACE-J: widen labels cut by the translation (e.g. the title
  // "Browse Local Network") up to the next view on their right.
  NSArray* views = [[panel contentView] subviews];
  NSEnumerator* e = [views objectEnumerator];
  NSView* v;
  while ((v = [e nextObject])) {
    if (![v isKindOfClass:[NSTextField class]] || [(NSTextField*)v isEditable]
        || [(NSTextField*)v isBordered] || [(NSTextField*)v isBezeled]) continue;

    NSRect f = [v frame];
    CGFloat need = [[(NSTextField*)v cell] cellSize].width;
    if (need <= NSWidth(f)) continue;

    CGFloat limit = NSWidth([[panel contentView] bounds]) - 8;
    NSEnumerator* e2 = [views objectEnumerator];
    NSView* o;
    while ((o = [e2 nextObject])) {
      NSRect of = [o frame];
      if (o != v && NSMinX(of) >= NSMaxX(f) - 1
          && NSMinY(of) < NSMaxY(f) && NSMaxY(of) > NSMinY(f)) {
        limit = MIN(limit, NSMinX(of) - 4);
      }
    }
    f.size.width = MIN(need, limit - NSMinX(f));
    [v setFrame:f];
  }
}

- (void) applicationDidFinishLaunching: (NSNotification *)aNotif
{
/*
  if([NSApp isScriptingSupported]) {
    [NSApp initializeApplicationScripting];
  }
*/
  NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
  [nc addObserver:self
         selector:@selector(didReceiveServiceNotification:)
             name:@"serviceStatusHasChanged"
           object:nil];

  // there are no preferences: remove the empty menu item
  {
    NSMenu *menu = [NSApp mainMenu];
    NSInteger i, j;
    for (i = 0; i < [menu numberOfItems]; i++) {
      NSMenu *sub = [[menu itemAtIndex:i] submenu];
      for (j = [sub numberOfItems] - 1; j >= 0; j--) {
        if ([[sub itemAtIndex:j] action] == @selector(showPrefPanel:)) {
          [sub removeItemAtIndex:j];
        }
      }
    }
  }
}

- (void) applicationDidBecomeActive:(NSNotification *)notification
{
  if (running && ![panel isVisible]) {
    [self showPanel:self];
  }
  running = YES;
}

- (BOOL) applicationShouldTerminate:(id)sender
{
  return YES;
}

- (void) applicationWillTerminate: (NSNotification *)aNotif
{
}

- (BOOL) application: (NSApplication *)application
	    openFile: (NSString *)fileName
{
  return NO;
}

- (void) didReceiveServiceNotification:(NSNotification*) val {
  if ([networkServices status]) {
    [location setStringValue:@""];
    [service setStringValue:@"refreshing..."];
    [browser setEnabled:NO];
  }
  else {
    [location setStringValue:@""];
    [service setStringValue:@""];
    [browser setEnabled:YES];

    [browser reloadColumn:0];
  }
}

- (void) browser:(NSBrowser*) brow willDisplayCell:(NSBrowserCell*) cell atRow:(NSInteger)row column:(NSInteger)col {
  if (col == 0) {
    NSString* title = [[networkServices foundServiceGroups]objectAtIndex:row];
    [cell setLeaf:NO];
    [cell setStringValue:title];
  }
  else if (col == 1) {
    NSString* group = [[brow selectedCellInColumn:0] stringValue];
    NSArray* ls = [networkServices foundServicesForGroup:group];
    NSDictionary* it = [ls objectAtIndex:row];
    NSString* title = [it valueForKey:@"service"];

    [cell setRepresentedObject:it];
    [cell setLeaf:YES];
    [cell setStringValue:title];
  }
}

- (NSInteger) browser:(NSBrowser*) brow numberOfRowsInColumn:(NSInteger) col {
  if (col == 0) {
    return [[networkServices foundServiceGroups]count];
  }
  else {
    NSString* group = [[brow selectedCellInColumn:0] stringValue];
    NSArray* ls = [networkServices foundServicesForGroup:group];
    return [ls count];
  }
}

- (void) selectService: (id)sender
{
  if ([networkServices status]) return;

  id it = [[sender selectedCell] representedObject];
  if (it) {
    [location setStringValue:[it valueForKey:@"location"]];
    [service setStringValue:[it valueForKey:@"service"]];
  }
  else {
    [location setStringValue:@""];
    [service setStringValue:@""];
  }
}
- (void) openService: (id)sender
{
  NSString* loc = [location stringValue];
  if (![loc length]) return;

  // NEXTSPACE-J: services that are not web sites have no "http://"; the
  // discover script gives a URL only for those that can be opened.
  NSURL* url = nil;
  if ([loc rangeOfString:@"://"].location != NSNotFound) {
    url = [NSURL URLWithString:loc];
  }
  if (!url || ![[NSWorkspace sharedWorkspace] openURL:url]) {
    NSRunAlertPanel(_(@"Open"),
                    _(@"There is no application to open this service (%@)."),
                    _(@"OK"), nil, nil, [loc length] ? loc : [service stringValue]);
  }
}

- (void) refreshServices: (id)sender
{
  [networkServices refresh];
}

- (void) showPanel: (id)sender
{
  [panel makeKeyAndOrderFront:sender];
  [self refreshServices:sender];
}

- (void) showPrefPanel: (id)sender
{
}

@end
