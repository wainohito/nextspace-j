#import "MPVClient.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <poll.h>
#include <unistd.h>
#include <fcntl.h>
#include <string.h>

@implementation MPVClient

- (id) initWithPath: (NSString *)p
{
  self = [super init];
  path = [p copy];
  fd = -1;
  buffer = [NSMutableData new];
  return self;
}

- (void) dealloc
{
  [self close];
  [path release];
  [buffer release];
  [super dealloc];
}

- (void) close
{
  if (fd >= 0)
    close(fd);
  fd = -1;
  [buffer setLength: 0];
}

- (BOOL) connect
{
  struct sockaddr_un a;
  const char *p = [path fileSystemRepresentation];

  if (fd >= 0)
    return YES;
  if (strlen(p) >= sizeof(a.sun_path))
    return NO;
  fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0)
    return NO;
  memset(&a, 0, sizeof(a));
  a.sun_family = AF_UNIX;
  strcpy(a.sun_path, p);
  if (connect(fd, (struct sockaddr *)&a, sizeof(a)) != 0) {
    close(fd);
    fd = -1;
    return NO;
  }
  fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
  return YES;
}

- (id) command: (NSArray *)args
{
  NSDictionary *req;
  NSMutableData *line;
  NSData *json;
  unsigned rid;
  int waited = 0;

  if (![self connect])
    return nil;
  rid = ++requestId;
  req = [NSDictionary dictionaryWithObjectsAndKeys:
          args, @"command", [NSNumber numberWithUnsignedInt: rid], @"request_id", nil];
  json = [NSJSONSerialization dataWithJSONObject: req options: 0 error: NULL];
  if (json == nil)
    return nil;
  line = [NSMutableData dataWithData: json];
  [line appendBytes: "\n" length: 1];
  if (write(fd, [line bytes], [line length]) != (ssize_t)[line length]) {
    [self close];
    return nil;
  }
  /* answers and events come one JSON object a line: look for ours */
  while (waited < 300) {
    char chunk[4096];
    ssize_t n;
    const char *b, *nl;
    struct pollfd pfd = { fd, POLLIN, 0 };

    for (;;) {
      b = [buffer bytes];
      nl = [buffer length] ? memchr(b, '\n', [buffer length]) : NULL;
      if (nl == NULL)
        break;
      {
        NSData *one = [NSData dataWithBytes: b length: nl - b];
        id obj;
        [buffer replaceBytesInRange: NSMakeRange(0, nl - b + 1) withBytes: NULL length: 0];
        obj = [NSJSONSerialization JSONObjectWithData: one options: 0 error: NULL];
        if ([obj isKindOfClass: [NSDictionary class]]
            && [[obj objectForKey: @"request_id"] unsignedIntValue] == rid) {
          id data = [obj objectForKey: @"data"];
          return data == [NSNull null] ? nil : data;
        }
      }
    }
    if (poll(&pfd, 1, 50) <= 0) {
      waited += 50;
      continue;
    }
    n = read(fd, chunk, sizeof(chunk));
    if (n <= 0) {
      [self close];
      return nil;
    }
    [buffer appendBytes: chunk length: n];
  }
  return nil;
}

@end
