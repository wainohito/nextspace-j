/* TubeView: the search and its results (with thumbnails) on the left, the
   video (mpv in the window, VA-API) on the right */
#import <AppKit/AppKit.h>

@class VideoView, MPVClient;

@interface AppController : NSObject
{
  NSWindow *window;
  NSTextField *searchField;
  NSButton *searchButton;
  NSTableView *table;
  NSTextField *status;
  VideoView *video;
  NSButton *pauseButton;
  NSTextField *timeLabel;
  NSPopUpButton *quality;
  NSWindow *fullWindow;        /* full screen: the video's window */
  NSRect videoFrame;           /* its place in the main window */

  NSMutableArray *results;     /* dictionaries: id title channel duration url */
  NSMutableDictionary *thumbs; /* id -> NSImage */
  NSString *searchQuery;
  NSString *searchFile;
  NSTask *searchTask;
  NSTask *thumbTask;
  NSTask *updateTask;
  NSTask *player;
  MPVClient *mpv;
  NSString *socketPath;
  NSTimer *watcher;
  unsigned ticks;
}
- (void) search: (id)sender;
- (void) play: (id)sender;
- (void) stop: (id)sender;
- (void) togglePause: (id)sender;
- (void) seekBack: (id)sender;
- (void) seekForward: (id)sender;
- (void) toggleFullScreen: (id)sender;
- (void) exitFullScreen: (id)sender;
- (void) playURL: (NSString *)url title: (NSString *)title;
- (void) watchTasks;
- (void) updateYtDlp: (id)sender;
- (NSString *) managedYtDlp;
@end
