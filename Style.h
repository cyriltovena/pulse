#import "Monitor.h"
#import "AppKitBridge.h"
#import <AppKit/AppKit.h>

static inline NSColor *PUColor(unsigned hex) { return (__bridge NSColor *)pulse_color(hex); }
static inline NSColor *PUAccent(PUMetric metric) { return (__bridge NSColor *)pulse_accent(metric); }
static inline NSString *PULabel(PUMetric metric) { return (__bridge NSString *)pulse_label(metric); }
static inline NSString *PUSymbolName(PUMetric metric) { return (__bridge NSString *)pulse_symbol_name(metric); }
static inline NSString *PUValue(PUMetric metric, double value) {
    return (__bridge NSString *)pulse_reading(metric, value);
}
static inline NSString *PUClock(double wall) { return (__bridge NSString *)pulse_clock(wall); }
static inline NSFont *PUFont(CGFloat size, NSFontWeight weight) { return (__bridge NSFont *)pulse_font(size, weight); }
static inline NSFont *PUDigits(CGFloat size, NSFontWeight weight) { return (__bridge NSFont *)pulse_digits(size, weight); }
static inline pulse_Rect PURect(NSRect r) {
    return (pulse_Rect){r.origin.x, r.origin.y, r.size.width, r.size.height};
}
static inline void PUText(NSString *text, NSRect box, NSFont *font, NSColor *color, NSTextAlignment alignment) {
    pulse_text(PURef(text), PURect(box), PURef(font), PURef(color), alignment);
}
static inline void PUSymbol(NSString *symbol, NSRect box, NSColor *color) {
    pulse_symbol(PURef(symbol), PURect(box), PURef(color));
}
static inline void PURound(NSRect box, CGFloat radius, NSColor *color) {
    pulse_round(PURect(box), radius, PURef(color));
}
static inline NSImage *PUHeartImage(void) { return (__bridge NSImage *)pulse_heart_image(); }

@interface PUHeart : NSView
- (void)beat:(double)strength;
@end

@interface PUButton : NSButton
@property(nonatomic, readonly) BOOL hovered;
@property(nonatomic) BOOL selected;
@property(nonatomic) NSString *symbol;
@property(nonatomic) NSColor *tint;
@end
