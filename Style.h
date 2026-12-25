#import "Monitor.h"
#import <AppKit/AppKit.h>

NSColor *PUColor(unsigned hex);
NSColor *PUAccent(PUMetric metric);
NSString *PULabel(PUMetric metric);
NSString *PUSymbolName(PUMetric metric);
NSString *PUValue(PUMetric metric, double value);
NSString *PUClock(double wall);
NSFont *PUFont(CGFloat size, NSFontWeight weight);
NSFont *PUDigits(CGFloat size, NSFontWeight weight);
void PUText(NSString *text, NSRect box, NSFont *font, NSColor *color, NSTextAlignment alignment);
void PUSymbol(NSString *symbol, NSRect box, NSColor *color);
void PURound(NSRect box, CGFloat radius, NSColor *color);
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
