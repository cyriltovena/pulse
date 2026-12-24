#import "Style.h"
#import <QuartzCore/QuartzCore.h>

NSColor *PUColor(unsigned hex) {
    return [NSColor colorWithSRGBRed:(hex >> 16) / 255. green:((hex >> 8) & 255) / 255.
                                 blue:(hex & 255) / 255. alpha:1];
}

NSColor *PUAccent(PUMetric metric) {
    static const unsigned palette[] = {0xff495d, 0xb099ff, 0x54d9ba, 0x55bdff};
    return PUColor(palette[metric]);
}

NSString *PULabel(PUMetric metric) {
    return @[@"CPU", @"Memory", @"GPU", @"Network"][metric];
}

NSString *PUSymbolName(PUMetric metric) {
    return @[@"cpu", @"memorychip", @"square.3.layers.3d", @"arrow.up.arrow.down"][metric];
}

NSString *PUValue(PUMetric metric, double value) {
    if (value < 0) return @"—";
    if (metric == PUMemory) {
        if (value >= 1073741824.) return [NSString stringWithFormat:@"%.1f GiB", value / 1073741824.];
        if (value > 0 && value < 1048576.) return @"<1 MiB";
        return [NSString stringWithFormat:@"%.0f MiB", value / 1048576.];
    }
    if (metric == PUNetwork) {
        if (value < 1000) return [NSString stringWithFormat:@"%.0f B/s", value];
        int i = 0;
        while (value >= 1000 && i < 3) { value /= 1000; i++; }
        return [NSString stringWithFormat:value < 10 ? @"%.1f %@" : @"%.0f %@",
                                          value, @[@"B/s", @"KB/s", @"MB/s", @"GB/s"][i]];
    }
    if (value > 0 && value < 0.5) return @"<1%";
    return [NSString stringWithFormat:@"%.0f%%", value];
}

NSString *PUClock(double wall) {
    static NSDateFormatter *formatter;
    if (!formatter) {
        formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"HH:mm:ss";
    }
    return [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:wall]];
}

NSFont *PUFont(CGFloat size, NSFontWeight weight) {
    return [NSFont systemFontOfSize:size weight:weight];
}

NSFont *PUDigits(CGFloat size, NSFontWeight weight) {
    return [NSFont monospacedDigitSystemFontOfSize:size weight:weight];
}

void PUText(NSString *text, NSRect box, NSFont *font, NSColor *color, NSTextAlignment alignment) {
    static NSParagraphStyle *styles[NSTextAlignmentNatural + 1];
    if (!styles[alignment]) {
        NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
        style.alignment = alignment;
        style.lineBreakMode = NSLineBreakByTruncatingTail;
        styles[alignment] = style;
    }
    CGFloat height = ceil(font.ascender - font.descender + font.leading);
    box.origin.y = round(NSMidY(box) - height / 2);
    box.size.height = height + 2;
    [text drawInRect:box withAttributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:color,
                                          NSParagraphStyleAttributeName:styles[alignment]}];
}

static NSImage *symbolImage(NSString *symbol, CGFloat size, NSColor *color) {
    // The panel has a fixed palette. Avoid asking CoreUI to rasterize every
    // symbol on each mouse movement and every one-second sample.
    static NSMutableDictionary<NSArray *, NSImage *> *symbols;
    if (!symbols) symbols = [NSMutableDictionary dictionary];
    NSArray *key = @[symbol, @(size), color];
    if (symbols[key]) return symbols[key];
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:size
                                                                                          weight:NSFontWeightMedium];
    config = [config configurationByApplyingConfiguration:
              [NSImageSymbolConfiguration configurationWithPaletteColors:@[color]]];
    image = [image imageWithSymbolConfiguration:config];
    if (!image) return nil;
    NSRect pixels = NSMakeRect(0, 0, size * 2, size * 2);
    CGImageRef bitmap = [image CGImageForProposedRect:&pixels context:nil hints:nil];
    if (!bitmap) return image;
    NSImage *result = [[NSImage alloc] initWithCGImage:bitmap size:image.size];
    symbols[key] = result;
    return result;
}

