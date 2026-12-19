/* All Rights reserved */

#include <AppKit/AppKit.h>
#include <Foundation/NSString.h>
#include <Foundation/NSUserDefaults.h>
#include "InnerSpaceController.h"
#include <GNUstepGUI/GSDisplayServer.h>
#include <X11/Xlib.h>
#include <X11/extensions/scrnsaver.h>

#define TIME 0.10

// in gnustep-gui's NSView, not in its header
@interface NSView (InnerSpaceFlush)
- (void) unlockFocusNeedsFlush: (BOOL)flush;
@end

@implementation InnerSpaceController

// interface callbacks
- (void) selectSaver: (id)sender
{
  id module = nil;
  int row = [moduleList selectedRowInColumn: [moduleList selectedColumn]];

  if(row >= 0)
    {
      module = [[self moduleKeys] objectAtIndex: row];
      [defaults setObject: module forKey: @"currentModule"];
      ASSIGN(currentModuleName, module);
      [self loadModule: module];
      // draw on the desktop only when "Run in Background" is on
      if (isInBackground)
        {
          [self doSaverInBackground: self];
        }
    }

  NSDebugLog(@"Called");
  /* insert your code here */
}

- (void) inBackground: (id)sender
{
  isInBackground = ([inBackground state] == NSOnState);
  [defaults setObject:[NSNumber numberWithInt:isInBackground] forKey:@"runInBackgroud"];
  if (isInBackground)
    {
      if (!currentModule && currentModuleName)
        [self loadModule: currentModuleName];
      [self doSaverInBackground: self];
    }
  else if (!isSaverRunning)
    {
      [self stopSaver];
    }
}

- (void) locker: (id)sender
{
  isLocker = ([locker state] == NSOnState);
}

// NEXTSPACE-J: start the saver after "saverDelay" seconds (default 600)
// without input.  The X server's MIT-SCREEN-SAVER extension tells the
// idle time.
- (BOOL) canMeasureIdleTime
{
  Display *dpy = (Display *)[GSCurrentServer() serverDevice];
  int event_base, error_base;

  return (dpy && XScreenSaverQueryExtension(dpy, &event_base, &error_base));
}

- (void) checkIdleTime: (NSTimer *)atimer
{
  Display *dpy = (Display *)[GSCurrentServer() serverDevice];
  XScreenSaverInfo *info;
  NSTimeInterval delay = [defaults floatForKey: @"saverDelay"];
  unsigned long idle;

  if (!isSaver || isSaverRunning || !dpy)
    return;
  if (delay < 10)
    delay = 10;

  info = XScreenSaverAllocInfo();
  if (info == NULL)
    return;
  XScreenSaverQueryInfo(dpy, DefaultRootWindow(dpy), info);
  idle = info->idle;
  XFree(info);

  if (idle >= delay * 1000)
    {
      [self doSaver: self];
    }
}

- (void) updateIdleTimer
{
  if (isSaver && !idleTimer)
    {
      idleTimer = [NSTimer scheduledTimerWithTimeInterval: 5.0
                                                   target: self
                                                 selector: @selector(checkIdleTime:)
                                                 userInfo: nil
                                                  repeats: YES];
      RETAIN(idleTimer);
    }
  else if (!isSaver && idleTimer)
    {
      [idleTimer invalidate];
      RELEASE(idleTimer);
      idleTimer = nil;
    }
}

- (void) saver: (id)sender
{
  isSaver = ([saver state] == NSOnState);
  [defaults setBool: isSaver forKey: @"useAsScreenSaver"];
  [self updateIdleTimer];
}

- (void) doSaver: (id)sender
{
  if (!currentModule && currentModuleName) {
    [self loadModule:currentModuleName];
  }
  if (currentModule) {
    isSaverRunning = YES;
    [self createSaverWindow: NO];
    [saverWindow setLevel: NSScreenSaverWindowLevel];
    [saverWindow setAcceptsMouseMovedEvents: YES];  // moving the mouse ends it
    [self startTimer];
    [NSCursor hide];
  }
}

- (void) doSaverInBackground: (id)sender
{
  [self createSaverWindow: YES];
  [self startTimer];
}

- (void) resetTimer
{
  [self stopTimer];
  [self startTimer];
}

- (void) setSpeed: (id)sender
{
  [defaults setFloat: [speedSlider floatValue] forKey: @"runSpeed"];
  if (timer != nil)
    [self resetTimer];
}

