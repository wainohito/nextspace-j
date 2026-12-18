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

#import <AppKit/AppKit.h>
#import <SoundKit/SoundKit.h>

#import "Sound.h"
#import "Mixer.h"

@implementation Sound

// --- Init and dealloc
- (void)dealloc
{
  NSLog(@"Sound -dealloc");
  if (soundServer) {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [soundOut release];
    [soundIn release];
    [soundServer disconnect];
    [soundServer release];
  }
  [soundsList release];
  [image release];
  if (mixer)
    [mixer release];
  [super dealloc];
}

- (id)init
{
  NSBundle *bundle;
  NSString *imagePath;
  NSString *systemBeep;
  
  self = [super init];
  
  defaults = [OSEDefaults globalUserDefaults];

  bundle = [NSBundle bundleForClass:[self class]];
  imagePath = [bundle pathForResource:@"Sound" ofType:@"tiff"];
  image = [[NSImage alloc] initWithContentsOfFile:imagePath];

  systemBeep = [defaults objectForKey:@"NXSystemBeep"];
  if (systemBeep != nil) {
    defaultSound = [[NSString alloc] initWithString:systemBeep];
  }
  if (defaultSound == nil) {
    defaultSound = @"/usr/NextSpace/Sounds/Bonk.snd";
    [defaults setObject:defaultSound forKey:@"NXSystemBeep"];
  }

  soundsList = [[NSDictionary alloc] initWithDictionary:[self loadSoundList]];

  return self;
}

- (NSDictionary *)loadSoundList
{
  NSString            *path, *filePath;
  NSArray             *soundFiles;
  NSArray             *pathList = NSStandardLibraryPaths();
  NSFileManager       *fm = [NSFileManager defaultManager];
  NSMutableDictionary *list;

  list = [[NSMutableDictionary alloc] init];

  for (NSString *lp in pathList) {
    path = [NSString stringWithFormat:@"%@/Sounds", lp];
    NSLog(@"Searching for sounds in %@", path);
    soundFiles = [fm contentsOfDirectoryAtPath:path error:NULL];

    for (NSString *file in soundFiles) {
      if ([file isEqualToString:@"SystemBeep.snd"] == NO) {
        filePath = [NSString stringWithFormat:@"%@/%@", path, file];
        [list setObject:filePath
                 forKey:[file stringByDeletingPathExtension]];
      }
    }
  }

  return [list autorelease];
}

- (void)awakeFromNib
{
  NSString *beepType;

  [view retain];
  [window release];

  // 1. Connect to PulseAudio on locahost
  soundServer = [SNDServer sharedServer];
  // 2. Wait for server to be ready
  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(serverStateChanged:)
                                               name:SNDServerStateDidChangeNotification
                                             object:soundServer];
  // 3. Create connection to PulseAudio server
  if (soundServer.status == SNDServerNoConnnectionState) {
    [soundServer connect];
  }

  defSoundRow = -1;
  [beepBrowser loadColumnZero];
  if (defSoundRow >= 0) {
    [beepBrowser selectRow:defSoundRow inColumn:0];
    [beepBrowser scrollRowToVisible:defSoundRow + 3 inColumn:0];
  }

  [[beepAudioRadio cellWithTag:0] setRefusesFirstResponder:YES];
  [[beepAudioRadio cellWithTag:1] setRefusesFirstResponder:YES];
  beepType = [defaults objectForKey:@"NXSystemBeepType"];
  [beepAudioRadio selectCellWithTag:([beepType isEqualToString:@"Audio"] == NO)];
}

// --- Protocol
- (NSView *)view
{
  if (view == nil) {
    if (![NSBundle loadNibNamed:@"Sound" owner:self]) {
      NSLog (@"Sound.preferences: Could not load GORM file, aborting.");
      return nil;
    }
  }
  return view;
}

- (NSString *)buttonCaption
{
  return @"Sound Preferences";
}

- (NSImage *)buttonImage
{
  return image;
}

- (void)_updateControls
{
  NSString *info = [NSString stringWithFormat:@"%@ version %@ on %@@%@",
                             soundServer.name, soundServer.version,
                             soundServer.userName, soundServer.hostName];
  [soundInfo setStringValue:info];

  if (soundOut) {
    [muteButton setEnabled:YES];
    [volumeLevel setEnabled:YES];
    [volumeBalance setEnabled:YES];
    [muteButton setState:[soundOut isMute]];
    NSLog(@"soundOut volume: %lu", [soundOut volume]);
    // [soundOut printDescription];
    [volumeLevel setIntegerValue:[soundOut volume]];
    [volumeBalance setFloatValue:[soundOut balance]];
  }
  else {
    [muteButton setEnabled:NO];
    [volumeLevel setEnabled:NO];
    [volumeBalance setEnabled:NO];
  }
  
  if (soundIn) {
    [muteMicButton setEnabled:YES];
    [micLevel setEnabled:YES];
    [micBalance setEnabled:YES];
    [muteMicButton setState:[soundIn isMute]];
    [micLevel setIntegerValue:[soundIn volume]];
    [micBalance setFloatValue:[soundIn balance]];
  }
  else {
    [muteMicButton setEnabled:NO];
    [micLevel setEnabled:NO];
    [micBalance setEnabled:NO];
  }
}

