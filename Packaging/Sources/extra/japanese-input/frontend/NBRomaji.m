#import "NBRomaji.h"

static NSDictionary *table;	/* romaji -> kana */
static NSSet *prefixes;		/* every proper prefix of a key */
static NSDictionary *reverse;	/* kana -> shortest romaji */

static void
build_table(void)
{
  /* Pairs: romaji, kana. */
  static const char *pairs[] = {
    "a","あ","i","い","u","う","e","え","o","お",
    "ka","か","ki","き","ku","く","ke","け","ko","こ",
    "sa","さ","si","し","shi","し","su","す","se","せ","so","そ",
    "ta","た","ti","ち","chi","ち","tu","つ","tsu","つ","te","て","to","と",
    "na","な","ni","に","nu","ぬ","ne","ね","no","の",
    "ha","は","hi","ひ","hu","ふ","fu","ふ","he","へ","ho","ほ",
    "ma","ま","mi","み","mu","む","me","め","mo","も",
    "ya","や","yu","ゆ","yo","よ","ye","いぇ",
    "ra","ら","ri","り","ru","る","re","れ","ro","ろ",
    "la","ぁ","li","ぃ","lu","ぅ","le","ぇ","lo","ぉ",
    "xa","ぁ","xi","ぃ","xu","ぅ","xe","ぇ","xo","ぉ",
    "wa","わ","wi","うぃ","we","うぇ","wo","を","nn","ん","n'","ん","xn","ん",
    "ga","が","gi","ぎ","gu","ぐ","ge","げ","go","ご",
    "za","ざ","zi","じ","ji","じ","zu","ず","ze","ぜ","zo","ぞ",
    "da","だ","di","ぢ","du","づ","de","で","do","ど",
    "ba","ば","bi","び","bu","ぶ","be","べ","bo","ぼ",
    "pa","ぱ","pi","ぴ","pu","ぷ","pe","ぺ","po","ぽ",
    "va","ゔぁ","vi","ゔぃ","vu","ゔ","ve","ゔぇ","vo","ゔぉ",
    "kya","きゃ","kyi","きぃ","kyu","きゅ","kye","きぇ","kyo","きょ",
    "gya","ぎゃ","gyi","ぎぃ","gyu","ぎゅ","gye","ぎぇ","gyo","ぎょ",
    "sya","しゃ","syu","しゅ","sye","しぇ","syo","しょ",
    "sha","しゃ","shu","しゅ","she","しぇ","sho","しょ",
    "zya","じゃ","zyu","じゅ","zye","じぇ","zyo","じょ",
    "ja","じゃ","ju","じゅ","je","じぇ","jo","じょ",
    "jya","じゃ","jyu","じゅ","jye","じぇ","jyo","じょ",
    "tya","ちゃ","tyu","ちゅ","tye","ちぇ","tyo","ちょ",
    "cha","ちゃ","chu","ちゅ","che","ちぇ","cho","ちょ",
    "cya","ちゃ","cyu","ちゅ","cye","ちぇ","cyo","ちょ",
    "dya","ぢゃ","dyu","ぢゅ","dye","ぢぇ","dyo","ぢょ",
    "tha","てゃ","thi","てぃ","thu","てゅ","the","てぇ","tho","てょ",
    "dha","でゃ","dhi","でぃ","dhu","でゅ","dhe","でぇ","dho","でょ",
    "twu","とぅ","dwu","どぅ",
    "nya","にゃ","nyi","にぃ","nyu","にゅ","nye","にぇ","nyo","にょ",
    "hya","ひゃ","hyi","ひぃ","hyu","ひゅ","hye","ひぇ","hyo","ひょ",
    "bya","びゃ","byi","びぃ","byu","びゅ","bye","びぇ","byo","びょ",
    "pya","ぴゃ","pyi","ぴぃ","pyu","ぴゅ","pye","ぴぇ","pyo","ぴょ",
    "fa","ふぁ","fi","ふぃ","fe","ふぇ","fo","ふぉ","fyu","ふゅ",
    "mya","みゃ","myi","みぃ","myu","みゅ","mye","みぇ","myo","みょ",
    "rya","りゃ","ryi","りぃ","ryu","りゅ","rye","りぇ","ryo","りょ",
    "lya","ゃ","lyu","ゅ","lyo","ょ","xya","ゃ","xyu","ゅ","xyo","ょ",
    "ltu","っ","xtu","っ","ltsu","っ","lwa","ゎ","xwa","ゎ",
    "lka","ゕ","lke","ゖ","xka","ゕ","xke","ゖ",
    "wha","うぁ","whi","うぃ","whe","うぇ","who","うぉ",
    "kwa","くぁ","gwa","ぐぁ","tsa","つぁ","tsi","つぃ","tse","つぇ","tso","つぉ",
    "-","ー",",","、",".","。","[","「","]","」","~","〜","/","・",
    "?","？","!","！",
    "zh","←","zj","↓","zk","↑","zl","→","z.","…","z-","〜","z/","・",
    NULL
  };
  NSMutableDictionary *t = [NSMutableDictionary dictionary];
  NSMutableDictionary *r = [NSMutableDictionary dictionary];
  NSMutableSet *p = [NSMutableSet set];
  for (int i = 0; pairs[i] != NULL; i += 2)
    {
      NSString *k = [NSString stringWithUTF8String: pairs[i]];
      NSString *v = [NSString stringWithUTF8String: pairs[i + 1]];
      [t setObject: v forKey: k];
      NSString *old = [r objectForKey: v];
      if (old == nil || [k length] < [old length])
	[r setObject: k forKey: v];
      for (NSUInteger l = 1; l < [k length]; l++)
	[p addObject: [k substringToIndex: l]];
    }
  table = [t copy];
  prefixes = [p copy];
  reverse = [r copy];
}

