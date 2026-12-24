#import "Rows.h"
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

static BOOL matches(PUProcess *p, NSString *filter) {
    return !filter.length || [p.name localizedCaseInsensitiveContainsString:filter] ||
        [p.agent localizedCaseInsensitiveContainsString:filter] ||
        [[NSString stringWithFormat:@"%u", p.usage.pid] containsString:filter];
}

static BOOL matchesPort(PUProcess *process, PUPort *port, NSArray<NSString *> *terms) {
    for (NSString *term in terms) {
        if (!term.length) continue;
        if ([term hasPrefix:@":"]) {
            if (![@(port.number).stringValue isEqual:[term substringFromIndex:1]]) return NO;
        } else if ([term hasPrefix:@"pid:"]) {
            if (![@(process.usage.pid).stringValue isEqual:[term substringFromIndex:4]]) return NO;
        } else if (!matches(process, term) && ![@(port.number).stringValue containsString:term] &&
                   ![PUPortType(port) localizedCaseInsensitiveContainsString:term] &&
                   ![PUPortScope(port) localizedCaseInsensitiveContainsString:term]) return NO;
    }
    return YES;
}

@interface PUTransfer : NSObject
@property(nonatomic) PUProcess *process;
@property(nonatomic) NSUInteger tasks;
@property(nonatomic) double down, up;
@property(nonatomic) BOOL matchesFilter;
@end
@implementation PUTransfer
@end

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
@property(nonatomic) PUTransfer *transfer;
@property(nonatomic) BOOL grouped, upload;
@property(nonatomic) PUStopButton *stopButton;
@property(nonatomic) BOOL tree;
@property(nonatomic) PUMetric sort;
@property(nonatomic) BOOL live;
@property(nonatomic) CGFloat meterWidth;
@end

