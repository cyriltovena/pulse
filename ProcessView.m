#import "ProcessView.h"
#import "Chart.h"
#import "Rows.h"

@implementation PUProcessView {
    PUTimeline *_timeline;
    PUButton *_back, *_stop;
    PUProcess *_current;
    NSArray<PUPort *> *_ports;
    NSArray<PUProcess *> *_children;
    double _primary[PUHistoryCapacity], _secondary[PUHistoryCapacity];
    double _peakPrimary, _peakSecondary;
    BOOL _showsGPU, _showsTraffic;
    double _start, _end;
}

- (BOOL)isFlipped { return YES; }
- (instancetype)initWithTimeline:(PUTimeline *)timeline {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 430, 378)])) return nil;
    _timeline = timeline;
    _back = [[NSClassFromString(@"PUButton") alloc] initWithFrame:NSMakeRect(2, 4, 108, 27)];
    _back.symbol = @"chevron.left";
    _back.title = _back.accessibilityLabel = @"Back to list";
    _back.target = self;
    _back.action = @selector(back:);
    _back.tint = NSColor.whiteColor;
    [self addSubview:_back];
    _stop = [[NSClassFromString(@"PUButton") alloc] initWithFrame:NSMakeRect(352, 4, 75, 27)];
    _stop.symbol = @"stop.circle";
    _stop.title = @"Stop";
    _stop.tint = PUColor(0xff9ca7);
    _stop.target = self;
    _stop.action = @selector(stop:);
    [self addSubview:_stop];
    [self setAccessibilityElement:YES];
    self.accessibilityRole = NSAccessibilityGroupRole;
    return self;
}
- (void)back:(id)sender { self.close(); }
- (void)stop:(id)sender {
    if (_current && !_stop.hidden && !_timeline.inspecting) self.requestStop(_current);
}

- (void)setTargetProcess:(PUProcess *)targetProcess {
    _targetProcess = targetProcess;
    _current = nil;
    _ports = nil;
    _children = nil;
    _end = -1;
}

- (void)refresh {
    pulse_Process target = _targetProcess.usage;
    PUFrame *frame = _timeline.frame;
    _current = [frame processMatching:target];
    BOOL network = _timeline.metric == PUNetwork;
    BOOL gpu = _timeline.metric == PUGPU;
    _ports = network && _current ? [frame portsFor:target] : nil;
    _children = !network && _current ? [frame childrenOf:target] : nil;
    _stop.hidden = _timeline.inspecting || !_current || target.pid <= 1 || target.pid == (uint32_t)getpid();
    _stop.accessibilityLabel = [NSString stringWithFormat:@"Stop %@ (PID %u)", _current.name, target.pid];
    self.accessibilityLabel = [NSString stringWithFormat:@"%@  ·  PID %u", _current.name ?: _targetProcess.name, target.pid];
    NSString *related = network ?
        [NSString stringWithFormat:@"%lu observed ports", _ports.count] :
        [NSString stringWithFormat:@"%lu visible child processes", _children.count];
    if (network && _current && ![frame checkedPortsFor:target] && !_ports.count) related = @"Port data unavailable";
    NSString *value = gpu ? [@"GPU time " stringByAppendingString:PUGPUTime(frame.graphics ? [frame.graphics timeFor:target] : -1)] :
                      [@"memory " stringByAppendingString:PUValue(PUMemory, _current.usage.memory)];
    if (!_current) self.accessibilityValue = @"Process not visible in this sample";
    else if (network) {
        pulse_Traffic rates = [frame.traffic ratesFor:target];
        self.accessibilityValue = [NSString stringWithFormat:@"Down %@, up %@, %@",
            PUValue(PUNetwork, rates.pid ? rates.down : -1), PUValue(PUNetwork, rates.pid ? rates.up : -1), related];
    } else self.accessibilityValue = [NSString stringWithFormat:@"CPU %@, %@, %@", PUShare(_current.usage.cpu), value, related];
    [self setFrameSize:NSMakeSize(430, MAX(355, 310 + 27 * (_ports.count + _children.count)))];
    if (_end != _timeline.end || _start != _timeline.start || _showsGPU != gpu || _showsTraffic != network) {
        _showsGPU = gpu;
        _showsTraffic = network;
        _start = _timeline.start;
        _end = _timeline.end;
        PUHistory *h = _timeline.history;
        _peakPrimary = _peakSecondary = -1;
        for (NSUInteger i = 0; i < h.count; i++) {
            if (h.samples[i].time < _start || h.samples[i].time > _end) continue;
            PUFrame *point = [h frameAt:i];
            if (network) {
                pulse_Traffic rates = [point.traffic ratesFor:target];
                _primary[i] = rates.pid ? rates.down : -1;
                _secondary[i] = rates.pid ? rates.up : -1;
            } else {
                pulse_Process p = [point usageMatching:target];
                _primary[i] = p.pid ? p.cpu : -1;
                _secondary[i] = !p.pid ? -1 : !gpu ? (double)p.memory : point.graphics ? [point.graphics timeFor:p] : -1;
            }
            _peakPrimary = MAX(_peakPrimary, _primary[i]);
            _peakSecondary = MAX(_peakSecondary, _secondary[i]);
        }
    }
    self.needsDisplay = YES;
}

