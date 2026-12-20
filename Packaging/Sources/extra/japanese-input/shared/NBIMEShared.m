#import "NBIMEShared.h"
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

NSString * const NBIMEDomain = @"org.nextbsd.NBInputMethod";
NSString * const NBIMEStateNotification = @"org.nextbsd.NBInputMethod.state";
NSString * const NBIMESetEngineRequest = @"org.nextbsd.NBInputMethod.setEngine";
NSString * const NBIMESetEnabledRequest = @"org.nextbsd.NBInputMethod.setEnabled";
NSString * const NBIMEQueryRequest = @"org.nextbsd.NBInputMethod.query";
NSString * const NBIMESettingsChanged = @"org.nextbsd.NBInputMethod.settingsChanged";

NSString * const NBIMEDockExtraIdentifier = @"org.nextbsd.dockextra.nbime";
NSString * const NBIMEDockSetExtraHidden = @"org.nextbsd.Dock.SetExtraHidden";
NSString * const NBIMEDockExtrasChanged = @"org.nextbsd.Dock.ExtrasChanged";

NSString *
NBIMEPunctuationComma(NSInteger style)
{
  return (style == NBIMEPunctuationFullWidth || style == NBIMEPunctuationMixed1)
    ? @"，" : @"、";
}

NSString *
NBIMEPunctuationPeriod(NSInteger style)
{
  return (style == NBIMEPunctuationFullWidth || style == NBIMEPunctuationMixed2)
    ? @"．" : @"。";
}

/* The settings file. Read and written here directly, not through
   NSUserDefaults: GNUstep's keeps another domain as it first read it, so
   one process wouldn't see another's change (and could write its stale
   copy back over it). */
static NSString *
settings_path(void)
{
  NSString *dir = [[NSSearchPathForDirectoriesInDomains(NSLibraryDirectory,
							 NSUserDomainMask, YES)
		     firstObject] stringByAppendingPathComponent: @"Preferences"];
  return [dir stringByAppendingPathComponent:
		[NBIMEDomain stringByAppendingPathExtension: @"plist"]];
}

static NSDictionary *
saved_settings(void)
{
  NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile: settings_path()];
  return d ? d : [NSDictionary dictionary];
}

/* The settings file's change time in nanoseconds and its inode (a file
   written atomically is a new one), "" when there is none: a process
   compares it to see another's change, even one made in the same second. */
NSString *
NBIMESettingsStamp(void)
{
  struct stat st;
  if (stat([settings_path() fileSystemRepresentation], &st) != 0)
    return @"";
  return [NSString stringWithFormat: @"%ld.%09ld:%lu",
		   (long)st.st_mtim.tv_sec, (long)st.st_mtim.tv_nsec,
		   (unsigned long)st.st_ino];
}

NSString *
NBIMEEngineOptions(void)
{
  NSDictionary *s = NBIMESettings();
  BOOL learning = [[s objectForKey: @"Learning"] boolValue];
  return [NSString stringWithFormat:
    @"typo=%d\ttypo_suggest=%d\ttypo_convert=%d\ttypo_enter=%d\t"
    @"typo_learn=%d\ttypo_strength=%d\tsuggest=%d\tlearn=%d",
    [[s objectForKey: @"TypoCorrection"] boolValue],
    [[s objectForKey: @"TypoSuggest"] boolValue],
    [[s objectForKey: @"TypoConvert"] boolValue],
    [[s objectForKey: @"TypoEnter"] boolValue],
    [[s objectForKey: @"TypoLearn"] boolValue] && learning,
    (int)[[s objectForKey: @"TypoStrength"] integerValue],
    (int)[[s objectForKey: @"SuggestCount"] integerValue], learning];
}

NSDictionary *
NBIMESettings(void)
{
  NSMutableDictionary *s = [NSMutableDictionary dictionaryWithObjectsAndKeys:
    @"mozc", @"Engine",
    [NSNumber numberWithBool: YES], @"Zenzai",
    @"small", @"ZenzaiModel",
    [NSNumber numberWithInteger: NBIMEPunctuationJapanese], @"Punctuation",
    [NSNumber numberWithBool: YES], @"FullWidthSpace",
    [NSNumber numberWithBool: NO], @"StartInJapanese",
    [NSNumber numberWithBool: YES], @"CommandTap",
    [NSNumber numberWithBool: YES], @"Learning",
    /* Mozlumi's typo fixes and the suggestions while typing (v4) */
    [NSNumber numberWithInteger: 3], @"SuggestCount",
    [NSNumber numberWithBool: YES], @"TypoCorrection",
    [NSNumber numberWithBool: YES], @"TypoSuggest",
    [NSNumber numberWithBool: YES], @"TypoConvert",
    [NSNumber numberWithBool: YES], @"TypoEnter",
    [NSNumber numberWithBool: YES], @"TypoLearn",
    [NSNumber numberWithInteger: 0], @"TypoStrength",
    @"ctrl-space", @"ToggleKey",
    NBIMEDefaultExcludedApps(), @"ExcludedApps", nil];
  [s addEntriesFromDictionary: saved_settings()];
  return s;
}

