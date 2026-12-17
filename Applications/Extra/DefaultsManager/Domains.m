/*
	Defaults.m

	Controller class for this Preferences module

	Copyright (C) 2002 Fabien VALLON <fabien.vallon@fr.alcove.com>
	Copyright (C) 2003 Dusk to Dawn Computing, Inc.
	Portions Copyright (C) Philippe C. D. Robert

	This program is free software; you can redistribute it and/or
	modify it under the terms of the GNU General Public License as
	published by the Free Software Foundation; either version 2 of
	the License, or (at your option) any later version.

	This program is distributed in the hope that it will be useful,
	but WITHOUT ANY WARRANTY; without even the implied warranty of
	MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.

	See the GNU General Public License for more details.

	You should have received a copy of the GNU General Public
	License along with this program; if not, write to:

		Free Software Foundation, Inc.
		59 Temple Place - Suite 330
		Boston, MA  02111-1307, USA
*/
#include <Foundation/NSDebug.h>
#include <Foundation/NSDictionary.h>
#include <Foundation/NSString.h>
#include <Foundation/NSUserDefaults.h>

#include <AppKit/NSBrowser.h>
#include <AppKit/NSBrowserCell.h>
#include <AppKit/NSImage.h>
#include <AppKit/NSNibLoading.h>
#include <AppKit/NSPanel.h>
#include <AppKit/NSTextContainer.h>
#include <AppKit/NSView.h>
#include <AppKit/AppKit.h>

#include "Domains.h"


@interface Domains (Private)

- (void) nukeDomain: (NSString *)dom;
- (NSString *) askForName: (NSString *)aTitle prompt: (NSString *)aPrompt;
- (NSString *) stringForValue: (id)value;
- (id) valueFromString: (NSString *)text likeValue: (id)old;
- (void) selectDomain: (NSString *)dom key: (NSString *)key;

@end

@implementation Domains

- (id) init
{
	self = [super init];

	if (![NSBundle loadNibNamed: @"Domains" owner: self]) {
		NSLog (@"Defaults: Could not load nib \"Domains\", aborting.");
		return nil;
	}

	defs = [NSUserDefaults standardUserDefaults];

	// do any initialization that can't be done in Gorm yet
	[defaultsBrowser setMaxVisibleColumns: 2];

	[editTextView setHorizontallyResizable: NO];
	[editTextView setVerticallyResizable: YES];
	[editTextView setAutoresizingMask: NSViewHeightSizable];

	[editTextView setTextContainerInset: NSMakeSize(2, 2)];
	[[editTextView textContainer] setHeightTracksTextView: NO];
	[[editTextView textContainer] setWidthTracksTextView: YES];

	[detailsButton setHidden:YES];

	[window setFrameAutosaveName:@"domains_window"];

	return self;
}

- (void) showPanel:(id) sender 
{
	[defaultsBrowser loadColumnZero];
	[window makeKeyAndOrderFront:sender];	
}

- (void) nukeDomain: (NSString *)dom
{
	if (![dom length])
		return;

	[defs removePersistentDomainForName: dom];
	[defs synchronize];
	[defaultsBrowser loadColumnZero];
}