- (void)drawMetric:(BOOL)first x:(CGFloat)x {
    PUMetric metric = _showsTraffic ? PUNetwork : first ? PUCPU : _showsGPU ? PUGPU : PUMemory;
    BOOL cpu = metric == PUCPU;
    BOOL gpu = metric == PUGPU;
    NSUInteger index = _timeline.index;
    double value = _current && index < _timeline.history.count ? (first ? _primary[index] : _secondary[index]) : -1;
    double peak = first ? _peakPrimary : _peakSecondary;
    NSColor *color = _showsTraffic && !first ? PUAccent(PUGPU) : PUAccent(metric);
    NSRect tile = NSMakeRect(x, 101, 208, 111);
    PURound(tile, 12, [color colorWithAlphaComponent:.090]);
    NSString *label = _showsTraffic ? (first ? @"Down" : @"Up") : gpu ? @"GPU time" : PULabel(metric);
    PUText(label, NSMakeRect(x+11, 107, 64, 20), PUFont(12.5, NSFontWeightSemibold), color, NSTextAlignmentLeft);
    NSString *scale = [@"Peak " stringByAppendingString:cpu ? PUShare(peak) : gpu ? PUGPUTime(peak) : PUValue(metric, peak)];
    PUText(scale, NSMakeRect(x+70, 107, 126, 20), PUDigits(11.5, NSFontWeightMedium), PUColor(0xc2bfcd), NSTextAlignmentRight);
    PUText(cpu ? PUShare(value) : gpu ? PUGPUTime(value) : PUValue(metric, value), NSMakeRect(x+11, 128, 188, 28),
           PUDigits(22, NSFontWeightSemibold), NSColor.whiteColor, NSTextAlignmentLeft);
    pulse_process_trace(PURef(_timeline), PURect(NSMakeRect(x+12, 168, 183, 31)), PURef(color),
                        MAX(metric == PUMemory ? 1048576 : 1, peak), first ? _primary : _secondary, PUHistoryCapacity);
}

- (void)drawChildren:(NSRect)dirty {
    NSColor *dim = PUColor(0xbab7c5);
    PUText(@"Child processes", NSMakeRect(5, 266, 166, 24), PUFont(14, NSFontWeightSemibold),
           NSColor.whiteColor, NSTextAlignmentLeft);
    if (!_children.count) {
        PUText(_current ? @"No visible children at this time" : @"Child process data unavailable",
               NSMakeRect(6, 299, 405, 24), PUFont(12, NSFontWeightMedium), dim, NSTextAlignmentLeft);
        return;
    }
    NSFont *font = PUDigits(12, NSFontWeightMedium);
    PUText(@"PID", NSMakeRect(187, 266, 58, 24), font, dim, NSTextAlignmentRight);
    PUText(@"CPU", NSMakeRect(253, 266, 69, 24), font, dim, NSTextAlignmentRight);
    PUText(_showsGPU ? @"GPU time" : @"Memory", NSMakeRect(332, 266, 91, 24), font, dim, NSTextAlignmentRight);
    CGFloat y = 298;
    for (PUProcess *child in _children) {
        if (NSIntersectsRect(dirty, NSMakeRect(0, y, 430, 25))) {
            pulse_Process usage = child.usage;
            PUText(child.name, NSMakeRect(6, y, 178, 25), PUFont(13, NSFontWeightMedium),
                   NSColor.whiteColor, NSTextAlignmentLeft);
            PUText([NSString stringWithFormat:@"%u", usage.pid], NSMakeRect(187, y, 58, 25), font, dim, NSTextAlignmentRight);
            PUText(PUShare(usage.cpu), NSMakeRect(253, y, 69, 25), font, PUColor(0xff8493), NSTextAlignmentRight);
            PUGPUSample *graphics = _timeline.frame.graphics;
            NSString *detail = _showsGPU ? PUGPUTime(graphics ? [graphics timeFor:usage] : -1) : PUValue(PUMemory, usage.memory);
            PUText(detail, NSMakeRect(332, y, 91, 25), font, PUAccent(_showsGPU ? PUGPU : PUMemory), NSTextAlignmentRight);
        }
        y += 27;
    }
}