NSArray *
NBIMEDefaultExcludedApps(void)
{
  return [NSArray arrayWithObjects: @"Dock", @"WorkspaceBackground", nil];
}

BOOL
NBIMEExcludedHere(void)
{
  id list = NBIMESetting(@"ExcludedApps");
  NSString *me = [[NSProcessInfo processInfo] processName];
  if ([list isKindOfClass: [NSArray class]] && [list containsObject: me])
    return YES;
  /* A Terminal whose TerminalView reads keys itself is left out; one with
     input method support (gershwin-terminal's NSTextInput) takes it. */
  Class tv = NSClassFromString(@"TerminalView");
  return [me isEqual: @"Terminal"] && tv != Nil
    && ![tv instancesRespondToSelector: @selector(setMarkedText:selectedRange:)];
}

id
NBIMESetting(NSString *key)
{
  return [NBIMESettings() objectForKey: key];
}

void
NBIMESetSetting(NSString *key, id value)
{
  NSMutableDictionary *s = [NSMutableDictionary dictionaryWithDictionary: saved_settings()];
  [s setObject: value forKey: key];
  [[NSFileManager defaultManager]
    createDirectoryAtPath: [settings_path() stringByDeletingLastPathComponent]
    withIntermediateDirectories: YES attributes: nil error: NULL];
  if (![s writeToFile: settings_path() atomically: YES])
    NSLog(@"NBInputMethod: can't write %@", settings_path());
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: NBIMESettingsChanged object: nil
		userInfo: [NSDictionary dictionaryWithObject: key forKey: @"Key"]
      deliverImmediately: YES];
}

NSString *
NBIMEEngineRequest(NSString *engine, NSString *line)
{
  struct sockaddr_un sa;
  memset(&sa, 0, sizeof sa);
  sa.sun_family = AF_UNIX;
  snprintf(sa.sun_path, sizeof sa.sun_path, "/tmp/nbime-%u/%s.sock",
	   (unsigned)getuid(), [engine UTF8String]);
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0)
    return nil;
  struct timeval tv = { 1, 0 };
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
  int one = 1;
#ifdef SO_NOSIGPIPE
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#else
  (void)one;		/* Linux: send(MSG_NOSIGNAL) */
#endif
  if (connect(fd, (struct sockaddr *)&sa, sizeof sa) != 0)
    {
      close(fd);
      return nil;
    }
  NSData *req = [[line stringByAppendingString: @"\n"] dataUsingEncoding: NSUTF8StringEncoding];
  if (send(fd, [req bytes], [req length], MSG_NOSIGNAL) != (ssize_t)[req length])
    {
      close(fd);
      return nil;
    }
  char buf[256];
  size_t n = 0;
  while (n < sizeof buf - 1)
    {
      ssize_t r = read(fd, buf + n, 1);
      if (r <= 0 || buf[n] == '\n')
	break;
      n++;
    }
  close(fd);
  buf[n] = '\0';
  return n > 0 ? [NSString stringWithUTF8String: buf] : nil;
}

NSString *
NBIMEZenzaiState(void)
{
  NSString *r = NBIMEEngineRequest(@"mozlumi", @"STATUS");
  NSRange eq = [r rangeOfString: @"zenzai="];
  return eq.location == NSNotFound ? nil : [r substringFromIndex: NSMaxRange(eq)];
}

NSString *
NBIMEProgramDir(void)
{
  NSString *home = [NSHomeDirectory() stringByAppendingPathComponent: @"Library/NBIME"];
  if ([[NSFileManager defaultManager] isExecutableFileAtPath:
	 [home stringByAppendingPathComponent: @"bin/nbime-start.sh"]])
    return home;
  return @"/usr/lib/nbime";
}

BOOL
NBIMERunStartScript(NSString *arg)
{
  NSString *script = [NBIMEProgramDir() stringByAppendingPathComponent:
					  @"bin/nbime-start.sh"];
  if (![[NSFileManager defaultManager] isExecutableFileAtPath: script])
    return NO;
  [NSTask launchedTaskWithLaunchPath: @"/bin/sh"
			   arguments: [NSArray arrayWithObjects: script, arg, nil]];
  return YES;
}

