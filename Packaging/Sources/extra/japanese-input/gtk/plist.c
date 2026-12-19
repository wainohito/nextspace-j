/* plist.c: reads the property lists NBInputMethod shares with GNUstep
   (its settings and the learning file), in GNUstep's text format
   ({ key = value; }, <*BY>, "\U4ECA") or in XML; writes XML, which
   GNUstep reads too. */
#include "plist.h"
#include <stdlib.h>
#include <string.h>

void
pl_free(PNode *n)
{
  if (n == NULL)
    return;
  g_free(n->str);
  if (n->items != NULL)
    g_ptr_array_free(n->items, TRUE);
  g_free(n);
}

static PNode *
node(PType t)
{
  PNode *n = g_new0(PNode, 1);
  n->type = t;
  if (t == P_ARRAY || t == P_DICT)
    n->items = g_ptr_array_new_with_free_func((GDestroyNotify)pl_free);
  return n;
}

PNode *
pl_get(PNode *dict, const char *key)
{
  if (dict == NULL || dict->type != P_DICT)
    return NULL;
  for (guint i = 0; i + 1 < dict->items->len; i += 2)
    {
      PNode *k = g_ptr_array_index(dict->items, i);
      if (k->str != NULL && strcmp(k->str, key) == 0)
	return g_ptr_array_index(dict->items, i + 1);
    }
  return NULL;
}

const char *
pl_string(PNode *n)
{
  return (n != NULL && n->type == P_STRING) ? n->str : NULL;
}

double
pl_number(PNode *n, double fallback)
{
  if (n == NULL)
    return fallback;
  switch (n->type)
    {
    case P_NUMBER: case P_BOOL: return n->num;
    case P_STRING:		/* defaults(1) writes YES, 1 as strings */
      if (g_ascii_strcasecmp(n->str, "YES") == 0 || g_ascii_strcasecmp(n->str, "true") == 0)
	return 1;
      if (g_ascii_strcasecmp(n->str, "NO") == 0 || g_ascii_strcasecmp(n->str, "false") == 0)
	return 0;
      return g_ascii_strtod(n->str, NULL);
    default: return fallback;
    }
}

/* ------------------------------------------------------------------ */
/* GNUstep (OpenStep) text format                                      */

typedef struct { const char *p, *end; } Src;

static void
skip_space(Src *s)
{
  while (s->p < s->end)
    {
      if (g_ascii_isspace(*s->p))
	s->p++;
      else if (s->p + 1 < s->end && s->p[0] == '/' && s->p[1] == '/')
	while (s->p < s->end && *s->p != '\n')
	  s->p++;
      else if (s->p + 1 < s->end && s->p[0] == '/' && s->p[1] == '*')
	{
	  const char *e = g_strstr_len(s->p + 2, s->end - s->p - 2, "*/");
	  s->p = e ? e + 2 : s->end;
	}
      else
	break;
    }
}

static void
append_unichar(GString *out, gunichar c)
{
  if (g_unichar_validate(c))
    g_string_append_unichar(out, c);
}

static int
hexval(char c)
{
  return g_ascii_xdigit_value(c);
}

static char *
quoted(Src *s)
{
  GString *out = g_string_new(NULL);
  gunichar high = 0;
  s->p++;
  while (s->p < s->end && *s->p != '"')
    {
      if (*s->p != '\\')
	{
	  g_string_append_c(out, *s->p++);
	  continue;
	}
      s->p++;
      if (s->p >= s->end)
	break;
      char e = *s->p++;
      gunichar c;
      switch (e)
	{
	case 'n': c = '\n'; break;
	case 't': c = '\t'; break;
	case 'r': c = '\r'; break;
	case 'a': c = 7; break;
	case 'b': c = 8; break;
	case 'f': c = 12; break;
	case 'v': c = 11; break;
	case 'U': case 'u':
	  c = 0;
	  for (int i = 0; i < 4 && s->p < s->end && hexval(*s->p) >= 0; i++)
	    c = c * 16 + hexval(*s->p++);
	  if (c >= 0xD800 && c < 0xDC00)
	    {
	      high = c;
	      continue;
	    }
	  if (c >= 0xDC00 && c < 0xE000 && high)
	    c = 0x10000 + ((high - 0xD800) << 10) + (c - 0xDC00);
	  high = 0;
	  append_unichar(out, c);
	  continue;
	default:
	  if (e >= '0' && e <= '7')
	    {
	      c = e - '0';
	      for (int i = 0; i < 2 && s->p < s->end && *s->p >= '0' && *s->p <= '7'; i++)
		c = c * 8 + (*s->p++ - '0');
	    }
	  else
	    c = (unsigned char)e;
	}
      append_unichar(out, c);
    }
  if (s->p < s->end)
    s->p++;
  return g_string_free(out, FALSE);
}

