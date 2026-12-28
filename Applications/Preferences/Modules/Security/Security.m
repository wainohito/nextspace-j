/* -*- mode: objc -*- */
//
// Project: Preferences
//
// Copyright (C) 2026 NEXTSPACE-J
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

// How WhiteGate (firewall), Inspectan (tamper detection) and ClamAV (virus
// scanner) start.  The state is read and changed by nextspace-security-helper
// (Packaging/Sources/extra).  A change needs the password: a program that runs
// as the user must not be able to turn the protection off.

#include <grp.h>
#include <pwd.h>
#include <string.h>
#include <unistd.h>

#import <DesktopKit/NXTAlert.h>

#import "Security.h"

#undef _
#define _(s) [[NSBundle bundleForClass:[Security class]] localizedStringForKey:(s) value:(s) table:nil]

static NSString *const kHelper = @"/usr/NextSpace/bin/nextspace-security-helper";

// WhiteGate's modes, in the pop-up's order
static NSString *const kModes[] = {@"off", @"log", @"inbound", @"normal", @"hard"};
#define MODES_COUNT (sizeof(kModes) / sizeof(kModes[0]))

// May use sudo: in Debian's group of that name (or root)
static BOOL isAdministrator(void)
{
  struct passwd *pw = getpwuid(getuid());
  struct group *gr = getgrnam("sudo");
  gid_t sudo_gid;

  if (getuid() == 0) {
    return YES;
  }
  if (pw == NULL || gr == NULL) {
    return NO;
  }
  sudo_gid = gr->gr_gid;
  if (pw->pw_gid == sudo_gid) {
    return YES;
  }
  for (char **member = gr->gr_mem; *member; member++) {
    if (strcmp(*member, pw->pw_name) == 0) {
      return YES;
    }
  }
  return NO;
}

@implementation Security

- (id)init
{
  NSBundle *bundle;

  self = [super init];
  bundle = [NSBundle bundleForClass:[self class]];
  image = [[NSImage alloc] initWithContentsOfFile:[bundle pathForResource:@"Security"
                                                                   ofType:@"tiff"]];
  return self;
}

- (void)dealloc
{
  [current release];
  [image release];
  [view release];
  [frameView release];
  [super dealloc];
}

- (NSString *)buttonCaption
{
  return @"Security Preferences";
}

- (NSImage *)buttonImage
{
  return image;
}

#pragma mark - The helper

