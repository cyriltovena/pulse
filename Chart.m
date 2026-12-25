#import "Chart.h"
#import <QuartzCore/QuartzCore.h>

static CGFloat xFor(double time, double start, double end, NSRect r) {
    return NSMinX(r) + r.size.width * (time - start) / (end - start);
}

static CGFloat yFor(double value, double low, double high, NSRect r) {
    return NSMaxY(r) - r.size.height * (value - low) / (high - low);
}

static void dot(NSPoint p, CGFloat radius, NSColor *color) {
    pulse_dot((pulse_Point){p.x, p.y}, radius, PURef(color));
}

static void stroke(NSBezierPath *path, CGFloat width, NSColor *color) {
    pulse_stroke(PURef(path), width, PURef(color));
}

typedef pulse_Projection PUPlot;
typedef pulse_Scale PUScale;
_Static_assert(sizeof(((PUPlot *)0)->points) == PUHistoryCapacity * sizeof(pulse_ChartPoint), "Chart capacity");

static void project(PUPlot *plot, PUTimeline *timeline, PUMetric metric) {
    PUHistory *h = timeline.history;
    plot->start = timeline.start;
    plot->end = timeline.end;
    plot->range = timeline.range;
    plot->bounds = pulse_plot(h.samples, h.count, metric, plot->start, plot->end, plot->points, PUHistoryCapacity);
}

static NSBezierPath *trace(const PUPlot *plot, PUMetric metric, NSRect rect,
                           double low, double high, NSColor *color, BOOL large) {
    return (__bridge NSBezierPath *)pulse_trace(plot, metric, PURect(rect), (PUScale){low,high}, PURef(color), large);
}

@implementation PUMetricButton
- (void)drawRect:(NSRect)dirty {
    PUMetric metric = (PUMetric)self.tag;
    NSColor *accent = PUAccent(metric);
    NSRect r = self.bounds;
    BOOL selected = _timeline.metric == metric;
    NSBezierPath *background = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, .5, .5)
                                                                xRadius:13 yRadius:13];
    NSColor *tint = selected ? accent : NSColor.whiteColor;
    [[[NSGradient alloc] initWithStartingColor:[tint colorWithAlphaComponent:selected ? .24 : .068]
                                   endingColor:[tint colorWithAlphaComponent:selected ? .08 : .016]]
        drawInBezierPath:background angle:90];
    stroke(background, 1, [tint colorWithAlphaComponent:selected ? .6 : .1]);
    if (self.hovered || self.highlighted)
        PURound(r, 12, [NSColor.whiteColor colorWithAlphaComponent:self.highlighted ? .11 : .05]);
    PUSymbol(PUSymbolName(metric), NSMakeRect(11, 11, 15, 15), accent);
    PUText(PULabel(metric), NSMakeRect(30, 8, r.size.width - 32, 21), PUFont(12.5, NSFontWeightMedium),
           selected ? NSColor.whiteColor : PUColor(0xccccd5), NSTextAlignmentLeft);

    PUFrame *frame = _timeline.frame;
    pulse_Sample s = frame.sample;
    NSString *number = PUValue(metric, frame ? pulse_value(&s, metric) : -1);
    NSString *unit = @"";
    if ([number hasSuffix:@"%"]) {
        unit = @"%";
        number = [number substringToIndex:number.length - 1];
    } else if ([number containsString:@" "]) {
        NSArray *parts = [number componentsSeparatedByString:@" "];
        number = parts[0];
        unit = parts[1];
    }
    NSFont *font = PUDigits(26, NSFontWeightSemibold);
    NSFont *small = PUFont([unit isEqual:@"%"] ? 17 : 12, NSFontWeightMedium);
    CGFloat suffix = [unit sizeWithAttributes:@{NSFontAttributeName:small}].width;
    CGFloat width = [number sizeWithAttributes:@{NSFontAttributeName:font}].width;
    if (width + suffix > r.size.width - 20) {
        font = PUDigits(22, NSFontWeightSemibold);
        width = [number sizeWithAttributes:@{NSFontAttributeName:font}].width;
    }
    PUText(number, NSMakeRect(10, 29, width + 2, 32), font, NSColor.whiteColor, NSTextAlignmentLeft);
    PUText(unit, NSMakeRect(12 + width, 36, suffix + 3, 25), small, PUColor(0xc4c4cf), NSTextAlignmentLeft);

    PUHistory *h = _timeline.history;
    NSRect spark = NSMakeRect(11, 67, r.size.width - 22, 17);
    PUPlot plot;
    project(&plot, _timeline, metric);
    double min = plot.bounds.low, max = plot.bounds.high;
    if (min < 0) {
        PUText(h.count > 1 ? @"Unavailable" : @"Sampling…", spark, PUFont(11, NSFontWeightRegular),
               PUColor(0xa6a6b0), NSTextAlignmentLeft);
        return;
    }
    double span = MAX(max - min, metric == PUMemory ? 536870912. : metric == PUNetwork ? 1000 : 20);
    double low = MAX(0, (max + min - span) / 2);
    trace(&plot, metric, spark, low, low + span, accent, NO);
    double value = frame ? pulse_value(&s, metric) : -1;
    if (value >= 0) {
        NSPoint p = NSMakePoint(xFor(s.time, plot.start, plot.end, spark), yFor(value, low, low + span, spark));
        dot(p, 2.4, accent);
    }
}
@end

