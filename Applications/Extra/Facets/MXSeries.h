/*
  MXSeries.h
  The name of the next item in a series, as Improv named new items:
  1月 → 2月, Jan → Feb, 月曜日 → 火曜日, Q1 → Q2, 2026 → 2027,
  2026/12/31 → 2027/1/1, 2026年12月 → 2027年1月, 店1 → 店2.  The step
  comes from the item before when it is in the same series (2020, 2025 →
  2030), else 1.
*/

#import <Foundation/Foundation.h>

/* the name "count" steps after "name" (negative: before); "previous" is
   the item before "name" (nil: none).  nil: "name" is not in a series */
NSString *MXSeriesName(NSString *name, NSString *previous, NSInteger count);
