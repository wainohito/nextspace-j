/* tests of the model: make test */
#import "KTModel.h"

static int failures = 0;

static void expect(NSString *what, id got, id want)
{
  BOOL ok = [[got description] isEqualToString:[want description]];
  if (!ok)
    failures++;
  printf("%s %-40s %s%s%s\n", ok ? "ok  " : "FAIL", [what UTF8String], [[got description] UTF8String],
         ok ? "" : "  want ", ok ? "" : [[want description] UTF8String]);
}

static NSString *names(KTDatabase *db, NSArray *rs)
{
  NSMutableArray *a = [NSMutableArray array];
  KTField *n = [db fieldNamed:@"氏名"];
  for (NSDictionary *r in rs)
    [a addObject:[r objectForKey:n.uid] ? [r objectForKey:n.uid] : @"-"];
  return [a componentsJoinedByString:@","];
}

int main(void)
{
  @autoreleasepool {
    KTDatabase *db = [KTDatabase addressBook];
    KTField *birth = [db addFieldNamed:@"誕生日" type:KTDate];
    KTField *age = [db addFieldNamed:@"年齢" type:KTNumber];
    NSString *csv = @"\xEF\xBB\xBF" @"氏名,住所,年齢,誕生日,年賀状\r\n"
      @"山田 太郎,東京都渋谷区,42,1984/5/3,1\r\n"
      @"佐藤 花子,\"大阪府大阪市北区\r\n梅田\",29,平成9年2月1日,\r\n"
      @"\"Smith, John\",東京都港区,,R2.4.1,はい\r\n"
      @"鈴木 一郎,京都府,7,2019-12-24,0\r\n";
    NSData *d = [csv dataUsingEncoding:NSUTF8StringEncoding];
    NSString *text = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
    expect(@"import", @([db importCSV:text]), @4);
    expect(@"fields", @([db.fields count]), @12);
    NSArray *all = db.records;
    KTField *addr = [db fieldNamed:@"住所"], *card = [db fieldNamed:@"年賀状"];
    expect(@"quoted newline", [[all objectAtIndex:1] objectForKey:addr.uid], @"大阪府大阪市北区\r\n梅田");
    expect(@"find 東京", names(db, [db find:@{addr.uid: @"東京"} in:all]), @"山田 太郎,Smith, John");
    expect(@"find 東京 港", names(db, [db find:@{addr.uid: @"東京 港"} in:all]), @"Smith, John");
    expect(@"find !東京", names(db, [db find:@{addr.uid: @"!東京"} in:all]), @"佐藤 花子,鈴木 一郎");
    expect(@"find age >20", names(db, [db find:@{age.uid: @">20"} in:all]), @"山田 太郎,佐藤 花子");
    expect(@"find age 10..30", names(db, [db find:@{age.uid: @"10..30"} in:all]), @"佐藤 花子");
    expect(@"find age =", names(db, [db find:@{age.uid: @"="} in:all]), @"Smith, John");
    expect(@"find age ＞２０ (zenkaku)", names(db, [db find:@{age.uid: @"＞２０"} in:all]), @"山田 太郎,佐藤 花子");
    expect(@"date key H9", KTDateKey(@"平成9年2月1日"), @"19970201");
    expect(@"date key R2", KTDateKey(@"R2.4.1"), @"20200401");
    expect(@"find birth 2019", names(db, [db find:@{birth.uid: @"2019"} in:all]), @"鈴木 一郎");
    expect(@"find birth >=2000/1/1", names(db, [db find:@{birth.uid: @">=2000/1/1"} in:all]), @"Smith, John,鈴木 一郎");
    expect(@"find birth 1980..1999", names(db, [db find:@{birth.uid: @"1980..1999"} in:all]), @"山田 太郎,佐藤 花子");
    expect(@"find check 1", names(db, [db find:@{card.uid: @"1"} in:all]), @"山田 太郎,Smith, John");
    expect(@"find check 0", names(db, [db find:@{card.uid: @"0"} in:all]), @"佐藤 花子,鈴木 一郎");
    expect(@"sort age up", names(db, [db sort:all by:age.uid ascending:YES]), @"鈴木 一郎,佐藤 花子,山田 太郎,Smith, John");
    expect(@"sort age down", names(db, [db sort:all by:age.uid ascending:NO]), @"山田 太郎,佐藤 花子,鈴木 一郎,Smith, John");
    expect(@"sort birth", names(db, [db sort:all by:birth.uid ascending:YES]), @"山田 太郎,佐藤 花子,鈴木 一郎,Smith, John");
    NSString *out = [db csvOf:[db find:@{addr.uid: @"大阪"} in:all]];
    expect(@"csv round", @([KTParseCSV(out) count]), @2);
    expect(@"csv quoted", [[KTParseCSV(out) objectAtIndex:1] objectAtIndex:3], @"大阪府大阪市北区\r\n梅田");
    NSData *pl = [NSPropertyListSerialization dataWithPropertyList:[db propertyList]
                                                            format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    KTDatabase *db2 = [KTDatabase databaseWithPropertyList:
                         [NSPropertyListSerialization propertyListWithData:pl options:0 format:NULL error:NULL]];
    expect(@"plist records", @([db2.records count]), @4);
    expect(@"plist layouts", @([db2.layouts count]), @2);
    expect(@"plist items", @([[[db2.layouts objectAtIndex:1] items] count]), @5);
    expect(@"plist find", names(db2, [db2 find:@{addr.uid: @"東京"} in:db2.records]), @"山田 太郎,Smith, John");
    [db removeField:addr];
    expect(@"remove field", @([[db find:@{addr.uid: @"東京"} in:db.records] count]), @4);
    printf("%d failures\n", failures);
  }
  return failures ? 1 : 0;
}
