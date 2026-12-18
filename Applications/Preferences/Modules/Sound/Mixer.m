/* -*- mode: objc -*- */
//
// Project: Preferences
//
// Copyright (C) 2014-2019 Sergii Stoian
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//
// This application is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Library General Public License for more details.
//
// You should have received a copy of the GNU General Public
// License along with this library; if not, write to the Free
// Software Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111 USA.
//

#import <SoundKit/SoundKit.h>

#import "Mixer.h"

static void *OutputContext = &OutputContext;
static void *InputContext = &InputContext;
static void *StreamPlayContext = &StreamPlayContext;
static void *StreamRecordContext = &StreamRecordContext;
static void *StreamVirtualContext = &StreamVirtualContext;

enum {
  PlaybackMode,
  RecordingMode
};

static NSLock *browserLock = nil;

#define M_(s) [[NSBundle bundleForClass:[Mixer class]] localizedStringForKey:(s) value:(s) table:nil]

// NEXTSPACE-J: nextspace-sound-output lists the devices and switches to one
// (default device, port, the applications' streams).
static NSString *soundHelper(void)
{
  NSString *p = @"/usr/NextSpace/bin/nextspace-sound-output";
  return [[NSFileManager defaultManager] isExecutableFileAtPath:p] ? p : nil;
}

