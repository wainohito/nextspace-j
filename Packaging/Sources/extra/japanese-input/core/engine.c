/* engine.c: frontend/NBEngineClient.m in C. One connection per engine
   is kept; a server that went away is reconnected (and started). */
#include "engine.h"
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

Seg *
seg_new(const char *reading)
{
  Seg *s = g_new0(Seg, 1);
  s->reading = g_strdup(reading);
  s->cands = g_ptr_array_new_with_free_func(g_free);
  s->notes = g_ptr_array_new_with_free_func(g_free);
  s->keys = g_ptr_array_new_with_free_func(g_free);
  s->spans = g_array_new(FALSE, FALSE, sizeof(int));
  s->ids = g_array_new(FALSE, FALSE, sizeof(int));
  s->form_index = -1;
  return s;
}

void
seg_free(Seg *s)
{
  if (s == NULL)
    return;
  g_free(s->reading);
  g_ptr_array_free(s->cands, TRUE);
  g_ptr_array_free(s->notes, TRUE);
  g_ptr_array_free(s->keys, TRUE);
  g_array_free(s->spans, TRUE);
  g_array_free(s->ids, TRUE);
  g_free(s);
}

static void
seg_insert_full(Seg *s, int at, const char *value, const char *note, int span,
		const char *key, int id)
{
  if (at < 0 || at > (int)s->cands->len)
    at = s->cands->len;
  g_ptr_array_insert(s->cands, at, g_strdup(value));
  g_ptr_array_insert(s->notes, at, g_strdup(note ? note : ""));
  g_ptr_array_insert(s->keys, at, g_strdup(key ? key : ""));
  g_array_insert_val(s->spans, at, span);
  g_array_insert_val(s->ids, at, id);
}

void
seg_insert(Seg *s, int at, const char *value)
{
  seg_insert_full(s, at, value, "", 1, "", -1);
}

void
seg_add(Seg *s, const char *value)
{
  seg_insert(s, -1, value);
}

void
seg_remove(Seg *s, int at)
{
  if (at < 0 || at >= (int)s->cands->len)
    return;
  g_ptr_array_remove_index(s->cands, at);
  g_ptr_array_remove_index(s->notes, at);
  g_ptr_array_remove_index(s->keys, at);
  g_array_remove_index(s->spans, at);
  g_array_remove_index(s->ids, at);
}

Seg *
seg_copy(const Seg *s)
{
  Seg *t = seg_new(s->reading);
  for (guint i = 0; i < s->cands->len; i++)
    seg_insert_full(t, -1, g_ptr_array_index(s->cands, i), g_ptr_array_index(s->notes, i),
		    g_array_index(s->spans, int, i), g_ptr_array_index(s->keys, i),
		    g_array_index(s->ids, int, i));
  t->index = s->index;
  t->form_index = s->form_index;
  t->complete = s->complete;
  return t;
}

const char *
seg_note(Seg *s, int i)
{
  return (i >= 0 && i < (int)s->notes->len) ? g_ptr_array_index(s->notes, i) : "";
}

int
seg_span(Seg *s, int i)
{
  return (i >= 0 && i < (int)s->spans->len) ? g_array_index(s->spans, int, i) : 1;
}

const char *
seg_key(Seg *s, int i)
{
  return (i >= 0 && i < (int)s->keys->len) ? g_ptr_array_index(s->keys, i) : "";
}

int
seg_id(Seg *s, int i)
{
  return (i >= 0 && i < (int)s->ids->len) ? g_array_index(s->ids, int, i) : -1;
}

const char *
seg_text(Seg *s)
{
  if (s->index >= 0 && s->index < (int)s->cands->len)
    return g_ptr_array_index(s->cands, s->index);
  return s->reading;
}

int
seg_find(Seg *s, const char *text)
{
  for (guint i = 0; i < s->cands->len; i++)
    if (strcmp(g_ptr_array_index(s->cands, i), text) == 0)
      return (int)i;
  return -1;
}

static char *
program_dir(void)
{
  char *home = g_build_filename(g_get_home_dir(), "Library/NBIME", NULL);
  char *script = g_build_filename(home, "bin/nbime-start.sh", NULL);
  gboolean mine = g_file_test(script, G_FILE_TEST_IS_EXECUTABLE);
  g_free(script);
  if (mine)
    return home;
  g_free(home);
  return g_strdup("/usr/lib/nbime");
}

/* No server to talk to: start them (the script starts only those that
   aren't running), at most every 30 s. */
