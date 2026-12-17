/* -*- mode: objc -*- */
//
// Project: Workspace
//
// Copyright (C) 2014 Sergii Stoian
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//
// This application is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Library General Public License for more details.
//
// You should have received a copy of the GNU General Public
// License along with this library; if not, write to the Free
// Software Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111 USA.
//

#import <AppKit/AppKit.h>
#import <DesktopKit/DesktopKit.h>

#import <Processes/ProcessManager.h>

#import "FileAttributesInspector.h"
#import "WMPopUp.h"
#import "WMPermissions.h"

#import <sys/types.h>
#import <grp.h>
#import <pwd.h>
#import <unistd.h>
#import <sys/stat.h>
#import <errno.h>
#import <string.h>

//#ifdef Linux
//#import <sys/capability.h>
//#endif

@interface FileAttributesInspector (Private)

// size
- (NSString *)_stringFromSize:(unsigned long long)filesize;
- (NSString *)_sizeOfSelection;
- (void)_updateSize;

// find all user accounts on this machine
- (void)locateUsers;
// find all groups on this machine + mark all that we're a member of
- (void)locateGroups;

- (void)updateOwner;
- (void)updateGroup;

@end

@implementation FileAttributesInspector (Private)

- (NSString *)_stringFromSize:(unsigned long long)filesize
{
  if (filesize < 5 * 1024)
    return [NSString stringWithFormat:_(@"%u Bytes"), (unsigned int)filesize];
  else if (filesize < 1024 * 1024)
    return [NSString stringWithFormat:_(@"%.2f KB"), (CGFloat)filesize / 1024];
  else if (filesize < ((unsigned long long)1024 * 1024 * 1024))
    return [NSString stringWithFormat:_(@"%.2f MB"), (CGFloat)filesize / (1024 * 1024)];
  else
    return [NSString stringWithFormat:_(@"%.3f GB"), (CGFloat)filesize / (1024 * 1024 * 1024)];
}

- (NSString *)_sizeOfSelection
{
  int i;
  NSMutableArray *pathArray = [NSMutableArray new];
  NSDirectoryEnumerator *de;
  NSDictionary *fattrs;
  NSFileManager *fm = [NSFileManager defaultManager];
  unsigned long long totalSize = 0;

  for (i = 0; i < [files count]; i++) {
    [pathArray addObject:[path stringByAppendingPathComponent:[files objectAtIndex:i]]];
  }

  for (NSString *file in pathArray) {
    fattrs = [fm fileAttributesAtPath:file traverseLink:NO];
    if ([[fattrs fileType] isEqualToString:NSFileTypeDirectory]) {
      // Directories
      de = [fm enumeratorAtPath:file];
      while ([de nextObject] != nil && (fattrs = [de fileAttributes]) != nil) {
        totalSize += [fattrs fileSize];
      }
    } else {
      totalSize += [fattrs fileSize];
    }
  }

  return [self _stringFromSize:totalSize];
}

// 'Size:' field and 'Compute Size' button.
// If one or many files selected - size of selection displayed in field,
// button disabled.
// If any directory selected - empty field and enable button.
- (void)_updateSize
{
  NSDictionary *fattrs;
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *fPath;
  int i;
  BOOL computeSize = YES;

  for (i = 0; i < [files count]; i++) {
    fPath = [path stringByAppendingPathComponent:[files objectAtIndex:i]];
    fattrs = [fm fileAttributesAtPath:fPath traverseLink:NO];
    if ([[fattrs fileType] isEqualToString:NSFileTypeDirectory] &&
        [fm isReadableFileAtPath:fPath]) {
      computeSize = NO;
      break;
    }
  }

  if (computeSize)  // only files was selected
  {
    [fileSizeField setStringValue:[self _sizeOfSelection]];
    [computeSizeBtn setImage:computeSizeBtnAlternateImage];
    [computeSizeBtn setEnabled:NO];
  } else {
    [fileSizeField setStringValue:nil];
    [computeSizeBtn setImage:computeSizeBtnImage];
    [computeSizeBtn setEnabled:YES];
  }
}

