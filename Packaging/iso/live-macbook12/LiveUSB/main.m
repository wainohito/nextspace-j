/*
 * LiveUSB.app: the window of the MacBook 12-inch live USB memory, opened at
 * its login.  Checks the hardware (macbook12-check), plays a sound, starts
 * the installer.
 */
#import <AppKit/AppKit.h>

static NSString *const kIntro =
  @"USB メモリから NEXTSPACE-J が動いています。内蔵のディスクには何も書いていません。\n\n"
  @"1. 「動作確認」を押すと、このMacBookの各部が動いているかを調べ、記録を"
  @"USBメモリの NSJ-REPORT に保存します。\n"
  @"2. 「音を鳴らす」でスピーカーを確かめます。2015年モデルは、一度電源を切って"
  @"から起動しないと音が出ないことがあります。\n"
  @"3. Wi-Fi と Bluetooth は、Dock の下のほうにあるトレイのアイコンからつなぎます。\n"
  @"4. 気に入ったら「インストール...」で内蔵のディスクに入れられます。\n\n"
  @"ユーザー名とパスワードは、どちらも live です。電源を切ると、ここで変えた設定や"
  @"ファイルは消えます。\n";

@interface Controller : NSObject <NSApplicationDelegate>
{
  NSWindow *window;
  NSTextView *text;
  NSButton *checkButton, *soundButton, *installButton;
  NSTask *check;
}
@end

@implementation Controller

- (NSButton *)button:(NSString *)title x:(CGFloat)x width:(CGFloat)w action:(SEL)action
{
  NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(x, 12, w, 28)];
  [b setTitle:title];
  [b setTarget:self];
  [b setAction:action];
  [[window contentView] addSubview:b];
  return b;
}

- (void)applicationWillFinishLaunching:(NSNotification *)n
{
  NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Live USB"];
  [menu addItemWithTitle:@"動作確認" action:@selector(check:) keyEquivalent:@"k"];
  [menu addItemWithTitle:@"音を鳴らす" action:@selector(sound:) keyEquivalent:@""];
  [menu addItemWithTitle:@"インストール..." action:@selector(install:) keyEquivalent:@""];
  [menu addItemWithTitle:@"隠す" action:@selector(hide:) keyEquivalent:@"h"];
  [menu addItemWithTitle:@"終了" action:@selector(terminate:) keyEquivalent:@"q"];
  [NSApp setMainMenu:menu];

  window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 560, 420)
                                       styleMask:NSTitledWindowMask | NSMiniaturizableWindowMask |
                                                 NSResizableWindowMask | NSClosableWindowMask
                                         backing:NSBackingStoreBuffered
                                           defer:YES];
  [window setTitle:@"NEXTSPACE-J Live USB（MacBook 12インチ）"];
  [window setReleasedWhenClosed:NO];
  [window setDelegate:self];
  [window setMinSize:NSMakeSize(480, 260)];

  NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(12, 52, 536, 356)];
  [sv setHasVerticalScroller:YES];
  [sv setBorderType:NSBezelBorder];
  [sv setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, [sv contentSize].width,
                                                      [sv contentSize].height)];
  [text setEditable:NO];
  [text setRichText:NO];
  [text setFont:[NSFont userFontOfSize:13]];
  [text setTextContainerInset:NSMakeSize(8, 8)];
  [text setVerticallyResizable:YES];
  [text setMaxSize:NSMakeSize(1e7, 1e7)];
  [text setAutoresizingMask:NSViewWidthSizable];
  [[text textContainer] setWidthTracksTextView:YES];
  [text setString:kIntro];
  [sv setDocumentView:text];
  [[window contentView] addSubview:sv];

  checkButton = [self button:@"動作確認" x:12 width:120 action:@selector(check:)];
  soundButton = [self button:@"音を鳴らす" x:140 width:120 action:@selector(sound:)];
  installButton = [self button:@"インストール..." x:408 width:140 action:@selector(install:)];
  [installButton setAutoresizingMask:NSViewMinXMargin];
}

- (void)applicationDidFinishLaunching:(NSNotification *)n
{
  [window center];
  [window makeKeyAndOrderFront:nil];
}

/* The close button hides the program: a double click in the Dock then brings
   the window back (Workspace sends a running program no reopen message) */
- (BOOL)windowShouldClose:(id)sender
{
  [NSApp hide:self];
  return NO;
}

- (void)add:(NSString *)s
{
  [[text textStorage] appendAttributedString:
    [[NSAttributedString alloc] initWithString:s
                                    attributes:@{NSFontAttributeName : [text font]}]];
  [text scrollRangeToVisible:NSMakeRange([[text string] length], 0)];
}

- (NSTask *)start:(NSString *)path arguments:(NSArray *)args output:(NSPipe *)pipe
{
  NSTask *t = [NSTask new];
  [t setLaunchPath:path];
  [t setArguments:args];
  if (pipe)
    [t setStandardOutput:pipe];
  @try {
    [t launch];
  } @catch (NSException *e) {
    [self add:[NSString stringWithFormat:@"\n%@ を起動できませんでした。\n", path]];
    return nil;
  }
  return t;
}

- (void)check:(id)sender
{
  if (check)
    return;
  [self add:@"\n調べています...\n\n"];
  NSPipe *pipe = [NSPipe pipe];
  [[NSNotificationCenter defaultCenter]
    addObserver:self
       selector:@selector(checked:)
           name:NSFileHandleReadToEndOfFileCompletionNotification
         object:[pipe fileHandleForReading]];
  check = [self start:@"/usr/bin/macbook12-check" arguments:@[] output:pipe];
  if (check) {
    [checkButton setEnabled:NO];
    [[pipe fileHandleForReading] readToEndOfFileInBackgroundAndNotify];
  }
}

- (void)checked:(NSNotification *)n
{
  NSData *d = [[n userInfo] objectForKey:NSFileHandleNotificationDataItem];
  NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
  [self add:[s length] ? s : @"確認できませんでした。\n"];
  [[NSNotificationCenter defaultCenter] removeObserver:self
                                                  name:[n name]
                                                object:[n object]];
  check = nil;
  [checkButton setEnabled:YES];
}

- (void)sound:(id)sender
{
  [self start:@"/usr/bin/paplay" arguments:@[ @"/usr/share/sounds/alsa/Front_Center.wav" ] output:nil];
}

- (void)alertIsKey
{
  [[NSApp modalWindow] makeKeyAndOrderFront:nil];
}

- (void)install:(id)sender
{
  /* (the alert does not become the key window by itself: Return did nothing) */
  [self performSelector:@selector(alertIsKey) withObject:nil afterDelay:0.2
                inModes:@[ NSModalPanelRunLoopMode ]];
  if (NSRunAlertPanel(@"インストール",
                      @"内蔵のディスクに NEXTSPACE-J を入れる画面を開きます。"
                      @"ディスクへの書き込みは、最後の確認で「インストール」を押すまで始まりません。\n"
                      @"macOS を残すときは、「ディスクの消去」を選ばないでください。",
                      @"開く", @"やめる", nil) == NSAlertDefaultReturn)
    [self start:@"/usr/lib/nextspace-j-live/install" arguments:@[] output:nil];
}

- (BOOL)validateMenuItem:(NSMenuItem *)i
{
  return !([i action] == @selector(check:) && check);
}

@end

int main(int argc, const char **argv)
{
  @autoreleasepool {
    Controller *c = [Controller new];
    [[NSApplication sharedApplication] setDelegate:c];
    return NSApplicationMain(argc, argv);
  }
}
