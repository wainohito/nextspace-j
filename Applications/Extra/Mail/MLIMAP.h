/*
  MLIMAP.h
  Mail: the connection to the IMAP server (Pantomime's CWIMAPStore):
  the folders, the messages of the open folder, their raw source.
*/

#import <Foundation/Foundation.h>

@class MLAccount, MLIMAP, CWIMAPMessage;

@protocol MLIMAPDelegate <NSObject>
- (void) imap: (MLIMAP *)imap status: (NSString *)status;       // "" when idle
- (void) imap: (MLIMAP *)imap failed: (NSString *)why;          // localized
- (void) imapFoldersChanged: (MLIMAP *)imap;
- (void) imapMessagesChanged: (MLIMAP *)imap;
- (void) imap: (MLIMAP *)imap fetched: (CWIMAPMessage *)message raw: (NSData *)raw;
@optional
/** The messages of the open folder with text in their bodies (the server
    searched them), nil if the server could not. */
- (void) imap: (MLIMAP *)imap found: (NSArray *)messages inBodiesFor: (NSString *)text;
@end

@interface MLIMAP : NSObject

@property (nonatomic, weak) id<MLIMAPDelegate> delegate;
@property (nonatomic, readonly) MLAccount *account;
@property (nonatomic, readonly) NSArray *folders;        // names, INBOX first
@property (nonatomic, readonly) NSString *folderName;    // the open folder
@property (nonatomic, readonly) NSArray *messages;       // CWIMAPMessage, oldest first
@property (nonatomic, readonly) BOOL connected;          // logged in

- (instancetype) initWithAccount: (MLAccount *)account;

/** Connects and logs in, then opens the folder (INBOX if nil). */
- (void) connectAndOpen: (NSString *)folder;
- (void) openFolder: (NSString *)name;
- (void) close;

/** The whole message; -imap:fetched:raw: when it has come (at once if it
    was fetched before). Marks it read. */
- (void) fetchRaw: (CWIMAPMessage *)message;

/** Asks the server for the messages of the open folder with text in
    their bodies: -imap:found:inBodiesFor:. */
- (void) searchBodiesFor: (NSString *)text;

/** Asks the server for new messages. */
- (void) checkForNewMail;

/** To the trash folder (deleted for good in the trash itself). */
- (void) deleteMessages: (NSArray *)messages;

- (void) setRead: (BOOL)read messages: (NSArray *)messages;

/** A copy of a sent message in the Sent folder (not for Gmail, which
    keeps one itself). */
- (void) saveSentMessage: (NSData *)raw;

/** The name shown for a folder (受信箱 for INBOX, [Gmail]/ left out). */
+ (NSString *) displayNameOfFolder: (NSString *)name;

/** The trash and sent folders of the server, if found. */
- (NSString *) trashFolder;
- (NSString *) sentFolder;

@end
