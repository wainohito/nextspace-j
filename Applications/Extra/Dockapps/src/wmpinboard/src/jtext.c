/*
 *  NEXTSPACE-J: Japanese in wmpinboard's notes.
 *
 *  This code is part of the wmpinboard source package as changed for
 *  NEXTSPACE-J, which is distributed under the terms of the GNU GPL2.
 *
 *  A note is 10 cells by 6 lines (the last cell unused; see cell_t in
 *  wmpinboard.h).  Latin-1 characters take one cell and are drawn with the
 *  note's 6x10 font as before.  Japanese characters (JIS X 0208: kana,
 *  kanji, full-width signs) take two cells, the character then CELL_CONT,
 *  and are drawn 12x10 with a 10-dot JIS X 0208 font (M+ gothic of the
 *  Debian package xfonts-mplus); half-width katakana take one cell and use
 *  the JIS X 0201 font of the same family.  A double-width character never
 *  straddles two lines: fix_text() turns a half left alone by an edit into a
 *  blank.
 *
 *  Conversions go through wchar_t (Unicode with glibc): the terminal's or
 *  the input method's encoding (the locale's, UTF-8 in NEXTSPACE-J) for
 *  --add, --dump and typing, UTF-8 or Latin-1 for the X selection.
 */

#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <iconv.h>
#include <langinfo.h>
#include <wchar.h>

#include <X11/Xlib.h>

#include "wmpinboard.h"
#include "misc.h"
#include "jtext.h"

XFontStruct *jfont = 0, *kfont = 0;

/* 10-dot fonts tried in turn (xfonts-mplus has the first ones) */
static const char *jfont_names[] = {
  "-mplus-gothic-medium-r-normal--10-*-*-*-c-*-jisx0208.1990-0",
  "-*-*-medium-r-normal--10-*-*-*-c-*-jisx0208.1990-0",
  "-*-*-medium-r-normal--10-*-*-*-c-*-jisx0208.1983-0",
  0
};
static const char *kfont_names[] = {
  "-mplus-gothic-medium-r-normal--10-*-*-*-c-*-jisx0201.1976-0",
  "-*-*-medium-r-normal--10-*-*-*-c-*-jisx0201.1976-0",
  0
};

/*
 * true if <c> takes two cells (is followed by CELL_CONT)
 */
int
cell_is_wide(cell_t c)
{
  return c >= 0x100 && c != CELL_CONT && !cell_is_kana(c);
}

/*
 * true if <c> is a half-width katakana (one cell, JIS X 0201 font)
 */
int
cell_is_kana(cell_t c)
{
  return c >= 0xff61 && c <= 0xff9f;
}

int
cells_len(const cell_t *p)
{
  int i = 0;

  while (p[i]) i++;
  return i;
}

/*
 * like string_empty(): true if <p> has only blanks (the first <width> cells
 * if <width> > 0)
 */
int
cells_empty(const cell_t *p, int width)
{
  int i = 0;

  while (*p && (!width || i++ < width))
    if (*p++ != ' ') return 0;
  return 1;
}

void
cells_fill(cell_t *p, cell_t c, int n)
{
  while (n-- > 0) *p++ = c;
}

/*
 * returns a malloc()ed, 0-terminated copy of the first <len> cells of <p>
 * (all if <len> < 0)
 */
cell_t*
cells_dup(const cell_t *p, int len)
{
  cell_t *s;

  if (len < 0) len = cells_len(p);
  s = smalloc((len+1) * sizeof(cell_t));
  memcpy(s, p, len * sizeof(cell_t));
  s[len] = 0;
  return s;
}

/*
 * copies the ASCII string <s> to <dst>, including its terminating 0
 */
void
cells_from_ascii(cell_t *dst, const char *s)
{
  do *dst++ = (unsigned char) *s; while (*s++);
}

/*
 * converts <in_len> bytes from <in> with <cd>; returns the number of bytes
 * written to <out> (at most <out_len>), -1 on failure
 */
static int
conv(iconv_t cd, const char *in, size_t in_len, char *out, size_t out_len)
{
  char *ip = (char*) in, *op = out;
  size_t ol = out_len;

  iconv(cd, 0, 0, 0, 0);
  if (iconv(cd, &ip, &in_len, &op, &ol) == (size_t) -1 ||
    iconv(cd, 0, 0, &op, &ol) == (size_t) -1)
  {
    return -1;
  }
  return op - out;
}

