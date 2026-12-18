/* All Rights reserved */

#include <AppKit/AppKit.h>

@interface SaverWindow : NSWindow
{
  id  target;
  SEL action;
  NSPoint firstPoint;   // where the pointer was when it first moved
  BOOL    hasFirstPoint;
}
- (void) setAction: (SEL)action forTarget: (id) target;
- (void) makeOmnipresent;
- (void) makeFullscreen:(BOOL) fullscreen_flag;
@end
