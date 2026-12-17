/* 
   Project: RemoteView

   Author: Parallels

   Created: 2023-05-09 07:49:50 +0000 by parallels
   
   Application Controller
*/

#import "AppController.h"
#import "VNCDisplay.h"
#import "RDPDisplay.h"

@implementation AppController

+ (void) initialize
{
  NSMutableDictionary *defaults = [NSMutableDictionary dictionary];

  [[NSUserDefaults standardUserDefaults] registerDefaults: defaults];
  [[NSUserDefaults standardUserDefaults] synchronize];
}

- (id) init {
  if ((self = [super init])) {
  }
  return self;
}

- (void) dealloc {
  [super dealloc];
}

- (void) awakeFromNib {
}

- (void) applicationDidFinishLaunching: (NSNotification *)aNotif {
  NSUserDefaults* cfg = [NSUserDefaults standardUserDefaults];
  NSString* last = [cfg stringForKey:@"last_hostname"];
  [connectionParA setStringValue:(last ? last : @"")];

  // serial connections need minicom
  if (![self commandExists:@"minicom"]) {
    NSInteger i = [connectionType indexOfItemWithTag:3];
    if (i >= 0) {
      [[connectionType menu] setAutoenablesItems:NO];
      [[connectionType itemAtIndex:i] setEnabled:NO];
    }
  }

  [self changeConnectionType:nil];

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

- (BOOL) commandExists:(NSString*) name {
  NSString* path = [[[NSProcessInfo processInfo] environment] objectForKey:@"PATH"];
  NSEnumerator* en = [[path componentsSeparatedByString:@":"] objectEnumerator];
  NSString* dir;
  NSFileManager* fm = [NSFileManager defaultManager];

  while ((dir = [en nextObject])) {
    if ([fm isExecutableFileAtPath:[dir stringByAppendingPathComponent:name]]) return YES;
  }
  return NO;
}

- (BOOL) applicationShouldTerminate: (id)sender
{
  return YES;
}

- (void) applicationWillTerminate: (NSNotification *)aNotif
{
}

- (void)openURL:(NSPasteboard *)pboard
       userData:(NSString *)userData
          error:(NSString **)error  {
  NSString *path = [[pboard stringForType:NSStringPboardType] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\n\r"]];

  if (path) {
    [self application:NSApp openFile:path];
  }
}

- (BOOL) application: (NSApplication *)application
	    openFile: (NSString *)fileName
{
  NSURL* url = [NSURL URLWithString:fileName];
  [self application:application openURL:url];
  return YES;
}


- (BOOL) application: (NSApplication *)application
	    openURL: (NSURL *)url
{
  if ([[url scheme] isEqualToString:@"vnc"]) {
    VNCDisplay* display = [[VNCDisplay alloc] init];
    [display connect:url];
    [display showWindow];
  }
  else if ([[url scheme] isEqualToString:@"rdp"]) {
    RDPDisplay* display = [[RDPDisplay alloc] init];
    [display setURL:url];
    [display showWindow];
    [display connect];
  }
  else if (url) {
    NSInteger type = 0;
    if ([[url scheme] isEqualToString:@"ssh"]) type = 1;
    if ([[url scheme] isEqualToString:@"telnet"]) type = 2;
    if ([[url scheme] isEqualToString:@"uart"]) type = 3;

    [connectionType selectItemWithTag:type];
    [self changeConnectionType:connectionType];

    [connectionParA setStringValue:([url host] ? [url host] : @"")];
    [connectionParB setStringValue:([url user] ? [url user] : @"")];
    [connectionParC setStringValue:@""];

    [connectionPanel makeKeyAndOrderFront:self];
  }
  return YES;
}

- (void) openTermWithURL:(NSURL*) url {
  NSString* wp = [[NSBundle mainBundle] resourcePath];
  NSString* exec = [wp stringByAppendingPathComponent:@"connect"];
  NSMutableArray* args = [NSMutableArray array];
  [args addObject:[url description]];

  NSLog(@"exec %@ args %@", exec, args);

  NSTask* task = [[[NSTask alloc] init] autorelease];
  [task setLaunchPath:exec];
  [task setArguments:args];
  [task setCurrentDirectoryPath:wp];
  
  [task launch];
}

- (void) newDisplay: (id)sender {
  [connectionPanel makeKeyAndOrderFront:sender];
}

- (void) changeConnectionType: (id)sender {
  NSInteger t = [[connectionType selectedItem]tag];
  [connectionParC setStringValue:@""];
  if (t == 1 || t == 2) {
    [labelParA setStringValue:_(@"Host Name:")];
    [labelParB setStringValue:_(@"User:")];
    [labelParB setHidden:NO];
    [labelParC setHidden:YES];
    [connectionParC setHidden:YES];
    [connectionParB setHidden:NO];
  }
  else if (t == 3) {
    [labelParA setStringValue:@"/dev/"];
    [labelParB setStringValue:_(@"Speed:")];
    [labelParB setHidden:NO];
    [labelParC setHidden:YES];
    [connectionParC setHidden:YES];
    [connectionParB setHidden:NO];
  }
  else if (t == 4) {
    [labelParA setStringValue:_(@"Host Name:")];
    [labelParB setStringValue:_(@"User:")];
    [labelParB setHidden:NO];
    [connectionParB setHidden:NO];
    [labelParC setStringValue:_(@"Password:")];
    [labelParC setHidden:NO];
    [connectionParC setHidden:NO];
  }
  else {
    [labelParA setStringValue:_(@"Host Name:")];
    [labelParB setHidden:YES];
    [connectionParB setHidden:YES];
    [labelParC setStringValue:_(@"Password:")];
    [labelParC setHidden:NO];
    [connectionParC setHidden:NO];
  }
}

- (void) connectDisplay: (id)sender {
  NSString* host = [connectionParA stringValue];
  NSInteger type = [[connectionType selectedItem]tag];

  if (![host length]) return;

  if (type == 0) {
    NSURL* url = [NSURL URLWithString:host];
    if (![url host]) {
      url = [NSURL URLWithString:[NSString stringWithFormat:@"vnc://%@", host]];
    }
    if (![url host]) {
      NSRunAlertPanel(_(@"VNC"), _(@"Invalid host name: %@"), _(@"OK"), nil, nil, host);
      return;
    }

    NSUserDefaults* cfg = [NSUserDefaults standardUserDefaults];
    [cfg setValue:host forKey:@"last_hostname"];

    VNCDisplay* display = [[VNCDisplay alloc] init];
    NSString* pass = [connectionParC stringValue];
    [display connect:url password:([pass length] ? pass : [url password])];
    [display showWindow];
  }
  else if (type == 4) {
    NSURL* url = [NSURL URLWithString:host];
    NSString* u = [connectionParB stringValue];
    if (![url host]) {
      if ([u length]) {
        url = [NSURL URLWithString:[NSString stringWithFormat:@"rdp://%@@%@", u, host]];
      }
      else {
        url = [NSURL URLWithString:[NSString stringWithFormat:@"rdp://%@", host]];
      }
    }
    if (![url host]) {
      NSRunAlertPanel(_(@"RDP"), _(@"Invalid host name: %@"), _(@"OK"), nil, nil, host);
      return;
    }

    NSUserDefaults* cfg = [NSUserDefaults standardUserDefaults];
    [cfg setValue:host forKey:@"last_hostname"];

    RDPDisplay* display = [[RDPDisplay alloc] init];
    [display setURL:url];
    if ([[connectionParC stringValue] length]) {
      [display setPassword:[connectionParC stringValue]];
    }
    [display showWindow];
    [display connect];
  }
  else {
    NSString* p = @"unknown";
    NSString* u = [connectionParB stringValue];

    if (type == 1) p = @"ssh";
    if (type == 2) p = @"telnet";
    if (type == 3) p = @"uart";

    NSLog(@"connect to %@", p);

    NSURL* url = [NSURL URLWithString:host];
    if (![url host]) {
      if ([u length]) {
        url = [NSURL URLWithString:[NSString stringWithFormat:@"%@://%@@%@", p, u, host]];
      }
      else {
        url = [NSURL URLWithString:[NSString stringWithFormat:@"%@://%@", p, host]];
      }
    }
    if (url) {
      [self openTermWithURL:url];
    }
  }

  [connectionPanel orderOut:sender];
}

- (void) showPrefPanel: (id)sender
{
}

@end
