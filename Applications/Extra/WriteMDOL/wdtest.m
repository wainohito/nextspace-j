/*
  wdtest.m
  WriteMDOL's tests of the Markdown reader and writer (no window):
  make test.  With files as arguments: read and written again, they must be
  the same; written anew, they must read as the same text.
*/

#import "WDMarkdown.h"

static int failures, checks;

static void same(NSString *what, NSString *got, NSString *want)
{
  checks++;
  if ([got isEqualToString:want]) return;
  failures++;
  printf("FAIL %s\n--- got\n%s\n--- want\n%s\n", [what UTF8String], [got UTF8String], [want UTF8String]);
}

/* the text without its sources: everything is written anew */
static NSAttributedString *bare(NSAttributedString *a)
{
  NSMutableAttributedString *m = [a mutableCopy];
  [m removeAttribute:WDSourceKey range:NSMakeRange(0, [m length])];
  return m;
}
static void anew(NSString *md, NSString *want)
{
  same(md, [WDMarkdown write:bare([WDMarkdown read:md])], want);
  same(md, [WDMarkdown write:[WDMarkdown read:md]], md);
}
static NSString *runs(NSAttributedString *a)
{
  NSMutableString *s = [NSMutableString string];
  NSUInteger x = 0;
  while (x < [a length]) {
    NSRange r;
    NSDictionary *d = [a attributesAtIndex:x effectiveRange:&r];
    [s appendFormat:@"[%@%@%@%@%@|%@]", d[WDStrongKey] ? @"S" : @"", d[WDEmphKey] ? @"E" : @"", d[WDCodeKey] ? @"C" : @"",
       d[WDStrikeKey] ? @"D" : @"", d[WDLinkKey] ? @"L" : @"", [[a string] substringWithRange:r]];
    x = NSMaxRange(r);
  }
  return s;
}