- (void)drawRect:(NSRect)dirty {
    PUFrame *frame = _timeline.frame;
    PUProcess *display = _current ?: _targetProcess;
    NSColor *dim = PUColor(0xbab7c5);
    PURound(_back.frame, 9, [NSColor.whiteColor colorWithAlphaComponent:.09]);
    if (!_stop.hidden) PURound(_stop.frame, 9, [PUAccent(PUCPU) colorWithAlphaComponent:.15]);
    PUText(frame ? PUClock(frame.sample.wall) : @"No data", NSMakeRect(134, 5, 162, 25),
           PUDigits(12.5, NSFontWeightMedium), _timeline.inspecting ? PUColor(0xff8d9c) : dim, NSTextAlignmentCenter);
    NSRect tile = NSMakeRect(4, 45, 39, 39);
    NSImage *icon = PUAppIcon(display.bundleID);
    if (icon) [icon drawInRect:tile fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    else {
        PURound(tile, 10, [PUAccent(PUCPU) colorWithAlphaComponent:.13]);
        PUSymbol(display.agent ? @"chevron.left.forwardslash.chevron.right" : @"terminal",
                 NSInsetRect(tile, 8, 8), PUColor(0xff8d9c));
    }
    PUText(display.name, NSMakeRect(54, 41, 372, 25), PUFont(16, NSFontWeightSemibold), NSColor.whiteColor, NSTextAlignmentLeft);
    NSString *state = @"";
    if (!_current) state = @"  ·  Not visible in this sample";
    else if (_current.agent) state = _current.usage.agent == _current.usage.pid ? @"  ·  Agent" :
        [NSString stringWithFormat:@"  ·  via %@ (PID %u)", _current.agent, _current.usage.agent];
    PUText([NSString stringWithFormat:@"PID %u%@", display.usage.pid, state], NSMakeRect(54, 66, 371, 22),
           PUDigits(12, NSFontWeightMedium), dim, NSTextAlignmentLeft);
    [self drawMetric:YES x:3];
    [self drawMetric:NO x:219];
    PUText(@"Parent", NSMakeRect(6, 223, 80, 28), PUFont(13, NSFontWeightMedium), dim, NSTextAlignmentLeft);
    PUProcess *parent = _current.parent;
    NSString *name = parent ? [NSString stringWithFormat:@"%@  ·  PID %u", parent.name, parent.usage.pid] : @"—";
    PUText(name, NSMakeRect(88, 223, 335, 28), PUFont(13, NSFontWeightMedium), NSColor.whiteColor, NSTextAlignmentRight);
    PURound(NSMakeRect(5, 257, 420, 1), .5, [NSColor.whiteColor colorWithAlphaComponent:.11]);
    if (_timeline.metric != PUNetwork) {
        [self drawChildren:dirty];
        return;
    }
    BOOL checked = _current && [frame checkedPortsFor:_current.usage];
    NSString *title = _ports.count && !checked ? @"Open ports  ·  Partial" : @"Open ports";
    PUText(title, NSMakeRect(5, 266, 300, 24), PUFont(14, NSFontWeightSemibold), NSColor.whiteColor, NSTextAlignmentLeft);
    if (!_ports.count) {
        NSString *status = checked ? @"No visible listeners or bound UDP ports" : @"Port data unavailable";
        PUText(status, NSMakeRect(6, 299, 405, 24), PUFont(12, NSFontWeightMedium), dim, NSTextAlignmentLeft);
    }
    CGFloat y = 298;
    for (PUPort *port in _ports) {
        if (NSIntersectsRect(dirty, NSMakeRect(0, y, 430, 25))) {
            NSString *number = [NSString stringWithFormat:@"%@  %u", PUPortType(port), port.number];
            PUText(number, NSMakeRect(7, y, 155, 25), PUDigits(13, NSFontWeightSemibold), PUAccent(PUNetwork), NSTextAlignmentLeft);
            PUText(PUPortScope(port), NSMakeRect(170, y, 253, 25), PUFont(13, NSFontWeightMedium), dim, NSTextAlignmentRight);
        }
        y += 27;
    }
}
@end
