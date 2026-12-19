/* romaji.c: frontend/NBRomaji.m in C, with the same table and rules. */
#include "romaji.h"
#include <string.h>

static GHashTable *table;	/* romaji -> kana */
static GHashTable *prefixes;	/* every proper prefix of a key */
static GHashTable *reverse;	/* kana -> shortest romaji */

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

static void
set_reverse(const char *kana, const char *rom)
{
  const char *old = g_hash_table_lookup(reverse, kana);
  if (old == NULL || strlen(rom) < strlen(old))
    g_hash_table_insert(reverse, g_strdup(kana), g_strdup(rom));
}

static void
build_table(void)
{
  if (table != NULL)
    return;
  table = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free);
  prefixes = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
  reverse = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free);
  for (int i = 0; pairs[i] != NULL; i += 2)
    {
      g_hash_table_insert(table, g_strdup(pairs[i]), g_strdup(pairs[i + 1]));
      set_reverse(pairs[i + 1], pairs[i]);
      size_t n = strlen(pairs[i]);
      for (size_t l = 1; l < n; l++)
	g_hash_table_add(prefixes, g_strndup(pairs[i], l));
    }
}

void
romaji_set_punctuation(const char *comma, const char *period)
{
  build_table();
  g_hash_table_remove(reverse, g_hash_table_lookup(table, ","));
  g_hash_table_remove(reverse, g_hash_table_lookup(table, "."));
  g_hash_table_insert(table, g_strdup(","), g_strdup(comma));
  g_hash_table_insert(table, g_strdup("."), g_strdup(period));
  g_hash_table_insert(reverse, g_strdup(comma), g_strdup(","));
  g_hash_table_insert(reverse, g_strdup(period), g_strdup("."));
}

/* Romaji for kana left behind by a deletion ("きゃ" -> "き" -> "ki"). */
char *
kana_to_romaji(const char *kana)
{
  build_table();
  GString *out = g_string_new(NULL);
  const char *p = kana;
  while (*p)
    {
      const char *n1 = g_utf8_next_char(p);
      if (*n1)
	{
	  const char *n2 = g_utf8_next_char(n1);
	  char *two = g_strndup(p, n2 - p);
	  const char *r = g_hash_table_lookup(reverse, two);
	  g_free(two);
	  if (r != NULL)
	    {
	      g_string_append(out, r);
	      p = n2;
	      continue;
	    }
	}
      char *one = g_strndup(p, n1 - p);
      const char *r = g_hash_table_lookup(reverse, one);
      g_string_append(out, r ? r : one);
      g_free(one);
      p = n1;
    }
  return g_string_free(out, FALSE);
}

struct Romaji {
  GPtrArray *kana;		/* each emitted piece of kana ... */
  GPtrArray *raw;		/* ... and the keys that made it */
  GString *pending;		/* lowercased keys waiting */
  GString *pending_raw;		/* the same keys as typed */
};

Romaji *
romaji_new(void)
{
  build_table();
  Romaji *r = g_new0(Romaji, 1);
  r->kana = g_ptr_array_new_with_free_func(g_free);
  r->raw = g_ptr_array_new_with_free_func(g_free);
  r->pending = g_string_new(NULL);
  r->pending_raw = g_string_new(NULL);
  return r;
}

void
romaji_free(Romaji *r)
{
  if (r == NULL)
    return;
  g_ptr_array_free(r->kana, TRUE);
  g_ptr_array_free(r->raw, TRUE);
  g_string_free(r->pending, TRUE);
  g_string_free(r->pending_raw, TRUE);
  g_free(r);
}

static char *
join(GPtrArray *a)
{
  GString *s = g_string_new(NULL);
  for (guint i = 0; i < a->len; i++)
    g_string_append(s, g_ptr_array_index(a, i));
  return g_string_free(s, FALSE);
}

char *romaji_kana(Romaji *r) { return join(r->kana); }