/* Romaji for kana left behind by a deletion ("きゃ" -> "き" -> "ki"). */
static NSString *
romanize(NSString *kana)
{
  NSMutableString *out = [NSMutableString string];
  NSUInteger i = 0, n = [kana length];
  while (i < n)
    {
      NSString *two = (i + 1 < n) ? [kana substringWithRange: NSMakeRange(i, 2)] : nil;
      NSString *r = two ? [reverse objectForKey: two] : nil;
      if (r != nil)
	{
	  [out appendString: r];
	  i += 2;
	  continue;
	}
      NSString *one = [kana substringWithRange: NSMakeRange(i, 1)];
      r = [reverse objectForKey: one];
      [out appendString: r ? r : one];
      i++;
    }
  return out;
}

@implementation NBRomaji
{
  NSMutableArray *_chunkKana;	/* each emitted piece of kana ... */
  NSMutableArray *_chunkRaw;	/* ... and the keys that made it */
  NSMutableString *_pending;	/* lowercased keys waiting */
  NSMutableString *_pendingRaw;	/* the same keys as typed */
}

+ (void) initialize
{
  if (self == [NBRomaji class])
    build_table();
}

- (instancetype) init
{
  if ((self = [super init]) != nil)
    {
      _chunkKana = [NSMutableArray array];
      _chunkRaw = [NSMutableArray array];
      _pending = [NSMutableString string];
      _pendingRaw = [NSMutableString string];
    }
  return self;
}

- (NSString *) kana { return [_chunkKana componentsJoinedByString: @""]; }
- (NSString *) pending { return [_pending copy]; }

- (NSString *) raw
{
  return [[_chunkRaw componentsJoinedByString: @""] stringByAppendingString: _pendingRaw];
}

static BOOL
is_vowel(unichar c)
{
  return c == 'a' || c == 'i' || c == 'u' || c == 'e' || c == 'o';
}

/* Moves the first `n` pending keys out as `kana`. */
- (void) _emit: (NSString *)kana keys: (NSUInteger)n
{
  [_chunkKana addObject: kana];
  [_chunkRaw addObject: [_pendingRaw substringToIndex: n]];
  [_pending deleteCharactersInRange: NSMakeRange(0, n)];
  [_pendingRaw deleteCharactersInRange: NSMakeRange(0, n)];
}

