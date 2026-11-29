/*
  NEXTSPACE-J System Update in Workspace:
  - Info > System Update... opens SystemUpdate.app;
  - Workspace's icon (top of the Dock) shows a red badge with the number of
    updates waiting.  They are looked up a minute after login and every 6
    hours (the root helper refreshes apt's lists: sudo -n, no password for
    the sudo group), and again when SystemUpdate.app has changed something.
*/

#import <AppKit/AppKit.h>
#import "Controller.h"

#define HELPER @"/usr/NextSpace/bin/nextspace-update-helper"
#define CHECK @"/usr/NextSpace/bin/nextspace-update-check"
#define SYSTEM_UPDATE_APP @"/Applications/SystemUpdate.app"
#define CHANGED @"NXSystemUpdateDidChange"

//---------------------------------------------------------------- badge
// A red disc with the number of updates, top right of Workspace's icon
@interface WSUpdateBadge : NSView
{
  NSString *text;
}
- (void)setCount:(NSUInteger)count;
@end

@implementation WSUpdateBadge
- (void)dealloc
{
  [text release];
  [super dealloc];
}
- (void)setCount:(NSUInteger)count
{
  NSString *t = count > 99 ? @"99+" : [NSString stringWithFormat:@"%lu", (unsigned long)count];
  [text release];
  text = [t retain];
  [self setHidden:(count == 0)];
  [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)r
{
  NSRect b = NSInsetRect([self bounds], 1, 1);
  NSBezierPath *disc = [NSBezierPath bezierPathWithOvalInRect:b];
  [[NSColor colorWithCalibratedRed:0.85 green:0.15 blue:0.12 alpha:1] set];
  [disc fill];
  [[NSColor whiteColor] set];
  [disc setLineWidth:1.0];
  [disc stroke];
  NSDictionary *a = @{
    NSFontAttributeName : [NSFont boldSystemFontOfSize:9],
    NSForegroundColorAttributeName : [NSColor whiteColor]
  };
  NSSize s = [text sizeWithAttributes:a];
  [text drawAtPoint:NSMakePoint(NSMidX(b) - s.width / 2, NSMidY(b) - s.height / 2)
     withAttributes:a];
}
// Clicks go to the icon (the Workspace menu, dragging...)
- (NSView *)hitTest:(NSPoint)p
{
  return nil;
}
@end

static WSUpdateBadge *updateBadge = nil;
static NSTask *checkTask = nil;

@implementation Controller (SystemUpdate)

- (void)setupSystemUpdate
{
  if (![[NSFileManager defaultManager] isExecutableFileAtPath:CHECK]) {
    return;  // not installed (install.sh without the system stage)
  }

  // Info > System Update..., after Info Panel...
  for (NSMenuItem *item in [[NSApp mainMenu] itemArray]) {
    NSMenu *sub = [item submenu];
    NSInteger i = sub ? [sub indexOfItemWithTarget:self andAction:@selector(showInfoPanel:)] : -1;
    if (sub && i < 0) {
      // the Info menu's items may have no explicit target (first responder)
      for (NSInteger k = 0; k < [sub numberOfItems]; k++) {
        if ([[sub itemAtIndex:k] action] == @selector(showInfoPanel:)) {
          i = k;
          break;
        }
      }
    }
    if (i >= 0) {
      NSMenuItem *u = [[[NSMenuItem alloc] initWithTitle:_(@"System Update...")
                                                  action:@selector(showSystemUpdate:)
                                           keyEquivalent:@""] autorelease];
      [u setTarget:self];
      [sub insertItem:u atIndex:i + 1];
      break;
    }
  }

  updateBadge = [[WSUpdateBadge alloc] initWithFrame:NSMakeRect(44, 44, 18, 18)];
  [updateBadge setHidden:YES];
  [[[NSApp iconWindow] contentView] addSubview:updateBadge];

  [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                      selector:@selector(systemUpdateChanged:)
                                                          name:CHANGED
                                                        object:nil];
  [self performSelector:@selector(checkSystemUpdates:) withObject:@YES afterDelay:60];
  [NSTimer scheduledTimerWithTimeInterval:6 * 60 * 60
                                   target:self
                                 selector:@selector(systemUpdateTimer:)
                                 userInfo:nil
                                  repeats:YES];
}

- (void)showSystemUpdate:(id)sender
{
  if (![[NSFileManager defaultManager] fileExistsAtPath:SYSTEM_UPDATE_APP]) {
    NSRunAlertPanel(_(@"System Update"), _(@"%@ is not installed."), _(@"OK"), nil, nil,
                    SYSTEM_UPDATE_APP);
    return;
  }
  [[NSWorkspace sharedWorkspace] launchApplication:SYSTEM_UPDATE_APP];
}

- (void)systemUpdateTimer:(NSTimer *)t
{
  [self checkSystemUpdates:@YES];
}

- (void)systemUpdateChanged:(NSNotification *)n
{
  [self checkSystemUpdates:@NO];
}

// Counts the updates in the background (refreshing apt's lists first when
// asked), then shows the count on the badge.
- (void)checkSystemUpdates:(NSNumber *)refresh
{
  if (checkTask != nil) {
    return;
  }
  NSString *script = [refresh boolValue]
                         ? [NSString stringWithFormat:@"sudo -n %@ refresh >/dev/null 2>&1; %@", HELPER, CHECK]
                         : CHECK;
  NSPipe *pipe = [NSPipe pipe];
  checkTask = [NSTask new];
  [checkTask setLaunchPath:@"/bin/sh"];
  [checkTask setArguments:@[ @"-c", script ]];
  [checkTask setStandardOutput:pipe];
  [checkTask setStandardError:[NSFileHandle fileHandleWithNullDevice]];
  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(systemUpdatesCounted:)
                                               name:NSFileHandleReadToEndOfFileCompletionNotification
                                             object:[pipe fileHandleForReading]];
  [[pipe fileHandleForReading] readToEndOfFileInBackgroundAndNotify];
  [checkTask launch];
}

- (void)systemUpdatesCounted:(NSNotification *)n
{
  NSData *d = [[n userInfo] objectForKey:NSFileHandleNotificationDataItem];
  NSString *s = [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease];
  NSUInteger count = 0;

  [[NSNotificationCenter defaultCenter] removeObserver:self
                                                  name:NSFileHandleReadToEndOfFileCompletionNotification
                                                object:[n object]];
  for (NSString *line in [s componentsSeparatedByString:@"\n"]) {
    if ([line hasPrefix:@"nextspace "] || [line hasPrefix:@"debian "]) {
      count++;
    }
  }
  [updateBadge setCount:count];
  [checkTask waitUntilExit];
  [checkTask release];
  checkTask = nil;
}

@end
