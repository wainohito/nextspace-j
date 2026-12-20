/* What the IME (frontend), the Dock extra and the settings app share:
   the settings, the notifications between them, and the engine servers.
   Each of them compiles NBIMEShared.m in (Shared.m includes it). */
#import <Foundation/Foundation.h>

/* The settings: the defaults domain org.nextbsd.NBInputMethod.
     Engine           NSString  azookey | anthy            (anthy)
     Zenzai           BOOL      Zenzai on in azooKey        (YES)
     ZenzaiModel      NSString  small | xsmall              (small)
     Punctuation      NSInteger NBIMEPunctuation...         (0: 、。)
     FullWidthSpace   BOOL      Space types U+3000 in
                                Japanese mode               (YES)
     StartInJapanese  BOOL      new apps start in Japanese  (NO)
     CommandTap       BOOL      left ⌘ alone: off (英数), right
                                ⌘ alone: on (かな)             (YES)
     Learning         BOOL      remember the candidates chosen (YES)
     ToggleKey        NSString  the key that switches Japanese input
                                on and off (NBIMEToggleKeys)  (ctrl-space)
     ExcludedApps     NSArray   process names the IME stays
                                out of, though loaded in
                                every app (NBIMEDefaultExcludedApps) */
extern NSString * const NBIMEDomain;

/* Apps the IME stays out of by default: the Dock (its own extra shows the
   state of the app in front, which the Dock is not), the desktop, and
   Terminal (its view reads keys itself, past the input manager). */
NSArray *NBIMEDefaultExcludedApps(void);
/* YES when this process is one of ExcludedApps. */
BOOL NBIMEExcludedHere(void);

/* Distributed notifications. */
extern NSString * const NBIMEStateNotification;	/* app -> Dock */
extern NSString * const NBIMESetEngineRequest;		/* -> apps */
extern NSString * const NBIMESetEnabledRequest;		/* -> one app */
extern NSString * const NBIMEQueryRequest;		/* -> the app in front */
extern NSString * const NBIMESettingsChanged;		/* -> apps, Dock */

/* The Dock's own: show or hide an extra (apps-dock DockExtrasSettings.h). */
extern NSString * const NBIMEDockExtraIdentifier;
extern NSString * const NBIMEDockSetExtraHidden;
extern NSString * const NBIMEDockExtrasChanged;

/* The punctuation styles: what "," and "." type. */
enum { NBIMEPunctuationJapanese = 0,	/* 、。 */
       NBIMEPunctuationFullWidth,	/* ，． */
       NBIMEPunctuationMixed1,		/* ，。 */
       NBIMEPunctuationMixed2,		/* 、． */
       NBIMEPunctuationCount };
NSString *NBIMEPunctuationComma(NSInteger style);
NSString *NBIMEPunctuationPeriod(NSInteger style);

/* The settings, read again from disk; with the defaults filled in. */
NSDictionary *NBIMESettings(void);
NSString *NBIMESettingsStamp(void);
/* The settings the engine servers apply (PROTOCOL.md OPTIONS, v4), as
   core/nbcore.c sends them. */
NSString *NBIMEEngineOptions(void);
id NBIMESetting(NSString *key);
/* Writes one setting and tells the apps and the Dock. */
void NBIMESetSetting(NSString *key, id value);

/* One request line to an engine server, the first reply line or nil
   (no server). 1 s timeouts: fine on a main thread. */
NSString *NBIMEEngineRequest(NSString *engine, NSString *line);
/* "on", "off", "none" (no model loaded) or nil (no server). */
NSString *NBIMEZenzaiState(void);

/* Where the servers, dictionaries and models are: ~/Library/NBIME when
   install.sh put them there (bin/nbime-start.sh), else
   /Local/Library/NBIME (the NextBSD-ja-input package). The user's own
   files (learning, user dictionary) are always in ~/Library/NBIME. */
NSString *NBIMEProgramDir(void);

/* Runs NBIMEProgramDir()/bin/nbime-start.sh [arg] (nil: start what isn't
   running; "restart"). NO when it isn't installed. */
BOOL NBIMERunStartScript(NSString *arg);

/* The Japanese Input extra shown in the Dock (not in its
   DockExtrasHidden list), and showing or hiding it. */
BOOL NBIMEDockExtraShown(void);
void NBIMESetDockExtraShown(BOOL shown);

/* The user dictionary: ~/Library/NBIME/userdict.tsv, one word a line,
   reading (hiragana) TAB word TAB kind (名詞, 人名, 地名). Both engine
   servers read it when they start and on USERDICT (PROTOCOL.md). */
NSArray *NBIMEUserDictKinds(void);
/* Dictionaries with Reading, Word and Kind, in file order. */
NSArray *NBIMEUserDictEntries(void);
/* Writes them and tells the running servers. */
BOOL NBIMESetUserDictEntries(NSArray *entries);

/* Learning (the IME's, for both engines): ~/Library/NBIME/learning.plist. */
NSString *NBIMELearningPath(void);
void NBIMEResetLearning(void);

/* ToggleKey values: ctrl-space, ctrl-shift-space, alt-grave, none. */
NSArray *NBIMEToggleKeys(void);
/* How a ToggleKey value is written ("Ctrl+Space"; "なし" for none). */
NSString *NBIMEToggleKeyName(NSString *key);
/* The current one's name. */
NSString *NBIMECurrentToggleKeyName(void);
