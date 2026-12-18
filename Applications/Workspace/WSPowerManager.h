/*
 * Workspace: sleep when idle and when the lid is closed.
 *
 * Settings (OSEPowerSleep*Key in the global user defaults) are made in
 * Preferences > Power, separately for AC power and battery.
 */

#import <Foundation/Foundation.h>

@class OSEPower;

@interface WSPowerManager : NSObject
{
  OSEPower *power;
  NSTimer *timer;
  void *xDisplay;  // Display *, for the idle time (XScreenSaver extension)
  BOOL hasXSS;

  // logind "handle-lid-switch" inhibitor: while it is held logind leaves the
  // lid to us. Held by a child whose stdin is our pipe: if Workspace dies,
  // the child ends and logind handles the lid again.
  NSTask *lidInhibitor;
  NSPipe *lidInhibitorPipe;
  BOOL lidPresent;
  BOOL lidWasClosed;

  // NEXTSPACE-J: the screen saver (InnerSpace) after NXScreenSaverDelay
  // minutes without input (Preferences > Login Window)
  NSTask *saverTask;
  BOOL saverStarted;          // started (or not wanted) in this idle period
  NSDate *saverNextCheck;     // sound was playing: look again at this time
  NSInteger appliedSaverMinutes;  // what the X blanking/DPMS were set for

  NSDate *lastTick;
  NSDate *lastWake;  // idle time counts from here after a sleep
  NSUInteger ticks;
}

+ (WSPowerManager *)sharedManager;
- (void)start;
- (void)stop;

@end
