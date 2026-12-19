/* NBLearning: the candidates the user chose, by reading, shared by every
   app (~/Library/NBIME/learning.plist, NBIMELearningPath()) and by both
   engines. A segment whose reading was learned gets the learned word
   first; choosing another candidate learns that one instead. */
#import <Foundation/Foundation.h>

@interface NBLearning : NSObject
+ (NBLearning *) sharedLearning;
/* nil when nothing was learned for it (or learning is off). */
- (NSString *) wordForReading: (NSString *)reading;
- (void) learnWord: (NSString *)word forReading: (NSString *)reading;
@end
