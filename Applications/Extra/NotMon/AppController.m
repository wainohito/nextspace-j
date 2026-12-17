/* 
Project: NotMon

Created: 2023-07-08 22:24:53 +0200 by oflorian

Application Controller
*/

#import "AppController.h"
#include <GNUstepGUI/GSDisplayServer.h>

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
    messages = [[NSMutableArray alloc] init];
    consoleController = [[ConsoleController alloc] init];
  }
  return self;
}

- (void) dealloc
{
  [consoleController release];
  [messages release];
  [super dealloc];
}

- (void) awakeFromNib
{
  [panelProgress setUsesThreadedAnimation:YES];
  [panel setBecomesKeyOnlyIfNeeded:YES];
}

// NEXTSPACE-J: "notmon://command?name=value&..." or "notmon://command/?..."
// is parsed by hand: NSURL refuses a query right after the host and
// characters that are not escaped.  Values are %-decoded (UTF-8).
- (NSString*) commandOfURL:(NSString*) str
{
  NSString* rest = [str substringFromIndex:[@"notmon:" length]];
  NSRange q;

  while ([rest hasPrefix:@"/"]) rest = [rest substringFromIndex:1];
  q = [rest rangeOfString:@"?"];
  if (q.location != NSNotFound) rest = [rest substringToIndex:q.location];
  while ([rest hasSuffix:@"/"]) rest = [rest substringToIndex:[rest length] - 1];

  return rest;
}

- (NSDictionary*) parseURL:(NSString*) str
{
  NSMutableDictionary* dict = [NSMutableDictionary dictionary];
  NSRange q = [str rangeOfString:@"?"];
  NSArray* ls;

  if (q.location == NSNotFound) return dict;
  ls = [[str substringFromIndex:NSMaxRange(q)] componentsSeparatedByString:@"&"];

  for (NSString* it in ls) {
    NSRange r = [it rangeOfString:@"="];
    if (r.location != NSNotFound) {
      NSString* name = [it substringToIndex:r.location];
      NSString* value = [it substringFromIndex:r.location+1];
      NSString* decoded = [value stringByReplacingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
      [dict setValue:(decoded ? decoded : value) forKey:name];
    }
  }

  return dict;
}

- (void) applicationDidBecomeActive: (NSNotification *)aNotif
{
}

// NEXTSPACE-J: NotMon.gorm has an "Info" and a "Windows" menu but no main
// menu holding them, so NotMon had no menu at all (and could not be quit
// from the screen).  Build a small main menu: Info Panel, the standard
// window commands, Hide and Quit.  There are no preferences.
- (NSMenuItem*) addItem:(NSString*) title
                 action:(SEL) action
                    key:(NSString*) key
                 toMenu:(NSMenu*) menu
{
  return [menu addItemWithTitle:title action:action keyEquivalent:key];
}

- (void) buildMainMenu
{
  NSMenu* main;
  NSMenu* info;
  NSMenu* windows;
  NSMenuItem* item;

  if ([[NSApp mainMenu] numberOfItems] > 0) return;

  main = [[NSMenu alloc] initWithTitle:@"NotMon"];

  info = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"Info", @"")];
  [self addItem:NSLocalizedString(@"Info Panel...", @"")
         action:@selector(orderFrontStandardInfoPanel:) key:@"" toMenu:info];
  item = [self addItem:NSLocalizedString(@"Info", @"")
                action:NULL key:@"" toMenu:main];
  [main setSubmenu:info forItem:item];
  [info release];

  windows = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"Windows", @"")];
  [self addItem:NSLocalizedString(@"Arrange In Front", @"")
         action:@selector(arrangeInFront:) key:@"" toMenu:windows];
  [self addItem:NSLocalizedString(@"Miniaturize Window", @"")
         action:@selector(performMiniaturize:) key:@"m" toMenu:windows];
  [self addItem:NSLocalizedString(@"Close Window", @"")
         action:@selector(performClose:) key:@"w" toMenu:windows];
  item = [self addItem:NSLocalizedString(@"Windows", @"")
                action:NULL key:@"" toMenu:main];
  [main setSubmenu:windows forItem:item];
  [NSApp setWindowsMenu:windows];
  [windows release];

  [self addItem:NSLocalizedString(@"Hide", @"")
         action:@selector(hide:) key:@"h" toMenu:main];
  [self addItem:NSLocalizedString(@"Quit", @"")
         action:@selector(terminate:) key:@"q" toMenu:main];

  [NSApp setMainMenu:main];
  [main release];
}

