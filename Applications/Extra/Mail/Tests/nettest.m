// Mail: a test of MLIMAP and MLOutgoing against the test servers
// (dovecot on 10993, aiosmtpd on 10587/10465). Usage:
//   nettest ok        the whole round
//   nettest badpass   a wrong password
//   nettest badhost   a host the certificate isn't for (127.0.0.1)
//   nettest folder F  opens the folder F (named with " or \\, say)
//   nettest search W  searches the bodies of INBOX for W
#import <Foundation/Foundation.h>
#import "MLAccount.h"
#import "MLIMAP.h"
#import "MLOutgoing.h"
#import "MLMessage.h"
#import <Pantomime/CWIMAPMessage.h>
#import <Pantomime/CWInternetAddress.h>
#import <Pantomime/CWFlags.h>

@interface T : NSObject <MLIMAPDelegate>
{
@public
  MLIMAP *imap;
  MLAccount *acct;
  int step;
  BOOL done;
  NSUInteger countBefore;
  NSString *folder;   // nettest folder F
  NSString *search;   // nettest search W
}
@end

@implementation T
- (void) imap: (MLIMAP *)i status: (NSString *)s { if ([s length]) printf("  status: %s\n", [s UTF8String]); }
- (void) imap: (MLIMAP *)i failed: (NSString *)why { printf("FAILED: %s\n", [why UTF8String]); done = YES; }
- (void) imapFoldersChanged: (MLIMAP *)i
{
  printf("folders:");
  for (NSString *f in i.folders) printf(" [%s=%s]", [f UTF8String], [[MLIMAP displayNameOfFolder:f] UTF8String]);
  printf("\n  trash=%s sent=%s\n", [[i trashFolder] UTF8String], [[i sentFolder] UTF8String]);
  if (folder != nil && step == 0) {
    step = 10;
    // (after Pantomime is done with the LIST: opening a folder from its
    // delegate call broke its queue)
    [i performSelector:@selector(openFolder:) withObject:folder afterDelay:0];
  }
}
- (void) imapMessagesChanged: (MLIMAP *)i
{
  printf("messages in %s: %lu\n", [i.folderName UTF8String], (unsigned long)[i.messages count]);
  if (step == 10 && [i.folderName isEqualToString:folder] && [i.messages count] > 0) {
    for (CWIMAPMessage *m in i.messages) printf("   %s\n", [[m subject] UTF8String]);
    done = YES;
    return;
  }
  if ([i.messages count] == 0) return;
  if (search != nil) {
    if (step == 0) { step = 20; [i searchBodiesFor:search]; }
    return;
  }
  if (step == 0 && folder == nil) {
    step = 1;
    for (CWIMAPMessage *m in i.messages)
      printf("   uid %lu  %-30s  %s\n", (unsigned long)[m UID], [[[m from] stringValue] UTF8String], [[m subject] UTF8String]);
    countBefore = [i.messages count];
    [i fetchRaw:[i.messages lastObject]];
  } else if (step == 3 && [i.messages count] > countBefore) {
    step = 4;
    CWIMAPMessage *m = [i.messages lastObject];
    printf("new message arrived: %s / %s\n", [[[m from] stringValue] UTF8String], [[m subject] UTF8String]);
    [i fetchRaw:m];
  } else if (step == 5 && [i.messages count] < countBefore + 1) {
    printf("deleted: now %lu messages\n", (unsigned long)[i.messages count]);
    step = 6;
    [i openFolder:@"Trash"];
  } else if (step == 6 && [i.folderName isEqualToString:@"Trash"]) {
    printf("trash has %lu: %s\n", (unsigned long)[i.messages count], [[[i.messages lastObject] subject] UTF8String]);
    done = YES;
  }
}
- (void) imap: (MLIMAP *)i fetched: (CWIMAPMessage *)m raw: (NSData *)raw
{
  MLMessage *mm = [MLMessage messageWithData:raw];
  printf("fetched uid %lu (%lu bytes): from %s, subject %s, %lu attachments, seen=%d\n", (unsigned long)[m UID],
         (unsigned long)[raw length], [mm.fromAddress UTF8String], [mm.subject UTF8String],
         (unsigned long)[mm.attachments count], [[m flags] contain:PantomimeSeen]);
  if (step == 1) {
    step = 2;
    MLOutgoing *o = [MLOutgoing new];
    o.to = @"テスト 受信者 <test@localhost>";
    o.cc = @"\"Ito, Ken\" <ken@friends.example>";
    o.bcc = @"hidden@example.org";
    o.subject = @"送信テスト: 日本語の件名がちゃんと届くか確かめるための、少し長めの件名です";
    o.body = @"こんにちは。\n送信のテストです。\n\n.先頭がドットの行\n";
    MLAttachment *a = [MLAttachment new];
    a.filename = @"資料 (最終版).txt";
    a.data = [@"添付ファイルの中身\n" dataUsingEncoding:NSUTF8StringEncoding];
    o.attachments = @[a];
    [o sendWith:acct done:^(NSString *error, NSData *sent) {
      printf("send: %s (%lu bytes)\n", error ? [error UTF8String] : "OK", (unsigned long)[sent length]);
      if (error) { done = YES; return; }
      [i saveSentMessage:sent];
      step = 3;
      [self performSelector:@selector(check) withObject:nil afterDelay:1.0];
    }];
  } else if (step == 4) {
    printf("  to: %s | cc: %s | text: %s | attachment: %s\n", [mm.to UTF8String], [mm.cc UTF8String],
           [[mm.plainText stringByReplacingOccurrencesOfString:@"\n" withString:@"|"] UTF8String],
           [[[mm.attachments firstObject] filename] UTF8String]);
    step = 5;
    [i deleteMessages:@[m]];
  }
}
- (void) check { [imap checkForNewMail]; }
- (void) imap: (MLIMAP *)i found: (NSArray *)messages inBodiesFor: (NSString *)text
{
  if (messages == nil) printf("search for [%s] failed\n", [text UTF8String]);
  else {
    printf("found %lu for [%s]:\n", (unsigned long)[messages count], [text UTF8String]);
    for (CWIMAPMessage *m in messages) printf("   %s\n", [[m subject] UTF8String]);
  }
  done = YES;
}
@end

