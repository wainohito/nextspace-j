/*
 *  Dictionary Reader - A Dict client for GNUstep
 *  Copyright (C) 2026 NEXTSPACE-J
 *
 *  This program is free software; you can redistribute it and/or modify
 *  it under the terms of the GNU General Public License version 2 as
 *  published by the Free Software Foundation.
 */

#import <Foundation/Foundation.h>

/**
 * The text of a dictd database file: plain (.dict), dictzip (.dict.dz:
 * gzip with a table of separately compressed chunks, read chunk by chunk)
 * or plain gzip (read whole once).
 */
@interface DictData : NSObject
{
  NSData *file;        // the file, mapped
  NSData *whole;       // plain text: the file, or a gzip file unpacked
  unsigned chunkLength;
  NSUInteger chunkCount;
  NSUInteger *chunkStart;  // chunkCount+1 offsets in file
  NSUInteger cachedChunk;  // the last chunk unpacked
  NSMutableData *cache;
}

- (id)initWithPath:(NSString *)path;
- (NSData *)dataAtOffset:(NSUInteger)offset length:(NSUInteger)length;

@end

/**
 * Searching a dictd index (lines "headword TAB offset TAB length", base64
 * numbers). Case is ignored for ASCII letters.
 */
@interface DictIndex : NSObject
{
  NSData *data;
}

- (id)initWithPath:(NSString *)path;
/** NSValue ranges (offset, length) of the entries for word */
- (NSArray *)rangesForWord:(NSString *)word;
/** up to max headwords that begin with prefix (not the prefix itself) */
- (NSArray *)wordsWithPrefix:(NSString *)prefix max:(NSUInteger)max;

@end
