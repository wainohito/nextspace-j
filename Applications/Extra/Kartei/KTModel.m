/*
  KTModel.m
*/

#import "KTModel.h"

static NSString *norm(NSString *s)
{
  return [[[s ? s : @"" precomposedStringWithCompatibilityMapping] lowercaseString]
           stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

/* ------------------------------------------------------------------ field */

@implementation KTField

+ (NSArray *) types
{
  return @[KTText, KTMultiline, KTNumber, KTDate, KTCheck, KTChoice];
}

+ (NSString *) typeTitle: (NSString *)type
{
  NSDictionary *t = @{KTText: @"テキスト", KTMultiline: @"複数行テキスト", KTNumber: @"数値",
                      KTDate: @"日付", KTCheck: @"チェック", KTChoice: @"選択肢"};
  return [t objectForKey:type] ? [t objectForKey:type] : type;
}

- (id) propertyList
{
  NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObjectsAndKeys:
                                                  _uid, @"id", _name, @"name", _type, @"type", nil];
  if ([_choices count])
    [d setObject:_choices forKey:@"choices"];
  return d;
}

+ (KTField *) fieldWithPropertyList: (NSDictionary *)pl
{
  KTField *f = [[KTField alloc] init];
  f.uid = [pl objectForKey:@"id"];
  f.name = [pl objectForKey:@"name"];
  f.type = [pl objectForKey:@"type"] ? [pl objectForKey:@"type"] : KTText;
  f.choices = [pl objectForKey:@"choices"];
  return f;
}
@end

/* ------------------------------------------------------------------- item */

@implementation KTItem

- (id) init
{
  self = [super init];
  _kind = KTItemLabel;
  _fontSize = 12;
  _text = @"";
  return self;
}

- (id) copyWithZone: (NSZone *)z
{
  return [KTItem itemWithPropertyList:[self propertyList]];
}

- (id) propertyList
{
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  [d setObject:_kind forKey:@"kind"];
  [d setObject:NSStringFromRect(_frame) forKey:@"frame"];
  if (_fieldId) [d setObject:_fieldId forKey:@"field"];
  if ([_text length]) [d setObject:_text forKey:@"text"];
  [d setObject:[NSNumber numberWithDouble:_fontSize] forKey:@"fontSize"];
  if (_bold) [d setObject:@YES forKey:@"bold"];
  if (_align) [d setObject:[NSNumber numberWithInt:_align] forKey:@"align"];
  if (_border) [d setObject:@YES forKey:@"border"];
  return d;
}

+ (KTItem *) itemWithPropertyList: (NSDictionary *)pl
{
  KTItem *i = [[KTItem alloc] init];
  i.kind = [pl objectForKey:@"kind"];
  i.frame = NSRectFromString([pl objectForKey:@"frame"]);
  i.fieldId = [pl objectForKey:@"field"];
  i.text = [pl objectForKey:@"text"] ? [pl objectForKey:@"text"] : @"";
  i.fontSize = [pl objectForKey:@"fontSize"] ? [[pl objectForKey:@"fontSize"] doubleValue] : 12;
  i.bold = [[pl objectForKey:@"bold"] boolValue];
  i.align = [[pl objectForKey:@"align"] intValue];
  i.border = [[pl objectForKey:@"border"] boolValue];
  return i;
}
@end

/* ----------------------------------------------------------------- layout */

@implementation KTLayout

- (id) init
{
  self = [super init];
  _kind = KTLayoutCard;
  _size = NSMakeSize(480, 300);
  _items = [NSMutableArray array];
  _columns = 2, _rows = 5;
  _top = 42, _left = 32, _gapX = 0, _gapY = 0;
  return self;
}

- (id) propertyList
{
  NSMutableArray *items = [NSMutableArray array];
  for (KTItem *i in _items)
    [items addObject:[i propertyList]];
  return @{@"name": _name, @"kind": _kind, @"size": NSStringFromSize(_size), @"items": items,
           @"columns": @(_columns), @"rows": @(_rows), @"top": @(_top), @"left": @(_left),
           @"gapX": @(_gapX), @"gapY": @(_gapY)};
}

+ (KTLayout *) layoutWithPropertyList: (NSDictionary *)pl
{
  KTLayout *l = [[KTLayout alloc] init];
  l.name = [pl objectForKey:@"name"];
  l.kind = [pl objectForKey:@"kind"] ? [pl objectForKey:@"kind"] : KTLayoutCard;
  l.size = NSSizeFromString([pl objectForKey:@"size"]);
  for (NSDictionary *d in [pl objectForKey:@"items"])
    [l.items addObject:[KTItem itemWithPropertyList:d]];
  if ([pl objectForKey:@"columns"]) l.columns = [[pl objectForKey:@"columns"] intValue];
  if ([pl objectForKey:@"rows"]) l.rows = [[pl objectForKey:@"rows"] intValue];
  if ([pl objectForKey:@"top"]) l.top = [[pl objectForKey:@"top"] doubleValue];
  if ([pl objectForKey:@"left"]) l.left = [[pl objectForKey:@"left"] doubleValue];
  if ([pl objectForKey:@"gapX"]) l.gapX = [[pl objectForKey:@"gapX"] doubleValue];
  if ([pl objectForKey:@"gapY"]) l.gapY = [[pl objectForKey:@"gapY"] doubleValue];
  return l;
}
@end

/* --------------------------------------------------------------- values */

NSNumber *KTNumberOf(NSString *value)
{
  NSString *t = norm(value);
  t = [t stringByReplacingOccurrencesOfString:@"," withString:@""];
  t = [t stringByReplacingOccurrencesOfString:@"¥" withString:@""];
  t = [t stringByReplacingOccurrencesOfString:@"$" withString:@""];
  t = [t stringByReplacingOccurrencesOfString:@"円" withString:@""];
  BOOL percent = [t hasSuffix:@"%"];
  if (percent)
    t = [t substringToIndex:[t length] - 1];
  if ([t length] == 0)
    return nil;
  NSScanner *sc = [NSScanner scannerWithString:t];
  double d;
  if ([sc scanDouble:&d] && [sc isAtEnd])
    return [NSNumber numberWithDouble:percent ? d / 100 : d];
  return nil;
}

NSString *KTDateKey(NSString *value)
{
  NSString *t = norm(value);
  if ([t length] == 0)
    return nil;
  int base = 0;
  struct { NSString *p; int y; } eras[] = {
    {@"令和", 2018}, {@"平成", 1988}, {@"昭和", 1925}, {@"r", 2018}, {@"h", 1988}, {@"s", 1925}};
  int k;
  for (k = 0; k < 6; k++)
    if ([t hasPrefix:eras[k].p]) {
      base = eras[k].y;
      t = [t substringFromIndex:[eras[k].p length]];
      break;
    }
  t = [t stringByReplacingOccurrencesOfString:@"元" withString:@"1"];
  NSMutableArray *parts = [NSMutableArray array];
  NSScanner *sc = [NSScanner scannerWithString:t];
  NSCharacterSet *digits = [NSCharacterSet decimalDigitCharacterSet];
  while (![sc isAtEnd]) {
    NSString *n = nil;
    if ([sc scanCharactersFromSet:digits intoString:&n])
      [parts addObject:n];
    else
      [sc setScanLocation:[sc scanLocation] + 1];
  }
  if ([parts count] == 0)
    return nil;
  if ([parts count] == 1 && [[parts objectAtIndex:0] length] == 8 && base == 0)
    return [parts objectAtIndex:0];
  int y = [[parts objectAtIndex:0] intValue] + base;
  if (base == 0 && y < 100)
    y += 2000;
  NSMutableString *key = [NSMutableString stringWithFormat:@"%04d", y];
  if ([parts count] > 1)
    [key appendFormat:@"%02d", [[parts objectAtIndex:1] intValue]];
  if ([parts count] > 2)
    [key appendFormat:@"%02d", [[parts objectAtIndex:2] intValue]];
  return key;
}

static BOOL checked(NSString *v)
{
  NSString *t = norm(v);
  return [t length] && ![t isEqualToString:@"0"] && ![t isEqualToString:@"いいえ"]
    && ![t isEqualToString:@"×"] && ![t isEqualToString:@"no"] && ![t isEqualToString:@"false"];
}

NSString *KTDisplay(KTField *f, NSString *value)
{
  if ([f.type isEqualToString:KTCheck])
    return checked(value) ? @"✓" : @"";
  return value ? value : @"";
}

/* ---------------------------------------------------------------- database */

@implementation KTDatabase
{
  NSUInteger nextId;
}

- (id) init
{
  self = [super init];
  _fields = [NSMutableArray array];
  _records = [NSMutableArray array];
  _layouts = [NSMutableArray array];
  nextId = 1;
  return self;
}

- (NSString *) newId: (NSString *)prefix
{
  return [NSString stringWithFormat:@"%@%lu", prefix, (unsigned long)nextId++];
}

- (KTField *) fieldWithId: (NSString *)uid
{
  for (KTField *f in _fields)
    if ([f.uid isEqualToString:uid])
      return f;
  return nil;
}

- (KTField *) fieldNamed: (NSString *)name
{
  NSString *k = norm(name);
  for (KTField *f in _fields)
    if ([norm(f.name) isEqualToString:k])
      return f;
  return nil;
}

- (KTField *) addFieldNamed: (NSString *)name type: (NSString *)type
{
  KTField *f = [[KTField alloc] init];
  f.uid = [self newId:@"f"];
  f.name = name;
  f.type = type;
  [_fields addObject:f];
  return f;
}

- (void) removeField: (KTField *)f
{
  for (NSMutableDictionary *r in _records)
    [r removeObjectForKey:f.uid];
  for (KTLayout *l in _layouts) {
    NSMutableArray *gone = [NSMutableArray array];
    for (KTItem *i in l.items)
      if ([i.kind isEqualToString:KTItemField] && [i.fieldId isEqualToString:f.uid])
        [gone addObject:i];
    [l.items removeObjectsInArray:gone];
  }
  [_fields removeObject:f];
}

- (NSMutableDictionary *) newRecord
{
  NSMutableDictionary *r = [NSMutableDictionary dictionaryWithObject:[self newId:@"r"] forKey:@"_id"];
  [_records addObject:r];
  return r;
}

static KTItem *item(NSString *kind, NSRect r, NSString *field, NSString *text, CGFloat size, BOOL bold)
{
  KTItem *i = [[KTItem alloc] init];
  i.kind = kind;
  i.frame = r;
  i.fieldId = field;
  i.text = text ? text : @"";
  i.fontSize = size;
  i.bold = bold;
  return i;
}

+ (KTDatabase *) addressBook
{
  KTDatabase *db = [[KTDatabase alloc] init];
  KTField *name = [db addFieldNamed:@"氏名" type:KTText];
  KTField *kana = [db addFieldNamed:@"ふりがな" type:KTText];
  KTField *zip = [db addFieldNamed:@"郵便番号" type:KTText];
  KTField *addr = [db addFieldNamed:@"住所" type:KTText];
  KTField *addr2 = [db addFieldNamed:@"建物名" type:KTText];
  KTField *tel = [db addFieldNamed:@"電話" type:KTText];
  KTField *mail = [db addFieldNamed:@"メール" type:KTText];
  KTField *group = [db addFieldNamed:@"分類" type:KTChoice];
  group.choices = @[@"家族", @"友人", @"仕事", @"その他"];
  KTField *card = [db addFieldNamed:@"年賀状" type:KTCheck];
  KTField *memo = [db addFieldNamed:@"メモ" type:KTMultiline];

  KTLayout *c = [[KTLayout alloc] init];
  c.name = @"カード";
  c.size = NSMakeSize(480, 330);
  CGFloat y = 16;
  [c.items addObject:item(KTItemLabel, NSMakeRect(16, y, 448, 22), nil, @"住所録", 16, YES)];
  y += 32;
  [c.items addObject:item(KTItemLine, NSMakeRect(16, y, 448, 1), nil, nil, 12, NO)];
  y += 10;
  for (KTField *f in @[kana, name, zip, addr, addr2, tel, mail, group, card]) {
    [c.items addObject:item(KTItemLabel, NSMakeRect(16, y + 2, 80, 20), nil, f.name, 11, NO)];
    CGFloat w = (f == zip || f == group) ? 120 : f == card ? 22 : 360;
    KTItem *fi = item(KTItemField, NSMakeRect(100, y, w, 22), f.uid, nil, f == name ? 14 : 12, f == name);
    [c.items addObject:fi];
    y += 26;
  }
  [c.items addObject:item(KTItemLabel, NSMakeRect(16, y + 2, 80, 20), nil, memo.name, 11, NO)];
  [c.items addObject:item(KTItemField, NSMakeRect(100, y, 360, 30), memo.uid, nil, 12, NO)];
  [db.layouts addObject:c];

  /* labels: A4, 2 x 6, 86.4 x 42.3 mm (a common sheet) */
  KTLayout *l = [[KTLayout alloc] init];
  l.name = @"宛名ラベル (A4 12 面)";
  l.kind = KTLayoutLabels;
  l.size = NSMakeSize(245, 120);
  l.columns = 2, l.rows = 6;
  l.left = 52, l.top = 61, l.gapX = 0, l.gapY = 0;
  [l.items addObject:item(KTItemField, NSMakeRect(14, 10, 120, 16), zip.uid, nil, 10, NO)];
  [l.items addObject:item(KTItemField, NSMakeRect(14, 30, 220, 18), addr.uid, nil, 11, NO)];
  [l.items addObject:item(KTItemField, NSMakeRect(14, 48, 220, 18), addr2.uid, nil, 11, NO)];
  [l.items addObject:item(KTItemField, NSMakeRect(24, 76, 170, 24), name.uid, nil, 15, NO)];
  [l.items addObject:item(KTItemLabel, NSMakeRect(196, 78, 36, 22), nil, @"様", 14, NO)];
  [db.layouts addObject:l];
  return db;
}

- (id) propertyList
{
  NSMutableArray *f = [NSMutableArray array], *l = [NSMutableArray array];
  for (KTField *x in _fields) [f addObject:[x propertyList]];
  for (KTLayout *x in _layouts) [l addObject:[x propertyList]];
  return @{@"application": @"Kartei", @"version": @1, @"nextId": @(nextId),
           @"fields": f, @"records": _records, @"layouts": l};
}

+ (KTDatabase *) databaseWithPropertyList: (NSDictionary *)pl
{
  if (![pl isKindOfClass:[NSDictionary class]] || ![pl objectForKey:@"fields"])
    return nil;
  KTDatabase *db = [[KTDatabase alloc] init];
  for (NSDictionary *d in [pl objectForKey:@"fields"])
    [db.fields addObject:[KTField fieldWithPropertyList:d]];
  for (NSDictionary *d in [pl objectForKey:@"records"])
    [db.records addObject:[NSMutableDictionary dictionaryWithDictionary:d]];
  for (NSDictionary *d in [pl objectForKey:@"layouts"])
    [db.layouts addObject:[KTLayout layoutWithPropertyList:d]];
  db->nextId = MAX(1, [[pl objectForKey:@"nextId"] unsignedIntegerValue]);
  return db;
}

/* ------------------------------------------------------------------- find */

/* a condition of a field:
     text      words that must all be in it ("東京 渋谷"), =abc the same,
               = empty, * not empty, !abc not in it
     number    12, >10, <=5, 10..20
     date      2026/12 (that month), >2026/4/1, 2026/1/1..2026/3/31
     check     1 / 0 (はい / いいえ) */
static NSComparisonResult cmpKeys(NSString *a, NSString *b, BOOL number)
{
  if (number) {
    double x = [KTNumberOf(a) doubleValue], y = [KTNumberOf(b) doubleValue];
    return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
  }
  return [a compare:b];
}

static NSString *keyOf(KTField *f, NSString *v)
{
  if ([f.type isEqualToString:KTDate])
    return KTDateKey(v);
  if ([f.type isEqualToString:KTNumber])
    return KTNumberOf(v) ? v : nil;
  return norm(v);
}

static BOOL matches(KTField *f, NSString *value, NSString *cond)
{
  NSString *c = norm(cond);
  NSString *v = value ? value : @"";
  if ([c length] == 0)
    return YES;
  if ([c isEqualToString:@"="])
    return [norm(v) length] == 0;
  if ([c isEqualToString:@"*"])
    return [norm(v) length] > 0;
  if ([f.type isEqualToString:KTCheck]) {
    BOOL want = checked(c) && ![c isEqualToString:@"0"];
    return checked(v) == want;
  }
  BOOL num = [f.type isEqualToString:KTNumber];
  BOOL date = [f.type isEqualToString:KTDate];
  if (num || date) {
    NSString *key = keyOf(f, v);
    NSRange dots = [c rangeOfString:@".."];
    if (dots.location != NSNotFound) {
      NSString *a = keyOf(f, [c substringToIndex:dots.location]);
      NSString *b = keyOf(f, [c substringFromIndex:NSMaxRange(dots)]);
      if (!key)
        return NO;
      if (date && b) b = [[b stringByAppendingString:@"99999999"] substringToIndex:8];
      return (!a || cmpKeys(key, a, num) != NSOrderedAscending)
          && (!b || cmpKeys(key, b, num) != NSOrderedDescending);
    }
    NSArray *ops = @[@">=", @"<=", @"<>", @">", @"<", @"="];
    for (NSString *op in ops)
      if ([c hasPrefix:op]) {
        NSString *a = keyOf(f, [c substringFromIndex:[op length]]);
        if (!a || !key)
          return [op isEqualToString:@"<>"] && key != nil;
        NSComparisonResult r = cmpKeys(key, a, num);
        if (date && r != NSOrderedSame && [key hasPrefix:a])
          r = NSOrderedSame;
        if ([op isEqualToString:@">="]) return r != NSOrderedAscending;
        if ([op isEqualToString:@"<="]) return r != NSOrderedDescending;
        if ([op isEqualToString:@"<>"]) return r != NSOrderedSame;
        if ([op isEqualToString:@">"]) return r == NSOrderedDescending;
        if ([op isEqualToString:@"<"]) return r == NSOrderedAscending;
        return r == NSOrderedSame;
      }
    NSString *a = keyOf(f, c);
    if (a && key)
      return date ? [key hasPrefix:a] : cmpKeys(key, a, num) == NSOrderedSame;
  }
  NSString *t = norm(v);
  if ([c hasPrefix:@"="])
    return [t isEqualToString:[c substringFromIndex:1]];
  if ([c hasPrefix:@"!"])
    return [c length] > 1 && [t rangeOfString:[c substringFromIndex:1]].location == NSNotFound;
  for (NSString *w in [c componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]])
    if ([w length] && [t rangeOfString:w].location == NSNotFound)
      return NO;
  return YES;
}