static gboolean
start_servers(const char *engine)
{
  static gint64 last;
  gint64 now = g_get_monotonic_time();
  if (last != 0 && now - last < 30 * G_USEC_PER_SEC)
    return FALSE;
  last = now;
  char *dir = program_dir();
  char *script = g_build_filename(dir, "bin/nbime-start.sh", NULL);
  g_free(dir);
  char *argv[] = { "/bin/sh", script, (char *)engine, NULL };
  gboolean ok = g_file_test(script, G_FILE_TEST_IS_EXECUTABLE)
    && g_spawn_async(NULL, argv, NULL, G_SPAWN_STDOUT_TO_DEV_NULL | G_SPAWN_STDERR_TO_DEV_NULL,
		     NULL, NULL, NULL, NULL);
  g_free(script);
  return ok;
}

typedef struct {
  char *engine;
  int fd;
  GString *buf;			/* read, not yet returned */
  gboolean no_session;		/* the server has no v4 session */
  char *options_sent;		/* OPTIONS sent on this connection */
} Conn;

static char *options;		/* engine_set_options() */

static GPtrArray *conns;

static Conn *
conn_for(const char *engine)
{
  if (conns == NULL)
    conns = g_ptr_array_new();
  for (guint i = 0; i < conns->len; i++)
    {
      Conn *c = g_ptr_array_index(conns, i);
      if (strcmp(c->engine, engine) == 0)
	return c;
    }
  Conn *c = g_new0(Conn, 1);
  c->engine = g_strdup(engine);
  c->fd = -1;
  c->buf = g_string_new(NULL);
  g_ptr_array_add(conns, c);
  return c;
}

static void
drop(Conn *c)
{
  if (c->fd >= 0)
    close(c->fd);
  c->fd = -1;
  g_string_truncate(c->buf, 0);
  g_clear_pointer(&c->options_sent, g_free);
}

static gboolean
connect_conn(Conn *c)
{
  if (c->fd >= 0)
    return TRUE;
  struct sockaddr_un sa;
  memset(&sa, 0, sizeof sa);
  sa.sun_family = AF_UNIX;
  snprintf(sa.sun_path, sizeof sa.sun_path, "/tmp/nbime-%u/%s.sock",
	   (unsigned)getuid(), c->engine);
  int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
  if (fd < 0)
    return FALSE;
  /* A conversion must never hang the application: 2 s at most. */
  struct timeval tv = { 2, 0 };
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof tv);
#ifdef SO_NOSIGPIPE
  int one = 1;
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
#endif
  if (connect(fd, (struct sockaddr *)&sa, sizeof sa) != 0)
    {
      gboolean up = FALSE;
      if (start_servers(c->engine))
	for (int i = 0; i < 30 && !up; i++)
	  {
	    g_usleep(100000);
	    up = connect(fd, (struct sockaddr *)&sa, sizeof sa) == 0;
	  }
      if (!up)
	{
	  close(fd);
	  return FALSE;
	}
    }
  c->fd = fd;
  return TRUE;
}

static char *
read_line(Conn *c)
{
  for (;;)
    {
      char *nl = memchr(c->buf->str, '\n', c->buf->len);
      if (nl != NULL)
	{
	  char *line = g_strndup(c->buf->str, nl - c->buf->str);
	  g_string_erase(c->buf, 0, nl - c->buf->str + 1);
	  return line;
	}
      char tmp[4096];
      ssize_t r = read(c->fd, tmp, sizeof tmp);
      if (r < 0 && errno == EINTR)
	continue;
      if (r <= 0)
	return NULL;
      g_string_append_len(c->buf, tmp, r);
    }
}

static char *
clean(const char *s)
{
  char *t = g_strdup(s ? s : "");
  for (char *p = t; *p; p++)
    if (*p == '\t' || *p == '\n' || *p == '\r')
      *p = ' ';
  return t;
}

static GPtrArray *request(const char *engine, const char *line);

/* The options of the IME, once on each connection (a server started
   again has its defaults). */
static void
send_options(Conn *c)
{
  if (options == NULL || c->no_session
      || (c->options_sent != NULL && strcmp(c->options_sent, options) == 0))
    return;
  g_free(c->options_sent);
  c->options_sent = g_strdup(options);
  char *line = g_strconcat("OPTIONS\t", options, NULL);
  GPtrArray *a = request(c->engine, line);
  g_free(line);
  if (a)
    g_ptr_array_unref(a);
}