int main(int argc, char **argv)
{
  @autoreleasepool {
    NSString *mode = argc > 1 ? [NSString stringWithUTF8String:argv[1]] : @"ok";
    T *t = [T new];
    MLAccount *a = [MLAccount new];
    a.fullName = @"テスト 送信者";
    a.address = @"test@localhost";
    a.username = @"test@localhost";
    a.imapHost = [mode isEqualToString:@"badhost"] ? @"127.0.0.1" : @"localhost";
    a.imapPort = 10993;
    a.imapSecurity = MLSecurityTLS;
    a.smtpHost = @"localhost";
    a.smtpPort = [mode isEqualToString:@"implicit"] ? 10465 : 10587;
    a.smtpSecurity = [mode isEqualToString:@"implicit"] ? MLSecurityTLS : MLSecuritySTARTTLS;
    [a setPassword:[mode isEqualToString:@"badpass"] ? @"wrong\"pass\\" : @"testpass"];
    t->acct = a;
    if ([mode isEqualToString:@"folder"] && argc > 2) t->folder = [NSString stringWithUTF8String:argv[2]];
    if ([mode isEqualToString:@"search"] && argc > 2) t->search = [NSString stringWithUTF8String:argv[2]];
    t->imap = [[MLIMAP alloc] initWithAccount:a];
    t->imap.delegate = t;
    [t->imap connectAndOpen:nil];
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:40];
    while (!t->done && [limit timeIntervalSinceNow] > 0) {
      [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    }
    if (!t->done) printf("TIMEOUT at step %d\n", t->step);
    [t->imap close];
  }
  return 0;
}
