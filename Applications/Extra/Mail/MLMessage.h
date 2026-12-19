/*
  MLMessage.h
  Mail: a message read from its raw bytes (RFC 5322 + MIME, with
  Pantomime): who sent it, its text, its HTML and its attachments.
*/

#import <Foundation/Foundation.h>

@class CWMessage;

@interface MLAttachment : NSObject
@property (nonatomic, copy) NSString *filename;
@property (nonatomic, copy) NSString *contentType;
@property (nonatomic, strong) NSData *data;
@end

@interface MLMessage : NSObject

@property (nonatomic, readonly) NSData *raw;           // as received
@property (nonatomic, readonly) CWMessage *message;    // parsed (Pantomime)

@property (nonatomic, readonly) NSString *fromName;    // "" if none
@property (nonatomic, readonly) NSString *fromAddress;
@property (nonatomic, readonly) NSString *fromDomain;  // lower case
@property (nonatomic, readonly) NSString *subject;
@property (nonatomic, readonly) NSDate *date;
@property (nonatomic, readonly) NSString *to;          // as one line
@property (nonatomic, readonly) NSString *cc;
@property (nonatomic, readonly) NSArray *replyToAddresses;

@property (nonatomic, readonly) NSString *plainText;   // nil if none
@property (nonatomic, readonly) NSString *html;        // nil if none
@property (nonatomic, readonly) NSArray *attachments;  // MLAttachment

+ (instancetype) messageWithData: (NSData *)raw;

/** The values of a header field, top to bottom, unfolded, as written
    (not decoded). */
- (NSArray *) headerValues: (NSString *)name;

/** RFC 2047 encoded words of a header value decoded. */
+ (NSString *) decodedHeader: (NSString *)value;

/** The domain of an address (lower case), or nil. */
+ (NSString *) domainOfAddress: (NSString *)address;

@end
