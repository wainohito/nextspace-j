/*
    This file is part of HelpViewer (http://www.roard.com/helpviewer)
    Copyright (C) 2003      Nicolas Roard (nicolas@roard.com)
                  2020-2021 Riccardo Mottola <rm@gnu.org>

    This program is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    This program is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with this program; if not, write to the
    Free Software Foundation, Inc.  
    51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA
*/

#ifdef GNUSTEP
#import <GNUstepBase/GNUstep.h>
#else
#import "GNUstep.h"
#endif

#import "mainWindowController.h"

/* History locations: an NSString is a file to load; a dictionary holds
   either "section" (index path of a section in "file") or "query" (a
   search of the book in "file"). */
static NSString *HVLocFile = @"file";
static NSString *HVLocSection = @"section";
static NSString *HVLocQuery = @"query";
static NSString *HVLocIndex = @"index";

/* Links in the search results page: "hvresult:<n>". */
static NSString *HVResultLinkPrefix = @"hvresult:";
/* Links in the index page: "hvindex:<n>" (an entry) and
   "hvindexgroup:<n>" (a heading such as "A" or "か"). */
static NSString *HVIndexLinkPrefix = @"hvindex:";
static NSString *HVIndexGroupLinkPrefix = @"hvindexgroup:";

@interface MainWindowController (Private)
- (Section*) rootSection;
- (Section*) sectionAtIndexPath: (NSArray*) indexPath;
- (void) selectSectionInBrowser: (Section*) section;
- (void) displaySection: (Section*) section;
- (void) displaySection: (Section*) section highlight: (NSString*) query;
- (void) recordLocation: (id) location;
- (void) recordSection: (Section*) section;
- (void) collectPagesIn: (Section*) section into: (NSMutableArray*) pages;
- (void) openTarget: (NSDictionary*) r;
- (void) buildIndex;
@end

static NSAttributedString *HVString (NSString *string, NSDictionary *attributes)
{
  return [[[NSAttributedString alloc] initWithString: string
                                          attributes: attributes] autorelease];
}

/* ---- Index ---------------------------------------------------------- */

/* Sort key of an index term: Latin in lower case, katakana as hiragana. */
static NSString *HVIndexKey (NSString *term)
{
  NSMutableString *k = [NSMutableString stringWithString: [term lowercaseString]];
  NSUInteger i;

  for (i = 0; i < [k length]; i++)
    {
      unichar c = [k characterAtIndex: i];
      if (c >= 0x30A1 && c <= 0x30F6)
        {
          unichar h = c - 0x60;
          [k replaceCharactersInRange: NSMakeRange (i, 1)
                           withString: [NSString stringWithCharacters: &h length: 1]];
        }
      else if (c >= 0xFF21 && c <= 0xFF3A)   /* full-width A-Z */
        {
          unichar h = c - 0xFF21 + 'a';
          [k replaceCharactersInRange: NSMakeRange (i, 1)
                           withString: [NSString stringWithCharacters: &h length: 1]];
        }
      else if (c >= 0xFF41 && c <= 0xFF5A)   /* full-width a-z */
        {
          unichar h = c - 0xFF41 + 'a';
          [k replaceCharactersInRange: NSMakeRange (i, 1)
                           withString: [NSString stringWithCharacters: &h length: 1]];
        }
    }
  return k;
}

/* Rank of the index groups: symbols, A-Z, kana rows, kanji and others. */
#define HVGroupSymbols 0
#define HVGroupLatin   1
#define HVGroupKana    2
#define HVGroupOther   3

/* The group (heading) of a sort key and its rank. */
static NSString *HVIndexGroup (NSString *key, int *rank)
{
  static const unichar rowStart[] = {
    0x3041, 0x304B, 0x3055, 0x305F, 0x306A, 0x306F, 0x307E, 0x3083, 0x3089, 0x308E, 0x3094
  };
  static const unichar rowName[] = {
    0x3042, 0x304B, 0x3055, 0x305F, 0x306A, 0x306F, 0x307E, 0x3084, 0x3089, 0x308F, 0x3042
  };
  unichar c;

  if ([key length] == 0)
    {
      *rank = HVGroupSymbols;
      return @"";
    }
  c = [key characterAtIndex: 0];
  if (c >= 'a' && c <= 'z')
    {
      unichar u = c - 'a' + 'A';
      *rank = HVGroupLatin;
      return [NSString stringWithCharacters: &u length: 1];
    }
  if (c < 0x80)
    {
      *rank = HVGroupSymbols;
      return NSLocalizedString(@"Symbols and Numbers", @"");
    }
  if (c >= 0x3041 && c <= 0x3096)
    {
      int i, row = 0;
      unichar n;

      for (i = 0; i < (int)(sizeof (rowStart) / sizeof (rowStart[0])); i++)
        if (c >= rowStart[i])
          row = i;
      if (c >= 0x3095)       /* small ka, ke */
        row = 1;
      n = rowName[row];
      *rank = HVGroupKana;
      return [NSString stringWithCharacters: &n length: 1];
    }
  *rank = HVGroupOther;
  return NSLocalizedString(@"Kanji and Others", @"");
}

