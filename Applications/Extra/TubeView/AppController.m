/* TubeView: search YouTube with yt-dlp, show the results with their
   thumbnails, and play them with mpv inside the window.  mpv decodes H.264
   on the GPU (VA-API, --hwdec=vaapi); the format asked for is H.264 (avc1)
   up to the chosen height, 30 fps first. */
#import "AppController.h"
#import "VideoView.h"
#import "MPVClient.h"

#undef _
#define _(s) NSLocalizedString(s, nil)

#define LIST_WIDTH 520
#define THUMB_W 120
#define THUMB_H 68

static NSString *findTool(NSString *name)
{
  NSArray *dirs = [NSArray arrayWithObjects:
                     [NSHomeDirectory() stringByAppendingPathComponent: @".local/bin"],
                     @"/usr/local/bin", @"/usr/bin", nil];
  NSFileManager *fm = [NSFileManager defaultManager];
  NSEnumerator *e = [dirs objectEnumerator];
  NSString *d;
  while ((d = [e nextObject]) != nil) {
    NSString *p = [d stringByAppendingPathComponent: name];
    if ([fm isExecutableFileAtPath: p])
      return p;
  }
  return nil;
}

static NSString *timeString(double t)
{
  long s = (long)t;
  if (s < 0)
    s = 0;
  if (s >= 3600)
    return [NSString stringWithFormat: @"%ld:%02ld:%02ld", s / 3600, (s / 60) % 60, s % 60];
  return [NSString stringWithFormat: @"%ld:%02ld", s / 60, s % 60];
}

static NSString *cacheDir(NSString *sub)
{
  NSString *d = [[NSHomeDirectory() stringByAppendingPathComponent: @".cache/TubeView"]
                  stringByAppendingPathComponent: sub];
  [[NSFileManager defaultManager] createDirectoryAtPath: d withIntermediateDirectories: YES
                                             attributes: nil error: NULL];
  return d;
}

@implementation AppController

/* ---- menu and window ---- */

- (void) makeMenu
{
  NSMenu *menu = [[NSMenu alloc] initWithTitle: @"TubeView"];
  NSMenu *info = [[NSMenu alloc] initWithTitle: _(@"Info")];
  NSMenu *edit = [[NSMenu alloc] initWithTitle: _(@"Edit")];
  NSMenu *vmenu = [[NSMenu alloc] initWithTitle: _(@"Video")];
  id <NSMenuItem> item;

  [info addItemWithTitle: _(@"Info Panel...")
                  action: @selector(orderFrontStandardInfoPanel:) keyEquivalent: @""];
  item = [menu addItemWithTitle: _(@"Info") action: NULL keyEquivalent: @""];
  [menu setSubmenu: info forItem: item];

  [edit addItemWithTitle: _(@"Cut") action: @selector(cut:) keyEquivalent: @"x"];
  [edit addItemWithTitle: _(@"Copy") action: @selector(copy:) keyEquivalent: @"c"];
  [edit addItemWithTitle: _(@"Paste") action: @selector(paste:) keyEquivalent: @"v"];
  [edit addItemWithTitle: _(@"Select All") action: @selector(selectAll:) keyEquivalent: @"a"];
  item = [menu addItemWithTitle: _(@"Edit") action: NULL keyEquivalent: @""];
  [menu setSubmenu: edit forItem: item];

  [[vmenu addItemWithTitle: _(@"Search") action: @selector(search:) keyEquivalent: @"f"] setTarget: self];
  [[vmenu addItemWithTitle: _(@"Play") action: @selector(play:) keyEquivalent: @"p"] setTarget: self];
  [[vmenu addItemWithTitle: _(@"Pause / Resume") action: @selector(togglePause:) keyEquivalent: @"k"] setTarget: self];
  [[vmenu addItemWithTitle: _(@"Back 10 s") action: @selector(seekBack:) keyEquivalent: @"j"] setTarget: self];
  [[vmenu addItemWithTitle: _(@"Forward 10 s") action: @selector(seekForward:) keyEquivalent: @"l"] setTarget: self];
  [[vmenu addItemWithTitle: _(@"Full Screen") action: @selector(toggleFullScreen:) keyEquivalent: @"F"] setTarget: self];
  [[vmenu addItemWithTitle: _(@"Stop") action: @selector(stop:) keyEquivalent: @"."] setTarget: self];
  [[vmenu addItemWithTitle: _(@"Update yt-dlp") action: @selector(updateYtDlp:) keyEquivalent: @""] setTarget: self];
  item = [menu addItemWithTitle: _(@"Video") action: NULL keyEquivalent: @""];
  [menu setSubmenu: vmenu forItem: item];

  [menu addItemWithTitle: _(@"Hide") action: @selector(hide:) keyEquivalent: @"h"];
  [menu addItemWithTitle: _(@"Quit") action: @selector(terminate:) keyEquivalent: @"q"];
  [NSApp setMainMenu: menu];
}

