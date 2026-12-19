/*
 *  Dictionary Reader - A Dict client for GNUstep
 *  Copyright (C) 2006 Guenther Noack
 *
 *  This program is free software; you can redistribute it and/or modify
 *  it under the terms of the GNU General Public License version 2 as
 *  published by the Free Software Foundation.
 *
 *  This program is distributed in the hope that it will be useful,
 *  but WITHOUT ANY WARRANTY; without even the implied warranty of
 *  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *  GNU General Public License for more details.
 *
 *  You should have received a copy of the GNU General Public License
 *  along with this program; if not, write to the Free Software
 *  Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA
 */

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#import "AppController.h"
#import "GNUstep.h"

#import "DictConnection.h"
#import "LocalDictionary.h"
#import "NSString+Clickable.h"
#import "Preferences.h"

NSDictionary* bigHeadlineAttributes;
NSDictionary* headlineAttributes;
NSDictionary* normalAttributes;


@implementation AppController (HistoryManagerDelegate)

-(BOOL) historyManager: (HistoryManager*) aHistoryManager
	 needsBrowseTo: (id) aLocation {
  if ([[aLocation class] isSubclassOfClass: [NSString class]]) {
    [self defineWord: (NSString*) aLocation];
  }
  
  return YES;
}

@end

@implementation AppController (DefinitionWriter)

-(void) beginWriting
{
  // TODO: For multithreaded dictionary entry fetching, lock access here!
}

-(void) endWriting
{
  // TODO: For multithreaded dictionary entry fetching, unlock access here!
}

-(void) clearResults
{
  [searchStatusField setStringValue:@""];
  NSAttributedString* emptyAttrStr = [[NSAttributedString alloc] init];
  [[searchResultView textStorage] setAttributedString: emptyAttrStr];
  [emptyAttrStr release];
}

// NEXTSPACE-J: characters the usual (CJK) fonts lack: IPA, spacing
// modifier letters, combining marks, phonetic extensions
static BOOL isPhonetic(unichar c)
{
  return (c >= 0x0250 && c <= 0x036F) || (c >= 0x1D00 && c <= 0x1DBF);
}

-(void) writeString: (NSString*) aString
        attributes: (NSDictionary*) attributes
{
  NSMutableAttributedString* attrStr =
    [[NSMutableAttributedString alloc]
      initWithString: aString
      attributes: attributes];
  NSUInteger len = [aString length];
  NSUInteger i = 0;

  // GNUstep doesn't fall back to another font for a missing character:
  // show pronunciations (/ˈæp.əl/) in DejaVu Sans Mono, which has them
  while (i < len) {
    if (isPhonetic([aString characterAtIndex: i])) {
      NSUInteger start = i;
      NSFont* font = [attributes objectForKey: NSFontAttributeName];
      NSFont* ipa = [NSFont fontWithName: @"DejaVuSansMono"
                                    size: font ? [font pointSize] : 10];
      while (i < len && isPhonetic([aString characterAtIndex: i])) {
        i++;
      }
      if (ipa != nil) {
        [attrStr addAttribute: NSFontAttributeName value: ipa
                        range: NSMakeRange(start, i - start)];
      }
    } else {
      i++;
    }
  }
  [[searchResultView textStorage] appendAttributedString: attrStr];
  [attrStr release];
  
  // Tell the search result view to scroll to the top,
  // select nothing and redraw
  [searchResultView scrollRangeToVisible: NSMakeRange(0.0,0.0)];
  [searchResultView setSelectedRange: NSMakeRange(0.0,0.0)];
  [searchResultView setNeedsDisplay: YES];
}

-(void) writeBigHeadline: (NSString*) aString {
  [self writeString: [NSString stringWithFormat: @"\n%@\n", aString]
	attributes: bigHeadlineAttributes];
}

-(void) writeHeadline: (NSString*) aString {
  [self writeString: [NSString stringWithFormat: @"\n%@\n\n", aString]
	attributes: headlineAttributes];
}

-(void) writeEnd {
  [searchStatusField setStringValue:@""];
}