- (void) applicationWillFinishLaunching: (NSNotification *)aNotif
{
  [self buildMainMenu];
}

- (void) applicationDidFinishLaunching: (NSNotification *)aNotif
{
  launched = YES;
}

- (BOOL) applicationShouldTerminate: (id)sender
{
  if (!launched) {
    id url = [[[NSProcessInfo processInfo] arguments] lastObject];
    id app = [NSConnection rootProxyForConnectionWithRegisteredName:@"NotMon" host:@""];

    if (url && app) {
      [app application:nil openFile:url];
    }
  }
  return YES;
}

- (void) applicationWillTerminate: (NSNotification *)aNotif
{
}

- (BOOL) application:(NSApplication *)application
            openFile:(NSString *)fileName
{
  if ([fileName hasPrefix:@"notmon:"]) {
    NSString* command = [self commandOfURL:fileName];

    if ([command isEqualToString:@"show-panel"]) {
      NSDictionary* dict = [self parseURL:fileName];
      NSString* title = [dict valueForKey:@"title"];
      NSString* info = [dict valueForKey:@"info"];
      NSTimeInterval delay = (NSTimeInterval)[[dict valueForKey:@"delay"] integerValue];
      if (delay <= 0) delay = 5;

      [self showPanelWithTitle:title info:info delay:delay];
    }
    else if ([command isEqualToString:@"show-modal-panel"]) {
      NSDictionary* dict = [self parseURL:fileName];
      NSString* title = [dict valueForKey:@"title"];
      NSString* info = [dict valueForKey:@"info"];
      NSTimeInterval delay = (NSTimeInterval)[[dict valueForKey:@"delay"] integerValue];
      if (delay <= 0) delay = 5;

      [self showModalPanelWithTitle:title info:info delay:delay];
    }
    else if ([command isEqualToString:@"hide-panel"]) {
      [self hidePanelAfter:0];
    }
    else if ([command isEqualToString:@"show-message"]) {
      NSDictionary* dict = [self parseURL:fileName];
      NSString* title = [dict valueForKey:@"title"];
      NSString* info = [dict valueForKey:@"info"];

      [self showMessageWithTitle:title info:info];
    }
    else if ([command isEqualToString:@"show-console"]) {
      NSDictionary* dict = [self parseURL:fileName];
      NSString* cmd = [dict valueForKey:@"cmd"];
      NSString* arg = [dict valueForKey:@"arg"];

      [self showConsoleWithCommand:cmd argument:arg];
    }
    else {
      NSLog(@"unknown command in URL [%@]", fileName);
    }
    return YES;
  }

  return NO;
}