static NSData *runSoundHelper(NSArray *args, int *status)
{
  NSString *helper = soundHelper();
  NSTask *task;
  NSPipe *outPipe;
  NSData *data;

  if (status)
    *status = 127;
  if (helper == nil)
    return nil;
  task = [[NSTask new] autorelease];
  outPipe = [NSPipe pipe];
  [task setLaunchPath:helper];
  [task setArguments:args];
  [task setStandardOutput:outPipe];
  [task setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  [task setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [task launch];
  NS_HANDLER
    return nil;
  NS_ENDHANDLER
  data = [[outPipe fileHandleForReading] readDataToEndOfFile];
  [task waitUntilExit];
  if (status)
    *status = [task terminationStatus];
  return data;
}

@implementation Mixer (Private)
- (NSImage *)imageNamed:(NSString *)name
{
  NSString *imagePath;

  imagePath = [[NSBundle bundleForClass:[Mixer class]]
                pathForResource:name
                         ofType:@"tiff"
                    inDirectory:@"Resources"];
  
  return [[[NSImage alloc] initWithContentsOfFile:imagePath] autorelease];
}  
@end

@implementation Mixer

- (void)dealloc
{
  if (selectedApp != nil) {
    [self stopObserveStream:selectedApp];
  }

  [[NSNotificationCenter defaultCenter] removeObserver:self];  
  [entries release];
  [observed release];
  [super dealloc];
}

- (id)initWithServer:(SNDServer *)server
{
  self = [super init];
  
  soundServer = server;
  
  if (window == nil) {
    [NSBundle loadNibNamed:@"Mixer" owner:self];
  }
  
  return self;
}

- (void)awakeFromNib
{
  [cardDescription setTextColor:[NSColor darkGrayColor]];
  [window setFrameAutosaveName:@"Mixer"];

  [appVolumeSlider setMaxValue:PA_VOLUME_NORM];
  [deviceVolumeSlider setMaxValue:PA_VOLUME_NORM];
  
  [[NSNotificationCenter defaultCenter]
    addObserver:self
       selector:@selector(reloadAppBrowser)
           name:SNDDeviceDidAddNotification
         object:soundServer];
  [[NSNotificationCenter defaultCenter]
    addObserver:self
       selector:@selector(reloadAppBrowser)
           name:SNDDeviceDidRemoveNotification
         object:soundServer];
  // a device connected or disconnected (USB, Bluetooth), or another device
  // in use (chosen in the tray, switched by nextspace-sound-output): SoundKit
  // tells neither for sure, so look while the window is on screen (a timer
  // in the default mode does not fire while a popup is open)
  [NSTimer scheduledTimerWithTimeInterval:2.0
                                   target:self
                                 selector:@selector(checkDevices:)
                                 userInfo:nil
                                  repeats:YES];
  observed = [NSMutableSet new];
  [self layoutDeviceBox];

  selectedApp = nil;
  browserLock = [NSLock new];
  [appBrowser loadColumnZero];
  [self updateDeviceList];
  [self browserClick:appBrowser];
}

- (id)window
{
  return window;
}

// NEXTSPACE-J: room for "Switch to this output when it is connected" under
// the device controls, and labels that fit their text ("Profile:" was cut).
- (void)layoutDeviceBox
{
  NSView *content = [deviceBox contentView];
  NSRect wf = [window frame];
  CGFloat extra = 24, labelW = 0, x;
  NSRect r;

  for (NSView *v in [content subviews]) {
    if (![v isKindOfClass:[NSTextField class]] || [(NSTextField *)v isEditable])
      continue;
    if (NSMaxX([v frame]) <= NSMinX([devicePortBtn frame]) + 2 &&
        fabs(NSMidY([v frame]) - NSMidY([devicePortBtn frame])) < 8)
      portLabel = (NSTextField *)v;
    else if (NSMaxX([v frame]) <= NSMinX([deviceProfileBtn frame]) + 2 &&
             fabs(NSMidY([v frame]) - NSMidY([deviceProfileBtn frame])) < 8)
      profileLabel = (NSTextField *)v;
  }
  [portLabel setStringValue:M_(@"Device:")];
  [profileLabel setStringValue:M_(@"Profile:")];
  for (NSTextField *l in @[ portLabel ?: [NSNull null], profileLabel ?: [NSNull null] ]) {
    if ([l isKindOfClass:[NSTextField class]])
      labelW = MAX(labelW, ceil([[l font] widthOfString:[l stringValue]]) + 6);
  }
  if (portLabel && profileLabel) {
    x = NSMinX([portLabel frame]);
    for (NSTextField *l in @[ portLabel, profileLabel ]) {
      r = [l frame];
      r.origin.x = x;
      r.size.width = labelW;
      [l setFrame:r];
    }
    for (NSView *b in @[ devicePortBtn, deviceProfileBtn ]) {
      r = [b frame];
      CGFloat right = NSMaxX(r);
      r.origin.x = x + labelW + 4;
      r.size.width = right - r.origin.x;
      [b setFrame:r];
    }
  }

  // grow the window downwards: everything moves up but the device box,
  // which grows; in the box everything moves up
  wf.origin.y -= extra;
  wf.size.height += extra;
  // (the views are moved here, not by their autoresizing)
  [[window contentView] setAutoresizesSubviews:NO];
  [content setAutoresizesSubviews:NO];
  [window setFrame:wf display:NO];
  for (NSView *v in [[window contentView] subviews]) {
    r = [v frame];
    if (v == deviceBox) {
      r.size.height += extra;
    }
    else {
      r.origin.y += extra;
    }
    [v setFrame:r];
  }
  for (NSView *v in [content subviews]) {
    r = [v frame];
    r.origin.y += extra;
    [v setFrame:r];
  }
  [[window contentView] setAutoresizesSubviews:YES];
  [content setAutoresizesSubviews:YES];
  autoSwitchBtn = [[NSButton alloc]
                    initWithFrame:NSMakeRect(NSMinX([deviceMuteBtn frame]), 2,
                                             NSWidth([content frame]) - NSMinX([deviceMuteBtn frame]) - 4,
                                             20)];
  [autoSwitchBtn setButtonType:NSSwitchButton];
  [autoSwitchBtn setTitle:M_(@"Switch to this output when it is connected")];
  [autoSwitchBtn setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
  [autoSwitchBtn setTarget:self];
  [autoSwitchBtn setAction:@selector(setAutoSwitch:)];
  [autoSwitchBtn setRefusesFirstResponder:YES];
  [content addSubview:autoSwitchBtn];
  [autoSwitchBtn release];
  [content setNeedsDisplay:YES];
}

- (BOOL)isPlayback
{
  return [[modeButton selectedItem] tag] == PlaybackMode;
}

- (NSDictionary *)selectedEntry
{
  NSInteger i = [devicePortBtn indexOfSelectedItem];

  if (i < 0 || i >= (NSInteger)[entries count])
    return nil;
  return [entries objectAtIndex:i];
}

- (NSArray *)helperList
{
  NSData *data = runSoundHelper(@[ @"list", [self isPlayback] ? @"out" : @"in" ], NULL);
  id list = nil;

  if ([data length] > 0)
    list = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
  return [list isKindOfClass:[NSArray class]] ? list : nil;
}

- (void)checkDevices:(NSTimer *)t
{
  NSArray *list;

  if (![window isVisible] || soundHelper() == nil)
    return;
  list = [self helperList];
  if (list != nil && ![list isEqual:entries])
    [self updateDeviceList];
}

- (void)devicesChanged:(NSNotification *)n
{
  // after PulseAudio has the device (and its properties) ready
  [NSObject cancelPreviousPerformRequestsWithTarget:self
                                           selector:@selector(updateDeviceList)
                                             object:nil];
  [self performSelector:@selector(updateDeviceList) withObject:nil afterDelay:0.7];
}

// Fills "Output/Input" group popups: one item per device, or per port of a
// device with several (NEXTSPACE-J: from nextspace-sound-output; SoundKit's
// devices are still used for the volume, balance, mute and profile)
- (void)updateDeviceList
{
  NSArray *deviceList;
  NSArray *list;
  NSInteger sel = -1, i = 0;
  NSMutableArray *ents = [NSMutableArray array];

  [devicePortBtn removeAllItems];
  deviceList = [self isPlayback] ? [soundServer outputList] : [soundServer inputList];

  list = [self helperList];

  if (list == nil) {
    // no helper: SoundKit's devices, without choosing one
    for (SNDDevice *device in deviceList)
      [ents addObject:@{ @"title" : device.name ?: @"?", @"name" : @"" }];
  }
  for (NSDictionary *e in list) {
    [ents addObject:e];
  }

  for (NSDictionary *e in ents) {
    NSString *title = e[@"title"];
    SNDDevice *device = nil;

    // titles must differ (a popup keeps one item per title)
    while ([devicePortBtn itemWithTitle:title] != nil)
      title = [title stringByAppendingString:@" "];
    for (SNDDevice *d in deviceList) {
      NSString *n = [([self isPlayback] ? (id)((SNDOut *)d).sink : (id)((SNDIn *)d).source) valueForKey:@"name"];
      if ([n isEqualToString:e[@"name"]] || (list == nil && [d.name isEqualToString:e[@"title"]]))
        device = d;
    }
    [devicePortBtn addItemWithTitle:title];
    [[devicePortBtn lastItem] setRepresentedObject:device];
    if (sel < 0 && [e[@"default"] boolValue] && [e[@"active"] boolValue])
      sel = i;
    i++;
  }
  ASSIGN(entries, ents);
  if (sel >= 0)
    [devicePortBtn selectItemAtIndex:sel];
  else if ([devicePortBtn numberOfItems] > 0)
    [devicePortBtn selectItemAtIndex:0];

  // KVO, once per device
  for (SNDDevice *device in deviceList) {
    id obj = [self isPlayback] ? (id)((SNDOut *)device).sink : (id)((SNDIn *)device).source;
    NSValue *key = [NSValue valueWithNonretainedObject:obj];
    if (obj == nil || [observed containsObject:key])
      continue;
    [observed addObject:key];
    if ([self isPlayback])
      [self observeOutput:(SNDOut *)device];
    else
      [self observeInput:(SNDIn *)device];
  }

  [self updateDeviceControls];
  [self updateProfileList];
}

- (BOOL)hasProfiles
{
  SNDDevice *device = [[devicePortBtn selectedItem] representedObject];

  return [[device availableProfiles] count] > 0;
}

- (void)updateProfileList
{
  SNDDevice *device = [[devicePortBtn selectedItem] representedObject];
  
  [deviceProfileBtn removeAllItems];
  if ([self hasProfiles]) {
    for (NSDictionary *profile in [device availableProfiles]) {
      [deviceProfileBtn addItemWithTitle:profile[@"Description"]];
    }
    [deviceProfileBtn selectItemWithTitle:[device activeProfile]];
    [deviceProfileBtn setEnabled:YES];
  }
  else {
    // NEXTSPACE-J: a device without a card (made by a module: an equalizer,
    // the MacBook8,1 outputs) has no profiles to choose
    [deviceProfileBtn addItemWithTitle:M_(@"Default Value")];
    [deviceProfileBtn setEnabled:NO];
  }
}

- (void)updateAutoSwitch
{
  NSDictionary *e = [self selectedEntry];

  [autoSwitchBtn setHidden:![self isPlayback]];
  [autoSwitchBtn setEnabled:[e[@"hotplug"] boolValue]];
  [autoSwitchBtn setState:[e[@"auto"] boolValue] ? NSOnState : NSOffState];
}

- (void)setAutoSwitch:(id)sender
{
  NSDictionary *e = [self selectedEntry];
  NSMutableArray *ents = [[entries mutableCopy] autorelease];
  BOOL on = ([sender state] == NSOnState);
  int st;

  if (e == nil || e[@"key"] == nil)
    return;
  runSoundHelper(@[ @"auto", e[@"key"], on ? @"on" : @"off" ], &st);
  // the same device may be in several items (ports)
  for (NSUInteger i = 0; i < [ents count]; i++) {
    NSDictionary *x = ents[i];
    if ([x[@"key"] isEqual:e[@"key"]]) {
      NSMutableDictionary *m = [[x mutableCopy] autorelease];
      m[@"auto"] = @(on);
      ents[i] = m;
    }
  }
  ASSIGN(entries, ents);
}

- (void)updateDeviceControls
{
  SNDDevice *device = [[devicePortBtn selectedItem] representedObject];

  [self updateAutoSwitch];

  if (device == nil) {
    [deviceMuteBtn setEnabled:NO];
    [devicePortBtn setEnabled:NO];
    [deviceProfileBtn setEnabled:NO];
    [deviceVolumeSlider setEnabled:NO];
    [deviceBalance setEnabled:NO];
    
    [cardDescription setStringValue:@""];
    [deviceMuteBtn setState:NSOffState];
    [deviceVolumeSlider setMaxValue:0];
    [deviceVolumeSlider setIntegerValue:0];
    [deviceBalance setFloatValue:0.0];
  }
  else {
    [deviceMuteBtn setEnabled:YES];
    [devicePortBtn setEnabled:YES];
    [deviceProfileBtn setEnabled:[self hasProfiles]];
    [deviceVolumeSlider setEnabled:YES];
    [deviceBalance setEnabled:YES];
    
    [cardDescription setStringValue:[device cardDescription] ?: @""];
    [deviceMuteBtn setState:[device isMute]];
    [deviceVolumeSlider setMaxValue:[device volumeSteps]-1];
    [deviceVolumeSlider setIntegerValue:[device volume]];
    [deviceBalance setFloatValue:[device balance]];
  }  
}

// --- Key-Value Observing
- (void)observeOutput:(SNDOut *)output
{
  [output.sink addObserver:self
                forKeyPath:@"mute"
                   options:NSKeyValueObservingOptionNew
                   context:OutputContext];
  [output.sink addObserver:self
                forKeyPath:@"activePort"
                   options:NSKeyValueObservingOptionNew
                   context:OutputContext];
  [output.card addObserver:self
                forKeyPath:@"activeProfile"
                   options:NSKeyValueObservingOptionNew
                   context:OutputContext];
  [output.sink addObserver:self
                forKeyPath:@"channelVolumes"
                   options:NSKeyValueObservingOptionNew
                   context:OutputContext];
}
- (void)observeInput:(SNDIn *)input
{
  [input.source addObserver:self
                 forKeyPath:@"mute"
                    options:NSKeyValueObservingOptionNew
                    context:InputContext];
  [input.source addObserver:self
                 forKeyPath:@"activePort"
                    options:NSKeyValueObservingOptionNew
                    context:InputContext];
  [input.card addObserver:self
               forKeyPath:@"activeProfile"
                  options:NSKeyValueObservingOptionNew
                  context:InputContext];
  [input.source addObserver:self
                 forKeyPath:@"channelVolumes"
                    options:NSKeyValueObservingOptionNew
                    context:InputContext];
}
- (void)startObserveStream:(SNDStream *)stream
{
  if ([stream isKindOfClass:[SNDVirtualStream class]]) {
    SNDVirtualStream *st = (SNDVirtualStream *)stream;
    [st.stream addObserver:self
                forKeyPath:@"mute"
                   options:NSKeyValueObservingOptionNew
                   context:StreamVirtualContext];
    [st.stream addObserver:self
                forKeyPath:@"volume"
                   options:NSKeyValueObservingOptionNew
                   context:StreamVirtualContext];
  }
  else if ([stream isKindOfClass:[SNDPlayStream class]]) {
    SNDPlayStream *st = (SNDPlayStream *)stream;
    [st.sinkInput addObserver:self
                   forKeyPath:@"mute"
                      options:NSKeyValueObservingOptionNew
                      context:StreamPlayContext];
    [st.sinkInput addObserver:self
                   forKeyPath:@"channelVolumes"
                      options:NSKeyValueObservingOptionNew
                      context:StreamPlayContext];
  }
  else if ([stream isKindOfClass:[SNDRecordStream class]]) {
    SNDRecordStream *st = (SNDRecordStream *)stream;
    [st.sourceOutput addObserver:self
                      forKeyPath:@"mute"
                         options:NSKeyValueObservingOptionNew
                         context:StreamRecordContext];
    [st.sourceOutput addObserver:self
                      forKeyPath:@"channelVolumes"
                         options:NSKeyValueObservingOptionNew
                         context:StreamRecordContext];
  }
}
- (void)stopObserveStream:(SNDStream *)stream
{
  if ([stream isKindOfClass:[SNDVirtualStream class]]) {
    SNDVirtualStream *st = (SNDVirtualStream *)stream;
    [st.stream removeObserver:self forKeyPath:@"mute"];
    [st.stream removeObserver:self forKeyPath:@"volume"];
  }
  else if ([stream isKindOfClass:[SNDPlayStream class]]) {
    SNDPlayStream *st = (SNDPlayStream *)stream;
    [st.sinkInput removeObserver:self forKeyPath:@"mute"];
    [st.sinkInput removeObserver:self forKeyPath:@"channelVolumes"];
  }
  else if ([stream isKindOfClass:[SNDRecordStream class]]) {
    SNDRecordStream *st = (SNDRecordStream *)stream;
    [st.sourceOutput removeObserver:self forKeyPath:@"mute"];
    [st.sourceOutput removeObserver:self forKeyPath:@"channelVolumes"];
  }
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context
{
  SNDOut    *output;
  SNDIn     *input;
  
  if (context == OutputContext) {
    output = [[devicePortBtn selectedItem] representedObject];
    if (object == output.sink) {
      // NSLog(@"SoundOut received change to `%@` object %@ change: %@",
      //       keyPath, [object className], change);
      if ([keyPath isEqualToString:@"mute"]) {
        [deviceMuteBtn setState:[output isMute]];
      }
      else if ([keyPath isEqualToString:@"activePort"]) {
        [self devicesChanged:nil];
      }
      else if ([keyPath isEqualToString:@"channelVolumes"]) {
        [deviceVolumeSlider setIntegerValue:[output volume]];
        [deviceBalance setFloatValue:[output balance]];
      }
    }
    else if (object == output.card) {
      if ([keyPath isEqualToString:@"activeProfile"]) {
        [deviceProfileBtn selectItemWithTitle:output.activeProfile];
      }
    }
  }
  else if (context == InputContext) {
    input = [[devicePortBtn selectedItem] representedObject];
    if (object == input.source) {
      // NSLog(@"SoundIn received change to `%@` object %@ change: %@",
      //       keyPath, [object className], change);
      if ([keyPath isEqualToString:@"mute"]) {
        [deviceMuteBtn setState:[input isMute]];
      }
      else if ([keyPath isEqualToString:@"activePort"]) {
        [self devicesChanged:nil];
      }
      else if ([keyPath isEqualToString:@"channelVolumes"]) {
        [deviceVolumeSlider setIntegerValue:[input volume]];
        [deviceBalance setFloatValue:[input balance]];
      }
    }
    else if (object == input.card) {
      if ([keyPath isEqualToString:@"activeProfile"]) {
        [deviceProfileBtn selectItemWithTitle:input.activeProfile];
      }
    }
  }
  else if (context == StreamVirtualContext) {
    SNDVirtualStream *virtualStream;
    virtualStream = [[appBrowser selectedCellInColumn:0] representedObject];
    if (object == virtualStream.stream) {
      if ([keyPath isEqualToString:@"mute"]) {
        // NSLog(@"VirtualStream changed mute attribute.");
        [self browserClick:appBrowser];
      }
      else if ([keyPath isEqualToString:@"volume"]) {
        // NSLog(@"VirtualStream changed it's volume.");
        [self browserClick:appBrowser];
      }
    }
  }
  else if (context == StreamPlayContext) {
    SNDPlayStream *playStream;
    playStream = [[appBrowser selectedCellInColumn:0] representedObject];
    if (object == playStream.sinkInput) {
      if ([keyPath isEqualToString:@"mute"]) {
        // NSLog(@"PlayStream changed mute attribute.");
        [self browserClick:appBrowser];
      }
      else if ([keyPath isEqualToString:@"channelVolumes"]) {
        // NSLog(@"PlayStream changed it's volume.");
        [self browserClick:appBrowser];
      }
    }
  }
  else if (context == StreamRecordContext) {
    SNDRecordStream *recordStream;
    recordStream = [[appBrowser selectedCellInColumn:0] representedObject];
    if (object == recordStream.sourceOutput) {
      if ([keyPath isEqualToString:@"mute"]) {
        // NSLog(@"RecordStream changed mute attribute.");
        [self browserClick:appBrowser];
      }
      else if ([keyPath isEqualToString:@"channelVolumes"]) {
        // NSLog(@"RecordStream changed it's volume.");
        [self browserClick:appBrowser];
      }
    }
  }
   else {
     // Any unrecognized context must belong to super
     [super observeValueForKeyPath:keyPath
                          ofObject:object
                            change:change
                           context:context];
   }
}

- (void)setMode:(id)sender
{
  if ([[sender selectedItem] tag] == PlaybackMode) {
    [deviceBox setTitle:NSLocalizedString(@"Output", @"")];
    [appVolumeMuteImg setImage:[self imageNamed:@"volMute"]];
    [appVolumeLoudImg setImage:[self imageNamed:@"volLoud"]];
    [deviceVolumeMuteImg setImage:[self imageNamed:@"volMute"]];
    [deviceVolumeLoudImg setImage:[self imageNamed:@"volLoud"]];
 }
  else if ([[sender selectedItem] tag] == RecordingMode) {
    [deviceBox setTitle:NSLocalizedString(@"Input", @"")];
    [appVolumeMuteImg setImage:[self imageNamed:@"micMute"]];
    [appVolumeLoudImg setImage:[self imageNamed:@"micLoud"]];
    [deviceVolumeMuteImg setImage:[self imageNamed:@"micMute"]];
    [deviceVolumeLoudImg setImage:[self imageNamed:@"micLoud"]];
  }
  [self updateDeviceList];
  [appBrowser reloadColumn:0];
  [self browserClick:appBrowser];
}

// --- Streams actions
- (void)reloadAppBrowser
{
  NSInteger      selectedRow;
  BOOL           selectedExist = YES;
  NSMatrix       *matrix;
  NSInteger      rowCount;
  NSBrowserCell  *cell;
  NSArray        *streams;
  NSMutableArray *streamList;
  BOOL           isFound = NO;

  NSLog(@"Reload app browser");
  if ([browserLock tryLock] == NO) {
    NSLog(@"[Mixer] can't aquire lock to reload app browser, Bailing out...");
    return;
  }

  // Stop tracking SNDStream because it may disappear after reload
  // if (selectedApp != nil) {
  //   [self stopObserveStream:selectedApp];
  //   selectedApp = nil;
  // }
  
  selectedRow = [appBrowser selectedRowInColumn:0];
  streams = [soundServer streamList];
  streamList = [streams mutableCopy];
  matrix = [appBrowser matrixInColumn:0];
  rowCount = [matrix numberOfRows];
  
  // Remove disappeared streams
  for (int i = 0; i < rowCount; i++) {
    for (SNDStream *st in streams) {
      if ([[[matrix cellAtRow:i column:0] title] isEqualToString:st.name]) {
        NSLog(@"Remove stream `%@`", st.name);
        [streamList removeObject:st];
        isFound = YES;
        break;
      }
    }
    if (isFound == NO) {
      cell = [matrix cellAtRow:i column:0];
      if ([appBrowser selectedCellInColumn:0] == cell) {
        selectedExist = NO;
      }
      NSLog(@"Remove cell `%@`", [cell title]);
      [matrix removeRow:i];
      i--;
      rowCount--;
    }
    else {
      isFound = NO;
    }
  }
  // Add new streams
  for (SNDStream *st in streamList) {
    NSLog(@"Add %@", st.name);
    [matrix addRow];
    cell = [matrix cellAtRow:[matrix numberOfRows] - 1 column:0];
    [cell setLeaf:YES];
    [cell setRefusesFirstResponder:YES];
    [cell setTitle:st.name];
    [cell setRepresentedObject:st];
  }
  [appBrowser displayAllColumns];

  // Select new row after reload
  if (selectedExist == NO) {
    if (selectedRow > [matrix numberOfRows]) {
      selectedRow--;
    }
    [appBrowser selectRow:selectedRow inColumn:0];
    [self browserClick:appBrowser];
  }
  [streamList release];

  [browserLock unlock];
}
 
- (void)     browser:(NSBrowser *)sender
 createRowsForColumn:(NSInteger)column
            inMatrix:(NSMatrix *)matrix
{
  NSBrowserCell *cell;
  NSArray       *streamList = [soundServer streamList];

  if ([[modeButton selectedItem] tag] == PlaybackMode) {
    for (SNDStream *st in streamList) {
      if ([st isKindOfClass:[SNDPlayStream class]] ||
          ([st isKindOfClass:[SNDVirtualStream class]] &&
           st.isActive != NO && st.isPlayback != NO)) {
        [matrix addRow];
        cell = [matrix cellAtRow:[matrix numberOfRows] - 1 column:column];
        [cell setLeaf:YES];
        [cell setRefusesFirstResponder:YES];
        [cell setTitle:st.name];
        [cell setRepresentedObject:st];
        // NSLog(@"Browser add %@: %@", [st className], st.name);
      }
    }
  }
  else if ([[modeButton selectedItem] tag] == RecordingMode) {
    for (SNDStream *st in streamList) {
      if ([st isKindOfClass:[SNDRecordStream class]] ||
          ([st isKindOfClass:[SNDVirtualStream class]] &&
           st.isActive != NO && st.isPlayback == NO)) {
        [matrix addRow];
        cell = [matrix cellAtRow:[matrix numberOfRows] - 1 column:column];
        [cell setLeaf:YES];
        [cell setRefusesFirstResponder:YES];
        [cell setTitle:st.name];
        [cell setRepresentedObject:st];
        // NSLog(@"Browser add %@: %@", [st className], st.name);
      }
    }
  }
  selectedApp = nil;
}

- (void)browserClick:(id)sender
{
  SNDStream *stream = [[sender selectedCellInColumn:0] representedObject];

  // NSLog(@"Browser received click: %@, cell - %@, repObject - %@, volume - %lu",
  //       [sender className], [[sender selectedCellInColumn:0] title],
  //       [stream className], [stream volume]);

  if (selectedApp != stream) {
    if (selectedApp != nil) {
      [self stopObserveStream:selectedApp];
    }
    [self startObserveStream:stream];
    selectedApp = stream;
  }
  
  if (stream != nil) {
    [appMuteBtn setEnabled:YES];
    [appVolumeMuteImg setEnabled:YES];
    [appVolumeLoudImg setEnabled:YES];
    [appVolumeSlider setEnabled:YES];
    [appVolumeSlider setIntegerValue:[stream volume]];
    [appMuteBtn setState:[stream isMute]];
  }
  else {
    [appVolumeMuteImg setEnabled:NO];
    [appVolumeLoudImg setEnabled:NO];
    [appVolumeSlider setIntegerValue:0];
    [appVolumeSlider setEnabled:NO];
    [appMuteBtn setState:NSOffState];
    [appMuteBtn setEnabled:NO];
  }
  // (the device popup shows the device in use: the streams follow it)
  
  [self updateProfileList];
  [self updateDeviceControls];
}

- (void)appMuteClick:(id)sender
{
  [[[appBrowser selectedCellInColumn:0] representedObject] setMute:[sender state]];
}

- (void)setAppVolume:(id)sender
{
  SNDStream *stream = [[appBrowser selectedCellInColumn:0] representedObject];

  // NSLog(@"setAppVolume: sender %@ stream: %@",
  //       [sender className], [stream className]);

  [self stopObserveStream:stream];
  [stream setVolume:[sender integerValue]];
  [self startObserveStream:stream];
}

// --- Output actions
// "Device" popup action
- (void)setDevicePort:(id)sender
{
  NSDictionary *e = [self selectedEntry];
  NSString *name = e[@"name"];

  // NEXTSPACE-J: the chosen device (and port) becomes the one in use, and
  // the applications' sound moves to it
  if ([name length] > 0) {
    NSMutableArray *args = [NSMutableArray arrayWithObjects:@"set",
                                           [self isPlayback] ? @"out" : @"in",
                                           name, nil];
    if ([e[@"port"] length] > 0)
      [args addObject:e[@"port"]];
    runSoundHelper(args, NULL);
  }
  [self updateProfileList];
  [self updateDeviceControls];
}

// "Profile" popup action
- (void)setDeviceProfile:(id)sender
{
  SNDDevice *device = [[devicePortBtn selectedItem] representedObject];

  [device setActiveProfile:[[deviceProfileBtn selectedItem] title]];
}

- (void)setDeviceMute:(id)sender
{
  [[[devicePortBtn selectedItem] representedObject] setMute:[sender state]];
}

- (void)setDeviceVolume:(id)sender
{
  SNDDevice *device = [[devicePortBtn selectedItem] representedObject];

  [device setVolume:[deviceVolumeSlider integerValue]];
}

- (void)setDeviceBalance:(id)sender
{
  SNDDevice *device = [[devicePortBtn selectedItem] representedObject];
  
  NSLog(@"Device: set balance: %@", [device className]);
  [device setBalance:[deviceBalance floatValue]];
}

// --- Window delegate
- (BOOL)windowShouldClose:(id)sender
{
  return YES;
}

@end
