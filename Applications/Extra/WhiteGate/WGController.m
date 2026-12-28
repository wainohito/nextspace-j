#import "WGController.h"
#import "WGShieldView.h"
#import "WGBus.h"

#undef _
#define _(s) NSLocalizedString(s, nil)
#define WHITEGATE @"/usr/bin/whitegate"
// Olaireky (package olaireky-nextspace): how much each app sent and received,
// from what whitegated records (WhiteGate 0.3.0 and later)
#define OLAIREKY @"/Applications/Olaireky.app"

// The modes, in the Mode submenu's order (tags 0..3)
static NSString *const MODES[] = { @"log", @"inbound", @"normal", @"hard" };

@implementation WGController

- (NSMenuItem *)add:(NSString *)title action:(SEL)action key:(NSString *)key to:(NSMenu *)menu
{
  NSMenuItem *i = (NSMenuItem *)[menu addItemWithTitle:title action:action keyEquivalent:key ? key : @""];
  [i setTarget:self];
  return i;
}

- (NSMenu *)submenu:(NSString *)title of:(NSMenu *)menu
{
  NSMenu *sub = [[[NSMenu alloc] initWithTitle:title] autorelease];
  NSMenuItem *i = (NSMenuItem *)[menu addItemWithTitle:title action:NULL keyEquivalent:@""];
  [menu setSubmenu:sub forItem:i];
  return sub;
}

- (void)makeMenu
{
  // Not "WhiteGate": that is the menu of WhiteGate's own (Qt) windows.
  NSMenu *menu = [[[NSMenu alloc] initWithTitle:_(@"WhiteGate Status")] autorelease];

  NSMenu *info = [self submenu:_(@"Info") of:menu];
  [[info addItemWithTitle:_(@"Info Panel...")
                   action:@selector(orderFrontStandardInfoPanel:)
            keyEquivalent:@""] setTarget:NSApp];

  NSMenu *mode = [self submenu:_(@"Mode") of:menu];
  [[self add:_(@"Record Only (block nothing)") action:@selector(setMode:) key:nil to:mode] setTag:0];
  [[self add:_(@"From outside only") action:@selector(setMode:) key:nil to:mode] setTag:1];
  [[self add:_(@"Ask Before New Connections") action:@selector(setMode:) key:nil to:mode] setTag:2];
  [[self add:_(@"Strict (only what is allowed)") action:@selector(setMode:) key:nil to:mode] setTag:3];
  [self add:_(@"Turn WhiteGate Off") action:@selector(toggleOff:) key:nil to:mode];

  NSMenu *pause = [self submenu:_(@"Pause") of:menu];
  [[self add:_(@"For 15 Minutes") action:@selector(pause:) key:nil to:pause] setTag:15 * 60];
  [[self add:_(@"For an Hour") action:@selector(pause:) key:nil to:pause] setTag:60 * 60];
  [[self add:_(@"Resume") action:@selector(pause:) key:nil to:pause] setTag:0];

  NSMenu *show = [self submenu:_(@"Connections") of:menu];
  [self add:_(@"Apps' Connections...") action:@selector(showApps:) key:@"a" to:show];
  [self add:_(@"System's Connections...") action:@selector(showSystem:) key:nil to:show];
  [self add:_(@"Connections Now...") action:@selector(showNow:) key:@"n" to:show];
  [self add:_(@"Open to Others...") action:@selector(showListen:) key:nil to:show];
  [self add:_(@"Blocked...") action:@selector(showBlocked:) key:nil to:show];
  [self add:_(@"Allowed and Blocked Lists...") action:@selector(showRules:) key:nil to:show];
  [self add:_(@"Ads and Tracking...") action:@selector(showAdblock:) key:nil to:show];
  [self add:_(@"Traffic by App (Olaireky)...") action:@selector(showTraffic:) key:@"t" to:show];

  [[menu addItemWithTitle:_(@"Hide") action:@selector(hide:) keyEquivalent:@"h"] setTarget:NSApp];
  [[menu addItemWithTitle:_(@"Quit") action:@selector(terminate:) keyEquivalent:@"q"] setTarget:NSApp];

  [NSApp setMainMenu:menu];
}

- (void)applicationWillFinishLaunching:(NSNotification *)n
{
  [self makeMenu];
}

- (void)applicationDidFinishLaunching:(NSNotification *)n
{
  shield = [[WGShieldView alloc] initWithFrame:NSMakeRect(0, 0, 64, 64)];
  [[NSApp iconWindow] setContentView:shield];
  [self refresh:nil];
  timer = [[NSTimer scheduledTimerWithTimeInterval:2.0
                                            target:self
                                          selector:@selector(refresh:)
                                          userInfo:nil
                                           repeats:YES] retain];
}

//---------------------------------------------------------------- state

- (NSString *)mode
{
  return status ? [status objectForKey:@"mode"] : nil;
}

- (BOOL)paused
{
  return [[status objectForKey:@"paused_until"] doubleValue] > 0;
}

