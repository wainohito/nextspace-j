#import "NBLearning.h"
#import "NBIMEShared.h"
#include <sys/stat.h>

/* The most readings kept: past this, the ones used longest ago go. */
#define MAX_ENTRIES 5000

static NSInteger
by_last_use(id a, id b, void *entries)
{
  NSDictionary *e = (__bridge NSDictionary *)entries;
  return [[[e objectForKey: a] objectAtIndex: 1]
	   compare: [[e objectForKey: b] objectAtIndex: 1]];
}

@implementation NBLearning
{
  /* reading -> [word, last used (seconds since 2001)] */
  NSMutableDictionary *_entries;
  struct timespec _mtime;
  BOOL _loaded;
}

+ (NBLearning *) sharedLearning
{
  static NBLearning *shared;
  if (shared == nil)
    shared = [NBLearning new];
  return shared;
}

static struct timespec
file_mtime(NSString *path)
{
  struct stat st;
  struct timespec none = { 0, 0 };
  return stat([path fileSystemRepresentation], &st) == 0 ? st.st_mtim : none;
}

/* Another app may have learned (or the settings reset it): read the
   file again when it changed. */
- (void) _sync
{
  NSString *path = NBIMELearningPath();
  struct timespec m = file_mtime(path);
  if (_loaded && m.tv_sec == _mtime.tv_sec && m.tv_nsec == _mtime.tv_nsec)
    return;
  NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile: path];
  _entries = d ? [d mutableCopy] : [NSMutableDictionary dictionary];
  _mtime = m;
  _loaded = YES;
}

- (BOOL) _on
{
  return [NBIMESetting(@"Learning") boolValue];
}

- (NSString *) wordForReading: (NSString *)reading
{
  if (![self _on] || [reading length] == 0)
    return nil;
  [self _sync];
  NSArray *e = [_entries objectForKey: reading];
  return [e count] > 0 ? [e objectAtIndex: 0] : nil;
}

- (void) learnWord: (NSString *)word forReading: (NSString *)reading
{
  if (![self _on] || [reading length] == 0 || [word length] == 0)
    return;
  [self _sync];
  [_entries setObject: [NSArray arrayWithObjects: word,
				[NSNumber numberWithDouble: [NSDate timeIntervalSinceReferenceDate]], nil]
	       forKey: reading];
  if ([_entries count] > MAX_ENTRIES)
    {
      NSArray *old = [[_entries allKeys] sortedArrayUsingFunction: by_last_use
							  context: (__bridge void *)_entries];
      [_entries removeObjectsForKeys:
		  [old subarrayWithRange: NSMakeRange(0, [_entries count] - MAX_ENTRIES)]];
    }
  NSString *path = NBIMELearningPath();
  [[NSFileManager defaultManager] createDirectoryAtPath: [path stringByDeletingLastPathComponent]
			    withIntermediateDirectories: YES attributes: nil error: NULL];
  [_entries writeToFile: path atomically: YES];
  _mtime = file_mtime(path);
}

@end
