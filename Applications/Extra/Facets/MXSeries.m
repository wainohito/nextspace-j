/*
  MXSeries.m
  The name of the next item in a series (see MXSeries.h).
*/

#import "MXSeries.h"

/* digits typed full width (０-９) are read as 0-9 and written back so */
static NSString *narrow(NSString *s, BOOL *wide)
{
  NSMutableString *m = [NSMutableString stringWithCapacity:[s length]];
  *wide = NO;
  for (NSUInteger i = 0; i < [s length]; i++) {
    unichar c = [s characterAtIndex:i];
    if (c >= 0xFF10 && c <= 0xFF19) { c = c - 0xFF10 + '0'; *wide = YES; }
    [m appendFormat:@"%C", c];
  }
  return m;
}

static NSString *widen(NSString *s)
{
  NSMutableString *m = [NSMutableString stringWithCapacity:[s length]];
  for (NSUInteger i = 0; i < [s length]; i++) {
    unichar c = [s characterAtIndex:i];
    if (c >= '0' && c <= '9') c = c - '0' + 0xFF10;
    [m appendFormat:@"%C", c];
  }
  return m;
}

static NSInteger wrap(NSInteger v, NSInteger n)
{
  v %= n;
  return v < 0 ? v + n : v;
}

/* ------------------------------------------------------------ named lists */

static NSArray *lists(void)
{
  static NSArray *l;
  if (!l)
    l = @[
      @[@"日曜日", @"月曜日", @"火曜日", @"水曜日", @"木曜日", @"金曜日", @"土曜日"],
      @[@"日曜", @"月曜", @"火曜", @"水曜", @"木曜", @"金曜", @"土曜"],
      @[@"日", @"月", @"火", @"水", @"木", @"金", @"土"],
      @[@"Sunday", @"Monday", @"Tuesday", @"Wednesday", @"Thursday", @"Friday", @"Saturday"],
      @[@"Sun", @"Mon", @"Tue", @"Wed", @"Thu", @"Fri", @"Sat"],
      @[@"Jan", @"Feb", @"Mar", @"Apr", @"May", @"Jun", @"Jul", @"Aug", @"Sep",
        @"Oct", @"Nov", @"Dec"],
      @[@"January", @"February", @"March", @"April", @"May", @"June", @"July",
        @"August", @"September", @"October", @"November", @"December"],
      @[@"睦月", @"如月", @"弥生", @"卯月", @"皐月", @"水無月", @"文月", @"葉月",
        @"長月", @"神無月", @"霜月", @"師走"],
      @[@"春", @"夏", @"秋", @"冬"],
      @[@"上期", @"下期"],
      @[@"上半期", @"下半期"],
      @[@"上旬", @"中旬", @"下旬"],
    ];
  return l;
}

static NSInteger indexIn(NSArray *list, NSString *s)
{
  for (NSUInteger i = 0; i < [list count]; i++)
    if ([[list objectAtIndex:i] caseInsensitiveCompare:s] == NSOrderedSame)
      return i;
  return NSNotFound;
}

/* the result in the case the name was typed in: JAN → FEB, jan → feb */
static NSString *sameCase(NSString *typed, NSString *s)
{
  if ([typed isEqualToString:[typed uppercaseString]] && ![typed isEqualToString:[typed lowercaseString]])
    return [s uppercaseString];
  if ([typed isEqualToString:[typed lowercaseString]] && ![typed isEqualToString:[typed uppercaseString]])
    return [s lowercaseString];
  return s;
}

static NSString *fromList(NSString *name, NSString *previous, NSInteger count)
{
  /* a list that has the item before too first (April, May: the long names) */
  NSMutableArray *order = [NSMutableArray array];
  for (NSArray *list in lists())
    if (previous && indexIn(list, previous) != NSNotFound) [order insertObject:list atIndex:0];
    else [order addObject:list];
  for (NSArray *list in order) {
    NSInteger i = indexIn(list, name);
    if (i == NSNotFound) continue;
    NSInteger n = [list count], step = 1;
    NSInteger p = previous ? indexIn(list, previous) : NSNotFound;
    if (p != NSNotFound && wrap(i - p, n) != 0) step = wrap(i - p, n);
    return sameCase(name, [list objectAtIndex:wrap(i + step * count, n)]);
  }
  return nil;
}

/* ------------------------------------------------------------ dates */

/* days since 1970-01-01 of a civil date, and back (proleptic Gregorian) */
static long dayNumber(long y, long m, long d)
{
  y -= m <= 2;
  long era = (y >= 0 ? y : y - 399) / 400;
  long yoe = y - era * 400;
  long doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  return era * 146097 + doe - 719468;
}

