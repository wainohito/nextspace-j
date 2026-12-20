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
  /* For each candidate (v4, NEXTSPACE-J; change cands with seg_add,
     seg_insert and seg_remove, which keep them in step): */
  GPtrArray *notes;		/* char *: "補正"..., "" none */
  GArray *spans;		/* int: the segments it takes the place of */
  GPtrArray *keys;		/* char *: its reading when another, "" */
  GArray *ids;			/* int: its number in SPACE's list, -1 */
} Seg;

Seg *seg_new(const char *reading);
Seg *seg_copy(const Seg *s);
void seg_free(Seg *s);
const char *seg_text(Seg *s);
int seg_find(Seg *s, const char *text);	/* -1: not there */
void seg_add(Seg *s, const char *value);
void seg_insert(Seg *s, int at, const char *value);
void seg_remove(Seg *s, int at);
const char *seg_note(Seg *s, int i);		/* "" none */
int seg_span(Seg *s, int i);
const char *seg_key(Seg *s, int i);		/* "" none */
int seg_id(Seg *s, int i);			/* -1 none */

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

/* v4 (NEXTSPACE-J): the session that nbime-mozc and nbime-mozlumi keep
   for the connection, as Mozc's own: the keys as typed go in, Mozlumi
   fixes their typos and learns what is committed. FALSE/NULL when the
   engine doesn't have it (then SEGMENT and CANDIDATES as before). */
gboolean engine_has_session(const char *engine);

/* A suggestion while typing. */
typedef struct {
  char *value, *note;
} Suggestion;
void suggestion_free(Suggestion *s);

/* TYPE: the suggestions (Suggestion), or NULL. */
GPtrArray *engine_type(const char *engine, const char *context, const char *keys);

/* SPACE and ENTER: the conversion (segments: Seg, the first with every
   candidate and their notes), Mozlumi's badge ("補正：..." or NULL); after
   ENTER the text committed instead (result, may be ""). */
typedef struct {
  GPtrArray *segs;
  char *hint;
  char *result;
} Conversion;
void conversion_free(Conversion *v);
Conversion *engine_space(const char *engine, const char *context, const char *keys);
Conversion *engine_enter(const char *engine, const char *context, const char *keys);

/* COMMIT: what was committed of the keys, so that Mozc learns:
   how "C" (arg: the first segment's candidate, its id), "S" (arg: the
   lengths of the segments, comma separated; values: the text of each),
   "P" (arg: the suggestion), "K" (the composition as it is). */
void engine_commit(const char *engine, const char *context, const char *keys,
		   const char *how, const char *arg, GPtrArray *values);
/* CANCEL: the composition thrown away. */
void engine_cancel(const char *engine);
/* OPTIONS (key=value, tab separated; NULL: none), sent now and on every
   new connection. */
void engine_set_options(const char *options);

#endif