/*
	A small modal panel asking for a name.  Returns nil on cancel.
*/
- (NSString *) askForName: (NSString *)aTitle prompt: (NSString *)aPrompt
{
	NSPanel		*panel;
	NSTextField	*label, *field;
	NSButton	*ok, *cancel;
	NSString	*result = nil;
	NSView		*cv;

	panel = [[NSPanel alloc] initWithContentRect: NSMakeRect(0, 0, 340, 120)
					   styleMask: NSTitledWindowMask
					     backing: NSBackingStoreBuffered
					       defer: YES];
	[panel setTitle: aTitle];
	cv = [panel contentView];

	label = [[NSTextField alloc] initWithFrame: NSMakeRect(12, 84, 316, 20)];
	[label setStringValue: aPrompt];
	[label setEditable: NO];
	[label setSelectable: NO];
	[label setBezeled: NO];
	[label setDrawsBackground: NO];
	[cv addSubview: AUTORELEASE(label)];

	field = [[NSTextField alloc] initWithFrame: NSMakeRect(12, 54, 316, 24)];
	[cv addSubview: AUTORELEASE(field)];

	cancel = [[NSButton alloc] initWithFrame: NSMakeRect(148, 12, 86, 26)];
	[cancel setTitle: _(@"Cancel")];
	[cancel setTarget: NSApp];
	[cancel setAction: @selector(abortModal)];
	[cancel setKeyEquivalent: @"\e"];
	[cv addSubview: AUTORELEASE(cancel)];

	ok = [[NSButton alloc] initWithFrame: NSMakeRect(242, 12, 86, 26)];
	[ok setTitle: _(@"OK")];
	[ok setTarget: NSApp];
	[ok setAction: @selector(stopModal)];
	[ok setKeyEquivalent: @"\r"];
	[cv addSubview: AUTORELEASE(ok)];

	[field setTarget: NSApp];
	[field setAction: @selector(stopModal)];

	[panel center];
	[panel makeFirstResponder: field];
	if ([NSApp runModalForWindow: panel] == NSRunStoppedResponse) {
		result = [[field stringValue] stringByTrimmingCharactersInSet:
				 [NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if (![result length])
			result = nil;
	}
	[panel orderOut: self];
	RELEASE(panel);

	return result;
}

- (void) selectDomain: (NSString *)dom key: (NSString *)key
{
	NSArray		*names;
	NSUInteger	row;

	[defaultsBrowser loadColumnZero];
	names = [[defs persistentDomainNames] sortedArrayUsingSelector: @selector(compare:)];
	row = [names indexOfObject: dom];
	if (row == NSNotFound)
		return;
	[defaultsBrowser selectRow: row inColumn: 0];

	if (key) {
		names = [[[defs persistentDomainForName: dom] allKeys]
				sortedArrayUsingSelector: @selector(compare:)];
		row = [names indexOfObject: key];
		if (row != NSNotFound)
			[defaultsBrowser selectRow: row inColumn: 1];
	}
	[self browserSelectedSomething: defaultsBrowser];
}

static BOOL isBoolNumber(id value)
{
	const char *t = [value objCType];
	return (strcmp(t, @encode(BOOL)) == 0 || strcmp(t, "B") == 0);
}

/*
	Text shown in the editor: strings as they are, numbers as numbers,
	everything else as a property list (GNUstep text format, which keeps
	the types of numbers, dates and data inside arrays and dictionaries).
*/
- (NSString *) stringForValue: (id)value
{
	if ([value isKindOfClass: [NSString class]])
		return value;
	if ([value isKindOfClass: [NSNumber class]]) {
		if (isBoolNumber(value))
			return [value boolValue] ? @"YES" : @"NO";
		return [value stringValue];
	}
	{
		NSData	*d = [NSPropertyListSerialization
				dataFromPropertyList: value
				format: NSPropertyListGNUstepFormat
				errorDescription: NULL];
		if (d) {
			NSString *s = [[NSString alloc] initWithData: d
						encoding: NSUTF8StringEncoding];
			if (s)
				return AUTORELEASE(s);
		}
	}
	return [value description];
}

/*
	Converts the edited text back to an object of the same kind as the
	old value.  Returns nil if the text can't be read that way.
*/
- (id) valueFromString: (NSString *)text likeValue: (id)old
{
	NSString *t = [text stringByTrimmingCharactersInSet:
			    [NSCharacterSet whitespaceAndNewlineCharacterSet]];

	if (old == nil || [old isKindOfClass: [NSString class]])
		return AUTORELEASE([text copy]);

	if ([old isKindOfClass: [NSNumber class]]) {
		NSScanner	*sc = [NSScanner scannerWithString: t];
		NSString	*l = [t lowercaseString];

		if (isBoolNumber(old)) {
			if ([l isEqual: @"yes"] || [l isEqual: @"true"] || [l isEqual: @"1"])
				return [NSNumber numberWithBool: YES];
			if ([l isEqual: @"no"] || [l isEqual: @"false"] || [l isEqual: @"0"])
				return [NSNumber numberWithBool: NO];
			return nil;
		}
		{
			long long	ll;
			double		d;

			if ([sc scanLongLong: &ll] && [sc isAtEnd])
				return [NSNumber numberWithLongLong: ll];
			sc = [NSScanner scannerWithString: t];
			if ([sc scanDouble: &d] && [sc isAtEnd])
				return [NSNumber numberWithDouble: d];
		}
		return nil;
	}

	{
		id	plist = nil;

		NS_DURING
			plist = [NSPropertyListSerialization
				  propertyListFromData: [t dataUsingEncoding: NSUTF8StringEncoding]
				  mutabilityOption: NSPropertyListImmutable
				  format: NULL
				  errorDescription: NULL];
		NS_HANDLER
			plist = nil;
		NS_ENDHANDLER

		if (plist == nil)
			return nil;
		if ([old isKindOfClass: [NSArray class]] && ![plist isKindOfClass: [NSArray class]])
			return nil;
		if ([old isKindOfClass: [NSDictionary class]] && ![plist isKindOfClass: [NSDictionary class]])
			return nil;
		if ([old isKindOfClass: [NSData class]] && ![plist isKindOfClass: [NSData class]])
			return nil;
		if ([old isKindOfClass: [NSDate class]] && ![plist isKindOfClass: [NSDate class]])
			return nil;
		return plist;
	}
}

/*
	Browser delegate methods
*/
- (int) browser: (NSBrowser *)sender numberOfRowsInColumn: (int)column
{
	if (sender != defaultsBrowser)
		return 0;
	switch (column) {
		case 0:
			return [[defs persistentDomainNames] count];

		case 1: {
			NSString	*nm;

			nm = [[defaultsBrowser selectedCellInColumn:0] stringValue];
			return [[defs persistentDomainForName: nm] count];
		}

		default:
			return 0;
	}
}

- (void) browser: (NSBrowser *)sender willDisplayCell: (id)cell
		   atRow: (int)row column: (int)column
{
	if (sender != defaultsBrowser)
		return;

	switch (column) {
		case 0:
			[cell setStringValue: [[[[defs persistentDomainNames] sortedArrayUsingSelector: @selector(compare:)] objectAtIndex: row] description]];
			break;

		case 1: {
			NSString *nm = [[defaultsBrowser selectedCellInColumn: 0] stringValue];
			NSArray *keys = [[[defs persistentDomainForName: nm] allKeys] sortedArrayUsingSelector: @selector(compare:)];
			NSString *_title = [keys objectAtIndex: row];

			[cell setLeaf: YES];
			[cell setStringValue: _title];
			return;
		}
		default:
			return;
	}
}

- (BOOL) browser: (NSBrowser *)sender isColumnValid: (int)column
{
	if (sender != defaultsBrowser)
		return NO;

	// should actually do something here
	return YES;
}


- (NSString *) browser: (NSBrowser *)sender titleOfColumn: (int)column
{
	if (sender != defaultsBrowser)
		return @"";

	switch (column) {
		case 0:
			return _(@"Domains");
		case 1:
			return [[defaultsBrowser selectedCellInColumn: 0] stringValue];
		default:
			NSDebugLog (@"[Defaults -defaultsBrowser:titleOfColumn:]: column range error");
			return @"";
	}
}

- (BOOL) browser: (NSBrowser *)sender selectCellWithString: (NSString *)title
		inColumn: (int)column
{
	if (sender != defaultsBrowser)
		return NO;

	return YES;
}

// Browser action 
- (IBAction) browserSelectedSomething: (id)sender
{
	if (sender != defaultsBrowser)
		return;

	if ([[sender selectedCell] isLeaf]) {
		NSString *selectedKey = [[sender selectedCell] stringValue];
		NSString *domain = [[sender selectedCellInColumn:0] stringValue];
		id selectedValue = [[defs persistentDomainForName: domain] objectForKey: selectedKey];
		[editTextView setString: selectedValue ? [self stringForValue: selectedValue] : @""];
		[editTextView setNeedsDisplay: YES];
    	}
	else {
		[editTextView setString: @""];
		[editTextView setNeedsDisplay: YES];
		NSString *selectedKey = [[sender selectedCell] stringValue];
		if ([selectedKey isEqualToString:@"NSGlobalDomain"]) {
			[detailsButton setHidden:NO];
		}
		else {
			[detailsButton setHidden:YES];
		}

	}
}

/*
	Action methods
*/
- (IBAction) removeDomain: (id)sender
{
	NSString	*dom = [[defaultsBrowser selectedCellInColumn: 0] stringValue];

	if (![dom length]) {
		NSRunAlertPanel(_(@"Alert"),
						_(@"Please select a domain to remove."), _(@"OK"), nil, nil);
		return;
	}

	if (NSRunAlertPanel (_(@"Remove Domain"),
						 _(@"Do you really want to remove the \"%@\" domain?"),
						 _(@"Remove"), _(@"Cancel"), nil,
						 dom) == NS_ALERTDEFAULT) {
		[self nukeDomain: dom];
		return;
	}
}

- (IBAction) removeDefault: (id)sender
{
	NSString	*dom = [[defaultsBrowser selectedCellInColumn: 0] stringValue];
	NSString	*def = [[defaultsBrowser selectedCellInColumn: 1] stringValue];

	if (![dom length]) {
		NSRunAlertPanel(_(@"Alert"),
						_(@"Please select a domain from which to remove defaults."), _(@"OK"), nil, nil);
		return;
	}

	if (![def length]) {
		if (NSRunAlertPanel (_(@"Remove Default"),
							 _(@"Do you really want to remove all defaults from the \"%@\" domain?\n(The domain itself will be removed as well)"),
							 _(@"Remove"), _(@"Cancel"), nil,
							 dom) == NS_ALERTDEFAULT) {
			[self nukeDomain: dom];
			return;
		}
		return;
	}

	if (NSRunAlertPanel (_(@"Remove Default"),
						 _(@"Do you really want to remove the \"%@\" default?"),
						 _(@"Remove"), _(@"Cancel"), nil,
						 def) == NS_ALERTDEFAULT) {
		NSMutableDictionary	*domain = [[[defs persistentDomainForName: dom] mutableCopy] autorelease];

		[domain removeObjectForKey: def];
		[defs setPersistentDomain: domain forName: dom];
		[defs synchronize];
		[defaultsBrowser reloadColumn: 1];

		return;
	}
}

- (IBAction) createDomain: (id)sender
{
	NSString	*dom, *key;

	dom = [self askForName: _(@"Add Domain") prompt: _(@"Name of the new domain:")];
	if (!dom)
		return;
	if ([defs persistentDomainForName: dom]) {
		NSRunAlertPanel(_(@"Add Domain"), _(@"The domain \"%@\" already exists."),
				_(@"OK"), nil, nil, dom);
		[self selectDomain: dom key: nil];
		return;
	}
	/* an empty domain is not kept: ask for its first default */
	key = [self askForName: _(@"Add Default")
			prompt: [NSString stringWithFormat: _(@"Name of the new default in \"%@\":"), dom]];
	if (!key)
		return;

	[defs setPersistentDomain: [NSDictionary dictionaryWithObject: @"" forKey: key]
			  forName: dom];
	[defs synchronize];
	[self selectDomain: dom key: key];
}

- (IBAction) createDefault: (id)sender
{
	NSString		*dom = [[defaultsBrowser selectedCellInColumn: 0] stringValue];
	NSString		*key;
	NSMutableDictionary	*domain;

	if (![dom length]) {
		NSRunAlertPanel(_(@"Alert"),
				_(@"Please select a domain to which to add a default."), _(@"OK"), nil, nil);
		return;
	}

	key = [self askForName: _(@"Add Default")
			prompt: [NSString stringWithFormat: _(@"Name of the new default in \"%@\":"), dom]];
	if (!key)
		return;

	domain = [[[defs persistentDomainForName: dom] mutableCopy] autorelease];
	if (!domain)
		domain = [NSMutableDictionary dictionary];
	if ([domain objectForKey: key]) {
		NSRunAlertPanel(_(@"Add Default"), _(@"The default \"%@\" already exists."),
				_(@"OK"), nil, nil, key);
	}
	else {
		/* a new default starts as an empty string */
		[domain setObject: @"" forKey: key];
		[defs setPersistentDomain: domain forName: dom];
		[defs synchronize];
	}
	[self selectDomain: dom key: key];
}

- (void) saveDefault: (id)sender
{
	NSString			*domainName;
	NSString			*keyName;
	NSMutableDictionary	*domain;

	if (![defaultsBrowser selectedCellInColumn: 1])
		return;

	domainName = [[defaultsBrowser selectedCellInColumn: 0] stringValue];
 	keyName = [[defaultsBrowser selectedCellInColumn: 1] stringValue];
	domain = [[[defs persistentDomainForName: domainName] mutableCopy] autorelease];
	{
		id	old = [domain objectForKey: keyName];
		id	value = [self valueFromString: [editTextView string] likeValue: old];

		if (value == nil) {
			NSString	*kind;

			if ([old isKindOfClass: [NSNumber class]])
				kind = isBoolNumber(old) ? _(@"a boolean (YES or NO)") : _(@"a number");
			else if ([old isKindOfClass: [NSArray class]])
				kind = _(@"an array ( ... )");
			else if ([old isKindOfClass: [NSDictionary class]])
				kind = _(@"a dictionary { ... }");
			else
				kind = _(@"a property list");
			NSRunAlertPanel(_(@"Save"),
					_(@"The value of \"%@\" must be %@.\nThe default was not changed."),
					_(@"OK"), nil, nil, keyName, kind);
			return;
		}
		[domain setObject: value forKey: keyName];
	}
	[defs setPersistentDomain: domain forName: domainName];
	[defs synchronize];
	[editTextView setString: [self stringForValue: [domain objectForKey: keyName]]];
}

- (void) discardDefault: (id)sender
{
	NSString		*keyName = [[defaultsBrowser selectedCellInColumn: 1] stringValue];
	NSString		*domainName = [[defaultsBrowser selectedCellInColumn: 0] stringValue];
	NSDictionary	*domain = [defs persistentDomainForName: domainName];

	if (![defaultsBrowser selectedCellInColumn: 1])
		return;

	[editTextView setString: [self stringForValue: [domain objectForKey: keyName]]];
	[editTextView setNeedsDisplay: YES];
}

/*
	This only exists to get the Domain and Default menu items to auto-activate.
*/
- (void) dummy: (id)sender
{
}

@end
