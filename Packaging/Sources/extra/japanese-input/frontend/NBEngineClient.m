#import "NBEngineClient.h"
#import "NBIMEShared.h"
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

@implementation NBSegment
{
  NSMutableArray *_notes, *_spans, *_keys, *_ids;
}

- (instancetype) init
{
  if ((self = [super init]) != nil)
    {
      _formIndex = -1;
      _notes = [NSMutableArray array];
      _spans = [NSMutableArray array];
      _keys = [NSMutableArray array];
      _ids = [NSMutableArray array];
    }
  return self;
}

- (NSString *) text
{
  if (_index >= 0 && _index < (NSInteger)[_candidates count])
    return [_candidates objectAtIndex: _index];
  return _reading;
}

- (NSString *) noteAt: (NSInteger)i
{
  return (i >= 0 && i < (NSInteger)[_notes count]) ? [_notes objectAtIndex: i] : @"";
}

- (NSInteger) spanAt: (NSInteger)i
{
  return (i >= 0 && i < (NSInteger)[_spans count]) ? [[_spans objectAtIndex: i] integerValue] : 1;
}

- (NSString *) keyAt: (NSInteger)i
{
  return (i >= 0 && i < (NSInteger)[_keys count]) ? [_keys objectAtIndex: i] : @"";
}

- (NSInteger) idAt: (NSInteger)i
{
  return (i >= 0 && i < (NSInteger)[_ids count]) ? [[_ids objectAtIndex: i] integerValue] : -1;
}

- (NSArray *) notes
{
  NSMutableArray *a = [NSMutableArray array];
  for (NSUInteger i = 0; i < [_candidates count]; i++)
    [a addObject: [self noteAt: i]];
  return a;
}

/* The notes as long as the candidates. */
- (void) _pad
{
  if (_candidates == nil)
    _candidates = [NSMutableArray array];
  while ([_notes count] < [_candidates count])
    {
      [_notes addObject: @""];
      [_spans addObject: [NSNumber numberWithInteger: 1]];
      [_keys addObject: @""];
      [_ids addObject: [NSNumber numberWithInteger: -1]];
    }
}

- (void) addCandidate: (NSString *)value note: (NSString *)note span: (NSInteger)span
		  key: (NSString *)key id: (NSInteger)n
{
  [self _pad];
  [_candidates addObject: value];
  [_notes addObject: note ? note : @""];
  [_spans addObject: [NSNumber numberWithInteger: span < 1 ? 1 : span]];
  [_keys addObject: key ? key : @""];
  [_ids addObject: [NSNumber numberWithInteger: n]];
}

- (void) moveToFront: (NSString *)word
{
  [self _pad];
  NSUInteger at = [_candidates indexOfObject: word];
  NSString *note = @"", *key = @"";
  NSNumber *span = [NSNumber numberWithInteger: 1], *n = [NSNumber numberWithInteger: -1];
  if (at != NSNotFound)
    {
      note = [_notes objectAtIndex: at];
      span = [_spans objectAtIndex: at];
      key = [_keys objectAtIndex: at];
      n = [_ids objectAtIndex: at];
      [_candidates removeObjectAtIndex: at];
      [_notes removeObjectAtIndex: at];
      [_spans removeObjectAtIndex: at];
      [_keys removeObjectAtIndex: at];
      [_ids removeObjectAtIndex: at];
    }
  [_candidates insertObject: word atIndex: 0];
  [_notes insertObject: note atIndex: 0];
  [_spans insertObject: span atIndex: 0];
  [_keys insertObject: key atIndex: 0];
  [_ids insertObject: n atIndex: 0];
}

- (NBSegment *) copySegment
{
  [self _pad];
  NBSegment *s = [NBSegment new];
  [s setReading: _reading];
  [s setCandidates: [NSMutableArray array]];
  for (NSUInteger i = 0; i < [_candidates count]; i++)
    [s addCandidate: [_candidates objectAtIndex: i] note: [self noteAt: i]
	       span: [self spanAt: i] key: [self keyAt: i] id: [self idAt: i]];
  [s setIndex: _index];
  [s setFormIndex: _formIndex];
  [s setComplete: _complete];
  return s;
}
@end

@implementation NBConversion
@end

