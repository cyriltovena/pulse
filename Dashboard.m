#import "Dashboard.h"

#import "AppKitBridge.h"
#import "Cores.h"
#import "ProcessView.h"
#import "Rows.h"
#import "StopPanel.h"

// Keep a fixed leading inset when AppKit swaps a placeholder for the field
// editor. Both the search and clear buttons stay inside the compact field.
@interface PUFilterField : NSSearchField
@end
@implementation PUFilterField
- (NSRect)searchButtonBounds { return NSMakeRect(6, NSMidY(self.bounds) - 7, 14, 14); }
- (NSRect)cancelButtonBounds { return NSMakeRect(NSMaxX(self.bounds) - 20, NSMidY(self.bounds) - 7, 14, 14); }
- (NSRect)searchTextBounds {
    CGFloat left = NSMaxX(self.searchButtonBounds) + 4;
    return NSMakeRect(left, NSMidY(self.bounds) - 8, NSMinX(self.cancelButtonBounds) - left - 2, 16);
}
@end

@interface PUDashboard () <NSSearchFieldDelegate>
@end

static PUButton *control(pulse_Object *button) {
    return (__bridge PUButton *)button;
}

@implementation PUDashboard {
    pulse_Toolbar _toolbar;
    pulse_Filters _filters;
    pulse_ListState _list;
    pulse_ListView _shown;
    PUButton *_peak, *_hardware, *_startDocker;
    PUHeart *_heart;
    PUCoreView *_cores;
    PUGPUView *_gpu;
    PUProcessView *_process;
    NSScrollView *_scroll, *_detailScroll;
    PUProcessTable *_table;
    NSSearchField *_search;
    PUStopPanel *_stopPanel;
    NSString *_notice;
    double _noticeUntil;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (NSArray *)accessibilityChildren {
    return _stopPanel && !_stopPanel.hidden ? @[_stopPanel] : super.accessibilityChildren;
}
- (BOOL)pinned { return control(_toolbar.pin).selected; }

- (void)showNotice:(NSString *)message {
    _notice = message;
    _noticeUntil = NSProcessInfo.processInfo.systemUptime + 5;
    self.needsDisplay = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (NSProcessInfo.processInfo.systemUptime >= self->_noticeUntil) {
            self->_notice = nil;
            self.needsDisplay = YES;
        }
    });
}

