#import "Chart.h"
#import <QuartzCore/QuartzCore.h>

static void stroke(NSBezierPath *path, CGFloat width, NSColor *color) {
    pulse_stroke(PURef(path), width, PURef(color));
}

NSImage *PUStatusTrace(PUHistory *history) {
    // Capture only the small path. An NSImage can redraw after the next tick.
    NSBezierPath *path = [NSBezierPath bezierPath];
    BOOL connected = NO;
    NSPoint tip = NSZeroPoint;
    double end = history.count ? history.samples[history.count - 1].time : 0, previous = 0;
    // Keep a quiet trace readable without magnifying tiny fluctuations.
    // The adjacent percentage always uses the whole machine as its scale.
    NSUInteger first = history.count;
    double ceiling = 40;
    while (first && history.samples[first - 1].time >= end - 22) {
        double cpu = history.samples[--first].cpu;
        if (cpu > ceiling) ceiling = 20 * ceil(cpu / 20);
    }
    for (NSUInteger i = first; i < history.count; i++) {
        pulse_Sample s = history.samples[i];
        if (s.cpu < 0) { connected = NO; continue; }
        NSPoint p = NSMakePoint(37 - (end - s.time) * 1.6, 17 - s.cpu * 14 / ceiling);
        if (connected && s.time - previous <= PUGapSeconds) [path lineToPoint:p];
        else [path moveToPoint:p];
        tip = p;
        connected = YES;
        previous = s.time;
    }
    return [NSImage imageWithSize:NSMakeSize(45, 20) flipped:YES drawingHandler:^BOOL(NSRect r) {
        (void)r;
        if (!path.elementCount) { [PUHeartImage() drawInRect:NSMakeRect(15, 3, 14, 14)]; return YES; }
        stroke(path, 2.9, [NSColor.blackColor colorWithAlphaComponent:.3]);
        stroke(path, 1.65, PUAccent(PUCPU));
        if (connected) {
            NSRect heart = NSMakeRect(31, round(MIN(8, MAX(0, tip.y - 6))), 12, 12);
            [PUHeartImage() drawInRect:heart fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                              fraction:1 respectFlipped:YES hints:nil];
        }
        return YES;
    }];
}
