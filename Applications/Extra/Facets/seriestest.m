#import "MXSeries.h"
static int fails;
static void t(NSString *n, NSString *p, NSInteger c, NSString *want)
{
  NSString *got = MXSeriesName(n, p, c);
  BOOL ok = (!got && !want) || [got isEqualToString:want];
  if (!ok) fails++;
  printf("%s %s (%s, %ld) -> %s%s\n", ok ? "ok  " : "FAIL", [n UTF8String], p ? [p UTF8String] : "-",
         (long)c, got ? [got UTF8String] : "nil", ok ? "" : [[NSString stringWithFormat:@" (want %@)", want] UTF8String]);
}
int main(void)
{
  @autoreleasepool {
    t(@"1月", nil, 1, @"2月");
    t(@"12月", nil, 1, @"1月");
    t(@"1月", nil, -1, @"12月");
    t(@"１月", nil, 1, @"２月");
    t(@"Jan", nil, 1, @"Feb");
    t(@"DEC", nil, 1, @"JAN");
    t(@"may", nil, 2, @"jul");
    t(@"May", @"April", 1, @"June");
    t(@"月曜日", nil, 1, @"火曜日");
    t(@"土", nil, 1, @"日");
    t(@"Q4", nil, 1, @"Q1");
    t(@"第2四半期", nil, 1, @"第3四半期");
    t(@"2026", nil, 1, @"2027");
    t(@"2025", @"2020", 1, @"2030");
    t(@"2026年", nil, 1, @"2027年");
    t(@"令和8年度", nil, 1, @"令和9年度");
    t(@"店1", nil, 3, @"店4");
    t(@"A09", nil, 1, @"A10");
    t(@"007", nil, 1, @"008");
    t(@"2026/12/19", nil, 1, @"2026/12/20");
    t(@"2026/12/31", nil, 1, @"2027/1/1");
    t(@"2026/02/28", nil, 1, @"2026/03/01");
    t(@"2028/2/28", nil, 1, @"2028/2/29");
    t(@"2026/12/8", @"2026/12/1", 1, @"2026/12/15");
    t(@"2026-12-19", nil, -1, @"2026-12-18");
    t(@"2026年12月31日", nil, 1, @"2027年1月1日");
    t(@"2026年12月", nil, 1, @"2027年1月");
    t(@"2026/12", nil, 1, @"2027/1");
    t(@"2026/03", @"2026/01", 1, @"2026/05");
    t(@"12/31", nil, 1, @"1/1");
    t(@"12月19日", nil, 1, @"12月20日");
    t(@"１２/３１", nil, 1, @"１/１");
    t(@"売上", nil, 1, nil);
    t(@"東", nil, 1, nil);
    t(@"上期", nil, 1, @"下期");
    t(@"2026/13/1", nil, 1, @"2026/13/2");
    printf("%d failures\n", fails);
  }
  return fails != 0;
}