-(void) writeLine: (NSString*) aString {
  // the index of the next character to write
  unsigned index = 0;
  unsigned strLength = [aString length];
  
  // YES if and only if we are inside a link
  BOOL inLink = NO;
  
  unsigned nextBracketIdx;
  
  while (index < strLength) {
    if (inLink == YES) {
      nextBracketIdx = [aString firstIndexOf: (unichar)'}'
				fromIndex: index];
      
      if (nextBracketIdx == -1) {
	// treat as if the next bracket started right after the
	// last character in the string
	nextBracketIdx = strLength;
	
	// FIXME: Handle multiline links, too!
	NSLog(@"multiline link detected!");
      }
      
      // crop text out of the input string
      NSString* linkContent =
	[aString substringWithRange: NSMakeRange(index, nextBracketIdx-index)];
      
      // next index is right after the found bracket
      index = nextBracketIdx + 1;
      
      // we're not in the link any more
      inLink = NO;
      
      // write link!
      [self writeString: linkContent
	    link: linkContent];
      
    } else { // inLink == FALSE
      nextBracketIdx = [aString firstIndexOf: (unichar)'{'
				fromIndex: index];
      
      if (nextBracketIdx == -1) {
	// treat as if the next bracket was right after the
	// last character in the string
	nextBracketIdx = strLength;
      }
      
      // crop text
      NSString* text =
	[aString substringWithRange: NSMakeRange(index, nextBracketIdx-index)];
      
      // proceed right after the bracket
      index = nextBracketIdx + 1;
      
      // now we're in a link
      inLink = YES;
      
      // write text!
      [self writeString: text
	    attributes: normalAttributes];
      
    } // end if(inLink)
    
  } // end while(index < strLength)
  
  
  // after everything is done, write a newline!
  [self writeString: @"\n"
	attributes: normalAttributes];
  
}

-(void) writeString: (NSString*) aString
	       link: (id) aClickable
{
  // fall back to 'no link'
  NSDictionary* attributes = normalAttributes;
  
  // if it's a valid link, use special attributes!
  if ([aClickable respondsToSelector: @selector(click)]) {
    attributes =
      [NSDictionary dictionaryWithObjectsAndKeys:
		      // the link itself
		      aClickable, NSLinkAttributeName,
		    
		    // font
		    [NSFont userFixedPitchFontOfSize: 10], NSFontAttributeName,
		    
		    // underlining
		    [NSNumber numberWithInt: NSSingleUnderlineStyle],
		    NSUnderlineStyleAttributeName,
		    
		    // color
		    [NSColor blueColor],
		    NSForegroundColorAttributeName,
		    nil];
  }
  
  // write
  [self writeString: aString
	attributes: attributes];
}

@end // AppController (DefinitionWriter)




// FIXME: Just for clean programming style: dealloc is missing,
//        but I think it's not needed.

@implementation AppController

-(id)init
{
  if (self = [super init]) {
      
    // create history manager
    historyManager = [[HistoryManager alloc] init];
    [historyManager setDelegate: self];
  }
  
  
  // create fonts
  if (bigHeadlineAttributes == nil) {
    bigHeadlineAttributes = 
      [[NSDictionary alloc]
	  initWithObjectsAndKeys:
	  [NSFont titleBarFontOfSize: 16], NSFontAttributeName,
	nil
       ];
  }
  
  if (headlineAttributes == nil) {
    headlineAttributes = 
      [[NSDictionary alloc]
	initWithObjectsAndKeys:
	  [NSFont boldSystemFontOfSize: 12], NSFontAttributeName,
	nil
       ];
  }
  
  if (normalAttributes == nil) {
    normalAttributes = 
      [[NSDictionary alloc]
	initWithObjectsAndKeys:
	  [NSFont userFixedPitchFontOfSize: 10], NSFontAttributeName,
	nil
       ];
  }

  // Notifications --------------
  NSNotificationCenter* defaultCenter = [NSNotificationCenter defaultCenter];
  
  // Register in the default notification center to receive link clicked events
  [defaultCenter
    addObserver: self
    selector: @selector(clickSearchNotification:)
    name: WordClickedNotificationType
    object: nil];
  
  return self;
}