- (NSButton *) button: (NSString *)title frame: (NSRect)f action: (SEL)a in: (NSView *)v
{
  NSButton *b = [[[NSButton alloc] initWithFrame: f] autorelease];
  [b setTitle: title];
  [b setTarget: self];
  [b setAction: a];
  [b setAutoresizingMask: NSViewMaxXMargin | NSViewMaxYMargin];
  [v addSubview: b];
  return b;
}

- (NSTextField *) label: (NSRect)f in: (NSView *)v
{
  NSTextField *l = [[NSTextField alloc] initWithFrame: f];
  [l setEditable: NO];
  [l setSelectable: NO];
  [l setBordered: NO];
  [l setBezeled: NO];
  [l setDrawsBackground: NO];
  [v addSubview: l];
  return l;
}

- (void) makeWindow
{
  NSRect screen = [[NSScreen mainScreen] visibleFrame];
  float W = MIN(1500, screen.size.width - 100), H = MIN(660, screen.size.height - 80);
  NSRect frame = NSMakeRect(screen.origin.x + 20, screen.origin.y + screen.size.height - H - 50, W, H);
  NSView *v;
  NSScrollView *sv;
  NSTableColumn *c;
  NSTextFieldCell *infoCell;
  NSImageCell *imageCell;
  float x;

  window = [[NSWindow alloc] initWithContentRect: frame
                                       styleMask: NSTitledWindowMask | NSClosableWindowMask
                                                | NSMiniaturizableWindowMask | NSResizableWindowMask
                                         backing: NSBackingStoreBuffered
                                           defer: NO];
  [window setTitle: @"TubeView"];
  [window setMinSize: NSMakeSize(900, 420)];
  [window setFrameAutosaveName: @"TubeView2"];
  v = [window contentView];
  W = [v bounds].size.width;
  H = [v bounds].size.height;

  /* left: the search and the list */
  searchField = [[NSTextField alloc] initWithFrame: NSMakeRect(8, H - 34, LIST_WIDTH - 96, 24)];
  [searchField setAutoresizingMask: NSViewMinYMargin];
  [searchField setTarget: self];
  [searchField setAction: @selector(search:)];
  [v addSubview: searchField];
  searchButton = [[self button: _(@"Search") frame: NSMakeRect(LIST_WIDTH - 82, H - 36, 82, 28)
                        action: @selector(search:) in: v] retain];
  [searchButton setAutoresizingMask: NSViewMinYMargin];

  sv = [[NSScrollView alloc] initWithFrame: NSMakeRect(8, 40, LIST_WIDTH, H - 84)];
  [sv setHasVerticalScroller: YES];
  [sv setBorderType: NSBezelBorder];
  [sv setAutoresizingMask: NSViewHeightSizable];
  table = [[NSTableView alloc] initWithFrame: [[sv contentView] bounds]];
  [table setRowHeight: THUMB_H + 4];
  [table setHeaderView: nil];
  [table setCornerView: nil];

  c = [[[NSTableColumn alloc] initWithIdentifier: @"thumb"] autorelease];
  imageCell = [[[NSImageCell alloc] init] autorelease];
  [imageCell setImageScaling: NSScaleProportionally];
  [c setDataCell: imageCell];
  [c setWidth: THUMB_W + 4];
  [c setMinWidth: THUMB_W + 4];
  [c setMaxWidth: THUMB_W + 4];
  [c setEditable: NO];
  [table addTableColumn: c];

  c = [[[NSTableColumn alloc] initWithIdentifier: @"info"] autorelease];
  infoCell = [[[NSTextFieldCell alloc] init] autorelease];
  [infoCell setWraps: YES];
  [infoCell setEditable: NO];
  [c setDataCell: infoCell];
  [c setWidth: LIST_WIDTH - THUMB_W - 30];
  [c setEditable: NO];
  [table addTableColumn: c];

  [table setDataSource: self];
  [table setDelegate: self];
  [table setTarget: self];
  [table setDoubleAction: @selector(play:)];
  [table setAllowsMultipleSelection: NO];
  [table setAutoresizesAllColumnsToFit: NO];
  [sv setDocumentView: table];
  [v addSubview: sv];
  [sv release];

  status = [self label: NSMakeRect(8, 10, LIST_WIDTH, 20) in: v];
  [status setAutoresizingMask: NSViewMaxYMargin];

  /* right: the video and its controls */
  x = LIST_WIDTH + 16;
  video = [[VideoView alloc] initWithFrame: NSMakeRect(x, 44, W - x - 8, H - 52)];
  [video setController: self];
  [video setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  [v addSubview: video];

  pauseButton = [[self button: _(@"Pause") frame: NSMakeRect(x, 8, 96, 28)
                       action: @selector(togglePause:) in: v] retain];
  [self button: _(@"-10 s") frame: NSMakeRect(x + 100, 8, 64, 28) action: @selector(seekBack:) in: v];
  [self button: _(@"+10 s") frame: NSMakeRect(x + 168, 8, 64, 28) action: @selector(seekForward:) in: v];
  [self button: _(@"Full Screen") frame: NSMakeRect(x + 236, 8, 90, 28)
        action: @selector(toggleFullScreen:) in: v];
  [self button: _(@"Stop") frame: NSMakeRect(x + 330, 8, 64, 28) action: @selector(stop:) in: v];
  timeLabel = [self label: NSMakeRect(x + 402, 12, 140, 20) in: v];
  [timeLabel setAutoresizingMask: NSViewMaxXMargin | NSViewMaxYMargin];

  quality = [[NSPopUpButton alloc] initWithFrame: NSMakeRect(W - 108, 8, 100, 26) pullsDown: NO];
  [quality addItemsWithTitles: [NSArray arrayWithObjects: @"360p", @"480p", @"720p", nil]];
  [[quality itemAtIndex: 0] setTag: 360];
  [[quality itemAtIndex: 1] setTag: 480];
  [[quality itemAtIndex: 2] setTag: 720];
  {
    NSInteger h = [[NSUserDefaults standardUserDefaults] integerForKey: @"MaxHeight"];
    [quality selectItemAtIndex: h == 360 ? 0 : h == 480 ? 1 : 2];
  }
  [quality setAutoresizingMask: NSViewMinXMargin | NSViewMaxYMargin];
  [v addSubview: quality];

  [window setInitialFirstResponder: searchField];
  [window makeKeyAndOrderFront: self];
  [window makeFirstResponder: searchField];
}

- (void) setStatus: (NSString *)s
{
  [status setStringValue: s ? s : @""];
}

- (void) applicationDidFinishLaunching: (NSNotification *)n
{
  results = [NSMutableArray new];
  thumbs = [NSMutableDictionary new];
  socketPath = [[NSTemporaryDirectory() stringByAppendingPathComponent:
                  [NSString stringWithFormat: @"TubeView-%d.sock",
                            [[NSProcessInfo processInfo] processIdentifier]]] retain];
  [self makeMenu];
  [self makeWindow];
  if (findTool(@"yt-dlp") == nil)
    [self setStatus: _(@"yt-dlp is not installed.")];
  else if (findTool(@"mpv") == nil)
    [self setStatus: _(@"mpv is not installed.")];
  else
    [self setStatus: _(@"Type words to search, or paste a video URL.")];
  /* the newest yt-dlp in ~/.local/bin, again every week (YouTube changes
     often; Debian's is too old): defaults write TubeView UpdateYtDlp NO
     to leave it */
  {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSDate *m = [[[NSFileManager defaultManager] fileAttributesAtPath: [self managedYtDlp]
                                                          traverseLink: YES] fileModificationDate];
    if (([ud objectForKey: @"UpdateYtDlp"] == nil || [ud boolForKey: @"UpdateYtDlp"])
        && (m == nil || [m timeIntervalSinceNow] < -7 * 24 * 3600))
      [self updateYtDlp: nil];
  }
  /* TubeView -Search WORDS: search at once */
  {
    NSString *q = [[NSUserDefaults standardUserDefaults] stringForKey: @"Search"];
    if ([q length] > 0) {
      [searchField setStringValue: q];
      [self search: nil];
    }
  }
}

- (BOOL) applicationShouldTerminateAfterLastWindowClosed: (id)sender
{
  return YES;
}

- (void) applicationWillTerminate: (NSNotification *)n
{
  if ([player isRunning])
    [player terminate];
  if ([searchTask isRunning])
    [searchTask terminate];
  if ([thumbTask isRunning])
    [thumbTask terminate];
  if ([updateTask isRunning])
    [updateTask terminate];
  [[NSFileManager defaultManager] removeFileAtPath: socketPath handler: nil];
}

/* ---- yt-dlp: the release from GitHub into ~/.local/bin ---- */

- (NSString *) managedYtDlp
{
  return [NSHomeDirectory() stringByAppendingPathComponent: @".local/bin/yt-dlp"];
}

- (void) updateYtDlp: (id)sender
{
  NSString *curl = findTool(@"curl"), *p = [self managedYtDlp];

  if (updateTask != nil)
    return;
  if (curl == nil) {
    [self setStatus: _(@"curl is not installed.")];
    return;
  }
  [[NSFileManager defaultManager] createDirectoryAtPath: [p stringByDeletingLastPathComponent]
                            withIntermediateDirectories: YES attributes: nil error: NULL];
  updateTask = [NSTask new];
  [updateTask setLaunchPath: @"/bin/sh"];
  /* into a new file, used only once it runs */
  [updateTask setArguments: [NSArray arrayWithObjects: @"-c",
    @"\"$1\" -fsSL --max-time 300 -o \"$2.new\" \"$3\" && chmod 755 \"$2.new\" "
    @"&& \"$2.new\" --version >/dev/null && mv -f \"$2.new\" \"$2\"; r=$?; rm -f \"$2.new\"; exit $r",
    @"sh", curl, p, @"https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp", nil]];
  [updateTask setStandardInput: [NSFileHandle fileHandleWithNullDevice]];
  [updateTask setStandardOutput: [NSFileHandle fileHandleWithNullDevice]];
  [updateTask setStandardError: [NSFileHandle fileHandleWithNullDevice]];
  [self setStatus: _(@"Updating yt-dlp...")];
  [updateTask launch];
  [self watchTasks];
}

- (void) updateFinished
{
  int rc = [updateTask terminationStatus];
  [updateTask release];
  updateTask = nil;
  if (searchTask == nil && player == nil)
    [self setStatus: rc == 0 ? _(@"yt-dlp is up to date.") : _(@"yt-dlp could not be updated.")];
}

/* ---- the tasks: yt-dlp, curl and mpv, looked after by a timer ---- */

- (void) watchTasks
{
  if (watcher == nil) {
    NSRunLoop *rl = [NSRunLoop currentRunLoop];
    watcher = [[NSTimer timerWithTimeInterval: 0.3 target: self selector: @selector(checkTasks:)
                                     userInfo: nil repeats: YES] retain];
    [rl addTimer: watcher forMode: NSDefaultRunLoopMode];
    [rl addTimer: watcher forMode: NSModalPanelRunLoopMode];
    [rl addTimer: watcher forMode: NSEventTrackingRunLoopMode];
  }
}

- (void) checkTasks: (NSTimer *)t
{
  ticks++;
  if (searchTask != nil && ![searchTask isRunning])
    [self searchFinished];
  if (thumbTask != nil && ![thumbTask isRunning])
    [self thumbsFinished];
  if (updateTask != nil && ![updateTask isRunning])
    [self updateFinished];
  if (player != nil && ![player isRunning])
    [self playerFinished];
  else if (player != nil && ticks % 3 == 0)
    [self updateTime];
  if (searchTask == nil && thumbTask == nil && updateTask == nil && player == nil) {
    [watcher invalidate];
    [watcher release];
    watcher = nil;
  }
}

/* ---- search ---- */

- (void) search: (id)sender
{
  NSString *q = [[searchField stringValue]
                  stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  NSString *ytdlp = findTool(@"yt-dlp");

  if ([q length] == 0 || ytdlp == nil)
    return;
  /* a URL: play it */
  if ([q hasPrefix: @"http://"] || [q hasPrefix: @"https://"]) {
    [self playURL: q title: q];
    return;
  }
  /* Return in the field also reaches the default button (Play), which
     searches when nothing is selected: the same search once */
  if (searchTask != nil && [q isEqualToString: searchQuery])
    return;
  ASSIGN(searchQuery, q);
  if ([searchTask isRunning])
    [searchTask terminate];
  [searchTask release];
  {
    NSString *name = [NSString stringWithFormat: @"TubeView-%d.json",
                               [[NSProcessInfo processInfo] processIdentifier]];
    ASSIGN(searchFile, [NSTemporaryDirectory() stringByAppendingPathComponent: name]);
  }
  [[NSFileManager defaultManager] createFileAtPath: searchFile contents: nil attributes: nil];
  searchTask = [NSTask new];
  [searchTask setLaunchPath: ytdlp];
  [searchTask setArguments: [NSArray arrayWithObjects:
                               @"--flat-playlist", @"-J", @"--no-warnings",
                               [NSString stringWithFormat: @"ytsearch30:%@", q], nil]];
  [searchTask setStandardInput: [NSFileHandle fileHandleWithNullDevice]];
  [searchTask setStandardOutput: [NSFileHandle fileHandleForWritingAtPath: searchFile]];
  [searchTask setStandardError: [NSFileHandle fileHandleWithNullDevice]];
  [searchButton setEnabled: NO];
  [self setStatus: [NSString stringWithFormat: _(@"Searching for \"%@\"..."), q]];
  [searchTask launch];
  [self watchTasks];
}

- (NSString *) thumbPath: (NSString *)ident
{
  return [cacheDir(@"thumbs") stringByAppendingPathComponent:
            [ident stringByAppendingPathExtension: @"jpg"]];
}

- (void) loadThumb: (NSString *)ident
{
  NSString *p = [self thumbPath: ident];
  NSImage *img;

  if ([thumbs objectForKey: ident] != nil)
    return;
  if ([[[[NSFileManager defaultManager] fileAttributesAtPath: p traverseLink: YES]
         objectForKey: NSFileSize] unsignedLongValue] == 0)
    return;
  img = [[[NSImage alloc] initWithContentsOfFile: p] autorelease];
  if (img == nil)
    return;
  [img setScalesWhenResized: YES];
  [img setSize: NSMakeSize(THUMB_W, THUMB_H)];
  [thumbs setObject: img forKey: ident];
}

- (void) searchFinished
{
  NSData *data = [NSData dataWithContentsOfFile: searchFile];
  id json = nil;
  NSArray *entries;
  NSEnumerator *e;
  NSDictionary *d;
  NSMutableArray *args;

  [searchTask release];
  searchTask = nil;
  [[NSFileManager defaultManager] removeFileAtPath: searchFile handler: nil];
  [searchButton setEnabled: YES];
  if ([data length] > 0)
    json = [NSJSONSerialization JSONObjectWithData: data options: 0 error: NULL];
  entries = [json isKindOfClass: [NSDictionary class]] ? [json objectForKey: @"entries"] : nil;
  if (![entries isKindOfClass: [NSArray class]]) {
    [self setStatus: _(@"Search failed (network, or yt-dlp too old?).")];
    return;
  }
  [results removeAllObjects];
  e = [entries objectEnumerator];
  while ((d = [e nextObject]) != nil) {
    NSString *ident = [d objectForKey: @"id"], *url = [d objectForKey: @"url"];
    id channel = [d objectForKey: @"channel"], title = [d objectForKey: @"title"];
    id dur = [d objectForKey: @"duration"];
    if (![ident isKindOfClass: [NSString class]])
      continue;
    /* channels and playlists in the results: skip */
    if ([url isKindOfClass: [NSString class]] && [url rangeOfString: @"watch?v="].location == NSNotFound
        && [url rangeOfString: @"/shorts/"].location == NSNotFound)
      continue;
    if (![channel isKindOfClass: [NSString class]])
      channel = [d objectForKey: @"uploader"];
    [results addObject: [NSDictionary dictionaryWithObjectsAndKeys:
      ident, @"id",
      [title isKindOfClass: [NSString class]] ? title : ident, @"title",
      [channel isKindOfClass: [NSString class]] ? channel : @"", @"channel",
      [dur isKindOfClass: [NSNumber class]] ? timeString([dur doubleValue]) : @"", @"duration",
      [NSString stringWithFormat: @"https://www.youtube.com/watch?v=%@", ident], @"url",
      nil]];
  }
  /* the thumbnails: those not yet in the cache, all at once with curl */
  args = [NSMutableArray arrayWithObjects: @"-s", @"-L", @"--max-time", @"30",
                         @"--parallel", @"--parallel-max", @"6", nil];
  e = [results objectEnumerator];
  while ((d = [e nextObject]) != nil) {
    NSString *ident = [d objectForKey: @"id"];
    [self loadThumb: ident];
    if ([thumbs objectForKey: ident] == nil) {
      [args addObject: [NSString stringWithFormat: @"https://i.ytimg.com/vi/%@/mqdefault.jpg", ident]];
      [args addObject: @"-o"];
      [args addObject: [self thumbPath: ident]];
    }
  }
  if ([args count] > 7 && findTool(@"curl") != nil && thumbTask == nil) {
    thumbTask = [NSTask new];
    [thumbTask setLaunchPath: findTool(@"curl")];
    [thumbTask setArguments: args];
    [thumbTask setStandardInput: [NSFileHandle fileHandleWithNullDevice]];
    [thumbTask setStandardOutput: [NSFileHandle fileHandleWithNullDevice]];
    [thumbTask setStandardError: [NSFileHandle fileHandleWithNullDevice]];
    [thumbTask launch];
    [self watchTasks];
  }
  [table reloadData];
  if ([results count] > 0) {
    [table selectRow: 0 byExtendingSelection: NO];
    [table scrollRowToVisible: 0];
    [window makeFirstResponder: table];
  }
  [self setStatus: [NSString stringWithFormat: _(@"%lu videos. Double-click or Return plays."),
                             (unsigned long)[results count]]];
}

- (void) thumbsFinished
{
  NSEnumerator *e = [results objectEnumerator];
  NSDictionary *d;

  [thumbTask release];
  thumbTask = nil;
  while ((d = [e nextObject]) != nil)
    [self loadThumb: [d objectForKey: @"id"]];
  [table reloadData];
}

/* ---- the list ---- */

- (NSInteger) numberOfRowsInTableView: (NSTableView *)tv
{
  return [results count];
}

- (id) tableView: (NSTableView *)tv objectValueForTableColumn: (NSTableColumn *)c row: (NSInteger)row
{
  NSDictionary *d;
  NSMutableAttributedString *s;
  NSString *sub;

  if (row < 0 || row >= (NSInteger)[results count])
    return nil;
  d = [results objectAtIndex: row];
  if ([[c identifier] isEqual: @"thumb"])
    return [thumbs objectForKey: [d objectForKey: @"id"]];
  /* the title, and under it the channel and the length */
  s = [[[NSMutableAttributedString alloc] initWithString: [d objectForKey: @"title"]
          attributes: [NSDictionary dictionaryWithObject: [NSFont boldSystemFontOfSize: 12]
                                                  forKey: NSFontAttributeName]] autorelease];
  sub = [NSString stringWithFormat: @"\n%@  %@", [d objectForKey: @"channel"],
                  [d objectForKey: @"duration"]];
  [s appendAttributedString: [[[NSAttributedString alloc] initWithString: sub
          attributes: [NSDictionary dictionaryWithObjectsAndKeys:
                         [NSFont systemFontOfSize: 11], NSFontAttributeName,
                         [NSColor darkGrayColor], NSForegroundColorAttributeName, nil]] autorelease]];
  return s;
}

/* ---- play ---- */

- (NSString *) formatForHeight: (NSInteger)h
{
  /* H.264 (the GPU decodes it), at most h lines, 30 fps first; AAC sound */
  return [NSString stringWithFormat:
    @"bv*[vcodec^=avc1][height<=%ld][fps<=30]+ba[ext=m4a]/"
    @"bv*[vcodec^=avc1][height<=%ld]+ba[ext=m4a]/"
    @"b[vcodec^=avc1][height<=%ld]/b[height<=%ld]", (long)h, (long)h, (long)h, (long)h];
}

- (void) stopPlayer
{
  if (player == nil)
    return;
  if ([player isRunning]) {
    [player terminate];
    [player waitUntilExit];
  }
  [player release];
  player = nil;
  [mpv close];
}

- (void) playURL: (NSString *)url title: (NSString *)title
{
  NSString *mpvPath = findTool(@"mpv"), *ytdlp = findTool(@"yt-dlp");
  NSInteger h = [[quality selectedItem] tag];
  NSMutableArray *args;
  NSString *dir = cacheDir(@""), *log = [dir stringByAppendingPathComponent: @"mpv.log"];
  NSFileHandle *fh;

  if (mpvPath == nil || ytdlp == nil || [video xWindow] == 0)
    return;
  [[NSUserDefaults standardUserDefaults] setInteger: h forKey: @"MaxHeight"];
  [self stopPlayer];
  [[NSFileManager defaultManager] removeFileAtPath: socketPath handler: nil];
  args = [NSMutableArray arrayWithObjects:
            @"--no-config", @"--hwdec=vaapi", @"--force-window=immediate",
            @"--keep-open=no", @"--osd-level=1",
            [NSString stringWithFormat: @"--wid=%lu", [video xWindow]],
            @"--input-cursor=no", @"--input-vo-keyboard=no", @"--cursor-autohide=no",
            [NSString stringWithFormat: @"--input-ipc-server=%@", socketPath],
            [NSString stringWithFormat: @"--script-opts=ytdl_hook-ytdl_path=%@", ytdlp],
            [NSString stringWithFormat: @"--ytdl-format=%@", [self formatForHeight: h]],
            url, nil];
  player = [NSTask new];
  [player setLaunchPath: mpvPath];
  [player setArguments: args];
  [player setStandardInput: [NSFileHandle fileHandleWithNullDevice]];
  /* mpv's messages: ~/.cache/TubeView/mpv.log (the last video's) */
  [[NSFileManager defaultManager] createFileAtPath: log contents: nil attributes: nil];
  fh = [NSFileHandle fileHandleForWritingAtPath: log];
  [player setStandardOutput: fh ? fh : [NSFileHandle fileHandleWithNullDevice]];
  [player setStandardError: fh ? fh : [NSFileHandle fileHandleWithNullDevice]];
  if (mpv == nil)
    mpv = [[MPVClient alloc] initWithPath: socketPath];
  [window setTitle: [NSString stringWithFormat: @"TubeView - %@", title]];
  [pauseButton setTitle: _(@"Pause")];
  [timeLabel setStringValue: _(@"Loading...")];
  [self setStatus: [NSString stringWithFormat: _(@"Playing: %@"), title]];
  [player launch];
  [self watchTasks];
}

- (void) play: (id)sender
{
  NSInteger row = [table selectedRow];
  NSDictionary *d;

  if (row < 0 || row >= (NSInteger)[results count]) {
    [self search: sender];
    return;
  }
  d = [results objectAtIndex: row];
  [self playURL: [d objectForKey: @"url"] title: [d objectForKey: @"title"]];
}

- (void) playerFinished
{
  int rc = [player terminationStatus];

  [player release];
  player = nil;
  [mpv close];
  [self exitFullScreen: nil];
  [window setTitle: @"TubeView"];
  [timeLabel setStringValue: @""];
  [pauseButton setTitle: _(@"Pause")];
  [self setStatus: rc == 0 || rc == 4 ? _(@"Stopped.") : _(@"mpv could not play the video.")];
  [video setNeedsDisplay: YES];
}

- (void) updateTime
{
  id pos = [mpv command: [NSArray arrayWithObjects: @"get_property", @"time-pos", nil]];
  id dur = [mpv command: [NSArray arrayWithObjects: @"get_property", @"duration", nil]];
  id paused = [mpv command: [NSArray arrayWithObjects: @"get_property", @"pause", nil]];

  if ([pos isKindOfClass: [NSNumber class]])
    [timeLabel setStringValue: [NSString stringWithFormat: @"%@ / %@", timeString([pos doubleValue]),
                                         [dur isKindOfClass: [NSNumber class]] ? timeString([dur doubleValue]) : @"?"]];
  if ([paused isKindOfClass: [NSNumber class]])
    [pauseButton setTitle: [paused boolValue] ? _(@"Resume") : _(@"Pause")];
}

- (void) stop: (id)sender
{
  if ([player isRunning])
    [player terminate];
}

- (void) togglePause: (id)sender
{
  if (player == nil)
    return;
  [mpv command: [NSArray arrayWithObjects: @"cycle", @"pause", nil]];
  [self updateTime];
}

- (void) seekBack: (id)sender
{
  [mpv command: [NSArray arrayWithObjects: @"seek", [NSNumber numberWithInt: -10], nil]];
  [self updateTime];
}

- (void) seekForward: (id)sender
{
  [mpv command: [NSArray arrayWithObjects: @"seek", [NSNumber numberWithInt: 10], nil]];
  [self updateTime];
}

/* ---- full screen: the video view in a borderless window over the screen ---- */

- (void) toggleFullScreen: (id)sender
{
  NSRect sf;

  if (fullWindow != nil) {
    [self exitFullScreen: sender];
    return;
  }
  sf = [[NSScreen mainScreen] frame];
  fullWindow = [[FullScreenWindow alloc] initWithContentRect: sf
                                                   styleMask: NSBorderlessWindowMask
                                                     backing: NSBackingStoreBuffered
                                                       defer: NO];
  [fullWindow setLevel: NSScreenSaverWindowLevel];
  [fullWindow setBackgroundColor: [NSColor blackColor]];
  [fullWindow setReleasedWhenClosed: NO];
  [fullWindow orderFront: self];
  videoFrame = [video frame];
  [video retain];
  [video removeFromSuperview];
  [video setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  [video setFrame: [[fullWindow contentView] bounds]];
  [[fullWindow contentView] addSubview: video];
  [video release];
  [fullWindow makeKeyAndOrderFront: self];
  [fullWindow makeFirstResponder: video];
  [video placeXWindow];
}

- (void) exitFullScreen: (id)sender
{
  if (fullWindow == nil)
    return;
  [video retain];
  [video removeFromSuperview];
  [video setFrame: videoFrame];
  [[window contentView] addSubview: video];
  [video release];
  [video placeXWindow];
  [fullWindow orderOut: self];
  [fullWindow release];
  fullWindow = nil;
  [window makeKeyAndOrderFront: self];
  [window makeFirstResponder: video];
}

@end