BOOL
NBIMEDockExtraShown(void)
{
  NSString *dock = [[settings_path() stringByDeletingLastPathComponent]
		     stringByAppendingPathComponent: @"Dock.plist"];
  NSArray *hidden = [[NSDictionary dictionaryWithContentsOfFile: dock]
		      objectForKey: @"DockExtrasHidden"];
  return ![hidden containsObject: NBIMEDockExtraIdentifier];
}

void
NBIMESetDockExtraShown(BOOL shown)
{
  /* The Dock shows or hides it at once and saves its list
     (DockExtrasSettings.h). */
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: NBIMEDockSetExtraHidden object: nil
		userInfo: [NSDictionary dictionaryWithObjectsAndKeys:
					  NBIMEDockExtraIdentifier, @"identifier",
					[NSNumber numberWithBool: !shown], @"hidden", nil]
      deliverImmediately: YES];
}

/* ------------------------------------------------------------------ */
/* User dictionary and learning                                        */

static NSString *
nbime_dir(void)
{
  return [NSHomeDirectory() stringByAppendingPathComponent: @"Library/NBIME"];
}

NSArray *
NBIMEUserDictKinds(void)
{
  return [NSArray arrayWithObjects: @"名詞", @"人名", @"地名", nil];
}

static NSString *
userdict_path(void)
{
  return [nbime_dir() stringByAppendingPathComponent: @"userdict.tsv"];
}

static NSString *
tsv_field(NSString *s)
{
  s = [s stringByReplacingOccurrencesOfString: @"\t" withString: @" "];
  s = [s stringByReplacingOccurrencesOfString: @"\n" withString: @" "];
  return [s stringByTrimmingCharactersInSet:
	      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

NSArray *
NBIMEUserDictEntries(void)
{
  NSString *text = [NSString stringWithContentsOfFile: userdict_path()
					     encoding: NSUTF8StringEncoding
						error: NULL];
  NSMutableArray *out = [NSMutableArray array];
  for (NSString *line in [text componentsSeparatedByString: @"\n"])
    {
      NSArray *f = [line componentsSeparatedByString: @"\t"];
      if ([f count] < 2 || [line hasPrefix: @"#"]
	  || [[f objectAtIndex: 0] length] == 0 || [[f objectAtIndex: 1] length] == 0)
	continue;
      NSString *kind = [f count] > 2 ? [f objectAtIndex: 2] : @"名詞";
      if (![NBIMEUserDictKinds() containsObject: kind])
	kind = @"名詞";
      [out addObject: [NSDictionary dictionaryWithObjectsAndKeys:
				      [f objectAtIndex: 0], @"Reading",
				    [f objectAtIndex: 1], @"Word", kind, @"Kind", nil]];
    }
  return out;
}

BOOL
NBIMESetUserDictEntries(NSArray *entries)
{
  NSMutableString *text = [NSMutableString stringWithString:
    @"# NBInputMethod user dictionary: reading<TAB>word<TAB>kind (名詞 人名 地名)\n"];
  for (NSDictionary *e in entries)
    {
      NSString *r = tsv_field([e objectForKey: @"Reading"]);
      NSString *w = tsv_field([e objectForKey: @"Word"]);
      NSString *k = [e objectForKey: @"Kind"];
      if ([r length] == 0 || [w length] == 0)
	continue;
      [text appendFormat: @"%@\t%@\t%@\n", r, w, k ? k : @"名詞"];
    }
  [[NSFileManager defaultManager] createDirectoryAtPath: nbime_dir()
			    withIntermediateDirectories: YES attributes: nil error: NULL];
  BOOL ok = [text writeToFile: userdict_path() atomically: YES
		     encoding: NSUTF8StringEncoding error: NULL];
  NBIMEEngineRequest(@"mozc", @"USERDICT");
  NBIMEEngineRequest(@"mozlumi", @"USERDICT");
  return ok;
}

NSString *
NBIMELearningPath(void)
{
  return [nbime_dir() stringByAppendingPathComponent: @"learning.plist"];
}

void
NBIMEResetLearning(void)
{
  [[NSFileManager defaultManager] removeItemAtPath: NBIMELearningPath() error: NULL];
}

NSArray *
NBIMEToggleKeys(void)
{
  return [NSArray arrayWithObjects: @"ctrl-space", @"ctrl-shift-space",
		  @"alt-grave", @"none", nil];
}

NSString *
NBIMEToggleKeyName(NSString *key)
{
  if ([key isEqual: @"ctrl-shift-space"])
    return @"Ctrl+Shift+Space";
  if ([key isEqual: @"alt-grave"])
    return @"Alt+`";
  if ([key isEqual: @"none"])
    return @"なし";
  return @"Ctrl+Space";
}

NSString *
NBIMECurrentToggleKeyName(void)
{
  return NBIMEToggleKeyName(NBIMESetting(@"ToggleKey"));
}
