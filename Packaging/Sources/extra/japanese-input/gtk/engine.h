/* engine.h: the client side of PROTOCOL.md. */
#ifndef NBIME_ENGINE_H
#define NBIME_ENGINE_H
#include <glib.h>

typedef struct {
  char *reading;
  GPtrArray *cands;		/* char *, best first */
  int index;			/* the one shown */
  int form_index;		/* the F6..F10 form chosen, or -1 */
  gboolean complete;		/* cands has every candidate */
} Seg;

Seg *seg_new(const char *reading);
void seg_free(Seg *s);
const char *seg_text(Seg *s);
int seg_find(Seg *s, const char *text);	/* -1: not there */

/* SEGMENT: a GPtrArray of Seg (free with g_ptr_array_unref), or NULL. */
GPtrArray *engine_segments(const char *engine, const char *kana,
			   const char *context, int first_length);
/* The same with the keys as typed (protocol v3, NEXTSPACE-J; NULL: none):
   Mozc and Mozlumi type them, so Mozlumi can fix romaji typos. The
   readings may then differ from kana. */
GPtrArray *engine_segments_romaji(const char *engine, const char *kana,
				  const char *context, int first_length,
				  const char *romaji);
/* CANDIDATES: a GPtrArray of char *, or NULL. */
GPtrArray *engine_candidates(const char *engine, const char *reading,
			     const char *context);

#endif
