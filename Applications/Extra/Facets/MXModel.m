/*
  MXModel.m
*/

#import "MXModel.h"
#import "MXFormula.h"

NSString *MXNameKey(NSString *name)
{
  NSString *s = [[name precomposedStringWithCompatibilityMapping] lowercaseString];
  return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

@implementation MXError
+ (MXError *) error: (NSString *)m
{
  MXError *e = [[self alloc] init];
  e->message = [m copy];
  return e;
}
- (NSString *) message
{
  return message;
}
- (NSString *) description
{
  return message;
}
@end

/* ------------------------------------------------------------------ items */

@implementation MXItem

- (id) initWithName: (NSString *)n category: (MXCategory *)c group: (BOOL)group
{
  self = [super init];
  name = [n copy];
  category = c;
  if (group)
    children = [NSMutableArray array];
  uid = [[c worksheet] newUid];
  return self;
}

- (NSString *) name { return name; }
- (void) setName: (NSString *)n { name = [n copy]; }
- (MXCategory *) category { return category; }
- (MXItem *) parent { return parent; }
- (void) setParent: (MXItem *)p { parent = p; }
- (NSArray *) children { return children; }
- (NSMutableArray *) mutableChildren { return children; }
- (BOOL) isGroup { return children != nil; }
- (NSUInteger) uid { return uid; }
- (BOOL) isSummary { return summary; }
- (void) setSummary: (BOOL)flag { summary = flag; }
- (MXItem *) summaryItem
{
  for (MXItem *i in children)
    if ([i isSummary])
      return i;
  return nil;
}
- (void) setUid: (NSUInteger)u { uid = u; }

- (void) addLeavesTo: (NSMutableArray *)a
{
  if (children == nil)
    [a addObject:self];
  else
    for (MXItem *c in children)
      [c addLeavesTo:a];
}

- (NSArray *) leaves
{
  NSMutableArray *a = [NSMutableArray array];
  [self addLeavesTo:a];
  return a;
}

- (NSUInteger) depth
{
  NSUInteger d = 0;
  MXItem *p = parent;
  while (p && [p parent]) {
    d++;
    p = [p parent];
  }
  return d;
}

- (NSString *) description
{
  return name;
}
@end

/* ------------------------------------------------------------- categories */

@implementation MXCategory

- (id) initWithName: (NSString *)n sheet: (MXWorksheet *)s
{
  self = [super init];
  name = [n copy];
  sheet = s;
  root = [[MXItem alloc] initWithName:@"" category:self group:YES];
  return self;
}

- (NSString *) name { return name; }
- (void) setName: (NSString *)n { name = [n copy]; }
- (MXItem *) root { return root; }
- (MXWorksheet *) worksheet { return sheet; }
- (NSArray *) items { return [root leaves]; }

static MXItem *findNamed(MXItem *g, NSString *key)
{
  for (MXItem *c in [g children]) {
    if ([MXNameKey([c name]) isEqualToString:key])
      return c;
    if ([c isGroup]) {
      MXItem *f = findNamed(c, key);
      if (f)
        return f;
    }
  }
  return nil;
}

- (MXItem *) itemNamed: (NSString *)n
{
  return findNamed(root, MXNameKey(n));
}

- (MXItem *) addItemNamed: (NSString *)n parent: (MXItem *)p index: (NSUInteger)i
{
  MXItem *item = [[MXItem alloc] initWithName:n category:self group:NO];
  [item setParent:p];
  [[p mutableChildren] insertObject:item atIndex:MIN(i, [[p children] count])];
  [sheet invalidate];
  return item;
}

- (MXItem *) addItemNamed: (NSString *)n after: (MXItem *)item
{
  if (item == nil)
    return [self addItemNamed:n parent:root index:[[root children] count]];
  MXItem *p = [item parent];
  return [self addItemNamed:n parent:p index:[[p children] indexOfObjectIdenticalTo:item] + 1];
}

- (MXItem *) addItemNamed: (NSString *)n before: (MXItem *)item
{
  if (item == nil)
    return [self addItemNamed:n parent:root index:0];
  MXItem *p = [item parent];
  return [self addItemNamed:n parent:p index:[[p children] indexOfObjectIdenticalTo:item]];
}

- (void) removeItem: (MXItem *)item
{
  if ([[self items] count] <= [[item leaves] count])
    return;   /* a category keeps one item at least */
  [[[item parent] mutableChildren] removeObjectIdenticalTo:item];
  [sheet invalidate];
}

- (MXItem *) groupItems: (NSArray *)items named: (NSString *)n
{
  MXItem *p = [(MXItem *)[items objectAtIndex:0] parent];
  NSUInteger first = NSNotFound;
  for (MXItem *i in items) {
    if ([i parent] != p)
      return nil;
    first = MIN(first, [[p children] indexOfObjectIdenticalTo:i]);
  }
  MXItem *g = [[MXItem alloc] initWithName:n category:self group:YES];
  [g setParent:p];
  /* in their order */
  NSMutableArray *sorted = [NSMutableArray array];
  for (MXItem *c in [p children])
    if ([items indexOfObjectIdenticalTo:c] != NSNotFound)
      [sorted addObject:c];
  for (MXItem *c in sorted) {
    [[p mutableChildren] removeObjectIdenticalTo:c];
    [[g mutableChildren] addObject:c];
    [c setParent:g];
  }
  [[p mutableChildren] insertObject:g atIndex:first];
  [sheet invalidate];
  return g;
}

- (void) ungroup: (MXItem *)group
{
  MXItem *p = [group parent];
  NSUInteger i = [[p children] indexOfObjectIdenticalTo:group];
  [[p mutableChildren] removeObjectAtIndex:i];
  for (MXItem *c in [[group children] reverseObjectEnumerator]) {
    [c setParent:p];
    [c setSummary:NO];   /* a summary belongs to its group */
    [[p mutableChildren] insertObject:c atIndex:i];
  }
  [sheet invalidate];
}

- (void) moveItem: (MXItem *)item toParent: (MXItem *)p index: (NSUInteger)index
{
  MXItem *old = [item parent];
  NSUInteger oi = [[old children] indexOfObjectIdenticalTo:item];
  [[old mutableChildren] removeObjectAtIndex:oi];
  if (old == p && oi < index)
    index--;
  [item setParent:p];
  [[p mutableChildren] insertObject:item atIndex:MIN(index, [[p children] count])];
  [sheet invalidate];
}
@end

/* ------------------------------------------------------------- worksheet */

@implementation MXWorksheet

- (id) init
{
  self = [super init];
  name = @"Worksheet";
  categories = [NSMutableArray array];
  data = [NSMutableDictionary dictionary];
  formulas = [NSMutableArray array];
  cache = [NSMutableDictionary dictionary];
  computing = [NSMutableSet set];
  nextUid = 1;
  return self;
}

- (NSUInteger) newUid { return nextUid++; }
- (NSString *) name { return name; }
- (void) setName: (NSString *)n { name = [n copy]; }
- (NSArray *) categories { return categories; }

- (MXCategory *) categoryNamed: (NSString *)n
{
  NSString *k = MXNameKey(n);
  for (MXCategory *c in categories)
    if ([MXNameKey([c name]) isEqualToString:k])
      return c;
  return nil;
}

/* the keys of the data change with the categories: by item uids */
- (NSString *) keyOfCell: (MXCell *)cell
{
  NSMutableString *k = [NSMutableString string];
  for (MXItem *i in cell) {
    if ([k length])
      [k appendString:@","];
    [k appendFormat:@"%lu", (unsigned long)[i uid]];
  }
  return k;
}

- (MXCategory *) addCategoryNamed: (NSString *)n itemName: (NSString *)itemName
{
  MXCategory *c = [[MXCategory alloc] initWithName:n sheet:self];
  MXItem *item = [c addItemNamed:itemName after:nil];
  [categories addObject:c];
  /* the data so far: on the new category's item */
  NSMutableDictionary *nd = [NSMutableDictionary dictionary];
  for (NSString *k in data)
    [nd setObject:[data objectForKey:k]
           forKey:[NSString stringWithFormat:@"%@%@%lu", k, [k length] ? @"," : @"", (unsigned long)[item uid]]];
  data = nd;
  [self invalidate];
  return c;
}

- (void) removeCategory: (MXCategory *)c keepItem: (MXItem *)keep
{
  NSUInteger ci = [categories indexOfObjectIdenticalTo:c];
  if (ci == NSNotFound || [categories count] <= 2)
    return;
  NSMutableDictionary *nd = [NSMutableDictionary dictionary];
  NSString *ks = [NSString stringWithFormat:@"%lu", (unsigned long)[keep uid]];
  for (NSString *k in data) {
    NSMutableArray *parts = [[k componentsSeparatedByString:@","] mutableCopy];
    if (ci < [parts count] && [[parts objectAtIndex:ci] isEqualToString:ks]) {
      [parts removeObjectAtIndex:ci];
      [nd setObject:[data objectForKey:k] forKey:[parts componentsJoinedByString:@","]];
    }
  }
  data = nd;
  [categories removeObjectAtIndex:ci];
  [self invalidate];
}

- (id) dataOfCell: (MXCell *)cell
{
  return [data objectForKey:[self keyOfCell:cell]];
}

- (void) setData: (id)value ofCell: (MXCell *)cell
{
  if (value)
    [data setObject:value forKey:[self keyOfCell:cell]];
  else
    [data removeObjectForKey:[self keyOfCell:cell]];
  [cache removeAllObjects];
}

- (NSArray *) formulas { return formulas; }

- (MXFormula *) insertFormula: (NSString *)text atIndex: (NSUInteger)i
{
  MXFormula *f = [[MXFormula alloc] initWithText:text sheet:self];
  [formulas insertObject:f atIndex:MIN(i, [formulas count])];
  [cache removeAllObjects];
  return f;
}

- (MXFormula *) addFormula: (NSString *)text
{
  return [self insertFormula:text atIndex:[formulas count]];
}

- (void) removeFormula: (MXFormula *)f
{
  [formulas removeObjectIdenticalTo:f];
  [cache removeAllObjects];
}

- (void) setText: (NSString *)text ofFormula: (MXFormula *)f
{
  [f setText:text];
  [cache removeAllObjects];
}

- (MXFormula *) formulaOfCell: (MXCell *)cell
{
  for (MXFormula *f in [formulas reverseObjectEnumerator])
    if ([f error] == nil && [f targetsCell:cell])
      return f;
  return nil;
}

- (NSArray *) formulasOfCell: (MXCell *)cell
{
  NSMutableArray *a = [NSMutableArray array];
  for (MXFormula *f in formulas)
    if ([f error] == nil && [f targetsCell:cell])
      [a addObject:f];
  return a;
}

- (NSArray *) formulasOverlapping: (MXFormula *)f
{
  NSMutableArray *a = [NSMutableArray array];
  if ([f error])
    return a;
  NSArray *cells = [f targetCells];
  for (MXFormula *g in formulas) {
    if (g == f || [g error])
      continue;
    for (MXCell *c in cells)
      if ([g targetsCell:c]) {
        [a addObject:g];
        break;
      }
  }
  return a;
}

- (id) valueOfCell: (MXCell *)cell
{
  NSString *k = [self keyOfCell:cell];
  id v = [cache objectForKey:k];
  if (v)
    return v == [NSNull null] ? nil : v;
  MXFormula *f = [self formulaOfCell:cell];
  if (f == nil) {
    v = [data objectForKey:k];
  } else {
    if ([computing containsObject:k])
      return [MXError error:@"#循環"];
    [computing addObject:k];
    v = [f valueForCell:cell];
    [computing removeObject:k];
  }
  [cache setObject:v ? v : [NSNull null] forKey:k];
  return v;
}

- (void) invalidate
{
  [cache removeAllObjects];
  for (MXFormula *f in formulas)
    [f invalidate];
}

- (NSArray *) itemsNamed: (NSString *)n
{
  NSMutableArray *a = [NSMutableArray array];
  for (MXCategory *c in categories) {
    MXItem *i = [c itemNamed:n];
    if (i)
      [a addObject:i];
  }
  return a;
}

- (void) renameNamed: (NSString *)old to: (NSString *)n
{
  for (MXFormula *f in formulas)
    [f setText:[f textReplacingName:old with:n]];
}

- (void) renameItem: (MXItem *)item to: (NSString *)n
{
  NSString *old = [item name];
  [item setName:n];
  [self renameNamed:old to:n];
  [self invalidate];
}

- (void) renameCategory: (MXCategory *)c to: (NSString *)n
{
  NSString *old = [c name];
  [c setName:n];
  [self renameNamed:old to:n];
  [self invalidate];
}

/* ---------------------------------------------------------------- saving */

static id itemPlist(MXItem *i)
{
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  [d setObject:[i name] forKey:@"name"];
  [d setObject:[NSNumber numberWithUnsignedInteger:[i uid]] forKey:@"id"];
  if ([i isSummary])
    [d setObject:@YES forKey:@"summary"];
  if ([i isGroup]) {
    NSMutableArray *c = [NSMutableArray array];
    for (MXItem *k in [i children])
      [c addObject:itemPlist(k)];
    [d setObject:c forKey:@"items"];
  }
  return d;
}

- (NSDictionary *) propertyList
{
  NSMutableArray *cats = [NSMutableArray array];
  for (MXCategory *c in categories) {
    NSMutableArray *items = [NSMutableArray array];
    for (MXItem *i in [[c root] children])
      [items addObject:itemPlist(i)];
    [cats addObject:[NSDictionary dictionaryWithObjectsAndKeys:[c name], @"name", items, @"items", nil]];
  }
  NSMutableArray *fs = [NSMutableArray array];
  for (MXFormula *f in formulas)
    [fs addObject:[f text]];
  return [NSDictionary dictionaryWithObjectsAndKeys:
                         name, @"name", cats, @"categories", fs, @"formulas", data, @"data",
                       [NSNumber numberWithUnsignedInteger:nextUid], @"nextId", nil];
}

static void readItems(MXCategory *c, MXItem *parent, NSArray *plist, MXWorksheet *s)
{
  for (NSDictionary *d in plist) {
    BOOL group = [d objectForKey:@"items"] != nil;
    MXItem *i = [[MXItem alloc] initWithName:[d objectForKey:@"name"] category:c group:group];
    [i setUid:[[d objectForKey:@"id"] unsignedIntegerValue]];
    [i setSummary:[[d objectForKey:@"summary"] boolValue]];
    [i setParent:parent];
    [[parent mutableChildren] addObject:i];
    if (group)
      readItems(c, i, [d objectForKey:@"items"], s);
  }
}

+ (MXWorksheet *) worksheetWithPropertyList: (NSDictionary *)plist
{
  MXWorksheet *s = [[MXWorksheet alloc] init];
  [s setName:[plist objectForKey:@"name"]];
  for (NSDictionary *cd in [plist objectForKey:@"categories"]) {
    MXCategory *c = [[MXCategory alloc] initWithName:[cd objectForKey:@"name"] sheet:s];
    readItems(c, [c root], [cd objectForKey:@"items"], s);
    [s->categories addObject:c];
  }
  s->nextUid = MAX(s->nextUid, [[plist objectForKey:@"nextId"] unsignedIntegerValue]);
  [s->data addEntriesFromDictionary:[plist objectForKey:@"data"]];
  for (NSString *t in [plist objectForKey:@"formulas"])
    [s addFormula:t];
  return s;
}
@end