- (PUButton *)button:(NSRect)frame title:(NSString *)title label:(NSString *)label action:(SEL)action {
    PUButton *b = [[PUButton alloc] initWithFrame:frame];
    b.title = title;
    b.target = self;
    b.action = action;
    b.accessibilityLabel = label;
    [self addSubview:b];
    return b;
}
- (instancetype)initWithTimeline:(PUTimeline *)timeline {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 464, 650)])) return nil;
    _timeline = timeline;
    self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.wantsLayer = YES;
    self.layer.cornerRadius = 22;
    self.layer.masksToBounds = YES;
    _heart = [[PUHeart alloc] initWithFrame:NSMakeRect(14, 11, 34, 34)];
    _heart.wantsLayer = YES;
    [self addSubview:_heart];
    _toolbar = pulse_toolbar(PURef(self), PURef(timeline));
    PUCheckAppKit();
    _chart = [[PUChart alloc] initWithFrame:NSMakeRect(18, 161, 428, 168)];
    _chart.timeline = timeline;
    __weak PUDashboard *weakSelf = self;
    _chart.selectionChanged = ^{ [weakSelf showTopProcesses]; };
    [_chart setAccessibilityElement:YES];
    _chart.accessibilityRole = NSAccessibilityGroupRole;
    _chart.accessibilityHelp = @"Use the arrow keys to inspect samples. Press Space to resume live data.";
    [self addSubview:_chart];
    _peak = [self button:NSMakeRect(321, 335, 126, 26) title:@"" label:@"Inspect the highest visible sample"
                  action:@selector(selectPeak:)];
    _peak.symbol = @"arrow.up.right.circle";
    _hardware = [self button:NSMakeRect(18, 335, 106, 26) title:@"" label:@"Show CPU cores"
                          action:@selector(toggleHardware:)];
    _cores = [[PUCoreView alloc] initWithTimeline:timeline];
    _gpu = [[PUGPUView alloc] initWithTimeline:timeline];
    _detailScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(17, 378, 444, 230)];
    _detailScroll.drawsBackground = NO;
    _detailScroll.hasVerticalScroller = YES;
    _detailScroll.autohidesScrollers = YES;
    _detailScroll.verticalScroller.controlSize = NSControlSizeSmall;
    _process = [[PUProcessView alloc] initWithTimeline:timeline];
    _process.close = ^{ [weakSelf inspectProcess:nil]; };
    _detailScroll.documentView = _cores;
    _detailScroll.hidden = YES;
    [self addSubview:_detailScroll];
    _list.last_network = PUTrafficApps;
    _shown.state.scope = -1; // No filter group is visible before the first refresh.
    _search = [[PUFilterField alloc] initWithFrame:NSMakeRect(18, 414, 192, 24)];
    _search.controlSize = NSControlSizeSmall;
    _search.textColor = NSColor.whiteColor;
    _search.font = PUFont(12, NSFontWeightRegular);
    _search.delegate = self;
    _search.focusRingType = NSFocusRingTypeNone;
    _search.sendsSearchStringImmediately = YES;
    _search.maximumRecents = 0;
    _filters = pulse_filters(PURef(self), PURef(_search));
    PUCheckAppKit();
    _table = [[PUProcessTable alloc] initWithFrame:NSMakeRect(0, 0, 430, 165)];
    _table.requestStop = ^(PUProcess *process) { [weakSelf reviewStop:process]; };
    _process.requestStop = _table.requestStop;
    _table.inspect = ^(PUProcess *process) { [weakSelf inspectProcess:process]; };
    _table.showMembers = ^(PUProcess *process) { [weakSelf showMembers:process]; };
    // Reserve room for a permanent scroller when the user selects Always in macOS.
    _scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(17, 441, 444, 165)];
    _scroll.drawsBackground = NO;
    _scroll.scrollerStyle = NSScrollerStyleOverlay;
    _scroll.hasVerticalScroller = YES;
    _scroll.verticalScroller.controlSize = NSControlSizeSmall;
    _scroll.autohidesScrollers = YES;
    _scroll.documentView = _table;
    [self addSubview:_scroll];
    _startDocker = [self button:NSMakeRect(144, 500, 176, 28) title:@"Monitor local Docker"
                        label:@"Start local Docker statistics" action:@selector(toggleDocker:)];
    _startDocker.target = NSApp.delegate;
    _startDocker.symbol = @"shippingbox.fill";
    _startDocker.tint = PUAccent(PUNetwork);
    _startDocker.accessibilityHelp = @"Only read local containers. This can keep Docker awake. Turn it off in the Pulse menu.";
    _stopPanel = [[PUStopPanel alloc] initWithFrame:self.bounds];
    _stopPanel.onDismiss = ^{
        [weakSelf.timeline goLive];
        [weakSelf refresh:NO];
    };
    [self addSubview:_stopPanel];
    [self refresh:NO];
    return self;
}

- (void)reviewStop:(PUProcess *)process {
    if (_timeline.inspecting || !_stopPanel.hidden) return;
    // Keep the measurements under review still while the sampler continues.
    [_timeline step:0];
    [_chart refresh:NO];
    [_heart beat:0];
    PUButton *live = control(_toolbar.live);
    live.title = @"Review";
    live.symbol = @"pause.fill";
    live.frame = NSMakeRect(112, 16, 82, 25);
    live.tint = NSColor.whiteColor;
    self.needsDisplay = YES;
    [_stopPanel present:process];
}

- (NSSize)sizeForAvailableHeight:(CGFloat)height {
    // Fit whole rows without covering the Dock or the menu bar.
    CGFloat rows = MIN(10, MAX(1, floor((height - 485) / _table.rowHeight)));
    return NSMakeSize(464, 485 + rows * _table.rowHeight);
}
- (void)layout {
    [super layout];
    CGFloat height = self.bounds.size.height;
    [_detailScroll setFrameSize:NSMakeSize(444, height - 418)];
    [_scroll setFrameSize:NSMakeSize(444, height - 485)];
    [_startDocker setFrameOrigin:NSMakePoint(144, round(NSMidY(_scroll.frame)) + (height > 545 ? 0 : -14))];
}

