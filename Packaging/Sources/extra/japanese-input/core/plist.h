/* plist.h: property lists in GNUstep's text format and in XML. */
#ifndef NBIME_PLIST_H
#define NBIME_PLIST_H
#include <glib.h>

typedef enum { P_STRING, P_NUMBER, P_BOOL, P_ARRAY, P_DICT, P_DATA } PType;

typedef struct PNode {
  PType type;
  char *str;			/* P_STRING */
  double num;			/* P_NUMBER, P_BOOL */
  GPtrArray *items;		/* P_ARRAY: values; P_DICT: key, value, ... */
} PNode;

PNode *pl_parse(const char *text, gsize len);
PNode *pl_read_file(const char *path);
gboolean pl_write_file(const char *path, PNode *root);	/* as XML */
void pl_free(PNode *n);

PNode *pl_get(PNode *dict, const char *key);
const char *pl_string(PNode *n);
double pl_number(PNode *n, double fallback);

PNode *pl_new_dict(void);
PNode *pl_new_array(void);
PNode *pl_new_string(const char *s);
PNode *pl_new_number(double v);
void pl_dict_set(PNode *dict, const char *key, PNode *value);
void pl_dict_remove_index(PNode *dict, guint i);	/* i: the key's index */

#endif