- (void) loadDefaults
{
  NSMutableDictionary *appDefs = [NSMutableDictionary dictionaryWithObjectsAndKeys:
						 @"FlyingDocks",@"currentModule",
					       [NSNumber numberWithFloat: 0.10], @"runSpeed",
					       [NSNumber numberWithInt: 600], @"saverDelay",
					       nil];
  int row = 0;
  float runSpeed;

  defaults = [NSUserDefaults standardUserDefaults];
  [defaults registerDefaults: appDefs];
  
  runSpeed = [defaults floatForKey: @"runSpeed"];
  [speedSlider setFloatValue: runSpeed];

  isInBackground = [[defaults objectForKey:@"runInBackgroud"]intValue];
  [inBackground setState:isInBackground];

  isSaver = [defaults boolForKey: @"useAsScreenSaver"];
  [saver setState: isSaver];

  currentModuleName = RETAIN([defaults stringForKey: @"currentModule"]);
  // NEXTSPACE-J: FlyingDocks is the default; Black if it is missing
  if ([modules objectForKey: currentModuleName] == nil)
    {
      ASSIGN(currentModuleName, @"Black");
    }
  row = [[self moduleKeys] indexOfObject: currentModuleName];
  if(row < [[self moduleKeys] count])
    {
      [moduleList reloadColumn: 0];
      [moduleList selectRow: row inColumn: 0];
    }

}

- (NSMutableDictionary *) modules
{
  return modules;
}

/* NEXTSPACE-J: the name shown for a module: "Name" in its Module.strings,
   in the user's language (else the bundle's name) */
- (NSString *) displayNameOfModule: (NSString *)key
{
  NSString *path = [[modules objectForKey: key] objectForKey: @"Path"];
  NSBundle *b = path ? [NSBundle bundleWithPath: path] : nil;
  NSString *name = [b localizedStringForKey: @"Name" value: nil table: @"Module"];

  if (name == nil || [name isEqualToString: @"Name"])
    name = key;
  return name;
}

/* NEXTSPACE-J: the modules in the order of their names, as listed */
- (NSArray *) moduleKeys
{
  NSMutableArray *keys = [NSMutableArray arrayWithArray: [modules allKeys]];
  NSMutableDictionary *names = [NSMutableDictionary dictionary];
  NSEnumerator *e = [keys objectEnumerator];
  NSString *k;

  while ((k = [e nextObject]) != nil)
    [names setObject: [self displayNameOfModule: k] forKey: k];
  return [keys sortedArrayUsingComparator: ^NSComparisonResult(id a, id b) {
      return [[names objectForKey: a] compare: [names objectForKey: b]
                                      options: NSCaseInsensitiveSearch];
    }];
}

- (void) findModulesInDirectory: (NSString *) directory
{
  NSFileManager *fm = [NSFileManager defaultManager];
  NSArray *files = [fm directoryContentsAtPath: directory];
  NSEnumerator *en = [files objectEnumerator];
  id item = nil;

  NSDebugLog(@"directory = %@",directory);
  while((item = [en nextObject]) != nil)
    {
      NSDebugLog(@"file = %@",item);
      if([[item pathExtension] isEqualToString: @"InnerSpace"])
	{
	  NSString *fullPath = [directory stringByAppendingPathComponent: item];
	  NSMutableDictionary *infoDict = [NSMutableDictionary dictionary];
	  
	  [infoDict setObject: fullPath forKey: @"Path"];

	  [modules setObject: infoDict forKey: [item stringByDeletingPathExtension]];
	  NSDebugLog(@"modules = %@",modules);
	}
    }
}

- (void) findModules
{
  [self findModulesInDirectory: [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent: 
								      @"Resources"]];
  // NEXTSPACE-J: also the modules installed for everyone (the same places
  // as Preferences > Login Window lists)
  [self findModulesInDirectory: @"/Library/Bundles"];
  [self findModulesInDirectory: @"/Library/InnerSpace"];
  [self findModulesInDirectory: [NSHomeDirectory() stringByAppendingPathComponent: 
						  @"/GNUstep/Library/InnerSpace"]];
  [self findModulesInDirectory: [NSHomeDirectory() stringByAppendingPathComponent: 
						  @"/Library/InnerSpace"]];
}

