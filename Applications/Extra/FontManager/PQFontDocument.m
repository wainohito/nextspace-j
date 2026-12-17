/*
 * PQFontDocument.m - Font Manager
 *
 * Class which represents a font document.
 *
 * Copyright 2007 Isaiah Beerbower.
 *
 * Author: Isaiah Beerbower
 * Created: 11/30/07
 * License: 3-Clause BSD license (see file COPYING)
 */

#import "PQFontDocument.h"
#import "PQFontManager.h"
#import "PQCompat.h"
#ifdef GNUSTEP
#include <fontconfig/fontconfig.h>
#endif

/* NEXTSPACE-J: fonts are installed for the user here (fontconfig) */
static NSString *PQUserFontDirectory(void)
{
	return [NSHomeDirectory() stringByAppendingPathComponent: @".local/share/fonts"];
}

@implementation PQFontDocument

- (id) init
{
	[super init];
	
	fontInfo = [[NSMutableDictionary alloc] init];
	fontInfoIndex = [[NSMutableArray alloc] init];
	faceNames = [[NSMutableArray alloc] init];
	fontName = [[NSString alloc] initWithString: @"Helvetica"];
	
	return self;
}

- (void) awakeFromNib
{
	/* Values that should be set in FontDocument.gorm, but aren't */
	NSTableColumn *keyColumn = [[infoView tableColumns] objectAtIndex: 0];
	NSTableColumn *valueColumn = [[infoView tableColumns] objectAtIndex: 1];
	[[keyColumn headerCell] setTitle: NSLocalizedString(@"Key", @"")];
	[[valueColumn headerCell] setTitle: NSLocalizedString(@"Value", @"")];
	[keyColumn setEditable: NO];
	[valueColumn setEditable: NO];
	[keyColumn setWidth: 128.0];
	[infoView sizeLastColumnToFit];
	[infoView setDataSource: self];
	
	[installAllButton setEnabled: NO];
	[installAllButton setHidden: YES];

	/* NEXTSPACE-J: FontDocument.nib (a Cocoa nib: the .gorm can not be read
	   any more) is not translated by the localization tools and its fonts
	   have no Japanese glyphs: set the labels and the fonts here. */
	{
		NSFont *sys = [NSFont systemFontOfSize: 0];
		NSMutableArray *views = [NSMutableArray arrayWithObject:
			[[tabView window] contentView]];
		int i;

		while ([views count] > 0)
		{
			id v = [views lastObject];
			[views removeLastObject];
			[views addObjectsFromArray: [v subviews]];
			if ([v isKindOfClass: [NSTableView class]])
			{
				NSEnumerator *e = [[v tableColumns] objectEnumerator];
				NSTableColumn *c;
				while ((c = [e nextObject]))
				{
					[[c dataCell] setFont: sys];
				}
			}
			if ([v isKindOfClass: [NSPopUpButton class]])
			{
				/* the sample text menu (not the Unicode blocks) */
				NSArray *known = [NSArray arrayWithObjects:
					@"Paragraph", @"Alphabet", @"Custom", nil];
				NSEnumerator *e = [[v itemArray] objectEnumerator];
				id <NSMenuItem> item;
				while ((item = [e nextObject]))
				{
					if ([known containsObject: [item title]])
					{
						[item setTitle: NSLocalizedString([item title], @"")];
					}
				}
				[v synchronizeTitleAndSelectedItem];
			}
			if ([v isKindOfClass: [NSButton class]]
			         || [v isKindOfClass: [NSPopUpButton class]]
			         || ([v isKindOfClass: [NSTextField class]] && ![v isEditable]))
			{
				[v setFont: [NSFont systemFontOfSize: [[v font] pointSize]]];
			}
		}
		[tabView setFont: sys];
		for (i = 0; i < [tabView numberOfTabViewItems]; i++)
		{
			NSTabViewItem *item = [tabView tabViewItemAtIndex: i];
			[item setLabel: NSLocalizedString([item label], @"")];
		}
	}

	/* A file with several faces (.ttc): choose the face */
	[facePopUpButton removeAllItems];
	if ([faceNames count] > 1)
	{
		NSEnumerator *e = [faceNames objectEnumerator];
		NSString *face;
		while ((face = [e nextObject]))
		{
			[facePopUpButton addItemWithTitle: face];
		}
		[facePopUpButton selectItemWithTitle: fontName];
		[facePopUpButton setTarget: self];
		[facePopUpButton setAction: @selector(selectFace:)];
		[facePopUpButton setEnabled: YES];
		[facePopUpButton setHidden: NO];
	}
	else
	{
		[facePopUpButton setEnabled: NO];
		[facePopUpButton setHidden: YES];
	}

	[self updateInstallButton];
	
	[sampleController setFonts: [NSArray arrayWithObject: fontName]];
	[charactersController setFont: fontName];
	[infoView reloadData];
}