/* Sends one request; returns the reply's body lines, or NULL. */
static GPtrArray *
request(const char *engine, const char *line)
{
  Conn *c = conn_for(engine);
  for (int attempt = 0; attempt < 2; attempt++)
    {
      if (!connect_conn(c))
	return NULL;
      if (!g_str_has_prefix(line, "OPTIONS\t"))
	send_options(c);
      if (c->fd < 0)
	continue;
      char *req = g_strconcat(line, "\n", NULL);
      size_t len = strlen(req);
      ssize_t w = send(c->fd, req, len, MSG_NOSIGNAL);
      g_free(req);
      if (w != (ssize_t)len)
	{
	  drop(c);		/* the server restarted: try once more */
	  continue;
	}
      char *head = read_line(c);
      if (head == NULL)
	{
	  drop(c);
	  continue;
	}
      if (!g_str_has_prefix(head, "OK\t"))
	{
	  /* An engine server of before v4 (or anthy, azooKey). */
	  if (g_str_has_prefix(head, "ERR\tunknown command"))
	    c->no_session = TRUE;
	  g_free(head);
	  return NULL;
	}
      long n = strtol(head + 3, NULL, 10);
      g_free(head);
      GPtrArray *a = g_ptr_array_new_with_free_func(g_free);
      for (long i = 0; i < n; i++)
	{
	  char *l = read_line(c);
	  if (l == NULL)
	    {
	      drop(c);
	      g_ptr_array_unref(a);
	      return NULL;
	    }
	  g_ptr_array_add(a, l);
	}
      return a;
    }
  return NULL;
}

GPtrArray *
engine_segments(const char *engine, const char *kana, const char *context, int first_length)
{
  return engine_segments_romaji(engine, kana, context, first_length, NULL);
}

GPtrArray *
engine_segments_romaji(const char *engine, const char *kana, const char *context,
		       int first_length, const char *romaji)
{
  char *ctx = clean(context), *k = clean(kana);
  char fixed[16] = "";
  if (first_length > 0)
    snprintf(fixed, sizeof fixed, "%d", first_length);
  char *line;
  if (romaji != NULL && *romaji)
    {
      char *r = clean(romaji);
      line = g_strdup_printf("SEGMENT\t%s\t%s\t%s\t%s", ctx, k, fixed, r);
      g_free(r);
    }
  else
    line = g_strdup_printf("SEGMENT\t%s\t%s\t%s", ctx, k, fixed);
  GPtrArray *lines = request(engine, line);
  g_free(line);
  g_free(ctx);
  g_free(k);
  if (lines == NULL || lines->len == 0)
    {
      if (lines)
	g_ptr_array_unref(lines);
      return NULL;
    }
  GPtrArray *segs = g_ptr_array_new_with_free_func((GDestroyNotify)seg_free);
  for (guint i = 0; i < lines->len; i++)
    {
      char **f = g_strsplit(g_ptr_array_index(lines, i), "\t", -1);
      if (g_strv_length(f) >= 2)
	{
	  Seg *s = seg_new(f[0]);
	  for (int j = 1; f[j] != NULL; j++)
	    seg_add(s, f[j]);
	  g_ptr_array_add(segs, s);
	}
      g_strfreev(f);
    }
  g_ptr_array_unref(lines);
  if (segs->len == 0)
    {
      g_ptr_array_unref(segs);
      return NULL;
    }
  return segs;
}

GPtrArray *
engine_candidates(const char *engine, const char *reading, const char *context)
{
  char *ctx = clean(context), *r = clean(reading);
  char *line = g_strdup_printf("CANDIDATES\t%s\t%s", ctx, r);
  GPtrArray *a = request(engine, line);
  g_free(line);
  g_free(ctx);
  g_free(r);
  return a;
}

/* -- v4: the session of the connection ------------------------------ */

gboolean
engine_has_session(const char *engine)
{
  return !conn_for(engine)->no_session;
}

void
suggestion_free(Suggestion *s)
{
  if (s == NULL)
    return;
  g_free(s->value);
  g_free(s->note);
  g_free(s);
}

void
conversion_free(Conversion *v)
{
  if (v == NULL)
    return;
  if (v->segs)
    g_ptr_array_unref(v->segs);
  g_free(v->hint);
  g_free(v->result);
  g_free(v);
}

static GPtrArray *
session_request(const char *engine, const char *cmd, const char *context, const char *keys)
{
  if (!engine_has_session(engine))
    return NULL;
  char *ctx = clean(context), *k = clean(keys);
  char *line = g_strdup_printf("%s\t%s\t%s", cmd, ctx, k);
  GPtrArray *a = request(engine, line);
  g_free(line);
  g_free(ctx);
  g_free(k);
  return a;
}

