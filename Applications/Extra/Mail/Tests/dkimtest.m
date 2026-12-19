#import "MLDKIM.h"
int main(int argc, char **argv)
{
  @autoreleasepool {
    const char *st[] = {"pass", "FAIL", "temperror", "permerror"};
    // NSJ_ARRIVED=<seconds since 1970>: as if the server received them then
    const char *at = getenv("NSJ_ARRIVED");
    NSDate *arrived = at ? [NSDate dateWithTimeIntervalSince1970:atof(at)] : nil;
    for (int i = 1; i < argc; i++) {
      NSData *d = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[i]]];
      NSArray *r = [MLDKIM verifyMessage:d arrived:arrived];
      printf("%-28s", strrchr(argv[i], '/') + 1);
      if ([r count] == 0) printf(" (unsigned)");
      for (MLDKIMResult *x in r)
        printf(" %s d=%s a=%s %s", st[x.status], [x.domain UTF8String], [x.algorithm UTF8String], x.reason ? [x.reason UTF8String] : "");
      printf("\n");
    }
  }
  return 0;
}
