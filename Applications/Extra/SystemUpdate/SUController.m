#import "SUController.h"

#undef _
#define _(s) NSLocalizedString(s, nil)
#define HELPER @"/usr/NextSpace/bin/nextspace-update-helper"
#define CHECK @"/usr/NextSpace/bin/nextspace-update-check"
// Told to Workspace (its Dock icon shows whether updates are waiting)
#define CHANGED @"NXSystemUpdateDidChange"

@implementation SUController

//---------------------------------------------------------------- window

- (NSTextField *)label:(NSRect)r
{
  NSTextField *t = [[[NSTextField alloc] initWithFrame:r] autorelease];
  [t setEditable:NO];
  [t setSelectable:NO];
  [t setBezeled:NO];
  [t setDrawsBackground:NO];
  [[panel contentView] addSubview:t];
  return t;
}

- (NSButton *)button:(NSString *)title frame:(NSRect)r action:(SEL)a
{
  NSButton *b = [[[NSButton alloc] initWithFrame:r] autorelease];
  [b setTitle:title];
  [b setTarget:self];
  [b setAction:a];
  [[panel contentView] addSubview:b];
  return b;
}

- (void)makePanel
{
  panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 480, 400)
                                     styleMask:NSTitledWindowMask | NSClosableWindowMask
                                       backing:NSBackingStoreBuffered
                                         defer:NO];
  [panel setTitle:_(@"System Update")];
  [panel setDelegate:self];

  summary = [self label:NSMakeRect(16, 344, 448, 40)];
  [summary setFont:[NSFont boldSystemFontOfSize:13]];

  NSScrollView *sv = [[[NSScrollView alloc] initWithFrame:NSMakeRect(16, 160, 448, 176)] autorelease];
  [sv setHasVerticalScroller:YES];
  [sv setBorderType:NSBezelBorder];
  details = [[[NSTextView alloc] initWithFrame:[[sv contentView] bounds]] autorelease];
  [details setEditable:NO];
  [details setFont:[NSFont userFixedPitchFontOfSize:11]];
  [sv setDocumentView:details];
  [[panel contentView] addSubview:sv];

  NSButtonCell *radio = [[[NSButtonCell alloc] init] autorelease];
  [radio setButtonType:NSRadioButton];
  scope = [[[NSMatrix alloc] initWithFrame:NSMakeRect(16, 100, 448, 48)
                                      mode:NSRadioModeMatrix
                                 prototype:radio
                              numberOfRows:2
                           numberOfColumns:1] autorelease];
  [scope setCellSize:NSMakeSize(448, 22)];
  [scope setIntercellSpacing:NSMakeSize(0, 4)];
  [[panel contentView] addSubview:scope];

  progress = [[[NSProgressIndicator alloc] initWithFrame:NSMakeRect(16, 72, 448, 16)] autorelease];
  [progress setIndeterminate:NO];
  [progress setMinValue:0];
  [progress setMaxValue:100];
  [[panel contentView] addSubview:progress];
  step = [self label:NSMakeRect(16, 50, 448, 18)];
  [step setFont:[NSFont systemFontOfSize:10]];

  closeButton = [self button:_(@"Close") frame:NSMakeRect(272, 12, 96, 26) action:@selector(close:)];
  updateButton = [self button:_(@"Update") frame:NSMakeRect(376, 12, 88, 26)
                       action:@selector(update:)];
  [updateButton setKeyEquivalent:@"\r"];
}

- (void)applicationWillFinishLaunching:(NSNotification *)n
{
  NSMenu *menu = [[[NSMenu alloc] initWithTitle:_(@"System Update")] autorelease];
  [[menu addItemWithTitle:_(@"Hide") action:@selector(hide:) keyEquivalent:@"h"] setTarget:NSApp];
  [[menu addItemWithTitle:_(@"Quit") action:@selector(terminate:) keyEquivalent:@"q"]
      setTarget:NSApp];
  [NSApp setMainMenu:menu];
}