- (void)refresh:(BOOL)animated {
    if (!_stopPanel.hidden) return;
    PUFrame *frame = _timeline.frame;
    pulse_Sample s = frame ? frame.sample : (pulse_Sample){.cpu = -1, .memory = -1, .gpu = -1, .up = -1, .down = -1};
    BOOL back = _timeline.inspecting;
    PUMetric metric = _timeline.metric;
    pulse_refresh_toolbar(&_toolbar, &s, metric, _timeline.range, back);
    PUCheckAppKit();
    animated = animated && !back && (self.window.occlusionState & NSWindowOcclusionStateVisible) &&
               !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    // Memory is a level, not a rate. Keep the CPU beat in that view.
    double activity = metric == PUGPU ? s.gpu : s.cpu;
    if (metric == PUNetwork) {
        double rate = pulse_value(&s, PUNetwork);
        activity = rate > 0 ? 100 * rate / (rate + 50000) : 0;
    }
    [_heart beat:animated && frame && activity > 0 ? sqrt(activity / 100) : 0];
    NSUInteger peak = _timeline.peak;
    _peak.enabled = peak != NSNotFound;
    if (_peak.enabled) {
        const pulse_Sample *point = &_timeline.history.samples[peak];
        _peak.title = [@"Peak " stringByAppendingString:PUValue(metric, pulse_value(point, metric))];
        _peak.accessibilityHelp = [NSString stringWithFormat:@"Inspect the peak at %@", PUClock(point->wall)];
    } else {
        _peak.title = @"No peak";
        _peak.accessibilityHelp = @"No reading for this metric";
    }
    _peak.tint = PUAccent(metric);
    _chart.accessibilityLabel = [NSString stringWithFormat:@"%@ history, %@", PULabel(metric),
                                  frame ? PUClock(s.wall) : @"no sample"];
    BOOL gpu = metric == PUGPU;
    BOOL detail = _hardware.selected || _process.targetProcess;
    _hardware.hidden = metric != PUCPU && !gpu;
    _hardware.title = _hardware.selected ? @"Back to list" : gpu ? @"GPU detail ›" :
        [NSString stringWithFormat:@"%lu cores ›", NSProcessInfo.processInfo.processorCount];
    _hardware.symbol = _hardware.selected ? @"list.bullet" : gpu ? PUSymbolName(PUGPU) : @"cpu";
    _hardware.tint = gpu ? PUAccent(PUGPU) : PUColor(0xff9aa7);
    _hardware.accessibilityLabel = _hardware.selected ? @"Show process list" : gpu ? @"Show GPU details" : @"Show CPU cores";
    _detailScroll.hidden = !detail;
    pulse_ListView listView = {.state = _list, .inspecting = back, .detail = detail};
    pulse_ListOrder order = pulse_refresh_filters(&_filters, &_shown, &listView);
    PUCheckAppKit();
    self.needsDisplay = YES;
    [_chart refresh:animated];
    if (detail) {
        _scroll.hidden = _startDocker.hidden = YES;
        if (_process.targetProcess) [_process refresh];
        else if (gpu) [_gpu refresh];
        else [_cores refresh];
        return;
    }
    control(_filters.scopes[PUAgents]).title = frame.agents ?
        [NSString stringWithFormat:@"Agents %lu", frame.agents] : @"Agents";
    _table.sortUpload = _list.upload;
    [_table showFrame:frame scope:_list.scope sortBy:order.metric ascending:order.ascending live:!back animated:animated];
    _scroll.hidden = !_table.numberOfRows;
    _startDocker.hidden = _list.scope != PUDocker || back || !frame || frame.monitoringDocker;
}

