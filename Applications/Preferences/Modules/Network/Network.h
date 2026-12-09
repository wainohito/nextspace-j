/* -*- mode: objc -*- */
//
// Project: Preferences
//
// NEXTSPACE-J: Network - wired and wireless connections (NetworkManager).
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//

#import <AppKit/AppKit.h>
#import <Preferences.h>

@class NetworkGauge;

@interface NetworkPrefs : NSObject <PrefsModule>
{
  NSView *view;
  NSView *frameView;  // the module's area in the window: view in its centre
  NSImage *image;

  // device and its state
  NSPopUpButton *devicePopUp;
  NetworkGauge *gauge;
  NSTextField *addressField;
  NSButton *connectButton;

  // wired
  NSBox *wiredBox;
  NSPopUpButton *methodPopUp;
  NSTextField *ipField, *prefixField, *gatewayField, *dnsField;
  NSButton *applyButton;

  // wireless
  NSBox *wifiBox;
  NSButton *radioSwitch;
  NSTableView *wifiTable;
  NSButton *scanButton, *joinButton, *forgetButton;

  NSTextField *messageField;

  NSArray *devices;           // dictionaries: device, type, state, connection
  NSArray *networks;          // dictionaries: inuse, ssid, signal, security
  NSString *currentDevice;    // the device shown (its name: the list is reordered)
  NSString *wiredUUID;        // the connection the wired fields show
  NSTimer *timer;
  BOOL busy;
}
@end
