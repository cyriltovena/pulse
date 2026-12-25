#import "Rows.h"
#import "AppKitBridge.h"
#import <QuartzCore/QuartzCore.h>

NSImage *PUAppIcon(NSString *bundle) {
    if (!bundle.length) return nil;
    static NSCache<NSString *, NSImage *> *cache;
    if (!cache) { cache = [NSCache new]; cache.countLimit = 64; }
    NSImage *icon = [cache objectForKey:bundle];
    if (!icon && [bundle isEqualToString:@"dev.cyriltovena.pulse"]) {
        // Launch Services can still hold an older icon after an in-place rebuild.
        NSURL *url = [NSBundle.mainBundle URLForResource:@"Pulse" withExtension:@"icns"];
        if (url) icon = [[NSImage alloc] initWithContentsOfURL:url];
        if (icon) [cache setObject:icon forKey:bundle];
    }
    if (!icon) {
        NSURL *url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundle];
        if (!url) return nil;
        icon = [NSWorkspace.sharedWorkspace iconForFile:url.path];
        [cache setObject:icon forKey:bundle];
    }
    return icon;
}

NSString *PUShare(double percent) {
    if (percent < 0) return @"—";
    if (percent > 0 && percent < .05) return @"<0.1%";
    return [NSString stringWithFormat:@"%.1f%%", percent];
}

NSString *PUGPUTime(double value) {
    if (value < 0) return @"—";
    if (value > 0 && value < .05) return @"<0.1 ms/s";
    return [NSString stringWithFormat:value > 0 && value < 100 ? @"%.1f ms/s" : @"%.0f ms/s", value];
}

NSString *PUPortScope(PUPort *port) {
    return @[@"Loopback", @"All IPs", @"One IP"][port.binding];
}

NSString *PUPortType(PUPort *port) {
    return port.udp ? @"UDP" : @"TCP";
}

@interface PUStopButton : PUButton
@property(nonatomic) PUProcess *process;
@property(nonatomic, weak) PUProcessTable *table;
@end
@implementation PUStopButton {
    PUProcess *_pressed;
}
- (void)mouseDown:(NSEvent *)event {
    // Keep the mouse-down identity if a sample reorders the list mid-click.
    _pressed = _process;
    [super mouseDown:event];
    _pressed = nil;
}
- (void)requestStop:(id)sender {
    PUProcess *process = _pressed ?: _process;
    if (process && _table.requestStop) _table.requestStop(process);
}
@end

@interface PUProcessCell : NSTableCellView
@property(nonatomic) PUProcess *process;
@property(nonatomic) PUContainer *container;
@property(nonatomic) PUPort *port;
@property(nonatomic) PUGPUUsage *gpu;
@property(nonatomic) pulse_DetailRow detailRow;
@property(nonatomic) BOOL grouped, upload;
@property(nonatomic) PUStopButton *stopButton;
@property(nonatomic) BOOL tree;
@property(nonatomic) NSUInteger depth;
@property(nonatomic) PUMetric sort;
@property(nonatomic) BOOL live;
@property(nonatomic) CGFloat meterWidth;
@end

