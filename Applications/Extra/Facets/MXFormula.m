/*
  MXFormula.m
  Parsing (text -> tree of nodes, names bound to the model's items) and
  evaluation of formulas.
*/

#import "MXFormula.h"
#include <math.h>

/* ----------------------------------------------------------------- tokens */

enum { T_END, T_NUM, T_STR, T_NAME, T_OP };

@interface MXToken : NSObject
{
@public
  int        type;
  NSString   *text;     /* operator, name (quotes removed), string */
  double     number;
  NSRange    range;     /* in the formula's text */
  BOOL       quoted;
}
@end
@implementation MXToken
@end

/* Full-width operators as ASCII (names keep their characters) */
static unichar asciiOperator(unichar c)
{
  switch (c) {
  case 0xFF1D: return '=';  case 0xFF1A: return ':';  case 0xFF0B: return '+';
  case 0x2212: case 0xFF0D: return '-';
  case 0xFF0A: return '*';  case 0xFF0F: return '/';  case 0xFF08: return '(';
  case 0xFF09: return ')';  case 0xFF0C: return ',';  case 0xFF0E: return '.';
  case 0xFF3B: return '[';  case 0xFF3D: return ']';  case 0xFF1C: return '<';
  case 0xFF1E: return '>';  case 0xFF3E: return '^';  case 0xFF06: return '&';
  case 0xFF1B: return ';';  case 0x3000: return ' ';
  default: return c;
  }
}

static BOOL isOperatorChar(unichar c)
{
  return c > 0 && c < 128 && strchr("+-*/^&=<>(),;:.[]'\"", (int)c) != NULL;
}

static BOOL isDigit(unichar c)
{
  return (c >= '0' && c <= '9') || (c >= 0xFF10 && c <= 0xFF19);
}

static NSArray *tokenize(NSString *s, NSString **error)
{
  NSMutableArray *tokens = [NSMutableArray array];
  NSUInteger i = 0, n = [s length];

  while (i < n) {
    unichar c = asciiOperator([s characterAtIndex:i]);
    if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
      i++;
      continue;
    }
    MXToken *t = [[MXToken alloc] init];
    NSUInteger start = i;
    if (c == '\'' || c == '"') {
      /* 'name' or "string" ('' / "" inside: the character itself) */
      NSMutableString *v = [NSMutableString string];
      unichar q = c;
      i++;
      for (;;) {
        if (i >= n) {
          *error = q == '"' ? @"文字列の \" が閉じていません" : @"名前の ' が閉じていません";
          return nil;
        }
        unichar d = [s characterAtIndex:i];
        if (d == q) {
          if (i + 1 < n && [s characterAtIndex:i + 1] == q) {
            [v appendFormat:@"%C", q];
            i += 2;
            continue;
          }
          i++;
          break;
        }
        [v appendFormat:@"%C", d];
        i++;
      }
      t->type = (q == '"') ? T_STR : T_NAME;
      t->quoted = YES;
      t->text = v;
    } else if (isOperatorChar(c)) {
      unichar d = i + 1 < n ? asciiOperator([s characterAtIndex:i + 1]) : 0;
      NSString *op = [NSString stringWithFormat:@"%C", c];
      if ((c == '<' && (d == '>' || d == '=')) || (c == '>' && d == '=') || (c == '.' && d == '.')
          || (c == ':' && d == ':'))
        op = [NSString stringWithFormat:@"%C%C", c, d];
      t->type = T_OP;
      t->text = op;
      i += [op length];
    } else {
      /* a word: up to an operator ('.' between digits belongs to a number);
         spaces inside are part of the name */
      NSMutableString *w = [NSMutableString string];
      while (i < n) {
        unichar d = asciiOperator([s characterAtIndex:i]);
        if (d == '.' && [w length] && isDigit([w characterAtIndex:[w length] - 1])
            && i + 1 < n && isDigit([s characterAtIndex:i + 1])) {
          [w appendString:@"."];
          i++;
          continue;
        }
        /* 1e+5 */
        if ((d == '+' || d == '-') && [w length] >= 2
            && ([w hasSuffix:@"e"] || [w hasSuffix:@"E"]) && isDigit([w characterAtIndex:0])
            && [[w substringToIndex:[w length] - 1] rangeOfCharacterFromSet:
                    [[NSCharacterSet characterSetWithCharactersInString:@"0123456789."] invertedSet]].location == NSNotFound) {
          [w appendFormat:@"%C", d];
          i++;
          continue;
        }
        if (isOperatorChar(d))
          break;
        [w appendFormat:@"%C", [s characterAtIndex:i]];
        i++;
      }
      NSString *word = [w stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
      NSString *ascii = [word precomposedStringWithCompatibilityMapping];
      NSScanner *sc = [NSScanner scannerWithString:ascii];
      double v;
      if ([sc scanDouble:&v] && [sc isAtEnd] && isDigit([ascii characterAtIndex:0])) {
        t->type = T_NUM;
        t->number = v;
      } else {
        t->type = T_NAME;
      }
      t->text = word;
      /* the range without the trailing spaces */
      NSUInteger end = i;
      while (end > start && [[NSCharacterSet whitespaceCharacterSet] characterIsMember:[s characterAtIndex:end - 1]])
        end--;
      t->range = NSMakeRange(start, end - start);
      [tokens addObject:t];
      continue;
    }
    t->range = NSMakeRange(start, i - start);
    [tokens addObject:t];
  }
  MXToken *e = [[MXToken alloc] init];
  e->type = T_END;
  e->text = @"";
  e->range = NSMakeRange(n, 0);
  [tokens addObject:e];
  return tokens;
}

/* ----------------------------------------------------------------- nodes */

enum { K_NONE, K_THIS, K_PREV, K_NEXT, K_FIRST, K_LAST, K_INDEX };

/* a part of a reference: one category's items */
@interface MXRefPart : NSObject
{
@public
  MXCategory *category;
  MXItem     *item;       /* item or group (nil: the whole category) */
  MXItem     *end;        /* a range item..end */
  int        keyword;     /* relative: K_THIS... ; K_INDEX: [n] */
  long       offset;      /* +/- of the keyword, n of [n] */
}
@end
@implementation MXRefPart
@end

@interface MXRef : NSObject
{
@public
  NSArray *parts;   /* of MXRefPart, at most one per category */
}
@end
@implementation MXRef
@end

