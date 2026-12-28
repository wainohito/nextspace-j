#import <AppKit/AppKit.h>
#include "sensors.h"

/* The sensors by group: name, bar, temperature, maximum */
@interface TempView : NSView
{
  Sensor *sensors;
  int count, ticks;
  int *shown, *maximum;     /* degrees C, by sensor */
  CGFloat *top;             /* of the row, by sensor */
  CGFloat header[NSENSORGROUPS];  /* of the group's title; -1: no such sensors */
  BOOL japanese;
  NSDictionary *nameAttr, *titleAttr, *numberAttr, *maxAttr;
}
- (void) update: (BOOL)all;   /* NO: those that change slowly only at times */
- (void) resetMaximum;
@end