@implementation PUProcessCell
- (BOOL)isFlipped { return YES; }
- (BOOL)accessibilityPerformPress {
    if (!_process) return NO;
    PUProcessTable *table = _stopButton.table;
    if (_detailRow.tasks > 1) table.showMembers(_process);
    else table.inspect(_process);
    return YES;
}
- (void)resetCursorRects {
    if (_process) [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}
- (void)drawRect:(NSRect)dirty {
    if (!_process && !_container && !_gpu) return;
    CGFloat height = self.bounds.size.height;
    pulse_Process p = _process.usage;
    CGFloat indent = MIN(_depth, 5) * 12;
    if (_depth) {
        NSColor *branch = PUColor(0x776b7a);
        PURound(NSMakeRect(indent + 1, 0, 1, height / 2), .5, branch);
        PURound(NSMakeRect(indent + 1, height / 2, 5, 1), .5, branch);
    }
    NSRect tile = NSMakeRect(3 + indent, (height - 24) / 2, 24, 24);
    NSImage *icon = PUAppIcon(_process.bundleID);
    if (_container) {
        PURound(NSInsetRect(tile, 1, 1), 6, PUColor(0x182b40));
        PUSymbol(@"shippingbox.fill", NSInsetRect(tile, 4, 4), PUAccent(PUNetwork));
    } else if (_gpu && !_process) {
        PURound(NSInsetRect(tile, 1, 1), 6, PUColor(0x2a2a34));
        PUSymbol(@"lock.fill", NSInsetRect(tile, 5, 5), PUColor(0xbdbdca));
    } else if (icon) {
        [icon drawInRect:NSInsetRect(tile, -1, -1) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                fraction:1 respectFlipped:YES hints:nil];
    } else {
        PURound(NSInsetRect(tile, 1, 1), 6, p.agent ? PUColor(0x392937) : PUColor(0x2a2a34));
        PUSymbol(p.agent ? @"chevron.left.forwardslash.chevron.right" : @"terminal",
                 NSInsetRect(tile, 4, 4), p.agent ? PUColor(0xff9ca7) : PUColor(0xbdbdca));
    }
    CGFloat edge = _detailRow.tasks ? (_live ? 180 : 196) : _live ? 192 : 201;
    CGFloat width = edge - 35 - indent;
    if (p.agent && !_grouped && (!_tree || p.agent == p.pid)) {
        NSString *tag = p.agent == p.pid ? @"Agent" : [@"via " stringByAppendingString:_process.agent];
        NSFont *font = PUFont(10, NSFontWeightSemibold);
        CGFloat size = ceil([tag sizeWithAttributes:@{NSFontAttributeName:font}].width) + 10;
        NSRect badge = NSMakeRect(edge - size, (height - 17) / 2, size, 17);
        PURound(badge, 5, PUColor(0x3a212b));
        PUText(tag, badge, font, PUColor(0xff9aa7), NSTextAlignmentCenter);
        width -= size + 4;
    }
    NSString *name = _grouped ? _process.appName : _container ? _container.name : _process.name ?: _gpu.name;
    PUText(name, NSMakeRect(34 + indent, 0, width, height), PUFont(13, NSFontWeightMedium),
           PUColor(0xeeeef4), NSTextAlignmentLeft);
    NSString *identifier = _grouped ? [NSString stringWithFormat:@"%llu ›", _detailRow.tasks] :
        _container ? [_container.identifier substringToIndex:6] :
        [NSString stringWithFormat:@"%u", _gpu ? _gpu.pid : p.pid];
    PUText(identifier, NSMakeRect(edge, 0, 49, height),
           PUDigits(_container ? 11 : 11.5, NSFontWeightRegular), PUColor(0xa6a6b3), NSTextAlignmentRight);

    if (!_stopButton.hidden) PURound(_stopButton.frame, 6, [PUAccent(PUCPU) colorWithAlphaComponent:.115]);
    if (_port) {
        CGFloat start = _live ? 244 : 255;
        PUText(PUPortType(_port), NSMakeRect(start, 0, 29, height), PUFont(10, NSFontWeightSemibold),
               PUColor(0xadaabb), NSTextAlignmentRight);
        PUText([NSString stringWithFormat:@"%u", _port.number], NSMakeRect(start + 29, 0, 44, height),
               PUDigits(12, NSFontWeightSemibold), PUAccent(PUNetwork), NSTextAlignmentRight);
        PUText(PUPortScope(_port), NSMakeRect(start + 74, 0, _live ? 65 : 75, height),
               PUFont(11.5, NSFontWeightMedium), PUColor(0xdadae3), NSTextAlignmentRight);
        return;
    }
    if (_detailRow.tasks) {
        CGFloat right = _live ? 383 : 423;
        CGFloat width = (right - edge - 49) / 2;
        NSRect down = NSMakeRect(right - 2 * width, 0, width - 2, height);
        NSRect up = NSMakeRect(right - width, 0, width, height);
        NSFont *font = PUDigits(11.5, NSFontWeightMedium);
        NSColor *dim = PUColor(0xc8c9d3), *ink = PUAccent(PUNetwork);
        PUText(PUValue(PUNetwork, _detailRow.down), down, font, _upload ? dim : ink, NSTextAlignmentRight);
        PUText(PUValue(PUNetwork, _detailRow.up), up, font, _upload ? ink : dim, NSTextAlignmentRight);
        if (_meterWidth > 0) {
            NSRect meter = NSMakeRect(NSMaxX(_upload ? up : down) - 51, height - 5, _meterWidth, 2.5);
            PURound(meter, 1.25, ink);
        }
        return;
    }
    NSRect cpu = NSMakeRect(_live ? 246 : 255, 0, 59, height);
    NSRect secondary = NSMakeRect(_live ? 309 : 328, 0, 74, height);
    double percent = _container ? _container.cpu : _process ? p.cpu : -1;
    NSString *detail = _gpu ? PUGPUTime(_gpu.millisecondsPerSecond) :
        PUValue(PUMemory, _container ? _container.memory : p.memory);
    if (_meterWidth >= 0) {
        NSRect meter = NSMakeRect(NSMaxX(_sort == PUCPU ? cpu : secondary) - 51, height - 5, 51, 2.5);
        PURound(meter, 1.25, PUColor(0x33333e));
        meter.size.width = _meterWidth;
        if (meter.size.width > 0) PURound(meter, 1.25, PUAccent(_sort));
    }
    PUText(PUShare(percent), cpu, PUDigits(12.5, NSFontWeightMedium),
           _sort == PUCPU ? PUColor(0xff8493) : PUColor(0xc3c3cf), NSTextAlignmentRight);
    NSColor *color = _sort == PUGPU ? PUAccent(PUGPU) : _sort == PUMemory ? PUColor(0xc1acff) : PUColor(0xdadae3);
    PUText(detail, secondary, PUDigits(_gpu ? 12 : 12.5, NSFontWeightMedium), color, NSTextAlignmentRight);
}
@end

@interface PUProcessTable () <NSTableViewDelegate, NSTableViewDataSource>
@end

@implementation PUProcessTable {
    PUProcessList *_processes;
    // A detail row borrows its owner and item for exactly this displayed sample.
    NSArray *_owners;
    NSData *_details;
    PUProcess *_pressed;
    NSInteger _pressedRow;
    BOOL _pressedGroup;
    PUScope _scope;
    PUMetric _sort;
    BOOL _live;
    double _maximum;
}
- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.style = NSTableViewStylePlain;
    self.headerView = nil;
    self.backgroundColor = NSColor.clearColor;
    self.intercellSpacing = NSZeroSize;
    self.rowHeight = 33;
    self.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"usage"];
    column.width = frame.size.width;
    [self addTableColumn:column];
    self.delegate = self;
    self.dataSource = self;
    return self;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (pulse_DetailRow)detailAtRow:(NSInteger)row {
    if ((NSUInteger)row >= _details.length / sizeof(pulse_DetailRow)) return (pulse_DetailRow){0};
    return ((const pulse_DetailRow *)_details.bytes)[row];
}