// Sizer:BGOperation notification selector.
- (void)_showSizeOfSelection:(NSNotification *)notif
{
  NSDictionary *info = [notif userInfo];
  unsigned long long size;

  [[NSNotificationCenter defaultCenter] removeObserver:self
                                                  name:WMSizerGotNumbersNotification
                                                object:[notif object]];

  [[notif object] release];

  if (info) {
    size = [[info objectForKey:@"Size"] unsignedLongLongValue];
    // NSDebugLLog(@"Inspector", @"Inspector: got size: %llu", size);
    [fileSizeField setStringValue:[self _stringFromSize:size]];
  } else {
    [fileSizeField setStringValue:@""];
  }

  sizer = nil;

  [fileSizeField setTextColor:[NSColor blackColor]];
  [computeSizeBtn setImage:computeSizeBtnImage];
  [computeSizeBtn setEnabled:YES];
}

- (void)locateUsers
{
  struct passwd *pwd;
  NSMutableDictionary *usrs = [NSMutableDictionary dictionary];

  while ((pwd = getpwent()) != NULL) {
    [usrs setObject:[NSNumber numberWithInt:pwd->pw_uid]
             forKey:[NSString stringWithCString:pwd->pw_name]];
  }

  users = [usrs copy];
}

- (void)locateGroups
{
  NSString *userName = NSUserName();
  struct group *groupEntry;
  NSMutableDictionary *allGrs = [NSMutableDictionary dictionary];
  NSMutableDictionary *myGrs = [NSMutableDictionary dictionary];

  while ((groupEntry = getgrent()) != NULL) {
    char *member;
    unsigned i;
    NSNumber *gid = [NSNumber numberWithInt:groupEntry->gr_gid];
    NSString *gname = [NSString stringWithCString:groupEntry->gr_name];

    [allGrs setObject:gid forKey:gname];

    for (i = 0; (member = groupEntry->gr_mem[i]) != NULL; i++) {
      if ([userName isEqualToString:[NSString stringWithCString:member]]) {
        [myGrs setObject:gid forKey:gname];
        break;
      }
    }
  }

  // add our own group
  groupEntry = getgrgid(getegid());
  [myGrs setObject:[NSNumber numberWithInt:groupEntry->gr_gid]
            forKey:[NSString stringWithCString:groupEntry->gr_name]];

  if (geteuid() == 0)
    ASSIGN(groups, allGrs);
  else
    ASSIGN(groups, myGrs);
}

