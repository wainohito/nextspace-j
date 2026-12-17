/* 
   Project: ScanImage

   Author: Ondrej Florian,,,

   Created: 2024-04-03 22:31:47 +0200 by oflorian
   
   Application Controller
*/

#import "AppController.h"

@implementation AppController

+ (void) initialize {
  NSMutableDictionary *defaults = [NSMutableDictionary dictionary];
  
  [[NSUserDefaults standardUserDefaults] registerDefaults: defaults];
  [[NSUserDefaults standardUserDefaults] synchronize];
}

- (id) init {
  if ((self = [super init])) {
    listDevices = [[ListDevices alloc] init];
    scanImage = [[ScanImage alloc] init];
  }
  return self;
}

- (void) dealloc {
  RELEASE(listDevices);
  RELEASE(scanImage);
  [super dealloc];
}

- (void) awakeFromNib {
  [panel setFrameAutosaveName:@"main_browser"];
  [self __stopProcess];
}

- (void) applicationDidFinishLaunching: (NSNotification *)aNotif {
  NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
  [nc addObserver:self
         selector:@selector(didReceiveServiceNotification:)
             name:@"serviceStatusHasChanged"
           object:nil];

  [NSApp registerServicesMenuSendTypes:[NSArray arrayWithObjects:NSTIFFPboardType, NSFilenamesPboardType, nil]
                           returnTypes:[NSArray array]];

  // there are no preferences: remove the empty menu item
  {
    NSMenu *menu = [NSApp mainMenu];
    NSInteger i, j;
    for (i = 0; i < [menu numberOfItems]; i++) {
      NSMenu *sub = [[menu itemAtIndex:i] submenu];
      for (j = [sub numberOfItems] - 1; j >= 0; j--) {
        if ([[sub itemAtIndex:j] action] == @selector(showPrefPanel:)) {
          [sub removeItemAtIndex:j];
        }
      }
    }
  }

  //if([NSApp isScriptingSupported]) {
  //    [NSApp initializeApplicationScripting];
  //}
}

- (void) __startProcess {
  [scanButton setEnabled:NO];
  [progress setIndeterminate:YES];
  [progress startAnimation:self];
}

- (void) __stopProcess {
  [progress setDoubleValue:0.0];
  [progress stopAnimation:self];
  [progress setIndeterminate:NO];
  // the "default" device is used when nothing is selected
  [scanButton setEnabled:[deviceList selectedCell] != nil
                         || [[listDevices devices] count] == 0];
}

- (void) didReceiveServiceNotification:(NSNotification*) val {
  if ([val object] == listDevices) {
    [deviceList reloadColumn:0];

    if ([listDevices isRunning]) [self __startProcess];
    else [self __stopProcess];
  }
  else if ([val object] == scanImage) {
    NSString* fl = [scanImage outputFilename];
    BOOL running = [scanImage isRunning];

    if (running) [self __startProcess];
    else [self __stopProcess];

    if (running) return;

    if (fl) {
      NSImage* img = [[NSImage alloc] initWithContentsOfFile:fl];
      if (img) {
        [imagePreview setImage:img];
        [img release];
      }
      else {
        NSRunAlertPanel(_(@"Scan Image"),
                        _(@"The scanned image could not be read."),
                        _(@"OK"), nil, nil);
      }
    }
    else {
      NSString* err = [scanImage errorMessage];
      if ([err length] == 0) {
        err = _(@"The scanner did not return an image.");
      }
      NSRunAlertPanel(_(@"Scanning failed"), @"%@", _(@"OK"), nil, nil, err);
    }
  }
}

- (BOOL) applicationShouldTerminate: (id)sender {
  return YES;
}

- (void) applicationWillTerminate: (NSNotification *)aNotif {
}

- (BOOL) application: (NSApplication *)application
	    openFile: (NSString *)fileName {
  return NO;
}

- (id) validRequestorForSendType:(NSString *)st
                      returnType:(NSString *)rt {

  NSString* fl = [scanImage outputFilename];
  if ([st isEqualToString:NSFilenamesPboardType] && fl) {
    return self;
  }
  else {
    return nil;
  }
}