- (void)refresh:(NSTimer *)t
{
  [status release];
  status = [[[WGBus shared] status] retain];

  NSString *mode = [self mode];
  NSColor *fill;
  NSString *label;
  NSString *tip = nil;
  BOOL check = NO;
  NSColor *amber = [NSColor colorWithCalibratedRed:0.88 green:0.63 blue:0.13 alpha:1];
  NSColor *green = [NSColor colorWithCalibratedRed:0.23 green:0.60 blue:0.28 alpha:1];
  NSColor *red = [NSColor colorWithCalibratedRed:0.80 green:0.20 blue:0.20 alpha:1];
  NSColor *gray = [NSColor colorWithCalibratedWhite:0.55 alpha:1];

  if (status == nil) {
    fill = gray, label = _(@"Not running"), tip = _(@"WhiteGate isn't running");
  } else if ([mode isEqualToString:@"off"]) {
    fill = gray, label = _(@"Off"), tip = _(@"Off: every app can connect anywhere");
  } else if ([self paused]) {
    fill = gray, label = _(@"Paused"), tip = _(@"Paused: nothing is blocked for now");
  } else if ([mode isEqualToString:@"log"]) {
    fill = amber, label = _(@"Log only"), tip = _(@"Log mode: recording, nothing is blocked yet");
  } else if ([[status objectForKey:@"resting"] boolValue]) {
    fill = amber, label = _(@"Log only"), tip = _(@"Recording only: no desktop to ask on");
  } else if ([mode isEqualToString:@"inbound"]) {
    fill = green, label = _(@"Inbound"), tip = _(@"From outside only"), check = YES;
  } else if ([mode isEqualToString:@"hard"]) {
    fill = red, label = _(@"Strict"), tip = _(@"Strict: only allowed connections"), check = YES;
  } else {
    fill = green, label = _(@"On"), tip = _(@"On: asks before new connections"), check = YES;
  }
  if (![[shield label] isEqualToString:label] || ![[shield fill] isEqual:fill] || [shield check] != check) {
    [shield setFill:fill];
    [shield setLabel:label];
    [shield setCheck:check];
    [shield setNeedsDisplay:YES];
  }
  if (![[shield toolTip] isEqualToString:tip]) {
    [shield setToolTip:tip];
  }
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
  SEL a = [item action];
  NSString *mode = [self mode];
  BOOL on = status != nil && ![mode isEqualToString:@"off"];

  if (a == @selector(setMode:)) {
    [item setState:on && [mode isEqualToString:MODES[[item tag]]] ? NSOnState : NSOffState];
    return status != nil;
  }
  if (a == @selector(toggleOff:)) {
    [item setTitle:on || status == nil ? _(@"Turn WhiteGate Off") : _(@"Turn WhiteGate On")];
    return status != nil;
  }
  if (a == @selector(showTraffic:)) {
    return [[NSFileManager defaultManager] fileExistsAtPath:OLAIREKY];
  }
  if (a == @selector(pause:)) {
    return on && ([item tag] == 0 ? [self paused] : ![mode isEqualToString:@"log"]);
  }
  return YES;
}

//---------------------------------------------------------------- changes

// The submenu a choice was made in stays open in GNUstep: close it
- (void)closeMenuOf:(id)sender
{
  if ([sender isKindOfClass:[NSMenuItem class]] && [sender menu] != [NSApp mainMenu]) {
    [[sender menu] close];
  }
}

- (void)report:(NSString *)error
{
  if (error) {
    NSRunAlertPanel(@"WhiteGate", _(@"WhiteGate didn't make the change: %@"), _(@"OK"), nil, nil,
                    error);
  }
  [self refresh:nil];
}

- (void)setMode:(id)sender
{
  [self closeMenuOf:sender];
  NSString *mode = MODES[[sender tag]];
  WGBus *bus = [WGBus shared];
  NSString *error = nil;

  if ([[self mode] isEqualToString:@"off"]) {
    error = [bus call:@"SetEnabled" boolean:YES];
    [self refresh:nil];  // turned on: in the mode it had before
  }
  if (error == nil) {
    // Leaving log mode turns what was recorded into the first rules
    BOOL start = ([[self mode] isEqualToString:@"log"] || [[self mode] isEqualToString:@"inbound"]) &&
                 ([mode isEqualToString:@"normal"] || [mode isEqualToString:@"hard"]);
    error = [bus call:start ? @"StartProtection" : @"SetMode" string:mode];
  }
  [self report:error];
}

- (void)toggleOff:(id)sender
{
  [self closeMenuOf:sender];
  BOOL off = [[self mode] isEqualToString:@"off"];
  [self report:[[WGBus shared] call:@"SetEnabled" boolean:off]];
}

- (void)pause:(id)sender
{
  [self closeMenuOf:sender];
  [self report:[[WGBus shared] call:@"Pause" unsigned:(unsigned)[sender tag]]];
}

//---------------------------------------------------------------- windows

- (void)show:(NSString *)page
{
  if (![[NSFileManager defaultManager] isExecutableFileAtPath:WHITEGATE]) {
    NSRunAlertPanel(@"WhiteGate", _(@"WhiteGate (%@) is not installed."), _(@"OK"), nil, nil,
                    WHITEGATE);
    return;
  }
  [NSTask launchedTaskWithLaunchPath:WHITEGATE arguments:[NSArray arrayWithObjects:@"--show", page, nil]];
}

- (void)show:(NSString *)page from:(id)sender
{
  [self closeMenuOf:sender];
  [self show:page];
}

- (void)showApps:(id)sender { [self show:@"apps" from:sender]; }
- (void)showSystem:(id)sender { [self show:@"system" from:sender]; }
- (void)showNow:(id)sender { [self show:@"now" from:sender]; }
- (void)showListen:(id)sender { [self show:@"listen" from:sender]; }
- (void)showBlocked:(id)sender { [self show:@"blocked" from:sender]; }
- (void)showRules:(id)sender { [self show:@"rules" from:sender]; }
- (void)showAdblock:(id)sender { [self show:@"adblock" from:sender]; }

- (void)showTraffic:(id)sender
{
  [self closeMenuOf:sender];
  [[NSWorkspace sharedWorkspace] launchApplication:OLAIREKY];
}

@end
