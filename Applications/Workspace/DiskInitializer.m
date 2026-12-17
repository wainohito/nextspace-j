/* -*- mode: objc -*- */
//
// Project: Workspace
//
// Disk > Initialize... panel. See DiskInitializer.h.
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version.
//

#import <DesktopKit/DesktopKit.h>
#import <DesktopKit/NXTHelpPanel.h>

#import "DiskInitializer.h"

static DiskInitializer *sharedInitializer = nil;

static NSString *HelperPath(void)
{
  return [[NSBundle mainBundle] pathForResource:@"initialize-disk" ofType:@"sh"];
}

// Sizes as disk makers write them (1 GB = 1000^3 bytes)
static NSString *SizeString(unsigned long long size)
{
  if (size >= 1000ULL * 1000 * 1000 * 1000) {
    return [NSString stringWithFormat:@"%.1f TB", size / 1e12];
  } else if (size >= 1000ULL * 1000 * 1000) {
    return [NSString stringWithFormat:@"%.1f GB", size / 1e9];
  }
  return [NSString stringWithFormat:@"%.0f MB", size / 1e6];
}

@interface DiskInitializer (Private)
- (void)_updateDiskList;
- (void)_updateControls;
- (NSDictionary *)_selectedDisk;
- (void)diskChanged:(id)sender;
@end

@implementation DiskInitializer

+ (DiskInitializer *)sharedInitializer
{
  if (sharedInitializer == nil) {
    sharedInitializer = [DiskInitializer new];
  }
  return sharedInitializer;
}

- (void)dealloc
{
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [panel release];
  [disks release];
  [task release];
  [outPipe release];
  [errPipe release];
  [runningDevice release];
  [super dealloc];
}

//-----------------------------------------------------------------------------
#pragma mark - Panel
//-----------------------------------------------------------------------------

- (NSTextField *)_labelWithFrame:(NSRect)frame title:(NSString *)title
{
  NSTextField *label = [[NSTextField alloc] initWithFrame:frame];

  [label setStringValue:title];
  [label setEditable:NO];
  [label setSelectable:NO];
  [label setBezeled:NO];
  [label setBordered:NO];
  [label setDrawsBackground:NO];
  [[panel contentView] addSubview:label];
  [label release];

  return label;
}

