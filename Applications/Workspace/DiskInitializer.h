/* -*- mode: objc -*- */
//
// Project: Workspace
//
// Disk > Initialize... panel. Erases a removable disk (USB memory, SD card,
// external drive) and makes one FAT, exFAT or ext4 volume on it.
// The work is done by Resources/initialize-disk.sh through UDisks2, which
// also refuses system disks.
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 2 of the License, or
// (at your option) any later version.
//

#import <AppKit/AppKit.h>

@interface DiskInitializer : NSObject
{
  NSPanel *panel;
  NSPopUpButton *diskPopUp;
  NSPopUpButton *formatPopUp;
  NSTextField *nameField;
  NSTextField *infoField;
  NSTextField *statusField;
  NSButton *initializeButton;
  NSButton *cancelButton;

  NSArray *disks;  // array of dictionaries: Device, Size, Description, Volumes
  NSTask *task;
  NSPipe *outPipe;
  NSPipe *errPipe;
  NSString *runningDevice;
}

+ (DiskInitializer *)sharedInitializer;

- (void)showPanel;
- (BOOL)isRunning;

@end
