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

@end