/* A term in bold that makes a useful index entry, cleaned up, or nil. */
static NSString *HVIndexTerm (NSString *text)
{
  NSString *t;
  NSCharacterSet *trim = [NSCharacterSet characterSetWithCharactersInString:
    [NSString stringWithFormat: @" \t\n:/%C%C", (unichar)0xFF1A, (unichar)0x3000]];

  t = [text stringByReplacingOccurrencesOfString: @"\n" withString: @" "];
  t = [t stringByTrimmingCharactersInSet: trim];
  if ([t length] < 2 || [t length] > 30)
    return nil;
  /* Menu paths ("Info > Preferences..."), sentences, pictures. */
  if ([t rangeOfString: @">"].location != NSNotFound
      || [t rangeOfString: @"\u203A"].location != NSNotFound
      || [t rangeOfString: [NSString stringWithFormat: @"%C", (unichar)0x3002]].location != NSNotFound
      || [t rangeOfString: [NSString stringWithFormat: @"%C", (unichar)NSAttachmentCharacter]].location != NSNotFound)
    return nil;
  if ([t rangeOfCharacterFromSet: [NSCharacterSet letterCharacterSet]].location == NSNotFound)
    return nil;
  return t;
}

/* Add a place to an index entry (once per section). */
static void HVIndexAdd (NSMutableDictionary *terms, NSString *term,
                        Section *target, Section *page, BOOL bold)
{
  NSMutableArray *places = [terms objectForKey: term];
  NSValue *tv = [NSValue valueWithNonretainedObject: target];
  NSEnumerator *e;
  NSDictionary *p;

  if (places == nil)
    {
      places = [NSMutableArray array];
      [terms setObject: places forKey: term];
    }
  e = [places objectEnumerator];
  while ((p = [e nextObject]) != nil)
    if ([[p objectForKey: @"section"] isEqual: tv])
      return;
  [places addObject:
    [NSDictionary dictionaryWithObjectsAndKeys:
       tv, @"section",
       [NSValue valueWithNonretainedObject: page], @"page",
       [NSNumber numberWithBool: bold], @"bold",
       nil]];
}


/* &lt; &gt; &amp; &quot; in XLP text. */
static NSString *HVUnescape (NSString *s)
{
  NSMutableString *m = [NSMutableString stringWithString: s];
  NSString *from[] = { @"&lt;", @"&gt;", @"&quot;", @"&nbsp;", @"&amp;" };
  NSString *to[] = { @"<", @">", @"\"", @" ", @"&" };
  int i;

  for (i = 0; i < 5; i++)
    [m replaceOccurrencesOfString: from[i] withString: to[i] options: 0
                            range: NSMakeRange (0, [m length])];
  return m;
}

/* The terms in <b> of a chapter file, with the <section> they are in.
   Reading the source is much faster than rendering every page.  Bold
   text inside <code> (tag names in examples) and bold text that holds
   other tags are left out. */
static void HVIndexScanSource (NSMutableDictionary *terms, Section *page)
{
  NSData *data = [NSData dataWithContentsOfFile: [page path]];
  NSString *src;
  NSUInteger pos = 0, len;
  NSInteger inCode = 0;
  Section *current = page;

  if (data == nil)
    return;
  src = [[[NSString alloc] initWithData: data encoding: NSUTF8StringEncoding] autorelease];
  if (src == nil)
    src = [[[NSString alloc] initWithData: data encoding: NSISOLatin1StringEncoding] autorelease];
  len = [src length];

  while (pos < len)
    {
      NSRange lt = [src rangeOfString: @"<" options: 0 range: NSMakeRange (pos, len - pos)];
      NSRange gt;
      NSString *tag, *name;

      if (lt.location == NSNotFound)
        break;
      gt = [src rangeOfString: @">" options: 0
                        range: NSMakeRange (lt.location, len - lt.location)];
      if (gt.location == NSNotFound)
        break;
      tag = [src substringWithRange: NSMakeRange (lt.location + 1,
                                                  gt.location - lt.location - 1)];
      pos = NSMaxRange (gt);
      name = [[[tag componentsSeparatedByString: @" "] objectAtIndex: 0] lowercaseString];

      if ([name isEqualToString: @"code"])
        inCode++;
      else if ([name isEqualToString: @"/code"])
        inCode = (inCode > 0) ? inCode - 1 : 0;
      else if ([name isEqualToString: @"/section"])
        current = page;
      else if ([name isEqualToString: @"section"])
        {
          NSRange q = [tag rangeOfString: @"name=\""];
          if (q.location != NSNotFound)
            {
              NSUInteger from = NSMaxRange (q);
              NSRange e = [tag rangeOfString: @"\"" options: 0
                                       range: NSMakeRange (from, [tag length] - from)];
              if (e.location != NSNotFound)
                {
                  NSString *h = HVUnescape ([tag substringWithRange:
                                               NSMakeRange (from, e.location - from)]);
                  NSEnumerator *se = [[page subs] objectEnumerator];
                  Section *sub;
                  while ((sub = [se nextObject]) != nil)
                    if ([[sub header] isEqualToString: h])
                      {
                        current = sub;
                        break;
                      }
                }
            }
        }
      else if ([name isEqualToString: @"b"])
        {
          NSRange end = [src rangeOfString: @"</b>" options: NSCaseInsensitiveSearch
                                     range: NSMakeRange (pos, len - pos)];
          NSString *inner, *t;

          if (end.location == NSNotFound)
            break;
          inner = [src substringWithRange: NSMakeRange (pos, end.location - pos)];
          pos = NSMaxRange (end);
          if (inCode > 0 || [inner rangeOfString: @"<"].location != NSNotFound)
            continue;
          t = HVIndexTerm (HVUnescape (inner));
          if (t != nil)
            HVIndexAdd (terms, t, current, page, YES);
        }
    }
}