char *
romaji_raw(Romaji *r)
{
  char *j = join(r->raw);
  char *s = g_strconcat(j, r->pending_raw->str, NULL);
  g_free(j);
  return s;
}

char *
romaji_display(Romaji *r)
{
  char *j = join(r->kana);
  char *s = g_strconcat(j, r->pending->str, NULL);
  g_free(j);
  return s;
}

static gboolean
is_vowel(char c)
{
  return c == 'a' || c == 'i' || c == 'u' || c == 'e' || c == 'o';
}

/* Moves the first n pending keys out as kana. */
static void
emit(Romaji *r, const char *kana, size_t n)
{
  g_ptr_array_add(r->kana, g_strdup(kana));
  g_ptr_array_add(r->raw, g_strndup(r->pending_raw->str, n));
  g_string_erase(r->pending, 0, n);
  g_string_erase(r->pending_raw, 0, n);
}

static void
resolve(Romaji *r)
{
  while (r->pending->len > 0)
    {
      const char *kana = g_hash_table_lookup(table, r->pending->str);
      gboolean prefix = g_hash_table_contains(prefixes, r->pending->str);
      if (kana != NULL && !prefix)
	{
	  char *k = g_strdup(kana);
	  emit(r, k, r->pending->len);
	  g_free(k);
	  return;
	}
      if (prefix)
	return;			/* wait for more keys */
      char c0 = r->pending->str[0];
      if (r->pending->len >= 2)
	{
	  char c1 = r->pending->str[1];
	  if (c0 == c1 && c0 != 'n' && !is_vowel(c0) && c0 >= 'a' && c0 <= 'z')
	    {
	      emit(r, "っ", 1);
	      continue;
	    }
	  if (c0 == 'n' && !is_vowel(c1) && c1 != 'y')
	    {
	      emit(r, "ん", 1);
	      continue;
	    }
	}
      /* Not romaji: keep the character as typed. */
      char ch[2] = { r->pending_raw->str[0], 0 };
      emit(r, ch, 1);
    }
}

void
romaji_append(Romaji *r, char c)
{
  g_string_append_c(r->pending, g_ascii_tolower(c));
  g_string_append_c(r->pending_raw, c);
  resolve(r);
}

void
romaji_append_literal(Romaji *r, char c)
{
  romaji_flush(r);
  char ch[2] = { c, 0 };
  g_ptr_array_add(r->kana, g_strdup(ch));
  g_ptr_array_add(r->raw, g_strdup(ch));
}

void
romaji_flush(Romaji *r)
{
  if (r->pending->len == 0)
    return;
  if (strcmp(r->pending->str, "n") == 0)
    {
      emit(r, "ん", 1);
      return;
    }
  const char *kana = g_hash_table_lookup(table, r->pending->str);
  char *k = g_strdup(kana ? kana : r->pending_raw->str);
  emit(r, k, r->pending->len);
  g_free(k);
}

void
romaji_delete_backward(Romaji *r)
{
  if (r->pending->len > 0)
    {
      g_string_truncate(r->pending, r->pending->len - 1);
      g_string_truncate(r->pending_raw, r->pending_raw->len - 1);
      return;
    }
  if (r->kana->len == 0)
    return;
  const char *last = g_ptr_array_index(r->kana, r->kana->len - 1);
  const char *end = last + strlen(last);
  char *rest = g_strndup(last, g_utf8_find_prev_char(last, end) - last);
  g_ptr_array_remove_index(r->kana, r->kana->len - 1);
  g_ptr_array_remove_index(r->raw, r->raw->len - 1);
  if (*rest)
    {
      g_ptr_array_add(r->kana, g_strdup(rest));
      g_ptr_array_add(r->raw, kana_to_romaji(rest));
    }
  g_free(rest);
}

void
romaji_reset(Romaji *r)
{
  g_ptr_array_set_size(r->kana, 0);
  g_ptr_array_set_size(r->raw, 0);
  g_string_truncate(r->pending, 0);
  g_string_truncate(r->pending_raw, 0);
}

