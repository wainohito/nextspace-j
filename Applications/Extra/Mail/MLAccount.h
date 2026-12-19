/*
  MLAccount.h
  Mail: the mail account (IMAP to read, SMTP to send). Always over TLS:
  from the start (ports 993, 465) or after STARTTLS (143, 587).
*/

#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, MLSecurity) {
  MLSecurityTLS = 0,       // TLS from the start
  MLSecuritySTARTTLS = 1   // plain, then STARTTLS before anything else
};

@interface MLAccount : NSObject

@property (nonatomic, copy) NSString *fullName;   // "山田 太郎"
@property (nonatomic, copy) NSString *address;    // taro@example.jp
@property (nonatomic, copy) NSString *username;   // for IMAP and SMTP
@property (nonatomic, copy) NSString *imapHost;
@property (nonatomic) unsigned imapPort;
@property (nonatomic) MLSecurity imapSecurity;
@property (nonatomic, copy) NSString *smtpHost;
@property (nonatomic) unsigned smtpPort;
@property (nonatomic) MLSecurity smtpSecurity;

/** The account in the defaults (nil if none was set up). */
+ (MLAccount *) savedAccount;
- (void) save;

/** The password: in ~/Library/Mail/Passwords.plist, readable by the user
    only (0600). */
- (NSString *) password;
- (BOOL) setPassword: (NSString *)password;

/** Gmail's servers, for an address. */
- (void) setGmailDefaults;
- (BOOL) isGmail;
- (BOOL) isComplete;

/** Where the message lists of the folders are kept. */
- (NSString *) cacheDirectory;

/** "山田 太郎 <taro@example.jp>" */
- (NSString *) fromLine;

@end