- (void) _resolve
{
  while ([_pending length] > 0)
    {
      NSString *kana = [table objectForKey: _pending];
      BOOL prefix = [prefixes containsObject: _pending];
      if (kana != nil && !prefix)
	{
	  [self _emit: kana keys: [_pending length]];
	  return;
	}
      if (prefix)
	return;			/* wait for more keys */

      unichar c0 = [_pending characterAtIndex: 0];
      if ([_pending length] >= 2)
	{
	  unichar c1 = [_pending characterAtIndex: 1];
	  if (c0 == c1 && c0 != 'n' && !is_vowel(c0) && c0 >= 'a' && c0 <= 'z')
	    {
	      [self _emit: @"っ" keys: 1];
	      continue;
	    }
	  if (c0 == 'n' && !is_vowel(c1) && c1 != 'y')
	    {
	      [self _emit: @"ん" keys: 1];
	      continue;
	    }
	}
      /* Not romaji: keep the character as typed. */
      [self _emit: [_pendingRaw substringToIndex: 1] keys: 1];
    }
}

- (void) appendCharacter: (unichar)c
{
  unichar lc = (c >= 'A' && c <= 'Z') ? c - 'A' + 'a' : c;
  [_pending appendString: [NSString stringWithCharacters: &lc length: 1]];
  [_pendingRaw appendString: [NSString stringWithCharacters: &c length: 1]];
  [self _resolve];
}

- (void) appendLiteral: (unichar)c
{
  [self flush];
  NSString *ch = [NSString stringWithCharacters: &c length: 1];
  [_chunkKana addObject: ch];
  [_chunkRaw addObject: ch];
}

- (void) flush
{
  if ([_pending length] == 0)
    return;
  if ([_pending isEqualToString: @"n"])
    {
      [self _emit: @"ん" keys: 1];
      return;
    }
  NSString *kana = [table objectForKey: _pending];
  if (kana != nil)
    [self _emit: kana keys: [_pending length]];
  else
    [self _emit: [_pendingRaw copy] keys: [_pending length]];
}

- (void) deleteBackward
{
  if ([_pending length] > 0)
    {
      [_pending deleteCharactersInRange: NSMakeRange([_pending length] - 1, 1)];
      [_pendingRaw deleteCharactersInRange: NSMakeRange([_pendingRaw length] - 1, 1)];
      return;
    }
  if ([_chunkKana count] == 0)
    return;
  NSString *last = [_chunkKana lastObject];
  NSRange r = [last rangeOfComposedCharacterSequenceAtIndex: [last length] - 1];
  NSString *rest = [last substringToIndex: r.location];
  [_chunkKana removeLastObject];
  [_chunkRaw removeLastObject];
  if ([rest length] > 0)
    {
      [_chunkKana addObject: rest];
      [_chunkRaw addObject: romanize(rest)];
    }
}

- (void) reset
{
  [_chunkKana removeAllObjects];
  [_chunkRaw removeAllObjects];
  [_pending setString: @""];
  [_pendingRaw setString: @""];
}

- (void) setKana: (NSString *)kana
{
  [self reset];
  for (NSUInteger i = 0; i < [kana length]; i++)
    {
      NSString *ch = [kana substringWithRange: [kana rangeOfComposedCharacterSequenceAtIndex: i]];
      i += [ch length] - 1;
      [_chunkKana addObject: ch];
      [_chunkRaw addObject: [NBRomaji romajiFromHiragana: ch]];
    }
}

- (BOOL) isEmpty
{
  return [_chunkKana count] == 0 && [_pending length] == 0;
}

- (NSString *) displayString
{
  return [[self kana] stringByAppendingString: _pending];
}

static NSString *
map_chars(NSString *s, unichar (*f)(unichar))
{
  NSUInteger n = [s length];
  unichar *buf = malloc(sizeof(unichar) * (n + 1));
  [s getCharacters: buf range: NSMakeRange(0, n)];
  for (NSUInteger i = 0; i < n; i++)
    buf[i] = f(buf[i]);
  NSString *r = [NSString stringWithCharacters: buf length: n];
  free(buf);
  return r;
}

