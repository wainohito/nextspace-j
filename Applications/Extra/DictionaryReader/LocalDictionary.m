/*  -*-objc-*-
 *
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

#import <Foundation/Foundation.h>

#import "LocalDictionary.h"



// -----------------------------------


/**
 * This hash map contains all allocated local dictionaries.
 *
 *   - Keys: The names of the dictionary files (NSString*)
 *   - Objects: corresponding LocalDictionary instances
 */
#warning TODO Check for memory leaks in this dictionary.
static NSMutableDictionary* existingDictionaries;


@implementation LocalDictionary


// CLASS INITIALISATION
+(void)initialize
{
    [super initialize];
    
    existingDictionaries = [[NSMutableDictionary alloc] init];
}


// INITIALISATION

/**
 * Initialises the DictionaryHandle from the property list aPropertyList.
 */
-(id) initFromPropertyList: (NSDictionary*) aPropertyList
{
    NSAssert1([aPropertyList objectForKey: @"index file"] != nil,
              @"Property list %@ lacking 'index file' key.", aPropertyList);
    NSAssert1([aPropertyList objectForKey: @"dict file"] != nil,
              @"Property list %@ lacking 'index file' key.", aPropertyList);
    
    if ((self = [super initFromPropertyList: aPropertyList]) != nil) {
        self = [self initWithIndexAtPath: [aPropertyList objectForKey: @"index file"]
                     dictionaryAtPath: [aPropertyList objectForKey: @"dict file"]];
        
        NSString* fname = [aPropertyList objectForKey: @"full name"];
        if (fname != nil) {
            ASSIGN(fullName, fname);
        }
    }
    
    return self;
}

/**
 * Initialises the instance by expanding the given base name using
 * the .dict and .index postfixes and looking it up as resource.
 */
-(id) initWithResourceName: (NSString*) baseName
{
  NSBundle* mainBundle = [NSBundle mainBundle];
  NSString* anIndexFile;
  NSString* aDictFile;
  
  anIndexFile = [mainBundle pathForResource: baseName ofType: @"index"];
  aDictFile = [mainBundle pathForResource: baseName ofType: @"dict"];
  
  NSAssert1(anIndexFile != nil,
	    @"Index resource %@ not found",
	    baseName);
  
  NSAssert1(aDictFile != nil,
	    @"Dict resource %@ not found",
	    baseName);
  
  return [self initWithIndexAtPath: anIndexFile
	       dictionaryAtPath: aDictFile];
}

/**
 * Initialises the instance with the specified Dict-server-style index
 * and dictionary database files.
 */
-(id) initWithIndexAtPath: (NSString*) anIndexFile
	 dictionaryAtPath: (NSString*) aDictFile
{
  LocalDictionary* localDict =
      [existingDictionaries objectForKey: aDictFile];
  
  // In case this object is already allocated, just return
  // the known instance, discarding the allocated object.
  if (localDict != nil) {
      [self release];
      return [[localDict retain] autorelease];
  }
  
  NSAssert1([anIndexFile hasSuffix: @".index"],
            @"Index file \"%@\" has no .index suffix.",
            anIndexFile
  );
  
  NSAssert1([aDictFile hasSuffix: @".dict"]
#ifdef GNUSTEP
            // only GNUstep supports on-the-fly gunzipping right now
            || [aDictFile hasSuffix: @".dz"]
#endif // GNUSTEP
            , @"Dict file \"%@\" has a bad suffix (must be .dict"
#ifdef GNUSTEP
              @" or .dz"
#endif // GNUSTEP
              @").",
              aDictFile
  );
  
  if ((self = [super init]) != nil) {
    ASSIGN(indexFile, anIndexFile);
    ASSIGN(dictFile, aDictFile);
    opened = NO;
    
    [existingDictionaries setObject: self forKey: aDictFile];
  }
  
  return self;
}

/**
 * Returns a dictionary with the specifiled Dict-server-style index and
 * dictionary database files.
 */