- (void)_makePanel
{
  NSView *content;
  NSTextField *label;

  panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 420, 250)
                                     styleMask:(NSTitledWindowMask | NSClosableWindowMask)
                                       backing:NSBackingStoreBuffered
                                         defer:YES];
  [panel setTitle:_(@"Initialize Disk")];
  [panel setReleasedWhenClosed:NO];
  [panel setHidesOnDeactivate:NO];
  [panel setDelegate:self];
  content = [panel contentView];

  infoField = [self _labelWithFrame:NSMakeRect(16, 180, 388, 56)
                              title:_(@"Only removable disks such as USB memory and SD cards are listed. Initializing a disk erases all files on it.")];
  [[infoField cell] setWraps:YES];

  label = [self _labelWithFrame:NSMakeRect(16, 148, 90, 20) title:_(@"Disk:")];
  [label setAlignment:NSRightTextAlignment];
  diskPopUp = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(112, 144, 292, 26) pullsDown:NO];
  [diskPopUp setTarget:self];
  [diskPopUp setAction:@selector(diskChanged:)];
  [content addSubview:diskPopUp];
  [diskPopUp release];

  label = [self _labelWithFrame:NSMakeRect(16, 114, 90, 20) title:_(@"Format:")];
  [label setAlignment:NSRightTextAlignment];
  formatPopUp = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(112, 110, 292, 26) pullsDown:NO];
  [formatPopUp addItemWithTitle:_(@"MS-DOS (FAT)")];
  [[formatPopUp lastItem] setRepresentedObject:@"vfat"];
  [formatPopUp addItemWithTitle:_(@"exFAT")];
  [[formatPopUp lastItem] setRepresentedObject:@"exfat"];
  [formatPopUp addItemWithTitle:_(@"Linux (ext4)")];
  [[formatPopUp lastItem] setRepresentedObject:@"ext4"];
  [content addSubview:formatPopUp];
  [formatPopUp release];

  label = [self _labelWithFrame:NSMakeRect(16, 80, 90, 20) title:_(@"Name:")];
  [label setAlignment:NSRightTextAlignment];
  nameField = [[NSTextField alloc] initWithFrame:NSMakeRect(112, 78, 292, 24)];
  [nameField setStringValue:@"USBDISK"];
  [content addSubview:nameField];
  [nameField release];

  statusField = [self _labelWithFrame:NSMakeRect(16, 48, 388, 20) title:@""];

  cancelButton = [[NSButton alloc] initWithFrame:NSMakeRect(212, 10, 92, 28)];
  [cancelButton setTitle:_(@"Cancel")];
  [cancelButton setTarget:self];
  [cancelButton setAction:@selector(cancel:)];
  [cancelButton setKeyEquivalent:@"\e"];
  [content addSubview:cancelButton];
  [cancelButton release];

  // No Return key equivalent on purpose: erasing must be a deliberate click.
  initializeButton = [[NSButton alloc] initWithFrame:NSMakeRect(312, 10, 92, 28)];
  [initializeButton setTitle:_(@"Initialize")];
  [initializeButton setTarget:self];
  [initializeButton setAction:@selector(initialize:)];
  [content addSubview:initializeButton];
  [initializeButton release];

  [panel setInitialFirstResponder:nameField];
  // F1 (context help): the article on initializing, or the Disk menu article
  // (the former exists in the Japanese help only)
  NSString *helpDir = [[NSBundle mainBundle] pathForResource:@"Help" ofType:@""];
  NSString *article = @"Tasks/WorkingWithDisks/InitializingADisk.rtfd";

  if (helpDir && [[NSFileManager defaultManager]
                     fileExistsAtPath:[helpDir stringByAppendingPathComponent:article]]) {
    [NXTHelpPanel attachHelpFile:article markerName:nil to:panel];
  } else {
    [NXTHelpPanel attachHelpFile:@"Objects/Menus/Main/DiskMenu.rtfd" markerName:nil to:panel];
  }
  [panel center];
}

- (void)showPanel
{
  if (panel == nil) {
    [self _makePanel];
  }
  if (![self isRunning]) {
    [self _updateDiskList];
  }
  [panel makeKeyAndOrderFront:self];
}

- (BOOL)isRunning
{
  return (task != nil);
}

- (void)_updateControls
{
  BOOL running = [self isRunning];
  BOOL hasDisk = ([disks count] > 0);

  [diskPopUp setEnabled:(!running && hasDisk)];
  [formatPopUp setEnabled:!running];
  [nameField setEnabled:!running];
  [initializeButton setEnabled:(!running && hasDisk)];
  [cancelButton setEnabled:!running];
}

