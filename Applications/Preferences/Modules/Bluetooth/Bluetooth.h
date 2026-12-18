/* -*- mode: objc -*- */
//
// Project: Preferences
//
// NEXTSPACE-J: Bluetooth - the adapter and the devices (BlueZ).
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//

#import <AppKit/AppKit.h>
#import <Preferences.h>

@class BluetoothGauge;

@interface BluetoothPrefs : NSObject <PrefsModule>
{
  NSView *view;
  NSView *frameView;  // the module's area in the window: view in its centre
  NSImage *image;

  NSButton *powerSwitch;
  BluetoothGauge *gauge;

  NSBox *devicesBox;
  NSTableView *table;
  NSButton *scanButton, *actionButton, *forgetButton;
  NSButton *visibleSwitch;

  NSTextField *infoField;     // this computer: name and address
  NSTextField *messageField;  // or a message in its place

  NSDictionary *adapter;      // nil without an adapter
  NSArray *devices;           // dictionaries (nextspace-bluetooth status)
  NSString *selectedAddress;  // kept across refreshes (the list is reordered)
  NSString *serviceError;     // bluetoothd missing...
  BOOL available;

  NSTask *scanTask;
  NSTimer *timer;
  int idleTicks;
  BOOL busy;                  // an action runs
  BOOL reading;               // a status read runs
  BOOL reloading;             // the table is reloaded: selection changes are ours
}
@end
