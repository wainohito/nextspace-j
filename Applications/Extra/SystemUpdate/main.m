// SystemUpdate.app: NEXTSPACE-J System Update
#import <AppKit/AppKit.h>
#import "SUController.h"

int main(int argc, const char *argv[])
{
  NSAutoreleasePool *pool = [NSAutoreleasePool new];
  [NSApplication sharedApplication];
  [NSApp setDelegate:[SUController new]];
  [NSApp run];
  [pool release];
  return 0;
}
