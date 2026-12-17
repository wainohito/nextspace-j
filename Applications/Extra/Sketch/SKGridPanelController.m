/*
     File: SKTToolPaletteController.m
 */

#import "SKGridPanelController.h"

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
}

@end