// A single drawing per sample. Core Animation moves the already drawn trace
// and its tip. No display link or animation timer runs between measurements.
// Keep the clipping layer in the same top-down coordinates as both views.
@interface PUPlotClip : NSView
@end
@implementation PUPlotClip
- (BOOL)isFlipped { return YES; }
@end

@interface PUWave : NSView
@property(nonatomic) PUTimeline *timeline;
@property(nonatomic, readonly) PUScale scale;
- (void)updatePlot;
@property(nonatomic) CAShapeLayer *reflection;
@end
@implementation PUWave {
    PUPlot _plot;
}
- (void)updatePlot {
    project(&_plot, _timeline, _timeline.metric);
    _scale = pulse_scale(_timeline.metric, _plot.bounds,
                         _timeline.metric == PUMemory && _plot.bounds.low < 0 ? NSProcessInfo.processInfo.physicalMemory : 0);
    self.needsDisplay = YES;
}
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    NSRect rect = NSInsetRect(self.bounds, 0, 5);
    NSColor *color = PUAccent(_timeline.metric);
    // The highlighted edge shares the exact cubic path and gap boundaries.
    NSBezierPath *edge = trace(&_plot, _timeline.metric, rect, _scale.low, _scale.high, color, YES);
    _reflection.path = edge.CGPath;
    NSUInteger peak = _timeline.peak;
    if (peak != NSNotFound) {
        const pulse_Sample *s = &_timeline.history.samples[peak];
        CGFloat x = xFor(s->time, _timeline.start, _timeline.end, rect);
        CGFloat y = yFor(pulse_value(s, _timeline.metric), _scale.low, _scale.high, rect);
        if (x > 5 && x < rect.size.width - 6) {
            dot(NSMakePoint(x, y), 4, color);
            dot(NSMakePoint(x, y), 2, PUColor(0x1b141d));
        }
    }
}
@end

@interface PUTip : NSView
@property(nonatomic) NSColor *color;
@end
@implementation PUTip
- (void)drawRect:(NSRect)dirty {
    NSPoint center = NSMakePoint(NSMidX(self.bounds), NSMidY(self.bounds));
    dot(center, 9, [_color colorWithAlphaComponent:.19]);
    dot(center, 4.7, _color);
    dot(center, 2.4, NSColor.whiteColor);
}
@end

static void animate(CALayer *layer, NSString *key, CGFloat from, CGFloat to, double duration) {
    CABasicAnimation *motion = [CABasicAnimation animationWithKeyPath:key];
    motion.fromValue = @(from);
    motion.toValue = @(to);
    motion.duration = duration;
    motion.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    [layer addAnimation:motion forKey:key];
}

// Adjust the prior sample to the new vertical scale before the new segment
// enters from the right. Otherwise a sudden spike can overshoot the plot.
static void advance(CALayer *layer, NSString *key, CGFloat from, CGFloat adjusted,
                    CGFloat to, double duration, double resize, BOOL curved) {
    CAKeyframeAnimation *move = [CAKeyframeAnimation animationWithKeyPath:key];
    CAMediaTimingFunction *linear = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    CAMediaTimingFunction *edge = curved ? [CAMediaTimingFunction functionWithControlPoints:.34 :0 :.66 :1] : linear;
    move.values = resize ? @[@(from), @(adjusted), @(to)] : @[@(adjusted), @(to)];
    move.keyTimes = resize ? @[@0, @(resize / duration), @1] : @[@0, @1];
    move.timingFunctions = resize ? @[linear, edge] : @[edge];
    move.duration = duration;
    [layer addAnimation:move forKey:key];
}