@interface MXNode : NSObject
{
@public
  int      kind;     /* 'n' number, 's' string, 'r' ref, 'u' unary, 'b' binary, 'f' function */
  double   number;
  NSString *string;  /* string, operator, function name */
  MXRef    *ref;
  MXNode   *a, *b;
  NSArray  *args;
}
@end
@implementation MXNode
@end

/* ----------------------------------------------------------------- parser */

@interface MXParser : NSObject
{
@public
  NSArray     *tokens;
  NSUInteger  pos;
  MXWorksheet *sheet;
  NSString    *error;
  BOOL        groupFunction;
  NSMutableSet *groupCats;   /* categories of the group functions' arguments */
}
@end

@implementation MXParser

- (MXToken *) peek { return [tokens objectAtIndex:pos]; }
- (MXToken *) next { return [tokens objectAtIndex:pos++]; }

- (BOOL) isOp: (NSString *)op
{
  MXToken *t = [self peek];
  return t->type == T_OP && [t->text isEqualToString:op];
}

- (BOOL) accept: (NSString *)op
{
  if ([self isOp:op]) {
    pos++;
    return YES;
  }
  return NO;
}

- (id) fail: (NSString *)message
{
  if (error == nil)
    error = message;
  return nil;
}

/* a name: "Group.Item" or "Category.Item" or a single name */
- (MXItem *) findIn: (MXItem *)group named: (NSString *)n
{
  NSString *k = MXNameKey(n);
  for (MXItem *c in [group children]) {
    if ([MXNameKey([c name]) isEqualToString:k])
      return c;
    if ([c isGroup]) {
      MXItem *f = [self findIn:c named:n];
      if (f)
        return f;
    }
  }
  return nil;
}

/* resolves a dotted name to a part: item, group or category */
- (MXRefPart *) partForNames: (NSArray *)names
{
  MXRefPart *p = [[MXRefPart alloc] init];
  NSString *first = [names objectAtIndex:0];
  MXItem *item = nil;
  MXCategory *cat = nil;

  if ([names count] == 1) {
    NSArray *items = [sheet itemsNamed:first];
    if ([items count] > 1)
      return [self fail:[NSString stringWithFormat:@"「%@」は複数のカテゴリにあります (カテゴリ.項目 と書いてください)", first]];
    if ([items count] == 1)
      item = [items objectAtIndex:0];
    else if ((cat = [sheet categoryNamed:first]) == nil)
      return [self fail:[NSString stringWithFormat:@"「%@」という項目・グループ・カテゴリはありません", first]];
  } else {
    /* the first: a category or a group; the rest: inside it */
    MXItem *scope = nil;
    cat = [sheet categoryNamed:first];
    if (cat)
      scope = [cat root];
    else {
      NSArray *items = [sheet itemsNamed:first];
      for (MXItem *i in items)
        if ([i isGroup])
          scope = i;
      if (scope == nil)
        return [self fail:[NSString stringWithFormat:@"「%@」というグループ・カテゴリはありません", first]];
    }
    NSUInteger k;
    for (k = 1; k < [names count]; k++) {
      item = [self findIn:scope named:[names objectAtIndex:k]];
      if (item == nil)
        return [self fail:[NSString stringWithFormat:@"「%@」に「%@」はありません",
                                    [scope parent] ? [scope name] : [cat name], [names objectAtIndex:k]]];
      scope = item;
    }
    cat = nil;
  }
  p->item = item;
  p->category = item ? [item category] : cat;
  return p;
}

- (NSArray *) dottedName
{
  NSMutableArray *names = [NSMutableArray array];
  MXToken *t = [self peek];
  if (t->type != T_NAME)
    return [self fail:[NSString stringWithFormat:@"名前がありません: %@", t->type == T_END ? @"(終わり)" : t->text]];
  [names addObject:[self next]->text];
  while ([self isOp:@"."]) {
    pos++;
    t = [self peek];
    if (t->type != T_NAME)
      return [self fail:@". のあとに名前がありません"];
    [names addObject:[self next]->text];
  }
  return names;
}

- (MXRefPart *) refPart
{
  NSArray *names = [self dottedName];
  if (!names)
    return nil;
  MXRefPart *p = [self partForNames:names];
  if (!p)
    return nil;
  if ([self accept:@".."]) {
    NSArray *e = [self dottedName];
    if (!e)
      return nil;
    MXRefPart *q = [self partForNames:e];
    if (!q)
      return nil;
    if (!p->item || !q->item || [q->item category] != [p->item category])
      return [self fail:@".. の両側は同じカテゴリの項目にしてください"];
    p->end = q->item;
  }
  if ([self accept:@"["]) {
    MXToken *t = [self next];
    NSString *k = t->type == T_NAME ? [t->text uppercaseString] : nil;
    if (t->type == T_NUM) {
      p->keyword = K_INDEX;
      p->offset = (long)t->number;
    } else if ([k isEqualToString:@"THIS"]) p->keyword = K_THIS;
    else if ([k isEqualToString:@"PREV"]) p->keyword = K_PREV;
    else if ([k isEqualToString:@"NEXT"]) p->keyword = K_NEXT;
    else if ([k isEqualToString:@"FIRST"]) p->keyword = K_FIRST;
    else if ([k isEqualToString:@"LAST"]) p->keyword = K_LAST;
    else
      return [self fail:@"[ ] の中は THIS PREV NEXT FIRST LAST か番号です"];
    if (p->keyword != K_INDEX && ([self isOp:@"+"] || [self isOp:@"-"])) {
      BOOL minus = [[self next]->text isEqualToString:@"-"];
      MXToken *num = [self next];
      if (num->type != T_NUM)
        return [self fail:@"[ ] の +/- のあとに数がありません"];
      p->offset = minus ? -(long)num->number : (long)num->number;
    }
    if (![self accept:@"]"])
      return [self fail:@"] がありません"];
    if (p->item && ![p->item isGroup])
      return [self fail:@"[ ] はカテゴリかグループに付けます"];
  }
  return p;
}

- (MXRef *) ref
{
  NSMutableArray *parts = [NSMutableArray array];
  do {
    MXRefPart *p = [self refPart];
    if (!p)
      return nil;
    for (MXRefPart *q in parts)
      if (q->category == p->category)
        return [self fail:[NSString stringWithFormat:@"カテゴリ「%@」の項目が 2 つあります", [p->category name]]];
    [parts addObject:p];
  } while ([self accept:@":"]);
  MXRef *r = [[MXRef alloc] init];
  r->parts = parts;
  return r;
}

