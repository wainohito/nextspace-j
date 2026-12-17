/* -*- mode: objc -*- */
//
// Project: Preferences
//
// Copyright (C) 2014-2019 Sergii Stoian
// Copyright (C) 2022-2023 Andres Morales
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//
// This application is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
// Library General Public License for more details.
//
// You should have received a copy of the GNU General Public
// License along with this library; if not, write to the Free
// Software Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111 USA.
//

#import "TimeView.h"

// Well-known cities, with their places on world.tiff (256x117 pixels, y
// down from the top).  The map is not a regular projection: the places were
// read off the picture itself.
// offered: in the pop-up and picked by a click on the map.  GNUstep pop-up
// menus don't scroll and an item is ~21 pixels high whatever the font: keep
// these to about 36 (one per UTC offset) so the list fits on an 800-pixel
// screen.  The others are only marked when the system is set to them.
// UTC is offered and marked at Greenwich, but a click there picks London.
static const struct {
  NSString *name;
  CGFloat x, y;
  BOOL offered;
} zones[] = {
  {@"Pacific/Pago_Pago", 5, 82, YES},
  {@"Pacific/Honolulu", 13, 53, YES},
  {@"America/Anchorage", 18, 21, YES},
  {@"America/Los_Angeles", 35, 43, YES},
  {@"America/Denver", 44, 38, YES},
  {@"America/Chicago", 57, 36, YES},
  {@"America/Mexico_City", 48, 54, NO},
  {@"America/New_York", 66, 37, YES},
  {@"America/Halifax", 73, 34, YES},
  {@"America/St_Johns", 80, 32, YES},
  {@"America/Sao_Paulo", 88, 89, YES},
  {@"America/Argentina/Buenos_Aires", 79, 98, YES},
  {@"Atlantic/South_Georgia", 93, 114, NO},
  {@"Atlantic/Azores", 100, 40, YES},
  {@"UTC", 112, 25, YES},
  {@"Europe/London", 112, 24, YES},
  {@"Europe/Paris", 116, 29, NO},
  {@"Europe/Berlin", 123, 27, YES},
  {@"Africa/Cairo", 137, 45, YES},
  {@"Europe/Helsinki", 131, 18, YES},
  {@"Europe/Istanbul", 134, 36, YES},
  {@"Europe/Moscow", 140, 22, YES},
  {@"Asia/Tehran", 153, 41, YES},
  {@"Asia/Dubai", 157, 50, YES},
  {@"Asia/Kabul", 169, 42, YES},
  {@"Asia/Karachi", 167, 50, YES},
  {@"Asia/Kolkata", 185, 52, YES},
  {@"Asia/Kathmandu", 183, 48, YES},
  {@"Asia/Dhaka", 187, 51, YES},
  {@"Asia/Yangon", 192, 57, YES},
  {@"Asia/Bangkok", 196, 59, YES},
  {@"Asia/Shanghai", 215, 48, YES},
  {@"Asia/Singapore", 198, 69, NO},
  {@"Australia/Perth", 205, 96, YES},
  {@"Asia/Seoul", 220, 42, NO},
  {@"Asia/Tokyo", 228, 43, YES},
  {@"Australia/Adelaide", 220, 98, YES},
  {@"Australia/Sydney", 229, 97, YES},
  {@"Pacific/Noumea", 243, 88, YES},
  {@"Pacific/Auckland", 246, 100, YES},
  {@"Pacific/Tongatapu", 2, 87, YES},
  {@"Pacific/Kiritimati", 14, 69, NO},
  {nil, 0, 0, NO}};

static const CGFloat kMapWidth = 256, kMapHeight = 117;

@implementation TimeView

+ (NSArray *)zoneNames
{
  NSMutableArray *names = [NSMutableArray array];

  for (int i = 0; zones[i].name != nil; i++) {
    if (zones[i].offered) {
      [names addObject:zones[i].name];
    }
  }
  return names;
}

- (void)dealloc
{
  [image release];
  [selectedZoneName release];
  [clickedZoneName release];
  [super dealloc];
}

- (NSImage *)_image
{
  if (image == nil) {
    NSBundle *bundle = [NSBundle bundleForClass:[self class]];
    image = [[NSImage alloc] initWithContentsOfFile:[bundle pathForResource:@"world"
                                                                     ofType:@"tiff"]];
    if (image == nil) {
      NSLog(@"Date: world.tiff not found");
    }
  }
  return image;
}

// Where the map is drawn: inside a bezel
- (NSRect)_mapRect
{
  return NSInsetRect([self bounds], 2, 2);
}

// Map pixel (y down) -> view point
- (NSPoint)_pointForMapX:(CGFloat)x y:(CGFloat)y
{
  NSRect r = [self _mapRect];

  return NSMakePoint(NSMinX(r) + (x + 0.5) * NSWidth(r) / kMapWidth,
                     NSMaxY(r) - (y + 0.5) * NSHeight(r) / kMapHeight);
}

- (void)drawRect:(NSRect)rect
{
  NSRect mapRect = [self _mapRect];
  NSImage *map = [self _image];

  NSDrawGrayBezel([self bounds], rect);
  if (map) {
    [map drawInRect:mapRect
           fromRect:NSZeroRect
          operation:NSCompositeSourceOver
           fraction:1.0];
  }

  // Selected zone's city: a red dot ringed with white
  for (int i = 0; selectedZoneName && zones[i].name != nil; i++) {
    if ([zones[i].name isEqualToString:selectedZoneName]) {
      NSPoint p = [self _pointForMapX:zones[i].x y:zones[i].y];
      NSBezierPath *dot;

      dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(p.x - 4, p.y - 4, 8, 8)];
      [[NSColor whiteColor] set];
      [dot fill];
      dot = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(p.x - 2.5, p.y - 2.5, 5, 5)];
      [[NSColor redColor] set];
      [dot fill];
      break;
    }
  }
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
  return YES;
}

- (void)mouseDown:(NSEvent *)event
{
  NSPoint p = [self convertPoint:[event locationInWindow] fromView:nil];
  NSRect r = [self _mapRect];
  CGFloat mx, my, best = -1;
  NSString *found = nil;

  if (!NSPointInRect(p, r)) {
    return;
  }
  mx = (p.x - NSMinX(r)) * kMapWidth / NSWidth(r);
  my = (NSMaxY(r) - p.y) * kMapHeight / NSHeight(r);

  // Nearest city; east-west distance counts more (zones follow longitude),
  // and the map wraps around at the date line.
  for (int i = 0; zones[i].name != nil; i++) {
    CGFloat dx, dy, d;
    if (!zones[i].offered || [zones[i].name isEqualToString:@"UTC"]) {
      continue;
    }
    dx = fabs(zones[i].x - mx);
    dx = MIN(dx, kMapWidth - dx);
    dy = (zones[i].y - my) * 0.5;
    d = dx * dx + dy * dy;
    if (best < 0 || d < best) {
      best = d;
      found = zones[i].name;
    }
  }
  if (found) {
    ASSIGN(clickedZoneName, found);
    if (target && action) {
      [NSApp sendAction:action to:target from:self];
    }
  }
}

- (void)setSelectedZoneName:(NSString *)name
{
  ASSIGN(selectedZoneName, name);
  [self setNeedsDisplay:YES];
}

- (NSString *)clickedZoneName
{
  return clickedZoneName;
}

- (void)setTarget:(id)anObject
{
  target = anObject;
}

- (void)setAction:(SEL)aSelector
{
  action = aSelector;
}

@end