+(id) dictionaryWithIndexAtPath: indexFileName
               dictionaryAtPath: fileName
{
  LocalDictionary* localDict =
      [existingDictionaries objectForKey: fileName];
  
  if (localDict != nil) {
    return localDict;
  } else {
    return [[self alloc] initWithIndexAtPath: indexFileName
                            dictionaryAtPath: fileName];
  }
}



// MAIN FUNCTIONALITY

/**
 * Gives away the client identification string to the dictionary handle.
 */
-(void) sendClientString: (NSString*) clientName
{
  // ignored
}

/**
 * Lets the dictionary handle show handle information in the main window.
 */
-(void) handleDescription;
{
  [NSString stringWithFormat: @"Local dictionary %@", dictFile];
}

/**
 * Lets the dictionary handle describe a specific database.
 */
-(void) descriptionForDatabase: (NSString*) aDatabase
{
  // we ignore the argument here
  
  [defWriter writeLine:
	       [NSString stringWithFormat: @"Index file %@", indexFile]];
  [defWriter writeLine:
	       [NSString stringWithFormat: @"Database file %@", dictFile]];
  [defWriter writeLine:
	       (opened)?@"Connection is opened":@"Connection is closed"];
  
  [defWriter writeLine: @"\nDatabase information"];
  
  // newer dictfmt writes the key without hyphens
  [self definitionFor: ([[dictIndex rangesForWord: @"00-database-info"] count] > 0)
			 ? @"00-database-info" : @"00databaseinfo"];
}

/**
 * Lets the dictionary handle print all available definitions
 * for aWord in the main window.
 */
-(void) definitionFor: (NSString*) aWord
{
  NSArray* entries = [self _entriesFor: aWord];

  if ([entries count] > 0) {
    [defWriter writeHeadline:
		 [NSString stringWithFormat: _(@"From %@ (local):"), [self description]]];
    for (NSString* entry in entries) {
      [defWriter writeLine: entry];
    }
  } else {
    // NEXTSPACE-J: offer the headwords that begin with the word
    NSArray* words = [dictIndex wordsWithPrefix: aWord max: 12];

    if ([words count] > 0) {
      NSMutableArray* links = [NSMutableArray array];
      for (NSString* w in words) {
        [links addObject: [NSString stringWithFormat: @"{%@}", w]];
      }
      [defWriter writeHeadline:
		   [NSString stringWithFormat: _(@"No results from %@"), [self description]]];
      [defWriter writeLine:
		   [NSString stringWithFormat: _(@"Words beginning with it: %@"),
			     [links componentsJoinedByString: @", "]]];
    }
  }
}

/**
 * Lets the dictionary handle print the defintion for aWord
 * in a specific dictionary. (Note: The dictionary handle may
 * represent multiple dictionaries.)
 *
 * This implementation just calls definitionFor:.
 */
-(void) definitionFor: (NSString*) aWord
	 inDictionary: (NSString*) aDict
{
  [self definitionFor: aWord];
}


// the text of an entry: UTF-8, else ISO Latin 1 (older databases)
-(NSString*) _stringFromData: (NSData*) data
{
  NSString* s = [[NSString alloc] initWithData: data
                                      encoding: NSUTF8StringEncoding];
  if (s == nil) {
    s = [[NSString alloc] initWithData: data
                              encoding: NSISOLatin1StringEncoding];
  }
  return AUTORELEASE(s);
}

/**
 * Returns the entries for aWord (all of them: a headword can have more
 * than one), as strings.
 */
