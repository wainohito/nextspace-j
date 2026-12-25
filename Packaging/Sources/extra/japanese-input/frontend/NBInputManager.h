/* NBInputManager: GNUstep's NSInputManager with a Japanese composer in
   front of it. NBIMLoader makes +[NSInputManager currentInputManager]
   return the shared instance, so every NSResponder's interpretKeyEvents:
   comes here first; keys it doesn't take go on to the normal bindings. */
#import <AppKit/AppKit.h>

/* Posted on the distributed notification center whenever the mode or
   the engine changes and when the app becomes or stops being active, for
   the Dock's Japanese Input extra. userInfo: Enabled (NSNumber BOOL),
   Engine (NSString), Pid (NSNumber), Active (NSNumber BOOL), App
   (NSString). Requests the other way: ...setEnabled (Enabled, Pid),
   ...setEngine (Engine), ...query (the active app answers with state). */
extern NSString * const NBInputMethodStateNotification;

@interface NBInputManager : NSInputManager

+ (instancetype) sharedManager;

@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly) NSString *engine;

- (void) setEnabled: (BOOL)flag;
/* The Japanese keys GNUstep has no character for (NBIMLoader takes them
   from the backend): Zenkaku/Hankaku, Kanji (toggle); Kana, Hiragana,
   Katakana, the Mac's かな (Hangul, LANG1) (on); Eisu, the Mac's 英数
   (Hangul_Hanja, LANG2), Muhenkan (off); Henkan (convert while composing,
   else on). YES when it was one of them. */
- (BOOL) handleModeKeysym: (unsigned)keysym;
/* Tells the menu bar the mode, when the app is the active one. */
- (void) postStateIfActive;
- (void) setEngine: (NSString *)engine;
/* For a view that reads its keys itself instead of interpretKeyEvents:
   (Terminal's TerminalView, which handles setMarkedText:selectedRange:,
   insertText: and firstRectForCharacterRange:): a key down for the
   composer and the toggle key. NO when not taken: the view handles it as
   it does without an input method. */
- (BOOL) handleKeyEvent: (NSEvent *)event client: (id)client;

@end