- (BOOL) writeSelectionToPasteboard:(NSPasteboard *)pb
                             types:(NSArray *)types {
  NSString* fl = [scanImage outputFilename];
  if ([types containsObject:NSFilenamesPboardType] && fl) {
    [pb declareTypes:[NSArray arrayWithObject:NSFilenamesPboardType] owner:nil];
    return [pb setPropertyList:[NSArray arrayWithObject:fl] forType:NSFilenamesPboardType];
  }
  else {
    return NO;
  }
}

- (void) browser:(NSBrowser*) brow willDisplayCell:(NSBrowserCell*) cell atRow:(NSInteger)row column:(NSInteger)col {
  id it = [[listDevices devices] objectAtIndex:row];

  [cell setRepresentedObject:it];
  [cell setLeaf:YES];
  [cell setStringValue:[it valueForKey:@"title"]];
}

- (NSInteger) browser:(NSBrowser*) brow numberOfRowsInColumn:(NSInteger) col {
  return [[listDevices devices] count];
}

- (IBAction) selectDevice:(id)sender {
  [scanButton setEnabled:YES];
}

- (IBAction) copy:(id)sender {
  NSImage* img = [imagePreview image];
  if (img) {
    NSPasteboard* pboard = [NSPasteboard generalPasteboard];
    [pboard declareTypes: [NSMutableArray arrayWithObject: NSTIFFPboardType] owner: nil];
    [pboard setData:[img TIFFRepresentation] forType:NSTIFFPboardType];
  }
}

- (IBAction) showPrefPanel:(id)sender {
}

- (IBAction) showScanPanel:(id)sender {
  [panel makeKeyAndOrderFront:sender];
}

- (IBAction) openImage:(id)sender {
  NSString* fl = [scanImage outputFilename];
  if (fl) {
    [[NSWorkspace sharedWorkspace] openFile: fl];
  }
}

- (IBAction) scanImage:(id)sender {
  NSString* dev = [[[deviceList selectedCell] representedObject] valueForKey:@"device"];
  if (!dev) {
    dev = @"default";
  }
  if ([scanImage isRunning]) {
    NSLog(@"scanning already");
    return;
  }

  NSInteger type = [[outputType selectedItem] tag];
  NSInteger res = [[outputRes selectedItem] tag];

  NSMutableArray* args = [NSMutableArray array];
  [args addObject:dev];

  // tag 0 is the default "Color" item
  if (type == 1) [args addObject:@"Gray"];
  else if (type == 3) [args addObject:@"Lineart"];
  else [args addObject:@"Color"];

  if (res == 0) res = 72;
  [args addObject:[NSString stringWithFormat:@"%ld", res]];

  [scanImage scanWithArguments:args];
}

- (IBAction) saveImage:(id)sender {
  NSString* fl = [scanImage outputFilename];
  NSImage* img = [imagePreview image];
  NSSavePanel* sp;
  NSData* data = nil;
  NSString* path;
  NSString* ext;

  if (!img) return;

  sp = [NSSavePanel savePanel];
  [sp setTitle:_(@"Save Image")];
  [sp setAllowedFileTypes:[NSArray arrayWithObjects:@"png", @"tiff", @"tif", nil]];
  if ([sp runModalForDirectory:NSHomeDirectory()
                          file:@"scan.png"] != NSOKButton) {
    return;
  }

  path = [sp filename];
  ext = [[path pathExtension] lowercaseString];

  if ([ext isEqualToString:@"tiff"] || [ext isEqualToString:@"tif"]) {
    if (fl) data = [NSData dataWithContentsOfFile:fl];
    if (!data) data = [img TIFFRepresentation];
  }
  else {
    NSBitmapImageRep* rep = [NSBitmapImageRep imageRepWithData:[img TIFFRepresentation]];
    data = [rep representationUsingType:NSPNGFileType
                             properties:[NSDictionary dictionary]];
  }

  if (!data || ![data writeToFile:path atomically:YES]) {
    NSRunAlertPanel(_(@"Save Image"), _(@"Could not save the image to %@."),
                    _(@"OK"), nil, nil, path);
  }
}

- (BOOL) validateMenuItem:(id <NSMenuItem>)item {
  if ([item action] == @selector(saveImage:) || [item action] == @selector(copy:)) {
    return ([imagePreview image] != nil);
  }
  return YES;
}

- (IBAction) refreshDevices:(id)sender {
  [listDevices start];
}

@end
