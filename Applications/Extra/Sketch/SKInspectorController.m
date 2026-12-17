/*
     File: SKTToolPaletteController.m
 Abstract: A controller to manage the tools palette.
 */

#import "SKInspectorController.h"
#import "SKTGraphic.h"

@implementation SKInspectorController

+ (id)sharedInspectorController {
    static SKInspectorController *sharedInspectorController = nil;

    if (!sharedInspectorController) {
        sharedInspectorController = [[SKInspectorController allocWithZone:NULL] init];
    }

    return sharedInspectorController;
}

- (id)init {
    self = [self initWithWindowNibName:@"Inspector"];
    if (self) {
        [self setWindowFrameAutosaveName:@"Inspector"];
    }
    return self;
}

- (void)windowDidLoad {
    [super windowDidLoad];
    // The position and size fields have no action in the nib.
    [boundsXField setTarget:self];
    [boundsXField setAction:@selector(updateSelection:)];
    [boundsYField setTarget:self];
    [boundsYField setAction:@selector(updateSelection:)];
    [boundsWField setTarget:self];
    [boundsWField setAction:@selector(updateSelection:)];
    [boundsHField setTarget:self];
    [boundsHField setAction:@selector(updateSelection:)];
    [self refreshSelection];
}

// Show the position and size of the selected graphic (only when exactly one is selected).
- (void)refreshBounds:(NSArray *)sel {
    NSArray *fields = [NSArray arrayWithObjects:boundsXField, boundsYField, boundsWField, boundsHField, nil];
    BOOL single = ([sel count] == 1);
    NSRect r = single ? [[sel objectAtIndex:0] bounds] : NSZeroRect;
    CGFloat vals[4] = { r.origin.x, r.origin.y, r.size.width, r.size.height };
    NSUInteger i;

    for (i = 0; i < [fields count]; i++) {
        NSTextField *f = [fields objectAtIndex:i];
        if (single) {
            [f setStringValue:[NSString stringWithFormat:@"%ld", (long)lround(vals[i])]];
        }
        else {
            [f setStringValue:@""];
        }
        [f setEnabled:single];
    }
}

- (BOOL)isSelectingLineColor {
    return [lineColorWell isActive];
}

- (BOOL)isSelectingFillColor {
    return [fillColorWell isActive];
}

- (void)refreshSelection {
    NSArray* sel = [NSApp valueForKeyPath:@"mainWindow.windowController.graphicsController.selectedObjects"];
    [fillButtton setState:0];
    [lineButtton setState:0];
    [lineWidthSlider setIntegerValue:1];
    [lineWidthField setIntegerValue:1];
    [self refreshBounds:sel];

    for (id it in sel) {
        if ([[it valueForKey:SKTGraphicIsDrawingFillKey] integerValue]) {
            [fillButtton     setState:1];
            [fillColorWell   setColor:[it valueForKey:SKTGraphicFillColorKey]];
        }
        if ([[it valueForKey:SKTGraphicIsDrawingStrokeKey] integerValue]) {
            [lineButtton     setState:1];
            [lineColorWell   setColor:[it valueForKey:SKTGraphicStrokeColorKey]];
            NSInteger val = [[it valueForKey:SKTGraphicStrokeWidthKey] integerValue];
            if (val) {
                [lineWidthField  setIntegerValue:val];
                [lineWidthSlider setIntegerValue:val];
            }
        }
    }
}

- (IBAction)updateSelection:(id) sender {
    id sel = [NSApp valueForKeyPath:@"mainWindow.windowController.graphicsController.selectedObjects"];
    id ctrl = [NSApp valueForKeyPath:@"mainWindow.windowController"];

    if (sender == fillColorWell) {
        [fillButtton setState:1];
        for (id it in sel) {
            [it setValue:[NSNumber numberWithInteger:1] forKey:SKTGraphicIsDrawingFillKey];
            [it setValue:[fillColorWell color] forKey:SKTGraphicFillColorKey];
        }
    }
    else if (sender == fillButtton) {
        for (id it in sel) {
            [it setValue:[NSNumber numberWithInteger:[fillButtton state]] forKey:SKTGraphicIsDrawingFillKey];
            [it setValue:[fillColorWell color] forKey:SKTGraphicFillColorKey];
        }
    }
    else if (sender == lineButtton) {
        for (id it in sel) {
            [it setValue:[NSNumber numberWithInteger:[lineButtton state]] forKey:SKTGraphicIsDrawingStrokeKey];
            [it setValue:[lineColorWell color] forKey:SKTGraphicStrokeColorKey];
        }
    }
    else if (sender == lineColorWell) {
        [lineButtton setState:1];
        for (id it in sel) {
            [it setValue:[NSNumber numberWithInteger:1] forKey:SKTGraphicIsDrawingStrokeKey];
            [it setValue:[lineColorWell color] forKey:SKTGraphicStrokeColorKey];
        }
    }
    else if (sender == lineWidthSlider) {
        NSInteger val = floor([lineWidthSlider floatValue]);
        NSInteger drs = 1;
        [lineWidthField setIntegerValue:val];
        if (val == 0) {
            drs = 0;
            [lineButtton setState:0];
        }
        else {
            [lineButtton setState:1];
        }
        for (id it in sel) {
            [it setValue:[NSNumber numberWithInteger:val] forKey:SKTGraphicStrokeWidthKey];
            [it setValue:[NSNumber numberWithInteger:drs] forKey:SKTGraphicIsDrawingStrokeKey];
        }
    }
    else if (sender == boundsXField || sender == boundsYField ||
             sender == boundsWField || sender == boundsHField) {
        if ([sel count] == 1) {
            id it = [sel objectAtIndex:0];
            NSRect r = [it bounds];
            // Change only the edited value (the others are shown rounded).
            if (sender == boundsXField)      r.origin.x    = [boundsXField floatValue];
            else if (sender == boundsYField) r.origin.y    = [boundsYField floatValue];
            else if (sender == boundsWField) r.size.width  = [boundsWField floatValue];
            else                             r.size.height = [boundsHField floatValue];
            [(SKTGraphic *)it setBounds:r];
        }
        [self refreshBounds:sel];
    }
    else if (sender == lineWidthField) {
        [lineWidthSlider setIntegerValue:[lineWidthField integerValue]];
        for (id it in sel) {
            [it setValue:[NSNumber numberWithInteger:[lineWidthField integerValue]] forKey:SKTGraphicStrokeWidthKey];
        }
    }

    [ctrl redraw];
}
@end
