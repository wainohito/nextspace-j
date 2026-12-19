/*
  MLOutgoing.h
  Mail: a message to send, as RFC 5322 + MIME text (UTF-8), and sending
  it by SMTP (Pantomime's CWSMTP).
*/

#import <Foundation/Foundation.h>

@class MLAccount;

@interface MLOutgoing : NSObject

@property (nonatomic, copy) NSString *to;        // as typed: "a@x, 名前 <b@y>"
@property (nonatomic, copy) NSString *cc;
@property (nonatomic, copy) NSString *bcc;
@property (nonatomic, copy) NSString *subject;
@property (nonatomic, copy) NSString *body;
@property (nonatomic, strong) NSArray *attachments;   // MLAttachment
@property (nonatomic, copy) NSString *inReplyTo;     // <id>
@property (nonatomic, copy) NSString *references;

/** The addresses of a list as typed ("a@x, 名前 <b@y>" -> a@x, b@y);
    nil in bad if one isn't an address. */
+ (NSArray *) addressesIn: (NSString *)list bad: (NSString **)bad;

/** The items of a list as typed, split at commas outside quotes and <>
    ("\"Ito, Ken\" <k@x>, b@y" -> two). */
+ (NSArray *) itemsIn: (NSString *)list;

/** The message (LF line ends, as Pantomime sends it). */
- (NSData *) dataFrom: (MLAccount *)account;

/** All the recipients (To, Cc, Bcc). */
- (NSArray *) recipients;

/** Sends it; done(nil, the message sent) when sent, done(why, nil) if not. */
- (void) sendWith: (MLAccount *)account done: (void (^)(NSString *error, NSData *sent))done;

@end
