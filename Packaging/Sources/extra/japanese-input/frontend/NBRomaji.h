/* NBRomaji: incremental romaji -> hiragana composer. It keeps the keys
   as typed next to the kana they made, for the alphanumeric forms
   (F9/F10). */
#import <Foundation/Foundation.h>

@interface NBRomaji : NSObject

/* Converted kana so far, and the romaji still waiting for more keys. */
@property (nonatomic, readonly) NSString *kana;
@property (nonatomic, readonly) NSString *pending;
/* Every key as typed (case kept), for F9/F10. */
@property (nonatomic, readonly) NSString *raw;

- (void) appendCharacter: (unichar)c;
/* c as it is, not romaji (a letter typed with Shift, and those after it). */
- (void) appendLiteral: (unichar)c;
/* Turns a trailing "n" into "ん" and keeps any other leftover as typed. */
- (void) flush;
/* Removes the last pending romaji letter, or else the last kana. */
- (void) deleteBackward;
- (void) reset;
/* Replaces everything with `kana` (an engine fixed the reading). */
- (void) setKana: (NSString *)kana;
- (BOOL) isEmpty;
/* kana + pending, what the preedit shows. */
- (NSString *) displayString;

+ (NSString *) katakanaFromHiragana: (NSString *)s;
+ (NSString *) hiraganaFromKatakana: (NSString *)s;
+ (NSString *) halfwidthKatakanaFromHiragana: (NSString *)s;
+ (NSString *) fullwidthFromASCII: (NSString *)s;
/* Romaji that would type `s` (for F9/F10 on one segment). */
+ (NSString *) romajiFromHiragana: (NSString *)s;
/* What "," and "." type: 、。 (the default), ，．, and so on. */
+ (void) setComma: (NSString *)comma period: (NSString *)period;

@end