- (void)applicationDidFinishLaunching:(NSNotification *)n
{
  NSString *c = [[NSUserDefaults standardUserDefaults] stringForKey:@"InstallComponent"];

  [self makePanel];
  [panel center];
  [panel makeKeyAndOrderFront:nil];
  // The helper installs only what it knows (a fixed package list each)
  if ([c isEqualToString:@"virt-manager"]) {
    ASSIGN(component, c);
    [self offerInstall];
  } else {
    [self refresh];
  }
}

// Closing the window quits the application (its menu and icon go too)
- (void)windowWillClose:(NSNotification *)n
{
  [NSApp performSelector:@selector(terminate:) withObject:self afterDelay:0];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(id)sender
{
  return YES;
}

- (BOOL)applicationShouldTerminate:(id)sender
{
  return task == nil || ![task isRunning];  // not in the middle of an update
}

- (void)close:(id)sender
{
  if (task != nil && [task isRunning]) {
    NSBeep();
    return;
  }
  [panel close];
}

- (void)busy:(BOOL)busy
{
  [updateButton setEnabled:!busy];
  [closeButton setEnabled:!busy];
  [scope setEnabled:!busy];
  if (!busy) {
    [progress setDoubleValue:0];
  }
}

//---------------------------------------------------------------- helper

// Runs the helper as root (sudo -n: no password for the sudo group), and
// then the selector.  Its "progress N TEXT" lines move the bar.
- (void)runHelper:(NSString *)command then:(SEL)selector
{
  NSPipe *pipe = [NSPipe pipe];

  [self busy:YES];
  [taskOutput release];
  taskOutput = [NSMutableString new];
  [taskError release];
  taskError = nil;
  taskDone = selector;

  // Moving until apt reports its first progress (preparing, lists...)
  [progress setIndeterminate:YES];
  [progress startAnimation:nil];
  [step setStringValue:_(@"Preparing...")];

  task = [NSTask new];
  [task setLaunchPath:@"/usr/bin/sudo"];
  [task setArguments:@[ @"-n", HELPER, command ]];
  [task setStandardOutput:pipe];
  [task setStandardError:pipe];
  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(helperOutput:)
                                               name:NSFileHandleReadCompletionNotification
                                             object:[pipe fileHandleForReading]];
  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(helperDone:)
                                               name:NSTaskDidTerminateNotification
                                             object:task];
  [[pipe fileHandleForReading] readInBackgroundAndNotify];
  [task launch];
}

- (void)helperLine:(NSString *)line
{
  if ([line hasPrefix:@"progress "]) {
    NSArray *f = [line componentsSeparatedByString:@" "];
    if ([progress isIndeterminate]) {
      [progress stopAnimation:nil];
      [progress setIndeterminate:NO];
    }
    if ([f count] >= 2) {
      [progress setDoubleValue:[[f objectAtIndex:1] doubleValue]];
    }
    if ([f count] >= 3) {
      [step setStringValue:[[f subarrayWithRange:NSMakeRange(2, [f count] - 2)]
                               componentsJoinedByString:@" "]];
    }
  } else if ([line hasPrefix:@"error "]) {
    ASSIGN(taskError, [line substringFromIndex:6]);
  } else if ([line rangeOfString:@"sudo:"].location != NSNotFound) {
    ASSIGN(taskError, _(@"Only administrators (the sudo group) can update the system."));
  }
}

- (void)helperOutput:(NSNotification *)n
{
  NSData *d = [[n userInfo] objectForKey:NSFileHandleNotificationDataItem];
  if ([d length] == 0) {
    return;  // end of output
  }
  NSString *s = [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease];
  [taskOutput appendString:s ? s : @""];
  NSRange nl;
  while ((nl = [taskOutput rangeOfString:@"\n"]).location != NSNotFound) {
    [self helperLine:[taskOutput substringToIndex:nl.location]];
    [taskOutput deleteCharactersInRange:NSMakeRange(0, nl.location + 1)];
  }
  [[n object] readInBackgroundAndNotify];
}

- (void)helperDone:(NSNotification *)n
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  if ([taskOutput length] > 0) {
    [self helperLine:taskOutput];
  }
  if (taskError == nil && [task terminationStatus] != 0) {
    ASSIGN(taskError, _(@"The update helper failed."));
  }
  [task release];
  task = nil;
  [progress stopAnimation:nil];
  [progress setIndeterminate:NO];
  [self busy:NO];
  [step setStringValue:@""];
  [self performSelector:taskDone];
}