void PUSymbol(NSString *symbol, NSRect box, NSColor *color) {
    NSImage *image = symbolImage(symbol, box.size.height, color);
    if (!image) return;
    CGFloat ratio = MIN(box.size.width / image.size.width, box.size.height / image.size.height);
    NSSize size = NSMakeSize(image.size.width * ratio, image.size.height * ratio);
    NSRect rect = NSMakeRect(NSMidX(box) - size.width / 2, NSMidY(box) - size.height / 2, size.width, size.height);
    [image drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1
       respectFlipped:YES hints:nil];
}

void PURound(NSRect box, CGFloat radius, NSColor *color) {
    [color setFill];
    [[NSBezierPath bezierPathWithRoundedRect:box xRadius:radius yRadius:radius] fill];
}

static NSArray *heartFrames(void) {
    static NSArray *frames;
    if (frames) return frames;
    NSURL *url = [NSBundle.mainBundle URLForResource:@"Pulse-heart" withExtension:@"png"];
    NSBitmapImageRep *strip = url ? [[NSBitmapImageRep alloc] initWithData:[NSData dataWithContentsOfURL:url]] : nil;
    if (!strip.pixelsHigh) return nil;
    NSMutableArray *images = [NSMutableArray array];
    NSInteger size = strip.pixelsHigh;
    for (NSInteger x = 0; x < strip.pixelsWide; x += size) {
        CGImageRef frame = CGImageCreateWithImageInRect(strip.CGImage, CGRectMake(x, 0, size, size));
        [images addObject:CFBridgingRelease(frame)];
    }
    frames = images;
    return frames;
}

NSImage *PUHeartImage(void) {
    static NSImage *image;
    if (!image && heartFrames().count) {
        CGImageRef first = (__bridge CGImageRef)heartFrames().firstObject;
        image = [[NSImage alloc] initWithCGImage:first size:NSMakeSize(36, 36)];
    }
    return image;
}

@implementation PUHeart
// AppKit's default backing layer owns its contents. Use a plain layer so
// Core Animation can present a different surface at each phase of the beat.
- (CALayer *)makeBackingLayer {
    CALayer *layer = [CALayer layer];
    layer.contents = heartFrames().firstObject;
    return layer;
}
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer { self.layer.contents = heartFrames().firstObject; }
- (void)drawRect:(NSRect)dirty {
    [PUHeartImage() drawInRect:self.bounds];
}

- (void)beat:(double)strength {
    [self.layer removeAllAnimations];
    NSArray *frames = heartFrames();
    if (!self.layer.contents) self.layer.contents = frames.firstObject;
    if (strength <= 0 || !frames.count) return;

    // A quick contraction, recoil and softer second beat. The renderer
    // interpolates scale, while the changing surface uses discrete phases.
    NSMutableArray *images = [NSMutableArray array];
    NSMutableArray *scales = [NSMutableArray array];
    double phases[31];
    pulse_beat(strength, phases, 31);
    for (int i = 0; i < 31; i++) {
        double pump = phases[i];
        NSUInteger phase = lround(MIN(1, pump) * (frames.count - 1));
        [images addObject:frames[phase]];
        [scales addObject:@(1 + .16 * pump)];
    }
    CAKeyframeAnimation *surface = [CAKeyframeAnimation animationWithKeyPath:@"contents"];
    surface.calculationMode = kCAAnimationDiscrete;
    surface.values = images;
    surface.duration = .72;
    [self.layer addAnimation:surface forKey:@"contraction"];
    CAKeyframeAnimation *scale = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    scale.values = scales;
    scale.duration = surface.duration;
    [self.layer addAnimation:scale forKey:@"beat"];
}
@end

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