static void civil(long z, long *y, long *m, long *d)
{
  z += 719468;
  long era = (z >= 0 ? z : z - 146096) / 146097;
  long doe = z - era * 146097;
  long yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
  long doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
  long mp = (5 * doy + 2) / 153;
  *d = doy - (153 * mp + 2) / 5 + 1;
  *m = mp + (mp < 10 ? 3 : -9);
  *y = yoe + era * 400 + (*m <= 2);
}

static int daysIn(long y, long m)
{
  static const int n[] = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
  BOOL leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0;
  return m == 2 && leap ? 29 : n[m - 1];
}

/* a date of a name: the kind, the parts and how they were written */
typedef struct {
  int  kind;          /* 0: none, 1: y-m-d, 2: y-m, 3: m-d */
  long y, m, d;
  NSString *sep;      /* "/" "-" "." or nil: 年月日 */
  BOOL pad;           /* 2026/01/05 */
} MXDate;

static BOOL digits(NSString *s)
{
  if (![s length] || [s length] > 4) return NO;
  for (NSUInteger i = 0; i < [s length]; i++)
    if (![[NSCharacterSet decimalDigitCharacterSet] characterIsMember:[s characterAtIndex:i]]
        || [s characterAtIndex:i] > '9')
      return NO;
  return YES;
}

static MXDate parseDate(NSString *s)
{
  MXDate r = { 0, 0, 0, 0, nil, NO };
  NSArray *parts = nil;
  NSString *sep = nil;

  if ([s hasSuffix:@"日"] || [s hasSuffix:@"月"]) {
    /* 2026年12月19日, 2026年12月, 12月19日 */
    NSString *t = [s stringByReplacingOccurrencesOfString:@"年" withString:@"/"];
    t = [t stringByReplacingOccurrencesOfString:@"月" withString:@"/"];
    t = [t stringByReplacingOccurrencesOfString:@"日" withString:@""];
    if ([t hasSuffix:@"/"]) t = [t substringToIndex:[t length] - 1];
    parts = [t componentsSeparatedByString:@"/"];
    BOOL hasYear = [s rangeOfString:@"年"].location != NSNotFound;
    BOOL hasDay = [s hasSuffix:@"日"];
    if ([parts count] == 3 && hasYear && hasDay) r.kind = 1;
    else if ([parts count] == 2 && hasYear && !hasDay) r.kind = 2;
    else if ([parts count] == 2 && !hasYear && hasDay) r.kind = 3;
    else return r;
  } else {
    for (NSString *c in @[@"/", @"-", @"."])
      if ([s rangeOfString:c].location != NSNotFound) { sep = c; break; }
    if (!sep) return r;
    parts = [s componentsSeparatedByString:sep];
    if ([parts count] == 3 && [[parts objectAtIndex:0] length] == 4) r.kind = 1;
    else if ([parts count] == 2 && [[parts objectAtIndex:0] length] == 4) r.kind = 2;
    else if ([parts count] == 2 && [sep isEqualToString:@"/"]) r.kind = 3;
    else return r;
  }
  for (NSString *p in parts)
    if (!digits(p)) { r.kind = 0; return r; }
  r.sep = sep;
  NSInteger k = 0;
  if (r.kind != 3) {
    if ([[parts objectAtIndex:0] length] != 4) { r.kind = 0; return r; }
    r.y = [[parts objectAtIndex:k++] integerValue];
  } else
    r.y = 2001;   /* a year without 2/29 (m-d) */
  r.m = [[parts objectAtIndex:k] integerValue];
  if ([[parts objectAtIndex:k++] hasPrefix:@"0"]) r.pad = YES;
  if (r.kind != 2) {
    r.d = [[parts objectAtIndex:k] integerValue];
    if ([[parts objectAtIndex:k] hasPrefix:@"0"]) r.pad = YES;
  } else
    r.d = 1;
  if (r.m < 1 || r.m > 12 || r.d < 1 || r.d > daysIn(r.y, r.m)) r.kind = 0;
  return r;
}

