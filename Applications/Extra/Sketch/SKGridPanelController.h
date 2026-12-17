/*
     File: SKTGridPanelController.h
 Abstract: A controller to manage the grid panel.
 */

#import <Cocoa/Cocoa.h>

@interface SKGridPanelController : NSWindowController {
    // NEXTSPACE-J: the controls of the panel (the nib has no outlets for them).
    NSButton *_showButton;
    NSButton *_snapButton;
    NSSlider *_spacingSlider;
    NSColorWell *_colorWell;
    BOOL _updatingControls;
}

+ (id)sharedGridPanelController;
@end