- (NSArray *) find: (NSDictionary *)request in: (NSArray *)records
{
  NSMutableArray *out = [NSMutableArray array];
  for (NSDictionary *r in records) {
    BOOL ok = YES;
    for (NSString *fid in request) {
      KTField *f = [self fieldWithId:fid];
      if (f && !matches(f, [r objectForKey:fid], [request objectForKey:fid])) {
        ok = NO;
        break;
      }
    }
    if (ok)
      [out addObject:r];
  }
  return out;
}

- (NSArray *) sort: (NSArray *)records by: (NSString *)fieldId ascending: (BOOL)up
{
  KTField *f = [self fieldWithId:fieldId];
  if (!f)
    return records;
  BOOL num = [f.type isEqualToString:KTNumber];
  return [records sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(id a, id b) {
      NSString *x = keyOf(f, [a objectForKey:fieldId]), *y = keyOf(f, [b objectForKey:fieldId]);
      /* the empty ones last, whichever the order */
      if ([x length] == 0 || [y length] == 0)
        return [x length] == [y length] ? NSOrderedSame : [x length] == 0 ? NSOrderedDescending : NSOrderedAscending;
      NSComparisonResult r = num ? cmpKeys(x, y, YES)
                                 : [x compare:y options:NSNumericSearch];
      return up ? r : -r;
    }];
}

