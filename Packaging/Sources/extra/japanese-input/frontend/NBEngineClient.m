#import "NBEngineClient.h"
#import "NBIMEShared.h"
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

@implementation NBSegment
- (instancetype) init
{
  if ((self = [super init]) != nil)
    _formIndex = -1;
  return self;
}

- (NSString *) text
{
  if (_index >= 0 && _index < (NSInteger)[_candidates count])
    return [_candidates objectAtIndex: _index];
  return _reading;
}
@end

@implementation NBEngineClient
{
  NSString *_engine;
  int _fd;
}

- (instancetype) initWithEngine: (NSString *)engine
{
  if ((self = [super init]) != nil)
    {
      _engine = [engine copy];
      _fd = -1;
    }
  return self;
}

- (void) dealloc
{
  if (_fd >= 0)
    close(_fd);
}

- (NSString *) engine { return _engine; }

/* No server to talk to: start them (nbime-start.sh starts only those
   that aren't running), at most every 30 s. This conversion falls back to
   kana; the next one finds the server. */
static BOOL
start_servers(NSString *engine)
{
  static NSDate *last;
  if (last != nil && -[last timeIntervalSinceNow] < 30)
    return NO;
  last = [NSDate date];
  NSString *script = [NBIMEProgramDir() stringByAppendingPathComponent:
					  @"bin/nbime-start.sh"];
  if (![[NSFileManager defaultManager] isExecutableFileAtPath: script])
    return NO;
  NSLog(@"NBInputMethod: no engine server; starting them");
  [NSTask launchedTaskWithLaunchPath: @"/bin/sh"
			   arguments: [NSArray arrayWithObjects: script, engine, nil]];
  return YES;
}

- (BOOL) _connect
{
  if (_fd >= 0)
    return YES;
  struct sockaddr_un sa = { .sun_family = AF_UNIX };
  snprintf(sa.sun_path, sizeof sa.sun_path, "/tmp/nbime-%u/%s.sock",
	   (unsigned)getuid(), [_engine UTF8String]);
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0)
    return NO;
  /* A conversion must never hang the app: 2 s at most. */
  struct timeval tv = { 2, 0 };
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
  /* A server that went away must not kill the app with SIGPIPE. */
  int one = 1;
#ifdef SO_NOSIGPIPE
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#else
  (void)one;		/* Linux: send(MSG_NOSIGNAL) */
#endif
  if (connect(fd, (struct sockaddr *)&sa, sizeof sa) != 0)
    {
          /* Start this engine's server, and give it up to 3 s (Mozc is up in
	 about a second), so the first conversion isn't left in kana. */
      BOOL up = NO;
      if (start_servers(_engine))
	for (int i = 0; i < 30 && !up; i++)
	  {
	    usleep(100000);
	    up = connect(fd, (struct sockaddr *)&sa, sizeof sa) == 0;
	  }
      if (!up)
	{
	  close(fd);
	  return NO;
	}
    }
  _fd = fd;
  return YES;
}

- (void) _drop
{
  if (_fd >= 0)
    close(_fd);
  _fd = -1;
}

- (NSString *) _readLine
{
  NSMutableData *d = [NSMutableData data];
  for (;;)
    {
      char c;
      ssize_t r = read(_fd, &c, 1);
      if (r <= 0)
	return nil;
      if (c == '\n')
	break;
      [d appendBytes: &c length: 1];
    }
  return [[NSString alloc] initWithData: d encoding: NSUTF8StringEncoding];
}

static NSString *
clean(NSString *s)
{
  s = [s stringByReplacingOccurrencesOfString: @"\t" withString: @" "];
  s = [s stringByReplacingOccurrencesOfString: @"\n" withString: @" "];
  return [s stringByReplacingOccurrencesOfString: @"\r" withString: @" "];
}

/* Sends one request line; returns the reply's body lines, or nil. */
- (NSArray *) _request: (NSString *)line
{
  for (int attempt = 0; attempt < 2; attempt++)
    {
      if (![self _connect])
	return nil;
      NSString *req = [line stringByAppendingString: @"\n"];
      const char *bytes = [req UTF8String];
      size_t len = strlen(bytes);
      if (send(_fd, bytes, len, MSG_NOSIGNAL) != (ssize_t)len)
	{
	  [self _drop];		/* the server restarted: try once more */
	  continue;
	}
      NSString *head = [self _readLine];
      if (head == nil)
	{
	  [self _drop];
	  continue;
	}
      if (![head hasPrefix: @"OK\t"])
	return nil;
      NSInteger n = [[head substringFromIndex: 3] integerValue];
      NSMutableArray *a = [NSMutableArray array];
      for (NSInteger i = 0; i < n; i++)
	{
	  NSString *l = [self _readLine];
	  if (l == nil)
	    {
	      [self _drop];
	      return nil;
	    }
	  [a addObject: l];
	}
      return a;
    }
  return nil;
}

- (NSArray *) segmentsForKana: (NSString *)kana
		  leftContext: (NSString *)context
		 fixedLengths: (NSArray *)fixed
{
  return [self segmentsForKana: kana leftContext: context fixedLengths: fixed romaji: nil];
}

- (NSArray *) segmentsForKana: (NSString *)kana
		  leftContext: (NSString *)context
		 fixedLengths: (NSArray *)fixed
		       romaji: (NSString *)romaji
{
  NSString *req = [NSString stringWithFormat: @"SEGMENT\t%@\t%@\t%@", clean(context ? context : @""),
	      clean(kana), [fixed componentsJoinedByString: @","]];
  if ([romaji length] > 0)
    req = [req stringByAppendingFormat: @"\t%@", clean(romaji)];
  NSArray *lines = [self _request: req];
  if (lines == nil || [lines count] == 0)
    return nil;
  NSMutableArray *segs = [NSMutableArray array];
  for (NSString *l in lines)
    {
      NSArray *f = [l componentsSeparatedByString: @"\t"];
      if ([f count] < 2)
	continue;
      NBSegment *s = [NBSegment new];
      [s setReading: [f objectAtIndex: 0]];
      [s setCandidates: [[f subarrayWithRange: NSMakeRange(1, [f count] - 1)] mutableCopy]];
      [segs addObject: s];
    }
  return segs;
}

- (NSArray *) candidatesForReading: (NSString *)reading
		       leftContext: (NSString *)context
{
  return [self _request:
    [NSString stringWithFormat: @"CANDIDATES\t%@\t%@",
	      clean(context ? context : @""), clean(reading)]];
}

@end
