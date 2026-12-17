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

/* Links in the search results page: "hvresult:<n>". */
static NSString *HVResultLinkPrefix = @"hvresult:";

@interface MainWindowController (Private)
- (Section*) rootSection;
- (Section*) sectionAtIndexPath: (NSArray*) indexPath;
- (void) selectSectionInBrowser: (Section*) section;
- (void) displaySection: (Section*) section;
- (void) displaySection: (Section*) section highlight: (NSString*) query;
- (void) recordLocation: (id) location;
- (void) recordSection: (Section*) section;
- (void) collectPagesIn: (Section*) section into: (NSMutableArray*) pages;
@end

static NSAttributedString *HVString (NSString *string, NSDictionary *attributes)
{
  return [[[NSAttributedString alloc] initWithString: string
                                          attributes: attributes] autorelease];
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
      if ([aLocation objectForKey: HVLocQuery] != nil)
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
	    {
		NSDictionary *r = [searchResults objectAtIndex: n];
		Section *s = [[r objectForKey: @"section"] nonretainedObjectValue];
		[self selectSectionInBrowser: s];
		[self displaySection: s highlight: [r objectForKey: HVLocQuery]];
		[self recordSection: s];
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
