/*
  WDBlocks.m
  WriteMDOL: a text as blocks.  See WDBlocks.h.
*/

#import "WDBlocks.h"

static int widthOf(NSString *s)
{
  int w = 0;
  for (NSUInteger i = 0; i < [s length]; i++) w += [s characterAtIndex:i] == '\t' ? 4 - w % 4 : 1;
  return w;
}

@implementation WDBlock
- (int) width { return widthOf(_indent); }
@end

@implementation WDBlocks
{
  NSString *lead;          /* empty lines before the first */
  BOOL newline;            /* the text ends with one */
}

- (id) initWithText: (NSString *)s
{
  if ((self = [super init])) [self read:s];
  return self;
}

- (void) read: (NSString *)s
{
  NSUInteger n = [s length], x = 0;
  NSMutableString *space = [NSMutableString string];
  WDBlock *last = nil;
  _all = [NSMutableArray array];
  newline = [s hasSuffix:@"\n"];
  lead = @"";
  while (x < n) {
    NSRange r = [s rangeOfString:@"\n" options:NSLiteralSearch range:NSMakeRange(x, n - x)];
    NSUInteger e = r.length ? r.location : n, i = x, next = r.length ? e + 1 : n;
    while (i < e && ([s characterAtIndex:i] == ' ' || [s characterAtIndex:i] == '\t')) i++;
    if (i == e) [space appendString:[s substringWithRange:NSMakeRange(x, next - x)]];
    else {
      if (last) last.space = space; else lead = [space copy];
      [space setString:@""];
      last = [WDBlock new];
      last.indent = [s substringWithRange:NSMakeRange(x, i - x)];
      last.title = [s substringWithRange:NSMakeRange(i, e - i)];
      last.start = x;
      [_all addObject:last];
    }
    x = next;
  }
  if (last) last.space = space; else lead = [space copy];
  [self tree];
}

- (void) tree
{
  NSMutableArray *stack = [NSMutableArray array];
  NSUInteger i = 0;
  _roots = [NSMutableArray array];
  for (WDBlock *b in _all) {
    b.index = i++;
    b.children = [NSMutableArray array];
    while ([stack count] && ((WDBlock *)[stack lastObject]).width >= b.width) [stack removeLastObject];
    b.parent = [stack lastObject];
    [b.parent ? b.parent.children : _roots addObject:b];
    [stack addObject:b];
  }
}

- (NSString *) text
{
  NSMutableString *s = [NSMutableString stringWithString:lead];
  for (WDBlock *b in _all) {
    [s appendString:b.indent];
    [s appendString:b.title];
    if (b != [_all lastObject] || newline || [b.space length]) [s appendString:@"\n"];
    [s appendString:b.space];
  }
  return s;
}
- (void) again { [self read:[self text]]; }

- (NSUInteger) end: (NSUInteger)i
{
  int w = ((WDBlock *)_all[i]).width;
  for (i++; i < [_all count] && ((WDBlock *)_all[i]).width > w; i++) ;
  return i;
}
- (NSUInteger) indexAt: (NSUInteger)c
{
  NSUInteger a = 0, b = [_all count];
  while (b - a > 1) {
    NSUInteger m = (a + b) / 2;
    if (((WDBlock *)_all[m]).start <= c) a = m; else b = m;
  }
  return b ? a : NSNotFound;
}

/* another indent for r: its first block's becomes to, the others follow */
- (void) indent: (NSRange)r to: (NSString *)to
{
  NSString *from = [((WDBlock *)_all[r.location]).indent copy];
  int d = widthOf(to) - widthOf(from);
  if ([from isEqualToString:to]) return;
  for (NSUInteger i = r.location; i < NSMaxRange(r); i++) {
    WDBlock *b = _all[i];
    if (![from length] || [b.indent hasPrefix:from]) b.indent = [to stringByAppendingString:[b.indent substringFromIndex:[from length]]];
    else {
      int w = MAX(0, b.width + d);
      b.indent = [@"" stringByPaddingToLength:w withString:@" " startingAtIndex:0];
    }
  }
}
/* the indent of what is under b (nil: of the outermost): as it is there
   already, but not in r, else a step more */