- (void)openURL:(NSPasteboard *)pboard
       userData:(NSString *)userData
          error:(NSString **)error  {
  NSString *path = [[pboard stringForType:NSStringPboardType] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\n\r"]];

  if (path) {
    [self application:NSApp openFile:path];
  }
}

- (void) showConsoleWithCommand:(NSString*) exec
                       argument:(NSString*) arg
{
  NSWindow* cpanel = [consoleController panel];
  [cpanel setLevel:NSDockWindowLevel];
  [cpanel makeKeyAndOrderFront:self];

  //ugly hack to force terminal to resize (confused by missing titlebar?)
  NSRect r = [cpanel frame];
  r.size.height = r.size.height - 1;
  [cpanel setFrame:r display:YES];

  r.size.height = r.size.height + 1;
  [cpanel setFrame:r display:YES];

  [consoleController execCommand:exec argument:arg];
}

- (void) showMessageWithTitle:(NSString*) title
                         info:(NSString*) info
{
  [self showMessageWithTitle:title info:info action:nil];
}

- (void) showMessageWithTitle:(NSString*) title
                         info:(NSString*) info
                       action:(NSString*) action
{
  MessageController* ctrl = [[MessageController alloc] init];
  NSPanel* mpanel = [ctrl panel];

  [mpanel setLevel:NSDockWindowLevel];
  [mpanel setBecomesKeyOnlyIfNeeded:YES];

  [[ctrl panelTitle] setStringValue:title?title:@""];
  [[ctrl panelInfo] setStringValue:info?info:@""];

  if (action) {
    [ctrl setActionCommand:action];
  }

  [messages addObject:ctrl];
  [self reoderMessages:nil];
}

- (void) showPanelWithTitle:(NSString*) title 
                       info:(NSString*) info
{
  [self showPanelWithTitle:title info:info delay:5];
}

- (void) showPanelWithTitle:(NSString*) title 
                       info:(NSString*) info
                      delay:(NSTimeInterval) delay
{
  [panelTitle setStringValue:title?title:@""];
  [panelInfo setStringValue:info?info:@""];
  [panelProgress animate:self];

  [panel setBecomesKeyOnlyIfNeeded:YES];
  [panel setLevel:NSDockWindowLevel];
  [panel center];
  [panel orderFront:self];

  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  [self performSelector:@selector(__hidePanel) withObject:nil afterDelay:delay];
}

- (void) showModalPanelWithTitle:(NSString*) title 
                            info:(NSString*) info
{
  [self showModalPanelWithTitle:title info:info delay:5];
}

- (void) showModalPanelWithTitle:(NSString*) title 
                            info:(NSString*) info
                           delay:(NSTimeInterval) delay
{
  [panelTitle setStringValue:title?title:@""];
  [panelInfo setStringValue:info?info:@""];
  [panelProgress animate:self];

  [panel setBecomesKeyOnlyIfNeeded:NO];
  [panel setLevel:NSDockWindowLevel];
  [panel center];
  [panel makeKeyAndOrderFront:self];

  if (delay <= 0) delay = 5;

  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  [self performSelector:@selector(__hidePanel) withObject:nil afterDelay:delay];
  [self performSelector:@selector(_grabEvents) withObject:nil afterDelay:0.5];
}

- (void) reoderMessages:(id)val {
  NSScreen* screen = [NSScreen mainScreen];
  NSRect sr = [screen visibleFrame];
  CGFloat margin = 8;
  CGFloat height = 0;
  NSInteger c = 1;

  for (MessageController* ctrl in messages) {
    NSPanel* mpanel = [ctrl panel];
    NSRect pr = [mpanel frame];

    [mpanel orderFront:self];

    height = pr.size.height;
    pr.origin.x = sr.size.width - 64 - margin - pr.size.width;
    pr.origin.y = sr.size.height - (height * c);

    if ([val integerValue] == 1) {
      pr.size.width = pr.size.width + 1;
    }

    [mpanel setFrame:pr display:YES];

    c++;
  }

  if (val == nil) {
    [self performSelector:@selector(reoderMessages:) 
               withObject:[NSNumber numberWithInteger:1]
               afterDelay:0.0];
  }
}

- (void) removeMessageController:(id) mctrl {
  [messages removeObject:mctrl];
  [self reoderMessages:nil];
}

- (void) _grabEvents {
  Window win = (Window)[panel windowRef];
  GSDisplayServer *server = GSCurrentServer();
  Display *dpy = (Display *)[server serverDevice];

  int status = XGrabPointer(dpy, win, True,
		     PointerMotionMask | ButtonReleaseMask | ButtonPressMask,
		     GrabModeAsync, GrabModeAsync, win, None, CurrentTime);

  XFlush(dpy);
}


- (void) __hidePanel {
  [panel orderOut:self];
}

- (void) hidePanelAfter:(NSTimeInterval) time
{
  [NSObject cancelPreviousPerformRequestsWithTarget:self];
  if (time == 0.0) {
    NSLog(@"hide panel now");
    [self __hidePanel];
  }
  else {
    NSLog(@"hide panel after %f", time);
    [self performSelector:@selector(__hidePanel) withObject:nil afterDelay:time];
  }
}

- (void) showPrefPanel:(id)sender
{
}

@end