- (void)drawRect:(NSRect)dirty {
    NSRect bounds = self.bounds;
    NSBezierPath *surface = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, .5, .5) xRadius:22 yRadius:22];
    // The layer clips on screen. Bitmap captures bypass the layer mask.
    if (!NSGraphicsContext.currentContext.isDrawingToScreen) [surface addClip];
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    BOOL solid = workspace.accessibilityDisplayShouldReduceTransparency ||
                 workspace.accessibilityDisplayShouldIncreaseContrast;
    [[[NSGradient alloc] initWithColors:@[[PUColor(0x241d29) colorWithAlphaComponent:solid ? 1 : .71],
                                          [PUColor(0x100c15) colorWithAlphaComponent:solid ? 1 : .84],
                                          [PUColor(0x13121d) colorWithAlphaComponent:solid ? 1 : .75]]]
        drawInRect:bounds angle:90];
    NSGradient *light = [[NSGradient alloc] initWithStartingColor:[PUColor(0xe91437) colorWithAlphaComponent:.24]
                                                     endingColor:[PUColor(0xe91437) colorWithAlphaComponent:0]];
    [light drawFromCenter:NSMakePoint(10, -14) radius:0 toCenter:NSMakePoint(10, -14) radius:292 options:0];
    NSGradient *reflection = [[NSGradient alloc] initWithStartingColor:[NSColor.whiteColor colorWithAlphaComponent:.05]
                                                          endingColor:[NSColor.whiteColor colorWithAlphaComponent:0]];
    [reflection drawInRect:NSMakeRect(0, 0, bounds.size.width, 68) angle:90];
    [[NSColor.whiteColor colorWithAlphaComponent:.24] setStroke];
    surface.lineWidth = 1.2;
    [surface stroke];
    NSGradient *glow = [[NSGradient alloc] initWithStartingColor:[PUAccent(PUCPU) colorWithAlphaComponent:.28]
                                                   endingColor:[PUAccent(PUCPU) colorWithAlphaComponent:0]];
    [glow drawFromCenter:NSMakePoint(31, 28) radius:0 toCenter:NSMakePoint(31, 28) radius:25 options:0];
    PUText(@"Pulse", NSMakeRect(50, 11, 64, 34), PUFont(20, NSFontWeightBold), NSColor.whiteColor, NSTextAlignmentLeft);
    PURound(control(_toolbar.live).frame, 9, _timeline.inspecting ? PUColor(0xd52846) : [PUAccent(PUCPU) colorWithAlphaComponent:.1]);
    if (_peak.enabled) PURound(_peak.frame, 8, [PUAccent(_timeline.metric) colorWithAlphaComponent:.10]);
    PURound(NSMakeRect(248, 13, 126, 31), 10, [NSColor.blackColor colorWithAlphaComponent:.21]);
    if (_detailScroll.hidden) {
        NSColor *rail = [NSColor.blackColor colorWithAlphaComponent:.22];
        if (_timeline.metric == PUNetwork) {
            PURound(NSMakeRect(16, 380, 138, 30), 10, rail);
            PURound(NSMakeRect(236, 380, 210, 30), 10, rail);
        } else PURound(NSMakeRect(176, 380, 271, 30), 10, rail);
    }
    NSColor *separator = [NSColor.whiteColor colorWithAlphaComponent:.1];
    PURound(NSMakeRect(20, 369, 424, 1), .5, separator);
    CGFloat footer = NSMaxY(bounds) - 36;
    PURound(NSMakeRect(20, footer, 424, 1), .5, separator);

    PUFrame *frame = _timeline.frame;
    pulse_Sample s = frame.sample;
    NSString *context;
    NSProcessInfo *info = NSProcessInfo.processInfo;
    if (!_hardware.hidden)
        PURound(_hardware.frame, 8, [PUAccent(_timeline.metric) colorWithAlphaComponent:.12]);
    switch (_timeline.metric) {
        case PUCPU:
            context = [NSString stringWithFormat:@"%@ in visible processes", frame ? PUShare(frame.attributedCPU) : @"—"];
            break;
        case PUMemory: context = [NSString stringWithFormat:@"Memory used  ·  %.0f GiB installed",
                                  info.physicalMemory / 1073741824.]; break;
        case PUGPU: {
            PUGPUDevice *device = frame.graphics.devices.firstObject;
            if (frame.graphics.devices.count > 1)
                context = [NSString stringWithFormat:@"Busiest of %lu GPUs", frame.graphics.devices.count];
            else if (_hardware.selected && device)
                context = @"Device use  ·  0–100%";
            else if (device.cores)
                context = [NSString stringWithFormat:@"%@  ·  %lu cores", device.model, device.cores];
            else context = device.model ?: @"GPU data unavailable";
            break;
        }
        case PUNetwork: context = frame && s.down >= 0 ?
            [NSString stringWithFormat:@"↓ %@    ↑ %@   ·   This Mac", PUValue(PUNetwork, s.down),
             PUValue(PUNetwork, s.up)] : @"This Mac  ·  Network unavailable"; break;
        default: context = @""; break;
    }
    CGFloat textStart = _hardware.hidden ? 21 : 134;
    PUText(context, NSMakeRect(textStart, 333, 319 - textStart, 29), PUFont(12, NSFontWeightMedium),
           PUColor(0xc3c3cf), NSTextAlignmentLeft);
    NSColor *dim = PUColor(0xb1afbd);
    if (_detailScroll.hidden) [self drawListHeader:frame color:dim];
    if (_notice && info.systemUptime < _noticeUntil) {
        PUText(_notice, NSMakeRect(18, footer + 5, 428, 26), PUFont(12, NSFontWeightMedium),
               NSColor.whiteColor, NSTextAlignmentCenter);
        return;
    }
    NSString *hint = _timeline.locked ? @"← →  Step     Space  Live" :
                     _timeline.inspecting ? @"Click to hold this sample" :
                     _detailScroll.hidden ? @"Drag the chart  ·  Click a row" : @"Drag to inspect a sample";
    if (_detailScroll.hidden && !_timeline.inspecting && PUIsPortScope(_list.scope)) hint = @"TCP listeners  ·  Bound UDP";
    if (_detailScroll.hidden && !_timeline.inspecting && PUIsTrafficScope(_list.scope)) hint = @"External TCP + UDP";
    if (_detailScroll.hidden && !_timeline.inspecting && PUIsGPUScope(_list.scope)) hint = @"GPU time per second";
    if (_detailScroll.hidden && _list.scope == PUDocker) hint = @"100% = 1 guest core";
    PUSymbol(_timeline.locked ? @"pause.circle" : @"cursorarrow.motionlines",
             NSMakeRect(20, footer + 11, 14, 14), dim);
    PUText(hint, NSMakeRect(41, footer + 5, 210, 26), PUFont(11.5, NSFontWeightMedium), dim, NSTextAlignmentLeft);
    NSString *coverage = frame.total ? [NSString stringWithFormat:@"%lu of %lu processes visible",
                                       frame.visible, frame.total] : @"No process data";
    if (PUIsPortScope(_list.scope)) coverage = frame.sockets ?
        [NSString stringWithFormat:@"%ld %@  ·  %lu of %lu checked", _table.numberOfRows,
            _table.numberOfRows == 1 ? @"port" : @"ports",
            frame.sockets.checked, frame.total] : @"No port data";
    if (PUIsTrafficScope(_list.scope)) {
        NSString *unit = _list.scope == PUTrafficApps ? (_table.numberOfRows == 1 ? @"app" : @"apps") :
            (_table.numberOfRows == 1 ? @"process" : @"processes");
        coverage = [NSString stringWithFormat:@"%ld %@  ·  %lu measured %@", _table.numberOfRows, unit,
                    frame.traffic.count, frame.traffic.count == 1 ? @"PID" : @"PIDs"];
    }
    if (_list.scope == PUTree) coverage = @"Branches sorted by use";
    if (_list.scope == PUDocker) coverage = frame.docker ?
        [NSString stringWithFormat:@"%lu of %lu containers", frame.docker.rows.count, frame.docker.listed] :
        @"No container data";
    if (PUIsGPUScope(_list.scope)) coverage = frame.graphics.owners.count ?
        [NSString stringWithFormat:@"%ld of %lu GPU processes", _table.numberOfRows, frame.graphics.owners.count] :
        @"No GPU process data";
    if (_hardware.selected) coverage = _timeline.metric == PUGPU ? @"Stages can overlap" : @"Click a core for details";
    if (_process.targetProcess) coverage = @"Esc  Back to list";
    PUText(coverage, NSMakeRect(222, footer + 5, 222, 26), PUDigits(11.5, NSFontWeightRegular), dim, NSTextAlignmentRight);
}
- (void)drawListHeader:(PUFrame *)frame color:(NSColor *)dim {
    pulse_Sample s = frame.sample;
    BOOL network = _timeline.metric == PUNetwork;
    if (!network) {
        NSString *heading = PUIsGPUScope(_list.scope) ? @"GPU tasks" :
                            @[@"Processes", @"Agent tasks", @"Process tree", @"Containers"][_list.scope];
        PUText(heading, NSMakeRect(19, 379, 94, 32), PUFont(14.5, NSFontWeightSemibold),
               NSColor.whiteColor, NSTextAlignmentLeft);
    }
    PUText(frame ? PUClock(s.wall) : @"—", NSMakeRect(network ? 161 : 107, 382, 62, 27),
           PUDigits(11.5, NSFontWeightMedium), _timeline.inspecting ? PUColor(0xff8e9b) : dim, NSTextAlignmentRight);
    if (PUIsPortScope(_list.scope))
        PUText(@"Binding", control(_filters.secondary).frame, PUFont(12, NSFontWeightMedium), dim, NSTextAlignmentCenter);
    BOOL actions = !_timeline.inspecting && _list.scope != PUDocker && _list.scope != PUTrafficApps;
    CGFloat idRight = PUIsTrafficScope(_list.scope) ? (actions ? 246 : 262) : actions ? 258 : 267;
    PUText(_list.scope == PUDocker ? @"ID" : _list.scope == PUTrafficApps ? @"Tasks" : @"PID",
           NSMakeRect(idRight - 47, 414, 47, 24),
           PUFont(12, NSFontWeightMedium), dim, NSTextAlignmentRight);
    if (!_startDocker.hidden) {
        PURound(_startDocker.frame, 8, [PUAccent(PUNetwork) colorWithAlphaComponent:.13]);
        if (_scroll.frame.size.height > 60)
            PUText(@"Local queries can keep the Docker VM awake.",
                   NSMakeRect(32, NSMinY(_startDocker.frame) - 31, 400, 24),
                   PUFont(12, NSFontWeightMedium), dim, NSTextAlignmentCenter);
    } else if (!_table.numberOfRows) {
        NSString *message = !_timeline.history.count ? @"Collecting the first sample…" :
            !frame ? @"No sample at this time" :
            _table.filter.length ? @"No matches in this sample" :
            PUIsTrafficScope(_list.scope) ? (_table.trafficBundle ? @"No measured traffic for this app" :
                frame.traffic && !_timeline.inspecting ? @"Waiting for a second network sample…" : @"No app traffic readings for this sample") :
            PUIsGPUScope(_list.scope) ? (!frame.graphics.owners.count ? @"No GPU process counters in this sample" :
                                     _list.scope == PUGPUAgents ? @"No visible agent with a GPU client" :
                                     @"No measured GPU activity for these processes") :
            PUIsPortScope(_list.scope) ? (!frame.sockets.checked ? @"Port data unavailable" :
                                      _list.scope == PUTCP ? @"No visible TCP listeners" :
                                      _list.scope == PUUDP ? @"No visible bound UDP ports" :
                                      @"No visible listeners or bound UDP ports") :
            _list.scope == PUDocker ? (!frame.monitoringDocker ? @"Docker monitoring was off at this time" :
                                   !frame.docker ? @"Local Docker engine unavailable" :
                                   frame.docker.listed ? @"Container statistics unavailable" : @"No containers running") :
            !frame.visible ? @"Process data unavailable" :
            _list.scope == PUAgents ? @"No recognized agents at this time" :
            frame.attributedCPU < 0 ? @"Process CPU data unavailable" : @"No measured CPU activity";
        PUText(message, _scroll.frame, PUFont(13, NSFontWeightMedium), dim, NSTextAlignmentCenter);
    }
}
- (void)inspectProcess:(PUProcess *)process {
    if (!_stopPanel.hidden) return;
    _process.targetProcess = process;
    _hardware.selected = NO;
    _detailScroll.documentView = process ? _process : nil;
    [self.window makeFirstResponder:self];
    [self refresh:NO];
    if (process) [_process scrollPoint:NSZeroPoint];
}
- (void)toggleHardware:(PUButton *)button {
    _process.targetProcess = nil;
    button.selected = !button.selected;
    _detailScroll.documentView = _timeline.metric == PUGPU ? (NSView *)_gpu : _cores;
    [self.window makeFirstResponder:self];
    [self refresh:NO];
    if (button.selected) [_detailScroll.documentView scrollPoint:NSZeroPoint];
}
- (void)showTopProcesses {
    [self refresh:NO];
    if (_table.numberOfRows && _scroll.contentView.bounds.origin.y > 0) [_table scrollRowToVisible:0];
}
- (void)goLive {
    [_timeline goLive];
    [self showTopProcesses];
}
- (void)dismissInspection {
    if (!_stopPanel.hidden) [_stopPanel dismiss];
    _process.targetProcess = nil;
    _hardware.selected = NO;
    [_timeline goLive];
}
- (void)changeMetric:(PUButton *)button {
    PUMetric metric = (PUMetric)button.tag;
    BOOL resetSearch = pulse_select_metric(&_list, _timeline.metric, metric);
    PUCheckAppKit();
    if (resetSearch) [self clearSearch];
    _timeline.metric = metric;
    if (metric != PUCPU && metric != PUGPU) _hardware.selected = NO;
    if (_hardware.selected) {
        _detailScroll.documentView = metric == PUGPU ? (NSView *)_gpu : _cores;
        [_detailScroll.documentView scrollPoint:NSZeroPoint];
    }
    [_chart updateTrackingAreas];
    [self.window invalidateCursorRectsForView:_chart];
    [self showTopProcesses];
}
- (void)changeRange:(PUButton *)button { _timeline.range = button.tag; [self refresh:NO]; }
- (void)setPinned:(BOOL)pinned {
    pulse_pin(&_toolbar, pinned);
    PUCheckAppKit();
}
- (void)pin:(PUButton *)button { self.pinned = !self.pinned; }
- (void)menu:(PUButton *)button { self.showMenu(button); }
- (void)selectPeak:(PUButton *)button { [_timeline selectPeak]; [self showTopProcesses]; }
- (void)clearSearch {
    _table.trafficBundle = nil;
    if (_search.stringValue.length) _search.stringValue = @"";
    _table.filter = @"";
}
- (void)changeNetworkView:(PUButton *)button {
    if (button.selected) return;
    _list.scope = button.tag;
    [self clearSearch];
    [self showTopProcesses];
}
- (void)showMembers:(PUProcess *)process {
    _list.scope = PUTrafficProcesses;
    _table.trafficBundle = process.bundleID;
    _table.filter = @"";
    _search.stringValue = process.appName;
    [self showTopProcesses];
}
- (void)changeFilter:(PUButton *)button {
    if (!PUIsPortScope(_list.scope)) [self clearSearch];
    _list.scope = button.tag;
    [self showTopProcesses];
}
- (void)controlTextDidChange:(NSNotification *)note {
    _table.trafficBundle = nil;
    _table.filter = [_search.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [self showTopProcesses];
}
- (void)sort:(PUButton *)button {
    pulse_sort(&_list, PURef(button) == _filters.secondary);
    PUCheckAppKit();
    [self showTopProcesses];
}
- (BOOL)handleKey:(NSEvent *)event {
    if (!_stopPanel.hidden) {
        if (event.keyCode == 53) [_stopPanel dismiss];
        return event.keyCode == 53 || event.keyCode == 123 || event.keyCode == 124;
    }
    if ((event.modifierFlags & NSEventModifierFlagCommand) && [event.charactersIgnoringModifiers isEqualToString:@"f"]) {
        if (!_detailScroll.hidden) [self inspectProcess:nil];
        [_search selectText:nil];
        return YES;
    }
    if (_search.currentEditor) {
        if (event.keyCode != 53 && event.keyCode != 36) return NO;
        if (event.keyCode == 53) {
            [self clearSearch];
            [self showTopProcesses];
        }
        [self.window makeFirstResponder:self];
        return YES;
    }
    if (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) return NO;
    switch (event.keyCode) {
        case 123: case 124: {
            NSInteger delta = event.modifierFlags & NSEventModifierFlagShift ? 10 : 1;
            [_timeline step:event.keyCode == 123 ? -delta : delta];
            [self refresh:NO];
            return YES;
        }
        case 53:
            if (_process.targetProcess || _hardware.selected) { [self inspectProcess:nil]; return YES; }
            if (!_timeline.inspecting) return NO;
            // fall through
        case 49: [self goLive]; return YES;
        default: return NO;
    }
}
@end