- (PUProcess *)processAtRow:(NSInteger)row {
    if (row < 0) return nil;
    if (_processes) return [_processes processAtRow:row];
    return (__bridge PUProcess *)[self detailAtRow:row].owner;
}

- (void)mouseDown:(NSEvent *)event {
    // A row opens an inspector, independent of AppKit selection state.
    // Preserve the pressed identity if the live table reorders before release.
    _pressedRow = [self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    _pressed = [self processAtRow:_pressedRow];
    _pressedGroup = _pressed && [self detailAtRow:_pressedRow].tasks > 1;
}

- (void)mouseUp:(NSEvent *)event {
    PUProcess *process = _pressed;
    _pressed = nil;
    if (!process || _pressedRow != [self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]]) return;
    if (_pressedGroup) self.showMembers(process);
    else self.inspect(process);
}

- (void)showFrame:(PUFrame *)frame scope:(PUScope)scope sortBy:(PUMetric)metric
        ascending:(BOOL)ascending live:(BOOL)live animated:(BOOL)animated {
    _scope = scope;
    _sort = metric;
    BOOL memory = metric == PUMemory;
    _live = live;
    NSString *filter = self.filter;
    if (scope >= PUDocker) {
        _processes = nil;
        PUTrafficSample *rates = PUIsTrafficScope(scope) ? frame.traffic : nil;
        pulse_ListOrder order = {.metric = metric, .ascending = ascending};
        pulse_DetailList list = pulse_details(PURef(frame), scope, &order, self.sortUpload,
            PURef(filter), PURef(self.trafficBundle), rates.rows, rates.count);
        PUCheckAppKit();
        _owners = (__bridge NSArray *)list.owners;
        _details = (__bridge NSData *)list.data;
        _maximum = list.maximum;
    } else {
        _owners = nil;
        _details = nil;
        pulse_Order order = {.scope = scope, .memory = memory, .ascending = ascending};
        _processes = [[PUProcessList alloc] initWithFrame:frame order:order filter:filter];
        _maximum = _processes.maximum;
    }
    if (!animated) {
        [self reloadData];
        return;
    }
    // Preserve row views and the scroll offset on each new live sample.
    if (self.numberOfRows != [self numberOfRowsInTableView:self]) [self noteNumberOfRowsChanged];
    [self enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *row, NSInteger index) {
        PUProcessCell *cell = [row viewAtColumn:0];
        if (cell && index >= 0 && index < self.numberOfRows)
            [self configureCell:cell row:index animated:YES];
    }];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return _processes ? _processes.count : _details.length / sizeof(pulse_DetailRow);
}
- (void)configureCell:(PUProcessCell *)cell row:(NSInteger)row animated:(BOOL)animated {
    pulse_DetailRow detail = [self detailAtRow:row];
    PUProcess *process = _processes ? [_processes processAtRow:row] : (__bridge PUProcess *)detail.owner;
    PUContainer *box = _scope == PUDocker ? (__bridge PUContainer *)detail.item : nil;
    PUGPUUsage *gpu = PUIsGPUScope(_scope) ? (__bridge PUGPUUsage *)detail.item : nil;
    BOOL changed = box ? ![cell.container.identifier isEqual:box.identifier] :
        gpu.pid != cell.gpu.pid || process.usage.start != cell.process.usage.start || process.usage.pid != cell.process.usage.pid;
    CGFloat oldMeter = cell.meterWidth;
    NSString *oldLabel = cell.accessibilityLabel;
    cell.process = process;
    cell.container = box;
    cell.gpu = gpu;
    cell.detailRow = detail;
    cell.grouped = _scope == PUTrafficApps;
    cell.upload = _sortUpload;
    cell.port = PUIsPortScope(_scope) ? (__bridge PUPort *)detail.item : nil;
    cell.tree = _scope == PUTree;
    cell.depth = [_processes depthAtRow:row];
    cell.sort = _sort;
    cell.live = _live && !box && !cell.grouped;
    if (_processes) detail.level = _sort == PUMemory ? process.usage.memory : process.usage.cpu;
    cell.meterWidth = pulse_meter(&detail, _maximum);
    cell.stopButton.hidden = !cell.live || process.usage.pid <= 1 || process.usage.pid == (uint32_t)getpid();
    cell.stopButton.process = cell.stopButton.hidden ? nil : process;
    if (!cell.stopButton.hidden) {
        NSString *title = [NSString stringWithFormat:@"Stop %@ (PID %u)", process.name, process.usage.pid];
        cell.stopButton.accessibilityLabel = title;
    }
    if (detail.tasks) {
        NSString *owner = cell.grouped ? [NSString stringWithFormat:@"%llu %@", detail.tasks, detail.tasks == 1 ? @"task" : @"tasks"] :
            [NSString stringWithFormat:@"PID %u", process.usage.pid];
        cell.accessibilityLabel = [NSString stringWithFormat:@"%@  ·  %@  ·  Down %@  ·  Up %@",
            cell.grouped ? process.appName : process.name, owner, PUValue(PUNetwork, detail.down), PUValue(PUNetwork, detail.up)];
    } else if (gpu) {
        NSString *cpu = process ? PUShare(process.usage.cpu) : @"unavailable";
        cell.accessibilityLabel = [NSString stringWithFormat:@"%@  ·  PID %u  ·  CPU %@  ·  GPU time %@%@",
            process.name ?: gpu.name, gpu.pid, cpu, PUGPUTime(gpu.millisecondsPerSecond),
            process && _live ? @"" : @"  ·  Read only"];
    } else if (cell.port) {
        cell.accessibilityLabel = [NSString stringWithFormat:@"%@  ·  PID %u  ·  %@ %u  ·  %@",
            process.name, process.usage.pid, PUPortType(cell.port), cell.port.number, PUPortScope(cell.port)];
    } else if (box) {
        cell.accessibilityLabel = [NSString stringWithFormat:@"%@  ·  %@\nCPU %@ of one guest core  ·  %@ memory",
                        box.name, [box.identifier substringToIndex:12], PUShare(box.cpu), PUValue(PUMemory, box.memory)];
    } else {
        NSString *agent = process.agent ? [NSString stringWithFormat:@"  ·  %@ PID %u", process.agent,
                                           process.usage.agent] : @"";
        NSString *parent = process.parent ? [NSString stringWithFormat:@"\nParent  ·  %@ (PID %u)",
                                               process.parent.name, process.parent.usage.pid] : @"";
        cell.accessibilityLabel = [NSString stringWithFormat:@"%@  ·  PID %u%@%@\nCPU %@ of this Mac  ·  %@ footprint\n%@",
                        process.name, process.usage.pid, agent, parent, PUShare(process.usage.cpu),
                        PUValue(PUMemory, process.usage.memory),
                        _live ? @"Live process" : @"Historical sample  ·  Read only"];
    }
    // The label already includes the displayed numbers and identity. The
    // relative bar can change independently when another process gets busy.
    if (animated && !changed && !cell.tree && oldMeter == cell.meterWidth &&
        [oldLabel isEqualToString:cell.accessibilityLabel]) return;
    cell.needsDisplay = YES;
    [cell.layer removeAnimationForKey:@"arrival"];
    if (animated && changed) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @.55;
        fade.toValue = @1;
        fade.duration = .19;
        [cell.layer addAnimation:fade forKey:@"arrival"];
    }
}
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    PUProcessCell *cell = [tableView makeViewWithIdentifier:@"usage" owner:self];
    if (!cell) {
        cell = [[PUProcessCell alloc] initWithFrame:NSMakeRect(0, 0, column.width, self.rowHeight)];
        cell.identifier = @"usage";
        cell.wantsLayer = YES;
        PUStopButton *stop = [[PUStopButton alloc] initWithFrame:NSMakeRect(389, 6, 39, 21)];
        stop.title = @"Stop";
        stop.tint = PUColor(0xff9ca7);
        stop.font = PUFont(11, NSFontWeightSemibold);
        stop.table = self;
        stop.target = stop;
        stop.action = @selector(requestStop:);
        cell.stopButton = stop;
        [cell addSubview:stop];
    }
    [self configureCell:cell row:row animated:NO];
    return cell;
}
@end
