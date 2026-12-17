/*
*/

#import "VNCDisplay.h"

@implementation VNCDisplay

- (id) init {
  self = [super init];

  [NSBundle loadNibNamed:@"VNCDisplay" owner:self];
  buff = [[NSMutableData alloc] init];
  
  return self;
}

- (void) dealloc {
  [task terminate];
  [buff release];
  [displayURL release];
  [password release];
  [errorMessage release];
  [super dealloc];
}

- (void) connect:(NSURL*) url {
  [self connect:url password:[url password]];
}

- (void) connect:(NSURL*) url password:(NSString*) pass {
  ASSIGN(displayURL, url);
  ASSIGN(password, pass);

  [self execTask];
}

- (void) showWindow {
  NSString* tok = [NSString stringWithFormat:@"%lu_vncdisplay_window", [displayURL hash]];
  NSString* tit = [NSString stringWithFormat:@"VNC - %@", [displayURL host]];
  [window setFrameUsingName:tok];
  [window setFrameAutosaveName:tok];
  [window makeKeyAndOrderFront:self];

  [window setTitle:tit];
}

- (void) execTask {
  NSMutableArray* args = [NSMutableArray array];
  
  NSString* host = [displayURL host];
  NSString* cmd = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"sdlvncviewer"];
  // libvncclient takes host:port (a port below 5900 is a display number)
  if ([displayURL port]) {
    host = [NSString stringWithFormat:@"%@:%@", host, [displayURL port]];
  }
  [args addObject:host];
  
  //NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:0.3];
  //[[NSRunLoop currentRunLoop] runUntilDate: limit];
  NSLog(@"start %@", cmd);
  
  NSPipe* ipipe = [NSPipe pipe];
  NSPipe* opipe = [NSPipe pipe];

  fin  = [[ipipe fileHandleForReading] retain];
  fout = [[opipe fileHandleForWriting] retain];
  task = [[NSTask alloc] init];

  [task setLaunchPath:cmd];
  [task setArguments:args];
  [task setStandardOutput:ipipe];
  [task setStandardError:ipipe];   // libvncclient reports errors there
  [task setStandardInput:opipe];
  //[task setCurrentDirectoryPath:wp];

  [[NSNotificationCenter defaultCenter] 
     addObserver:self
     selector:@selector(taskDidTerminate:) 
     name:NSTaskDidTerminateNotification 
     object:task];

  [[NSNotificationCenter defaultCenter] 
     addObserver:self
     selector:@selector(dataReceived:) 
     name:NSFileHandleReadCompletionNotification 
     object:fin];

  [fin readInBackgroundAndNotify];
  [task launch];
}

- (void) windowWillClose:(NSWindow*) win {
  [NSObject cancelPreviousPerformRequestsWithTarget:window];
  [[NSNotificationCenter defaultCenter] removeObserver:self];
  [task interrupt];

  NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:0.3];
  [[NSRunLoop currentRunLoop] runUntilDate: limit];

  [self release];
}

- (void) taskDidTerminate:(NSNotification*) not {
  NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];

  // let the last lines of output arrive
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];

  [fin closeFile];
  [fin release];

  [fout closeFile];
  [fout release];

  [task release];

  task = nil;
  fin = nil;
  fout = nil;

  [nc removeObserver:self name:NSFileHandleReadCompletionNotification object:nil];
  [nc removeObserver:self name:NSTaskDidTerminateNotification object:nil];

  if (!connected) {
    NSString* msg = errorMessage;
    if ([msg length] == 0) msg = _(@"The connection was closed.");
    NSRunAlertPanel(_(@"VNC"),
                    _(@"Could not connect to %@.\n%@"),
                    _(@"OK"), nil, nil, [displayURL host], msg);
  }
  connected = NO;
  // nothing to show any more: close the window (releases self)
  [window performSelector:@selector(close) withObject:nil afterDelay:0.0];
}

- (void) dataReceived:(NSNotification*) not {
  NSData* data = [[not userInfo] objectForKey:NSFileHandleNotificationDataItem];
  char* bytes = [data bytes];
  NSInteger sz = [data length];
  NSInteger c = 0;

  NSInteger i;
  for (i = 0; i < sz; i++) {
    if (*(bytes+i) == '\n') {
      [buff appendBytes:bytes+c length:i-c];
      NSString* line = [[NSString alloc] initWithData:buff encoding:[NSString defaultCStringEncoding]];
      [self processCommand:line];
      [line release];
      [buff setLength:0];
      c = i+1;
    }
  }
  if (c < sz) {
    [buff appendBytes:bytes+c length:sz - c];
  }
  [fin readInBackgroundAndNotify];
}

- (void) writeCommand:(NSString*) cmd {
  if (!fout) return;
  NSString* line = [NSString stringWithFormat:@"%@\n", cmd];
  NSData* data = [line dataUsingEncoding:NSUTF8StringEncoding];
  [fout writeData:data];
}

- (void) processCommand:(NSString*) line {
  if ([line isEqualToString:@"G:password"] || [line isEqualToString:@"G:pass"]) {
    [self writeCommand:(password ? password : @"")];
  }
  else if ([line isEqualToString:@"G:user"]) {
    NSString* user = [displayURL user];
    [self writeCommand:(user ? user : @"")];
  }
  else if ([line hasPrefix:@"E:"]) {
    if ([line hasPrefix:@"E:failed to connect"]) {
      if (!errorMessage) {
        ASSIGN(errorMessage, _(@"The server did not answer, or the password is wrong."));
      }
    }
    else {
      ASSIGN(errorMessage, [line substringFromIndex:2]);
    }
  }
  else if ([line hasPrefix:@"S:"]) {
    connected = YES;
    Window xwinid = [[line substringFromIndex:2] integerValue];
    [displayView reparentXWindowID:xwinid];
  }
  else if ([line hasPrefix:@"Q:"]) {
    connected = NO;
  }
  else if (!connected && ([line rangeOfString:@"fail" options:NSCaseInsensitiveSearch].location != NSNotFound
                          || [line rangeOfString:@"unable" options:NSCaseInsensitiveSearch].location != NSNotFound)) {
    // libvncclient: "dd/mm/yyyy hh:mm:ss message"
    NSArray* w = [line componentsSeparatedByString:@" "];
    if ([w count] > 2 && [[w objectAtIndex:0] rangeOfString:@"/"].location != NSNotFound) {
      line = [[w subarrayWithRange:NSMakeRange(2, [w count] - 2)] componentsJoinedByString:@" "];
    }
    ASSIGN(errorMessage, line);
  }
}

@end