- (NSString *) under: (WDBlock *)b except: (NSRange)r
{
  for (WDBlock *c in b ? b.children : _roots) if (!NSLocationInRange(c.index, r)) return c.indent;
  return b ? [b.indent stringByAppendingString:[self step]] : @"";
}
- (NSString *) under: (WDBlock *)b { return [self under:b except:NSMakeRange(0, 0)]; }
- (int) indentUnder: (WDBlock *)b except: (NSRange)r { return widthOf([self under:b except:r]); }
/* in the way of the text: spaces if it has them and no tabs */
- (NSString *) step
{
  NSString *step = @"\t";
  for (WDBlock *o in _all) {
    if (![o.indent length]) continue;
    if ([o.indent rangeOfString:@"\t"].length) break;
    step = [@"" stringByPaddingToLength:MAX(2, o.parent ? o.width - o.parent.width : o.width) withString:@" " startingAtIndex:0];
    break;
  }
  return step;
}

- (BOOL) move: (NSRange)r before: (NSUInteger)k under: (WDBlock *)parent at: (NSUInteger *)at
{
  NSUInteger n = [_all count], i = r.location, j = NSMaxRange(r);
  if (!r.length || j > n || k > n || (k > i && k < j)) return NO;
  NSString *to = nil;
  if (parent && parent.index >= i && parent.index < j) return NO;
  to = [self under:parent except:r];
  BOOL stays = k == i || k == j;
  if (stays && [((WDBlock *)_all[i]).indent isEqualToString:to]) return NO;
  [self indent:r to:to];
  if (stays) {
    [self again];
    if (at) *at = i;
    return YES;
  }

  /* The empty lines.  Those at the end of the text stay there.  A block
     that stood apart does so in its new place, too; one between two others
     that stood apart does as well */
  WDBlock *end = [_all lastObject];
  NSString *tail = end.space;
  end.space = @"";
  NSArray *moved = [_all subarrayWithRange:r];
  WDBlock *first = moved[0], *final = [moved lastObject];
  NSString *before = i ? ((WDBlock *)_all[i - 1]).space : nil, *after = j < n ? final.space : nil;
  BOOL apart = ([before length] || [after length]) && (!before || [before length]) && (!after || [after length]);
  if (i) ((WDBlock *)_all[i - 1]).space = j < n ? ([before length] >= [after length] ? before : after) : @"";
  final.space = @"";
  [_all removeObjectsInRange:r];
  if (k >= j) k -= r.length;
  n = [_all count];
  WDBlock *p = k ? _all[k - 1] : nil, *q = k < n ? _all[k] : nil;
  NSString *s = p && q ? p.space : p && k > 1 ? ((WDBlock *)_all[k - 2]).space : q && n > 1 ? q.space : @"";
  if (apart && ![s length]) s = @"\n";
  if (p) p.space = s;
  if (q) final.space = s;
  [_all insertObjects:moved atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(k, r.length)]];
  ((WDBlock *)[_all lastObject]).space = tail;
  (void)first;
  [self again];
  if (at) *at = k;
  return YES;
}

- (BOOL) move: (NSRange)r by: (int)d at: (NSUInteger *)at
{
  if (!r.length || NSMaxRange(r) > [_all count]) return NO;
  WDBlock *b = _all[r.location], *up = b.parent;
  NSArray *c = up ? up.children : _roots;
  if (d < 0) {
    NSUInteger x = [c indexOfObjectIdenticalTo:b];
    if (x > 0) return [self move:r before:((WDBlock *)c[x - 1]).index under:up at:at];
    /* the first under its parent: before the parent, beside it */
    return up ? [self move:r before:up.index under:up.parent at:at] : NO;
  }
  NSUInteger j = NSMaxRange(r);
  if (j < [_all count] && ((WDBlock *)_all[j]).parent == up) return [self move:r before:[self end:j] under:up at:at];
  return up ? [self move:r before:[self end:up.index] under:up.parent at:at] : NO;
}

- (BOOL) shift: (NSRange)r by: (int)d
{
  if (!r.length || NSMaxRange(r) > [_all count]) return NO;
  WDBlock *b = _all[r.location];
  NSString *to;
  if (d > 0) {
    /* under the one before it */
    NSArray *c = b.parent ? b.parent.children : _roots;
    NSUInteger x = [c indexOfObjectIdenticalTo:b];
    if (x == 0) return NO;
    to = [self under:c[x - 1]];
  } else {
    if (!b.parent) return NO;
    to = b.parent.indent;
  }
  /* several beside each other: each of them */
  for (NSUInteger i = r.location; i < NSMaxRange(r); ) {
    NSUInteger e = MIN([self end:i], NSMaxRange(r));
    [self indent:NSMakeRange(i, e - i) to:to];
    i = e;
  }
  [self again];
  return YES;
}

@end
