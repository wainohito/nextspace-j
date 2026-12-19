/* romaji.h: incremental romaji -> hiragana composer (frontend/NBRomaji
   in C). Strings are UTF-8. */
#ifndef NBIME_ROMAJI_H
#define NBIME_ROMAJI_H
#include <glib.h>

typedef struct Romaji Romaji;

Romaji *romaji_new(void);
void romaji_free(Romaji *r);

/* Converted kana so far (newly allocated). */
char *romaji_kana(Romaji *r);
/* Every key as typed (case kept), for F9/F10. */
char *romaji_raw(Romaji *r);
/* kana + the romaji still pending: what the preedit shows. */
char *romaji_display(Romaji *r);

void romaji_append(Romaji *r, char c);
/* c as it is, not romaji (a capital letter and what follows it). */
void romaji_append_literal(Romaji *r, char c);
/* A trailing "n" becomes "ん"; any other leftover stays as typed. */
void romaji_flush(Romaji *r);
void romaji_delete_backward(Romaji *r);
void romaji_reset(Romaji *r);
/* Replaces everything with `kana` (an engine fixed the reading). */
void romaji_set_kana(Romaji *r, const char *kana);
gboolean romaji_is_empty(Romaji *r);

/* What "," and "." type. */
void romaji_set_punctuation(const char *comma, const char *period);

/* Conversions; all newly allocated. */
char *kana_to_katakana(const char *s);
char *kana_to_halfwidth_katakana(const char *s);
char *ascii_to_fullwidth(const char *s);
char *kana_to_romaji(const char *s);

#endif