- (MXNode *) primary
{
  MXToken *t = [self peek];
  MXNode *n = [[MXNode alloc] init];
  if (t->type == T_NUM) {
    pos++;
    n->kind = 'n';
    n->number = t->number;
    return n;
  }
  if (t->type == T_STR) {
    pos++;
    n->kind = 's';
    n->string = t->text;
    return n;
  }
  if ([self accept:@"("]) {
    n = [self expression];
    if (n && ![self accept:@")"])
      return [self fail:@") がありません"];
    return n;
  }
  if (t->type == T_NAME && !t->quoted) {
    MXToken *u = [tokens objectAtIndex:pos + 1];
    if (u->type == T_OP && [u->text isEqualToString:@"("]) {
      pos += 2;
      n->kind = 'f';
      n->string = [[t->text precomposedStringWithCompatibilityMapping] uppercaseString];
      if ([n->string hasPrefix:@"GROUP"])
        groupFunction = YES;
      NSMutableArray *args = [NSMutableArray array];
      if (![self accept:@")"]) {
        do {
          MXNode *a = [self expression];
          if (!a)
            return nil;
          [args addObject:a];
        } while ([self accept:@","] || [self accept:@";"]);
        if (![self accept:@")"])
          return [self fail:@"関数の ) がありません"];
      }
      n->args = args;
      if ([n->string hasPrefix:@"GROUP"]) {
        if (!groupCats)
          groupCats = [NSMutableSet set];
        for (MXNode *a in args)
          if (a->kind == 'r')
            for (MXRefPart *p in a->ref->parts)
              if (p->category)
                [groupCats addObject:p->category];
      }
      return n;
    }
  }
  if (t->type == T_NAME) {
    n->kind = 'r';
    n->ref = [self ref];
    return n->ref ? n : nil;
  }
  return [self fail:t->type == T_END ? @"式が途中で終わっています"
                                     : [NSString stringWithFormat:@"「%@」はここに置けません", t->text]];
}

- (MXNode *) unary
{
  if ([self isOp:@"-"] || [self isOp:@"+"]) {
    NSString *op = [self next]->text;
    MXNode *a = [self unary];
    if (!a)
      return nil;
    MXNode *n = [[MXNode alloc] init];
    n->kind = 'u';
    n->string = op;
    n->a = a;
    return n;
  }
  return [self primary];
}

- (MXNode *) binary: (MXNode *)a op: (NSString *)op b: (MXNode *)b
{
  if (!a || !b)
    return nil;
  MXNode *n = [[MXNode alloc] init];
  n->kind = 'b';
  n->string = op;
  n->a = a;
  n->b = b;
  return n;
}

- (MXNode *) power
{
  MXNode *a = [self unary];
  if (a && [self accept:@"^"])
    return [self binary:a op:@"^" b:[self power]];
  return a;
}

- (MXNode *) term
{
  MXNode *a = [self power];
  while (a && ([self isOp:@"*"] || [self isOp:@"/"])) {
    NSString *op = [self next]->text;
    a = [self binary:a op:op b:[self power]];
  }
  return a;
}

- (MXNode *) additive
{
  MXNode *a = [self term];
  while (a && ([self isOp:@"+"] || [self isOp:@"-"])) {
    NSString *op = [self next]->text;
    a = [self binary:a op:op b:[self term]];
  }
  return a;
}

- (MXNode *) concat
{
  MXNode *a = [self additive];
  while (a && [self accept:@"&"])
    a = [self binary:a op:@"&" b:[self additive]];
  return a;
}

- (MXNode *) expression
{
  MXNode *a = [self concat];
  while (a && ([self isOp:@"="] || [self isOp:@"<>"] || [self isOp:@"<"] || [self isOp:@">"]
               || [self isOp:@"<="] || [self isOp:@">="])) {
    NSString *op = [self next]->text;
    a = [self binary:a op:op b:[self concat]];
  }
  return a;
}
@end

/* ---------------------------------------------------------------- formula */

/* Top-level positions of a keyword (SKIP) or character, outside quotes
   and parentheses */
static NSArray *splitTop(NSString *s, NSString *keyword)
{
  NSMutableArray *parts = [NSMutableArray array];
  NSUInteger i, n = [s length], start = 0, kl = [keyword length];
  int depth = 0;
  unichar q = 0;
  for (i = 0; i < n; i++) {
    unichar c = asciiOperator([s characterAtIndex:i]);
    if (q) {
      if (c == q)
        q = 0;
      continue;
    }
    if (c == '\'' || c == '"')
      q = c;
    else if (c == '(' || c == '[')
      depth++;
    else if (c == ')' || c == ']')
      depth--;
    else if (depth == 0 && kl > 1 && i + kl <= n
             && [[s substringWithRange:NSMakeRange(i, kl)] caseInsensitiveCompare:keyword] == NSOrderedSame
             && (i == 0 || [[NSCharacterSet whitespaceCharacterSet] characterIsMember:[s characterAtIndex:i - 1]])
             && (i + kl == n || [[NSCharacterSet whitespaceCharacterSet] characterIsMember:[s characterAtIndex:i + kl]])) {
      [parts addObject:[s substringWithRange:NSMakeRange(start, i - start)]];
      start = i + kl;
      i += kl - 1;
    } else if (depth == 0 && kl == 1 && c == [keyword characterAtIndex:0]) {
      [parts addObject:[s substringWithRange:NSMakeRange(start, i - start)]];
      start = i + 1;
      if (c == '=')   /* only the first = */
        break;
    }
  }
  [parts addObject:[s substringFromIndex:start]];
  return parts;
}

@implementation MXFormula

- (id) initWithText: (NSString *)t sheet: (MXWorksheet *)s
{
  self = [super init];
  text = [t copy];
  sheet = s;
  return self;
}

- (NSString *) text { return text; }

- (void) setText: (NSString *)t
{
  text = [t copy];
  [self invalidate];
}

- (void) invalidate
{
  parsed = NO;
  error = nil;
  lhs = rhs = inRef = nil;
  skips = nil;
  targetSets = inSets = skipSets = nil;
}

