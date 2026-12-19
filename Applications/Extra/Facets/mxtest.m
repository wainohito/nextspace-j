#import "MXModel.h"
#import "MXFormula.h"

static MXWorksheet *S;
static int fails = 0;

static MXCell *cell(NSString *spec)   /* "Sales:Q1:East" in any order */
{
  NSMutableArray *c = [NSMutableArray array];
  NSArray *names = [spec componentsSeparatedByString:@":"];
  for (MXCategory *cat in [S categories]) {
    MXItem *found = nil;
    for (NSString *n in names) {
      MXItem *i = [cat itemNamed:n];
      if (i && ![i isGroup]) found = i;
    }
    [c addObject:found ? found : [[cat items] objectAtIndex:0]];
  }
  return c;
}

static void expect(NSString *spec, id want)
{
  id v = [S valueOfCell:cell(spec)];
  NSString *got = v ? [v description] : @"(empty)";
  NSString *w = [want description];
  BOOL ok = [got isEqualToString:w];
  if (!ok) fails++;
  printf("%s %-28s = %-12s%s\n", ok ? "ok  " : "FAIL", [spec UTF8String], [got UTF8String],
         ok ? "" : [[NSString stringWithFormat:@" (want %@)", w] UTF8String]);
}

int main(void)
{
  @autoreleasepool {
    S = [[MXWorksheet alloc] init];
    MXCategory *m = [S addCategoryNamed:@"指標" itemName:@"売上"];
    [m addItemNamed:@"原価" after:nil];
    [m addItemNamed:@"利益" after:nil];
    [m addItemNamed:@"利益率" after:nil];
    MXCategory *q = [S addCategoryNamed:@"四半期" itemName:@"1月"];
    for (NSString *n in @[@"2月", @"3月", @"4月", @"5月", @"6月"]) [q addItemNamed:n after:nil];
    NSArray *its = [q items];
    MXItem *g1 = [q groupItems:[its subarrayWithRange:NSMakeRange(0, 3)] named:@"Q1"];
    MXItem *g2 = [q groupItems:[its subarrayWithRange:NSMakeRange(3, 3)] named:@"Q2"];
    [q addItemNamed:@"Q1計" after:[[g1 children] lastObject]];
    [q addItemNamed:@"Q2計" after:[[g2 children] lastObject]];
    [q addItemNamed:@"年計" after:nil];
    MXCategory *r = [S addCategoryNamed:@"地域" itemName:@"東"];
    [r addItemNamed:@"西" after:nil];

    int k = 1;
    for (MXItem *mon in [q items]) {
      if ([[mon name] hasSuffix:@"計"]) continue;
      for (MXItem *reg in [r items]) {
        [S setData:@(100 * k + ([[reg name] isEqualToString:@"西"] ? 50 : 0)) ofCell:@[[m itemNamed:@"売上"], mon, reg]];
        [S setData:@(60 * k) ofCell:@[[m itemNamed:@"原価"], mon, reg]];
      }
      k++;
    }
    [S addFormula:@"利益 = 売上 - 原価"];
    [S addFormula:@"利益率 = 利益 / 売上"];
    [S addFormula:@"Q1計 = groupsum(Q1)"];
    [S addFormula:@"Q2計 = groupsum(Q2)"];
    [S addFormula:@"年計 = groupsum(四半期)"];
    [S addFormula:@"利益率:Q1計..年計 = 利益 / 売上"];   /* later wins over the sums */
    for (MXFormula *f in [S formulas])
      printf("formula %-34s %s targets=%lu\n", [[f text] UTF8String], [f error] ? [[f error] UTF8String] : "ok",
             (unsigned long)[f countOfTargets]);

    expect(@"売上:1月:東", @100);
    expect(@"利益:1月:東", @40);
    expect(@"利益:1月:西", @90);
    expect(@"Q1計:売上:東", @600);
    expect(@"年計:売上:東", @2100);
    expect(@"年計:原価:西", @1260);
    expect(@"利益率:年計:東", @(840.0/2100.0));
    expect(@"Q2計:利益:西", @750);   /* the later groupsum wins over 利益 = 売上 - 原価 */

    /* full-width, SKIP, ranges, recurrence */
    MXCategory *t = [S addCategoryNamed:@"版" itemName:@"実績"];
    (void)t;
    [S addFormula:@"利益：６月＝０"];
    expect(@"利益:6月:東", @0);
    [S removeFormula:[[S formulas] lastObject]];
    [S addFormula:@"利益 = 売上 - 原価 SKIP 3月"];
    expect(@"利益:3月:東", @120);   /* the first 利益 formula still gives it */
    [S addFormula:@"利益:3月 = 999"];
    expect(@"利益:3月:東", @999);
    [S addFormula:@"利益率:1月..2月 = sum(売上:1月..3月)"];
    expect(@"利益率:2月:西", @(100+200+300+150));
    /* recurrence: cumulative sales */
    MXItem *cum = [m addItemNamed:@"累計" after:nil];
    (void)cum;
    [S addFormula:@"累計 = 累計:四半期[PREV] + 売上"];
    expect(@"累計:1月:東", @100);
    expect(@"累計:2月:東", @300);
    expect(@"累計:3月:東", @600);
    [S addFormula:@"累計:四半期[FIRST] = 売上"];
    expect(@"累計:1月:東", @100);
    expect(@"累計:3月:東", @600);
    /* cycles, errors */
    [S addFormula:@"売上:6月:東 = 原価 + 利益"];
    expect(@"売上:6月:東", @"#循環");
    [S removeFormula:[[S formulas] lastObject]];
    for (NSString *bad in @[@"利益 = 存在しない * 2", @"利益 = (売上", @"利益", @"利益 = 売上 +", @"1月:2月 = 3"]) {
      MXFormula *f = [S addFormula:bad];
      printf("bad   %-30s -> %s\n", [bad UTF8String], [[f error] ?: @"NO ERROR" UTF8String]);
      if (![f error]) fails++;
      [S removeFormula:f];
    }
    /* text, if */
    MXItem *note = [m addItemNamed:@"判定" after:nil];
    (void)note;
    [S addFormula:@"判定 = if(利益 > 100, \"良\", \"可\") & \"/\" & itemname(地域)"];
    expect(@"判定:1月:東", @"可/東");
    expect(@"判定:4月:西", @"良/西");
    /* rename */
    [S renameItem:[m itemNamed:@"売上"] to:@"売上 高"];
    printf("renamed: %s\n", [[[[S formulas] objectAtIndex:0] text] UTF8String]);
    expect(@"利益:1月:東", @40);
    [S renameItem:[q itemNamed:@"1月"] to:@"2024"];
    printf("renamed: %s\n", [[[[S formulas] lastObject] text] UTF8String]);
    /* save and load */
    NSDictionary *pl = [S propertyList];
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:pl format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    MXWorksheet *s2 = [MXWorksheet worksheetWithPropertyList:
                         [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL]];
    S = s2;
    expect(@"年計:売上 高:東", @2100);
    expect(@"累計:3月:東", @600);
    /* group summary, overlaps resolved with SKIP (Improv's Resolve Overlaps) */
    S = [[MXWorksheet alloc] init];
    MXCategory *x = [S addCategoryNamed:@"指標" itemName:@"売上"];
    [x addItemNamed:@"原価" after:nil];
    [x addItemNamed:@"利益" after:nil];
    MXCategory *mo = [S addCategoryNamed:@"月" itemName:@"1月"];
    [mo addItemNamed:@"2月" after:nil];
    MXItem *q1 = [mo groupItems:[mo items] named:@"Q1"];
    MXItem *tot = [mo addItemNamed:@"合計" after:[[q1 children] lastObject]];
    [tot setSummary:YES];
    [S setData:@10 ofCell:cell(@"売上:1月")];
    [S setData:@20 ofCell:cell(@"売上:2月")];
    [S setData:@4 ofCell:cell(@"原価:1月")];
    [S setData:@5 ofCell:cell(@"原価:2月")];
    MXFormula *f1 = [S addFormula:@"利益 = 売上 - 原価"];
    MXFormula *f2 = [S addFormula:@"合計 = groupsum(Q1)"];
    expect(@"売上:合計", @30);
    expect(@"利益:合計", @21);
    NSArray *ov = [S formulasOverlapping:f1];
    printf("%s overlap of formula 1: %lu (want 1), left side \"%s\"\n", [ov count] == 1 ? "ok  " : "FAIL",
           (unsigned long)[ov count], [[f1 leftSideText] UTF8String]);
    if ([ov count] != 1) fails++;
    [S setText:[f1 textAddingSkip:@"利益:合計"] ofFormula:f1];
    printf("skip: %s\n", [[f1 text] UTF8String]);
    if ([[S formulasOverlapping:f2] count]) { fails++; printf("FAIL still overlapping\n"); }
    expect(@"利益:合計", @21);
    expect(@"利益:2月", @15);
    [S setText:[f1 textAddingSkip:@"1月"] ofFormula:f1];
    printf("skip: %s\n", [[f1 text] UTF8String]);
    expect(@"利益:1月", @"(empty)");
    /* a summary of a group of 指標 over a group sum of 月: not skipped (other category) */
    [S setText:@"利益 = 売上 - 原価" ofFormula:f1];
    MXItem *g = [x groupItems:@[[x itemNamed:@"原価"]] named:@"費用"];
    MXItem *cs = [x addItemNamed:@"費用計" after:[[g children] lastObject]];
    [cs setSummary:YES];
    [S addFormula:@"費用計 = groupsum(費用)"];
    expect(@"費用計:1月", @4);
    expect(@"費用計:合計", @9);
    MXWorksheet *s3 = [MXWorksheet worksheetWithPropertyList:[S propertyList]];
    BOOL kept = [[[s3 categoryNamed:@"月"] itemNamed:@"合計"] isSummary];
    printf("%s summary kept in the plist\n", kept ? "ok  " : "FAIL");
    if (!kept) fails++;
    printf("%d failures, plist %lu bytes\n", fails, (unsigned long)[d length]);
  }
  return fails != 0;
}