int main(int argc, char **argv)
{
  @autoreleasepool {
    if (argc > 1) {
      for (int i = 1; i < argc; i++) @autoreleasepool {
        NSString *path = [NSString stringWithUTF8String:argv[i]];
        NSString *md = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
        if (![md length]) continue;
        NSAttributedString *a = [WDMarkdown read:md];
        NSString *w = [WDMarkdown write:a];
        /* the document keeps line endings and the end of the file itself */
        NSUInteger e = [md length], b = 0;
        while (e && strchr("\n \t", [md characterAtIndex:e - 1] < 128 ? [md characterAtIndex:e - 1] : 'x')) e--;
        while (b < e && [md characterAtIndex:b] == '\n') b++;
        NSUInteger we = [w length];
        while (we && strchr("\n \t", [w characterAtIndex:we - 1] < 128 ? [w characterAtIndex:we - 1] : 'x')) we--;
        checks++;
        if (![[w substringToIndex:we] isEqualToString:[md substringWithRange:NSMakeRange(b, e - b)]]) {
          failures++;
          printf("NOT THE SAME %s\n", argv[i]);
        }
        NSString *c = [WDMarkdown write:bare(a)];
        NSAttributedString *a2 = [WDMarkdown read:c];
        checks++;
        if (![[a2 string] isEqualToString:[a string]] ) {
          failures++;
          NSArray *p = [[a string] componentsSeparatedByString:@"\n"], *q = [[a2 string] componentsSeparatedByString:@"\n"];
          NSUInteger k = 0;
          while (k < [p count] && k < [q count] && [p[k] isEqual:q[k]]) k++;
          printf("TEXT DIFFERS %s\n  %s\n  %s\n", argv[i], k < [p count] ? [p[k] UTF8String] : "-", k < [q count] ? [q[k] UTF8String] : "-");
        }
        checks++;
        NSString *c2 = [WDMarkdown write:bare(a2)];
        if (![c2 isEqualToString:c]) {
          NSArray *p = [c componentsSeparatedByString:@"\n"], *q = [c2 componentsSeparatedByString:@"\n"];
          NSUInteger k = 0;
          while (k < [p count] && k < [q count] && [p[k] isEqual:q[k]]) k++;
          failures++;
          printf("NOT STABLE %s\n  %s\n  %s\n", argv[i], k < [p count] ? [p[k] UTF8String] : "-", k < [q count] ? [q[k] UTF8String] : "-");
        }
      }
      printf("%d checks, %d failures\n", checks, failures);
      return failures != 0;
    }

    anew(@"# One\n\ntext *a* and **b**\n", @"# One\n\ntext *a* and **b**\n");
    anew(@"One\n===\ntext\n", @"# One\n\ntext\n");
    anew(@"## 見出し ##\n\n\n　字下げの段落。\n次の行。\n", @"## 見出し\n\n　字下げの段落。次の行。\n");
    anew(@"* a\n* b\n    * c\n\n* d\n", @"- a\n\n- b\n  - c\n\n- d\n");
    anew(@"3. a\n4. b\n   - x\n   - y\n5. c\n", @"3. a\n4. b\n   - x\n   - y\n5. c\n");
    anew(@"- [ ] todo\n- [x] done\n", @"- [ ] todo\n- [x] done\n");
    anew(@"- a\n\n  more\n\n  ```c\n  x = 1;\n  ```\n", @"- a\n\n  more\n\n  ```c\n  x = 1;\n  ```\n");
    anew(@"> a\n> b\n>\n> c\n", @"> a b\n>\n> c\n");
    anew(@"```c\nint a;\n\n  b\n```\n", @"```c\nint a;\n\n  b\n```\n");
    anew(@"    code\n\n    more\n", @"```\ncode\n\nmore\n```\n");
    anew(@"a  \nb\n", @"a\\\nb\n");
    anew(@"***\n", @"---\n");
    anew(@"<div>\n**x**\n</div>\n\ntext\n", @"<div>\n**x**\n</div>\n\ntext\n");
    anew(@"| a | b |\n|---|--:|\n| 1 | 2 |\n", @"| a | b |\n|---|--:|\n| 1 | 2 |\n");
    anew(@"see [x][1] and ![p](a%20b.png \"T\") <https://a.b/c_d_e> https://x.y/z_1\n\n[1]: http://e.f 'title'\n",
         @"see [x][1] and ![p](a%20b.png \"T\") <https://a.b/c_d_e> https://x.y/z_1\n\n[1]: http://e.f 'title'\n");
    anew(@"a <b>c</b> &amp; \\<b> \\*x\\* 2 * 3 snake_case [^1]\n\n[^1]: note\n    more\n",
         @"a <b>c</b> &amp; \\<b> \\*x\\* 2 * 3 snake_case [^1]\n\n[^1]: note\n    more\n");
    anew(@"---\ntitle: x\n---\n\n# A\n", @"---\ntitle: x\n---\n\n# A\n");
    anew(@"\\# not a heading\n\n1\\. not a list\n\n\\- nor this\n", @"\\# not a heading\n\n1\\. not a list\n\n\\- nor this\n");
    anew(@"*a **b** c* ~~d~~ `` ` `` **[l](u)**\n", @"*a **b** c* ~~d~~ `` ` `` **[l](u)**\n");
    anew(@"> - a list\n> - in a quote\n", @"> - a list\n> - in a quote\n");

    same(@"japanese", runs([WDMarkdown readInline:@"これは**「強調」**です。*斜体*と`コード`"]),
         @"[|これは][S|「強調」][|です。][E|斜体][|と][C|コード]");
    same(@"nested", runs([WDMarkdown readInline:@"***x** y* a_b_c _d_ **e"]), @"[SE|x][E| y][| a_b_c ][E|d][| **e]");
    same(@"triple", runs([WDMarkdown readInline:@"***x***"]), @"[SE|x]");

    /* only the edited block changes */
    NSMutableAttributedString *m = [WDMarkdown read:@"Title\n=====\n\n* one\n* two\n\n\nlast\nline\n"];
    NSUInteger at = [[m string] rangeOfString:@"last"].location;
    [m replaceCharactersInRange:NSMakeRange(at, 4) withString:@"LAST"];
    same(@"edit", [WDMarkdown write:m], @"Title\n=====\n\n* one\n* two\n\n\nLAST line\n");
    m = [WDMarkdown read:@"Title\n=====\n\n* one\n* two\n\n\nlast\nline\n"];
    at = [[m string] rangeOfString:@"two"].location;
    [m replaceCharactersInRange:NSMakeRange(at, 3) withString:@"2*"];
    same(@"edit list", [WDMarkdown write:m], @"Title\n=====\n\n- one\n- 2\\*\n\n\nlast\nline\n");

    m = [WDMarkdown read:@"1. a\n\n- [ ] b\n\n\ntext\n# H\n"];
    at = [[m string] rangeOfString:@"b"].location;
    [m replaceCharactersInRange:NSMakeRange(at, 1) withString:@"c"];
    at = [[m string] rangeOfString:@"H"].location;
    [m replaceCharactersInRange:NSMakeRange(at, 1) withString:@"I"];
    same(@"empty lines", [WDMarkdown write:m], @"1. a\n\n- [ ] c\n\n\ntext\n\n# I\n");

    /* spaces at the ends of strong text go out of the marks */
    NSMutableAttributedString *b = [[NSMutableAttributedString alloc] initWithString:@"a bold c"];
    [b addAttribute:WDStrongKey value:@YES range:NSMakeRange(1, 6)];
    same(@"spaces", [WDMarkdown write:b], @"a **bold** c\n");

    NSArray *al;
    NSArray *rows = WDTableRows(@"a|b\n:-:|--:\n1|2\\|3", &al);
    same(@"table", [[rows[1] componentsJoinedByString:@","] stringByAppendingFormat:@" %@ %@", al[0], al[1]], @"1,2|3 0 1");
    printf("%d checks, %d failures\n", checks, failures);
  }
  return failures != 0;
}
