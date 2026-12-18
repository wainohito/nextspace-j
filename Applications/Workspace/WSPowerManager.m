/*
 * Workspace: sleep when idle and when the lid is closed.
 *
 * - Idle: the X server's time since the last input (XScreenSaver extension).
 *   No sleep while sound is playing (a PulseAudio sink is RUNNING) or while
 *   an application blocks idle/sleep through systemd-logind.
 * - Lid: Workspace takes logind's "handle-lid-switch" inhibitor and decides
 *   itself. No sleep when an external display is active (docked), like
 *   logind's default.
 * - The computer sleeps through logind's Suspend, which the user of the
 *   active session may call.
 * - Screen saver (NEXTSPACE-J): after NXScreenSaverDelay minutes without
 *   input (global user defaults, Preferences > Login Window), InnerSpace runs
 *   the NXScreenSaverModule (FlyingDocks by default) and quits on input.  Not while sound is playing
 *   or idle is blocked.  The X server's blanking and DPMS then come 10
 *   minutes after the saver (by default both are at 10 minutes).
 */

#import <AppKit/AppKit.h>
#import <SystemKit/OSEDefaults.h>
#import <SystemKit/OSEPower.h>
#import <SystemKit/OSEScreen.h>
#import <SystemKit/OSEDisplay.h>

#include <X11/Xlib.h>
#include <X11/extensions/scrnsaver.h>
#include <X11/extensions/dpms.h>

#import "WSPowerManager.h"

#define TICK_INTERVAL 1.0      // seconds: the lid must be handled quickly
#define SETTINGS_INTERVAL 5    // ticks between rereading the settings
#define WAKE_GAP 10.0          // a tick later than this means we slept

static WSPowerManager *sharedManager = nil;

@implementation WSPowerManager

+ (WSPowerManager *)sharedManager
{
  if (sharedManager == nil) {
    sharedManager = [[WSPowerManager alloc] init];
  }
  return sharedManager;
}

- (void)dealloc
{
  [self stop];
  [power release];
  [saverTask release];
  [saverNextCheck release];
  [lastTick release];
  [lastWake release];
  [super dealloc];
}

#pragma mark - Helpers