-(void) awakeFromNib {
  [dictionaryContentWindow setFrameUsingName:@"main_window"];
  [dictionaryContentWindow setFrameAutosaveName:@"main_window"];

  // NEXTSPACE-J: the dictionary pop-up chooses which dictionaries are
  // searched: "All Active Dictionaries" or one of them.
  [dictionaryPopUp setTarget: self];
  [dictionaryPopUp setAction: @selector(dictionarySelected:)];
  [[NSNotificationCenter defaultCenter]
    addObserver: self
       selector: @selector(dictionariesChanged:)
	   name: DRActiveDictsChangedNotification
	 object: nil];
}

// ---- The dictionary pop-up (NEXTSPACE-J)

-(void) dictionariesChanged: (NSNotification*)aNotification
{
  [self updateDictionaryPopUp];
}

-(void) updateDictionaryPopUp
{
  NSInteger i;

  // A chosen dictionary that was removed or deactivated: back to all.
  if (selectedDictionary != nil &&
      ([dictionaries indexOfObjectIdenticalTo: selectedDictionary] == NSNotFound ||
       ![selectedDictionary isActive])) {
    DESTROY(selectedDictionary);
  }

  // Keep the first item ("All Active Dictionaries", from the nib).
  while ([dictionaryPopUp numberOfItems] > 1) {
    [dictionaryPopUp removeItemAtIndex: 1];
  }
  [dictionaryPopUp selectItemAtIndex: 0];

  for (i = 0; i < [dictionaries count]; i++) {
    id dict = [dictionaries objectAtIndex: i];
    NSString* title;
    NSString* unique;
    int n = 2;

    if (![dict isActive]) {
      continue;
    }
    title = [dict name];
    if ([title length] == 0) {
      title = [dict description];
    }
    // Titles of a pop-up must be different from each other.
    unique = title;
    while ([dictionaryPopUp itemWithTitle: unique] != nil) {
      unique = [NSString stringWithFormat: @"%@ (%d)", title, n++];
    }
    [dictionaryPopUp addItemWithTitle: unique];
    [[dictionaryPopUp lastItem] setRepresentedObject: dict];
    if (dict == selectedDictionary) {
      [dictionaryPopUp selectItem: [dictionaryPopUp lastItem]];
    }
  }
}

-(void) dictionarySelected: (id)sender
{
  id dict = [[dictionaryPopUp selectedItem] representedObject];

  if (dict == selectedDictionary) {
    return;
  }
  ASSIGN(selectedDictionary, dict);

  // Show the current word again with the chosen dictionaries.
  if ([[searchStringControl stringValue] length] > 0) {
    [self defineWord: [searchStringControl stringValue] addToHistory: NO];
  }
}

// ---- Some methods called by the GUI
-(void) browseBackClicked: (id)sender {
  [historyManager browseBack];
}

-(void) browseForwardClicked: (id)sender {
  [historyManager browseForward];
}

-(void) orderFrontPreferencesPanel: (id)sender {
  if ( !dictionaries) {
    [self loadDictionaries];
  }

  [[Preferences shared] setDictionaries: dictionaries];
  [[Preferences shared] show];
}

-(void)loadDictionaries {
    id dict;
    
    [self updateStatus:_(@"loading dictionaries...")];

    if (dictionaries) {
      [dictionaries release];
    }

    dictionaries = [[NSMutableArray alloc] initWithCapacity: 2];
    [[Preferences shared] setDictionaries: dictionaries];
    
    NSString* dictStoreFile = [self dictionaryStoreFile];
    
    if ([[NSFileManager defaultManager] fileExistsAtPath: dictStoreFile]) {
        NSArray* plist = [NSArray arrayWithContentsOfFile: [self dictionaryStoreFile]];
        int i;
        for (i=0; i<[plist count]; i++) {
            DictionaryHandle* dict =
                [DictionaryHandle dictionaryFromPropertyList: [plist objectAtIndex: i]];
            [dict setDefinitionWriter: self];
            [dictionaries addObject: dict];
        }
    }

    if ([dictionaries count] == 0) {
        /* first start, or an empty list was saved: use the dictionaries
           installed on the system, the bundled Jargon File and dict.org */
#ifdef PREDEFINED_DICTIONARIES // predefined dictionaries
        // create local dictionary object
        dict = [[LocalDictionary alloc] initWithResourceName: @"jargon"];
        [dict setDefinitionWriter: self];
        [dictionaries addObject: dict];
        [dict release];
#ifdef REMOTE_DICTIONARIES // remote dictionaries
        // create remote dictionary object
        dict = [[DictConnection alloc] init];
        [dict setDefinitionWriter: self];
        [dictionaries addObject: dict];
        [dict release];
#endif // end remote dictionaries block
#endif // end predefined dictionaries
         
        [self updateStatus:_(@"rescanning dictionaries...")];
        [[Preferences shared] rescanDictionaries:nil];
    }

    [self updateStatus:@""];
    [self updateDictionaryPopUp];
}
 
