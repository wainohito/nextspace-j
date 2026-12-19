/*
 *  Dictionary Reader - A Dict client for GNUstep
 *  Copyright (C) 2026 NEXTSPACE-J
 *
 *  This program is free software; you can redistribute it and/or modify
 *  it under the terms of the GNU General Public License version 2 as
 *  published by the Free Software Foundation.
 */

#import "DictData.h"
#include <string.h>
#include <zlib.h>

@implementation DictData

- (void)_readDictzipHeader
{
  const unsigned char *b = [file bytes];
  NSUInteger n = [file length];
  NSUInteger pos = 10;
  unsigned flags;

  if (n < 18 || b[0] != 0x1f || b[1] != 0x8b || b[2] != 8) {
    return;
  }
  flags = b[3];
  if (flags & 4) {  // FEXTRA: look for the "RA" (random access) field
    NSUInteger xlen = b[pos] | (b[pos + 1] << 8);
    NSUInteger x = pos + 2, xend = pos + 2 + xlen;

    if (xend > n) {
      return;
    }
    while (x + 4 <= xend) {
      NSUInteger len = b[x + 2] | (b[x + 3] << 8);
      if (b[x] == 'R' && b[x + 1] == 'A' && len >= 6 && x + 4 + len <= xend) {
        const unsigned char *ra = b + x + 4;
        NSUInteger count = ra[4] | (ra[5] << 8);
        if (6 + 2 * count <= len) {
          chunkLength = ra[2] | (ra[3] << 8);
          chunkCount = count;
          chunkStart = malloc(sizeof(NSUInteger) * (count + 1));
          chunkStart[0] = 0;
          for (NSUInteger i = 0; i < count; i++) {
            chunkStart[i + 1] = chunkStart[i] + (ra[6 + 2 * i] | (ra[7 + 2 * i] << 8));
          }
        }
      }
      x += 4 + len;
    }
    pos = xend;
  }
  if (flags & 8) {  // FNAME
    while (pos < n && b[pos] != 0) pos++;
    pos++;
  }
  if (flags & 16) {  // FCOMMENT
    while (pos < n && b[pos] != 0) pos++;
    pos++;
  }
  if (flags & 2) {  // FHCRC
    pos += 2;
  }
  if (chunkStart != NULL) {
    for (NSUInteger i = 0; i <= chunkCount; i++) {
      chunkStart[i] += pos;
    }
    if (chunkLength == 0 || chunkStart[chunkCount] > n) {
      free(chunkStart);
      chunkStart = NULL;
      chunkCount = 0;
    }
  }
}

// a gzip file without the table: unpack it whole
- (NSData *)_gunzip
{
  NSMutableData *out = [NSMutableData dataWithCapacity:[file length] * 4];
  unsigned char buf[65536];
  z_stream z;
  int rv;

  memset(&z, 0, sizeof(z));
  if (inflateInit2(&z, 15 + 32) != Z_OK) {
    return nil;
  }
  z.next_in = (Bytef *)[file bytes];
  z.avail_in = (uInt)[file length];
  do {
    z.next_out = buf;
    z.avail_out = sizeof(buf);
    rv = inflate(&z, Z_NO_FLUSH);
    [out appendBytes:buf length:sizeof(buf) - z.avail_out];
  } while (rv == Z_OK);
  inflateEnd(&z);
  return (rv == Z_STREAM_END) ? out : nil;
}

- (id)initWithPath:(NSString *)path
{
  if ((self = [super init]) == nil) {
    return nil;
  }
  file = [[NSData alloc] initWithContentsOfMappedFile:path];
  if (file == nil) {
    [self release];
    return nil;
  }
  cachedChunk = NSNotFound;
  [self _readDictzipHeader];
  if (chunkStart == NULL) {
    const unsigned char *b = [file bytes];
    if ([file length] > 2 && b[0] == 0x1f && b[1] == 0x8b) {
      whole = [[self _gunzip] retain];
    } else {
      whole = [file retain];
    }
    if (whole == nil) {
      [self release];
      return nil;
    }
  }
  return self;
}

- (void)dealloc
{
  if (chunkStart) {
    free(chunkStart);
  }
  [file release];
  [whole release];
  [cache release];
  [super dealloc];
}

// chunk i, unpacked (kept until another chunk is asked for)
- (NSData *)_chunk:(NSUInteger)i
{
  z_stream z;
  int rv;

  if (i == cachedChunk) {
    return cache;
  }
  if (cache == nil) {
    cache = [[NSMutableData alloc] initWithLength:chunkLength];
  }
  [cache setLength:chunkLength];
  memset(&z, 0, sizeof(z));
  if (inflateInit2(&z, -15) != Z_OK) {
    return nil;
  }
  z.next_in = (Bytef *)[file bytes] + chunkStart[i];
  z.avail_in = (uInt)(chunkStart[i + 1] - chunkStart[i]);
  z.next_out = [cache mutableBytes];
  z.avail_out = chunkLength;
  rv = inflate(&z, Z_SYNC_FLUSH);
  inflateEnd(&z);
  if (rv != Z_OK && rv != Z_STREAM_END && rv != Z_BUF_ERROR) {
    cachedChunk = NSNotFound;
    return nil;
  }
  [cache setLength:chunkLength - z.avail_out];
  cachedChunk = i;
  return cache;
}