@implementation PUProcessCell
- (BOOL)isFlipped { return YES; }
- (BOOL)accessibilityPerformPress {
    if (!_process) return NO;
    PUProcessTable *table = _stopButton.table;
    if (_transfer.tasks > 1) table.showMembers(_process);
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
    CGFloat indent = 0;
    if (_tree && _process.parent) {
        for (PUProcess *p = _process.parent; p && indent < 60; p = p.parent) indent += 12;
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
    CGFloat edge = _transfer ? (_live ? 180 : 196) : _live ? 192 : 201;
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
    NSString *identifier = _grouped ? [NSString stringWithFormat:@"%lu ›", _transfer.tasks] :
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
    if (_transfer) {
        CGFloat right = _live ? 383 : 423;
        CGFloat width = (right - edge - 49) / 2;
        NSRect down = NSMakeRect(right - 2 * width, 0, width - 2, height);
        NSRect up = NSMakeRect(right - width, 0, width, height);
        NSFont *font = PUDigits(11.5, NSFontWeightMedium);
        NSColor *dim = PUColor(0xc8c9d3), *ink = PUAccent(PUNetwork);
        PUText(PUValue(PUNetwork, _transfer.down), down, font, _upload ? dim : ink, NSTextAlignmentRight);
        PUText(PUValue(PUNetwork, _transfer.up), up, font, _upload ? ink : dim, NSTextAlignmentRight);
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
    NSArray<PUProcess *> *_processes;
    NSArray<PUContainer *> *_containers;
    NSArray<PUPort *> *_ports;
    NSArray<PUGPUUsage *> *_gpuRows;
    NSDictionary<NSNumber *, PUProcess *> *_gpuOwners;
    NSArray<PUTransfer *> *_transfers;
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

- (PUProcess *)processAtRow:(NSInteger)row {
    if (row < 0) return nil;
    if (row < (NSInteger)_transfers.count) return _transfers[row].process;
    if (row < (NSInteger)_gpuRows.count) return _gpuOwners[@(_gpuRows[row].pid)];
    return row < (NSInteger)_processes.count ? _processes[row] : nil;
}

- (void)mouseDown:(NSEvent *)event {
    // A row opens an inspector, independent of AppKit selection state.
    // Preserve the pressed identity if the live table reorders before release.
    _pressedRow = [self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    _pressed = [self processAtRow:_pressedRow];
    _pressedGroup = _pressed && _transfers && _transfers[_pressedRow].tasks > 1;
}

- (void)mouseUp:(NSEvent *)event {
    PUProcess *process = _pressed;
    _pressed = nil;
    if (!process || _pressedRow != [self rowAtPoint:[self convertPoint:event.locationInWindow fromView:nil]]) return;
    if (_pressedGroup) self.showMembers(process);
    else self.inspect(process);
}

- (void)showTraffic:(PUFrame *)frame ascending:(BOOL)ascending {
    NSMutableArray<PUTransfer *> *rows = [NSMutableArray array];
    NSMutableDictionary<NSString *, PUTransfer *> *groups = [NSMutableDictionary dictionary];
    PUTrafficSample *traffic = frame.traffic;
    const pulse_Traffic *rates = traffic.rows;
    for (NSUInteger i = 0, count = traffic.count; i < count; i++) {
        pulse_Process owner = {.pid = rates[i].pid, .start = rates[i].start};
        PUProcess *process = [frame processMatching:owner];
        if (!process) continue;
        if (_trafficBundle && ![_trafficBundle isEqual:process.bundleID]) continue;
        // A shared name (e.g. "node") is not evidence of a shared app.
        NSString *key = _scope == PUTrafficApps ? process.bundleID : nil;
        PUTransfer *row = key.length ? groups[key] : nil;
        if (!row) {
            row = [PUTransfer new];
            row.process = process;
            [rows addObject:row];
            if (key.length) groups[key] = row;
        }
        row.tasks += 1;
        row.down += rates[i].down;
        row.up += rates[i].up;
        // Matching one helper or PID must not lower the displayed app total.
        row.matchesFilter |= matches(process, self.filter);
    }
    if (self.filter.length) [rows filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(PUTransfer *row, NSDictionary *_) {
        return row.matchesFilter;
    }]];
    BOOL upload = self.sortUpload;
    _transfers = [rows sortedArrayUsingComparator:^NSComparisonResult(PUTransfer *a, PUTransfer *b) {
        double x = upload ? a.up : a.down, y = upload ? b.up : b.down;
        if (x == y) { x = upload ? a.down : a.up; y = upload ? b.down : b.up; }
        if (x == y) return [@(a.process.usage.pid) compare:@(b.process.usage.pid)];
        return (ascending ? x < y : x > y) ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (PUTransfer *row in rows) _maximum = MAX(_maximum, upload ? row.up : row.down);
}

- (void)showGPU:(PUFrame *)frame ascending:(BOOL)ascending {
    NSMutableDictionary<NSNumber *, PUProcess *> *owners = [NSMutableDictionary dictionary];
    NSMutableArray *rows = [NSMutableArray array];
    for (PUGPUUsage *usage in frame.graphics.owners.allValues) {
        if (_scope == PUGPUActive && usage.millisecondsPerSecond <= 0) continue;
        pulse_Process identity = {.pid = usage.pid, .start = usage.start};
        PUProcess *process = identity.start ? [frame processMatching:identity] : nil;
        if (_scope == PUGPUAgents && !process.agent) continue;
        if (process) {
            if (!matches(process, self.filter)) continue;
            owners[@(usage.pid)] = process;
        } else if (self.filter.length && ![usage.name localizedCaseInsensitiveContainsString:self.filter] &&
                   ![@(usage.pid).stringValue containsString:self.filter]) continue;
        [rows addObject:usage];
    }
    BOOL cpu = _sort == PUCPU;
    double (^value)(PUGPUUsage *) = ^double(PUGPUUsage *usage) {
        if (!cpu) return usage.millisecondsPerSecond;
        PUProcess *owner = owners[@(usage.pid)];
        return owner ? owner.usage.cpu : -1;
    };
    _gpuOwners = owners;
    _gpuRows = [rows sortedArrayUsingComparator:^NSComparisonResult(PUGPUUsage *a, PUGPUUsage *b) {
        double x = value(a), y = value(b);
        if (x == y) return [@(a.pid) compare:@(b.pid)];
        if (x < 0 || y < 0) return x < 0 ? NSOrderedDescending : NSOrderedAscending;
        return (ascending ? x < y : x > y) ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (PUGPUUsage *usage in _gpuRows) _maximum = MAX(_maximum, value(usage));
}

- (void)showFrame:(PUFrame *)frame scope:(PUScope)scope sortBy:(PUMetric)metric
        ascending:(BOOL)ascending live:(BOOL)live animated:(BOOL)animated {
    _scope = scope;
    _sort = metric;
    BOOL memory = metric == PUMemory;
    _live = live;
    _gpuRows = nil;
    _transfers = nil;
    _gpuOwners = nil;
    _ports = nil;
    _containers = nil;
    _processes = nil;
    _maximum = 0;
    NSString *filter = self.filter;
    if (PUIsTrafficScope(scope)) {
        [self showTraffic:frame ascending:ascending];
    } else if (PUIsGPUScope(scope)) {
        [self showGPU:frame ascending:ascending];
    } else if (PUIsPortScope(scope)) {
        NSArray *sorted = [frame.sockets.ports sortedArrayUsingComparator:^NSComparisonResult(PUPort *a, PUPort *b) {
            if (a.number == b.number) return NSOrderedSame;
            return (ascending ? a.number < b.number : a.number > b.number) ? NSOrderedAscending : NSOrderedDescending;
        }];
        NSMutableArray *owners = [NSMutableArray array], *ports = [NSMutableArray array];
        NSArray *terms = [filter.lowercaseString componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        for (PUPort *port in sorted) {
            if ((scope == PUTCP && port.udp) || (scope == PUUDP && !port.udp)) continue;
            PUProcess *owner = [frame ownerOfPort:port];
            if (!owner) continue;
            if (!matchesPort(owner, port, terms)) continue;
            [ports addObject:port];
            [owners addObject:owner];
        }
        _ports = ports;
        _processes = owners;
    } else if (scope == PUDocker) {
        NSArray *boxes = frame.docker.rows;
        if (filter.length) boxes = [boxes filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(PUContainer *box, NSDictionary *_) {
            return [box.name localizedCaseInsensitiveContainsString:filter] ||
                   [box.identifier localizedCaseInsensitiveContainsString:filter];
        }]];
        _containers = [boxes sortedArrayUsingComparator:^NSComparisonResult(PUContainer *a, PUContainer *b) {
            double left = memory ? a.memory : a.cpu, right = memory ? b.memory : b.cpu;
            if (left == right) return [a.name compare:b.name];
            if (left < 0 || right < 0) return left < 0 ? NSOrderedDescending : NSOrderedAscending;
            return (ascending ? left < right : left > right) ? NSOrderedAscending : NSOrderedDescending;
        }];
        for (PUContainer *box in _containers) _maximum = MAX(_maximum, memory ? box.memory : box.cpu);
    } else {
        _processes = scope == PUTree ? [frame treeByMemory:memory ascending:ascending] :
            [frame processesByMemory:memory agentsOnly:scope == PUAgents ascending:ascending];
        if (filter.length) {
            NSMutableSet *include = [NSMutableSet set];
            for (PUProcess *p in _processes) {
                if (!matches(p, filter)) continue;
                [include addObject:p];
                if (scope == PUTree)
                    for (PUProcess *a = p.parent; a; a = a.parent) [include addObject:a];
            }
            _processes = [_processes filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(PUProcess *p, NSDictionary *_) {
                return [include containsObject:p];
            }]];
        }
        for (PUProcess *p in _processes) _maximum = MAX(_maximum, memory ? p.usage.memory : p.usage.cpu);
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
    if (PUIsTrafficScope(_scope)) return _transfers.count;
    if (PUIsGPUScope(_scope)) return _gpuRows.count;
    return _scope == PUDocker ? _containers.count : _processes.count;
}
- (void)configureCell:(PUProcessCell *)cell row:(NSInteger)row animated:(BOOL)animated {
    PUProcess *process = [self processAtRow:row];
    PUContainer *box = _scope == PUDocker ? _containers[row] : nil;
    PUGPUUsage *gpu = PUIsGPUScope(_scope) ? _gpuRows[row] : nil;
    PUTransfer *transfer = PUIsTrafficScope(_scope) ? _transfers[row] : nil;
    BOOL changed = box ? ![cell.container.identifier isEqual:box.identifier] :
        gpu.pid != cell.gpu.pid || process.usage.start != cell.process.usage.start || process.usage.pid != cell.process.usage.pid;
    CGFloat oldMeter = cell.meterWidth;
    NSString *oldLabel = cell.accessibilityLabel;
    cell.process = process;
    cell.container = box;
    cell.gpu = gpu;
    cell.transfer = transfer;
    cell.grouped = _scope == PUTrafficApps;
    cell.upload = _sortUpload;
    cell.port = PUIsPortScope(_scope) ? _ports[row] : nil;
    cell.tree = _scope == PUTree;
    cell.sort = _sort;
    cell.live = _live && !box && !cell.grouped;
    double value = transfer ? (_sortUpload ? transfer.up : transfer.down) :
        _sort == PUGPU ? gpu.millisecondsPerSecond : _sort == PUMemory ?
        (box ? box.memory : process.usage.memory) : box ? box.cpu : process ? process.usage.cpu : -1;
    cell.meterWidth = _maximum > 0 && value >= 0 ? round(102 * MIN(1, value / _maximum)) / 2 : -1;
    cell.stopButton.hidden = !cell.live || process.usage.pid <= 1 || process.usage.pid == (uint32_t)getpid();
    cell.stopButton.process = cell.stopButton.hidden ? nil : process;
    if (!cell.stopButton.hidden) {
        NSString *title = [NSString stringWithFormat:@"Stop %@ (PID %u)", process.name, process.usage.pid];
        cell.stopButton.accessibilityLabel = title;
    }
    if (transfer) {
        NSString *owner = cell.grouped ? [NSString stringWithFormat:@"%lu %@", transfer.tasks, transfer.tasks == 1 ? @"task" : @"tasks"] :
            [NSString stringWithFormat:@"PID %u", process.usage.pid];
        cell.accessibilityLabel = [NSString stringWithFormat:@"%@  ·  %@  ·  Down %@  ·  Up %@",
            cell.grouped ? process.appName : process.name, owner, PUValue(PUNetwork, transfer.down), PUValue(PUNetwork, transfer.up)];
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