static unichar to_kata(unichar c) { return (c >= 0x3041 && c <= 0x3096) ? c + 0x60 : c; }
static unichar to_hira(unichar c) { return (c >= 0x30A1 && c <= 0x30F6) ? c - 0x60 : c; }
static unichar to_full(unichar c)
{
  if (c == ' ')
    return 0x3000;
  return (c >= 0x21 && c <= 0x7e) ? c + 0xFEE0 : c;
}

+ (NSString *) katakanaFromHiragana: (NSString *)s { return map_chars(s, to_kata); }
+ (NSString *) hiraganaFromKatakana: (NSString *)s { return map_chars(s, to_hira); }
+ (NSString *) fullwidthFromASCII: (NSString *)s { return map_chars(s, to_full); }
+ (NSString *) romajiFromHiragana: (NSString *)s { return romanize(s); }

+ (void) setComma: (NSString *)comma period: (NSString *)period
{
  [self class];			/* +initialize builds the tables */
  NSMutableDictionary *t = [table mutableCopy];
  NSMutableDictionary *r = [reverse mutableCopy];
  [r removeObjectForKey: [t objectForKey: @","]];
  [r removeObjectForKey: [t objectForKey: @"."]];
  [t setObject: comma forKey: @","];
  [t setObject: period forKey: @"."];
  [r setObject: @"," forKey: comma];
  [r setObject: @"." forKey: period];
  table = [t copy];
  reverse = [r copy];
}

+ (NSString *) halfwidthKatakanaFromHiragana: (NSString *)s
{
  /* Full-width katakana ァ (U+30A1) .. ヶ (U+30F6) in half-width; the
     voiced ones as base + ﾞ/ﾟ. */
  static NSArray *half;
  if (half == nil)
    half = [@"ｧ ｱ ｨ ｲ ｩ ｳ ｪ ｴ ｫ ｵ ｶ ｶﾞ ｷ ｷﾞ ｸ ｸﾞ ｹ ｹﾞ ｺ ｺﾞ ｻ ｻﾞ ｼ ｼﾞ ｽ ｽﾞ ｾ ｾﾞ ｿ ｿﾞ "
	    @"ﾀ ﾀﾞ ﾁ ﾁﾞ ｯ ﾂ ﾂﾞ ﾃ ﾃﾞ ﾄ ﾄﾞ ﾅ ﾆ ﾇ ﾈ ﾉ ﾊ ﾊﾞ ﾊﾟ ﾋ ﾋﾞ ﾋﾟ ﾌ ﾌﾞ ﾌﾟ ﾍ ﾍﾞ ﾍﾟ "
	    @"ﾎ ﾎﾞ ﾎﾟ ﾏ ﾐ ﾑ ﾒ ﾓ ｬ ﾔ ｭ ﾕ ｮ ﾖ ﾗ ﾘ ﾙ ﾚ ﾛ ﾜ ﾜ ｲ ｴ ｦ ﾝ ｳﾞ ｶ ｹ"
	    componentsSeparatedByString: @" "];
  NSString *kata = [self katakanaFromHiragana: s];
  NSMutableString *out = [NSMutableString string];
  for (NSUInteger i = 0; i < [kata length]; i++)
    {
      unichar c = [kata characterAtIndex: i];
      if (c >= 0x30A1 && c <= 0x30F6 && (c - 0x30A1) < [half count])
	[out appendString: [half objectAtIndex: c - 0x30A1]];
      else if (c == 0x30FC)
	[out appendString: @"ｰ"];
      else if (c == 0x3001)
	[out appendString: @"､"];
      else if (c == 0x3002)
	[out appendString: @"｡"];
      else if (c == 0x300C)
	[out appendString: @"｢"];
      else if (c == 0x300D)
	[out appendString: @"｣"];
      else if (c == 0x30FB)
	[out appendString: @"･"];
      else
	[out appendFormat: @"%C", c];
    }
  return out;
}

@end