-(NSArray*) _entriesFor: (NSString*) aWord
{
  NSMutableArray* entries = [NSMutableArray array];
  NSArray* ranges;

  NSAssert1(dictData != nil, @"Dictionary file %@ not opened!", dictFile);
  ranges = [dictIndex rangesForWord: aWord];
  if ([ranges count] == 0 && [aWord rangeOfString: @"-"].location != NSNotFound) {
    // try without -
    ranges = [dictIndex rangesForWord:
		      [aWord stringByReplacingOccurrencesOfString: @"-" withString: @""]];
  }
  for (NSValue* v in ranges) {
    NSRange r = [v rangeValue];
    NSData* data = [dictData dataAtOffset: r.location length: r.length];
    NSString* entry = (data != nil) ? [self _stringFromData: data] : nil;

    if (entry != nil) {
      [entries addObject: entry];
    }
  }
  return entries;
}

/**
 * Returns a dictionary entry from the file as a string. If not present,
 * nil is returned.
 */
-(NSString*) _getEntryFor: (NSString*) aWord
{
  NSArray* entries = [self _entriesFor: aWord];

  return ([entries count] > 0) ? [entries objectAtIndex: 0] : nil;
}

// the name of the database: its 00-database-short entry (written
// 00databaseshort by newer dictfmt), less the line with the key
-(NSString*) _shortName
{
  NSString* entry = [self _getEntryFor: @"00-database-short"];

  if (entry == nil) {
    entry = [self _getEntryFor: @"00databaseshort"];
  }
  for (NSString* line in [entry componentsSeparatedByString: @"\n"]) {
    line = [line stringByTrimmingCharactersInSet:
		   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([line length] > 0 && ![line hasPrefix: @"00-database"]
        && ![line hasPrefix: @"00database"]) {
      return line;
    }
  }
  return nil;
}


// SETTING UP THE CONNECTION

/**
 * Opens the dictionary handle. Needs to be done before asking for
 * definitions.
 *
 * NEXTSPACE-J: the index is searched in place (mapped), and the dictionary
 * text is read as needed (dictzip chunk by chunk), so that a large
 * dictionary opens at once.
 */
-(void)open
{
  NSString* name;

  if (opened == YES)
    return;

  dictIndex = [[DictIndex alloc] initWithPath: indexFile];
  NSAssert1(dictIndex != nil, @"Index file %@ could not be opened!", indexFile);

  dictData = [[DictData alloc] initWithPath: dictFile];
  NSAssert1(dictData != nil,
	    @"Couldn't open the file handle for %@", dictFile);

  name = [self _shortName];
  if (name != nil) {
    ASSIGN(fullName, name);
  }

  // that's it, we've opened the database!
  opened = YES;
}

/**
 * Closes the dictionary handle. Implementing classes may close
 * network connections here.
 */
-(void)close
{
  DESTROY(dictData);
  DESTROY(dictIndex);
  opened = NO;
}

-(void) dealloc
{
  [self close];
  DESTROY(indexFile);
  DESTROY(dictFile);
  DESTROY(fullName);
  DESTROY(defWriter);
  [super dealloc];
}

/**
 * Provides the dictionary handle with a definition writer to write
 * its word definitions to.
 */
-(void) setDefinitionWriter: (id<DefinitionWriter>) aDefinitionWriter
{
  ASSIGN(defWriter, aDefinitionWriter);
}

/**
 * Returns a short property list used for storing short information about this
 * dictionary handle.
 */
-(NSDictionary*) shortPropertyList
{
    NSMutableDictionary* result = [super shortPropertyList];
    
    [result setObject: indexFile forKey: @"index file"];
    [result setObject: dictFile forKey: @"dict file"];
    
    if (fullName != nil) {
        [result setObject: fullName forKey: @"full name"];
    }
    
    return result;
}

-(NSString*) location
{
  return [self description];
}

-(void) setLocation:(NSString*) loc
{
}

-(NSString*) description
{
  if (fullName == nil) {
    // e.g. jargon, freedict-eng-jpn
    NSString* base = [dictFile lastPathComponent];
    if ([base hasSuffix: @".dz"]) base = [base stringByDeletingPathExtension];
    return [base stringByDeletingPathExtension];
  } else {
    return fullName;
  }
}
@end