- (void) awakeFromNib
{
  NSEnumerator *e;
  NSView *v;

  modules = RETAIN([NSMutableDictionary dictionary]);
  [self findModules];
  [self loadDefaults];

  // NEXTSPACE-J: Workspace starts "InnerSpace -NXScreenSaverRun YES
  // -NXScreenSaverModule NAME" when the user has been idle for the time set
  // in Preferences > Login Window: show only the saver, quit on input.
  runAsSaver = [[NSUserDefaults standardUserDefaults] boolForKey: @"NXScreenSaverRun"];
  if (runAsSaver)
    {
      [window orderOut: self];
    }
  RETAIN(emptyView); // hold on to this.

  // There is no screen locker: hide its check box (the disabled button
  // below "Screen Saver"; it may have no outlet).
  [locker setHidden: YES];
  isLocker = NO;
  e = [[[saver superview] subviews] objectEnumerator];
  while ((v = [e nextObject]) != nil)
    {
      NSRect sf = [saver frame];
      NSRect f = [v frame];
      if (v != saver && [v isKindOfClass: [NSButton class]]
          && ![(NSButton *)v isEnabled]
          && fabs(NSMinX(f) - NSMinX(sf)) < 6
          && fabs(NSMinY(f) - NSMinY(sf)) < 2 * NSHeight(sf) + 10)
        {
          [v setHidden: YES];
        }
    }

  // The label above the speed slider: as wide as the slider.
  e = [[[speedSlider superview] subviews] objectEnumerator];
  while ((v = [e nextObject]) != nil)
    {
      NSRect sf = [speedSlider frame];
      NSRect f = [v frame];
      if (v != speedSlider && [v isKindOfClass: [NSTextField class]]
          && fabs(NSMinX(f) - NSMinX(sf)) < 6
          && NSMinY(f) >= NSMaxY(sf) - 2 && NSMinY(f) < NSMaxY(sf) + 20
          && NSWidth(f) < NSWidth(sf))
        {
          f.size.width = NSWidth(sf);
          [v setFrame: f];
        }
    }
}

- (void) dealloc
{
  RELEASE(saverWindow);
  RELEASE(timer);
  [idleTimer invalidate];
  RELEASE(idleTimer);
  RELEASE(currentModule);
  RELEASE(modules);
  RELEASE(currentModuleName);
  RELEASE(emptyView);
  
  [super dealloc];
}

- (void) applicationDidFinishLaunching: (NSNotification *)notification
{
  if (runAsSaver)
    {
      NSString *name = [[NSUserDefaults standardUserDefaults]
                         stringForKey: @"NXScreenSaverModule"];

      [window orderOut: self];
      if (name != nil && [modules objectForKey: name] != nil)
        {
          ASSIGN(currentModuleName, name);
        }
      isInBackground = NO;
      [self loadModule: currentModuleName];
      if (currentModule == nil)
        {
          NSLog(@"InnerSpace: no screen saver module %@", currentModuleName);
          [NSApp terminate: self];
          return;
        }
      [self doSaver: self];
      return;
    }

  [[[NSApp iconWindow] contentView] addSubview:iconView];
  [iconView setFrame:NSMakeRect(8, 8, 48, 48)];
  [iconView setNeedsDisplay:YES];

  if (currentModuleName) {
    // shows the module's settings in the preferences
    [self loadModule:currentModuleName];
    if (isInBackground) {
      [self doSaverInBackground: self];
    }
  }

  if ([self canMeasureIdleTime])
    {
      [self updateIdleTimer];
    }
  else
    {
      // no way to know when the user is idle
      [saver setHidden: YES];
      isSaver = NO;
    }
}

- (void) windowWillClose: (NSNotification*) not
{
  if (isInBackground) {
    [self doSaverInBackground: self];
  }
  else {
    if(currentModule) [self _stopModule: currentModule];
    [self stopSaver];
  }
}