/* The titles of a section and of the sections in it. */
static void HVIndexAddHeadings (NSMutableDictionary *terms, Section *s, Section *page)
{
  NSEnumerator *e = [[s subs] objectEnumerator];
  Section *sub;
  NSString *h = [[s header] stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];

  if ([h length] > 0)
    HVIndexAdd (terms, h, s, page, NO);
  while ((sub = [e nextObject]) != nil)
    HVIndexAddHeadings (terms, sub, page);
}

static NSInteger HVCompareTerms (id a, id b, void *ctx)
{
  NSComparisonResult r = [HVIndexKey (a) compare: HVIndexKey (b)];
  return (r != NSOrderedSame) ? r : [a compare: b];
}

static NSInteger HVCompareGroups (id a, id b, void *ctx)
{
  int ra = [[a objectAtIndex: 1] intValue], rb = [[b objectAtIndex: 1] intValue];

  if (ra != rb)
    return ra < rb ? NSOrderedAscending : NSOrderedDescending;
  return [[a objectAtIndex: 0] compare: [b objectAtIndex: 0]];
}

@implementation MainWindowController

- (id) initWithTextView: (NSTextView*) _text andBrowserView:(NSBrowser*) browser {
  if ((self = [super init]))
    {
	resultTextView = [_text retain];
	resultOutlineView = [browser retain];

	[resultTextView setDelegate: self];
	[resultTextView setTextContainerInset: NSMakeSize (8,8)];
	
	[resultOutlineView setDelegate: self];
	[resultOutlineView setAllowsMultipleSelection: NO];
	[resultOutlineView setCellClass: [BrowserCell class]];
	[resultOutlineView setAction: @selector(browserClick:)];
	[resultOutlineView setTarget: self];

	handler = [HandlerStructureXLP new];
	
	[handler setTextView: resultTextView];

	id TextFormatter = [[TextFormatterXLP alloc] init];
	[TextFormatter setTextView: resultTextView];
	[Section setTextFormatter: TextFormatter];
	[TextFormatter release];

	prevRow = 0;
	searchResults = [[NSMutableArray alloc] init];
	indexTargets = [[NSMutableArray alloc] init];
	indexGroups = [[NSMutableArray alloc] init];

        historyManager = [[HistoryManager alloc] init];
        [historyManager setDelegate: self];
    }
  return self;
}

- (void) print: (id) sender 
{
        [[NSPrintOperation printOperationWithView: resultTextView] runOperation];
}

- (void) back: (id) sender 
{
  if ([historyManager canBrowseBack])
    [historyManager browseBack];
}

- (void) forward: (id) sender 
{
  if ([historyManager canBrowseForward])
    [historyManager browseForward];
}

/* Find in the page that is displayed (Find panel). */
- (void) search: (id) sender
{
  NSButton* tmp = [[NSButton alloc] init];
  [tmp setTag:2];
  [resultTextView performFindPanelAction:tmp];
  [tmp release];
}

-(BOOL) historyManager: (HistoryManager*) aHistoryManager
	 needsBrowseTo: (id) aLocation
{
  if ([aLocation isKindOfClass: [NSString class]])
    return [self loadFile: aLocation];

  if ([aLocation isKindOfClass: [NSDictionary class]])
    {
      NSString *file = [aLocation objectForKey: HVLocFile];

      if (file != nil && [file isEqualToString: currentFile] == NO)
        {
          if ([self loadFile: file] == NO)
            return NO;
        }
      if ([aLocation objectForKey: HVLocIndex] != nil)
        {
          [self showIndex];
        }
      else if ([aLocation objectForKey: HVLocQuery] != nil)
        {
          [self searchBookFor: [aLocation objectForKey: HVLocQuery]];
        }
      else
        {
          Section *s = [self sectionAtIndexPath:
                               [aLocation objectForKey: HVLocSection]];
          if (s == nil)
            return NO;
          [self selectSectionInBrowser: s];
          [self displaySection: s];
          [self recordSection: s];
        }
      return YES;
    }
  return NO;
}

- (BOOL) loadFile: (NSString*) fileName 
{
    NSString *loaded = nil;

    ASSIGN (handler, AUTORELEASE ([HandlerStructureXLP new]));

    if ([[fileName pathExtension] isEqualToString:@"help"]) {
      NSBundle* Bundle = [NSBundle bundleWithPath: fileName];
      NSString* path = [Bundle pathForResource: @"main" ofType: @"xlp"];
      if (path == nil) {
        NSLog(@"%@: no main.xlp", fileName);
        return NO;
      }
      [Section setBundle: Bundle];
      [handler setPath: path];
      [handler parse];
      loaded = fileName;
    }
    else if ([[fileName pathExtension] isEqualToString:@"xlp"]) {
      [Section setBundle: [NSBundle bundleWithPath:
                                     [fileName stringByDeletingLastPathComponent]]];
      [handler setPath: fileName];
      [handler parse];
      loaded = fileName;
    }
    else {
      NSLog(@"try to convert %@", fileName);

      NSPasteboard* pboard = [NSPasteboard pasteboardByFilteringFile:fileName];
      NSString* data = [pboard stringForType:NSStringPboardType];
      if (data) {
        NSString* tfile = [NSString stringWithFormat:@"%@/temp.%lx.xlp", NSTemporaryDirectory(), [data hash]];
        [data writeToFile:tfile atomically:NO];

        [handler setPath: tfile];
        [handler parse];
        loaded = tfile;
      }
      else {
        NSLog(@"don't know how to handle %@", fileName);
        return NO;
      }
    }

    ASSIGN (currentFile, loaded);
    [searchResults removeAllObjects];
    DESTROY (indexContent);
    [indexTargets removeAllObjects];
    [indexGroups removeAllObjects];
    [historyManager browser: self didBrowseTo: loaded];

    [window makeKeyAndOrderFront:nil];

    [resultOutlineView loadColumnZero];
    if ([[[self rootSection] subs] count] > 0)
      {
        Section *first = [[[self rootSection] subs] objectAtIndex: 0];
        [self selectSectionInBrowser: first];
        [self displaySection: first];
      }
    return YES;
}