/* -------------------------------------------------------------------- CSV */

static NSString *csvField(NSString *s)
{
  if (s == nil)
    return @"";
  if ([s rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@",\"\r\n"]].location
      == NSNotFound)
    return s;
  return [NSString stringWithFormat:@"\"%@\"", [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""]];
}

- (NSString *) csvOf: (NSArray *)records
{
  NSMutableString *s = [NSMutableString string];
  NSMutableArray *names = [NSMutableArray array];
  for (KTField *f in _fields)
    [names addObject:csvField(f.name)];
  [s appendFormat:@"%@\r\n", [names componentsJoinedByString:@","]];
  for (NSDictionary *r in records) {
    NSMutableArray *v = [NSMutableArray array];
    for (KTField *f in _fields)
      [v addObject:csvField([r objectForKey:f.uid])];
    [s appendFormat:@"%@\r\n", [v componentsJoinedByString:@","]];
  }
  return s;
}

- (NSUInteger) importCSV: (NSString *)text
{
  NSArray *rows = KTParseCSV(text);
  if ([rows count] < 1)
    return 0;
  NSMutableArray *map = [NSMutableArray array];
  for (NSString *name in [rows objectAtIndex:0]) {
    NSString *n = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([n length] == 0)
      n = [NSString stringWithFormat:@"項目%lu", (unsigned long)[map count] + 1];
    KTField *f = [self fieldNamed:n];
    if (!f)
      f = [self addFieldNamed:n type:KTText];
    [map addObject:f];
  }
  NSUInteger count = 0, i;
  for (i = 1; i < [rows count]; i++) {
    NSArray *row = [rows objectAtIndex:i];
    BOOL any = NO;
    for (NSString *v in row)
      if ([v length]) any = YES;
    if (!any)
      continue;
    NSMutableDictionary *r = [self newRecord];
    NSUInteger k;
    for (k = 0; k < [row count] && k < [map count]; k++)
      if ([[row objectAtIndex:k] length])
        [r setObject:[row objectAtIndex:k] forKey:[(KTField *)[map objectAtIndex:k] uid]];
    count++;
  }
  return count;
}
@end

