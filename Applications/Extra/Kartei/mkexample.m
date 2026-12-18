/* makes the example file (make example): an address book of made-up people */
#import "KTModel.h"

int main(int argc, char **argv)
{
  @autoreleasepool {
    KTDatabase *db = [KTDatabase addressBook];
    NSArray *rows = @[
      @[@"青木 健一", @"あおき けんいち", @"100-0001", @"東京都千代田区千代田 1-1", @"", @"03-0000-0001", @"仕事", @"1"],
      @[@"石川 さくら", @"いしかわ さくら", @"060-0001", @"北海道札幌市中央区北一条西 2-1", @"見本マンション 101", @"011-000-0002", @"友人", @"1"],
      @[@"上田 誠", @"うえだ まこと", @"530-0001", @"大阪府大阪市北区梅田 3-3", @"", @"06-0000-0003", @"仕事", @""],
      @[@"江藤 美咲", @"えとう みさき", @"812-0011", @"福岡県福岡市博多区博多駅前 4-4", @"サンプルビル 5F", @"092-000-0004", @"家族", @"1"],
      @[@"大野 翔太", @"おおの しょうた", @"980-0021", @"宮城県仙台市青葉区中央 5-5", @"", @"022-000-0005", @"友人", @"1"],
      @[@"加藤 由美", @"かとう ゆみ", @"460-0008", @"愛知県名古屋市中区栄 6-6", @"", @"052-000-0006", @"その他", @""],
      @[@"木村 大輔", @"きむら だいすけ", @"730-0011", @"広島県広島市中区基町 7-7", @"", @"082-000-0007", @"仕事", @"1"],
      @[@"佐々木 葵", @"ささき あおい", @"900-0015", @"沖縄県那覇市久茂地 8-8", @"例文ハイツ 202", @"098-000-0008", @"家族", @"1"]];
    NSArray *names = @[@"氏名", @"ふりがな", @"郵便番号", @"住所", @"建物名", @"電話", @"分類", @"年賀状"];
    for (NSArray *row in rows) {
      NSMutableDictionary *r = [db newRecord];
      NSUInteger k;
      for (k = 0; k < [names count]; k++)
        if ([[row objectAtIndex:k] length])
          [r setObject:[row objectAtIndex:k] forKey:[db fieldNamed:[names objectAtIndex:k]].uid];
    }
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:[db propertyList]
                                                           format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    [d writeToFile:[NSString stringWithUTF8String:argv[1]] atomically:YES];
    printf("%lu records\n", (unsigned long)[db.records count]);
  }
  return 0;
}