/* per category: the uids a ref covers (NSNull: all) */
- (NSArray *) setsOfRef: (MXRef *)r
{
  NSMutableArray *sets = [NSMutableArray array];
  for (MXCategory *c in [sheet categories]) {
    id set = [NSNull null];
    for (MXRefPart *p in r->parts) {
      if (p->category != c)
        continue;
      NSArray *leaves = nil;
      NSArray *all = [c items];
      if (p->item && p->end) {
        NSUInteger a = [all indexOfObjectIdenticalTo:[[p->item leaves] objectAtIndex:0]];
        NSUInteger b = [all indexOfObjectIdenticalTo:[[p->end leaves] lastObject]];
        if (a != NSNotFound && b != NSNotFound)
          leaves = [all subarrayWithRange:NSMakeRange(MIN(a, b), (MAX(a, b) - MIN(a, b)) + 1)];
      } else if (p->keyword == K_INDEX || p->keyword == K_FIRST || p->keyword == K_LAST) {
        /* one item: [n], [FIRST+k], [LAST-k] */
        NSArray *in = p->item ? [p->item leaves] : all;
        long at = p->keyword == K_INDEX ? p->offset - 1
                : p->keyword == K_FIRST ? p->offset : (long)[in count] - 1 + p->offset;
        if (at >= 0 && at < (long)[in count])
          leaves = [NSArray arrayWithObject:[in objectAtIndex:at]];
        else
          leaves = [NSArray array];
      } else if (p->item) {
        leaves = [p->item leaves];
      }
      if (leaves) {
        NSMutableSet *u = [NSMutableSet set];
        for (MXItem *i in leaves)
          [u addObject:[NSNumber numberWithUnsignedInteger:[i uid]]];
        set = u;
      }
    }
    [sets addObject:set];
  }
  return sets;
}

- (void) parse
{
  if (parsed)
    return;
  parsed = YES;
  NSString *t = text;
  /* In ref, ... (Windows) */
  NSString *trim = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  NSString *inText = nil;
  if ([trim length] > 3 && [[trim substringToIndex:3] caseInsensitiveCompare:@"in "] == NSOrderedSame) {
    NSArray *p = splitTop([trim substringFromIndex:3], @",");
    if ([p count] < 2)
      p = splitTop([trim substringFromIndex:3], @";");
    if ([p count] >= 2) {
      inText = [p objectAtIndex:0];
      t = [[p subarrayWithRange:NSMakeRange(1, [p count] - 1)] componentsJoinedByString:@","];
    }
  }
  NSArray *bySkip = splitTop(t, @"SKIP");
  NSArray *sides = splitTop([bySkip objectAtIndex:0], @"=");
  if ([sides count] < 2) {
    error = @"= がありません (左辺 = 右辺)";
    return;
  }
  MXParser *ps = [[MXParser alloc] init];
  ps->sheet = sheet;
  NSString *err = nil;
  /* left side */
  ps->tokens = tokenize([sides objectAtIndex:0], &err);
  ps->pos = 0;
  if (!ps->tokens) {
    error = err;
    return;
  }
  lhs = [ps ref];
  if (lhs && [ps peek]->type != T_END)
    [ps fail:@"左辺は項目の名前 (と : ) だけにしてください"];
  /* right side */
  if (!ps->error) {
    ps->tokens = tokenize([sides objectAtIndex:1], &err);
    ps->pos = 0;
    if (!ps->tokens) {
      error = err;
      return;
    }
    rhs = [ps expression];
    if (rhs && [ps peek]->type != T_END)
      [ps fail:[NSString stringWithFormat:@"「%@」はここに置けません", [ps peek]->text]];
  }
  /* SKIP a, b; In */
  NSMutableArray *sk = [NSMutableArray array];
  NSUInteger k;
  for (k = 1; !ps->error && k < [bySkip count]; k++) {
    for (NSString *part in splitTop([bySkip objectAtIndex:k], @",")) {
      ps->tokens = tokenize(part, &err);
      ps->pos = 0;
      if (!ps->tokens) {
        error = err;
        return;
      }
      MXRef *r = [ps ref];
      if (r)
        [sk addObject:r];
    }
  }
  if (!ps->error && inText) {
    ps->tokens = tokenize(inText, &err);
    ps->pos = 0;
    inRef = ps->tokens ? [ps ref] : nil;
  }
  if (ps->error || err) {
    error = ps->error ? ps->error : err;
    lhs = rhs = nil;
    return;
  }
  skips = sk;
  usesGroupFunction = ps->groupFunction;
  groupCategories = ps->groupCats ? [ps->groupCats copy] : [NSSet set];
  targetSets = [self setsOfRef:lhs];
  inSets = inRef ? [self setsOfRef:inRef] : nil;
  NSMutableArray *ss = [NSMutableArray array];
  for (MXRef *r in skips)
    [ss addObject:[self setsOfRef:r]];
  skipSets = ss;
}

- (NSString *) error
{
  [self parse];
  return error;
}

- (BOOL) usesGroupFunction
{
  [self parse];
  return usesGroupFunction;
}

- (NSSet *) groupCategories
{
  [self parse];
  return groupCategories;
}

static BOOL cellIn(MXCell *cell, NSArray *sets)
{
  NSUInteger i;
  for (i = 0; i < [cell count] && i < [sets count]; i++) {
    id s = [sets objectAtIndex:i];
    if (s != [NSNull null]
        && ![s containsObject:[NSNumber numberWithUnsignedInteger:[[cell objectAtIndex:i] uid]]])
      return NO;
  }
  return YES;
}

- (BOOL) targetsCell: (MXCell *)cell
{
  [self parse];
  if (error || !targetSets)
    return NO;
  if (!cellIn(cell, targetSets))
    return NO;
  if (inSets && !cellIn(cell, inSets))
    return NO;
  for (NSArray *s in skipSets)
    if (cellIn(cell, s))
      return NO;
  return YES;
}

/* the cells of the target sets, less the skipped (at most limit: more,
   nil; *total gets the size of the target sets) */
