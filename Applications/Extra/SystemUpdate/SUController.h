// SystemUpdate.app: checks for updates (apt) and installs either the
// NEXTSPACE-J packages only or everything, with the root helper
// (sudo -n /usr/NextSpace/bin/nextspace-update-helper).
// "SystemUpdate -InstallComponent virt-manager" (VirtManager.app, when
// virt-manager is missing) asks whether to install it instead.
#import <AppKit/AppKit.h>

@interface SUController : NSObject
{
  NSPanel *panel;
  NSTextField *summary;
  NSTextView *details;
  NSMatrix *scope;
  NSProgressIndicator *progress;
  NSTextField *step;
  NSButton *updateButton;
  NSButton *closeButton;

  NSTask *task;
  NSMutableString *taskOutput;
  NSString *taskError;
  SEL taskDone;
  NSArray *nextspaceUpdates;   // of @[pkg, old, new]
  NSArray *debianUpdates;
  BOOL nextspaceUpdated;
  NSString *component;          // -InstallComponent: what to install
}
@end
