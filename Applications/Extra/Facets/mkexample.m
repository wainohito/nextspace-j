/* makes the example worksheet (make example) */
#import "MXModel.h"
#import "MXFormula.h"

int main(int argc, char **argv)
{
  @autoreleasepool {
    MXWorksheet *s = [[MXWorksheet alloc] init];
    [s setName:@"売上計画"];
    MXCategory *m = [s addCategoryNamed:@"指標" itemName:@"売上"];
    for (NSString *n in @[@"原価", @"粗利", @"粗利率", @"累計売上"])
      [m addItemNamed:n after:nil];
    MXCategory *t = [s addCategoryNamed:@"月" itemName:@"4月"];
    for (NSString *n in @[@"5月", @"6月", @"7月", @"8月", @"9月"])
      [t addItemNamed:n after:nil];
    NSArray *its = [t items];
    MXItem *q1 = [t groupItems:[its subarrayWithRange:NSMakeRange(0, 3)] named:@"第1四半期"];
    MXItem *q2 = [t groupItems:[its subarrayWithRange:NSMakeRange(3, 3)] named:@"第2四半期"];
    /* the groups' summary items (Add Group Summary): Collapse Group shows them */
    [[t addItemNamed:@"Q1計" after:[[q1 children] lastObject]] setSummary:YES];
    [[t addItemNamed:@"Q2計" after:[[q2 children] lastObject]] setSummary:YES];
    [t addItemNamed:@"上期計" after:nil];
    MXCategory *r = [s addCategoryNamed:@"地域" itemName:@"東日本"];
    [r addItemNamed:@"西日本" after:nil];
    double sales[2][6] = {{1200, 1350, 1280, 1500, 1620, 1580}, {980, 1010, 1100, 1180, 1250, 1300}};
    double cost[2][6] = {{720, 800, 760, 880, 950, 930}, {610, 620, 680, 700, 760, 790}};
    int ri = 0;
    for (MXItem *reg in [r items]) {
      int k = 0;
      for (MXItem *mon in [t items]) {
        if ([[mon name] hasSuffix:@"計"])
          continue;
        [s setData:@(sales[ri][k]) ofCell:@[[m itemNamed:@"売上"], mon, reg]];
        [s setData:@(cost[ri][k]) ofCell:@[[m itemNamed:@"原価"], mon, reg]];
        k++;
      }
      ri++;
    }
    [s addFormula:@"粗利 = 売上 - 原価"];
    /* no overlaps: the sums give way to the formulas of the rows */
    [s addFormula:@"Q1計 = groupsum(第1四半期) SKIP 粗利, 粗利率, 累計売上"];
    [s addFormula:@"Q2計 = groupsum(第2四半期) SKIP 粗利, 粗利率, 累計売上"];
    [s addFormula:@"上期計 = groupsum(月) SKIP 粗利, 粗利率, 累計売上"];
    [s addFormula:@"粗利率 = 粗利 / 売上"];
    [s addFormula:@"累計売上 = 累計売上:月[PREV] + 売上 SKIP Q1計, Q2計, 上期計"];
    [s addFormula:@"累計売上:Q1計 = 累計売上:6月"];
    [s addFormula:@"累計売上:Q2計..上期計 = 累計売上:9月"];
    NSMutableDictionary *formats = [NSMutableDictionary dictionary];
    [formats setObject:@{@"decimals": @1, @"percent": @YES}
                forKey:[NSString stringWithFormat:@"%lu", (unsigned long)[[m itemNamed:@"粗利率"] uid]]];
    /* a graph: 売上, 原価, 粗利 by month (the items' ids, as Graph > New Graph keeps them) */
    NSMutableArray *gs = [NSMutableArray array], *gp = [NSMutableArray array];
    for (NSString *n in @[@"売上", @"原価", @"粗利"])
      [gs addObject:@[@([[m itemNamed:n] uid])]];
    for (MXItem *mon in [t items])
      if (![[mon name] hasSuffix:@"計"])
        [gp addObject:@[@([mon uid])]];
    NSDictionary *graph = @{@"number": @1, @"type": @0, @"title": @"月別の売上と粗利 (東日本)",
                            @"series": gs, @"points": gp, @"base": @[@([[r itemNamed:@"東日本"] uid])]};
    NSDictionary *pl = @{@"application": @"Facets", @"version": @1, @"worksheet": [s propertyList],
                         @"layout": @{@"rows": @[@"指標"], @"columns": @[@"月"], @"pages": @[@"地域"],
                                      @"pageItems": @{@"地域": @"東日本"}},
                         @"formats": formats, @"graphs": @[graph]};
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:pl format:NSPropertyListXMLFormat_v1_0
                                                          options:0 error:NULL];
    [d writeToFile:[NSString stringWithUTF8String:argv[1]] atomically:YES];
    for (MXFormula *f in [s formulas])
      printf("%s %s overlaps=%lu\n", [[f text] UTF8String], [f error] ? [[f error] UTF8String] : "",
             (unsigned long)[[s formulasOverlapping:f] count]);
    MXCell *c = @[[m itemNamed:@"累計売上"], [t itemNamed:@"上期計"], [r itemNamed:@"東日本"]];
    printf("累計売上 上期計 東日本 = %s\n", [[[s valueOfCell:c] description] UTF8String]);
  }
  return 0;
}
