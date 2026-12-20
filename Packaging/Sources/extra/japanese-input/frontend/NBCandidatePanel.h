/* NBCandidatePanel: the preedit and candidate window, shown at the caret
   (over-the-spot), because GNUstep's NSTextView has no working marked
   text yet. It never becomes key, so typing stays with the client. */
#import <AppKit/AppKit.h>

@interface NBCandidatePanel : NSPanel

+ (instancetype) sharedPanel;

/* preedit: the reading or the chosen candidate; candidates: nil while
   composing; selected: index into candidates. caret: screen rect of the
   caret, the panel goes just below it. */
- (void) showPreedit: (NSString *)preedit
	  candidates: (NSArray *)candidates
	    selected: (NSInteger)selected
	     atCaret: (NSRect)caret;
/* The same with the notes of the candidates ("補正"..., "" none; nil:
   none), Mozlumi's badge (nil: none), and suggestions: the list while
   typing (not numbered, Tab chooses; selected -1 when none is). */
- (void) showPreedit: (NSString *)preedit
	  candidates: (NSArray *)candidates
	       notes: (NSArray *)notes
	    selected: (NSInteger)selected
	       badge: (NSString *)badge
	 suggestions: (BOOL)suggestions
	     atCaret: (NSRect)caret;
- (void) hidePanel;

@end