- (void) dealloc
{
	RELEASE(fontName);
	RELEASE(fontPath);
	RELEASE(faceNames);
	RELEASE(fontInfo);
	RELEASE(fontInfoIndex);
	
	[super dealloc];
}

- (void) setFont: (NSString *)newFont
{
	ASSIGN(fontName, newFont);
	
	[sampleController setFonts: [NSArray arrayWithObject: fontName]];
	[charactersController setFont: fontName];
	[self updateInstallButton];
}

- (void) selectFace: (id)sender
{
	NSString *face = [sender titleOfSelectedItem];

	if (face != nil)
	{
		[self setFont: face];
		[self updateFontInfo];
		[infoView reloadData];
	}
}

/* Is the opened file one of the user's installed fonts? */
- (BOOL) isUserFont
{
	NSString *dir = [PQUserFontDirectory() stringByStandardizingPath];
	return [[[fontPath stringByStandardizingPath] stringByDeletingLastPathComponent]
		isEqualToString: dir];
}

- (NSString *) installedPath
{
	return [PQUserFontDirectory() stringByAppendingPathComponent:
		[fontPath lastPathComponent]];
}

- (void) updateInstallButton
{
	if (fontPath == nil)
	{
		/* a font opened from the list: it is installed already */
		[installButton setHidden: YES];
		return;
	}
	if (systemFont && ![self isUserFont])
	{
		[installButton setHidden: NO];
		[installButton setTitle: NSLocalizedString(@"Installed", @"")];
		[installButton setEnabled: NO];
		return;
	}

	[installButton setHidden: NO];
	if ([self isUserFont])
	{
		[installButton setTitle: NSLocalizedString(@"Uninstall", @"")];
		[installButton setEnabled: YES];
	}
	else if ([[NSFileManager defaultManager] fileExistsAtPath: [self installedPath]])
	{
		[installButton setTitle: NSLocalizedString(@"Installed", @"")];
		[installButton setEnabled: NO];
	}
	else
	{
		[installButton setTitle: NSLocalizedString(@"Install", @"")];
		[installButton setEnabled: YES];
	}
}

- (void) updateFontCache
{
	NSTask *task = [[NSTask alloc] init];

	NS_DURING
	{
		[task setLaunchPath: @"/usr/bin/fc-cache"];
		[task setArguments: [NSArray arrayWithObject: PQUserFontDirectory()]];
		[task launch];
		[task waitUntilExit];
	}
	NS_HANDLER
	{
		NSLog(@"fc-cache: %@", localException);
	}
	NS_ENDHANDLER
	RELEASE(task);
}

- (void) installAll: (id)sender
{
}

- (void) install: (id)sender
{
	NSFileManager *fm = [NSFileManager defaultManager];
	NSString *dir = PQUserFontDirectory();

	if (fontPath == nil)
	{
		return;
	}

	if ([self isUserFont])
	{
		if (NSRunAlertPanel(NSLocalizedString(@"Uninstall", @""),
		                    NSLocalizedString(@"Remove %@ from your fonts?", @""),
		                    NSLocalizedString(@"Uninstall", @""),
		                    NSLocalizedString(@"Cancel", @""), nil,
		                    [fontPath lastPathComponent]) != NSAlertDefaultReturn)
		{
			return;
		}
		if (![fm removeFileAtPath: fontPath handler: nil])
		{
			NSRunAlertPanel(NSLocalizedString(@"Uninstall", @""),
			                NSLocalizedString(@"Could not remove %@.", @""),
			                NSLocalizedString(@"OK", @""), nil, nil, fontPath);
			return;
		}
		[self updateFontCache];
		[installButton setTitle: NSLocalizedString(@"Uninstalled", @"")];
		[installButton setEnabled: NO];
		return;
	}

	if (![fm fileExistsAtPath: dir])
	{
		[fm createDirectoryAtPath: dir withIntermediateDirectories: YES
		               attributes: nil error: NULL];
	}
	if (![fm copyPath: fontPath toPath: [self installedPath] handler: nil])
	{
		NSRunAlertPanel(NSLocalizedString(@"Install", @""),
		                NSLocalizedString(@"Could not copy the font to %@.", @""),
		                NSLocalizedString(@"OK", @""), nil, nil, dir);
		return;
	}
	[self updateFontCache];
	[self updateInstallButton];
	NSRunAlertPanel(NSLocalizedString(@"Install", @""),
	                NSLocalizedString(@"%@ was installed. Applications started from now on can use it.", @""),
	                NSLocalizedString(@"OK", @""), nil, nil, [self displayName]);
}

