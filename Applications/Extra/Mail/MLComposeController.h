/*
  MLComposeController.h
  Mail: the window to write a message in (NeXT's Compose window:
  To, Cc, Subject, the text, and Deliver).
*/

#import <AppKit/AppKit.h>

@class MLOutgoing, MLAccount, MLIMAP;

@interface MLComposeController : NSObject <NSWindowDelegate>

/** A window for o (a new message, a reply, a forward). */
+ (void) composeOutgoing: (MLOutgoing *)o account: (MLAccount *)account imap: (MLIMAP *)imap;

/** YES if a window holds a message not sent (asked before quitting). */
+ (BOOL) hasUnsentMessages;

- (void) deliver: (id)sender;
- (void) attachFile: (id)sender;

@end
