/* -*- mode: objc -*- */
//
// Project: Preferences
//
// NEXTSPACE-J: Japanese Input - the settings of NBInputMethod (Mozc and
// Mozlumi), the user dictionary, the learning and the applications left
// out.
//
// This application is free software; you can redistribute it and/or
// modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation; either
// version 2 of the License, or (at your option) any later version.
//

#import <AppKit/AppKit.h>
#import <Preferences.h>

@interface JapaneseInputPrefs : NSObject <PrefsModule>
{
  NSView *view;
  NSView *frameView;  // the module's area in the window: view in its centre
  NSImage *image;
  NSTimer *timer;

  NSPopUpButton *enginePopUp;
  NSTextField *engineField;   // what the engine does
  NSTextField *stateField;    // running or not
  NSButton *restartButton;

  NSPopUpButton *punctuationPopUp, *spacePopUp, *toggleKeyPopUp;
  NSButton *learningSwitch, *commandTapSwitch, *startSwitch;

  // the user dictionary
  NSPanel *dictPanel;
  NSTableView *dictTable;
  NSTextField *readingField, *wordField, *dictNote;
  NSPopUpButton *kindPopUp;
  NSMutableArray *words;      // dictionaries: Reading, Word, Kind

  // the applications left out
  NSPanel *appsPanel;
  NSTableView *appsTable;
  NSTextField *appField;
  NSMutableArray *apps;

  // the keys
  NSPanel *keysPanel;

  // the suggestions while typing and Mozlumi's typo fixes
  NSButton *suggestButton;
  NSPanel *suggestPanel;
  NSPopUpButton *suggestCountPopUp, *strengthPopUp;
  NSButton *typoSwitches[5];  // TypoCorrection, Suggest, Convert, Enter, Learn
}
@end
