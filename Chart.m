#import "Chart.h"
#import <QuartzCore/QuartzCore.h>

static CGFloat xFor(double time, double start, double end, NSRect r) {
    return NSMinX(r) + r.size.width * (time - start) / (end - start);
}

static CGFloat yFor(double value, double low, double high, NSRect r) {
    return NSMaxY(r) - r.size.height * (value - low) / (high - low);
}

static void dot(NSPoint p, CGFloat radius, NSColor *color) {
    [color setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(p.x - radius, p.y - radius,
                                                       2 * radius, 2 * radius)] fill];
}

static void stroke(NSBezierPath *path, CGFloat width, NSColor *color) {
    [color setStroke];
    path.lineWidth = width;
    path.lineCapStyle = NSLineCapStyleRound;
    path.lineJoinStyle = NSLineJoinStyleRound;
    [path stroke];
}

static void liquidFill(NSRect rect, double start, double period) {
    static NSImage *liquid;
    if (!liquid) {
        NSURL *url = [NSBundle.mainBundle URLForResource:@"Pulse-liquid" withExtension:@"png"];
        if (url) liquid = [[NSImage alloc] initWithContentsOfURL:url];
    }
    if (!liquid) { [PUColor(0xa50720) setFill]; NSRectFill(rect); return; }
    // Anchor the material to the time axis. A held wave and its reflections
    // are completely still. Live movement comes from the same layer as the trace.
    // The visible span grows during startup. Use the fixed range as the
    // repeat period so that the texture does not jump as the scale changes.
    CGFloat shift = fmod(start, period) / period * rect.size.width;
    for (NSInteger i = 0; i <= 1; i++) {
        NSRect tile = NSOffsetRect(rect, round(i * rect.size.width - shift), 0);
        [liquid drawInRect:tile fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                  fraction:1 respectFlipped:YES hints:nil];
    }
}

// End each fill at a missing reading. Cubic handles stay between the two
// observed values, so the curve never invents a peak or dips below zero.
static NSBezierPath *trace(PUTimeline *timeline, PUMetric metric, NSRect rect,
                           double low, double high, NSColor *color, BOOL large) {
    PUHistory *history = timeline.history;
    double start = timeline.start, end = timeline.end;
    NSBezierPath *line = [NSBezierPath bezierPath];
    NSBezierPath *area = [NSBezierPath bezierPath];
    NSBezierPath *glints = large && metric == PUCPU ? [NSBezierPath bezierPath] : nil;
    NSPoint last = NSZeroPoint;
    double previous = 0;
    BOOL connected = NO;
    BOOL dense = rect.size.width / (end - start) < (large ? 3 : 1.25);
    NSBezierPath *recent = glints && !dense ? [NSBezierPath bezierPath] : nil;
    // At 15 minutes several points fall within the stroke width. Stroking
    // hundreds of overlapping cubic joins can stall Core Graphics. Draw a
    // thin polyline in short runs, retaining every measurement and gap.
    NSMutableArray<NSBezierPath *> *runs = [NSMutableArray arrayWithObject:line];
    const pulse_Sample *samples = history.samples;
    for (NSUInteger i = 0; i < history.count; i++) {
        const pulse_Sample *s = &samples[i];
        if (s->time < start) continue;
        if (s->time > end) break;
        double v = pulse_value(s, metric);
        if (connected && (v < 0 || s->time - previous > PUGapSeconds)) {
            [area lineToPoint:NSMakePoint(last.x, NSMaxY(rect))];
            [area closePath];
            [recent removeAllPoints];
            connected = NO;
        }
        if (v < 0) continue;
        NSPoint p = NSMakePoint(xFor(s->time, start, end, rect), yFor(v, low, high, rect));
        if (dense && line.elementCount >= 16) {
            line = [NSBezierPath bezierPath];
            [runs addObject:line];
            if (connected) [line moveToPoint:last];
        }
        if (connected && dense) {
            [line lineToPoint:p];
            [area lineToPoint:p];
        } else if (connected) {
            CGFloat reach = (p.x - last.x) * .34;
            NSPoint a = NSMakePoint(last.x + reach, last.y);
            NSPoint b = NSMakePoint(p.x - reach, p.y);
            [line curveToPoint:p controlPoint1:a controlPoint2:b];
            [area curveToPoint:p controlPoint1:a controlPoint2:b];
            if (recent && last.x >= NSMaxX(rect) - 72) {
                if (recent.isEmpty) [recent moveToPoint:last];
                [recent curveToPoint:p controlPoint1:a controlPoint2:b];
            }
            if (glints && p.y < last.y - 2) {
                // Reflected strip light on the upper part of a rising slope.
                for (int j = 0; j <= 5; j++) {
                    CGFloat t = .59 + .066*j, u = 1-t;
                    NSPoint spot = NSMakePoint(u*u*u*last.x + 3*u*u*t*a.x + 3*u*t*t*b.x + t*t*t*p.x,
                                               last.y + (p.y-last.y)*t*t*(3-2*t));
                    if (!j) [glints moveToPoint:spot]; else [glints lineToPoint:spot];
                }
            }
        } else {
            [line moveToPoint:p];
            [line lineToPoint:p];
            [area moveToPoint:NSMakePoint(p.x, NSMaxY(rect))];
            [area lineToPoint:p];
        }
        connected = YES;
        last = p;
        previous = s->time;
    }
    if (connected) {
        [area lineToPoint:NSMakePoint(last.x, NSMaxY(rect))];
        [area closePath];
    }
    if (line.isEmpty) return nil;
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSInsetRect(rect, 0, -3));
    if (large) {
        [NSGraphicsContext saveGraphicsState];
        [area addClip];
        if (metric == PUCPU) {
            liquidFill(rect, start, timeline.range);
            if (!dense) {
                // Shade into the liquid and keep the ridge on the measured edge.
                stroke(line, 22, [PUColor(0xee0029) colorWithAlphaComponent:.15]);
                stroke(line, 12, [PUColor(0xfc002a) colorWithAlphaComponent:.24]);
                stroke(line, 7, [PUColor(0xff4861) colorWithAlphaComponent:.44]);
                stroke(line, 4, [PUColor(0xff95a0) colorWithAlphaComponent:.44]);
            }
        } else {
            NSGradient *fill = [[NSGradient alloc] initWithColors:@[
                [color colorWithAlphaComponent:.74], [color colorWithAlphaComponent:.34],
                [color colorWithAlphaComponent:.035]]];
            [fill drawInRect:rect angle:90];
        }
        // One fine rule per observation while there is space between samples.
        if (rect.size.width / (end - start) >= 4) {
            NSBezierPath *ticks = [NSBezierPath bezierPath];
            for (NSUInteger i = 0; i < history.count; i++) {
                if (samples[i].time < start || samples[i].time > end) continue;
                CGFloat x = xFor(samples[i].time, start, end, rect);
                [ticks moveToPoint:NSMakePoint(x, NSMinY(rect))];
                [ticks lineToPoint:NSMakePoint(x, NSMaxY(rect))];
            }
            stroke(ticks, .65, [color colorWithAlphaComponent:metric == PUCPU ? .10 : .19]);
        }
        [NSGraphicsContext restoreGraphicsState];
        if (!dense) {
            NSColor *light = metric == PUCPU ? PUColor(0xff002a) : color;
            stroke(line, 14, [light colorWithAlphaComponent:.045]);
            stroke(line, 8, [light colorWithAlphaComponent:.09]);
            stroke(line, 5, [light colorWithAlphaComponent:.25]);
        }
    }
    CGFloat width = large ? (dense ? 1.45 : 2.25) : (dense ? 1.15 : 1.45);
    for (NSBezierPath *run in runs) stroke(run, width, color);
    if (large && !dense) {
        stroke(line, .85, [NSColor.whiteColor colorWithAlphaComponent:.37]);
        if (glints && !glints.isEmpty) stroke(glints, 1.65, [PUColor(0xffebe4) colorWithAlphaComponent:.8]);
    }
    [NSGraphicsContext restoreGraphicsState];
    return recent;
}