- (NSArray *) cellsUpTo: (NSUInteger)limit total: (NSUInteger *)totalOut count: (NSUInteger *)countOut
{
  [self parse];
  if (countOut) *countOut = 0;
  if (error)
    return [NSArray array];
  NSMutableArray *axes = [NSMutableArray array];
  NSUInteger i = 0;
  for (MXCategory *c in [sheet categories]) {
    id s = [targetSets objectAtIndex:i++];
    NSMutableArray *a = [NSMutableArray array];
    for (MXItem *it in [c items])
      if (s == [NSNull null] || [s containsObject:[NSNumber numberWithUnsignedInteger:[it uid]]])
        [a addObject:it];
    [axes addObject:a];
  }
  NSUInteger total = 1;
  for (NSArray *a in axes)
    total *= [a count];
  if (totalOut) *totalOut = total;
  if (total > 200000)
    return nil;
  NSMutableArray *out = limit ? [NSMutableArray array] : nil;
  NSUInteger idx, count = 0;
  for (idx = 0; idx < total; idx++) {
    NSMutableArray *cell = [NSMutableArray array];
    NSUInteger r = idx;
    for (NSArray *a in axes) {
      [cell addObject:[a objectAtIndex:r % [a count]]];
      r /= [a count];
    }
    if ([self targetsCell:cell]) {
      count++;
      if (out && [out count] < limit)
        [out addObject:cell];
    }
  }
  if (countOut) *countOut = count;
  return out;
}

- (NSUInteger) countOfTargets
{
  NSUInteger total = 0, count = 0;
  if (![self cellsUpTo:0 total:&total count:&count] && total > 200000)
    return total;
  return count;
}

- (NSArray *) targetCells
{
  NSArray *a = [self cellsUpTo:20000 total:NULL count:NULL];
  return a ? a : [NSArray array];
}

