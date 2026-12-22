#import <AppKit/AppKit.h>
#import "AppController.h"

int main(int argc, const char *argv[])
{
  NSAutoreleasePool *pool = [NSAutoreleasePool new];
  [NSApplication sharedApplication];
  [NSApp setDelegate: [AppController new]];
  [NSApp run];
  [pool release];
  return 0;
}
