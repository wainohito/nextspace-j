/* VideoView: a black area holding an X window of its own, which mpv draws
   into (--wid).  The X window follows the view: its place and size, and
   the NSWindow it is in (full screen moves the view to another window). */
#import <AppKit/AppKit.h>

@interface VideoView : NSView
{
  unsigned long xwindow;
  id controller;
}
- (void) setController: (id)c;
- (unsigned long) xWindow;
- (void) placeXWindow;
@end

/* the borderless window of full screen: takes the keyboard */
@interface FullScreenWindow : NSWindow
@end