// `input` goes to its standard input.  Returns its exit status, -1 when it
// can't be started.
- (int)run:(NSString *)path
    arguments:(NSArray *)arguments
        input:(NSString *)input
       output:(NSString **)output
{
  NSTask *task = [[NSTask new] autorelease];
  NSPipe *inPipe = [NSPipe pipe];
  NSPipe *outPipe = [NSPipe pipe];
  NSData *data;

  [task setLaunchPath:path];
  [task setArguments:arguments];
  [task setStandardInput:inPipe];
  [task setStandardOutput:outPipe];
  [task setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  NS_DURING
    [task launch];
  NS_HANDLER
    return -1;
  NS_ENDHANDLER
  NS_DURING
    if (input) {
      [[inPipe fileHandleForWriting] writeData:[input dataUsingEncoding:NSUTF8StringEncoding]];
    }
    [[inPipe fileHandleForWriting] closeFile];
  NS_HANDLER
    // (it ended without reading)
  NS_ENDHANDLER
  data = [[outPipe fileHandleForReading] readDataToEndOfFile];
  [task waitUntilExit];
  if (output) {
    *output = [[[NSString alloc] initWithData:data
                                     encoding:NSUTF8StringEncoding] autorelease];
  }
  return [task terminationStatus];
}

- (void)loadSettings
{
  NSMutableDictionary *state = [NSMutableDictionary dictionary];
  NSString *output = nil, *mode;
  BOOL known = NO;

  [self run:kHelper arguments:@[ @"status" ] input:nil output:&output];
  for (NSString *line in [output componentsSeparatedByString:@"\n"]) {
    NSArray *pair = [line componentsSeparatedByString:@"="];
    if ([pair count] == 2) {
      [state setObject:[pair objectAtIndex:1] forKey:[pair objectAtIndex:0]];
    }
  }
  [current release];
  current = [state copy];

  mode = [state objectForKey:@"whitegate"];
  for (unsigned i = 0; i < MODES_COUNT; i++) {
    if ([mode isEqualToString:kModes[i]]) {
      [whiteGate selectItemAtIndex:i];
      known = YES;
    }
  }
  [whiteGate setEnabled:known];
  [self setSwitch:inspectan to:[state objectForKey:@"inspectan"]];
  [self setSwitch:clamAV to:[state objectForKey:@"clamav"]];
  [self changed:nil];
  if (!known) {
    [whiteGateNote setStringValue:[mode isEqualToString:@"stopped"]
                                      ? _(@"WhiteGate's service is not running.")
                                      : _(@"Not installed.")];
  }
  if (!isAdministrator()) {  // to look at only
    [whiteGate setEnabled:NO];
    [inspectan setEnabled:NO];
    [clamAV setEnabled:NO];
    [applyButton setEnabled:NO];
    [message setStringValue:_(@"Only an administrator can change these settings.")];
  }
}

- (void)setSwitch:(NSButton *)button to:(NSString *)value
{
  [button setState:[value isEqualToString:@"on"] ? NSOnState : NSOffState];
  [button setEnabled:[value isEqualToString:@"on"] || [value isEqualToString:@"off"]];
}

- (NSArray *)wanted
{
  return @[
    [whiteGate isEnabled] ? kModes[[whiteGate indexOfSelectedItem]] : @"-",
    [inspectan isEnabled] ? ([inspectan state] == NSOnState ? @"on" : @"off") : @"-",
    [clamAV isEnabled] ? ([clamAV state] == NSOnState ? @"on" : @"off") : @"-"
  ];
}

#pragma mark - Actions

- (void)changed:(id)sender
{
  NSArray *notes = @[
    _(@"Nothing is checked or recorded."), _(@"Nothing is stopped, only recorded."),
    _(@"Stops what comes in, not what goes out."),
    _(@"Asks before an application connects for the first time."),
    _(@"Only what is allowed connects. Nothing is asked.")
  ];

  [whiteGateNote setStringValue:[notes objectAtIndex:[whiteGate indexOfSelectedItem]]];
  if (sender) {
    [message setStringValue:@""];
  }
}

// nil when cancelled
- (NSString *)askPassword
{
  NSPanel *panel;
  NSView *content;
  NSTextField *label;
  NSSecureTextField *field;
  NSButton *ok, *cancel;
  NSFont *font = [NSFont systemFontOfSize:12];
  NSString *password = nil;

  panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 380, 116)
                                     styleMask:NSTitledWindowMask
                                       backing:NSBackingStoreBuffered
                                         defer:YES];
  [panel setTitle:_(@"Security Preferences")];
  content = [panel contentView];

  label = [self label:_(@"Your login password is needed to change the settings.")
                frame:NSMakeRect(12, 84, 356, 18)
                 font:font];
  [content addSubview:label];  // (from the module's view)
  field = [[[NSSecureTextField alloc] initWithFrame:NSMakeRect(12, 54, 356, 22)] autorelease];
  [field setTarget:NSApp];
  [field setAction:@selector(stopModal)];
  [content addSubview:field];
  cancel = [[[NSButton alloc] initWithFrame:NSMakeRect(184, 12, 88, 24)] autorelease];
  [cancel setTitle:_(@"Cancel")];
  [cancel setTarget:NSApp];
  [cancel setAction:@selector(abortModal)];
  [cancel setKeyEquivalent:@"\e"];
  [content addSubview:cancel];
  ok = [[[NSButton alloc] initWithFrame:NSMakeRect(280, 12, 88, 24)] autorelease];
  [ok setTitle:_(@"Change")];
  [ok setTarget:NSApp];
  [ok setAction:@selector(stopModal)];
  [ok setKeyEquivalent:@"\r"];
  [content addSubview:ok];

  [panel center];
  [panel setInitialFirstResponder:field];
  [panel makeKeyAndOrderFront:nil];
  [panel makeFirstResponder:field];
  if ([NSApp runModalForWindow:panel] == NSRunStoppedResponse) {
    password = [[[field stringValue] copy] autorelease];
  }
  [panel orderOut:nil];
  [panel release];
  return password;
}

