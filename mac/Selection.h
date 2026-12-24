#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

static inline void HGBUpdateSelection(NSView *card, NSView *focus) {
    BOOL active = card.window.keyWindow && card.window.firstResponder == focus;
    NSColor *line = active ? NSColor.controlAccentColor : NSColor.secondaryLabelColor;
    NSColor *fill = active ? [NSColor.controlAccentColor colorWithAlphaComponent:0.18] :
                             NSColor.unemphasizedSelectedContentBackgroundColor;
    card.layer.backgroundColor = card.accessibilitySelected ? fill.CGColor : nil;
    card.layer.borderColor = line.CGColor;
    card.layer.borderWidth = card.accessibilitySelected ? (active ? 2.5 : 1) : 0;
}
