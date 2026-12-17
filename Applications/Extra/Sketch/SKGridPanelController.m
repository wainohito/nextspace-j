/*
     File: SKTToolPaletteController.m
 */

#import "SKGridPanelController.h"
#import "SKTGrid.h"
#import "SKTWindowController.h"

@implementation SKGridPanelController

+ (id)sharedGridPanelController {
    static SKGridPanelController *sharedGridPanelController = nil;

    if (!sharedGridPanelController) {
        sharedGridPanelController = [[SKGridPanelController allocWithZone:NULL] init];
    }

    return sharedGridPanelController;
}

- (id)init {
    self = [self initWithWindowNibName:@"GridPanel"];
    if (self) {
        [self setWindowFrameAutosaveName:@"GridPanel"];
	      [self setShouldCascadeWindows:NO];
    }
    return self;
}

- (void)windowDidLoad {
    NSWindow *window = [self window];
    NSView *contentView = [window contentView];
    NSEnumerator *e;
    NSView *view;
    NSRect used = NSZeroRect;
    NSRect frame, newFrame;
    CGFloat margin = 12.0;
    CGFloat checkBoxRight = 0.0;

    [super windowDidLoad];

    // The panel in the nib is much larger than its contents and is titled "Panel".
    [window setTitle:NSLocalizedString(@"Grid Options", @"")];

    // Let the check boxes fit their (translated) titles and keep the
    // color well to the right of them.
    e = [[contentView subviews] objectEnumerator];
    while ((view = [e nextObject])) {
        if ([view isKindOfClass:[NSButton class]]) {
            NSRect r = [view frame];
            r.size.width = [[(NSButton *)view cell] cellSize].width;
            [view setFrame:r];
            checkBoxRight = MAX(checkBoxRight, NSMaxX(r));
        }
    }
    e = [[contentView subviews] objectEnumerator];
    while ((view = [e nextObject])) {
        if ([view isKindOfClass:[NSColorWell class]] && NSMinX([view frame]) < checkBoxRight + 8.0) {
            [view setFrameOrigin:NSMakePoint(checkBoxRight + 8.0, NSMinY([view frame]))];
        }
        used = NSIsEmptyRect(used) ? [view frame] : NSUnionRect(used, [view frame]);
    }
    if (NSIsEmptyRect(used)) {
        return;
    }

    // Move the contents to the lower left corner and shrink the panel around them.
    [contentView setAutoresizesSubviews:NO];
    e = [[contentView subviews] objectEnumerator];
    while ((view = [e nextObject])) {
        NSRect r = [view frame];
        r.origin.x += margin - NSMinX(used);
        r.origin.y += margin - NSMinY(used);
        [view setFrame:r];
    }
    frame = [window frame];
    newFrame = [window frameRectForContentRect:
                         NSMakeRect(0, 0, NSWidth(used) + 2 * margin, NSHeight(used) + 2 * margin)];
    newFrame.origin.x = NSMinX(frame);
    newFrame.origin.y = NSMaxY(frame) - NSHeight(newFrame);
    [window setMinSize:newFrame.size];
    [window setFrame:newFrame display:NO];
    [contentView setAutoresizesSubviews:YES];

    [self connectControls];
}


#pragma mark *** NEXTSPACE-J: the controls of the panel ***