/*
 * returns the JIS X 0208 code (0x2121..0x747e) of the Unicode character
 * <ucs>, 0 if it has none.  EUC-JP first, then EUC-JP-MS for what Windows and
 * input methods use instead (full-width tilde and minus...); rows 13 and
 * 85 and up (NEC and IBM extensions) are not in JIS X 0208 fonts.
 */
int
ucs_to_jis(unsigned long ucs)
{
  static iconv_t cd[2] = { 0, 0 };
  static const char *names[2] = { "EUC-JP", "EUC-JP-MS" };
  wchar_t w = (wchar_t) ucs;
  unsigned char out[8];
  int i, n;

  if (ucs < 0x80 || ucs == CELL_CONT) return 0;
  for (i = 0; i < 2; i++) {
    if (!cd[i]) cd[i] = iconv_open(names[i], "WCHAR_T");
    if (cd[i] == (iconv_t) -1) continue;
    n = conv(cd[i], (const char*) &w, sizeof(w), (char*) out, sizeof(out));
    if (n == 2 && out[0] >= 0xa1 && out[0] <= 0xf4 && out[0] != 0xad &&
      out[1] >= 0xa1 && out[1] <= 0xfe)
    {
      return (out[0] & 0x7f) << 8 | (out[1] & 0x7f);
    }
  }
  return 0;
}

/*
 * converts <len> bytes of <s> (up to its end if <len> < 0) in <codeset> (the
 * locale's if 0) to a malloc()ed, 0-terminated array of cells: Latin-1 and
 * half-width katakana one cell, JIS X 0208 characters two (CELL_CONT after
 * them), anything else `?' (counted in *<bad> if <bad>)
 */
cell_t*
mb_to_cells(const char *s, int len, const char *codeset, int *bad)
{
  iconv_t cd;
  wchar_t *w;
  cell_t *res, *t;
  char *ip, *op;
  size_t il, ol;
  int i, n;

  if (bad) *bad = 0;
  if (len < 0) len = strlen(s);
  if (!codeset) codeset = nl_langinfo(CODESET);
  w = smalloc((len+1) * sizeof(wchar_t));
  n = 0;
  cd = iconv_open("WCHAR_T", codeset);
  if (cd == (iconv_t) -1) {  /* take the bytes as Latin-1 */
    for (; n < len; n++) w[n] = (unsigned char) s[n];
  } else {
    ip = (char*) s;
    il = len;
    while (il) {
      op = (char*) &w[n];
      ol = (len-n) * sizeof(wchar_t);
      if (iconv(cd, &ip, &il, &op, &ol) != (size_t) -1) {
        n = (wchar_t*) op - w;
        break;
      }
      n = (wchar_t*) op - w;
      if (errno == E2BIG) break;
      /* invalid or incomplete sequence: skip a byte */
      w[n++] = '?';
      if (bad) (*bad)++;
      ip++;
      il--;
    }
    iconv_close(cd);
  }

  t = res = smalloc((2*n+1) * sizeof(cell_t));
  for (i = 0; i < n; i++) {
    unsigned long c = (unsigned long) w[i];

    if (c < 0x100 || cell_is_kana(c))
      *t++ = c;
    else if (c < 0x10000 && c != CELL_CONT && ucs_to_jis(c)) {
      *t++ = c;
      *t++ = CELL_CONT;
    } else {
      *t++ = '?';
      if (bad) (*bad)++;
    }
  }
  *t = 0;
  free(w);
  return res;
}

/*
 * converts <len> cells of <s> (up to its end if <len> < 0) to a malloc()ed
 * string in <codeset> (the locale's if 0); characters <codeset> lacks become
 * `?'
 */
char*
cells_to_mb(const cell_t *s, int len, const char *codeset)
{
  iconv_t cd;
  char *res, *op;
  size_t ol;
  int i;

  if (len < 0) len = cells_len(s);
  if (!codeset) codeset = nl_langinfo(CODESET);
  ol = 8*len + 1;
  op = res = smalloc(ol);
  cd = iconv_open(codeset, "WCHAR_T");
  for (i = 0; i < len && s[i]; i++) {
    wchar_t w = s[i];
    int n;

    if (s[i] == CELL_CONT) continue;
    n = cd == (iconv_t) -1 ? -1 :
      conv(cd, (const char*) &w, sizeof(w), op, ol-1);
    if (n < 0) {
      *op = s[i] < 0x80 ? (char) s[i] : '?';
      n = 1;
    }
    op += n;
    ol -= n;
  }
  *op = '\0';
  if (cd != (iconv_t) -1) iconv_close(cd);
  return res;
}

