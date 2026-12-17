/*
 * PQFontDocument.h - Font Manager
 *
 * Class which represents a font document.
 *
 * Copyright 2007 Isaiah Beerbower.
 *
 * Author: Isaiah Beerbower
 * Created: 11/30/07
 * License: 3-Clause BSD license (see file COPYING)
 */

#import <AppKit/AppKit.h>
#ifdef GNUSTEP
#import <GNUstepGUI/GSFontInfo.h>
#else
#import <CoreServices/CoreServices.h>
#endif
#import "PQCharactersController.h"
#import "PQSampleController.h"

@interface PQFontDocument : NSDocument
{
  NSButton *installButton;
  NSButton *installAllButton;
	NSPopUpButton *facePopUpButton;
  NSTableView *infoView;
  NSTabView *tabView;
	NSString *fontName;
	NSString *fontPath;      /* the opened file, nil for an installed font */
	NSMutableArray *faceNames;  /* PostScript names of the faces in fontPath */
	BOOL systemFont;            /* fontPath is one of the fonts fontconfig knows */
	
	PQSampleController *sampleController;
	PQCharactersController *charactersController;
	
	NSMutableDictionary *fontInfo;
	NSMutableArray *fontInfoIndex;
	
#ifndef GNUSTEP
	ATSFontContainerRef fontContainer;
#endif
}

- (void) install: (id)sender;
- (void) installAll: (id)sender;
- (void) selectFace: (id)sender;

- (void) setFont: (NSString *)newFont;
- (void) updateInstallButton;
- (void) updateFontInfo;

@end