@implementation PUChart {
    NSTrackingArea *_tracking;
    NSView *_clip;
    PUWave *_wave;
    PUTip *_tip;
    CALayer *_echo, *_cursor;
    double _start, _end, _range;
    PUMetric _metric;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.wantsLayer = YES;
        _clip = [PUPlotClip new];
        _clip.wantsLayer = YES;
        _clip.layer.masksToBounds = YES;
        [self addSubview:_clip];
        _wave = [PUWave new];
        _wave.wantsLayer = YES;
        CAShapeLayer *reflection = [CAShapeLayer layer];
        reflection.fillColor = nil;
        reflection.strokeColor = PUColor(0xffe6da).CGColor;
        reflection.lineWidth = 2;
        reflection.lineCap = kCALineCapRound;
        reflection.opacity = 0;
        reflection.actions = @{@"path": NSNull.null, @"bounds": NSNull.null, @"position": NSNull.null};
        _wave.reflection = reflection;
        [_wave.layer addSublayer:reflection];
        [_clip addSubview:_wave];
        _cursor = [CALayer layer];
        _cursor.backgroundColor = [NSColor.whiteColor colorWithAlphaComponent:.65].CGColor;
        _cursor.actions = @{@"position": NSNull.null, @"bounds": NSNull.null, @"hidden": NSNull.null};
        [self.layer addSublayer:_cursor];
        _tip = [[PUTip alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
        _tip.wantsLayer = YES;
        _echo = [CALayer layer];
        _echo.frame = NSInsetRect(_tip.bounds, 2, 2);
        _echo.cornerRadius = 8;
        _echo.borderWidth = 1;
        _echo.opacity = 0;
        [_tip.layer addSublayer:_echo];
        [self addSubview:_tip];
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)point { return [super hitTest:point] ? self : nil; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (NSRect)plot {
    CGFloat inset = _timeline.metric == PUNetwork ? 72 : _timeline.metric == PUMemory ? 66 : 42;
    return NSMakeRect(inset, 18, self.bounds.size.width - inset - 7, self.bounds.size.height - 49);
}
- (void)refresh:(BOOL)animated {
    NSRect rect = self.plot;
    PUHistory *h = _timeline.history;
    PUMetric metric = _timeline.metric;
    double previousStart = _start, previousEnd = _end;
    CGFloat previousY = _tip.layer.position.y;
    PUScale oldScale = _wave.scale;
    // During scrubbing only the cursor and readouts change.
    if (_start != _timeline.start || _end != _timeline.end || _range != _timeline.range || metric != _metric) {
        _start = _timeline.start;
        _end = _timeline.end;
        _range = _timeline.range;
        _metric = metric;
        _clip.frame = NSInsetRect(rect, 0, -5);
        _wave.frame = _clip.bounds;
        _wave.reflection.frame = _wave.bounds;
        _wave.timeline = _timeline;
        [_wave updatePlot];
    }
    PUScale scale = _wave.scale;
    self.needsDisplay = YES;
    [_wave.layer removeAllAnimations];
    [_wave.reflection removeAllAnimations];
    [_tip.layer removeAllAnimations];
    [_echo removeAllAnimations];
    PUFrame *frame = _timeline.frame;
    pulse_Sample sample = frame.sample;
    double v = frame ? pulse_value(&sample, metric) : -1;
    CGFloat x = xFor(_timeline.cursor, _timeline.start, _timeline.end, rect);
    _cursor.hidden = !_timeline.inspecting;
    _cursor.frame = NSMakeRect(x - .5, NSMinY(rect) - 5, 1, rect.size.height + 10);
    _tip.hidden = v < 0;
    if (_tip.hidden) return;
    CGFloat y = yFor(v, scale.low, scale.high, rect);
    _tip.color = PUAccent(metric);
    [_tip setFrameOrigin:NSMakePoint(x - 10, y - 10)];
    _tip.needsDisplay = YES;
    if (!animated || _timeline.inspecting || h.count < 2) return;
    const pulse_Sample *pair = &h.samples[h.count - 2];
    double gap = pair[1].time - pair[0].time;
    double prior = pulse_value(pair, metric);
    if (gap > PUGapSeconds || prior < 0 || previousEnd != pair->time) return;
    // Map this drawing into the previous time window, then let the compositor
    // advance it smoothly. The tip follows the same cubic as the final segment.
    double duration = MIN(.98, .97 * gap);
    double priorSpan = previousEnd - previousStart;
    CGFloat stretch = (_end - _start) / priorSpan;
    CGFloat dx = rect.size.width * ((_start - previousStart) / priorSpan +
                                   (stretch - 1) * _wave.layer.anchorPoint.x);
    double resize = 0;
    if (scale.high != oldScale.high || scale.low != oldScale.low) {
        CGFloat factor = (scale.high - scale.low) / (oldScale.high - oldScale.low);
        CGFloat anchor = _wave.bounds.size.height * _wave.layer.anchorPoint.y;
        CGFloat dy = (rect.size.height + 5 - anchor) * (1 - factor) +
                     rect.size.height * (oldScale.low - scale.low) / (oldScale.high - oldScale.low);
        // Network rates can change by orders of magnitude in one second.
        // Rebase immediately in that case, without magnifying a bitmap.
        if (factor >= .25 && factor <= 4 && fabs(dy) <= rect.size.height * 4) {
            resize = .20 * duration;
            animate(_wave.layer, @"transform.scale.y", factor, 1, resize);
            animate(_wave.layer, @"transform.translation.y", dy, 0, resize);
        }
    }
    advance(_wave.layer, @"transform.translation.x", dx, dx, 0, duration, resize, NO);
    if (fabs(stretch - 1) > .0001)
        advance(_wave.layer, @"transform.scale.x", stretch, stretch, 1, duration, resize, NO);
    CGFloat tipY = _tip.layer.position.y;
    CGFloat priorY = tipY + yFor(prior, scale.low, scale.high, rect) - y;
    BOOL curved = rect.size.width / (_end - _start) >= 3;
    advance(_tip.layer, @"position.y", previousY, priorY, tipY, duration, resize, curved);
    double intensity = MIN(1, fabs(v - prior) / (scale.high - scale.low) * 4);
    if (metric == PUCPU && curved && intensity > .06) {
        CAShapeLayer *light = _wave.reflection;
        animate(light, @"strokeStart", 0, .85, duration);
        animate(light, @"strokeEnd", .15, 1, duration);
        CAKeyframeAnimation *shine = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        shine.values = @[@0, @(.25 + .65 * intensity), @(.36 + .6 * intensity), @0];
        shine.duration = duration;
        [light addAnimation:shine forKey:@"reflection"];
    }
    if (intensity > .02) {
        _echo.borderColor = _tip.color.CGColor;
        animate(_echo, @"transform.scale", .7, 1.35 + .7 * intensity, .8);
        animate(_echo, @"opacity", .32 + .44 * intensity, 0, .8);
    }
}
- (void)drawRect:(NSRect)dirty {
    PUHistory *h = _timeline.history;
    PUMetric metric = _timeline.metric;
    NSRect rect = self.plot;
    double start = _timeline.start, end = _timeline.end;
    NSUInteger peak = _timeline.peak;
    PUScale scale = _wave.scale;
    NSColor *axis = PUColor(0xb4b2be);
    NSFont *font = PUDigits(11, NSFontWeightMedium);
    NSBezierPath *grid = [NSBezierPath bezierPath];
    for (int i = 0; i <= 4; i++) {
        CGFloat y = NSMaxY(rect) - rect.size.height * i / 4;
        [grid moveToPoint:NSMakePoint(NSMinX(rect), y)];
        [grid lineToPoint:NSMakePoint(NSMaxX(rect), y)];
        if (i % 2 == 0) {
            double tick = scale.low + (scale.high - scale.low) * i / 4;
            NSString *label = tick ? PUValue(metric, tick) : @"0";
            PUText(label, NSMakeRect(0, y - 10, NSMinX(rect) - 7, 20), font, axis, NSTextAlignmentRight);
        }
    }
    for (int i = 0; i <= 8; i++) {
        CGFloat x = NSMinX(rect) + rect.size.width * i / 8;
        [grid moveToPoint:NSMakePoint(x, NSMinY(rect))];
        [grid lineToPoint:NSMakePoint(x, NSMaxY(rect))];
    }
    [grid setLineDash:(CGFloat[]){1, 4} count:2 phase:0];
    stroke(grid, .9, [NSColor.whiteColor colorWithAlphaComponent:.17]);

    if (peak == NSNotFound) {
        PUText(h.count < 2 ? @"Collecting the first samples…" :
               [NSString stringWithFormat:@"%@ data unavailable", PULabel(metric)],
               rect, PUFont(13, NSFontWeightMedium), PUColor(0xc6c6d1), NSTextAlignmentCenter);
    }

    CGFloat cursor = xFor(_timeline.cursor, start, end, rect);
    PUFrame *frame = _timeline.frame;
    pulse_Sample s = frame.sample;
    if (!h.count) return;
    double last = h.samples[h.count - 1].time, wall = h.samples[h.count - 1].wall;
    CGFloat labelY = NSMaxY(rect) + 10;
    NSString *tagText = frame ? [NSString stringWithFormat:@"%@   ·   %@", PUClock(s.wall),
                                  PUValue(metric, pulse_value(&s, metric))] : @"No data";
    NSFont *tagFont = PUDigits(11, NSFontWeightSemibold);
    CGFloat half = ceil([tagText sizeWithAttributes:@{NSFontAttributeName:tagFont}].width / 2) + 9;
    CGFloat center = MIN(MAX(cursor, NSMinX(rect) + half), NSMaxX(rect) - half);
    for (int i = 0; i <= 2; i++) {
        double time = start + (end - start) * i / 2;
        if (time < h.samples[0].time - .01) continue;
        NSString *label = i == 2 && !_timeline.inspecting ? @"Now" : PUClock(wall + time - last);
        CGFloat x = NSMinX(rect) + (rect.size.width - 56) * i / 2;
        if (_timeline.inspecting && fabs(x + 28 - center) < half + 36) continue;
        PUText(label, NSMakeRect(x, labelY, 56, 20), font, axis,
               i == 0 ? NSTextAlignmentLeft : i == 1 ? NSTextAlignmentCenter : NSTextAlignmentRight);
    }
    if (_timeline.inspecting) {
        NSRect tag = NSMakeRect(center - half, labelY, 2 * half, 20);
        PURound(tag, 6, PUColor(0xedeef2));
        PUText(tagText, tag, tagFont, PUColor(0x16161b), NSTextAlignmentCenter);
    }
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_tracking) [self removeTrackingArea:_tracking];
    _tracking = [[NSTrackingArea alloc] initWithRect:NSInsetRect(self.plot, -5, -8)
        options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways
        owner:self userInfo:nil];
    [self addTrackingArea:_tracking];
}
- (void)resetCursorRects { [self addCursorRect:self.plot cursor:NSCursor.crosshairCursor]; }
- (void)inspectEvent:(NSEvent *)event lock:(BOOL)lock {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    NSRect plot = self.plot;
    if (!lock && (_timeline.locked || !NSPointInRect(p, NSInsetRect(plot, -5, -8)))) return;
    NSRect displayed = _wave.layer.presentationLayer.frame;
    double x = p.x - NSMinX(plot);
    if (!_timeline.inspecting && [_wave.layer animationForKey:@"transform.translation.x"] && displayed.size.width > 0)
        x = (x - NSMinX(displayed)) * plot.size.width / displayed.size.width;
    double fraction = MIN(1, MAX(0, x / plot.size.width));
    double start = _timeline.start, end = _timeline.end;
    double time = start + (end - start) * fraction;
    double fractionY = (NSMaxY(plot) - p.y) / plot.size.height;
    double target = _wave.scale.low + fractionY * (_wave.scale.high - _wave.scale.low);
    BOOL inspecting = _timeline.inspecting, holding = _timeline.locked;
    double previous = _timeline.cursor;
    [_timeline inspect:time target:target radius:(end - start) * .6 / plot.size.width lock:lock];
    if (previous != _timeline.cursor || holding != _timeline.locked || inspecting != _timeline.inspecting)
        self.selectionChanged();
}
- (void)mouseMoved:(NSEvent *)event { [self inspectEvent:event lock:NO]; }
- (void)mouseDown:(NSEvent *)event { [self inspectEvent:event lock:YES]; }
- (void)mouseDragged:(NSEvent *)event { [self inspectEvent:event lock:YES]; }
- (void)mouseExited:(NSEvent *)event {
    if (_timeline.inspecting && !_timeline.locked) {
        [_timeline goLive];
        self.selectionChanged();
    }
}
@end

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