// Ask the helper which disks may be initialized
- (void)_updateDiskList
{
  NSString *helper = HelperPath();
  NSTask *listTask;
  NSPipe *pipe;
  NSData *data;
  NSString *output;
  NSMutableArray *list = [NSMutableArray array];
  NSString *selected = [[diskPopUp selectedItem] representedObject];

  if (helper != nil) {
    listTask = [[NSTask new] autorelease];
    pipe = [NSPipe pipe];
    [listTask setLaunchPath:@"/bin/sh"];
    [listTask setArguments:@[ helper, @"list" ]];
    [listTask setStandardOutput:pipe];
    [listTask setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
    NS_DURING
      [listTask launch];
      data = [[pipe fileHandleForReading] readDataToEndOfFile];
      [listTask waitUntilExit];
      output = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
      for (NSString *line in [output componentsSeparatedByString:@"\n"]) {
        NSArray *fields = [line componentsSeparatedByString:@"\t"];
        if ([fields count] >= 3 && [fields[0] hasPrefix:@"/dev/"]) {
          [list addObject:@{
            @"Device" : fields[0],
            @"Size" : fields[1],
            @"Description" : fields[2],
            @"Volumes" : ([fields count] > 3) ? fields[3] : @""
          }];
        }
      }
    NS_HANDLER
      NSLog(@"Initialize Disk: %@", [localException reason]);
    NS_ENDHANDLER
  }

  ASSIGN(disks, list);
  [diskPopUp removeAllItems];
  if ([disks count] == 0) {
    [diskPopUp addItemWithTitle:_(@"No removable disk")];
  }
  for (NSDictionary *disk in disks) {
    NSString *title = [NSString stringWithFormat:@"%@ - %@ (%@)", disk[@"Description"],
                                                 SizeString([disk[@"Size"] longLongValue]),
                                                 [disk[@"Device"] lastPathComponent]];
    [diskPopUp addItemWithTitle:title];
    [[diskPopUp lastItem] setRepresentedObject:disk[@"Device"]];
    if ([disk[@"Device"] isEqualToString:selected]) {
      [diskPopUp selectItem:[diskPopUp lastItem]];
    }
  }
  [self diskChanged:diskPopUp];
  [self _updateControls];
}

- (NSDictionary *)_selectedDisk
{
  NSString *device = [[diskPopUp selectedItem] representedObject];

  for (NSDictionary *disk in disks) {
    if ([disk[@"Device"] isEqualToString:device]) {
      return disk;
    }
  }
  return nil;
}

- (void)diskChanged:(id)sender
{
  NSDictionary *disk = [self _selectedDisk];

  if (disk == nil) {
    [statusField setStringValue:_(@"Connect a USB memory or an SD card.")];
  } else if ([disk[@"Volumes"] length] > 0) {
    [statusField setStringValue:[NSString stringWithFormat:_(@"Volumes on this disk: %@"),
                                                           disk[@"Volumes"]]];
  } else {
    [statusField setStringValue:@""];
  }
}

- (void)windowDidBecomeKey:(NSNotification *)aNotification
{
  if (![self isRunning]) {
    [self _updateDiskList];
  }
}

- (void)cancel:(id)sender
{
  [panel orderOut:self];
}

//-----------------------------------------------------------------------------
#pragma mark - Initialize
//-----------------------------------------------------------------------------

// Returns error message or nil if name can be used for the format
- (NSString *)_checkName:(NSString *)name format:(NSString *)format
{
  NSUInteger length = [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding];

  if ([name rangeOfString:@"'"].location != NSNotFound ||
      [name rangeOfString:@"\\"].location != NSNotFound ||
      [name rangeOfString:@"/"].location != NSNotFound) {
    return _(@"The name must not contain ', \\ or /.");
  }
  if ([format isEqualToString:@"vfat"]) {
    if (![name canBeConvertedToEncoding:NSASCIIStringEncoding]) {
      return _(@"MS-DOS (FAT) names can use only English letters, digits and symbols.");
    }
    if (length > 11) {
      return _(@"MS-DOS (FAT) names can be up to 11 characters long.");
    }
  } else if ([format isEqualToString:@"exfat"]) {
    if ([name length] > 15) {
      return _(@"exFAT names can be up to 15 characters long.");
    }
  } else if (length > 16) {
    return _(@"Linux (ext4) names can be up to 16 bytes long (5 Japanese characters).");
  }
  return nil;
}

- (void)initialize:(id)sender
{
  NSDictionary *disk = [self _selectedDisk];
  NSString *format = [[formatPopUp selectedItem] representedObject];
  NSString *name = [[nameField stringValue]
      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  NSString *helper = HelperPath();
  NSString *error;
  NSString *diskName;
  NSString *message;

  if (disk == nil || [self isRunning]) {
    return;
  }
  // -_updateDiskList below replaces `disks` array
  disk = [[disk retain] autorelease];
  if (helper == nil) {
    NXTRunAlertPanel(_(@"Initialize"), _(@"Workspace is not installed correctly: %@ is missing."),
                     nil, nil, nil, @"initialize-disk.sh");
    return;
  }
  if ((error = [self _checkName:name format:format]) != nil) {
    NXTRunAlertPanel(_(@"Initialize"), @"%@", nil, nil, nil, error);
    return;
  }

  diskName = [NSString stringWithFormat:@"%@ - %@ (%@)", disk[@"Description"],
                                        SizeString([disk[@"Size"] longLongValue]),
                                        disk[@"Device"]];
  if ([disk[@"Volumes"] length] > 0) {
    message = [NSString stringWithFormat:_(@"All files on volumes %@ will be erased."),
                                         disk[@"Volumes"]];
  } else {
    message = _(@"All files on this disk will be erased.");
  }

  // Cancel is the default button: Return doesn't erase the disk.
  if (NXTRunAlertPanel(_(@"Initialize"),
                       _(@"Initialize %@ as %@?\n%@\nThis cannot be undone."),
                       _(@"Cancel"), _(@"Initialize"), nil, diskName,
                       [[formatPopUp selectedItem] title], message) != NSAlertAlternateReturn) {
    return;
  }

  // The disk list may have changed while the alert was shown
  [self _updateDiskList];
  if (![[self _selectedDisk][@"Device"] isEqualToString:disk[@"Device"]]) {
    NXTRunAlertPanel(_(@"Initialize"), _(@"The disk %@ was removed."), nil, nil, nil, diskName);
    return;
  }

  task = [NSTask new];
  outPipe = [[NSPipe alloc] init];
  errPipe = [[NSPipe alloc] init];
  ASSIGN(runningDevice, diskName);
  [task setLaunchPath:@"/bin/sh"];
  [task setArguments:@[ helper, @"format", disk[@"Device"], format, name ]];
  [task setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
  [task setStandardOutput:outPipe];
  [task setStandardError:errPipe];
  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(_taskDidTerminate:)
                                               name:NSTaskDidTerminateNotification
                                             object:task];
  NS_DURING
    [task launch];
  NS_HANDLER
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                                    name:NSTaskDidTerminateNotification
                                                  object:task];
    DESTROY(task);
    DESTROY(outPipe);
    DESTROY(errPipe);
    NXTRunAlertPanel(_(@"Initialize"), @"%@", nil, nil, nil, [localException reason]);
    return;
  NS_ENDHANDLER

  [statusField setStringValue:_(@"Initializing... Don't remove the disk.")];
  [self _updateControls];
}

- (void)_taskDidTerminate:(NSNotification *)aNotification
{
  NSString *output, *errors, *mountPoint = nil;
  NSArray *fields;
  int status = [task terminationStatus];

  [[NSNotificationCenter defaultCenter] removeObserver:self
                                                  name:NSTaskDidTerminateNotification
                                                object:task];
  output = [[[NSString alloc] initWithData:[[outPipe fileHandleForReading] readDataToEndOfFile]
                                  encoding:NSUTF8StringEncoding] autorelease];
  errors = [[[NSString alloc] initWithData:[[errPipe fileHandleForReading] readDataToEndOfFile]
                                  encoding:NSUTF8StringEncoding] autorelease];
  DESTROY(task);
  DESTROY(outPipe);
  DESTROY(errPipe);

  fields = [[output stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]]
      componentsSeparatedByString:@"\t"];
  if ([fields count] > 1 && [fields[1] length] > 0) {
    mountPoint = fields[1];
  }

  [self _updateDiskList];
  if (status == 0) {
    [statusField setStringValue:_(@"Initialization completed.")];
    if (mountPoint) {
      NXTRunAlertPanel(_(@"Initialize"), _(@"%@ was initialized and mounted at %@."), nil, nil,
                       nil, runningDevice, mountPoint);
    } else {
      NXTRunAlertPanel(_(@"Initialize"), _(@"%@ was initialized."), nil, nil, nil,
                       runningDevice);
    }
  } else {
    [statusField setStringValue:_(@"Initialization failed.")];
    NXTRunAlertPanel(_(@"Initialize"), _(@"Failed to initialize %@.\n%@"), nil, nil, nil,
                     runningDevice,
                     [errors stringByTrimmingCharactersInSet:[NSCharacterSet
                                                                 whitespaceAndNewlineCharacterSet]]);
  }
  DESTROY(runningDevice);
}

@end
