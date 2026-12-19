/*
  MLPreferences.h
  Mail: the Preferences panel: the account (who you are, the servers,
  the password; Gmail with an app password).
*/

#import <AppKit/AppKit.h>

@class MLAccount;

@interface MLPreferences : NSObject

/** done(account) after Save. */
- (instancetype) initWithAccount: (MLAccount *)account done: (void (^)(MLAccount *))done;
- (void) show;

@end