static gboolean
bare_char(char c)
{
  return g_ascii_isalnum(c) || strchr("_$+/:.-", c) != NULL;
}

static PNode *parse_text(Src *s);

static PNode *
parse_text(Src *s)
{
  skip_space(s);
  if (s->p >= s->end)
    return NULL;
  char c = *s->p;
  if (c == '{')
    {
      PNode *d = node(P_DICT);
      s->p++;
      for (;;)
	{
	  skip_space(s);
	  if (s->p >= s->end)
	    break;
	  if (*s->p == '}')
	    {
	      s->p++;
	      break;
	    }
	  PNode *k = parse_text(s);
	  skip_space(s);
	  if (k == NULL || k->type != P_STRING || s->p >= s->end || *s->p != '=')
	    {
	      pl_free(k);
	      pl_free(d);
	      return NULL;
	    }
	  s->p++;
	  PNode *v = parse_text(s);
	  if (v == NULL)
	    {
	      pl_free(k);
	      pl_free(d);
	      return NULL;
	    }
	  g_ptr_array_add(d->items, k);
	  g_ptr_array_add(d->items, v);
	  skip_space(s);
	  if (s->p < s->end && *s->p == ';')
	    s->p++;
	}
      return d;
    }
  if (c == '(')
    {
      PNode *a = node(P_ARRAY);
      s->p++;
      for (;;)
	{
	  skip_space(s);
	  if (s->p >= s->end)
	    break;
	  if (*s->p == ')')
	    {
	      s->p++;
	      break;
	    }
	  PNode *v = parse_text(s);
	  if (v == NULL)
	    {
	      pl_free(a);
	      return NULL;
	    }
	  g_ptr_array_add(a->items, v);
	  skip_space(s);
	  if (s->p < s->end && *s->p == ',')
	    s->p++;
	}
      return a;
    }
  if (c == '"')
    {
      PNode *n = node(P_STRING);
      n->str = quoted(s);
      return n;
    }
  if (c == '<')
    {
      const char *e = memchr(s->p, '>', s->end - s->p);
      if (e == NULL)
	return NULL;
      PNode *n;
      if (s->p + 2 < e && s->p[1] == '*')
	{
	  char *v = g_strndup(s->p + 3, e - s->p - 3);
	  switch (s->p[2])
	    {
	    case 'B':
	      n = node(P_BOOL);
	      n->num = (v[0] == 'Y');
	      break;
	    case 'I': case 'R':
	      n = node(P_NUMBER);
	      n->num = g_ascii_strtod(v, NULL);
	      break;
	    default:
	      n = node(P_STRING);
	      n->str = g_strdup(v);
	    }
	  g_free(v);
	}
      else
	n = node(P_DATA);
      s->p = e + 1;
      return n;
    }
  if (bare_char(c))
    {
      const char *b = s->p;
      while (s->p < s->end && bare_char(*s->p))
	s->p++;
      PNode *n = node(P_STRING);
      n->str = g_strndup(b, s->p - b);
      return n;
    }
  return NULL;
}

/* ------------------------------------------------------------------ */
/* XML                                                                 */

static char *
xml_text(const char *b, const char *e)
{
  GString *out = g_string_new(NULL);
  while (b < e)
    {
      if (*b != '&')
	{
	  g_string_append_c(out, *b++);
	  continue;
	}
      const char *semi = memchr(b, ';', e - b);
      if (semi == NULL)
	{
	  g_string_append_c(out, *b++);
	  continue;
	}
      char *ent = g_strndup(b + 1, semi - b - 1);
      if (strcmp(ent, "lt") == 0) g_string_append_c(out, '<');
      else if (strcmp(ent, "gt") == 0) g_string_append_c(out, '>');
      else if (strcmp(ent, "amp") == 0) g_string_append_c(out, '&');
      else if (strcmp(ent, "quot") == 0) g_string_append_c(out, '"');
      else if (strcmp(ent, "apos") == 0) g_string_append_c(out, '\'');
      else if (ent[0] == '#')
	append_unichar(out, (gunichar)(ent[1] == 'x' ? strtoul(ent + 2, NULL, 16)
						      : strtoul(ent + 1, NULL, 10)));
      g_free(ent);
      b = semi + 1;
    }
  return g_string_free(out, FALSE);
}