static NSString *formatDate(MXDate f, long y, long m, long d)
{
  NSString *ms = [NSString stringWithFormat:f.pad ? @"%02ld" : @"%ld", m];
  NSString *ds = [NSString stringWithFormat:f.pad ? @"%02ld" : @"%ld", d];
  if (!f.sep) {
    switch (f.kind) {
    case 1: return [NSString stringWithFormat:@"%ld年%@月%@日", y, ms, ds];
    case 2: return [NSString stringWithFormat:@"%ld年%@月", y, ms];
    default: return [NSString stringWithFormat:@"%@月%@日", ms, ds];
    }
  }
  switch (f.kind) {
  case 1: return [NSString stringWithFormat:@"%ld%@%@%@%@", y, f.sep, ms, f.sep, ds];
  case 2: return [NSString stringWithFormat:@"%ld%@%@", y, f.sep, ms];
  default: return [NSString stringWithFormat:@"%@%@%@", ms, f.sep, ds];
  }
}

static NSString *fromDate(NSString *name, NSString *previous, NSInteger count)
{
  MXDate a = parseDate(name);
  if (!a.kind) return nil;
  MXDate p = previous ? parseDate(previous) : (MXDate){ 0, 0, 0, 0, nil, NO };
  BOOL same = p.kind == a.kind && (p.sep == a.sep || [p.sep isEqualToString:a.sep]);
  long y, m, d;

  if (a.kind == 2) {                             /* months */
    long at = a.y * 12 + a.m - 1, step = 1;
    if (same && at != p.y * 12 + p.m - 1) step = at - (p.y * 12 + p.m - 1);
    long t = at + step * count;
    if (t < 0) return nil;
    return formatDate(a, t / 12, t % 12 + 1, 1);
  }
  long at = dayNumber(a.y, a.m, a.d), step = 1;
  if (same && at != dayNumber(p.y, p.m, p.d)) {
    step = at - dayNumber(p.y, p.m, p.d);
    if (a.kind == 3 && labs(step) > 182) step = 1;   /* across the year end */
  }
  civil(at + step * count, &y, &m, &d);
  if (a.kind == 3 && m == 2 && d == 29) d = 28;
  return formatDate(a, y, m, d);
}

/* ------------------------------------------------------------ numbers */

/* the last run of digits: before, the number, after */
static BOOL splitNumber(NSString *s, NSString **pre, NSString **num, NSString **post)
{
  NSInteger end = [s length] - 1;
  while (end >= 0 && !([s characterAtIndex:end] >= '0' && [s characterAtIndex:end] <= '9')) end--;
  if (end < 0) return NO;
  NSInteger start = end;
  while (start > 0 && [s characterAtIndex:start - 1] >= '0' && [s characterAtIndex:start - 1] <= '9') start--;
  if (end - start + 1 > 15) return NO;
  *pre = [s substringToIndex:start];
  *num = [s substringWithRange:NSMakeRange(start, end - start + 1)];
  *post = [s substringFromIndex:end + 1];
  return YES;
}

static NSString *fromNumber(NSString *name, NSString *previous, NSInteger count)
{
  NSString *pre, *num, *post, *ppre, *pnum, *ppost;
  if (!splitNumber(name, &pre, &num, &post)) return nil;
  long long v = [num longLongValue], step = 1;
  if (previous && splitNumber(previous, &ppre, &pnum, &ppost)
      && [ppre isEqualToString:pre] && [ppost isEqualToString:post]
      && [pnum longLongValue] != v)
    step = v - [pnum longLongValue];
  long long t = v + step * count;

  /* the months (1月..12月) and the quarters (Q1..Q4, 第1四半期) go round */
  long long period = 0;
  if ([pre length] == 0 && [post hasPrefix:@"月"] && v >= 1 && v <= 12) period = 12;
  else if (([pre hasSuffix:@"Q"] || [pre hasSuffix:@"q"] || [post hasPrefix:@"四半期"])
           && v >= 1 && v <= 4) period = 4;
  if (period) t = ((t - 1) % period + period) % period + 1;

  if (t < 0) return nil;
  NSString *n = [NSString stringWithFormat:@"%lld", t];
  if ([num hasPrefix:@"0"] && [num length] > 1)
    while ([n length] < [num length]) n = [@"0" stringByAppendingString:n];
  return [NSString stringWithFormat:@"%@%@%@", pre, n, post];
}

/* ------------------------------------------------------------ */

NSString *MXSeriesName(NSString *name, NSString *previous, NSInteger count)
{
  if (![name length] || count == 0) return nil;
  NSString *r = fromList(name, previous, count);
  if (r) return r;

  BOOL wide, pwide;
  NSString *s = narrow(name, &wide);
  NSString *p = previous ? narrow(previous, &pwide) : nil;
  r = fromDate(s, p, count);
  if (!r) r = fromNumber(s, p, count);
  if (r && wide) r = widen(r);
  return r;
}
