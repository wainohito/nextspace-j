/* TempMon: the temperatures of all sensors, nearly in real time.
   The timer runs only while the window can be seen: not when it is
   miniaturized or the application hidden. */
#import "AppController.h"
#import "TempView.h"

#include <sys/prctl.h>

#undef _
#define _(s) NSLocalizedString(s, nil)

@implementation AppController

- (NSMenu *) submenu: (NSString *)title of: (NSMenu *)menu
{
  NSMenu *sub = [[NSMenu alloc] initWithTitle: title];

  [menu setSubmenu: sub forItem: [menu addItemWithTitle: title action: NULL keyEquivalent: @""]];
  return sub;
}

- (void) makeMenu
{
  NSMenu *menu = [[NSMenu alloc] initWithTitle: @"TempMon"], *sub;
  int seconds[] = {1, 2, 5, 10};

  sub = [self submenu: _(@"Info") of: menu];
  [sub addItemWithTitle: _(@"Info Panel...")
                 action: @selector(orderFrontStandardInfoPanel:) keyEquivalent: @""];

  sub = [self submenu: _(@"View") of: menu];
  [[sub addItemWithTitle: _(@"Reset Maximum") action: @selector(resetMaximum:)
           keyEquivalent: @"r"] setTarget: self];
  intervalMenu = [self submenu: _(@"Update Every") of: sub];
  for (int i = 0; i < 4; i++) {
    NSString *t = [NSString stringWithFormat: _(@"%d s"), seconds[i]];
    id <NSMenuItem> item = [intervalMenu addItemWithTitle: t action: @selector(setInterval:)
                                            keyEquivalent: @""];
    [item setTarget: self];
    [item setTag: seconds[i]];
  }

  sub = [self submenu: _(@"Window") of: menu];
  [sub addItemWithTitle: _(@"Miniaturize") action: @selector(performMiniaturize:) keyEquivalent: @"m"];
  [sub addItemWithTitle: _(@"Close") action: @selector(performClose:) keyEquivalent: @"w"];

  [menu addItemWithTitle: _(@"Hide") action: @selector(hide:) keyEquivalent: @"h"];
  [menu addItemWithTitle: _(@"Quit") action: @selector(terminate:) keyEquivalent: @"q"];
  [NSApp setMainMenu: menu];
}

- (void) markInterval
{
  for (id <NSMenuItem> item in [intervalMenu itemArray])
    [item setState: [item tag] == interval ? NSOnState : NSOffState];
}

- (void) makeWindow
{
  NSRect screen = [[NSScreen mainScreen] visibleFrame];
  unsigned style = NSTitledWindowMask | NSClosableWindowMask | NSMiniaturizableWindowMask
                   | NSResizableWindowMask;
  CGFloat width = [NSScroller scrollerWidth] + 420;
  NSScrollView *scroll;
  NSRect frame;

  view = [[TempView alloc] initWithFrame: NSMakeRect(0, 0, 420, 100)];
  frame.size = NSMakeSize(width, MIN([view frame].size.height + 4, screen.size.height - 80));
  frame.origin = NSMakePoint(NSMidX(screen) - width / 2,
                             NSMidY(screen) - frame.size.height / 2);
  window = [[NSWindow alloc] initWithContentRect: frame styleMask: style
                                         backing: NSBackingStoreBuffered defer: YES];
  [window setReleasedWhenClosed: NO];
  [window setTitle: _(@"Temperatures")];
  [window setMinSize: NSMakeSize(300, 160)];
  [window setDelegate: self];

  scroll = [[NSScrollView alloc] initWithFrame: [[window contentView] bounds]];
  [scroll setHasVerticalScroller: YES];
  [scroll setBorderType: NSBezelBorder];
  [scroll setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  [view setAutoresizingMask: NSViewWidthSizable];
  [scroll setDocumentView: view];
  [[window contentView] addSubview: scroll];
  [view setFrameSize: NSMakeSize([scroll contentSize].width, [view frame].size.height)];
  [window setFrameAutosaveName: @"TempMon"];
}

/* ---- the timer ---- */

- (void) stop
{
  [timer invalidate];
  timer = nil;
}

- (void) start
{
  double now = [NSDate timeIntervalSinceReferenceDate];

  [self stop];
  [view update: YES];
  /* at whole multiples of the interval, as wmtempmon: one wake-up for both */
  timer = [[NSTimer alloc] initWithFireDate:
             [NSDate dateWithTimeIntervalSinceReferenceDate: (floor(now / interval) + 1) * interval]
                                   interval: interval target: self
                                   selector: @selector(tick:) userInfo: nil repeats: YES];
  [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSDefaultRunLoopMode];
}

- (void) tick: (NSTimer *)t
{
  [view update: NO];
}

/* ---- actions ---- */

- (void) setInterval: (id)sender
{
  interval = [sender tag];
  [[NSUserDefaults standardUserDefaults] setInteger: interval forKey: @"UpdateInterval"];
  [self markInterval];
  if (timer != nil)
    [self start];
}

- (void) resetMaximum: (id)sender
{
  [view resetMaximum];
}

/* ---- the application and the window ---- */

- (void) applicationWillFinishLaunching: (NSNotification *)n
{
  interval = [[NSUserDefaults standardUserDefaults] integerForKey: @"UpdateInterval"];
  if (interval < 1 || interval > 60)
    interval = 2;
  [self makeMenu];
  [self markInterval];
}

- (void) applicationDidFinishLaunching: (NSNotification *)n
{
  /* the kernel may wake us together with others */
  prctl(PR_SET_TIMERSLACK, 50000000UL, 0, 0, 0);
  [self makeWindow];
  [window makeKeyAndOrderFront: nil];
  [self start];
}

/* opened again (a right click on wmtempmon) while the window is away */
- (void) applicationDidBecomeActive: (NSNotification *)n
{
  if ([window isMiniaturized])
    [window deminiaturize: nil];
}

- (void) applicationDidHide: (NSNotification *)n
{
  [self stop];
}

- (void) applicationDidUnhide: (NSNotification *)n
{
  if (window != nil && ![window isMiniaturized])
    [self start];
}

- (void) windowDidMiniaturize: (NSNotification *)n
{
  [self stop];
}

- (void) windowDidDeminiaturize: (NSNotification *)n
{
  [self start];
}

- (void) windowWillClose: (NSNotification *)n
{
  [self stop];
  [NSApp terminate: nil];
}

@end