- (void) setWindow: (id) win { window = win; }

- (void) openExternalLink:(NSURL*) url
{

  [[NSWorkspace sharedWorkspace] openURL: url];
}

- (BOOL) textView: (NSTextView *) textView
    clickedOnLink: (id) link
              atIndex: (unsigned) charIndex
{
    BOOL ret = NO;
    if (handler != nil)
    {
	if ([link isKindOfClass: [NSURL class]])
	{
	    NSLog(@"Opening URL : <%@>", [link description]);
            [self performSelector:@selector(openExternalLink:)
                       withObject:link
                       afterDelay:0.1];
            ret = YES;
	}
	else if ([link isKindOfClass: [NSString class]]
	         && [link hasPrefix: HVResultLinkPrefix])
	{
	    NSUInteger n = [[link substringFromIndex: [HVResultLinkPrefix length]]
	                     intValue];
	    if (n < [searchResults count])
		[self openTarget: [searchResults objectAtIndex: n]];
	    ret = YES;
	}
	else if ([link isKindOfClass: [NSString class]]
	         && [link hasPrefix: HVIndexLinkPrefix])
	{
	    NSUInteger n = [[link substringFromIndex: [HVIndexLinkPrefix length]]
	                     intValue];
	    if (n < [indexTargets count])
		[self openTarget: [indexTargets objectAtIndex: n]];
	    ret = YES;
	}
	else if ([link isKindOfClass: [NSString class]]
	         && [link hasPrefix: HVIndexGroupLinkPrefix])
	{
	    NSUInteger n = [[link substringFromIndex: [HVIndexGroupLinkPrefix length]]
	                     intValue];
	    if (n < [indexGroups count])
	    {
		NSRange r = [[indexGroups objectAtIndex: n] rangeValue];
		NSUInteger len = [[resultTextView textStorage] length];
		if (NSMaxRange (r) <= len)
		{
		    /* Bring the heading to the top: scroll to the end first. */
		    [resultTextView scrollRangeToVisible: NSMakeRange (len - 1, 1)];
		    [resultTextView scrollRangeToVisible: r];
		}
	    }
	    ret = YES;
	}
    }

    return ret;
}

- (NSInteger)browser:(NSBrowser *)sender numberOfRowsInColumn:(NSInteger)column
{
	NSInteger ret = 0;

	if (column == 0) // First column
	{
		Section* section = (Section*)[handler sections];
		ret = [[section subs] count];
	}	
	else
	{
		BrowserCell* cell = [sender selectedCellInColumn: column -1];
		ret = [[[cell section] subs] count];
	}
	return ret;
}

- (void)browser:(NSBrowser *)sender willDisplayCell:(id)cell atRow:(NSInteger)row column:(NSInteger)column
{
	Section* sub = nil;
	[cell setLeaf: YES];

	if (column == 0) // First column
	{
		Section* section = (Section*)[handler sections];
		sub = [[section subs] objectAtIndex: row];
	}
	else
	{
		BrowserCell* pcell = [sender selectedCellInColumn: column -1];
		sub = [[[pcell section] subs] objectAtIndex: row];
	}

	if (sub != nil)
	{
		id subs = [sub subs];
		if ((subs != nil) && ([subs count] > 0))
		{
			[cell setLeaf: NO];
		}
		[cell setSection: sub];
		[cell setStringValue: [sub header]];

		if ([sub loaded] == NO)
		{
			[cell setImage: [NSImage imageNamed: @"notloaded.tiff"]];
		}
		else
		{
			if (([sub type] == SECTION_TYPE_PLAIN)
			 || ([sub type] == SECTION_TYPE_CHAPTER))
			{
				[cell setImage: [NSImage imageNamed: @"chapter.tiff"]];
			}
			else if ([sub type] == SECTION_TYPE_PART)
			{
				[cell setImage: [NSImage imageNamed: @"part.tiff"]];
			}
		}
	}
	else
	{
		[cell setStringValue: @"ERROR"];
	}
}

- (void) browserClick: (id) sender
{
	Section* sub = (Section*)[(BrowserCell*)[sender selectedCell] section];
	if (sub != nil)
	{
		if ([sub loaded] == NO)
		{
			NSInteger col = [resultOutlineView selectedColumn];
			NSInteger row = [resultOutlineView selectedRowInColumn: col];
			[sub load];
			/* Now it has children: redisplay it as a branch. */
			[resultOutlineView reloadColumn: col];
			[resultOutlineView selectRow: row inColumn: col];
		}
		[self displaySection: sub];
		[self recordSection: sub];
	}
}

/* Search every page of the book and list the pages that contain the
   text.  Each hit links to the section where the text first appears. */