/* The next element's name ("dict", "/dict", "true/"...); s->p after it. */
static char *
next_tag(Src *s)
{
  for (;;)
    {
      const char *lt = memchr(s->p, '<', s->end - s->p);
      if (lt == NULL)
	return NULL;
      s->p = lt;
      if (g_str_has_prefix(lt, "<?") || g_str_has_prefix(lt, "<!"))
	{
	  const char *e = g_str_has_prefix(lt, "<!--")
	    ? g_strstr_len(lt, s->end - lt, "-->") : memchr(lt, '>', s->end - lt);
	  if (e == NULL)
	    return NULL;
	  s->p = e + 1;
	  continue;
	}
      const char *gt = memchr(lt, '>', s->end - lt);
      if (gt == NULL)
	return NULL;
      s->p = gt + 1;
      const char *ne = lt + 1;
      while (ne < gt && !g_ascii_isspace(*ne) && *ne != '/' ) ne++;
      if (ne == lt + 1 && *ne == '/')	/* a closing tag */
	{
	  ne++;
	  while (ne < gt && !g_ascii_isspace(*ne)) ne++;
	  return g_strndup(lt + 1, ne - lt - 1);
	}
      char *name = g_strndup(lt + 1, ne - lt - 1);
      if (gt[-1] == '/')
	{
	  char *n2 = g_strconcat(name, "/", NULL);
	  g_free(name);
	  return n2;
	}
      return name;
    }
}

/* Text up to the closing tag of a simple element. */
static char *
element_text(Src *s, const char *name)
{
  char *close = g_strdup_printf("</%s>", name);
  const char *e = g_strstr_len(s->p, s->end - s->p, close);
  char *t = e ? xml_text(s->p, e) : g_strdup("");
  s->p = e ? e + strlen(close) : s->end;
  g_free(close);
  return t;
}

static PNode *parse_xml_value(Src *s, char *tag);

static PNode *
parse_xml_value(Src *s, char *tag)
{
  PNode *n = NULL;
  if (tag == NULL)
    return NULL;
  if (strcmp(tag, "dict") == 0)
    {
      n = node(P_DICT);
      char *t;
      while ((t = next_tag(s)) != NULL && strcmp(t, "/dict") != 0)
	{
	  if (strcmp(t, "key") == 0)
	    {
	      PNode *k = node(P_STRING);
	      k->str = element_text(s, "key");
	      PNode *v = parse_xml_value(s, next_tag(s));
	      if (v == NULL)
		v = node(P_STRING), v->str = g_strdup("");
	      g_ptr_array_add(n->items, k);
	      g_ptr_array_add(n->items, v);
	    }
	  g_free(t);
	}
      g_free(t);
    }
  else if (strcmp(tag, "array") == 0)
    {
      n = node(P_ARRAY);
      char *t;
      while ((t = next_tag(s)) != NULL && strcmp(t, "/array") != 0)
	{
	  PNode *v = parse_xml_value(s, t);
	  t = NULL;
	  if (v != NULL)
	    g_ptr_array_add(n->items, v);
	}
      g_free(t);
    }
  else if (strcmp(tag, "dict/") == 0)
    n = node(P_DICT);
  else if (strcmp(tag, "array/") == 0)
    n = node(P_ARRAY);
  else if (strcmp(tag, "string/") == 0)
    n = node(P_STRING), n->str = g_strdup("");
  else if (strcmp(tag, "true/") == 0 || strcmp(tag, "false/") == 0)
    n = node(P_BOOL), n->num = (tag[0] == 't');
  else if (strcmp(tag, "string") == 0 || strcmp(tag, "date") == 0)
    n = node(P_STRING), n->str = element_text(s, tag);
  else if (strcmp(tag, "integer") == 0 || strcmp(tag, "real") == 0)
    {
      char *t = element_text(s, tag);
      n = node(P_NUMBER);
      n->num = g_ascii_strtod(t, NULL);
      g_free(t);
    }
  else if (strcmp(tag, "data") == 0)
    {
      g_free(element_text(s, tag));
      n = node(P_DATA);
    }
  g_free(tag);
  return n;
}