// Run a command and return its output (nil if it could not run).
- (NSString *)_outputOf:(NSString *)path arguments:(NSArray *)args
{
  NSTask *task = [[NSTask new] autorelease];
  NSPipe *pipe = [NSPipe pipe];
  NSData *data;

  [task setLaunchPath:path];
  [task setArguments:args];
  [task setStandardOutput:pipe];
  [task setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  @try {
    [task launch];
  } @catch (NSException *e) {
    return nil;
  }
  data = [[pipe fileHandleForReading] readDataToEndOfFile];
  [task waitUntilExit];
  return [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
}

- (BOOL)_onBattery
{
  return [power isUsingBattery];
}

- (NSInteger)_sleepAfterMinutes
{
  OSEDefaults *defs = [OSEDefaults globalUserDefaults];
  NSString *key = [self _onBattery] ? OSEPowerSleepAfterOnBatteryKey : OSEPowerSleepAfterOnACKey;

  if ([defs objectForKey:key] == nil) {
    return 0;  // never, unless set in Preferences
  }
  return [defs integerForKey:key];
}

- (BOOL)_sleepOnLidClose
{
  OSEDefaults *defs = [OSEDefaults globalUserDefaults];
  NSString *key =
      [self _onBattery] ? OSEPowerSleepOnLidCloseOnBatteryKey : OSEPowerSleepOnLidCloseOnACKey;

  if ([defs objectForKey:key] == nil) {
    return YES;  // as logind does by default
  }
  return [defs boolForKey:key];
}

// Milliseconds since the last keyboard or mouse input, -1 if unknown
- (long)_idleMilliseconds
{
  XScreenSaverInfo info;

  if (!hasXSS || !XScreenSaverQueryInfo((Display *)xDisplay,
                                        DefaultRootWindow((Display *)xDisplay), &info)) {
    return -1;
  }
  return (long)info.idle;
}

// Sound is playing (a video or music without input must not be cut off):
// an application's stream which is not paused (corked). Workspace and
// Preferences keep streams open for the system sounds; filters (EQ) have no
// application binary.
- (BOOL)_isAudioPlaying
{
  NSString *list = [self _outputOf:@"/usr/bin/env"
                         arguments:@[ @"LC_ALL=C", @"pactl", @"list", @"sink-inputs" ]];
  NSArray *ignored = @[ @"Workspace", @"Preferences" ];

  for (NSString *input in [list componentsSeparatedByString:@"Sink Input #"]) {
    NSRange r = [input rangeOfString:@"application.process.binary = \""];
    NSString *binary;

    if ([input rangeOfString:@"Corked: no"].location == NSNotFound || r.location == NSNotFound) {
      continue;
    }
    binary = [input substringFromIndex:NSMaxRange(r)];
    r = [binary rangeOfString:@"\""];
    if (r.location == NSNotFound) {
      continue;
    }
    binary = [binary substringToIndex:r.location];
    if (![ignored containsObject:binary]) {
      return YES;
    }
  }
  return NO;
}

// An application asked logind not to sleep (or not to go idle)
- (BOOL)_isSleepBlocked
{
  NSString *blocked =
      [self _outputOf:@"/usr/bin/busctl"
            arguments:@[
              @"get-property", @"org.freedesktop.login1", @"/org/freedesktop/login1",
              @"org.freedesktop.login1.Manager", @"BlockInhibited"
            ]];
  NSArray *what;

  // 's "handle-lid-switch:sleep"' -- our own lid inhibitor is not a reason
  blocked = [blocked stringByReplacingOccurrencesOfString:@"\"" withString:@""];
  if ([blocked hasPrefix:@"s "]) {
    blocked = [blocked substringFromIndex:2];
  }
  what = [[blocked stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
      componentsSeparatedByString:@":"];
  return [what containsObject:@"sleep"] || [what containsObject:@"idle"];
}

// An external display is active: the lid is closed on a desk
- (BOOL)_isDocked
{
  for (OSEDisplay *d in [[OSEScreen sharedScreen] activeDisplays]) {
    if (![d isBuiltin]) {
      return YES;
    }
  }
  return NO;
}

- (void)_suspend:(NSString *)reason
{
  NSTask *task;

  NSLog(@"Workspace: sleep (%@)", reason);
  task = [[NSTask new] autorelease];
  [task setLaunchPath:@"/usr/bin/busctl"];
  [task setArguments:@[
    @"call", @"org.freedesktop.login1", @"/org/freedesktop/login1",
    @"org.freedesktop.login1.Manager", @"Suspend", @"b", @"false"
  ]];
  @try {
    [task launch];  // returns when we have woken up; don't wait for it here
  } @catch (NSException *e) {
    NSLog(@"Workspace: cannot sleep: %@", e);
  }
  ASSIGN(lastWake, [NSDate date]);
}

#pragma mark - Lid inhibitor

- (void)_takeLidInhibitor
{
  if (lidInhibitor && [lidInhibitor isRunning]) {
    return;
  }
  [lidInhibitor release];
  [lidInhibitorPipe release];
  lidInhibitorPipe = [[NSPipe alloc] init];
  lidInhibitor = [[NSTask alloc] init];
  [lidInhibitor setLaunchPath:@"/usr/bin/systemd-inhibit"];
  [lidInhibitor setArguments:@[
    @"--what=handle-lid-switch", @"--who=Workspace",
    @"--why=Sleep on lid close is set in Preferences > Power", @"--mode=block", @"/bin/cat"
  ]];
  // cat reads our pipe: it ends (and the lock is released) when Workspace exits
  [lidInhibitor setStandardInput:lidInhibitorPipe];
  [lidInhibitor setStandardOutput:[NSFileHandle fileHandleWithNullDevice]];
  @try {
    [lidInhibitor launch];
  } @catch (NSException *e) {
    NSLog(@"Workspace: cannot take the lid inhibitor, logind handles the lid: %@", e);
    [lidInhibitor release];
    lidInhibitor = nil;
  }
}

- (void)_releaseLidInhibitor
{
  if (lidInhibitor) {
    [[lidInhibitorPipe fileHandleForWriting] closeFile];
    if ([lidInhibitor isRunning]) {
      [lidInhibitor terminate];
    }
    [lidInhibitor release];
    lidInhibitor = nil;
    [lidInhibitorPipe release];
    lidInhibitorPipe = nil;
  }
}

#pragma mark - Screen saver

// X's own blanking and the monitor's power saving: after the saver
- (void)_applyBlanking:(NSInteger)minutes
{
  Display *dpy = (Display *)xDisplay;
  int timeout = (minutes > 0) ? (int)minutes * 60 + 600 : 600;
  int dummy;

  if (dpy == NULL || minutes == appliedSaverMinutes) {
    return;
  }
  if (appliedSaverMinutes < 0 && minutes <= 0) {
    appliedSaverMinutes = minutes;  // no saver: leave the server's settings
    return;
  }
  XSetScreenSaver(dpy, timeout, 600, PreferBlanking, AllowExposures);
  if (DPMSQueryExtension(dpy, &dummy, &dummy) && DPMSCapable(dpy)) {
    DPMSSetTimeouts(dpy, timeout, timeout, timeout);
  }
  XFlush(dpy);
  appliedSaverMinutes = minutes;
}

- (NSString *)_innerSpaceExecutable
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSArray *apps = @[ @"/Applications/InnerSpace.app", @"/usr/NextSpace/Apps/InnerSpace.app",
                     [NSHomeDirectory() stringByAppendingPathComponent:@"Applications/InnerSpace.app"] ];

  for (NSString *app in apps) {
    NSString *exe = [app stringByAppendingPathComponent:@"InnerSpace"];
    if ([fm isExecutableFileAtPath:exe]) {
      return exe;
    }
  }
  return nil;
}

- (void)_startScreenSaver:(NSString *)module
{
  NSString *exe = [self _innerSpaceExecutable];
  NSString *running;
  NSMutableArray *args;

  if (exe == nil) {
    return;
  }
  // InnerSpace is open (the user's own saver settings there): leave it
  running = [self _outputOf:@"/usr/bin/pgrep" arguments:@[ @"-x", @"InnerSpace" ]];
  if ([running length] > 0) {
    return;
  }
  args = [NSMutableArray arrayWithObjects:@"-NXScreenSaverRun", @"YES", @"-GSSuppressAppIcon",
                                          @"YES", nil];
  if ([module length] > 0) {
    [args addObject:@"-NXScreenSaverModule"];
    [args addObject:module];
  }
  [saverTask release];
  saverTask = [[NSTask alloc] init];
  [saverTask setLaunchPath:exe];
  [saverTask setArguments:args];
  [saverTask setStandardOutput:[NSFileHandle fileHandleWithNullDevice]];
  [saverTask setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  @try {
    [saverTask launch];
  } @catch (NSException *e) {
    NSLog(@"Workspace: cannot start the screen saver: %@", e);
    [saverTask release];
    saverTask = nil;
  }
}

- (void)_screenSaverTick:(NSDate *)now
{
  OSEDefaults *defs = [OSEDefaults globalUserDefaults];
  NSInteger minutes = [defs objectForKey:@"NXScreenSaverDelay"] ? [defs integerForKey:@"NXScreenSaverDelay"] : 0;
  long idle, sinceWake;

  [self _applyBlanking:minutes];
  if (minutes <= 0 || (saverTask && [saverTask isRunning])) {
    return;
  }
  idle = [self _idleMilliseconds];
  if (idle < 0) {
    return;
  }
  sinceWake = (long)([now timeIntervalSinceDate:lastWake] * 1000);
  if (idle > sinceWake) {
    idle = sinceWake;
  }
  if (idle < minutes * 60 * 1000) {
    saverStarted = NO;  // there was input: a new idle period
    return;
  }
  if (saverStarted || (saverNextCheck && [now compare:saverNextCheck] == NSOrderedAscending)) {
    return;
  }
  if ([self _isAudioPlaying] || [self _isSleepBlocked]) {
    ASSIGN(saverNextCheck, [now dateByAddingTimeInterval:60]);
    return;
  }
  saverStarted = YES;
  [self _startScreenSaver:([defs objectForKey:@"NXScreenSaverModule"]
                               ?: @"FlyingDocks")];
}

#pragma mark - Timer

- (void)tick:(NSTimer *)t
{
  NSDate *now = [NSDate date];
  NSInteger minutes;
  long idle, sinceWake;

  // Woke up from a sleep (the timer did not run): count idle time from now
  if (lastTick && [now timeIntervalSinceDate:lastTick] > WAKE_GAP) {
    ASSIGN(lastWake, now);
  }
  ASSIGN(lastTick, now);

  if ((ticks++ % SETTINGS_INTERVAL) == 0) {
    [[OSEDefaults globalUserDefaults] reload];
  }

  // Lid
  if (lidPresent && lidInhibitor) {
    BOOL closed = [power isLidClosed];

    if (closed && !lidWasClosed && [self _sleepOnLidClose] && ![self _isDocked]) {
      lidWasClosed = closed;
      [self _suspend:@"lid closed"];
      return;
    }
    lidWasClosed = closed;
  }

  [self _screenSaverTick:now];

  // Idle
  minutes = [self _sleepAfterMinutes];
  if (minutes <= 0) {
    return;
  }
  idle = [self _idleMilliseconds];
  sinceWake = (long)([now timeIntervalSinceDate:lastWake] * 1000);
  if (idle < 0) {
    return;
  }
  if (idle > sinceWake) {
    idle = sinceWake;
  }
  if (idle >= minutes * 60 * 1000) {
    if ([self _isAudioPlaying] || [self _isSleepBlocked]) {
      // check again in a minute
      ASSIGN(lastWake, [now dateByAddingTimeInterval:60 - minutes * 60]);
      return;
    }
    [self _suspend:[NSString stringWithFormat:@"idle for %ld minutes", (long)minutes]];
  }
}

#pragma mark - Start / stop

- (void)start
{
  int event_base, error_base;

  if (timer) {
    return;
  }
  power = [[OSEPower sharedPower] retain];

  xDisplay = XOpenDisplay(NULL);
  hasXSS = (xDisplay && XScreenSaverQueryExtension((Display *)xDisplay, &event_base, &error_base));
  if (!hasXSS) {
    NSLog(@"Workspace: no XScreenSaver extension, sleeping when idle is not possible");
  }

  lidPresent = [power isLidPresent];
  lidWasClosed = lidPresent ? [power isLidClosed] : NO;
  if (lidPresent) {
    [self _takeLidInhibitor];
  }

  ASSIGN(lastWake, [NSDate date]);
  appliedSaverMinutes = -1;
  timer = [NSTimer scheduledTimerWithTimeInterval:TICK_INTERVAL
                                           target:self
                                         selector:@selector(tick:)
                                         userInfo:nil
                                          repeats:YES];
  [timer retain];
}

- (void)stop
{
  [timer invalidate];
  [timer release];
  timer = nil;
  [self _releaseLidInhibitor];
  if (xDisplay) {
    XCloseDisplay((Display *)xDisplay);
    xDisplay = NULL;
  }
}

@end