//---------------------------------------------------------------- check

- (void)refresh
{
  [summary setStringValue:_(@"Checking for updates...")];
  [details setString:@""];
  [self runHelper:@"refresh" then:@selector(refreshed)];
}

- (void)refreshed
{
  if (taskError) {
    [summary setStringValue:_(@"Could not check for updates.")];
    [details setString:taskError];
    [updateButton setEnabled:NO];
    [scope setEnabled:NO];
    return;
  }
  [self showUpdates];
}

// nextspace-update-check: "nextspace|debian PACKAGE OLD NEW" lines
- (void)readUpdates
{
  NSTask *t = [NSTask new];
  NSPipe *pipe = [NSPipe pipe];
  NSMutableArray *ns = [NSMutableArray array], *deb = [NSMutableArray array];

  [t setLaunchPath:CHECK];
  [t setStandardOutput:pipe];
  [t launch];
  NSData *d = [[pipe fileHandleForReading] readDataToEndOfFile];
  [t waitUntilExit];
  [t release];
  NSString *s = [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease];
  for (NSString *line in [s componentsSeparatedByString:@"\n"]) {
    NSArray *f = [line componentsSeparatedByString:@" "];
    if ([f count] < 4) {
      continue;
    }
    NSArray *u = [f subarrayWithRange:NSMakeRange(1, 3)];
    if ([[f objectAtIndex:0] isEqualToString:@"nextspace"]) {
      [ns addObject:u];
    } else {
      [deb addObject:u];
    }
  }
  ASSIGN(nextspaceUpdates, ns);
  ASSIGN(debianUpdates, deb);
}

