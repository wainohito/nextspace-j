/*
  MLAccount.m
  Mail: the mail account, in the defaults (Mail domain, "Account");
  the password in a file of its own, readable by the user only.
*/

#import "MLAccount.h"
#include <sys/stat.h>

static NSString *libraryDirectory(void)
{
  NSString *lib = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) firstObject];
  NSString *dir = [lib stringByAppendingPathComponent:@"Mail"];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES
                                             attributes:@{NSFilePosixPermissions: @0700} error:NULL];
  return dir;
}

@implementation MLAccount

+ (MLAccount *) savedAccount
{
  NSDictionary *d = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"Account"];
  if (d == nil) return nil;
  MLAccount *a = [MLAccount new];
  a.fullName = [d objectForKey:@"FullName"] ?: @"";
  a.address = [d objectForKey:@"Address"] ?: @"";
  a.username = [d objectForKey:@"Username"] ?: a.address;
  a.imapHost = [d objectForKey:@"IMAPHost"] ?: @"";
  a.imapPort = (unsigned)[[d objectForKey:@"IMAPPort"] integerValue] ?: 993;
  a.imapSecurity = [[d objectForKey:@"IMAPSecurity"] integerValue];
  a.smtpHost = [d objectForKey:@"SMTPHost"] ?: @"";
  a.smtpPort = (unsigned)[[d objectForKey:@"SMTPPort"] integerValue] ?: 465;
  a.smtpSecurity = [[d objectForKey:@"SMTPSecurity"] integerValue];
  return a;
}

- (void) save
{
  NSDictionary *d = @{@"FullName": self.fullName ?: @"", @"Address": self.address ?: @"",
                      @"Username": self.username ?: @"", @"IMAPHost": self.imapHost ?: @"",
                      @"IMAPPort": @(self.imapPort), @"IMAPSecurity": @(self.imapSecurity),
                      @"SMTPHost": self.smtpHost ?: @"", @"SMTPPort": @(self.smtpPort),
                      @"SMTPSecurity": @(self.smtpSecurity)};
  [[NSUserDefaults standardUserDefaults] setObject:d forKey:@"Account"];
  [[NSUserDefaults standardUserDefaults] synchronize];
}

- (NSString *) passwordKey
{
  return [NSString stringWithFormat:@"%@@%@", self.username, self.imapHost];
}

- (NSString *) password
{
  NSString *file = [libraryDirectory() stringByAppendingPathComponent:@"Passwords.plist"];
  NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:file];
  return [d objectForKey:[self passwordKey]];
}

- (BOOL) setPassword: (NSString *)password
{
  NSString *file = [libraryDirectory() stringByAppendingPathComponent:@"Passwords.plist"];
  NSMutableDictionary *d = [NSMutableDictionary dictionaryWithContentsOfFile:file] ?: [NSMutableDictionary dictionary];
  NSData *data;

  if ([password length] > 0) [d setObject:password forKey:[self passwordKey]];
  else [d removeObjectForKey:[self passwordKey]];
  data = [NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListXMLFormat_v1_0
                                                   options:0 error:NULL];
  // made readable by the user only before the password is written in it
  if (![[NSFileManager defaultManager] fileExistsAtPath:file]) {
    [[NSFileManager defaultManager] createFileAtPath:file contents:[NSData data]
                                          attributes:@{NSFilePosixPermissions: @0600}];
  }
  chmod([file fileSystemRepresentation], 0600);
  return [data writeToFile:file atomically:NO];
}

- (void) setGmailDefaults
{
  self.imapHost = @"imap.gmail.com";
  self.imapPort = 993;
  self.imapSecurity = MLSecurityTLS;
  self.smtpHost = @"smtp.gmail.com";
  self.smtpPort = 465;
  self.smtpSecurity = MLSecurityTLS;
  if ([self.username length] == 0) self.username = self.address;
}

- (BOOL) isGmail
{
  return [[self.imapHost lowercaseString] hasSuffix:@"gmail.com"] ||
         [[self.imapHost lowercaseString] hasSuffix:@"googlemail.com"];
}

- (BOOL) isComplete
{
  return [self.address length] > 0 && [self.imapHost length] > 0 && [self.smtpHost length] > 0 &&
         [self.username length] > 0;
}

- (NSString *) cacheDirectory
{
  NSString *name = [NSString stringWithFormat:@"%@@%@", self.username, self.imapHost];
  name = [[name componentsSeparatedByString:@"/"] componentsJoinedByString:@"_"];
  NSString *dir = [[libraryDirectory() stringByAppendingPathComponent:@"Cache"]
                     stringByAppendingPathComponent:name];
  [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES
                                             attributes:@{NSFilePosixPermissions: @0700} error:NULL];
  return dir;
}

- (NSString *) fromLine
{
  if ([self.fullName length] == 0) return self.address;
  NSCharacterSet *special = [NSCharacterSet characterSetWithCharactersInString:@"()<>[]:;@\\,.\""];
  if ([self.fullName rangeOfCharacterFromSet:special].location != NSNotFound) {
    NSString *q = [[self.fullName componentsSeparatedByString:@"\""] componentsJoinedByString:@"'"];
    return [NSString stringWithFormat:@"\"%@\" <%@>", q, self.address];
  }
  return [NSString stringWithFormat:@"%@ <%@>", self.fullName, self.address];
}

@end
