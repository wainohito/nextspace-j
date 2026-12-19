/* NBIMLoader: the bundle's principal class. GNUstep's NSApplication
   loads every bundle listed in the GSAppKitUserBundles default and
   creates an instance of its principal class; this one makes
   +[NSInputManager currentInputManager] return NBInputManager, except in
   the apps in the ExcludedApps setting (the bundle is listed in the
   global domain, so every app loads it).

   Gershwin (X11 back end): the Japanese mode keys (半角/全角, 変換,
   無変換, かな, 英数 ...) give no text, but libs-back's X11 server still
   makes key events of them, with the X keycode as the event's keyCode.
   They are taken in -[NSApplication sendEvent:], before any window sees
   them, and switch the IME in whichever app has the keyboard. */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import "NBInputManager.h"
#import "NBIMEShared.h"
#include <X11/Xlib.h>
#include <X11/XKBlib.h>

@interface NBIMLoader : NSObject
@end

static id
nb_current_input_manager(id self, SEL _cmd)
{
  return [NBInputManager sharedManager];
}

static IMP orig_send_event;

/* The X keysym of an event's key, unshifted (level 0 of group 0): the
   same whatever modifiers are down. 0 when there is no X display. */
static unsigned long
event_keysym(NSEvent *e)
{
  static Display *dpy;
  if (dpy == NULL)
    {
      Class server = NSClassFromString(@"XGServer");
      SEL sel = @selector(xDisplay);
      if (server != Nil && [server respondsToSelector: sel])
	dpy = ((Display *(*)(id, SEL))[server methodForSelector: sel])(server, sel);
      if (dpy == NULL)
	return 0;
    }
  return XkbKeycodeToKeysym(dpy, (KeyCode)[e keyCode], 0, 0);
}

static BOOL
is_mode_keysym(unsigned long sym)
{
  return sym >= 0xff21 && sym <= 0xff34;	/* the Japanese and Korean keysyms */
}

static BOOL
is_command_keysym(unsigned long sym)
{
  return sym == 0xffeb || sym == 0xffec		/* Super_L, Super_R */
    || sym == 0xffe7 || sym == 0xffe8;		/* Meta_L, Meta_R */
}

/* A US keyboard has none of the mode keys: as on a Mac with one, the
   left Command key pressed and let go alone is 英数, the right one かな
   (CommandTap). Another key or a click while it is down, or holding it,
   leaves it the Command key. On X the Mac's Command keys arrive as
   Super_L/Super_R (or Meta), whichever GNUstep modifier they are mapped
   to; the tap is seen in the NSFlagsChanged events they make. */
static unsigned long tap_sym;
static unsigned short tap_code;
static NSTimeInterval tap_time;

static void
command_tap(NSEvent *e, unsigned long sym)
{
  NSTimeInterval now = [e timestamp];	/* the X server's time of the key */
  if (tap_sym == 0)
    {
      tap_sym = sym;			/* pressed */
      tap_code = [e keyCode];
      tap_time = now;
      return;
    }
  if ([e keyCode] != tap_code)
    {
      tap_sym = 0;			/* both Command keys */
      return;
    }
  /* let go */
  if (now - tap_time < 0.6 && [NBIMESetting(@"CommandTap") boolValue])
    [[NBInputManager sharedManager]
      handleModeKeysym: (sym == 0xffeb || sym == 0xffe7) ? 0xff34 : 0xff31];
  tap_sym = 0;
}

/* How a Command key arrives depends on what GNUstep makes of it:
   - as its Help key (Super_L by default): NSKeyDown + NSFlagsChanged when
     pressed, NSFlagsChanged + NSKeyUp when let go;
   - as no modifier at all (Super_R): NSKeyDown, NSKeyUp;
   - as a modifier (GSFirstCommandKey etc.): only NSFlagsChanged, with
     the modifier flag set when pressed and cleared when let go.
   Keys that ever send key events are followed by those alone. */
static NSMutableIndexSet *keyed_codes;
static NSUInteger last_flags;

static void
nb_send_event(id self, SEL _cmd, NSEvent *e)
{
  NSEventType t = [e type];
  if (t == NSKeyDown || t == NSKeyUp)
    {
      unsigned long sym = event_keysym(e);
      NSUInteger mods = [e modifierFlags]
	& (NSControlKeyMask | NSAlternateKeyMask | NSCommandKeyMask);
      if (is_mode_keysym(sym) && mods == 0)
	{
	  tap_sym = 0;
	  if (t == NSKeyDown && ![e isARepeat])
	    [[NBInputManager sharedManager] handleModeKeysym: (unsigned)sym];
	  return;			/* the app never sees these */
	}
      if (is_command_keysym(sym))
	{
	  if (keyed_codes == nil)
	    keyed_codes = [NSMutableIndexSet new];
	  [keyed_codes addIndex: [e keyCode]];
	  if (![e isARepeat])
	    {
	      if (t == NSKeyDown)
		{
		  tap_sym = 0;
		  command_tap(e, sym);	/* pressed */
		}
	      else if (tap_sym != 0)
		command_tap(e, sym);	/* let go */
	    }
	}
      else if (t == NSKeyDown)
	tap_sym = 0;			/* a chord */
    }
  else if (t == NSFlagsChanged)
    {
      unsigned long sym = event_keysym(e);
      NSUInteger flags = [e modifierFlags] & NSDeviceIndependentModifierFlagsMask;
      if (is_command_keysym(sym))
	{
	  if (![keyed_codes containsIndex: [e keyCode]])
	    {
	      BOOL pressed = (flags & ~last_flags) != 0;
	      if (pressed)
		{
		  tap_sym = 0;
		  command_tap(e, sym);
		}
	      else if (tap_sym != 0 && [e keyCode] == tap_code)
		command_tap(e, sym);
	    }
	}
      else
	tap_sym = 0;			/* Shift, Control ... with it */
      last_flags = flags;
    }
  else if (t == NSLeftMouseDown || t == NSRightMouseDown
	   || t == NSOtherMouseDown || t == NSScrollWheel)
    tap_sym = 0;			/* Command-click */
  ((void (*)(id, SEL, NSEvent *))orig_send_event)(self, _cmd, e);
}

static void
take_mode_keys(void)
{
  Method m = class_getInstanceMethod([NSApplication class],
				     @selector(sendEvent:));
  if (m != NULL && orig_send_event == NULL)
    orig_send_event = method_setImplementation(m, (IMP)nb_send_event);
}

@implementation NBIMLoader

- (void) _launched: (NSNotification *)n
{
  [[NSNotificationCenter defaultCenter] removeObserver: self];
  [[NBInputManager sharedManager] postStateIfActive];
}

- (instancetype) init
{
  if ((self = [super init]) != nil)
    {
      static BOOL done;
      if (!done && NBIMEExcludedHere())
	done = YES;
      if (!done)
	{
	  Method m = class_getClassMethod([NSInputManager class],
					  @selector(currentInputManager));
	  if (m != NULL)
	    method_setImplementation(m, (IMP)nb_current_input_manager);
	  take_mode_keys();
	  /* The manager tells the menu bar the app's mode when the app
	     comes in front: it has to be there before the first key. */
	  [[NSNotificationCenter defaultCenter]
	    addObserver: self selector: @selector(_launched:)
		   name: NSApplicationDidFinishLaunchingNotification object: nil];
	  done = YES;
	}
    }
  return self;
}

@end