// The NEXTSPACE-J in use: nextspace-j's package version without the
// Debian suffix (20261202.0031+gcf1fe85c), nil if it isn't a package.
static NSString *installedNextSpaceVersion(void)
{
  NSTask *task = [NSTask new];
  NSPipe *pipe = [NSPipe pipe];
  NSString *version = nil;

  [task setLaunchPath:@"/usr/bin/dpkg-query"];
  [task setArguments:@[ @"-W", @"-f", @"${db:Status-Abbrev}${Version}", @"nextspace-j" ]];
  [task setStandardOutput:pipe];
  [task setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [task launch];
    NSData *d = [[pipe fileHandleForReading] readDataToEndOfFile];
    [task waitUntilExit];
    NSString *out = [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease];
    if ([task terminationStatus] == 0 && [out hasPrefix:@"ii "]) {
      version = [[out substringFromIndex:3]
          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
      NSRange r = [version rangeOfString:@"~deb"];
      if (r.location != NSNotFound) {
        version = [version substringToIndex:r.location];
      }
    }
  NS_HANDLER
    version = nil;
  NS_ENDHANDLER
  [task release];
  return [version length] > 0 ? version : nil;
}

- (void)showUpdates
{
  [self readUpdates];
  NSUInteger n = [nextspaceUpdates count], m = [debianUpdates count];
  NSMutableString *text = [NSMutableString string];
  NSString *version = installedNextSpaceVersion();

  if (version != nil) {
    [text appendFormat:@"%@ %@\n\n", _(@"NEXTSPACE-J in use:"), version];
  }
  if (n > 0) {
    [text appendFormat:@"%@\n", _(@"NEXTSPACE-J:")];
    for (NSArray *u in nextspaceUpdates) {
      [text appendFormat:@"  %@  %@ -> %@\n", u[0], u[1], u[2]];
    }
  }
  if (m > 0) {
    [text appendFormat:@"%@%@\n", n > 0 ? @"\n" : @"", _(@"Debian:")];
    for (NSArray *u in debianUpdates) {
      [text appendFormat:@"  %@  %@ -> %@\n", u[0], u[1], u[2]];
    }
  }
  [details setString:text];

  [[scope cellAtRow:0 column:0]
      setTitle:[NSString stringWithFormat:_(@"Update NEXTSPACE-J only (%lu)"), (unsigned long)n]];
  [[scope cellAtRow:1 column:0]
      setTitle:[NSString stringWithFormat:_(@"Update everything, Debian too (%lu)"),
                                          (unsigned long)(n + m)]];
  [[scope cellAtRow:0 column:0] setEnabled:n > 0];
  [scope selectCellAtRow:(n > 0 ? 0 : 1) column:0];

  if (n + m == 0) {
    [summary setStringValue:version != nil
                                ? [NSString stringWithFormat:_(@"The system is up to date (NEXTSPACE-J %@)."),
                                                             version]
                                : _(@"The system is up to date.")];
    [updateButton setEnabled:NO];
    [scope setEnabled:NO];
  } else {
    [summary setStringValue:[NSString stringWithFormat:
                                          _(@"Updates are available: NEXTSPACE-J %lu, Debian %lu."),
                                          (unsigned long)n, (unsigned long)m]];
  }
  [[NSDistributedNotificationCenter defaultCenter] postNotificationName:CHANGED object:nil];
}

//---------------------------------------------------------------- install

// VirtManager.app found no virt-manager: offer to install it
- (void)offerInstall
{
  [panel setTitle:_(@"Install Virtual Machine Manager")];
  [summary setStringValue:_(@"Virtual Machine Manager (virt-manager) is not installed. Install it?")];
  [details setString:_(@"These packages and what they need are installed from Debian:\n\n"
                       @"  virt-manager           Virtual Machine Manager\n"
                       @"  libvirt-daemon-system  libvirt (manages the virtual machines)\n"
                       @"  qemu-system-*          QEMU for this computer (KVM)\n"
                       @"  qemu-utils             disk image tools\n\n"
                       @"You join the libvirt group, so you can manage the virtual machines "
                       @"without a password. This takes effect when you log in again.")];
  [scope setHidden:YES];
  [updateButton setTitle:_(@"Install")];
  [updateButton setFrame:NSMakeRect(344, 12, 120, 26)];
  [closeButton setFrame:NSMakeRect(240, 12, 96, 26)];
  [updateButton setAction:@selector(install:)];
  [updateButton setEnabled:YES];
}

- (void)install:(id)sender
{
  [summary setStringValue:_(@"Installing...")];
  [self runHelper:@"refresh" then:@selector(installRefreshed)];
}

- (void)installRefreshed
{
  if (taskError) {
    [self installFailed];
    return;
  }
  [self runHelper:@"install-virt-manager" then:@selector(installed)];
}

- (void)installFailed
{
  [summary setStringValue:_(@"Virtual Machine Manager was not installed.")];
  [details setString:taskError];
  [updateButton setEnabled:YES];
}

- (void)installed
{
  if (taskError) {
    [self installFailed];
    return;
  }
  [summary setStringValue:_(@"Virtual Machine Manager is installed.")];
  [details setString:@""];
  [updateButton setEnabled:NO];
  NSRunAlertPanel(_(@"Install Virtual Machine Manager"),
                  _(@"Virtual Machine Manager is installed. Log out and log in again, "
                    @"then open VirtManager in Applications."),
                  _(@"OK"), nil, nil);
}

//---------------------------------------------------------------- update

- (void)update:(id)sender
{
  BOOL nextspaceOnly = [scope selectedRow] == 0;
  nextspaceUpdated = [nextspaceUpdates count] > 0;
  [summary setStringValue:_(@"Updating...")];
  [self runHelper:nextspaceOnly ? @"upgrade-nextspace" : @"upgrade-all" then:@selector(updated)];
}

- (void)updated
{
  if (taskError) {
    [self showUpdates];
    [summary setStringValue:_(@"The update did not finish.")];
    [details setString:taskError];
    return;
  }
  [self showUpdates];
  if (nextspaceUpdated) {
    NSRunAlertPanel(_(@"System Update"),
                    _(@"NEXTSPACE-J was updated. Save your documents and restart the computer "
                      @"to use the new version (Log Out, then Restart in the login window)."),
                    _(@"OK"), nil, nil);
  }
}

@end