typedef struct {
    double low, high;
} PUScale;

static PUScale extent(PUTimeline *timeline, PUMetric metric) {
    PUHistory *h = timeline.history;
    double start = timeline.start, end = timeline.end;
    PUScale scale = {DBL_MAX, 0};
    for (NSUInteger i = 0; i < h.count; i++) {
        const pulse_Sample *point = &h.samples[i];
        if (point->time < start || point->time > end) continue;
        double v = pulse_value(point, metric);
        if (v >= 0) { scale.low = MIN(v, scale.low); scale.high = MAX(v, scale.high); }
    }
    return scale;
}

static PUScale axisScale(PUMetric metric, PUScale scale) {
    double max = scale.high;
    if (metric == PUMemory) {
        const double gib = 1073741824.;
        if (scale.low == DBL_MAX) return (PUScale){0, NSProcessInfo.processInfo.physicalMemory};
        double low = MAX(0, floor(scale.low / gib - .2) * gib);
        return (PUScale){low, MAX(low + 2 * gib, ceil(max / gib + .2) * gib)};
    }
    if (metric == PUNetwork) {
        double base = pow(10, floor(log10(MAX(100, max))));
        return (PUScale){0, ceil(MAX(100, max) / base) * base};
    }
    return (PUScale){0, MIN(100, MAX(10, ceil(max / 10) * 10))};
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
    double start = _timeline.start, end = _timeline.end;
    PUScale scale = extent(_timeline, metric);
    double min = scale.low, max = scale.high;
    if (min == DBL_MAX) {
        PUText(h.count > 1 ? @"Unavailable" : @"Sampling…", spark, PUFont(11, NSFontWeightRegular),
               PUColor(0xa6a6b0), NSTextAlignmentLeft);
        return;
    }
    double span = MAX(max - min, metric == PUMemory ? 536870912. : metric == PUNetwork ? 1000 : 20);
    double low = MAX(0, (max + min - span) / 2);
    trace(_timeline, metric, spark, low, low + span, accent, NO);
    double value = frame ? pulse_value(&s, metric) : -1;
    if (value >= 0) {
        NSPoint p = NSMakePoint(xFor(s.time, start, end, spark), yFor(value, low, low + span, spark));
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
@property(nonatomic) PUScale scale;
@property(nonatomic) CAShapeLayer *reflection;
@end
@implementation PUWave
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    NSRect rect = NSInsetRect(self.bounds, 0, 5);
    NSColor *color = PUAccent(_timeline.metric);
    // The highlighted edge shares the exact cubic path and gap boundaries.
    NSBezierPath *edge = trace(_timeline, _timeline.metric, rect, _scale.low, _scale.high, color, YES);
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
    double _start, _end;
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
    if (_start != _timeline.start || _end != _timeline.end || metric != _metric || !_wave.timeline) {
        _start = _timeline.start;
        _end = _timeline.end;
        _metric = metric;
        _clip.frame = NSInsetRect(rect, 0, -5);
        _wave.frame = _clip.bounds;
        _wave.reflection.frame = _wave.bounds;
        _wave.timeline = _timeline;
        _wave.scale = axisScale(metric, extent(_timeline, metric));
        _wave.needsDisplay = YES;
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
