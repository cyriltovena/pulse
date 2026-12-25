#import "Style.h"
#import <QuartzCore/QuartzCore.h>

@implementation PUButton {
    NSTrackingArea *_tracking;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.bordered = NO;
        self.title = @"";
        self.font = PUFont(12, NSFontWeightMedium);
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)setSelected:(BOOL)selected {
    if (selected == _selected) return;
    _selected = selected;
    self.accessibilitySelected = selected;
    self.needsDisplay = YES;
}
- (void)setTint:(NSColor *)tint {
    if (_tint == tint || [_tint isEqual:tint]) return;
    _tint = tint;
    self.needsDisplay = YES;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:self.bounds
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
        owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}
- (void)mouseEntered:(NSEvent *)event { _hovered = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { _hovered = NO; self.needsDisplay = YES; }
- (void)resetCursorRects {
    if (self.enabled) [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}
- (void)drawRect:(NSRect)dirty {
    BOOL active = self.hovered && self.enabled;
    if (self.selected || active || self.highlighted) {
        CGFloat opacity = self.highlighted ? .22 : self.selected ? .14 : .075;
        PURound(self.bounds, 7, [NSColor.whiteColor colorWithAlphaComponent:opacity]);
    }
    NSColor *ink = self.tint ?: (active || self.selected ? NSColor.whiteColor : PUColor(0xb1b1bd));
    if (!self.enabled) ink = PUColor(0x858591);
    NSRect box = self.bounds;
    if (self.symbol) {
        CGFloat side = [self.symbol isEqual:@"circle.fill"] ? 9 : self.title.length ? 14 : 16;
        CGFloat offset = self.title.length ? (25 - side) / 2 : (box.size.width - side) / 2;
        PUSymbol(self.symbol, NSMakeRect(offset, NSMidY(box) - side / 2, side, side), ink);
        box.origin.x += 23;
        box.size.width -= 26;
    }
    if (self.title.length) PUText(self.title, box, self.font, ink, NSTextAlignmentCenter);
}
@end