// --- Sound subsystem actions
- (void)serverStateChanged:(NSNotification *)notif
{
  if ([notif object] != soundServer) {
    NSLog(@"Received other SNDServer state change notification.");
    return;
  }
  if (soundServer.status == SNDServerReadyState) {
    soundOut = [[soundServer defaultOutput] retain];
    soundIn = [[soundServer defaultInput] retain];

    if (soundOut) {
      [volumeLevel setMaxValue:PA_VOLUME_NORM];
      [volumeLevel setIntValue:soundOut.volume];
    }
    if (soundIn) {
      [micLevel setMaxValue:PA_VOLUME_NORM];
      [micLevel setIntValue:soundIn.volume];
    }
    [[NSNotificationCenter defaultCenter]
        addObserver:self
           selector:@selector(deviceDidUpdate:)
               name:SNDDeviceDidChangeNotification
             object:nil];
    [self _updateControls];
    // NEXTSPACE-J: these controls are for the device in use, which changes
    // (USB or Bluetooth connected, chosen in Advanced... or the tray):
    // follow it.  Advanced... sets each device.
    // (on the main thread: this notification comes from the SoundKit thread)
    [self performSelectorOnMainThread:@selector(startFollowing)
                           withObject:nil
                        waitUntilDone:NO];
  }
  else if (soundServer.status == SNDServerFailedState ||
           soundServer.status == SNDServerTerminatedState) {
    NSString *info = [NSString
                       stringWithFormat:@"Sound Server connection failed: %@",
                       soundServer.statusDescription];
    [soundInfo setStringValue:info];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    soundServer = nil;
  }
}

- (void)startFollowing
{
  if (followTimer == nil)
    followTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                   target:self
                                                 selector:@selector(followDefaultDevices:)
                                                 userInfo:nil
                                                  repeats:YES];
}

// NEXTSPACE-J: the output and input in use now
- (BOOL)followDefaultDevices:(NSTimer *)t
{
  SNDOut *o;
  SNDIn *i;
  BOOL changed = NO;

  if (soundServer == nil || soundServer.status != SNDServerReadyState)
    return NO;
  o = [soundServer defaultOutput];
  i = [soundServer defaultInput];
  if (o.sink != nil && o.sink != soundOut.sink) {
    ASSIGN(soundOut, o);
    changed = YES;
  }
  if (i.source != nil && i.source != soundIn.source) {
    ASSIGN(soundIn, i);
    changed = YES;
  }
  if (changed)
    [self _updateControls];
  return changed;
}

// --- Device notifications
- (void)deviceDidUpdate:(NSNotification *)aNotif
{
  id device = [aNotif object]; // SNDOut or SNDIn

  if ([device isKindOfClass:[SNDOut class]]) {
    SNDOut *output = (SNDOut *)device;
    if (output.sink == soundOut.sink) {
      [muteButton setState:[soundOut isMute]];
      [volumeLevel setIntegerValue:[soundOut volume]];
      [volumeBalance setFloatValue:[soundOut balance]];
    }
  }
  else if ([device isKindOfClass:[SNDIn class]]) {
    SNDIn *input = (SNDIn *)device;
    if (input.source == soundIn.source) {
      [muteMicButton setState:[soundIn isMute]];
      [micLevel setIntegerValue:[soundIn volume]];
      [micBalance setFloatValue:[soundIn balance]];
    }
  }
}

// --- Control actions

- (void)     browser:(NSBrowser *)sender
 createRowsForColumn:(NSInteger)column
            inMatrix:(NSMatrix *)matrix
{
  NSBrowserCell *cell;
  NSString      *filePath;
  NSInteger     row;

  defSoundRow = -1;
  for (NSString *file in [soundsList allKeys]) {
    [matrix addRow];
    row = [matrix numberOfRows] - 1;
    cell = [matrix cellAtRow:row column:column];
    [cell setLeaf:YES];
    [cell setRefusesFirstResponder:YES];
    [cell setTitle:[file stringByDeletingPathExtension]];

    filePath = [soundsList objectForKey:file];
    [cell setRepresentedObject:filePath];
    
    if ([filePath isEqualToString:defaultSound]) {
       // NSLog(@"Default sound found at row %li (column:%li)", row, column);
      defSoundRow = row;
    }
  }
}

- (void)setMute:(id)sender
{
  SNDDevice *device;
  NSInteger state = [sender state];  // (following resets the button)

  [self followDefaultDevices:nil];
  device = (sender == muteButton) ? soundOut : soundIn;
  [sender setState:state];
  [device setMute:state];
}
- (void)setVolume:(id)sender
{
  SNDDevice *device;
  int value = [sender intValue];

  [self followDefaultDevices:nil];
  device = (sender == volumeLevel) ? soundOut : soundIn;
  [sender setIntValue:value];
  [device setVolume:value];
}
- (void)setBalance:(id)sender
{
  SNDDevice *device;
  int value = [sender intValue];

  [self followDefaultDevices:nil];
  device = (sender == volumeBalance) ? soundOut : soundIn;
  [sender setIntValue:value];
  [device setBalance:value];
}

- (void)setBeep:(id)sender
{
  NSString *soundPath = [[beepBrowser selectedCellInColumn:0] representedObject];
  NXTSound *sound;

  [defaults setObject:soundPath forKey:@"NXSystemBeep"];
  
  sound = [[NXTSound alloc] initWithContentsOfFile:soundPath
                                       byReference:NO
                                        streamType:SNDEventType];
  [sound play];
  [sound release];
}
- (void)setBeepRadio:(id)sender
{
  NSString *type = [defaults objectForKey:@"NXSystemBeepType"];
  // The titles are translated: tag 0 is "Audio", 1 is "Visual" (as read above)
  NSString *title = ([[sender selectedCell] tag] == 0) ? @"Audio" : @"Visual";

  if ([title isEqualToString:type]) {
    return;
  }
  [defaults setObject:title forKey:@"NXSystemBeepType"];
}

- (void)showMixer:(id)sender
{
  if (mixer == nil) {
    mixer = [[Mixer alloc] initWithServer:soundServer];
  }
  [[mixer window] makeKeyAndOrderFront:self];
}

@end