- (NSData *)dataAtOffset:(NSUInteger)offset length:(NSUInteger)length
{
  if (whole != nil) {
    if (offset >= [whole length]) {
      return nil;
    }
    if (offset + length > [whole length]) {
      length = [whole length] - offset;
    }
    return [whole subdataWithRange:NSMakeRange(offset, length)];
  } else {
    NSMutableData *out = [NSMutableData dataWithCapacity:length];
    NSUInteger end = offset + length;

    for (NSUInteger i = offset / chunkLength; i < chunkCount && offset < end; i++) {
      NSData *c = [self _chunk:i];
      NSUInteger base = i * chunkLength;
      NSUInteger from = offset - base;
      NSUInteger to = MIN(end - base, [c length]);

      if (c == nil || from >= to) {
        break;
      }
      [out appendBytes:(const char *)[c bytes] + from length:to - from];
      offset = base + to;
    }
    return out;
  }
}

@end


@implementation DictIndex

- (id)initWithPath:(NSString *)path
{
  if ((self = [super init]) != nil) {
    data = [[NSData alloc] initWithContentsOfMappedFile:path];
    if (data == nil) {
      [self release];
      return nil;
    }
  }
  return self;
}

- (void)dealloc
{
  [data release];
  [super dealloc];
}

static inline unsigned char fold(unsigned char c)
{
  return (c >= 'A' && c <= 'Z') ? (unsigned char)(c + 32) : c;
}

static BOOL sameFolded(const unsigned char *a, const unsigned char *b, size_t n)
{
  for (size_t i = 0; i < n; i++) {
    if (fold(a[i]) != fold(b[i])) {
      return NO;
    }
  }
  return YES;
}

// a dictd base64 number; p is moved past it
static NSUInteger b64(const unsigned char **p, const unsigned char *end)
{
  NSUInteger v = 0;
  const unsigned char *s = *p;

  for (; s < end; s++) {
    unsigned c = *s, d;
    if (c >= 'A' && c <= 'Z') d = c - 'A';
    else if (c >= 'a' && c <= 'z') d = c - 'a' + 26;
    else if (c >= '0' && c <= '9') d = c - '0' + 52;
    else if (c == '+') d = 62;
    else if (c == '/') d = 63;
    else break;
    v = v * 64 + d;
  }
  *p = s;
  return v;
}

// Goes through the index: calls found() for each headword equal to the word
// (or beginning with it, if prefix); stops when found() returns NO.
- (void)_scan:(NSString *)word prefix:(BOOL)prefix
        found:(BOOL (^)(const unsigned char *head, size_t len,
                        const unsigned char *rest, const unsigned char *eol))found
{
  const char *q = [word UTF8String];
  size_t qlen = q ? strlen(q) : 0;
  const unsigned char *s = [data bytes];
  const unsigned char *end = s + [data length];
  unsigned char q0;

  if (qlen == 0) {
    return;
  }
  q0 = fold((unsigned char)q[0]);
  while (s < end) {
    const unsigned char *eol = memchr(s, '\n', end - s);
    if (eol == NULL) {
      eol = end;
    }
    if (fold(*s) == q0) {
      const unsigned char *tab = memchr(s, '\t', eol - s);
      if (tab != NULL) {
        size_t len = tab - s;
        if ((prefix ? len > qlen : len == qlen) &&
            sameFolded(s, (const unsigned char *)q, qlen)) {
          if (!found(s, len, tab + 1, eol)) {
            return;
          }
        }
      }
    }
    s = eol + 1;
  }
}

- (NSArray *)rangesForWord:(NSString *)word
{
  NSMutableArray *ranges = [NSMutableArray array];

  [self _scan:word prefix:NO
        found:^BOOL(const unsigned char *head, size_t len,
                    const unsigned char *rest, const unsigned char *eol) {
      NSUInteger offset = b64(&rest, eol);
      NSUInteger length;
      if (rest < eol && *rest == '\t') {
        rest++;
        length = b64(&rest, eol);
        NSValue *r = [NSValue valueWithRange:NSMakeRange(offset, length)];
        if (![ranges containsObject:r]) {
          [ranges addObject:r];
        }
      }
      return YES;
    }];
  return ranges;
}

- (NSArray *)wordsWithPrefix:(NSString *)prefix max:(NSUInteger)max
{
  NSMutableArray *words = [NSMutableArray array];

  [self _scan:prefix prefix:YES
        found:^BOOL(const unsigned char *head, size_t len,
                    const unsigned char *rest, const unsigned char *eol) {
      NSString *w = [[NSString alloc] initWithBytes:head length:len
                                           encoding:NSUTF8StringEncoding];
      if (w != nil && ![w hasPrefix:@"00"] && ![words containsObject:w]) {
        [words addObject:w];
      }
      [w release];
      return [words count] < max;
    }];
  return words;
}

@end