// The nib has neither outlets nor actions for the controls: find them (the
// upper check box is "Show Grid", the lower one "Snap to Grid") and connect
// them here.  They act on the grid of the main (document) window.
- (void)connectControls {
    NSEnumerator *e = [[[[self window] contentView] subviews] objectEnumerator];
    NSView *view;
    NSMutableArray *buttons = [NSMutableArray array];

    while ((view = [e nextObject])) {
        if ([view isKindOfClass:[NSColorWell class]]) {
            _colorWell = (NSColorWell *)view;
        } else if ([view isKindOfClass:[NSSlider class]]) {
            _spacingSlider = (NSSlider *)view;
        } else if ([view isKindOfClass:[NSButton class]]) {
            [buttons addObject:view];
        }
    }
    if ([buttons count]==2) {
        NSButton *a = [buttons objectAtIndex:0];
        NSButton *b = [buttons objectAtIndex:1];
        BOOL aIsUpper = NSMinY([a frame]) > NSMinY([b frame]);
        if ([[[self window] contentView] isFlipped]) {
            aIsUpper = !aIsUpper;
        }
        _showButton = aIsUpper ? a : b;
        _snapButton = aIsUpper ? b : a;
    }

    [_showButton setTarget:self];
    [_showButton setAction:@selector(gridShowingChanged:)];
    [_snapButton setTarget:self];
    [_snapButton setAction:@selector(gridConstrainingChanged:)];
    [_spacingSlider setTarget:self];
    [_spacingSlider setAction:@selector(gridSpacingChanged:)];
    [_spacingSlider setContinuous:YES];
    if ([_spacingSlider maxValue] <= [_spacingSlider minValue]) {
        [_spacingSlider setMinValue:0.0];
        [_spacingSlider setMaxValue:50.0];
    }
    [_colorWell setTarget:self];
    [_colorWell setAction:@selector(gridColorChanged:)];

    // Follow the main window and the changes made from the Grid menu.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mainWindowChanged:) name:NSWindowDidBecomeMainNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mainWindowChanged:) name:NSWindowDidResignMainNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mainWindowChanged:) name:NSWindowDidBecomeKeyNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mainWindowChanged:) name:NSWindowWillCloseNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mainWindowChanged:) name:SKTWindowControllerGridDidChangeNotification object:nil];

    [self updateControls];
}


// The window controller of the main window (or of the key window when no
// window is main yet), if it shows a Sketch document.
- (SKTWindowController *)mainWindowController {
    id controller = [[NSApp mainWindow] windowController];
    if (![controller isKindOfClass:[SKTWindowController class]]) {
        controller = [[NSApp keyWindow] windowController];
    }
    return [controller isKindOfClass:[SKTWindowController class]] ? controller : nil;
}


- (void)updateControls {
    SKTWindowController *controller = [self mainWindowController];
    SKTGrid *grid = [controller grid];
    BOOL enabled = (grid!=nil);

    [_showButton setEnabled:enabled];
    [_snapButton setEnabled:enabled];
    [_spacingSlider setEnabled:enabled];
    [_colorWell setEnabled:enabled];
    if (!grid) {
        [_showButton setState:NSOffState];
        [_snapButton setState:NSOffState];
        return;
    }
    [_showButton setState:([grid isAlwaysShown] ? NSOnState : NSOffState)];
    [_snapButton setState:([grid isConstraining] ? NSOnState : NSOffState)];
    [_spacingSlider setDoubleValue:[grid spacing]];
    // Setting the color of an active color well makes the color panel send
    // the action again: don't loop.
    if (![[_colorWell color] isEqual:[grid color]]) {
        _updatingControls = YES;
        [_colorWell setColor:[grid color]];
        _updatingControls = NO;
    }
}


- (void)mainWindowChanged:(NSNotification *)notification {
    // Update once things have settled: a closing window is still the main
    // window while it's being closed, and a new window may become key
    // before it becomes main.
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(updateControls) object:nil];
    [self performSelector:@selector(updateControls) withObject:nil afterDelay:0.0];
}


- (IBAction)gridShowingChanged:(id)sender {
    SKTWindowController *controller = [self mainWindowController];
    [[controller grid] setAlwaysShown:([sender state]==NSOnState)];
    [controller gridDidChange];
}


- (IBAction)gridConstrainingChanged:(id)sender {
    SKTWindowController *controller = [self mainWindowController];
    [[controller grid] setConstraining:([sender state]==NSOnState)];
    [controller gridDidChange];
}


- (IBAction)gridSpacingChanged:(id)sender {
    SKTWindowController *controller = [self mainWindowController];
    [[controller grid] setSpacing:[sender doubleValue]];
    [controller gridDidChange];
}


- (IBAction)gridColorChanged:(id)sender {
    SKTWindowController *controller = [self mainWindowController];
    if (_updatingControls || [[sender color] isEqual:[[controller grid] color]]) {
        return;
    }
    [[controller grid] setColor:[sender color]];
    [controller gridDidChange];
}

@end