void
romaji_set_kana(Romaji *r, const char *kana)
{
  romaji_reset(r);
  for (const char *p = kana; *p; p = g_utf8_next_char(p))
    {
      char *ch = g_strndup(p, g_utf8_next_char(p) - p);
      g_ptr_array_add(r->kana, ch);
      g_ptr_array_add(r->raw, kana_to_romaji(ch));
    }
}

gboolean
romaji_is_empty(Romaji *r)
{
  return r->kana->len == 0 && r->pending->len == 0;
}

/* ------------------------------------------------------------------ */

static char *
map_chars(const char *s, gunichar (*f)(gunichar))
{
  GString *out = g_string_new(NULL);
  for (const char *p = s; *p; p = g_utf8_next_char(p))
    g_string_append_unichar(out, f(g_utf8_get_char(p)));
  return g_string_free(out, FALSE);
}

static gunichar to_kata(gunichar c) { return (c >= 0x3041 && c <= 0x3096) ? c + 0x60 : c; }
static gunichar to_full(gunichar c)
{
  if (c == ' ')
    return 0x3000;
  return (c >= 0x21 && c <= 0x7e) ? c + 0xFEE0 : c;
}

char *kana_to_katakana(const char *s) { return map_chars(s, to_kata); }
char *ascii_to_fullwidth(const char *s) { return map_chars(s, to_full); }

char *
kana_to_halfwidth_katakana(const char *s)
{
  /* ァ (U+30A1) .. ヶ (U+30F6) in half width; the voiced ones as base +
     ﾞ/ﾟ. */
  static char **half;
  static guint nhalf;
  if (half == NULL)
    {
      half = g_strsplit("ｧ ｱ ｨ ｲ ｩ ｳ ｪ ｴ ｫ ｵ ｶ ｶﾞ ｷ ｷﾞ ｸ ｸﾞ ｹ ｹﾞ ｺ ｺﾞ ｻ ｻﾞ ｼ ｼﾞ ｽ ｽﾞ ｾ ｾﾞ ｿ ｿﾞ "
			"ﾀ ﾀﾞ ﾁ ﾁﾞ ｯ ﾂ ﾂﾞ ﾃ ﾃﾞ ﾄ ﾄﾞ ﾅ ﾆ ﾇ ﾈ ﾉ ﾊ ﾊﾞ ﾊﾟ ﾋ ﾋﾞ ﾋﾟ ﾌ ﾌﾞ ﾌﾟ ﾍ ﾍﾞ ﾍﾟ "
			"ﾎ ﾎﾞ ﾎﾟ ﾏ ﾐ ﾑ ﾒ ﾓ ｬ ﾔ ｭ ﾕ ｮ ﾖ ﾗ ﾘ ﾙ ﾚ ﾛ ﾜ ﾜ ｲ ｴ ｦ ﾝ ｳﾞ ｶ ｹ", " ", -1);
      nhalf = g_strv_length(half);
    }
  char *kata = kana_to_katakana(s);
  GString *out = g_string_new(NULL);
  for (const char *p = kata; *p; p = g_utf8_next_char(p))
    {
      gunichar c = g_utf8_get_char(p);
      if (c >= 0x30A1 && c <= 0x30F6 && (c - 0x30A1) < nhalf)
	g_string_append(out, half[c - 0x30A1]);
      else if (c == 0x30FC) g_string_append(out, "ｰ");
      else if (c == 0x3001) g_string_append(out, "､");
      else if (c == 0x3002) g_string_append(out, "｡");
      else if (c == 0x300C) g_string_append(out, "｢");
      else if (c == 0x300D) g_string_append(out, "｣");
      else if (c == 0x30FB) g_string_append(out, "･");
      else g_string_append_unichar(out, c);
    }
  g_free(kata);
  return g_string_free(out, FALSE);
}