- (int) numberOfRowsInTableView: (NSTableView *)aTableView
{
	return [fontInfoIndex count];
}

- (id) tableView: (NSTableView *)aTableView
	objectValueForTableColumn: (NSTableColumn *)aTableColumn
	           row: (int)rowIndex
{
	if (aTableColumn == [[aTableView tableColumns] objectAtIndex: 0])
	{
		return NSLocalizedString([fontInfoIndex objectAtIndex: rowIndex], @"");
	}
	else
	{
		return [fontInfo objectForKey: [fontInfoIndex objectAtIndex: rowIndex]];
	}
	
	return nil;
}

- (NSString *) windowNibName
{
	return @"FontDocument";
}

- (NSString *)displayName
{
	NSString *name = [[NSFont fontWithName: fontName size: 0] displayName];

	if (name == nil && fontPath != nil)
	{
		name = [fontPath lastPathComponent];
	}
	return (name != nil) ? name : fontName;
}

- (void) updateFontInfo
{
	NSFont *font = [NSFont fontWithName: fontName size: 0];

	[fontInfo removeAllObjects];
	[fontInfoIndex removeAllObjects];

	if ([font displayName])
	{
		[fontInfoIndex addObject: @"Name"];
		[fontInfo setObject: [font displayName] forKey: @"Name"];
	}
	if ([font familyName])
	{
		[fontInfoIndex addObject: @"Family Name"];
		[fontInfo setObject: [font familyName] forKey: @"Family Name"];
	}
	[fontInfoIndex addObject: @"Postscript Name"];
	[fontInfo setObject: fontName forKey: @"Postscript Name"];
	if (fontPath)
	{
		[fontInfoIndex addObject: @"File"];
		[fontInfo setObject: fontPath forKey: @"File"];
	}
}

- (BOOL) readFromFile: (NSString *)fileName ofType: (NSString *)docType
{
#ifdef GNUSTEP
	/* NEXTSPACE-J: let fontconfig (and so the cairo backend) know the file,
	   then read the PostScript names of its faces. */
	const FcChar8 *file = (const FcChar8 *)[fileName fileSystemRepresentation];
	int i, count = 1;

	[faceNames removeAllObjects];
	for (i = 0; i < count; i++)
	{
		FcPattern *pat = FcFreeTypeQuery(file, i, NULL, &count);
		FcChar8 *psname = NULL;

		if (pat == NULL)
		{
			break;
		}
		if (FcPatternGetString(pat, FC_POSTSCRIPT_NAME, 0, &psname) == FcResultMatch)
		{
			[faceNames addObject: [NSString stringWithUTF8String: (char *)psname]];
		}
		FcPatternDestroy(pat);
	}

	if ([faceNames count] == 0)
	{
		return NO;
	}

	/* installed already? */
	systemFont = NO;
	{
		FcFontSet *fs = FcConfigGetFonts(FcConfigGetCurrent(), FcSetSystem);
		const char *real = [[fileName stringByResolvingSymlinksInPath]
			fileSystemRepresentation];
		for (i = 0; fs != NULL && i < fs->nfont && !systemFont; i++)
		{
			FcChar8 *f = NULL;
			if (FcPatternGetString(fs->fonts[i], FC_FILE, 0, &f) == FcResultMatch
			    && (strcmp((char *)f, (char *)file) == 0 || strcmp((char *)f, real) == 0))
			{
				systemFont = YES;
			}
		}
	}

	if (FcConfigAppFontAddFile(FcConfigGetCurrent(), file))
	{
		/* the font list of the backend is made once: make it again */
		[[GSFontEnumerator sharedEnumerator] enumerateFontsAndFamilies];
	}

	ASSIGN(fontName, [faceNames objectAtIndex: 0]);
	ASSIGN(fontPath, fileName);
#else
	ASSIGN(fontName, @"Helvetica"); //TEMP
	ASSIGN(fontPath, fileName);
#endif

	[self updateFontInfo];
	
	return YES;
}

- (void) close
{
	// [[GSFontEnumerator sharedEnumerator] makeFontUnvailable: font]

	[super close];
}

@end