- (void) createSaverWindow: (BOOL)desktop
{
  if (saverWindow) {
    [saverWindow close];
    saverWindow = nil;
  }
  NSScreen *screen = [NSScreen mainScreen];
  NSRect frame = [screen frame];
  CGFloat scale = [screen userSpaceScaleFactor];
  int store = NSBackingStoreRetained;

  // NEXTSPACE-J: the screen frame is in pixels, a content rect in points
  if (scale > 0 && scale != 1)
    {
      frame = NSMakeRect(frame.origin.x / scale, frame.origin.y / scale,
                         frame.size.width / scale, frame.size.height / scale);
    }

  // dertermine backing type...
  NS_DURING
  if([currentModule respondsToSelector: @selector(useBufferedWindow)])
    {
      if([currentModule useBufferedWindow])
	{
	  store = NSBackingStoreBuffered;
	}
    }
  NS_HANDLER
    NSLog(@"EXCEPTION: %@",localException);
    store = NSBackingStoreBuffered;
  NS_ENDHANDLER

  // create the window...
  saverWindow = [[SaverWindow alloc] initWithContentRect: frame
                                               styleMask: NSBorderlessWindowMask
				                 backing: store
				                   defer: NO];

  // set some attributes...
  [saverWindow setAction: @selector(stopAndStartSaver) forTarget: self];
  [saverWindow setAutodisplay: YES];
  [saverWindow makeFirstResponder: saverWindow];
  [saverWindow setExcludedFromWindowsMenu: YES];
  [saverWindow setBackgroundColor: [NSColor blackColor]];
  [saverWindow setOneShot:YES];

  // set up the backing store...
  if(store == NSBackingStoreBuffered)
    {
      [saverWindow useOptimizedDrawing: YES];
      [saverWindow setDynamicDepthLimit: YES];
    }

  // run the saver in on the desktop...
  if(desktop)
    {
      [saverWindow setLevel: NSDesktopWindowLevel];
      [saverWindow makeOmnipresent];
    } 
  else
    {
      [saverWindow setLevel: NSScreenSaverWindowLevel];
      [saverWindow makeFullscreen:YES];
    }

  // load the view from the currently active module, if
  // there is one...
  if(currentModule)
    {
      [saverWindow setContentView: currentModule];
      NS_DURING
	if([currentModule respondsToSelector: @selector(willEnterScreenSaverMode)])
	  {
	    [currentModule willEnterScreenSaverMode];
	  }
      NS_HANDLER
	NSLog(@"EXCEPTION while creating saver window %@",localException);
      NS_ENDHANDLER
    }
  
  [saverWindow makeKeyAndOrderFront: self];
}

- (void) destroySaverWindow
{
  [saverWindow close];
  saverWindow = nil;
}

- (void) stopSaver
{
  NSDebugLog(@"%@",[inBackground stringValue]);
  [self destroySaverWindow];
  [self stopTimer];
  NSDebugLog(@"stopping");
}

- (void) stopAndStartSaver
{
  [NSCursor unhide];
  isSaverRunning = NO;
  [self stopSaver];
  if (runAsSaver) {
    [NSApp terminate: self];
    return;
  }
  if (isInBackground) {
    [self doSaverInBackground: self];
  }
}

// timer managment
- (void) startTimer
{
  NSTimeInterval runSpeed = [speedSlider floatValue];
  NSTimeInterval time = runSpeed;

  NS_DURING
    {
      // Some modules may FORCE us to run at a given speed.
      if([currentModule respondsToSelector: @selector(animationDelayTime)])
	{
	  time = [currentModule animationDelayTime];
	}
    }
  NS_HANDLER
    {
      NSLog(@"EXCEPTION: %@", localException);
      time = runSpeed;
    }
  NS_ENDHANDLER
    
  if(![currentModule respondsToSelector: @selector(isBoringScreenSaver)])
    {
      timer = [NSTimer scheduledTimerWithTimeInterval: time
		       target: self
		       selector: @selector(runAnimation:)
		       userInfo: nil
		       repeats: YES];
    }
  else
    {
      // if the screen saver is "boring" it should only run oneStep
      // once.   This means that it will not waste CPU cycles spinning and
      // doing nothing...
      NS_DURING
	// do one frame..
	[currentModule lockFocus];
        if([currentModule respondsToSelector: @selector(didLockFocus)])
	  {
	    [currentModule didLockFocus];
	  }
	[currentModule oneStep];
	[saverWindow flushWindow];
	[currentModule unlockFocus];
      NS_HANDLER
	NSLog(@"EXCEPTION: %@",localException);
      NS_ENDHANDLER      
    }
  RETAIN(timer);
}

- (void) stopTimer
{
  if(timer != nil)
    {
      [timer invalidate];
      RELEASE(timer);
      timer = nil;
    }
}

- (void) runAnimation: (NSTimer *)atimer
{
  if(!saverWindow)
    {
      return;
    }
  else
    {
      NS_DURING
	// do one frame..
	[currentModule lockFocus];
        if([currentModule respondsToSelector: @selector(didLockFocus)])
	  {
	    [currentModule didLockFocus];
	  }
	[currentModule oneStep];
	// NEXTSPACE-J: a module may send only what changed to the screen
	if ([currentModule respondsToSelector: @selector(flushesItself)]
	    && [currentModule flushesItself])
	  {
	    [currentModule unlockFocusNeedsFlush: NO];
	  }
	else
	  {
	    [saverWindow flushWindow];
	    [currentModule unlockFocus];
	  }
      NS_HANDLER
	NSLog(@"EXCEPTION while in running animation: %@",localException);
      NS_ENDHANDLER
    }
}

