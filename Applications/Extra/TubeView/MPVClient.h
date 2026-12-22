/* MPVClient: mpv's JSON IPC (--input-ipc-server) over a Unix socket */
#import <Foundation/Foundation.h>

@interface MPVClient : NSObject
{
  NSString *path;
  int fd;
  unsigned requestId;
  NSMutableData *buffer;
}
- (id) initWithPath: (NSString *)p;
- (void) close;
/* the reply's "data", or nil (no answer within a short time) */
- (id) command: (NSArray *)args;
@end