/* the text before = (without In ...,), and the text with a SKIP more */
- (NSString *) leftSideText
{
  NSString *t = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  if ([t length] > 3 && [[t substringToIndex:3] caseInsensitiveCompare:@"in "] == NSOrderedSame) {
    NSArray *p = splitTop([t substringFromIndex:3], @",");
    if ([p count] < 2)
      p = splitTop([t substringFromIndex:3], @";");
    if ([p count] >= 2)
      t = [[p subarrayWithRange:NSMakeRange(1, [p count] - 1)] componentsJoinedByString:@","];
  }
  NSArray *sides = splitTop([splitTop(t, @"SKIP") objectAtIndex:0], @"=");
  return [[sides objectAtIndex:0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

- (NSString *) textAddingSkip: (NSString *)ref
{
  NSString *t = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if ([splitTop(t, @"SKIP") count] > 1)
    return [NSString stringWithFormat:@"%@, %@", t, ref];
  return [NSString stringWithFormat:@"%@ SKIP %@", t, ref];
}

/* ------------------------------------------------------------- evaluation */

/* The cells of a reference in the context of a cell (one item per
   category: the reference's, else the context's) */
- (NSArray *) cellsOfRef: (MXRef *)r context: (MXCell *)ctx error: (MXError **)err
{
  NSMutableArray *axes = [NSMutableArray array];
  NSUInteger ci = 0;
  for (MXCategory *c in [sheet categories]) {
    MXItem *here = [ctx objectAtIndex:ci];
    NSArray *axis = [NSArray arrayWithObject:here];
    for (MXRefPart *p in r->parts) {
      if (p->category != c)
        continue;
      NSArray *all = [c items];
      if (p->keyword && p->keyword != K_INDEX) {
        /* relative: within the group (or the category) of the context's item */
        NSArray *in = p->item ? [p->item leaves] : all;
        NSUInteger at = [in indexOfObjectIdenticalTo:here];
        long target;
        if (at == NSNotFound) {
          axis = [NSArray array];
          break;
        }
        switch (p->keyword) {
        case K_PREV:  target = (long)at - 1 + p->offset; break;
        case K_NEXT:  target = (long)at + 1 + p->offset; break;
        case K_FIRST: target = p->offset; break;
        case K_LAST:  target = (long)[in count] - 1 + p->offset; break;
        default:      target = (long)at + p->offset; break;
        }
        axis = (target >= 0 && target < (long)[in count]) ? [NSArray arrayWithObject:[in objectAtIndex:target]]
                                                          : [NSArray array];
      } else if (p->keyword == K_INDEX) {
        NSArray *in = p->item ? [p->item leaves] : all;
        axis = (p->offset >= 1 && p->offset <= (long)[in count])
                 ? [NSArray arrayWithObject:[in objectAtIndex:p->offset - 1]] : [NSArray array];
      } else if (p->item && p->end) {
        NSUInteger a = [all indexOfObjectIdenticalTo:[[p->item leaves] objectAtIndex:0]];
        NSUInteger b = [all indexOfObjectIdenticalTo:[[p->end leaves] lastObject]];
        axis = [all subarrayWithRange:NSMakeRange(MIN(a, b), MAX(a, b) - MIN(a, b) + 1)];
      } else if (p->item) {
        axis = [p->item leaves];
      } else {
        axis = all;
      }
    }
    [axes addObject:axis];
    ci++;
  }
  NSUInteger total = 1;
  for (NSArray *a in axes)
    total *= [a count];
  NSMutableArray *cells = [NSMutableArray arrayWithCapacity:total];
  NSUInteger idx;
  for (idx = 0; idx < total; idx++) {
    NSMutableArray *cell = [NSMutableArray array];
    NSUInteger r2 = idx;
    for (NSArray *a in axes) {
      [cell addObject:[a objectAtIndex:r2 % [a count]]];
      r2 /= [a count];
    }
    [cells addObject:cell];
  }
  return cells;
}

static BOOL isNumber(id v) { return [v isKindOfClass:[NSNumber class]]; }
static BOOL isError(id v) { return [v isKindOfClass:[MXError class]]; }
static id num(double d)
{
  if (isnan(d) || isinf(d))
    return [MXError error:@"#計算"];
  return [NSNumber numberWithDouble:d];
}

/* a value as a number (empty: 0; text: an error unless it is a number) */
static id asNumber(id v)
{
  if (v == nil)
    return [NSNumber numberWithDouble:0];
  if (isNumber(v) || isError(v))
    return v;
  if ([v isKindOfClass:[NSString class]]) {
    NSScanner *s = [NSScanner scannerWithString:v];
    double d;
    if ([s scanDouble:&d] && [s isAtEnd])
      return [NSNumber numberWithDouble:d];
    if ([[v stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] length] == 0)
      return [NSNumber numberWithDouble:0];
  }
  return [MXError error:@"#値"];
}

static NSString *asString(id v)
{
  if (v == nil)
    return @"";
  if (isNumber(v)) {
    double d = [v doubleValue];
    if (d == floor(d) && fabs(d) < 1e15)
      return [NSString stringWithFormat:@"%.0f", d];
    return [NSString stringWithFormat:@"%.15g", d];
  }
  return [v description];
}

- (id) eval: (MXNode *)n cell: (MXCell *)cell
{
  switch (n->kind) {
  case 'n':
    return [NSNumber numberWithDouble:n->number];
  case 's':
    return n->string;
  case 'r': {
    MXError *e = nil;
    NSArray *cells = [self cellsOfRef:n->ref context:cell error:&e];
    if ([cells count] == 1)
      return [sheet valueOfCell:[cells objectAtIndex:0]];
    if ([cells count] == 0)
      return nil;   /* PREV of the first: empty (0) */
    return [MXError error:@"#範囲"];   /* several cells where one is wanted */
  }
  case 'u': {
    id v = asNumber([self eval:n->a cell:cell]);
    if (isError(v))
      return v;
    return [n->string isEqualToString:@"-"] ? num(-[v doubleValue]) : v;
  }
  case 'b': {
    id a = [self eval:n->a cell:cell], b = [self eval:n->b cell:cell];
    NSString *op = n->string;
    if (isError(a))
      return a;
    if (isError(b))
      return b;
    if ([op isEqualToString:@"&"])
      return [asString(a) stringByAppendingString:asString(b)];
    if ([op isEqualToString:@"="] || [op isEqualToString:@"<>"] || [op isEqualToString:@"<"]
        || [op isEqualToString:@">"] || [op isEqualToString:@"<="] || [op isEqualToString:@">="]) {
      NSComparisonResult r;
      if ([a isKindOfClass:[NSString class]] || [b isKindOfClass:[NSString class]])
        r = [asString(a) caseInsensitiveCompare:asString(b)];
      else {
        double x = [asNumber(a) doubleValue], y = [asNumber(b) doubleValue];
        r = x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
      }
      BOOL t = [op isEqualToString:@"="] ? r == NSOrderedSame
             : [op isEqualToString:@"<>"] ? r != NSOrderedSame
             : [op isEqualToString:@"<"] ? r == NSOrderedAscending
             : [op isEqualToString:@">"] ? r == NSOrderedDescending
             : [op isEqualToString:@"<="] ? r != NSOrderedDescending
             : r != NSOrderedAscending;
      return [NSNumber numberWithDouble:t ? 1 : 0];
    }
    a = asNumber(a);
    b = asNumber(b);
    if (isError(a))
      return a;
    if (isError(b))
      return b;
    double x = [a doubleValue], y = [b doubleValue];
    switch ([op characterAtIndex:0]) {
    case '+': return num(x + y);
    case '-': return num(x - y);
    case '*': return num(x * y);
    case '/': return y == 0 ? [MXError error:@"#0除算"] : num(x / y);
    case '^': return num(pow(x, y));
    }
    return [MXError error:@"#演算"];
  }
  case 'f':
    return [self call:n cell:cell];
  }
  return nil;
}

/* the values of the arguments of an aggregate (cells of references, values) */
- (NSArray *) valuesOf: (NSArray *)args cell: (MXCell *)cell group: (BOOL)group error: (MXError **)err
{
  NSMutableArray *vals = [NSMutableArray array];
  for (MXNode *a in args) {
    if (a->kind == 'r') {
      NSMutableSet *cats = [NSMutableSet set];
      for (MXRefPart *p in a->ref->parts)
        if (p->category)
          [cats addObject:p->category];
      for (MXCell *c in [self cellsOfRef:a->ref context:cell error:err]) {
        if (group) {
          /* group functions skip the cells of other group functions over
             the same category (subtotals), as Improv did */
          MXFormula *f = [sheet formulaOfCell:c];
          if (f && [f usesGroupFunction] && ([cats count] == 0 || [[f groupCategories] count] == 0
                                             || [[f groupCategories] intersectsSet:cats]))
            continue;
        }
        id v = [sheet valueOfCell:c];
        if (isError(v)) {
          *err = v;
          return nil;
        }
        if (v)
          [vals addObject:v];
      }
    } else {
      id v = [self eval:a cell:cell];
      if (isError(v)) {
        *err = v;
        return nil;
      }
      if (v)
        [vals addObject:v];
    }
  }
  return vals;
}

static NSArray *numbers(NSArray *vals)
{
  NSMutableArray *a = [NSMutableArray array];
  for (id v in vals)
    if (isNumber(v))
      [a addObject:v];
  return a;
}

static double variance(NSArray *ns, BOOL sample)
{
  double sum = 0, sq = 0;
  NSUInteger n = [ns count];
  for (NSNumber *v in ns)
    sum += [v doubleValue];
  double mean = n ? sum / n : 0;
  for (NSNumber *v in ns)
    sq += ([v doubleValue] - mean) * ([v doubleValue] - mean);
  return n > (sample ? 1 : 0) ? sq / (n - (sample ? 1 : 0)) : 0;
}

- (id) call: (MXNode *)n cell: (MXCell *)cell
{
  NSString *f = n->string;
  NSArray *args = n->args;
  NSUInteger argc = [args count];
  BOOL group = [f hasPrefix:@"GROUP"];
  NSString *base = group ? [f substringFromIndex:5] : f;

  /* aggregates */
  if ([base isEqualToString:@"SUM"] || [base isEqualToString:@"AVG"] || [base isEqualToString:@"AVERAGE"]
      || [base isEqualToString:@"MIN"] || [base isEqualToString:@"MAX"] || [base isEqualToString:@"COUNT"]
      || [base isEqualToString:@"STD"] || [base isEqualToString:@"STDS"] || [base isEqualToString:@"VAR"]
      || [base isEqualToString:@"VARS"] || [base isEqualToString:@"PRODUCT"]) {
    MXError *err = nil;
    NSArray *vals = [self valuesOf:args cell:cell group:group error:&err];
    if (err)
      return err;
    NSArray *ns = numbers(vals);
    double s = 0, p = 1;
    for (NSNumber *v in ns) {
      s += [v doubleValue];
      p *= [v doubleValue];
    }
    if ([base isEqualToString:@"SUM"]) return num(s);
    if ([base isEqualToString:@"PRODUCT"]) return num([ns count] ? p : 0);
    if ([base isEqualToString:@"COUNT"]) return num([vals count]);
    if ([ns count] == 0)
      return [base hasPrefix:@"MIN"] || [base hasPrefix:@"MAX"] ? num(0) : [MXError error:@"#0除算"];
    if ([base hasPrefix:@"AV"]) return num(s / [ns count]);
    if ([base isEqualToString:@"MIN"] || [base isEqualToString:@"MAX"]) {
      double m = [[ns objectAtIndex:0] doubleValue];
      for (NSNumber *v in ns)
        m = [base isEqualToString:@"MIN"] ? MIN(m, [v doubleValue]) : MAX(m, [v doubleValue]);
      return num(m);
    }
    if ([base isEqualToString:@"VAR"]) return num(variance(ns, NO));
    if ([base isEqualToString:@"VARS"]) return num(variance(ns, YES));
    if ([base isEqualToString:@"STD"]) return num(sqrt(variance(ns, NO)));
    return num(sqrt(variance(ns, YES)));
  }
  if (group)
    return [MXError error:[NSString stringWithFormat:@"#関数 %@", f]];

  /* conditions */
  if ([f isEqualToString:@"IF"]) {
    if (argc < 2 || argc > 3)
      return [MXError error:@"#引数"];
    id c = asNumber([self eval:[args objectAtIndex:0] cell:cell]);
    if (isError(c))
      return c;
    if ([c doubleValue] != 0)
      return [self eval:[args objectAtIndex:1] cell:cell];
    return argc == 3 ? [self eval:[args objectAtIndex:2] cell:cell] : num(0);
  }
  if ([f isEqualToString:@"ISEMPTY"] || [f isEqualToString:@"ISERR"] || [f isEqualToString:@"ISNUMBER"]
      || [f isEqualToString:@"ISSTRING"]) {
    if (argc != 1)
      return [MXError error:@"#引数"];
    id v = [self eval:[args objectAtIndex:0] cell:cell];
    BOOL t = [f isEqualToString:@"ISEMPTY"] ? (v == nil || ([v isKindOfClass:[NSString class]] && [v length] == 0))
           : [f isEqualToString:@"ISERR"] ? isError(v)
           : [f isEqualToString:@"ISNUMBER"] ? isNumber(v)
           : [v isKindOfClass:[NSString class]];
    return num(t ? 1 : 0);
  }
  if ([f isEqualToString:@"AND"] || [f isEqualToString:@"OR"]) {
    BOOL r = [f isEqualToString:@"AND"];
    for (MXNode *a in args) {
      id v = asNumber([self eval:a cell:cell]);
      if (isError(v))
        return v;
      if ([f isEqualToString:@"AND"])
        r = r && [v doubleValue] != 0;
      else
        r = r || [v doubleValue] != 0;
    }
    return num(r ? 1 : 0);
  }
  if ([f isEqualToString:@"TRUE"]) return num(1);
  if ([f isEqualToString:@"FALSE"]) return num(0);
  if ([f isEqualToString:@"PI"]) return num(M_PI);
  if ([f isEqualToString:@"NA"]) return [MXError error:@"#N/A"];
  if ([f isEqualToString:@"ERR"]) return [MXError error:@"#ERR"];
  if ([f isEqualToString:@"ITEMNAME"] || [f isEqualToString:@"ITEMCOUNT"]) {
    /* ITEMNAME(Category): the name of the cell's item of the category;
       ITEMCOUNT(Category or Group): the number of its items */
    MXNode *a0 = argc == 1 ? [args objectAtIndex:0] : nil;
    if (a0 == nil || a0->kind != 'r')
      return [MXError error:@"#引数"];
    MXRefPart *p = [a0->ref->parts objectAtIndex:0];
    if ([f isEqualToString:@"ITEMCOUNT"])
      return num(p->item ? [[p->item leaves] count] : [[p->category items] count]);
    return [[cell objectAtIndex:[[sheet categories] indexOfObjectIdenticalTo:p->category]] name];
  }

  /* text */
  NSMutableArray *v = [NSMutableArray array];
  for (MXNode *a in args) {
    id x = [self eval:a cell:cell];
    if (isError(x))
      return x;
    [v addObject:x ? x : [NSNull null]];
  }
#define ARG(i) ([v objectAtIndex:(i)] == [NSNull null] ? nil : [v objectAtIndex:(i)])
#define NUM(i) asNumber(ARG(i))
  if ([f isEqualToString:@"STRING"] || [f isEqualToString:@"UPPER"] || [f isEqualToString:@"LOWER"]
      || [f isEqualToString:@"TRIM"] || [f isEqualToString:@"LENGTH"] || [f isEqualToString:@"LEN"]
      || [f isEqualToString:@"PROPER"] || [f isEqualToString:@"VALUE"]) {
    if (argc < 1)
      return [MXError error:@"#引数"];
    NSString *s = asString(ARG(0));
    if ([f isEqualToString:@"STRING"]) {
      if (argc == 2) {
        id d = NUM(1);
        id x = NUM(0);
        if (isError(d) || isError(x))
          return [MXError error:@"#値"];
        return [NSString stringWithFormat:@"%.*f", [d intValue], [x doubleValue]];
      }
      return s;
    }
    if ([f isEqualToString:@"UPPER"]) return [s uppercaseString];
    if ([f isEqualToString:@"LOWER"]) return [s lowercaseString];
    if ([f isEqualToString:@"PROPER"]) return [s capitalizedString];
    if ([f isEqualToString:@"TRIM"]) return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([f isEqualToString:@"VALUE"]) return asNumber(s);
    return num([s length]);
  }
  if ([f isEqualToString:@"LEFT"] || [f isEqualToString:@"RIGHT"] || [f isEqualToString:@"MID"]) {
    if (argc < 2)
      return [MXError error:@"#引数"];
    NSString *s = asString(ARG(0));
    long a = [NUM(1) intValue], b = argc > 2 ? [NUM(2) intValue] : 0, len = [s length];
    if ([f isEqualToString:@"LEFT"]) return [s substringToIndex:MAX(0, MIN(a, len))];
    if ([f isEqualToString:@"RIGHT"]) return [s substringFromIndex:len - MAX(0, MIN(a, len))];
    a = MAX(0, MIN(a, len));   /* MID(s, start (0-based as Improv), count) */
    return [s substringWithRange:NSMakeRange(a, MAX(0, MIN(b, len - a)))];
  }
  if ([f isEqualToString:@"FIND"]) {
    if (argc < 2)
      return [MXError error:@"#引数"];
    NSRange r = [asString(ARG(1)) rangeOfString:asString(ARG(0))];
    return r.location == NSNotFound ? [MXError error:@"#ERR"] : num(r.location);
  }
  if ([f isEqualToString:@"REPEAT"]) {
    NSMutableString *s = [NSMutableString string];
    int k, c = argc > 1 ? [NUM(1) intValue] : 1;
    for (k = 0; k < c && k < 10000; k++)
      [s appendString:asString(ARG(0))];
    return s;
  }

  /* numbers */
  NSMutableArray *nv = [NSMutableArray array];
  for (id x in v) {
    id y = asNumber(x == [NSNull null] ? nil : x);
    if (isError(y))
      return y;
    [nv addObject:y];
  }
#define D(i) [[nv objectAtIndex:(i)] doubleValue]
  if (argc == 1) {
    double x = D(0);
    if ([f isEqualToString:@"ABS"]) return num(fabs(x));
    if ([f isEqualToString:@"INT"]) return num(trunc(x));
    if ([f isEqualToString:@"SQRT"]) return x < 0 ? [MXError error:@"#計算"] : num(sqrt(x));
    if ([f isEqualToString:@"EXP"]) return num(exp(x));
    if ([f isEqualToString:@"LN"]) return num(log(x));
    if ([f isEqualToString:@"LOG"]) return num(log10(x));
    if ([f isEqualToString:@"SIN"]) return num(sin(x));
    if ([f isEqualToString:@"COS"]) return num(cos(x));
    if ([f isEqualToString:@"TAN"]) return num(tan(x));
    if ([f isEqualToString:@"ASIN"]) return num(asin(x));
    if ([f isEqualToString:@"ACOS"]) return num(acos(x));
    if ([f isEqualToString:@"ATAN"]) return num(atan(x));
    if ([f isEqualToString:@"NOT"]) return num(x == 0 ? 1 : 0);
    if ([f isEqualToString:@"ROUND"]) return num(round(x));
  }
  if (argc == 2) {
    double x = D(0), y = D(1);
    if ([f isEqualToString:@"MOD"]) return y == 0 ? [MXError error:@"#0除算"] : num(fmod(x, y));
    if ([f isEqualToString:@"ROUND"]) return num(round(x * pow(10, y)) / pow(10, y));
    if ([f isEqualToString:@"ATAN2"]) return num(atan2(x, y));
  }
  if ([f isEqualToString:@"RAND"]) return num((double)random() / RAND_MAX);
  if ([f isEqualToString:@"CHOOSE"] && argc >= 2) {
    int k = (int)D(0);
    return (k >= 0 && k < (int)argc - 1) ? ARG(k + 1) : [MXError error:@"#範囲"];
  }
  /* finance: PMT(principal, rate, periods), PV(payment, rate, periods),
     FV(payment, rate, periods), TERM(payment, rate, fv), CTERM(rate, fv, pv) */
  if (argc == 3) {
    double a = D(0), r = D(1), t = D(2);
    if ([f isEqualToString:@"PMT"]) return r == 0 ? num(a / t) : num(a * r / (1 - pow(1 + r, -t)));
    if ([f isEqualToString:@"PV"]) return r == 0 ? num(a * t) : num(a * (1 - pow(1 + r, -t)) / r);
    if ([f isEqualToString:@"FV"]) return r == 0 ? num(a * t) : num(a * (pow(1 + r, t) - 1) / r);
    if ([f isEqualToString:@"TERM"]) return num(log(1 + t * r / a) / log(1 + r));
    if ([f isEqualToString:@"CTERM"]) return num(log(t / D(2)) / log(1 + a));
    if ([f isEqualToString:@"SLN"]) return num((a - r) / t);
    if ([f isEqualToString:@"RATE"]) return num(pow(a / r, 1.0 / t) - 1);
  }
  if ([f isEqualToString:@"NPV"] && argc >= 2) {
    double r = D(0), s = 0;
    NSUInteger k;
    for (k = 1; k < argc; k++)
      s += D(k) / pow(1 + r, k);
    return num(s);
  }
  return [MXError error:[NSString stringWithFormat:@"#関数 %@", f]];
#undef D
#undef ARG
#undef NUM
}

- (id) valueForCell: (MXCell *)cell
{
  [self parse];
  if (error)
    return [MXError error:@"#式"];
  return [self eval:rhs cell:cell];
}

/* ---------------------------------------------------------------- renames */

+ (NSString *) writtenName: (NSString *)n
{
  NSUInteger i;
  BOOL quote = [n length] == 0 || isDigit([n characterAtIndex:0]);
  for (i = 0; i < [n length] && !quote; i++)
    if (isOperatorChar(asciiOperator([n characterAtIndex:i])))
      quote = YES;
  NSString *u = [n uppercaseString];
  if ([u isEqualToString:@"SKIP"] || [u isEqualToString:@"IN"])
    quote = YES;
  if (!quote)
    return n;
  return [NSString stringWithFormat:@"'%@'", [n stringByReplacingOccurrencesOfString:@"'" withString:@"''"]];
}

- (NSString *) textReplacingName: (NSString *)oldName with: (NSString *)newName
{
  NSString *err = nil;
  NSArray *tokens = tokenize(text, &err);
  if (!tokens)
    return text;
  NSString *key = MXNameKey(oldName);
  NSMutableString *s = [text mutableCopy];
  for (MXToken *t in [tokens reverseObjectEnumerator]) {
    if (t->type != T_NAME || ![MXNameKey(t->text) isEqualToString:key])
      continue;
    /* a function's name stays */
    NSUInteger i = [tokens indexOfObjectIdenticalTo:t];
    MXToken *u = [tokens objectAtIndex:i + 1];
    if (!t->quoted && u->type == T_OP && [u->text isEqualToString:@"("])
      continue;
    [s replaceCharactersInRange:t->range withString:[MXFormula writtenName:newName]];
  }
  return s;
}
@end
