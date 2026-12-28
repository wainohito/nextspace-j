#import <AppKit/AppKit.h>
#import "AppController.h"

int main(int argc, const char *argv[])
{
  @autoreleasepool {
    AppController *controller = [AppController new];

    [NSApplication sharedApplication];
    [NSApp setDelegate: controller];
    [NSApp run];
  }
  return 0;
}