-(void)updateStatus:(NSString*) str {

  [searchStatusField setStringValue:str];
  NSDate* limit = [NSDate dateWithTimeIntervalSinceNow:0.1];
  [[NSRunLoop currentRunLoop] runUntilDate: limit];
}

-(void)updateGUI {
  if ([historyManager canBrowseBack]) {
    [browseBackButton setEnabled: YES];
  } else { // cannot browse back
    [browseBackButton setEnabled: NO];
  }
  [browseBackButton setNeedsDisplay: YES];
  
  if ([historyManager canBrowseForward]) {
    [browseForwardButton setEnabled: YES];
  } else { // cannot browse forward
    [browseForwardButton setEnabled: NO];
  }
  [browseForwardButton setNeedsDisplay: YES];
}


// ---- This object is the delegate for the result view, too.
-(BOOL) textView: (NSTextView*) textView
   clickedOnLink: (id) link
	 atIndex: (unsigned) charIndex
{
  if ([link respondsToSelector: @selector(click)]) {
    
    NS_DURING
      {
	[link click];
      }
    NS_HANDLER
      {
	NSRunAlertPanel(_(@"Link click failed!"),
			[localException reason],
			_(@"OK"), nil, nil);
	return NO;
      }
    NS_ENDHANDLER;
    
    return YES;
  } else {
    NSLog(@"Link %@ clicked, but it doesn't respond to 'click'", link);
    return NO;
  }
}


// ---- Searching

/**
 * Responds to a search action invoked from the GUI by clicking the
 * search button or hitting enter when the search field is focused.
 */
-(void)searchAction: (id)sender
{
  // define the word that's written in the search field
  [self defineWord: [searchStringControl stringValue]];
}

/**
 * Responds to a search action invoked by clicking a word
 * reference in the text view.
 */
-(void)clickSearchNotification: (NSNotification*)aNotification
{
  NSParameterAssert(aNotification != nil);
  
  // fetch string from notification
  NSString* searchString = [aNotification object];
  
  if ( ![[searchStringControl stringValue] isEqualToString: searchString] ) {
    if ( [searchString hasPrefix: @"("] && \
         [searchString hasSuffix: @")"] && \
         [searchString length] > 5 ) {

      // maybe it is URL?
      NSRange r = NSMakeRange(1, [searchString length] - 2);
      NSURL* url = [NSURL URLWithString: [searchString substringWithRange:r]];
      if ( url ) {
        [[NSWorkspace sharedWorkspace] openURL:url];
        return;
      }
    }
    // invoke search

    [self defineWord: searchString];
  }
}



/**
 * Searches for definitions of the word given in the aWord
 * parameter and shows the results in the text view.
 * 
 * @param aWord the word to define
 */ 
-(void)defineWord: (NSString*)aWord
{
  [self defineWord: aWord addToHistory: YES];
}