// Unchanged settings are left as they are ("-"), but Apply is always
// possible: it also says that the settings are fine (no notice any more)
- (void)apply:(id)sender
{
  NSArray *keys = @[ @"whitegate", @"inspectan", @"clamav" ];
  NSArray *wanted = [self wanted];
  NSMutableArray *arguments;
  NSString *password;
  int status;

  [message setStringValue:@""];
  password = [self askPassword];
  if (password == nil) {
    return;
  }
  arguments = [NSMutableArray arrayWithObjects:@"-S", @"-k", @"-p", @"", kHelper, @"apply", nil];
  for (unsigned i = 0; i < 3; i++) {
    NSString *value = [wanted objectAtIndex:i];
    [arguments addObject:[value isEqualToString:[current objectForKey:[keys objectAtIndex:i]]]
                             ? @"-"
                             : value];
  }
  [message setStringValue:_(@"Applying...")];
  [message display];
  status = [self run:@"/usr/bin/sudo"
           arguments:arguments
               input:[password stringByAppendingString:@"\n"]
              output:NULL];
  if (status == 0) {
    [self loadSettings];
    [message setStringValue:_(@"The settings have been changed.")];
    return;
  }
  if (status == 3) {  // from the helper
    [self loadSettings];
    [message setStringValue:_(@"Some of the settings could not be changed.")];
  } else {            // from sudo: nothing was changed, the choices stay
    [message setStringValue:@""];
    NXTRunAlertPanel(_(@"Security Preferences"),
                     _(@"The password is wrong. Nothing was changed."), _(@"OK"), nil,
                     nil);
  }
}

#pragma mark - View

- (NSTextField *)label:(NSString *)text frame:(NSRect)frame font:(NSFont *)font
{
  NSTextField *field = [[[NSTextField alloc] initWithFrame:frame] autorelease];

  [field setStringValue:text];
  [field setFont:font];
  [field setEditable:NO];
  [field setSelectable:NO];
  [field setBezeled:NO];
  [field setBordered:NO];
  [field setDrawsBackground:NO];
  [view addSubview:field];
  return field;
}

- (NSButton *)checkBox:(NSString *)title frame:(NSRect)frame
{
  NSButton *button = [[[NSButton alloc] initWithFrame:frame] autorelease];

  [button setButtonType:NSSwitchButton];
  [button setTitle:title];
  [button setFont:[NSFont systemFontOfSize:12]];
  [button setImagePosition:NSImageLeft];
  [button setAlignment:NSLeftTextAlignment];
  [button setTarget:self];
  [button setAction:@selector(changed:)];
  [button setRefusesFirstResponder:YES];
  [view addSubview:button];
  return button;
}

- (NSView *)view
{
  NSFont *font = [NSFont systemFontOfSize:12];
  NSFont *boldFont = [NSFont boldSystemFontOfSize:12];
  NSArray *titles;

  if (frameView != nil) {
    [self loadSettings];
    return frameView;
  }
  view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 388, 210)];

  [self label:@"WhiteGate" frame:NSMakeRect(8, 180, 88, 18) font:boldFont];
  whiteGate = [[[NSPopUpButton alloc] initWithFrame:NSMakeRect(100, 180, 280, 20)
                                          pullsDown:NO] autorelease];
  titles = @[
    _(@"Off"), _(@"Record only"), _(@"Stop connections from outside"), _(@"Protect (ask first)"),
    _(@"Strict")
  ];
  [whiteGate addItemsWithTitles:titles];
  [whiteGate setTarget:self];
  [whiteGate setAction:@selector(changed:)];
  [whiteGate setRefusesFirstResponder:YES];
  [view addSubview:whiteGate];
  whiteGateNote = [self label:@"" frame:NSMakeRect(100, 158, 284, 18) font:font];

  [self label:@"Inspectan" frame:NSMakeRect(8, 126, 88, 18) font:boldFont];
  inspectan = [self checkBox:_(@"Check the system's files for tampering")
                       frame:NSMakeRect(100, 126, 284, 18)];

  [self label:@"ClamAV" frame:NSMakeRect(8, 96, 88, 18) font:boldFont];
  clamAV = [self checkBox:_(@"Look for viruses in Inspectan's checks")
                    frame:NSMakeRect(100, 96, 284, 18)];
  [self label:_(@"Its database (about 200 MB) is updated daily.")
        frame:NSMakeRect(118, 76, 268, 18)
         font:font];

  applyButton = [[[NSButton alloc] initWithFrame:NSMakeRect(290, 14, 90, 24)] autorelease];
  [applyButton setTitle:_(@"Apply")];
  [applyButton setFont:font];
  [applyButton setTarget:self];
  [applyButton setAction:@selector(apply:)];
  [applyButton setRefusesFirstResponder:YES];
  [view addSubview:applyButton];
  message = [self label:@"" frame:NSMakeRect(8, 17, 274, 18) font:font];

  [self loadSettings];

  // In the middle of the window's box, as the other modules
  frameView = [[NSView alloc] initWithFrame:[view frame]];
  [frameView setAutoresizesSubviews:YES];
  [view setAutoresizingMask:(NSViewMinXMargin | NSViewMaxXMargin | NSViewMinYMargin |
                             NSViewMaxYMargin)];
  [frameView addSubview:view];
  return frameView;
}

@end