@implementation NBEngineClient
{
  NSString *_engine;
  int _fd;
  BOOL _noSession;		/* the server has no v4 session */
  NSString *_optionsSent;	/* OPTIONS sent on this connection */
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
  _optionsSent = nil;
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
      /* The options, once on each connection (a server started again has
	 its defaults). */
      if (_options != nil && !_noSession && ![line hasPrefix: @"OPTIONS\t"]
	  && ![_options isEqual: _optionsSent])
	{
	  _optionsSent = [_options copy];
	  [self _request: [@"OPTIONS\t" stringByAppendingString: _options]];
	  if (_fd < 0)
	    continue;
	}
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
	{
	  /* An engine server of before v4. */
	  if ([head hasPrefix: @"ERR\tunknown command"])
	    _noSession = YES;
	  return nil;
	}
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

/* -- v4: the session of the connection -------------------------------- */

- (BOOL) hasSession { return !_noSession; }

- (NSArray *) _session: (NSString *)cmd keys: (NSString *)keys context: (NSString *)context
{
  if (_noSession)
    return nil;
  return [self _request: [NSString stringWithFormat: @"%@\t%@\t%@", cmd,
				   clean(context ? context : @""), clean(keys)]];
}

- (NSArray *) suggestionsForKeys: (NSString *)keys leftContext: (NSString *)context
{
  NSArray *lines = [self _session: @"TYPE" keys: keys context: context];
  if (lines == nil)
    return nil;
  NSMutableArray *a = [NSMutableArray array];
  for (NSString *l in lines)
    {
      NSArray *f = [l componentsSeparatedByString: @"\t"];
      if ([[f objectAtIndex: 0] length] == 0)
	continue;
      [a addObject: [NSArray arrayWithObjects: [f objectAtIndex: 0],
			     [f count] > 1 ? [f objectAtIndex: 1] : @"", nil]];
    }
  return a;
}

/* SPACE's and ENTER's lines (PROTOCOL.md v4). */
static NBConversion *
conversion_from(NSArray *lines)
{
  if (lines == nil)
    return nil;
  NBConversion *v = [NBConversion new];
  NSMutableArray *segs = [NSMutableArray array];
  NBSegment *first = nil;
  NSString *shown = nil;
  NSInteger n = 0;
  for (NSString *l in lines)
    {
      NSArray *f = [l componentsSeparatedByString: @"\t"];
      NSUInteger nf = [f count];
      NSString *kind = [f objectAtIndex: 0];
      if ([kind isEqual: @"S"] && nf >= 3)
	{
	  NBSegment *s = [NBSegment new];
	  [s setReading: [f objectAtIndex: 1]];
	  [s setCandidates: [NSMutableArray arrayWithObject: [f objectAtIndex: 2]]];
	  [segs addObject: s];
	}
      else if ([kind isEqual: @"C"] && nf >= 2 && [segs count] > 0)
	{
	  if (first == nil)
	    {
	      /* The first segment's whole list replaces its value (S). */
	      first = [segs objectAtIndex: 0];
	      shown = [[first candidates] objectAtIndex: 0];
	      [first setCandidates: [NSMutableArray array]];
	      [first setComplete: YES];
	    }
	  [first addCandidate: [f objectAtIndex: 1]
			 note: nf >= 4 ? [f objectAtIndex: 3] : @""
			 span: nf >= 3 ? [[f objectAtIndex: 2] integerValue] : 1
			  key: nf >= 5 ? [f objectAtIndex: 4] : @""
			   id: n++];
	}
      else if ([kind isEqual: @"H"] && nf >= 2 && [[f objectAtIndex: 1] length] > 0)
	[v setHint: [f objectAtIndex: 1]];
      else if ([kind isEqual: @"R"])
	[v setResult: nf >= 2 ? [f objectAtIndex: 1] : @""];
    }
  if (first != nil)
    {
      /* Mozc's choice, as the preedit shows it. */
      NSUInteger at = [[first candidates] indexOfObject: shown];
      if (at == NSNotFound)
	{
	  [first moveToFront: shown];
	  at = 0;
	}
      [first setIndex: (NSInteger)at];
    }
  [v setSegments: segs];
  if ([v result] == nil && [segs count] == 0)
    return nil;
  return v;
}

- (NBConversion *) convertKeys: (NSString *)keys leftContext: (NSString *)context
{
  return conversion_from([self _session: @"SPACE" keys: keys context: context]);
}

- (NBConversion *) enterKeys: (NSString *)keys leftContext: (NSString *)context
{
  return conversion_from([self _session: @"ENTER" keys: keys context: context]);
}

- (void) commitKeys: (NSString *)keys leftContext: (NSString *)context
		how: (NSString *)how arg: (NSString *)arg values: (NSArray *)values
{
  if (_noSession)
    return;
  NSMutableString *line = [NSMutableString stringWithFormat: @"COMMIT\t%@\t%@\t%@",
					    clean(context ? context : @""), clean(keys), how];
  if (arg != nil)
    [line appendFormat: @"\t%@", clean(arg)];
  for (NSString *v in values)
    [line appendFormat: @"\t%@", clean(v)];
  [self _request: line];
}

- (void) cancelComposition
{
  if (!_noSession)
    [self _request: @"CANCEL"];
}

@end
