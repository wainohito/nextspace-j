// WhiteGate.app: shows WhiteGate's state in the Dock and offers its modes
// and windows in the application menu.  whitegated (root) does the work;
// the windows are WhiteGate's own (whitegate --show PAGE).
#import <AppKit/AppKit.h>

@class WGShieldView;

@interface WGController : NSObject
{
  WGShieldView *shield;
  NSMenuItem *stateItem;
  NSDictionary *status;   // last GetStatus, nil: whitegated not running
  NSTimer *timer;
}
- (void)showApps:(id)sender;
@end
