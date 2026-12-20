/* NBEngineClient: talks to an engine server (../PROTOCOL.md). */
#import <Foundation/Foundation.h>

/* One bunsetsu of a conversion. */
@interface NBSegment : NSObject
@property (nonatomic, copy) NSString *reading;		/* hiragana */
@property (nonatomic, strong) NSMutableArray *candidates;	/* best first */
@property (nonatomic) NSInteger index;			/* chosen candidate */
/* YES once the full candidate list was asked for (CANDIDATES). */
@property (nonatomic) BOOL complete;
/* The candidate F6–F10 picked (a display form, not learned); -1: none. */
@property (nonatomic) NSInteger formIndex;
- (NSString *) text;					/* the chosen one */
/* For each candidate (v4, NEXTSPACE-J; candidates added at the end have
   none): its note ("補正"..., "" none), the segments it takes the place
   of, its reading when another ("" none), its number in SPACE's list
   (-1 none). Change the list before them with -moveToFront:. */
- (NSString *) noteAt: (NSInteger)i;
- (NSInteger) spanAt: (NSInteger)i;
- (NSString *) keyAt: (NSInteger)i;
- (NSInteger) idAt: (NSInteger)i;
- (NSArray *) notes;
- (void) addCandidate: (NSString *)value note: (NSString *)note span: (NSInteger)span
		  key: (NSString *)key id: (NSInteger)n;
/* `word` first (as learned), what it has with it too. */
- (void) moveToFront: (NSString *)word;
- (NBSegment *) copySegment;
@end

/* A conversion of the engine's session (v4 SPACE and ENTER): the
   segments (the first with every candidate and their notes), Mozlumi's
   badge ("補正：..." without the label, or nil); after ENTER the text
   committed instead (result, nil when not). */
@interface NBConversion : NSObject
@property (nonatomic, strong) NSMutableArray *segments;
@property (nonatomic, copy) NSString *hint;
@property (nonatomic, copy) NSString *result;
@end

@interface NBEngineClient : NSObject

/* "mozc" or "mozlumi": the socket is /tmp/nbime-<uid>/<engine>.sock */
- (instancetype) initWithEngine: (NSString *)engine;
@property (nonatomic, readonly) NSString *engine;

/* Splits `kana` into segments, the first ones with the lengths in
   `fixed` (NSNumbers, characters); nil when the server can't be reached. */
- (NSArray *) segmentsForKana: (NSString *)kana
		  leftContext: (NSString *)context
		 fixedLengths: (NSArray *)fixed;
/* The same, with the keys as typed (protocol v3, NEXTSPACE-J): Mozc and
   Mozlumi type them, so that Mozlumi can fix romaji typos. The readings
   of the segments then may differ from `kana`. */
- (NSArray *) segmentsForKana: (NSString *)kana
		  leftContext: (NSString *)context
		 fixedLengths: (NSArray *)fixed
		       romaji: (NSString *)romaji;

/* Every candidate for one segment's reading. */
- (NSArray *) candidatesForReading: (NSString *)reading
		       leftContext: (NSString *)context;

/* v4 (NEXTSPACE-J): the session nbime-mozc and nbime-mozlumi keep for the
   connection, as Mozc's own: the keys as typed go in, Mozlumi fixes their
   typos and learns what is committed. NO/nil when the engine has none. */
- (BOOL) hasSession;
/* TYPE: the suggestions, each [value, note]. */
- (NSArray *) suggestionsForKeys: (NSString *)keys leftContext: (NSString *)context;
- (NBConversion *) convertKeys: (NSString *)keys leftContext: (NSString *)context;
- (NBConversion *) enterKeys: (NSString *)keys leftContext: (NSString *)context;
/* COMMIT: how "C" (arg: the first segment's candidate id), "S" (arg: the
   segments' lengths, comma separated; values: their text), "P" (arg: the
   suggestion), "K" (the composition as it is). */
- (void) commitKeys: (NSString *)keys leftContext: (NSString *)context
		how: (NSString *)how arg: (NSString *)arg values: (NSArray *)values;
- (void) cancelComposition;
/* OPTIONS (key=value, tab separated), sent on every new connection. */
@property (nonatomic, copy) NSString *options;

@end
