#import <AppKit/AppKit.h>

@class TempView;

@interface AppController : NSObject
{
  NSWindow *window;
  TempView *view;
  NSTimer *timer;
  NSMenu *intervalMenu;
  int interval;     /* seconds */
}
@end