GPtrArray *
engine_type(const char *engine, const char *context, const char *keys)
{
  GPtrArray *lines = session_request(engine, "TYPE", context, keys);
  if (lines == NULL)
    return NULL;
  GPtrArray *a = g_ptr_array_new_with_free_func((GDestroyNotify)suggestion_free);
  for (guint i = 0; i < lines->len; i++)
    {
      char **f = g_strsplit(g_ptr_array_index(lines, i), "\t", -1);
      if (f[0] != NULL && *f[0])
	{
	  Suggestion *s = g_new0(Suggestion, 1);
	  s->value = g_strdup(f[0]);
	  s->note = g_strdup(f[1] ? f[1] : "");
	  g_ptr_array_add(a, s);
	}
      g_strfreev(f);
    }
  g_ptr_array_unref(lines);
  return a;
}

/* SPACE's and ENTER's lines (PROTOCOL.md v4). */
static Conversion *
conversion_from(GPtrArray *lines)
{
  if (lines == NULL)
    return NULL;
  Conversion *v = g_new0(Conversion, 1);
  v->segs = g_ptr_array_new_with_free_func((GDestroyNotify)seg_free);
  Seg *first = NULL;
  char *shown = NULL;		/* the first segment's value */
  int n = 0;
  for (guint i = 0; i < lines->len; i++)
    {
      char **f = g_strsplit(g_ptr_array_index(lines, i), "\t", -1);
      guint nf = g_strv_length(f);
      if (strcmp(f[0], "S") == 0 && nf >= 3)
	{
	  Seg *s = seg_new(f[1]);
	  seg_add(s, f[2]);
	  g_ptr_array_add(v->segs, s);
	}
      else if (strcmp(f[0], "C") == 0 && nf >= 2 && v->segs->len > 0)
	{
	  if (first == NULL)
	    {
	      /* The first segment's whole list replaces its value (S). */
	      first = g_ptr_array_index(v->segs, 0);
	      shown = g_strdup(g_ptr_array_index(first->cands, 0));
	      seg_remove(first, 0);
	      first->complete = TRUE;
	    }
	  int span = nf >= 3 ? atoi(f[2]) : 1;
	  seg_insert_full(first, -1, f[1], nf >= 4 ? f[3] : "", span < 1 ? 1 : span,
			  nf >= 5 ? f[4] : "", n++);
	}
      else if (strcmp(f[0], "H") == 0 && nf >= 2 && *f[1])
	{
	  g_free(v->hint);
	  v->hint = g_strdup(f[1]);
	}
      else if (strcmp(f[0], "R") == 0)
	{
	  g_free(v->result);
	  v->result = g_strdup(nf >= 2 ? f[1] : "");
	}
      g_strfreev(f);
    }
  g_ptr_array_unref(lines);
  if (first != NULL)
    {
      /* Mozc's choice, as the preedit shows it (a fix of stray romaji
         is the first one), with what it takes the place of. */
      int at = seg_find(first, shown);
      if (at < 0)
	seg_insert(first, at = 0, shown);
      first->index = at;
    }
  g_free(shown);
  if (v->result == NULL && v->segs->len == 0)
    {
      conversion_free(v);
      return NULL;
    }
  return v;
}

Conversion *
engine_space(const char *engine, const char *context, const char *keys)
{
  return conversion_from(session_request(engine, "SPACE", context, keys));
}

Conversion *
engine_enter(const char *engine, const char *context, const char *keys)
{
  return conversion_from(session_request(engine, "ENTER", context, keys));
}

void
engine_commit(const char *engine, const char *context, const char *keys,
	      const char *how, const char *arg, GPtrArray *values)
{
  if (!engine_has_session(engine))
    return;
  char *ctx = clean(context), *k = clean(keys);
  GString *line = g_string_new(NULL);
  g_string_printf(line, "COMMIT\t%s\t%s\t%s", ctx, k, how);
  if (arg != NULL)
    {
      char *a = clean(arg);
      g_string_append_printf(line, "\t%s", a);
      g_free(a);
    }
  for (guint i = 0; values && i < values->len; i++)
    {
      char *v = clean(g_ptr_array_index(values, i));
      g_string_append_printf(line, "\t%s", v);
      g_free(v);
    }
  GPtrArray *a = request(engine, line->str);
  if (a)
    g_ptr_array_unref(a);
  g_string_free(line, TRUE);
  g_free(ctx);
  g_free(k);
}

void
engine_cancel(const char *engine)
{
  if (!engine_has_session(engine))
    return;
  GPtrArray *a = request(engine, "CANCEL");
  if (a)
    g_ptr_array_unref(a);
}

void
engine_set_options(const char *o)
{
  if (o != NULL && options != NULL && strcmp(o, options) == 0)
    return;
  g_free(options);
  options = g_strdup(o);
}
