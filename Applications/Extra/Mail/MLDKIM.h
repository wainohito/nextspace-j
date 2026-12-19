/*
  MLDKIM.h
  Mail: checking DKIM signatures (RFC 6376, RFC 8463): who vouches for
  the message, and that it wasn't changed on the way.
*/

#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, MLDKIMStatus) {
  MLDKIMPass,        // the signature is good
  MLDKIMFail,        // the message was changed, or the signature is false
  MLDKIMTempError,   // the key could not be looked up now (DNS)
  MLDKIMPermError    // the signature or the key can't be used
};

@interface MLDKIMResult : NSObject
@property (nonatomic) MLDKIMStatus status;
@property (nonatomic, copy) NSString *domain;     // d=
@property (nonatomic, copy) NSString *selector;   // s=
@property (nonatomic, copy) NSString *algorithm;  // a=
@property (nonatomic, copy) NSString *reason;     // why it isn't a pass (English key)
@property (nonatomic) BOOL partial;               // a pass for only the start of the body (l=)
@property (nonatomic) BOOL subjectUnsigned;       // a pass that does not cover the Subject
@property (nonatomic) BOOL keyGone;               // the key is no longer published (revoked or removed: an old message)
@property (nonatomic) BOOL expired;               // a good signature, but its time (x=) was over when it arrived
@end

@interface MLDKIM : NSObject

/** The results for each DKIM-Signature of a message (its raw bytes), at
    most five; empty if it isn't signed. Looks the keys up in the DNS,
    so call it off the main thread. */
+ (NSArray *) verifyMessage: (NSData *)raw;

/** The same, and a signature whose time (x=) was over at arrived (when
    the server received the message: the server's clock, not this
    computer's, which may be wrong) is not a pass. arrived nil: not
    checked. */
+ (NSArray *) verifyMessage: (NSData *)raw arrived: (NSDate *)arrived;

/** YES if a signature of domain vouches for the From address's domain
    (the same organizational domain). */
+ (BOOL) domain: (NSString *)signer alignsWith: (NSString *)fromDomain;

/** example.co.jp for mail.example.co.jp (a short list of second levels
    like co.jp; enough to compare two domains) */
+ (NSString *) organizationalDomain: (NSString *)domain;

@end
