/*
 *  AppController.m
 */

#import <DesktopKit/NXTOpenPanel.h>
#import <DesktopKit/NXTAlert.h>
#import <DesktopKit/NXTSavePanel.h>

#import "AppController.h"
#import "ImageWindow.h"
#import "Inspector.h"
#import "PrefController.h"

@implementation AppController

+ (void)initialize
{
  NSMutableDictionary *defaults = [NSMutableDictionary dictionary];

  [[NSUserDefaults standardUserDefaults] registerDefaults:defaults];
  [[NSUserDefaults standardUserDefaults] synchronize];
}

- (id)init
{
  if ((self = [super init])) {
    imageWindows = [[NSMutableArray alloc] init];
  }
  return self;
}

- (void)dealloc
{
  RELEASE(imageWindows);

  [super dealloc];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notif
{
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender
{
  return YES;
}

- (void)applicationWillTerminate:(NSNotification *)notification
{
  [[NSUserDefaults standardUserDefaults] synchronize];
}

- (BOOL)application:(NSApplication *)application openFile:(NSString *)fileName
{
  [NSApp activateIgnoringOtherApps:YES];
  return [self openImageAtPath:fileName];
}

- (void)showPrefPanel:(id)sender
{
  if (preferences == nil) {
    preferences = [[PrefController alloc] init];
  }

  [preferences show];
}

- (void)showInspector:(id)sender
{
  if (inspector == nil) {
    inspector = [Inspector sharedInspector];
  }

  [inspector show];
}

//------------------------------------------------------------------------------

- (BOOL)openImageAtPath:(NSString *)path
{
  ImageWindow *win = [[ImageWindow alloc] initWithContentsOfFile:path];

  if (win) {
    [win setDelegate:self];
    [imageWindows addObject:win];
    return YES;
  }
  return NO;
}

// Image files in a folder (and its subfolders if "Open path recursively" is
// set in Preferences), sorted by path.
- (NSArray *)imageFilesInFolder:(NSString *)folder
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSArray *types = [NSImage imageFileTypes];
  BOOL recursive = [[[NSUserDefaults standardUserDefaults] objectForKey:@"OpenRec"]
      isEqualToString:@"YES"];
  NSMutableArray *files = [NSMutableArray array];
  NSArray *names;

  if (recursive) {
    names = [[fm enumeratorAtPath:folder] allObjects];
  } else {
    names = [fm directoryContentsAtPath:folder];
  }
  for (NSString *name in names) {
    NSString *path = [folder stringByAppendingPathComponent:name];
    BOOL isDir;

    if ([[name lastPathComponent] hasPrefix:@"."]) {
      continue;
    }
    if ([types containsObject:[[name pathExtension] lowercaseString]] &&
        [fm fileExistsAtPath:path isDirectory:&isDir] && !isDir) {
      [files addObject:path];
    }
  }
  return [files sortedArrayUsingSelector:@selector(compare:)];
}

- (void)openImage:(id)sender
{
  int result;
  NSArray *fileTypes = [NSImage imageFileTypes];
  NXTOpenPanel *openPanel = [NXTOpenPanel openPanel];
  NSString *pth = [[NSUserDefaults standardUserDefaults] objectForKey:@"OpenDir"];

  // A folder opens the images in it
  [openPanel setCanChooseDirectories:YES];
  [openPanel setAllowsMultipleSelection:NO];
  result = [openPanel runModalForDirectory:pth file:nil types:fileTypes];

  if (result == NSOKButton) {
    NSFileManager *fm = [NSFileManager defaultManager];

    [[NSUserDefaults standardUserDefaults] setObject:[openPanel directory] forKey:@"OpenDir"];

    for (NSString *path in [openPanel filenames]) {
      BOOL isDir = NO;
      NSArray *imageFiles;

      if ([fm fileExistsAtPath:path isDirectory:&isDir] && isDir) {
        imageFiles = [self imageFilesInFolder:path];
      } else {
        imageFiles = @[ path ];
      }
      for (NSString *imageFile in imageFiles) {
        if (![self openImageAtPath:imageFile]) {
          NXTRunAlertPanel(_(@"Error when opening file"), _(@"Couldn't open %@"), _(@"OK"), nil,
                           nil, imageFile);
        }
      }
    }
  }
}

// The file format follows the extension given (TIFF if none or unknown).
- (void)saveImageAs:(id)sender
{
  NXTSavePanel *savePanel = [NXTSavePanel new];
  NSWindow *keyWindow = [NSApp keyWindow];
  NSString *fileName;
  NSString *extension;
  NSBitmapImageFileType fileType;
  NSDictionary *properties = nil;

  if (savePanel == nil) {
    return;
  }
  [savePanel setTitle:_(@"Save Image As")];
  if ([savePanel runModal] != NSOKButton) {
    [savePanel release];
    return;
  }
  fileName = [savePanel filename];
  [savePanel release];
  if ([fileName length] == 0) {
    return;
  }

  extension = [[fileName pathExtension] lowercaseString];
  if ([extension isEqualToString:@"png"]) {
    fileType = NSPNGFileType;
  } else if ([extension isEqualToString:@"jpg"] || [extension isEqualToString:@"jpeg"]) {
    fileType = NSJPEGFileType;
    properties = @{NSImageCompressionFactor : @0.9};
  } else if ([extension isEqualToString:@"gif"]) {
    fileType = NSGIFFileType;
  } else if ([extension isEqualToString:@"tif"] || [extension isEqualToString:@"tiff"]) {
    fileType = NSTIFFFileType;
  } else {
    fileType = NSTIFFFileType;
    fileName = [fileName stringByAppendingPathExtension:@"tiff"];
  }

  for (ImageWindow *win in imageWindows) {
    if (win.window == keyWindow) {
      NSBitmapImageRep *imgRep =
          [NSBitmapImageRep imageRepWithData:[win.image TIFFRepresentation]];
      NSData *data = [imgRep representationUsingType:fileType properties:properties];

      if (data == nil || [data writeToFile:fileName atomically:YES] == NO) {
        NXTRunAlertPanel(_(@"Save Image As"), _(@"Couldn't save %@"), _(@"OK"), nil, nil,
                         fileName);
      }
      break;
    }
  }
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem
{
  if ([menuItem action] == @selector(zoomIn:) || [menuItem action] == @selector(zoomOut:)) {
    NSWindow *keyWindow = [NSApp keyWindow];
    for (ImageWindow *win in imageWindows) {
      if (win.window == keyWindow) return YES;
    }
    return NO;
  }
  return YES;
}

- (void)zoomIn:(id)sender
{
  NSWindow *keyWindow = [NSApp keyWindow];
  for (ImageWindow *win in imageWindows) {
    if (win.window == keyWindow) {
      [win zoomIn];
      return;
    }
  }
}

- (void)zoomOut:(id)sender
{
  NSWindow *keyWindow = [NSApp keyWindow];
  for (ImageWindow *win in imageWindows) {
    if (win.window == keyWindow) {
      [win zoomOut];
      return;
    }
  }
}

- (void)imageWindowWillClose:(id)sender
{
  if (sender) {
    [imageWindows removeObject:sender];
    AUTORELEASE(sender);
  }

  if (imageWindows.count == 0) {
    [inspector imageWindowDidBecomeActive:nil];
  }
}

- (void)servicesOpenFileOrDirectory:(NSPasteboard *)pb
                           userData:(NSString *)ud
                              error:(NSString **)msg
{
  // TODO : be able to deal with a real property list
  // i.e. to deal with the different the property lists types :
  // - a string
  // - an array of string (this is what we do at this time)
  // (what to do with dictionary or data ?)

  id fileNamesPl;
  int i, count;

  fileNamesPl = [pb propertyListForType:NSFilenamesPboardType];

  if ([fileNamesPl respondsToSelector:@selector(count)] == NO) {
    // we only deal with NSArray
    // we cannot do a test on the class because the class is NSDistantObject
    NSRunAlertPanel(@"Process service request", @"Unknown user data", @"OK", nil, nil, nil);
    return;
  }

  count = [fileNamesPl count];

  for (i = 0; i < count; i++) {
    NSFileManager *manager = [NSFileManager defaultManager];
    NSString *imageFile = [fileNamesPl objectAtIndex:i];

    if ([manager fileExistsAtPath:imageFile]) {
      if (![self application:NSApp openFile:imageFile]) {
        NSRunAlertPanel(@"Review service", @"Couldn't open %@", @"OK", nil, nil, imageFile);
      }
    } else {
      NSLog(@"Can't open %@", imageFile);
    }
  }
}

- (void)setDefaultSize:(id)sender
{
  NSWindow *mainWindow = [[NSApplication sharedApplication] mainWindow];

  if (mainWindow) {
    [mainWindow saveFrameUsingName:@"default ImagesWindow"];
  }
}

- (void)showInfoPanel:(id)sender
{
  if (!infoPanel) {
    if (![NSBundle loadNibNamed:@"InfoPanel" owner:self]) {
      NSLog(@"Failed to load InfoPanel.nib");
      return;
    }
    [infoPanel center];
  }
  [infoPanel makeKeyAndOrderFront:nil];
}

@end
