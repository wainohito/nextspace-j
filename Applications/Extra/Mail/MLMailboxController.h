/*
  MLMailboxController.h
  Mail: the mailbox window (in the way of NeXT's Mail): the row of
  buttons, the list of messages, the message with its safety banner.
*/

#import <AppKit/AppKit.h>
#import "MLIMAP.h"

@class MLAccount, MLMessage;

@interface MLMailboxController : NSObject <MLIMAPDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextViewDelegate>

@property (nonatomic, readonly) NSWindow *window;
@property (nonatomic, readonly) MLIMAP *imap;

- (instancetype) initWithAccount: (MLAccount *)account;
/** After the account was changed in Preferences: connects again. */
- (void) useAccount: (MLAccount *)account;
- (void) showWindow;

/** The message shown (nil if none, or several are selected). */
- (MLMessage *) shownMessage;

- (void) compose: (id)sender;
- (void) deleteMessage: (id)sender;
- (void) nextMessage: (id)sender;
- (void) previousMessage: (id)sender;
- (void) replyToMessage: (id)sender;
- (void) replyToAll: (id)sender;
- (void) forwardMessage: (id)sender;
- (void) getMail: (id)sender;
- (void) showMailboxes: (id)sender;
- (void) findMessages: (id)sender;
- (void) markAsUnread: (id)sender;
- (void) toggleHTML: (id)sender;
- (void) showRawSource: (id)sender;

@end