-(void)defineWord: (NSString*)aWord addToHistory: (BOOL)addToHistory
{
  [dictionaryContentWindow orderFront: self];
  [NSApp activateIgnoringOtherApps:YES];

  if ( !dictionaries) {
    [self loadDictionaries];
  }

  if ( ![[searchStringControl stringValue] isEqualToString: aWord] ) {
    // set string in search field
    [searchStringControl setStringValue: aWord];
  }
  
  [self updateStatus:_(@"searching...")];
  [dictionaryContentWindow setTitle:
         [NSString stringWithFormat:_(@"Dictionary: searching for %@"), aWord]];

  // We need space for new content
  [self clearResults];
  
  // Iterate over all dictionaries, query them!
  int i;
  
  for (i=0; i<[dictionaries count]; i++) {
    id dict = [dictionaries objectAtIndex: i];
    
    // NEXTSPACE-J: only the dictionary chosen in the pop-up, if any
    if (selectedDictionary != nil && dict != selectedDictionary) {
      continue;
    }

    if ([dict isActive]) {
        NS_DURING
          {
            [self updateStatus:[NSString stringWithFormat:_(@"searching %@..."), [dict name]]];

	    [dict open];
	    [dict sendClientString: @"GNUstep DictionaryReader.app"];
	    [dict definitionFor: aWord];
	    // [dict close];
          }
        NS_HANDLER
          {
            [self updateStatus:_(@"error")];
	    NSRunAlertPanel
	      (
	       _(@"Word definition failed."),
	       [NSString
	         stringWithFormat:
	           _(@"The definition of %@ failed because of this exception:\n%@"),
	         aWord, [localException reason]],
	       _(@"OK"), nil, nil);
          }
        NS_ENDHANDLER;
    }
  }
  
  if (addToHistory) {
    [historyManager browser: self
		didBrowseTo: aWord];
  }
  
  [self updateStatus:@""];
  [dictionaryContentWindow setTitle:
         [NSString stringWithFormat:_(@"Dictionary: %@"), aWord]];

  [self updateGUI];
}


-(NSString*) dictionaryStoreFile
{
    NSArray* paths = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES);
    NSString* path = [[paths lastObject] stringByAppendingPathComponent:@"DictionaryReader"];

    [[NSFileManager defaultManager] createDirectoryAtPath:path attributes:nil];

    return [path stringByAppendingPathComponent:@"dictionaries.plist"];
}

-(void) applicationWillTerminate: (NSNotification*) theNotification
{
    int i;
    NSMutableArray* mut;

    /* the list was never loaded (no word looked up): keep the saved one */
    if (dictionaries == nil)
        return;

    mut = [NSMutableArray arrayWithCapacity: [dictionaries count]];
    
    for (i=0; i<[dictionaries count]; i++) {
        [mut addObject: [[dictionaries objectAtIndex: i] shortPropertyList]];
    }
    
    [mut writeToFile: [self dictionaryStoreFile] atomically: YES];
}

- (BOOL)application: (NSApplication*)theApp openURL: (NSURL*)url 
{
    NSString* word = [url path];
    if (word) {
      NSArray* a = [word componentsSeparatedByString:@":"];
      word = [a lastObject];
      if (word) {
        [self performSelector:@selector(defineWord:) 
                   withObject:word 
                   afterDelay:0.1];

        return YES;
      }
    }
    return NO;
}

-(void) applicationDidFinishLaunching: (NSNotification*) theNotification
{
    [NSApp setServicesProvider: self];
    
    // NEXTSPACE-J: load the dictionary list now to fill the pop-up.
    if ( !dictionaries) {
      [self loadDictionaries];
    }
    [self updateStatus:@""];
}

/**
 * The Dictionary Lookup service:
 * Takes a string from the calling application and looks it up.
 * Written by Chris B. Vetter
 */
- (void) lookupInDictionary: (NSPasteboard *) pboard
                   userData: (NSString *) userData
                      error: (NSString **) error
{
  NSString *aString = nil;
  NSArray *allTypes = nil;
  
  allTypes = [pboard types];
  
  if ( ![allTypes containsObject: NSStringPboardType] )
  {
    *error = @"No string type supplied on pasteboard";
    return;
  }
  
  aString = [pboard stringForType: NSStringPboardType];
  
  if (aString == nil)
  {
    *error = @"No string value supplied on pasteboard";
    return;
  }

  [dictionaryContentWindow orderFront: self];
  [NSApp activateIgnoringOtherApps:YES];

  [self performSelector: @selector(defineWord:) 
             withObject: aString
             afterDelay: 0.3];
}

@end // AppController
