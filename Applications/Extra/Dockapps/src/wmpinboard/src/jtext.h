/*
 *  NEXTSPACE-J: Japanese in wmpinboard's notes (see jtext.c).
 *
 *  This code is part of the wmpinboard source package as changed for
 *  NEXTSPACE-J, which is distributed under the terms of the GNU GPL2.
 */

#ifndef JTEXT_H_INCLUDED
#define JTEXT_H_INCLUDED

#include "wmpinboard.h"

int     cell_is_wide(cell_t);
int     cell_is_kana(cell_t);
int     cells_len(const cell_t*);
int     cells_empty(const cell_t*, int);
void    cells_fill(cell_t*, cell_t, int);
cell_t *cells_dup(const cell_t*, int);
void    cells_from_ascii(cell_t*, const char*);
int     ucs_to_jis(unsigned long);
cell_t *mb_to_cells(const char*, int, const char*, int*);
char   *cells_to_mb(const cell_t*, int, const char*);
int     cell_start(int, int);
int     row_last(int);
int     put_cell(int, int, cell_t);
void    fix_text(int);
void    load_jfonts(void);
void    draw_cell(cell_t, int, int);

#endif  /* JTEXT_H_INCLUDED */
