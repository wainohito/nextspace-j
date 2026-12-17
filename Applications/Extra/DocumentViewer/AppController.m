/* 
   Project: DocumentViewer

   Author: Ondrej Florian,,,

   Created: 2022-09-12 13:07:11 +0200 by oflorian
   
   Application Controller
*/

#import "AppController.h"
#import "PdfDocument.h"
#import "Preferences.h"
#ifdef DOCVIEWER_HTML
#import "HtmlDocument.h"
#import <WebKit/WebKit.h>
#endif

@implementation AppController

+ (void) initialize {
  NSMutableDictionary *defaults = [NSMutableDictionary dictionary];

  [defaults setObject:[NSNumber numberWithBool:YES] forKey:@"reuse_document_window"];
  
  [[NSUserDefaults standardUserDefaults] registerDefaults: defaults];
  [[NSUserDefaults standardUserDefaults] synchronize];
}

- (id) init {
  if ((self = [super init])) {
  }
  return self;
}

- (void) dealloc {
  [super dealloc];
}

- (void) awakeFromNib {
}

/* Localized gorms re-saved by gormtool lose the "NSRecentDocumentsMenu"
   name: find the "Open Recent" submenu and register it again. */
static NSMenu *findSubmenu(NSMenu *menu, NSString *title)
{
  for (NSMenuItem *item in [menu itemArray]) {
    if (![item hasSubmenu])
      continue;
    if ([[item title] isEqualToString:title])
      return [item submenu];
    NSMenu *found = findSubmenu([item submenu], title);
    if (found)
      return found;
  }
  return nil;
}

- (void) applicationDidFinishLaunching: (NSNotification *)aNotif {
  NSMenu *recent = findSubmenu([NSApp mainMenu], NSLocalizedString(@"Open Recent", @""));
  NSDocumentController *dc = [NSDocumentController sharedDocumentController];
  if (recent && [dc respondsToSelector:@selector(_setRecentDocumentsMenu:)]) {
    [dc performSelector:@selector(_setRecentDocumentsMenu:) withObject:recent];
  }
#ifdef DOCVIEWER_HTML
  WebPreferences* pref = [WebPreferences standardPreferences];	// all windows share this
  [pref setJavaScriptEnabled:NO];
  [pref setDefaultFontSize:12];
  [pref setUserStyleSheetEnabled:YES];
#endif
}

- (BOOL) applicationShouldTerminate: (id)sender {
  return YES;
}

- (void) applicationWillTerminate: (NSNotification *)aNotif {
}

/* Opens a PDF file in the frontmost document window when the
   "reuse_document_window" preference is set, in a new window otherwise.
   Returns nil if the file can't be read as PDF. */
- (Document*) pdfDocumentForFile:(NSString*) fileName {
  PdfDocument* doc = nil;
  BOOL reused = NO;
  PDFDocument* pdf = [PDFDocument documentFromFile:fileName];

  if (!pdf || ![pdf isOk] || [pdf errorCode] != 0 || [pdf countPages] < 1) {
    return nil;
  }

  if ([[NSUserDefaults standardUserDefaults] boolForKey:@"reuse_document_window"]) {
    id d = [[NSApp mainWindow] delegate];
    if (![d isKindOfClass:[PdfDocument class]]) {
      for (NSWindow* win in [NSApp orderedWindows]) {
        if ([win isVisible] && [[win delegate] isKindOfClass:[PdfDocument class]]) {
          d = [win delegate];
          break;
        }
      }
    }
    if ([d isKindOfClass:[PdfDocument class]]) {
      doc = d;
      reused = YES;
    }
  }

  if (!doc) doc = [[PdfDocument alloc] init];
  [doc loadFile:fileName];

  if ([doc pageCount] < 1) {
    if (!reused) [doc close];
    return nil;
  }
  return doc;
}

- (Document*) documentForFile:(NSString*) fileName {

  for (NSWindow* win in [NSApp windows]) {
    if ([[win delegate] isKindOfClass:[Document class]]) {
      Document* doc = (Document*) [win delegate];
      if ([[doc fileName] isEqualToString: fileName]) {
        [doc reload];
        return doc;
      }
    }
  }

  NSString* ext = [fileName pathExtension];
  if ([[ext lowercaseString] isEqualToString:@"pdf"]) {
    return [self pdfDocumentForFile:fileName];
  }
#ifdef DOCVIEWER_HTML
  else if ([ext isEqualToString:@"html"]) {
    HtmlDocument* doc = [[HtmlDocument alloc] init];
    [doc loadFile:fileName];

    return doc;
  }
#endif
  else {    
    NSString* ptype = [NSString stringWithFormat:@"NSFilenamesPboardType:%@", ext];
    NSData* fdata = [fileName dataUsingEncoding:NSUTF8StringEncoding];

    // try filter to PDF from fileName
    NSPasteboard* pboard = [NSPasteboard pasteboardByFilteringData:fdata ofType:ptype];
    NSData* data = [pboard dataForType:NSPDFPboardType];

    if (!data) {
      // try filter to PDF from data
      pboard = [NSPasteboard pasteboardByFilteringFile:fileName];
      data = [pboard dataForType:NSPDFPboardType];
    }

    if (data) {
      NSString* tfile = [NSString stringWithFormat:@"%@/temp.%lx.pdf", NSTemporaryDirectory(), [data hash]];
      [data writeToFile:tfile atomically:NO];

      return [self pdfDocumentForFile:tfile];
    }
    
#ifdef DOCVIEWER_HTML
    data = [pboard dataForType:NSHTMLPboardType];

    // try filter to HTML
    if (data) {
      NSString* tfile = [NSString stringWithFormat:@"%@/temp.%lx.html", NSTemporaryDirectory(), [data hash]];
      [data writeToFile:tfile atomically:NO];

      HtmlDocument* doc = [[HtmlDocument alloc] init];
      [doc loadFile:tfile];

      return doc;
    }
    else
#endif
    {
    }
  }

  return nil;
}

- (BOOL) application: (NSApplication *)application
            openFile: (NSString *)fileName {

  Document* doc = [self documentForFile:fileName];
  if (!doc) {
    NSRunAlertPanel(_(@"Open Document"),
                    _(@"Couldn't open %@.\nDocViewer can show PDF documents and files that can be converted to PDF."),
                    _(@"OK"), nil, nil, [fileName lastPathComponent]);
    return NO;
  }
  [doc showWindow];
  return YES;
}

- (void) openDocument:(id)sender {
  NSOpenPanel* panel = [NSOpenPanel openPanel];
  if ([panel runModal]) {
    [self application:NSApp openFile:[panel filename]];
  } 
}

- (void) showPrefPanel:(id)sender {
  Preferences* prefs = [Preferences sharedInstance];
  [[prefs panel] makeKeyAndOrderFront:sender]; 
}

@end