PNode *
pl_parse(const char *text, gsize len)
{
  Src s = { text, text + len };
  skip_space(&s);
  if (s.p < s.end && *s.p == '<' && (g_str_has_prefix(s.p, "<?xml") || g_str_has_prefix(s.p, "<!DOCTYPE")
				   || g_str_has_prefix(s.p, "<plist")))
    {
      char *t;
      while ((t = next_tag(&s)) != NULL && strcmp(t, "plist") != 0)
	g_free(t);
      g_free(t);
      return parse_xml_value(&s, next_tag(&s));
    }
  return parse_text(&s);
}

PNode *
pl_read_file(const char *path)
{
  char *text;
  gsize len;
  if (!g_file_get_contents(path, &text, &len, NULL))
    return NULL;
  PNode *n = pl_parse(text, len);
  g_free(text);
  return n;
}

/* ------------------------------------------------------------------ */
/* Writing                                                             */

static void
write_value(GString *out, PNode *n, int depth)
{
  char *pad = g_strnfill(depth, '\t');
  switch (n->type)
    {
    case P_DICT:
      g_string_append_printf(out, "%s<dict>\n", pad);
      for (guint i = 0; i + 1 < n->items->len; i += 2)
	{
	  char *k = g_markup_escape_text(((PNode *)g_ptr_array_index(n->items, i))->str, -1);
	  g_string_append_printf(out, "%s\t<key>%s</key>\n", pad, k);
	  g_free(k);
	  write_value(out, g_ptr_array_index(n->items, i + 1), depth + 1);
	}
      g_string_append_printf(out, "%s</dict>\n", pad);
      break;
    case P_ARRAY:
      g_string_append_printf(out, "%s<array>\n", pad);
      for (guint i = 0; i < n->items->len; i++)
	write_value(out, g_ptr_array_index(n->items, i), depth + 1);
      g_string_append_printf(out, "%s</array>\n", pad);
      break;
    case P_STRING:
      {
	char *t = g_markup_escape_text(n->str ? n->str : "", -1);
	g_string_append_printf(out, "%s<string>%s</string>\n", pad, t);
	g_free(t);
	break;
      }
    case P_NUMBER:
      {
	char buf[G_ASCII_DTOSTR_BUF_SIZE];
	g_string_append_printf(out, "%s<real>%s</real>\n", pad,
			       g_ascii_dtostr(buf, sizeof buf, n->num));
	break;
      }
    case P_BOOL:
      g_string_append_printf(out, "%s<%s/>\n", pad, n->num ? "true" : "false");
      break;
    case P_DATA:
      g_string_append_printf(out, "%s<data></data>\n", pad);
      break;
    }
  g_free(pad);
}

gboolean
pl_write_file(const char *path, PNode *root)
{
  GString *out = g_string_new("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
    "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
    "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n");
  write_value(out, root, 0);
  g_string_append(out, "</plist>\n");
  char *dir = g_path_get_dirname(path);
  g_mkdir_with_parents(dir, 0700);
  g_free(dir);
  gboolean ok = g_file_set_contents(path, out->str, out->len, NULL);
  g_string_free(out, TRUE);
  return ok;
}

PNode *
pl_new_dict(void)
{
  return node(P_DICT);
}

void
pl_dict_set(PNode *dict, const char *key, PNode *value)
{
  for (guint i = 0; i + 1 < dict->items->len; i += 2)
    {
      PNode *k = g_ptr_array_index(dict->items, i);
      if (strcmp(k->str, key) == 0)
	{
	  pl_free(g_ptr_array_index(dict->items, i + 1));
	  g_ptr_array_index(dict->items, i + 1) = value;
	  return;
	}
    }
  PNode *k = node(P_STRING);
  k->str = g_strdup(key);
  g_ptr_array_add(dict->items, k);
  g_ptr_array_add(dict->items, value);
}

void
pl_dict_remove_index(PNode *dict, guint i)
{
  g_ptr_array_remove_range(dict->items, i, 2);
}

PNode *
pl_new_string(const char *s)
{
  PNode *n = node(P_STRING);
  n->str = g_strdup(s);
  return n;
}

PNode *
pl_new_number(double v)
{
  PNode *n = node(P_NUMBER);
  n->num = v;
  return n;
}

PNode *
pl_new_array(void)
{
  return node(P_ARRAY);
}
