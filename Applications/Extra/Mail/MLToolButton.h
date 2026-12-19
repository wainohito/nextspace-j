/*
  MLToolButton.h
  Mail: the large buttons of the mailbox window (in the way of NeXT's
  Mail: a picture over its name), drawn with lines (sharp at any size).
*/

#import <AppKit/AppKit.h>

typedef NS_ENUM(NSInteger, MLIcon) {
  MLIconDelete,
  MLIconNext,
  MLIconPrevious,
  MLIconCompose,
  MLIconReply,
  MLIconReplyAll,
  MLIconForward,
  MLIconMailboxes,
  MLIconGetMail,
  MLIconFind,
  MLIconDeliver,
  MLIconAttach
};

@interface MLToolButton : NSControl
{
  MLIcon _icon;
  NSString *_title;
  BOOL _pressed;
  NSInteger _badge;
  BOOL _busy;
  int _phase;
  NSTimer *_timer;
  __weak id _target;
  SEL _action;
  BOOL _enabled;
}
- (instancetype) initWithFrame: (NSRect)frame icon: (MLIcon)icon title: (NSString *)title;
/** A number in a red circle (new mail); 0 for none. */
- (void) setBadge: (NSInteger)n;

/** Working (getting mail): the picture moves. */
- (void) setBusy: (BOOL)busy;

/** The picture alone, drawn in rect (for the application icon too). */
+ (void) drawIcon: (MLIcon)icon inRect: (NSRect)rect enabled: (BOOL)enabled;
/** An envelope (the closed letter of the icons). */
@end
