#import <AppKit/AppKit.h>
#import "MLMessage.h"
#import "MLHTML.h"
#import "MLDKIM.h"
#import "MLSafety.h"
int main(int argc, char **argv)
{
  @autoreleasepool {
    [NSApplication sharedApplication];
    const char *lv[] = {"good", "info", "WARN", "DANGER"};
    for (int i = 1; i < argc; i++) {
      NSData *d = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[i]]];
      MLMessage *m = [MLMessage messageWithData:d];
      printf("==== %s\nFrom: [%s] <%s> (%s)  Subject: %s\nTo: %s  Cc: %s  Date: %s\n", strrchr(argv[i], '/') + 1,
             [m.fromName UTF8String], [m.fromAddress UTF8String], [m.fromDomain UTF8String], [m.subject UTF8String],
             [m.to UTF8String], [m.cc UTF8String], [[m.date description] UTF8String]);
      if (m.plainText) printf("-- text:\n%s\n", [m.plainText UTF8String]);
      NSMutableArray *links = [NSMutableArray array];
      if (m.html) {
        NSUInteger imgs = 0;
        NSAttributedString *a = [MLHTML textOfHTML:m.html font:[NSFont systemFontOfSize:12] links:links remoteImages:&imgs];
        printf("-- html as text (%lu remote images, %lu links):\n%s\n", (unsigned long)imgs, (unsigned long)[links count], [[a string] UTF8String]);
      }
      for (MLAttachment *a in m.attachments) printf("-- attachment %s %s %lu bytes\n", [a.filename UTF8String], [a.contentType UTF8String], (unsigned long)[a.data length]);
      MLSafetyReport *r = [MLSafety reportOn:m dkim:[MLDKIM verifyMessage:d] links:links
                                      receiver:getenv("NSJ_RECEIVER") ? [NSString stringWithUTF8String:getenv("NSJ_RECEIVER")] : nil];
      printf("** %s: %s\n", lv[r.level + 1], [r.summary UTF8String]);
      for (MLFinding *f in r.findings) printf("   [%s] %s\n", lv[f.level + 1], [f.text UTF8String]);
    }
    printf("punycode: %s %s\n", [[MLHTML unicodeHost:@"xn--pple-43d.com"] UTF8String], [[MLHTML unicodeHost:@"xn--80ak6aa92e.com"] UTF8String]);
    printf("urls: %s\n", [[[MLSafety URLsInText:@"見て https://a.example/x?y=1。 と www.b.example, http://1.2.3.4/a)"] description] UTF8String]);
  }
  return 0;
}