/*
 * returns the cell where the character at cell <pos> of <note> starts
 */
int
cell_start(int note, int pos)
{
  if (pos > 0 && pos % 10 && ndata[note].text[pos] == CELL_CONT) pos--;
  return pos;
}

/*
 * returns the last cell of the line of cell <pos>
 */
int
row_last(int pos)
{
  return pos < 50 ? 10*(pos/10) + 9 : 58;
}

/*
 * writes <c> at cell <pos> of <note>; a double-width character that does not
 * fit on the line goes to the next one (a blank in its place); returns the
 * cell after it, 59 if it did not fit at all
 */
int
put_cell(int note, int pos, cell_t c)
{
  cell_t *text = ndata[note].text;

  if (pos > 58) return 59;
  if (!cell_is_wide(c)) {
    text[pos] = c;
    return pos+1;
  }
  if (pos == row_last(pos)) {
    text[pos++] = ' ';
    if (pos > 58) return 59;
  }
  text[pos] = c;
  text[pos+1] = CELL_CONT;
  return pos+2;
}

/*
 * turns halves of double-width characters an edit left alone (or split over
 * two lines) into blanks; keeps the cursor on the start of a character
 */
void
fix_text(int note)
{
  cell_t *text = ndata[note].text;
  int i;

  for (i = 0; i < 59; i++) {
    if (cell_is_wide(text[i])) {
      if (i == row_last(i) || text[i+1] != CELL_CONT)
        text[i] = ' ';
      else
        i++;  /* skip its right half */
    } else if (text[i] == CELL_CONT)
      text[i] = ' ';
  }
  text[59] = 0;
  ndata[note].cursor = cell_start(note, ndata[note].cursor);
}

/*
 * loads the first font of <names> that exists and fits a 12x10 cell (11
 * lines including the descent, as the 10-dot ones have)
 */
static XFontStruct*
load_first(const char **names)
{
  XFontStruct *f;

  for (; *names; names++) {
    f = XLoadQueryFont(display, *names);
    if (!f) continue;
    if (f->max_bounds.ascent + f->max_bounds.descent <= 11 &&
      f->max_bounds.width <= 12)
    {
      return f;
    }
    XFreeFont(display, f);
  }
  return 0;
}

/*
 * loads the Japanese fonts; without them Japanese is shown as boxes
 */
void
load_jfonts(void)
{
  jfont = load_first(jfont_names);
  kfont = load_first(kfont_names);
  if (!jfont)
    WARN("No 10-dot JIS X 0208 font (install xfonts-mplus): Japanese\n"
      "characters are shown as boxes.");
}

/*
 * draws one character (its cell's upper left corner at <a>, <b>) with
 * fontGC on app; the font of fontGC is <font> outside of this function
 */
void
draw_cell(cell_t c, int a, int b)
{
  XRectangle r;
  char ch;

  if (c < 0x100) {
    ch = (char) c;
    XDrawString(display, app, fontGC, a, b + font->ascent, &ch, 1);
    return;
  }
  r.x = a;
  r.y = b;
  r.height = 10;
  if (cell_is_kana(c)) {
    r.width = 6;
    if (!kfont) {
      XDrawRectangle(display, app, fontGC, a+1, b+2, 3, 6);
      return;
    }
    ch = (char) (c - 0xff61 + 0xa1);
    XSetFont(display, fontGC, kfont->fid);
    XSetClipRectangles(display, fontGC, 0, 0, &r, 1, Unsorted);
    XDrawString(display, app, fontGC, a, b + 10 - kfont->descent + 1, &ch, 1);
  } else {
    int jis = ucs_to_jis(c);
    XChar2b x;

    r.width = 12;
    if (!jfont || !jis) {
      XDrawRectangle(display, app, fontGC, a+2, b+1, 7, 7);
      return;
    }
    x.byte1 = jis >> 8;
    x.byte2 = jis & 0xff;
    XSetFont(display, fontGC, jfont->fid);
    XSetClipRectangles(display, fontGC, 0, 0, &r, 1, Unsorted);
    XDrawString16(display, app, fontGC, a + 1, b + 10 - jfont->descent + 1,
      &x, 1);
  }
  XSetClipMask(display, fontGC, None);
  XSetFont(display, fontGC, font->fid);
}
