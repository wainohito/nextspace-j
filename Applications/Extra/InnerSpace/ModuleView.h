#include <AppKit/AppKit.h>

@interface ModuleView : NSView
{
}
// animation methods...
- (void) oneStep;
- (NSTimeInterval) animationDelayTime;
- (void) didLockFocus;

// inspector methods...
- (NSView *) inspector: (id)sender;
- (void) inspectorInstalled;
- (void) inspectorWillBeRemoved;

// window methods...
- (BOOL) useBufferedWindow;
- (BOOL) isBoringScreenSaver;
- (BOOL) ignoreMouseMovement;
- (NSString *) windowTitle;
- (BOOL) flushesItself;  // NEXTSPACE-J: sends what changed to the screen in oneStep

// notification methods..
- (void) willEnterScreenSaverMode;
- (void) enteredScreenSaverMode;
- (void) willExitScreenSaverMode;
@end
