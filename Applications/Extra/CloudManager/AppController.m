/* 
   Project: CloudManager

   Author: Ondrej Florian,,,

   Created: 2022-09-15 23:45:03 +0200 by oflorian
   
   Application Controller
*/

#import "AppController.h"

@implementation AppController

+ (void) initialize {
  NSMutableDictionary* defaults = [NSMutableDictionary dictionary];

  [defaults setObject:@"~/Cloud" forKey:@"default_base"];
  
  [[NSUserDefaults standardUserDefaults] registerDefaults:defaults];
  [[NSUserDefaults standardUserDefaults] synchronize];
}

- (id) init {
  if ((self = [super init])) {
     serviceManager = [[ServiceManager alloc] init];

     [[NSNotificationCenter defaultCenter] addObserver:self 
                                              selector:@selector(serviceStatusHasChanged:) 
                                                  name:@"serviceStatusHasChanged" object:nil];

     [[NSNotificationCenter defaultCenter] addObserver:self 
                                              selector:@selector(serviceRegistrationHasChanged:) 
                                                  name:@"serviceRegistrationHasChanged" object:nil];
  }
  return self;
}

- (void) dealloc {
   [serviceManager release];
   [super dealloc];
}

- (void) awakeFromNib {
   NSButtonCell* cell = AUTORELEASE([NSButtonCell new]);
   [cell setButtonType:NSMomentaryPushInButton];
   [cell setImagePosition:NSImageOverlaps];

   NSRect r = [serviceListView frame];
   [serviceListView setCellSize:NSMakeSize(r.size.width-23,48)];
   [serviceListView setPrototype:cell];
   [serviceListView setMode:NSRadioModeMatrix];
   [[serviceDescription cell] setWraps:YES];

   /* The "Autostart" switch has no connection in the gorm: it is the only
      button of the panel without an action. */
   autostartButton = [self findButtonWithoutActionIn:[window contentView]];
   [autostartButton setTarget:self];
   [autostartButton setAction:@selector(toggleAutostart:)];
   [autostartButton setEnabled:NO];
}

- (NSButton*) findButtonWithoutActionIn:(NSView*) view {
  for (NSView* v in [view subviews]) {
    if ([v isKindOfClass:[NSButton class]] && [(NSButton*)v action] == NULL) {
      return (NSButton*)v;
    }
    NSButton* b = [self findButtonWithoutActionIn:v];
    if (b) return b;
  }
  return nil;
}

- (NSArray*) autostartServices {
  NSArray* a = [[NSUserDefaults standardUserDefaults] arrayForKey:@"autostart_services"];
  return a ? a : [NSArray array];
}

- (void) startAutostartServices {
  NSArray* names = [self autostartServices];
  for (ServiceTask* task in [serviceManager listServices]) {
    if ([names containsObject:[task name]] && [task status] != 1) {
      [task startTask];
    }
  }
}

- (ServiceTask*) selectedTask {
  NSInteger p = [serviceListView selectedRow];
  NSArray* list = [serviceManager listServices];
  if (p < 0 || p >= (NSInteger)[list count]) return nil;
  return [list objectAtIndex:p];
}

- (IBAction) toggleAutostart:(id) sender {
  ServiceTask* task = [self selectedTask];
  if (!task) return;

  NSMutableArray* names = [NSMutableArray arrayWithArray:[self autostartServices]];
  [names removeObject:[task name]];
  if ([sender state] == NSOnState) [names addObject:[task name]];

  NSUserDefaults* cfg = [NSUserDefaults standardUserDefaults];
  [cfg setObject:names forKey:@"autostart_services"];
  [cfg synchronize];
}

- (void) applicationDidFinishLaunching: (NSNotification *)aNotif {
  [serviceManager configureAllServices];

   [self refreshServiceListView];
   [self startAutostartServices];

   launched = YES;
   /* show the control panel, unless started by the Workspace at login */
   if (![[NSUserDefaults standardUserDefaults] boolForKey:@"autolaunch"]) {
     [self showPrefPanel:nil];
   }
}

- (void) applicationDidBecomeActive:(NSNotification*) not {
  if (launched) [self showPrefPanel:nil];
}

- (BOOL) applicationShouldTerminate: (id)sender {
  return YES;
}

- (void) applicationWillTerminate: (NSNotification *)aNotif {
  NSLog(@"terminating all services");
  for (ServiceTask* task in [serviceManager listServices]) {
    [task stopTask];
  }

  NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:0.1];
  [[NSRunLoop currentRunLoop] runUntilDate: limit];
}

- (BOOL) application: (NSApplication *)application
	    openFile: (NSString *)fileName {
  return NO;
}

- (void) refreshServiceListView {
   while ([serviceListView numberOfRows]) {
     [serviceListView removeRow:0];
   }

   NSInteger row = 0;
   for (ServiceTask* task in [serviceManager listServices]) {
      [serviceListView addRow];

      NSCell* cell = [serviceListView cellAtRow:row column:0];
      [cell setRefusesFirstResponder:YES];
      [cell setTitle:[task name]];
      row++;
   }
   
   [serviceListView setAllowsEmptySelection:YES];
   [serviceListView setTarget:self];
   [serviceListView setAction: @selector(showServiceInfo:)];
   [serviceListView sizeToCells];
}

- (IBAction) showServiceInfo:(id) sender {
  ServiceTask* task = [self selectedTask];
  if (!task) {
    [autostartButton setState:NSOffState];
    [autostartButton setEnabled:NO];
    return;
  }
  
  NSString* stat = _(@"Unknown");
  if ([task status] == -1) stat = _(@"Not started");
  if ([task status] ==  1) stat = _(@"Running");
  if ([task status] ==  0) stat = _(@"Terminated");
  
  [serviceName setStringValue:[task name]];
  [serviceStatus setStringValue:stat];
  [serviceDescription setStringValue:[task message]];
  [serviceRemoteName setStringValue:[task remoteName]];
  [serviceMountPoint setStringValue:[task mountPoint]];
  [autostartButton setEnabled:YES];
  [autostartButton setState:[[self autostartServices] containsObject:[task name]]
                              ? NSOnState : NSOffState];
}

- (IBAction) configRCloneService:(id)sender {
  if (!rcloneSetup) rcloneSetup = [[RCloneSetup alloc] init];

  [rcloneSetup showPanelAndRunSetup:sender];
}

- (IBAction) openMountPoint:(id)sender {
  ServiceTask* task = [self selectedTask];
  NSString* mp = [task mountPoint];
  if (mp) {
    NSWorkspace* ws = [NSWorkspace sharedWorkspace];
    [ws selectFile:@"." inFileViewerRootedAtPath:mp];
  }
}

- (IBAction) controlService:(id)sender {
  ServiceTask* task = [self selectedTask];
  if (!task) return;

  if ([sender tag] == 1) {
    [task startTask];
  }
  else {
    [task stopTask];
  }
}

- (void) showPrefPanel: (id)sender {
  if (!launched) return;
  [window makeKeyAndOrderFront:self];
}

- (void) serviceRegistrationHasChanged:(NSNotification*) not {
  [serviceManager configureAllServices];

  [self refreshServiceListView];
  [self showServiceInfo:self];
  [self startAutostartServices];
}

- (void) serviceStatusHasChanged:(NSNotification*) not {
  [self showServiceInfo:self];
}

@end