- (void)updateOwner
{
  NSArray *sortedUsers = nil;
  NSString *selectedTitle = nil;
  NSString *f;
  NSString *fp;
  NSDictionary *fattrs;
  NSEnumerator *e;
  NSFileManager *fm = [NSFileManager defaultManager];
  BOOL enableBtn = NO;

  [fileOwnerBtn removeAllItems];

  // We're root: fill popup with users and define button state to YES
  if (geteuid() == 0) {
    if (users == nil) {
      [self locateUsers];
    }

    sortedUsers = [[users allKeys] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
    [fileOwnerBtn addItemsWithTitles:sortedUsers];
    enableBtn = YES;
  }

  // Define selected title in popup
  if ([files count] > 1) {
    e = [files objectEnumerator];
    while ((f = [e nextObject]) != nil) {
      fp = [path stringByAppendingPathComponent:f];
      fattrs = [fm fileAttributesAtPath:fp traverseLink:NO];
      if (selectedTitle == nil) {
        selectedTitle = [fattrs fileOwnerAccountName];
      }

      // owner of one of the file differs: get out of 'while'
      if (![selectedTitle isEqualToString:[fattrs fileOwnerAccountName]]) {
        selectedTitle = @"---";
        break;
      }
    }
  } else {
    fp = [path stringByAppendingPathComponent:[files objectAtIndex:0]];
    fattrs = [fm fileAttributesAtPath:fp traverseLink:NO];
    selectedTitle = [fattrs fileOwnerAccountName];
  }

  [fileOwnerBtn setEnabled:enableBtn];
  [fileOwnerBtn addItemWithTitle:selectedTitle];
  [fileOwnerBtn selectItemWithTitle:selectedTitle];
}

- (void)updateGroup
{
  NSArray *sortedGroups = nil;
  NSString *selectedTitle = nil;

  NSString *f;
  NSString *fp;
  NSDictionary *fattrs;
  NSEnumerator *e;
  NSFileManager *fm = [NSFileManager defaultManager];
  BOOL enableBtn = NO;

  [fileGroupBtn removeAllItems];

  // Fill popup with groups
  if (groups == nil) {
    [self locateGroups];
  }
  sortedGroups = [[groups allKeys] sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
  [fileGroupBtn addItemsWithTitles:sortedGroups];

  if (geteuid() == 0) {
    [fileGroupBtn setEnabled:YES];
  }

  // Define selected title in popup
  if ([files count] > 1) {
    e = [files objectEnumerator];
    while ((f = [e nextObject]) != nil) {
      fp = [path stringByAppendingPathComponent:f];
      fattrs = [fm fileAttributesAtPath:fp traverseLink:NO];
      if (selectedTitle == nil) {
        selectedTitle = [fattrs fileGroupOwnerAccountName];
        enableBtn = [[fattrs fileOwnerAccountName] isEqual:NSUserName()];
      }
      if (enableBtn == YES) {
        enableBtn = [[fattrs fileOwnerAccountName] isEqual:NSUserName()];
      }

      // group of one of the file differs: get out of 'while'
      if (![selectedTitle isEqualToString:[fattrs fileGroupOwnerAccountName]]) {
        selectedTitle = @"---";
        break;
      }
    }
  } else {
    fp = [path stringByAppendingPathComponent:[files objectAtIndex:0]];
    fattrs = [fm fileAttributesAtPath:fp traverseLink:NO];

    enableBtn = [[fattrs fileOwnerAccountName] isEqual:NSUserName()];

    selectedTitle = [fattrs fileGroupOwnerAccountName];
  }

  [fileGroupBtn setEnabled:enableBtn];
  [fileGroupBtn addItemWithTitle:selectedTitle];
  [fileGroupBtn selectItemWithTitle:selectedTitle];
}

@end

@implementation FileAttributesInspector

static id attributesInspector = nil;

+ new
{
  if (attributesInspector == nil) {
    self = attributesInspector = [super new];

    [NSPopUpButton setCellClass:[PopUpListCell class]];

    if (![NSBundle loadNibNamed:@"FileAttributesInspector" owner:attributesInspector]) {
      attributesInspector = nil;
    }
  }

  return attributesInspector;
}

// Localized labels may be wider than the English ones the gorm was laid out
// for. Right aligned labels of the left column ("Link To:", "Group:"...) are
// widened (and the controls next to them are moved right); column titles of
// the permissions matrix ("Owner", "Group", "Other") get a smaller font.
static void fitLeftLabels(NSView *view)
{
  NSMutableArray *labels = [NSMutableArray array];
  CGFloat right = 0, need = 0;

  for (NSView *v in [view subviews]) {
    if ([v isKindOfClass:[NSTextField class]] && ![(NSTextField *)v isEditable] &&
        ![(NSTextField *)v isBezeled] && [(NSTextField *)v alignment] == NSRightTextAlignment &&
        NSMinX([v frame]) < 10) {
      [labels addObject:v];
      right = MAX(right, NSMaxX([v frame]));
      need = MAX(need, ceil([[(NSTextField *)v cell] cellSize].width) + 1);
    }
  }
  if ([labels count] == 0 || need <= right) {
    return;
  }
  for (NSView *v in labels) {
    NSRect f = [v frame];
    f.origin.x = 0;
    f.size.width = need;
    [v setFrame:f];
  }
  for (NSView *v in [view subviews]) {
    NSRect f = [v frame];
    if ([labels containsObject:v] || NSMinX(f) < right - 4 || NSMinX(f) >= need + 3) {
      continue;
    }
    f.size.width -= need + 3 - NSMinX(f);
    f.origin.x = need + 3;
    [v setFrame:f];
  }
}

static void fitColumnTitles(NSView *view, CGFloat slot)
{
  NSMutableArray *titles = [NSMutableArray array];
  CGFloat need = 0;
  NSFont *font = nil;

  for (NSView *v in [view subviews]) {
    if ([v isKindOfClass:[NSTextField class]] && ![(NSTextField *)v isEditable] &&
        [(NSTextField *)v alignment] == NSCenterTextAlignment) {
      [titles addObject:v];
      need = MAX(need, ceil([[(NSTextField *)v cell] cellSize].width));
      font = [(NSTextField *)v font];
    }
  }
  if (font == nil || need <= slot - 2) {
    return;
  }
  font = [NSFont fontWithName:[font fontName]
                         size:floor([font pointSize] * (slot - 2) / need)];
  for (NSTextField *t in titles) {
    NSRect f = [t frame];
    [t setFont:font];
    f.origin.x = NSMidX(f) - slot / 2;
    f.size.width = slot;
    [t setFrame:f];
  }
}

- (void)awakeFromNib
{
  NSDebugLLog(@"Ispector", @"[FileAttributesInspector] awakeFromNib");

  fitLeftLabels([fileGroupBtn superview]);
  fitColumnTitles([permissionsView superview], 42);

  [linkToField setTextColor:[NSColor darkGrayColor]];

  [fileOwnerBtn setCell:[PopUpListCell new]];
  [fileOwnerBtn setTarget:self];
  [fileOwnerBtn setAction:@selector(changeOwner:)];

  [fileGroupBtn setCell:[PopUpListCell new]];
  [fileGroupBtn setTarget:self];
  [fileGroupBtn setAction:@selector(changeGroup:)];

  [permissionsView setDisplaysExecute:YES];
  [permissionsView setTarget:self];
  [permissionsView setAction:@selector(changePerms:)];

  ASSIGN(computeSizeBtnImage, [computeSizeBtn image]);
  ASSIGN(computeSizeBtnAlternateImage, [computeSizeBtn alternateImage]);

  [dateView setYearVisible:YES];

  sizer = nil;

  NSDebugLLog(@"Ispector", @"[FileAttributesInspector] awakeFromNib END");
}

- (void)dealloc
{
  NSDebugLLog(@"Inspector", @"FileAttributesInspector: dealloc");

  TEST_RELEASE(path);
  TEST_RELEASE(files);

  TEST_RELEASE(users);
  TEST_RELEASE(groups);

  TEST_RELEASE(user);
  TEST_RELEASE(group);

  TEST_RELEASE(view);

  [super dealloc];
}

// --- Actions ---

- (void)changeOwner:sender
{
  ASSIGN(user, [sender titleOfSelectedItem]);
  [super touch:self];
}

- (void)changeGroup:sender
{
  ASSIGN(group, [sender titleOfSelectedItem]);
  [super touch:self];
}

- (void)computeSize:sender
{
  [fileSizeField setTextColor:[NSColor darkGrayColor]];
  [fileSizeField setStringValue:_(@"Computing...")];
  [computeSizeBtn setImage:computeSizeBtnAlternateImage];
  [computeSizeBtn setEnabled:NO];

  sizer = [[Sizer alloc] initWithOperationType:SizeOperation
                                     sourceDir:path
                                     targetDir:nil
                                         files:files
                                       manager:[ProcessManager shared]];

  [[NSNotificationCenter defaultCenter] addObserver:self
                                           selector:@selector(_showSizeOfSelection:)
                                               name:WMSizerGotNumbersNotification
                                             object:sizer];
}

- (void)changePerms:sender
{
  mode = [permissionsView mode];
  [super touch:self];
}

// --- Overridings and bundle.registry ---

// FIXME
- (BOOL)isLocalFile
{
  NSString *defaultAppName;
  NSString *fileType;
  NSString *fp;
  NSString *selectedPath = nil;
  NSArray *selectedFiles = nil;

  [self getSelectedPath:&selectedPath andFiles:&selectedFiles];

  fp = [selectedPath stringByAppendingPathComponent:[selectedFiles objectAtIndex:0]];
  [[NSApp delegate] getInfoForFile:fp application:&defaultAppName type:&fileType];

  if ([fileType isEqualToString:NSFilesystemFileType]) {
    return NO;
  }

  return YES;
}

- (void)ok:sender
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSMutableDictionary *fattrs;
  int uid, gid;
  NSEnumerator *e = [files objectEnumerator];
  NSString *file, *fp;
  unsigned noChangeMask = [permissionsView noChangeMask];
  // Bits the user changed: toggled bits that were the same in all files and
  // "-" bits (differing among files) that were clicked.
  unsigned changedBits =
      (((mode ^ oldMode) & ~oldNoChangeMask) | (oldNoChangeMask & ~noChangeMask)) & 0777;

  NSDebugLLog(@"Ispector", @"FileAttributesInspector: ok:%@ %@", [sender className], path);

  // Get UID and GID to apply
  if (user)
    uid = [[users objectForKey:user] intValue];
  else
    uid = -1;

  if (group)
    gid = [[groups objectForKey:group] intValue];
  else
    gid = -1;

  // Apply changes to file
  while ((file = [e nextObject]) != nil) {
    fp = [path stringByAppendingPathComponent:file];

    // Permissions changed
    if (changedBits != 0) {
      unsigned newMode = mode;

      if ([files count] > 1) {
        // Apply only the changed bits, keep the other bits of each file
        NSDictionary *attrs = [fm fileAttributesAtPath:fp traverseLink:NO];
        unsigned fileMode = [attrs filePosixPermissions];

        if ([[attrs fileType] isEqualToString:NSFileTypeSymbolicLink]) {
          continue;  // chmod would change the link target
        }
        newMode = (fileMode & ~changedBits) | (mode & changedBits);
        if (newMode == fileMode) {
          newMode = (unsigned)-1;
        }
      }
      if (newMode != (unsigned)-1) {
        fattrs = [[NSMutableDictionary alloc] init];
        [fattrs setObject:[NSNumber numberWithInt:newMode] forKey:NSFilePosixPermissions];
        if ([fm changeFileAttributes:fattrs atPath:fp] == NO) {
          NXTRunAlertPanel(_(@"Workspace Inspector"), _(@"Couldn't change permissions for \n%@."),
                           nil, nil, nil, fp);
        }
        RELEASE(fattrs);
      }
    }

    // Owner and group: change only if differ (chown to the same owner of
    // other user's file would fail)
    {
      struct stat st;
      int fuid = uid, fgid = gid;

      if (stat([fp fileSystemRepresentation], &st) == 0) {
        if (fuid == (int)st.st_uid) fuid = -1;
        if (fgid == (int)st.st_gid) fgid = -1;
      }
      if ((fuid != -1 || fgid != -1) && chown([fp fileSystemRepresentation], fuid, fgid) != 0) {
        NSString *reason = [NSString stringWithCString:strerror(errno)];
        NXTRunAlertPanel(_(@"Workspace Inspector"),
                         _(@"Couldn't change owner or group for \n%@:\n%@"), nil, nil, nil, fp,
                         reason);
      }
    }
  }

  // What is shown is what the files have now
  oldMode = mode;
  oldNoChangeMask = [permissionsView noChangeMask];

  [super revert:self];
}

- revert:sender
{
  NSCalendarDate *modDate;
  NSDictionary *fattrs;
  NSFileManager *fm = [NSFileManager defaultManager];
  NSString *selectedPath = nil;
  NSArray *selectedFiles = nil;
  NSString *fp;

  if (sizer) {
    [sizer stop:self];
  }
  [self getSelectedPath:&selectedPath andFiles:&selectedFiles];

  if (sender != [self revertButton] && [path isEqualToString:selectedPath] &&
      [files isEqualToArray:selectedFiles]) {
    return self;
  }

  // NSDebugLLog(@"Inspector", @"FAI revert: %@ %@", selectedPath, selectedFiles);

  ASSIGN(path, selectedPath);
  ASSIGN(files, selectedFiles);

  // Link To: initial value
  [linkToField setText:@""];

  // Size:
  [self _updateSize];

  // Ownership
  DESTROY(user);
  DESTROY(group);
  [self updateOwner];
  [self updateGroup];

  fp = [path stringByAppendingPathComponent:[files objectAtIndex:0]];
  fattrs = [fm fileAttributesAtPath:fp traverseLink:NO];
  if ([files count] == 1) {
    // Link To: (NSTextView)
    if ([[fattrs fileType] isEqualToString:NSFileTypeSymbolicLink]) {
      [linkToField setText:[fm pathContentOfSymbolicLinkAtPath:fp]];
    }

    // Permissions
    modeChanged = NO;
    oldMode = mode = [fattrs filePosixPermissions];
    oldNoChangeMask = 0;
    [permissionsView setMode:mode];
    [permissionsView setNoChangeMask:0000];
    if (![[fattrs fileOwnerAccountName] isEqualToString:NSUserName()] && geteuid() != 0)
      [permissionsView setEditable:NO];
    else
      [permissionsView setEditable:YES];

    // Date
    modDate = [[fattrs fileModificationDate] dateWithCalendarFormat:nil
                                                           timeZone:[NSTimeZone localTimeZone]];
    [dateView setCalendarDate:modDate];
  } else {
    unsigned long mask = 0, m, om;
    NSEnumerator *e = [files objectEnumerator];
    NSString *file, *fp;
    NSTimeZone *tz;

    // First file permission will be XOR'ed with other files' permissions
    fp = [path stringByAppendingPathComponent:[e nextObject]];
    fattrs = [fm fileAttributesAtPath:fp traverseLink:NO];
    om = [fattrs filePosixPermissions];
    while ((file = [e nextObject]) != nil) {
      fp = [path stringByAppendingPathComponent:file];
      fattrs = [fm fileAttributesAtPath:fp traverseLink:NO];
      m = [fattrs filePosixPermissions];

      // XOR 2 files' permissions - non-equal bits return '1'
      // OR result with 'mask' bits - '1' bits in mask remains '1'
      mask = mask | (om ^ m);
      om = m;
    }

    // Display permissions: "-" for bits that differ among the files. A click
    // sets such a bit to the same value in all files; only the bits the user
    // changed are applied (see -ok:).
    modeChanged = NO;
    oldMode = mode = m;  // last file permissions in selection
    oldNoChangeMask = mask;
    [permissionsView setNoChangeMask:mask];
    [permissionsView setMode:m];
    {
      BOOL editable = YES;

      if (geteuid() != 0) {
        for (NSString *name in files) {
          NSDictionary *attrs =
              [fm fileAttributesAtPath:[path stringByAppendingPathComponent:name] traverseLink:NO];
          if (![[attrs fileOwnerAccountName] isEqualToString:NSUserName()]) {
            editable = NO;
            break;
          }
        }
      }
      [permissionsView setEditable:editable];
    }

    // Date
    tz = [NSTimeZone timeZoneForSecondsFromGMT:0];
    [dateView setCalendarDate:[[NSDate dateWithTimeIntervalSince1970:0] dateWithCalendarFormat:nil
                                                                                      timeZone:tz]];
  }

  // Buttons and window edited state
  [super revert:self];

  // NSDebugLLog(@"Inspector", @"File Attributes Inspector: revert END!");
  return self;
}

@end
