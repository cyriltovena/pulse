#import "Chart.h"
#import <QuartzCore/QuartzCore.h>

static void stroke(NSBezierPath *path, CGFloat width, NSColor *color) {
    pulse_stroke(PURef(path), width, PURef(color));
}

void PUMiniTrace(PUTimeline *timeline, NSRect graph, NSColor *color, double high,
                 double (^series)(NSUInteger index)) {
    PUHistory *h = timeline.history;
    double start = timeline.start, end = timeline.end;
    double value = timeline.index < h.count ? series(timeline.index) : -1;
    CGFloat factor = graph.size.width / (end - start);
    CGFloat base = NSMaxY(graph);
    // Small chunks keep dense, overlapping strokes cheap at the 15m range.
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextSetLineWidth(ctx, factor < 1 ? 1 : 1.4);
    CGContextSetStrokeColorWithColor(ctx, [color colorWithAlphaComponent:.82].CGColor);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGPoint points[20];
    NSUInteger used = 0;
    double previous = 0;
    for (NSUInteger i = 0; i < h.count; i++) {
        double time = h.samples[i].time;
        if (time < start) continue;
        if (time > end) break;
        double level = series(i);
        if (level < 0 || time - previous > PUGapSeconds || used == 20) {
            if (used > 1) {
                CGContextAddLines(ctx, points, used);
                CGContextStrokePath(ctx);
            }
            if (used == 20 && level >= 0 && time - previous <= PUGapSeconds) {
                points[0] = points[used - 1];
                used = 1;
            } else used = 0;
        }
        if (level < 0) continue;
        points[used++] = CGPointMake(graph.origin.x + (time - start) * factor, base - level * graph.size.height / high);
        previous = time;
    }
    if (used > 1) {
        CGContextAddLines(ctx, points, used);
        CGContextStrokePath(ctx);
    }
    CGFloat x = graph.origin.x + (timeline.cursor - start) * factor;
    if (timeline.inspecting)
        PURound(NSMakeRect(x - .5, graph.origin.y, 1, graph.size.height), .5,
                [NSColor.whiteColor colorWithAlphaComponent:.46]);
    if (value >= 0)
        PURound(NSMakeRect(x - 2.5, base - value * graph.size.height / high - 2.5, 5, 5), 2.5, color);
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