- (void) searchBookFor: (NSString*) query
{
	NSMutableArray *pages = [NSMutableArray array];
	NSMutableAttributedString *out;
	NSDictionary *plain, *title, *dim;
	NSEnumerator *e;
	Section *page;
	NSString *q = [query stringByTrimmingCharactersInSet:
	                       [NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSUInteger hits = 0;
	CGFloat size = 12;

	if ([q length] == 0)
		return;

	[searchResults removeAllObjects];
	[self collectPagesIn: [self rootSection] into: pages];

	plain = [NSDictionary dictionaryWithObject: [NSFont userFontOfSize: size]
	                                    forKey: NSFontAttributeName];
	title = [NSDictionary dictionaryWithObject: [NSFont boldSystemFontOfSize: 20]
	                                    forKey: NSFontAttributeName];
	dim = [NSDictionary dictionaryWithObjectsAndKeys:
	                      [NSFont userFontOfSize: size - 1], NSFontAttributeName,
	                      [NSColor darkGrayColor], NSForegroundColorAttributeName,
	                      nil];

	out = AUTORELEASE ([[NSMutableAttributedString alloc] init]);

	e = [pages objectEnumerator];
	while ((page = [e nextObject]) != nil)
	{
		NSAttributedString *content = [page contentWithLevel: 0];
		NSString *text = [content string];
		NSRange found = [text rangeOfString: q options: NSCaseInsensitiveSearch];
		NSUInteger count = 0;
		NSRange r;
		Section *target = page;
		NSMutableString *where;
		NSMutableAttributedString *line;
		NSString *link, *snippet;
		NSUInteger from, to;
		NSRange m;

		if (found.location == NSNotFound)
			continue;

		/* Number of matches on the page. */
		r = NSMakeRange (0, [text length]);
		while ((m = [text rangeOfString: q options: NSCaseInsensitiveSearch
		                          range: r]).location != NSNotFound)
		{
			count++;
			r.location = NSMaxRange (m);
			r.length = [text length] - r.location;
		}

		/* The last heading before the first match. */
		{
			NSUInteger i = 0;
			while (i <= found.location && i < [text length])
			{
				NSRange er;
				id v = [content attribute: HVSectionAttributeName
				                  atIndex: i
				           effectiveRange: &er];
				if (v != nil)
					target = [v nonretainedObjectValue];
				i = NSMaxRange (er);
			}
		}

		where = [NSMutableString stringWithString: [page header]];
		if (target != page)
			[where appendFormat: @" › %@", [target header]];

		link = [NSString stringWithFormat: @"%@%lu", HVResultLinkPrefix,
		                 (unsigned long)[searchResults count]];
		[searchResults addObject:
		  [NSDictionary dictionaryWithObjectsAndKeys:
		     [NSValue valueWithNonretainedObject: target], @"section",
		     q, HVLocQuery, nil]];

		line = [[NSMutableAttributedString alloc] initWithString: @"\n"
		                                              attributes: plain];
		[line appendAttributedString:
		  HVString (where,
		            [NSDictionary dictionaryWithObjectsAndKeys:
		              [NSFont boldSystemFontOfSize: size + 1], NSFontAttributeName,
		              link, NSLinkAttributeName,
		              [NSColor blueColor], NSForegroundColorAttributeName,
		              [NSNumber numberWithInt: 1], NSUnderlineStyleAttributeName,
		              nil])];
		[line appendAttributedString:
		  HVString ([NSString stringWithFormat: @"  (%lu)\n", (unsigned long)count],
		            dim)];

		/* Some text around the first match, on one line. */
		from = (found.location > 40) ? found.location - 40 : 0;
		to = MIN ([text length], NSMaxRange (found) + 60);
		snippet = [[text substringWithRange: NSMakeRange (from, to - from)]
		            stringByReplacingOccurrencesOfString: @"\n" withString: @" "];
		snippet = [snippet stringByReplacingOccurrencesOfString:
		                     [NSString stringWithFormat: @"%C", (unichar)NSAttachmentCharacter]
		                                             withString: @""];
		{
			NSMutableAttributedString *sn = [[NSMutableAttributedString alloc]
			  initWithString: [NSString stringWithFormat: @"%@%@%@",
			                    from > 0 ? @"…" : @"", snippet,
			                    to < [text length] ? @"…" : @""]
			      attributes: dim];
			NSRange hr = NSMakeRange (0, [sn length]);
			while ((m = [[sn string] rangeOfString: q options: NSCaseInsensitiveSearch
			                                 range: hr]).location != NSNotFound)
			{
				[sn addAttribute: NSFontAttributeName
				           value: [NSFont boldSystemFontOfSize: size - 1]
				           range: m];
				[sn addAttribute: NSForegroundColorAttributeName
				           value: [NSColor blackColor]
				           range: m];
				hr.location = NSMaxRange (m);
				hr.length = [sn length] - hr.location;
			}
			[line appendAttributedString: sn];
			[sn release];
		}
		[line appendAttributedString: HVString (@"\n", plain)];
		[out appendAttributedString: line];
		[line release];
		hits++;
	}

	{
		NSString *head;
		NSMutableAttributedString *top;

		head = [NSString stringWithFormat:
		  NSLocalizedString(@"Search results for \"%@\"", @""), q];
		top = [[NSMutableAttributedString alloc] initWithString: head
		                                             attributes: title];
		[top appendAttributedString:
		  HVString ([NSString stringWithFormat: @"\n%@\n",
		              (hits == 0)
		                ? NSLocalizedString(@"No pages contain the text.", @"")
		                : [NSString stringWithFormat:
		                    NSLocalizedString(@"%lu pages found. Click a title to open the page.", @""),
		                    (unsigned long)hits]],
		            plain)];
		[out insertAttributedString: top atIndex: 0];
		[top release];
	}

	[[resultTextView textStorage] setAttributedString: out];
	[resultTextView setSelectedRange: NSMakeRange (0, 0)];
	[resultTextView scrollRangeToVisible: NSMakeRange (0, 0)];

	if (currentFile != nil)
		[self recordLocation:
		  [NSDictionary dictionaryWithObjectsAndKeys:
		     currentFile, HVLocFile, q, HVLocQuery, nil]];
}

/* The index of the book (built on first use, see buildIndex). */
- (void) showIndex
{
	if (indexContent == nil)
		[self buildIndex];
	if (indexContent == nil)
		return;
	[[resultTextView textStorage] setAttributedString: indexContent];
	[resultTextView setSelectedRange: NSMakeRange (0, 0)];
	[resultTextView scrollRangeToVisible: NSMakeRange (0, 0)];

	if (currentFile != nil)
		[self recordLocation:
		  [NSDictionary dictionaryWithObjectsAndKeys:
		     currentFile, HVLocFile, [NSNumber numberWithBool: YES], HVLocIndex, nil]];
}

/* Open the page (or part) whose title is name or starts with it. */
- (BOOL) showSectionNamed: (NSString*) name
{
	NSMutableArray *queue = [NSMutableArray arrayWithObject: [self rootSection]];
	Section *best = nil;

	while ([queue count] > 0 && best == nil)
	{
		Section *s = [queue objectAtIndex: 0];
		NSEnumerator *e = [[s subs] objectEnumerator];
		Section *sub;

		[queue removeObjectAtIndex: 0];
		while ((sub = [e nextObject]) != nil)
		{
			NSString *h = [sub header];
			NSRange r = [h rangeOfString: name
			                     options: NSCaseInsensitiveSearch | NSAnchoredSearch];
			/* "Terminal" matches "Terminal" and "Terminal（ターミナル）",
			   not "TerminalKit". */
			if (r.location != NSNotFound
			    && (NSMaxRange (r) == [h length]
			        || ![[NSCharacterSet alphanumericCharacterSet]
			              characterIsMember: [h characterAtIndex: NSMaxRange (r)]]))
			{
				best = sub;
				break;
			}
			if ([sub type] == SECTION_TYPE_PART)
				[queue addObject: sub];
		}
	}
	if (best == nil)
		return NO;
	[self selectSectionInBrowser: best];
	[self displaySection: best];
	[self recordSection: best];
	return YES;
}
		   
- (void) dealloc
{
    RELEASE ((NSObject*)handler);
    RELEASE (resultTextView);
    RELEASE (resultOutlineView);
    RELEASE (historyManager);
    RELEASE (currentFile);
    RELEASE (searchResults);
    RELEASE (indexTargets);
    RELEASE (indexGroups);
    RELEASE (indexContent);
    [super dealloc];
}

@end

@implementation MainWindowController (Private)

- (Section*) rootSection
{
	return (Section*)[handler sections];
}

- (Section*) sectionAtIndexPath: (NSArray*) indexPath
{
	Section *s = [self rootSection];
	NSEnumerator *e = [indexPath objectEnumerator];
	NSNumber *n;

	while ((n = [e nextObject]) != nil)
	{
		NSUInteger i = [n unsignedIntegerValue];
		if ([s loaded] == NO)
			[s load];
		if (i >= [[s subs] count])
			return nil;
		s = [[s subs] objectAtIndex: i];
	}
	if ([s loaded] == NO)
		[s load];
	return s;
}

/* Select the section in the browser, opening the columns above it. */
- (void) selectSectionInBrowser: (Section*) section
{
	NSArray *indexPath = [section indexPath];
	Section *s = [self rootSection];
	NSUInteger col;

	/* Load every section on the way so the browser knows which
	   ones have children. */
	for (col = 0; col < [indexPath count]; col++)
	{
		if ([s loaded] == NO)
			[s load];
		s = [[s subs] objectAtIndex: [[indexPath objectAtIndex: col] unsignedIntegerValue]];
	}
	if ([s loaded] == NO)
		[s load];

	[resultOutlineView loadColumnZero];
	for (col = 0; col < [indexPath count]; col++)
	{
		[resultOutlineView selectRow: [[indexPath objectAtIndex: col] integerValue]
		                    inColumn: col];
	}
}

- (void) displaySection: (Section*) section
{
	[self displaySection: section highlight: nil];
}

/* Show the page that holds the section and scroll to the section's
   heading; select the first occurrence of query after it, if given. */
- (void) displaySection: (Section*) section highlight: (NSString*) query
{
	Section *page = [section page];
	NSAttributedString *content;
	NSTextStorage *ts = [resultTextView textStorage];
	NSRange target = NSMakeRange (0, 0);

	if (page == nil)
		return;

	if ([page type] == SECTION_TYPE_PART)
		content = [page overviewContent];
	else
		content = [page contentWithLevel: 0];
	if (content == nil)
		return;

	[ts setAttributedString: content];

	if (section != page)
	{
		NSUInteger i = 0;
		NSValue *want = [NSValue valueWithNonretainedObject: section];
		while (i < [ts length])
		{
			NSRange er;
			id v = [ts attribute: HVSectionAttributeName
			             atIndex: i
			      effectiveRange: &er];
			if (v != nil && [v isEqual: want])
			{
				target = er;
				break;
			}
			i = NSMaxRange (er);
		}
	}

	if (query != nil && [query length] > 0)
	{
		NSRange r = [[ts string] rangeOfString: query
		                               options: NSCaseInsensitiveSearch
		                                 range: NSMakeRange (target.location,
		                                          [ts length] - target.location)];
		if (r.location != NSNotFound)
		{
			[resultTextView setSelectedRange: r];
			[resultTextView scrollRangeToVisible: r];
			return;
		}
	}

	[resultTextView setSelectedRange: NSMakeRange (target.location, 0)];
	/* Bring the heading to the top: scroll to the end first. */
	if (target.location > 0 && [ts length] > 0)
		[resultTextView scrollRangeToVisible: NSMakeRange ([ts length] - 1, 1)];
	[resultTextView scrollRangeToVisible: target];
}


/* Open the place an entry of the search results or the index points
   to: the section, with the term selected if the entry has a query. */
- (void) openTarget: (NSDictionary*) r
{
	Section *s = [[r objectForKey: @"section"] nonretainedObjectValue];

	if (s == nil)
		return;
	[self selectSectionInBrowser: s];
	[self displaySection: s highlight: [r objectForKey: HVLocQuery]];
	[self recordSection: s];
}

/* The index lists the title of every page and section, and the terms
   written in bold (<b>) in the text, in the order of the Japanese
   syllabary (A-Z first, kanji last: their readings are not known).
   Bold terms found on more than HVIndexMaxPages pages are labels
   ("Origin", "Note") or menu names, not useful in an index. */
#define HVIndexMaxPages 8

- (void) buildIndex
{
	NSMutableArray *pages = [NSMutableArray array];
	NSMutableDictionary *terms = [NSMutableDictionary dictionary];
	NSMutableAttributedString *out;
	NSMutableArray *groups = [NSMutableArray array];   /* [label, rank, terms] */
	NSDictionary *plain, *intro, *title, *groupAttr, *termAttr, *linkAttr;
	NSMutableParagraphStyle *para;
	NSEnumerator *e;
	Section *page;
	NSString *term;
	NSArray *sorted;
	CGFloat size = 12;
	NSUInteger g;

	[self collectPagesIn: [self rootSection] into: pages];
	e = [pages objectEnumerator];
	while ((page = [e nextObject]) != nil)
	{
		NSAttributedString *content;
		NSUInteger i = 0, len;
		Section *current = page;

		HVIndexAddHeadings (terms, page, page);

		/* A chapter in its own file: read the source.  A page written
		   in main.xlp: look for bold text in the rendered page. */
		if ([page path] != nil
		    && [[NSFileManager defaultManager] fileExistsAtPath: [page path]])
		{
			HVIndexScanSource (terms, page);
			continue;
		}

		content = [page contentWithLevel: 0];
		len = [content length];
		while (i < len)
		{
			NSRange r;
			NSDictionary *a = [content attributesAtIndex: i effectiveRange: &r];
			id sv = [a objectForKey: HVSectionAttributeName];
			NSFont *f = [a objectForKey: NSFontAttributeName];

			if (sv != nil)
				current = [sv nonretainedObjectValue];
			else if (f != nil && [a objectForKey: NSLinkAttributeName] == nil
			         && [f isFixedPitch] == NO
			         && ([[NSFontManager sharedFontManager] traitsOfFont: f]
			             & NSBoldFontMask))
			{
				NSString *t = HVIndexTerm ([[content string] substringWithRange: r]);
				if (t != nil)
					HVIndexAdd (terms, t, current, page, YES);
			}
			i = NSMaxRange (r);
		}
	}

	/* Drop the bold places of terms that are everywhere. */
	e = [[terms allKeys] objectEnumerator];
	while ((term = [e nextObject]) != nil)
	{
		NSMutableArray *places = [terms objectForKey: term];
		NSMutableSet *boldPages = [NSMutableSet set];
		NSEnumerator *pe = [places objectEnumerator];
		NSDictionary *p;

		while ((p = [pe nextObject]) != nil)
			if ([[p objectForKey: @"bold"] boolValue])
				[boldPages addObject: [p objectForKey: @"page"]];
		if ([boldPages count] > HVIndexMaxPages)
		{
			NSUInteger k = [places count];
			while (k-- > 0)
				if ([[[places objectAtIndex: k] objectForKey: @"bold"] boolValue])
					[places removeObjectAtIndex: k];
			if ([places count] == 0)
				[terms removeObjectForKey: term];
		}
	}

	/* Group the terms. */
	sorted = [[terms allKeys] sortedArrayUsingFunction: HVCompareTerms context: NULL];
	e = [sorted objectEnumerator];
	while ((term = [e nextObject]) != nil)
	{
		int rank;
		NSString *label = HVIndexGroup (HVIndexKey (term), &rank);
		NSMutableArray *grp = nil;

		for (g = 0; g < [groups count]; g++)
		{
			NSArray *c = [groups objectAtIndex: g];
			if ([[c objectAtIndex: 0] isEqualToString: label])
			{
				grp = [c objectAtIndex: 2];
				break;
			}
		}
		if (grp == nil)
		{
			grp = [NSMutableArray array];
			[groups addObject: [NSArray arrayWithObjects:
			         label, [NSNumber numberWithInt: rank], grp, nil]];
		}
		[grp addObject: term];
	}
	[groups sortUsingFunction: HVCompareGroups context: NULL];

	/* Render. */
	para = AUTORELEASE ([[NSMutableParagraphStyle alloc] init]);
	[para setHeadIndent: 24];
	[para setParagraphSpacing: 2];
	plain = [NSDictionary dictionaryWithObjectsAndKeys:
	                        [NSFont userFontOfSize: size], NSFontAttributeName,
	                        para, NSParagraphStyleAttributeName, nil];
	intro = [NSDictionary dictionaryWithObject: [NSFont userFontOfSize: size]
	                                    forKey: NSFontAttributeName];
	title = [NSDictionary dictionaryWithObject: [NSFont boldSystemFontOfSize: 20]
	                                    forKey: NSFontAttributeName];
	groupAttr = [NSDictionary dictionaryWithObject: [NSFont boldSystemFontOfSize: 16]
	                                        forKey: NSFontAttributeName];
	termAttr = [NSDictionary dictionaryWithObjectsAndKeys:
	                           [NSFont boldSystemFontOfSize: size], NSFontAttributeName,
	                           para, NSParagraphStyleAttributeName, nil];
	linkAttr = [NSDictionary dictionaryWithObjectsAndKeys:
	                           [NSFont userFontOfSize: size], NSFontAttributeName,
	                           [NSColor blueColor], NSForegroundColorAttributeName,
	                           [NSNumber numberWithInt: 1], NSUnderlineStyleAttributeName,
	                           para, NSParagraphStyleAttributeName, nil];

	[indexTargets removeAllObjects];
	[indexGroups removeAllObjects];
	out = AUTORELEASE ([[NSMutableAttributedString alloc] init]);

	[out appendAttributedString: HVString (NSLocalizedString(@"Index", @""), title)];
	[out appendAttributedString:
	  HVString ([NSString stringWithFormat: @"\n%@\n",
	              NSLocalizedString(@"Titles of the pages and sections, and terms in bold. Click a page name to open it at that place.", @"")],
	            intro)];
	for (g = 0; g < [groups count]; g++)
	{
		NSMutableDictionary *a = [NSMutableDictionary dictionaryWithDictionary: linkAttr];
		[a removeObjectForKey: NSParagraphStyleAttributeName];
		[a setObject: [NSString stringWithFormat: @"%@%lu", HVIndexGroupLinkPrefix,
		                        (unsigned long)g]
		      forKey: NSLinkAttributeName];
		[a setObject: [NSFont boldSystemFontOfSize: size + 1] forKey: NSFontAttributeName];
		if (g > 0)
			[out appendAttributedString: HVString (@"  ", intro)];
		[out appendAttributedString:
		  HVString ([[groups objectAtIndex: g] objectAtIndex: 0], a)];
	}
	[out appendAttributedString: HVString (@"\n", plain)];

	for (g = 0; g < [groups count]; g++)
	{
		NSArray *grp = [groups objectAtIndex: g];
		NSEnumerator *te = [[grp objectAtIndex: 2] objectEnumerator];
		NSRange hr;

		[out appendAttributedString: HVString (@"\n", plain)];
		hr = NSMakeRange ([out length], [[grp objectAtIndex: 0] length]);
		[out appendAttributedString: HVString ([grp objectAtIndex: 0], groupAttr)];
		[out appendAttributedString: HVString (@"\n", plain)];
		[indexGroups addObject: [NSValue valueWithRange: hr]];

		while ((term = [te nextObject]) != nil)
		{
			NSEnumerator *pe = [[terms objectForKey: term] objectEnumerator];
			NSDictionary *p;
			BOOL first = YES;

			[out appendAttributedString: HVString (term, termAttr)];
			[out appendAttributedString: HVString (@"    ", plain)];
			while ((p = [pe nextObject]) != nil)
			{
				Section *target = [[p objectForKey: @"section"] nonretainedObjectValue];
				Section *pg = [[p objectForKey: @"page"] nonretainedObjectValue];
				BOOL bold = [[p objectForKey: @"bold"] boolValue];
				NSString *where;
				NSMutableDictionary *a;

				if (target == pg || (!bold && [[target header] isEqualToString: term]))
					where = [pg header];
				else
					where = [NSString stringWithFormat: @"%@ \u203A %@",
					           [pg header], [target header]];
				if (target == pg && !bold && [[pg header] isEqualToString: term])
					where = NSLocalizedString(@"Page", @"");

				a = [NSMutableDictionary dictionaryWithDictionary: linkAttr];
				[a setObject: [NSString stringWithFormat: @"%@%lu", HVIndexLinkPrefix,
				                        (unsigned long)[indexTargets count]]
				      forKey: NSLinkAttributeName];
				[indexTargets addObject: bold
				  ? [NSDictionary dictionaryWithObjectsAndKeys:
				       [p objectForKey: @"section"], @"section", term, HVLocQuery, nil]
				  : [NSDictionary dictionaryWithObject: [p objectForKey: @"section"]
				                                forKey: @"section"]];
				if (!first)
					[out appendAttributedString:
					  HVString ([NSString stringWithFormat: @"%C", (unichar)0x3001], plain)];
				[out appendAttributedString: HVString (where, a)];
				first = NO;
			}
			[out appendAttributedString: HVString (@"\n", plain)];
		}
	}

	ASSIGN (indexContent, out);
}

- (void) recordLocation: (id) location
{
	[historyManager browser: self didBrowseTo: location];
}

- (void) recordSection: (Section*) section
{
	if (currentFile == nil || section == nil)
		return;
	[self recordLocation:
	  [NSDictionary dictionaryWithObjectsAndKeys:
	     currentFile, HVLocFile, [section indexPath], HVLocSection, nil]];
}

/* Every page (chapter or plain page) of the book, loading chapters
   that have not been read yet. */
- (void) collectPagesIn: (Section*) section into: (NSMutableArray*) pages
{
	NSEnumerator *e;
	Section *sub;

	if ([section loaded] == NO)
		[section load];
	if ([section type] == SECTION_TYPE_CHAPTER
	    || [section type] == SECTION_TYPE_PLAIN)
	{
		[pages addObject: section];
		return;
	}
	e = [[section subs] objectEnumerator];
	while ((sub = [e nextObject]) != nil)
		[self collectPagesIn: sub into: pages];
}

@end