- (void) _startModule: (ModuleView *)moduleView
{
  NSView *inspectorView = nil;
  NS_DURING
    if([moduleView respondsToSelector: @selector(inspector:)])
      {
	inspectorView = [moduleView inspector: self];
	RETAIN(inspectorView);
	// NSLog(@"inspectorView %@",inspectorView);
	[(NSBox *)controlsView setBorderType: NSGrooveBorder];
	[(NSBox *)controlsView setContentView: inspectorView];
	if([moduleView respondsToSelector: @selector(inspectorInstalled)])
	  {
	    NSLog(@"installed");
	    [moduleView inspectorInstalled];
	  }
      }
    //[self createSaverWindow: YES];
    //[self startTimer];
  NS_HANDLER
    NSLog(@"EXCEPTION: %@",localException);
  NS_ENDHANDLER
}

- (void) _stopModule: (ModuleView *)moduleView
{
  NS_DURING
    if([moduleView respondsToSelector: @selector(inspectorWillBeRemoved)])
      {
	[moduleView inspectorWillBeRemoved];
      }
    [self stopSaver];
  NS_HANDLER
    NSLog(@"EXCEPTION while in _stopModule: %@",localException);
  NS_ENDHANDLER
 
  // Remove the view...
  [(NSBox *)controlsView setContentView: emptyView];
  [(NSBox *)controlsView setBorderType: NSGrooveBorder];
}

- (NSString *) _pathForModule: (NSString *) moduleName
{
  NSString *result = nil;
  NSMutableDictionary *dict;

  if((dict = [modules objectForKey: moduleName]) != nil)
    {
      result = [dict objectForKey: @"Path"];
    }
  return result;
}

- (void) loadModule: (NSString *)moduleName
{
  id newModule = nil;

  if(moduleName)
    {
      NSBundle *bundle = nil;
      Class    theViewClass;
      NSString *bundlePath = [self _pathForModule: moduleName];
      
      NSDebugLog(@"Bundle path = %@",bundlePath);
      bundle = [NSBundle bundleWithPath: bundlePath];
      if(bundle != nil)
	{
	  NSDebugLog(@"Bundle loaded");
	  theViewClass = [bundle principalClass];
	  if(theViewClass != nil)
	    {
	      newModule = [[theViewClass alloc] initWithFrame: [[NSScreen mainScreen] frame]];
	    }
	}
    }
  
  if(newModule != currentModule)
    {
      if(currentModule)
	{
	  [self _stopModule: currentModule];
	}
      
      ASSIGN(currentModule, (ModuleView *)newModule);
      [self _startModule: currentModule];
      [controlsView display];
    }
}
@end

// delegate
@interface InnerSpaceController(BrowserDelegate)
- (BOOL) browser: (NSBrowser*)sender selectRow: (int)row inColumn: (int)column;

- (void) browser: (NSBrowser *)sender createRowsForColumn: (int)column
	inMatrix: (NSMatrix *)matrix;

- (NSString*) browser: (NSBrowser*)sender titleOfColumn: (int)column;

- (void) browser: (NSBrowser *)sender 
 willDisplayCell: (id)cell 
	   atRow: (int)row 
	  column: (int)column;

- (BOOL) browser: (NSBrowser *)sender isColumnValid: (int)column;
@end

@implementation InnerSpaceController(BrowserDelegate)
- (BOOL) browser: (NSBrowser*)sender selectRow: (int)row inColumn: (int)column
{
  return YES;
}

- (void) browser: (NSBrowser *)sender createRowsForColumn: (int)column
	inMatrix: (NSMatrix *)matrix
{
  NSEnumerator     *e = [[self moduleKeys] objectEnumerator];
  NSString    *module = nil;
  NSBrowserCell *cell = nil;
  int i = 0;

  while((module = [e nextObject]) != nil)
    {
      [matrix insertRow: i withCells: nil];
      cell = [matrix cellAtRow: i column: 0];
      [cell setLeaf: YES];
      i++;
      [cell setStringValue: [self displayNameOfModule: module]];
    }
}

- (NSString*) browser: (NSBrowser*)sender titleOfColumn: (int)column
{
  return _(@"Modules");
}

- (void) browser: (NSBrowser *)sender 
 willDisplayCell: (id)cell 
	   atRow: (int)row 
	  column: (int)column
{
}

- (BOOL) browser: (NSBrowser *)sender isColumnValid: (int)column
{
  return NO;
}
@end
