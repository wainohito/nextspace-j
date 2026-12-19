/*
  MLSafety.h
  Mail: signs that a message may be a fraud (phishing): a sender
  pretending to be someone else, a signature that fails, links that go
  elsewhere than they say, urgent words, programs as attachments.
*/

#import <Foundation/Foundation.h>

@class MLMessage;

typedef NS_ENUM(NSInteger, MLSafetyLevel) {
  MLSafetyGood = -1,   // something reassuring (a good signature)
  MLSafetyInfo = 0,
  MLSafetyWarning = 1,
  MLSafetyDanger = 2
};

/** One check of the sender (SPF, DKIM, DMARC) as a mark. */
typedef NS_ENUM(NSInteger, MLCheck) {
  MLCheckUnknown = 0,  // not known (no result from the receiving server)
  MLCheckPass,         // green
  MLCheckNone,         // yellow: none, neutral, softfail, an error, a signature of another domain
  MLCheckFail          // red
};

@interface MLFinding : NSObject
@property (nonatomic) MLSafetyLevel level;
@property (nonatomic, copy) NSString *text;     // localized
@end

@interface MLSafetyReport : NSObject
@property (nonatomic) MLSafetyLevel level;      // the worst finding (Info if none)
@property (nonatomic, copy) NSString *summary;  // one line, localized
@property (nonatomic, strong) NSArray *findings;
@property (nonatomic, copy) NSString *signedBy; // the domain of a good DKIM signature aligned with From
@property (nonatomic) MLCheck spf;    // the receiving server's (Authentication-Results)
@property (nonatomic) MLCheck dkim;   // checked here (the receiving server's if none)
@property (nonatomic) MLCheck dmarc;  // the receiving server's
@end

@interface MLSafety : NSObject

/** The report on a message: dkim, the results of MLDKIM; links, the
    MLLinks of its HTML (nil if none). */
+ (MLSafetyReport *) reportOn: (MLMessage *)message
                         dkim: (NSArray *)dkim
                        links: (NSArray *)links;

/** The same; receiver, the IMAP server of the account: the results of the
    checks (Authentication-Results) are used only when written by its
    organization or by the server of the top Received: line. */
+ (MLSafetyReport *) reportOn: (MLMessage *)message
                         dkim: (NSArray *)dkim
                        links: (NSArray *)links
                     receiver: (NSString *)receiver;

/** The links (http, https, www.) written in plain text. */
+ (NSArray *) URLsInText: (NSString *)text;

@end