NSArray *KTParseCSV(NSString *text)
{
  NSMutableArray *rows = [NSMutableArray array];
  NSMutableArray *row = [NSMutableArray array];
  NSMutableString *field = [NSMutableString string];
  NSUInteger i, n = [text length];
  BOOL quoted = NO, started = NO;
  /* tabs when there is a tab in the first line and no comma */
  NSRange nl = [text rangeOfString:@"\n"];
  NSString *first = nl.location == NSNotFound ? text : [text substringToIndex:nl.location];
  unichar sep = ([first rangeOfString:@"\t"].location != NSNotFound
                 && [first rangeOfString:@","].location == NSNotFound) ? '\t' : ',';
  for (i = 0; i < n; i++) {
    unichar c = [text characterAtIndex:i];
    if (i == 0 && c == 0xFEFF)
      continue;
    if (quoted) {
      if (c == '"') {
        if (i + 1 < n && [text characterAtIndex:i + 1] == '"') {
          [field appendString:@"\""];
          i++;
        } else {
          quoted = NO;
        }
      } else {
        [field appendFormat:@"%C", c];
      }
      continue;
    }
    if (c == '"' && [field length] == 0) {
      quoted = YES;
      started = YES;
    } else if (c == sep) {
      [row addObject:[field copy]];
      [field setString:@""];
      started = YES;
    } else if (c == '\r' || c == '\n') {
      if (c == '\r' && i + 1 < n && [text characterAtIndex:i + 1] == '\n')
        i++;
      if (started || [field length] || [row count]) {
        [row addObject:[field copy]];
        [rows addObject:row];
      }
      row = [NSMutableArray array];
      [field setString:@""];
      started = NO;
    } else {
      [field appendFormat:@"%C", c];
      started = YES;
    }
  }
  if (started || [field length] || [row count]) {
    [row addObject:[field copy]];
    [rows addObject:row];
  }
  return rows;
}
