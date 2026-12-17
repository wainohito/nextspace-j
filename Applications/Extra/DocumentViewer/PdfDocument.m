/*
   Project: WebBrowser

   Copyright (C) 2020 Free Software Foundation

   Author: onflapp

   Created: 2020-07-22 12:41:08 +0300 by root

   This application is free software; you can redistribute it and/or
   modify it under the terms of the GNU General Public
   License as published by the Free Software Foundation; either
   version 2 of the License, or (at your option) any later version.

   This application is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
   Library General Public License for more details.

   You should have received a copy of the GNU General Public
   License along with this library; if not, write to the Free
   Software Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111 USA.
*/

#import "PdfDocument.h"

@implementation PdfDocument

- (id) init {
  self = [super init];
  [NSBundle loadNibNamed:@"PdfDocument" owner:self];
  
  [super initNavigation];
  return self;
}

- (void) dealloc {
  [super dealloc];
}

- (void) loadFile:(NSString*) path {
  [window setTitle:path];

  ASSIGN (fileName, path);
  if (![pdfView loadFile:path]) {
    [statusField setStringValue:@""];
    return;
  }

  [self displayNavigation];
  [self displayPage:1];
}

- (void) displayPage:(NSInteger) page {
  if ([self pageCount] < 1) return;

  page = [self validPage:page];
  pageToShow = page;
  [super displayPage:page];
  [statusField setStringValue:[NSString stringWithFormat:_(@"Page %ld of %ld"),
                                        (long)page, (long)[self pageCount]]];

  /* render after the click has been handled; a newer request replaces an
     older one that has not been drawn yet */
  if (isWorking) return;
  isWorking = YES;
  [self performSelector:@selector(refreshCurrentPage) withObject:nil afterDelay:0.0
                inModes:[NSArray arrayWithObjects:NSDefaultRunLoopMode,
                                 NSModalPanelRunLoopMode,
                                 NSEventTrackingRunLoopMode, nil]];
}

- (void) refreshCurrentPage {
  isWorking = NO;
  [pdfView displayPage:pageToShow];
  [window displayIfNeeded];
}

- (NSInteger) currentPage {
  return [pdfView displayedPage];
}

- (NSInteger) pageCount {
  return [pdfView countPages];
}

@end
