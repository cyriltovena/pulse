#import "Cores.h"
#import "Chart.h"
#import "Rows.h"
#import <IOKit/IOKitLib.h>

// The registry associates a cluster with an explicit logical CPU ID. Never
// assign core types by assuming a particular order or a particular chip.
static NSDictionary<NSNumber *, NSString *> *clusterTypes(void) {
    io_registry_entry_t root = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus");
    if (!root) return @{};
    io_iterator_t children;
    kern_return_t result = IORegistryEntryGetChildIterator(root, kIODeviceTreePlane, &children);
    IOObjectRelease(root);
    if (result != KERN_SUCCESS) return @{};
    NSMutableDictionary *types = [NSMutableDictionary dictionary];
    io_registry_entry_t cpu;
    while ((cpu = IOIteratorNext(children))) {
        NSNumber *index = CFBridgingRelease(IORegistryEntryCreateCFProperty(
            cpu, CFSTR("logical-cpu-id"), kCFAllocatorDefault, 0));
        NSData *data = CFBridgingRelease(IORegistryEntryCreateCFProperty(
            cpu, CFSTR("cluster-type"), kCFAllocatorDefault, 0));
        IOObjectRelease(cpu);
        if (![index isKindOfClass:NSNumber.class] || ![data isKindOfClass:NSData.class] || !data.length) continue;
        char type = *(const char *)data.bytes;
        if (type == 'E') types[index] = @"E";
        if (type == 'P') types[index] = @"P";
    }
    IOObjectRelease(children);
    return types;
}

@implementation PUCoreView {
    PUTimeline *_timeline;
    NSArray<NSString *> *_labels;
    NSArray<PUButton *> *_tiles;
    NSUInteger _efficient, _performance;
}

- (BOOL)isFlipped { return YES; }
- (instancetype)initWithTimeline:(PUTimeline *)timeline {
    NSUInteger count = NSProcessInfo.processInfo.processorCount;
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 430, 92 + ((count + 1) / 2) * 42)])) return nil;
    _timeline = timeline;
    _selectedCore = NSNotFound;
    NSDictionary *clusters = clusterTypes();
    NSMutableArray *labels = [NSMutableArray arrayWithCapacity:count];
    NSMutableArray *tiles = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        NSString *kind = clusters[@(i)];
        if ([kind isEqual:@"E"]) _efficient++;
        if ([kind isEqual:@"P"]) _performance++;
        [labels addObject:[NSString stringWithFormat:@"%@%lu", kind ?: @"#", i]];
        PUButton *tile = [[NSClassFromString(@"PUButton") alloc] initWithFrame:NSMakeRect(3 + 216 * (i % 2), 90 + 42 * (i / 2), 208, 36)];
        tile.tag = i;
        tile.target = self;
        tile.action = @selector(selectCore:);
        tile.accessibilityLabel = [@"Core " stringByAppendingString:labels.lastObject];
        [tiles addObject:tile];
        [self addSubview:tile];
    }
    _labels = labels;
    _tiles = tiles;
    [self setAccessibilityElement:YES];
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"CPU detail";
    return self;
}

- (void)selectCore:(PUButton *)sender {
    _selectedCore = sender.selected ? NSNotFound : (NSUInteger)sender.tag;
    [self refresh];
    [self scrollPoint:NSZeroPoint];
}

- (pulse_CPU)breakdown {
    PUFrame *frame = _timeline.frame;
    if (!frame) return (pulse_CPU){-1,-1,-1};
    return _selectedCore == NSNotFound ? frame.cpuTotal : [frame coreAt:_selectedCore];
}

- (NSString *)heading {
    return _selectedCore == NSNotFound ? @"All cores" : [@"Core " stringByAppendingString:_labels[_selectedCore]];
}

- (void)refresh {
    PUFrame *frame = _timeline.frame;
    pulse_CPU cpu = [self breakdown];
    NSString *summary = [NSString stringWithFormat:@"%@ · User %@, system %@, idle %@",
        self.heading, PUShare(cpu.user), PUShare(cpu.system), PUShare(cpu.busy < 0 ? -1 : 100 - cpu.busy)];
    for (NSUInteger i = 0; i < _labels.count; i++) {
        _tiles[i].selected = _selectedCore == i;
        _tiles[i].accessibilityValue = PUShare(frame ? [frame coreAt:i].busy : -1);
    }
    self.accessibilityValue = summary;
    self.needsDisplay = YES;
}

- (void)drawCore:(NSUInteger)index inRect:(NSRect)box {
    PUHistory *h = _timeline.history;
    PUFrame *frame = _timeline.frame;
    NSString *label = _labels[index];
    NSColor *color = [label hasPrefix:@"E"] ? PUAccent(PUGPU) : PUAccent(PUCPU);
    double value = frame ? [frame coreAt:index].busy : -1;
    PURound(box, 9, _selectedCore == index ? [color colorWithAlphaComponent:.14] :
            [NSColor.whiteColor colorWithAlphaComponent:.048]);
    PUText(label, NSMakeRect(box.origin.x + 9, box.origin.y, 37, box.size.height),
           PUDigits(12, NSFontWeightSemibold), color, NSTextAlignmentLeft);
    PUText(PUValue(PUCPU, value), NSMakeRect(NSMaxX(box)-57, box.origin.y, 48, box.size.height),
           PUDigits(13, NSFontWeightSemibold), NSColor.whiteColor, NSTextAlignmentRight);

    NSRect graph = NSMakeRect(box.origin.x + 41, box.origin.y + 7, box.size.width - 97, box.size.height - 14);
    PUMiniTrace(_timeline, graph, color, 100, ^double(NSUInteger i) {
        return [[h frameAt:i] coreAt:index].busy;
    });
}

- (void)drawRect:(NSRect)dirty {
    PUFrame *frame = _timeline.frame;
    pulse_CPU cpu = [self breakdown];
    PUText(self.heading, NSMakeRect(3, 0, 90, 32), PUFont(15, NSFontWeightSemibold),
           NSColor.whiteColor, NSTextAlignmentLeft);
    PUText(frame ? PUClock(frame.sample.wall) : @"—", NSMakeRect(94, 1, 76, 31),
           PUDigits(12, NSFontWeightMedium), _timeline.inspecting ? PUColor(0xff97a3) : PUColor(0xc3c3cf), NSTextAlignmentLeft);
    if (_efficient)
        PUText([NSString stringWithFormat:@"%lu Efficiency", _efficient], NSMakeRect(178, 0, 120, 32),
               PUFont(12, NSFontWeightMedium), PUAccent(PUGPU), NSTextAlignmentRight);
    if (_performance)
        PUText([NSString stringWithFormat:@"%lu Performance", _performance], NSMakeRect(301, 0, 126, 32),
               PUFont(12, NSFontWeightMedium), PUColor(0xff8090), NSTextAlignmentRight);
    NSArray *names = @[@"User", @"System", @"Idle"];
    NSArray *colors = @[PUAccent(PUCPU), PUColor(0xffae6c), PUColor(0x9d9ba9)];
    double values[] = { cpu.user, cpu.system, cpu.busy < 0 ? -1 : 100 - cpu.busy };
    CGFloat left = 3;
    NSRect bar = NSMakeRect(3, 66, 424, 8);
    PURound(bar, 4, [NSColor.whiteColor colorWithAlphaComponent:.09]);
    for (int j = 0; j < 3; j++) {
        CGFloat x = 4 + j * 146;
        PURound(NSMakeRect(x, 43, 8, 8), 4, colors[j]);
        PUText([NSString stringWithFormat:@"%@  %@", names[j], PUShare(values[j])],
               NSMakeRect(x+14, 33, 127, 28), PUDigits(12.5, NSFontWeightMedium), PUColor(0xf3eef4), NSTextAlignmentLeft);
        if (values[j] <= 0) continue;
        CGFloat width = values[j] * bar.size.width / 100;
        [NSGraphicsContext saveGraphicsState];
        NSRectClip(NSMakeRect(left, bar.origin.y, width, bar.size.height));
        PURound(bar, 4, colors[j]);
        [NSGraphicsContext restoreGraphicsState];
        left += width;
    }
    for (NSUInteger i = 0; i < _labels.count; i++) {
        NSRect box = _tiles[i].frame;
        if (NSIntersectsRect(box, dirty)) [self drawCore:i inRect:box];
    }
}
@end

@implementation PUGPUView {
    PUTimeline *_timeline;
}

- (BOOL)isFlipped { return YES; }
- (instancetype)initWithTimeline:(PUTimeline *)timeline {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 430, 365)])) return nil;
    _timeline = timeline;
    [self setAccessibilityElement:YES];
    self.accessibilityRole = NSAccessibilityGroupRole;
    self.accessibilityLabel = @"GPU detail";
    return self;
}

- (void)refresh {
    NSArray<PUGPUDevice *> *devices = _timeline.frame.graphics.devices;
    [self setFrameSize:NSMakeSize(430, MAX(1, devices.count) * 365)];
    NSMutableArray *lines = [NSMutableArray array];
    for (PUGPUDevice *d in devices) {
        NSString *count = d.cores ? [NSString stringWithFormat:@" · %lu cores", d.cores] : @"";
        [lines addObject:[NSString stringWithFormat:@"%@%@ · Device %@, renderer %@, tiler %@, in use %@, allocated %@",
            d.model, count, PUValue(PUGPU, d.busy), PUValue(PUGPU, d.renderer), PUValue(PUGPU, d.tiler),
            PUValue(PUMemory, d.memory), PUValue(PUMemory, d.allocated)]];
    }
    self.accessibilityValue = lines.count ? [lines componentsJoinedByString:@"\n"] : @"No GPU data in this sample";
    self.needsDisplay = YES;
}

- (void)drawDevice:(PUGPUDevice *)device at:(CGFloat)y {
    NSColor *dim = PUColor(0xbab7c5);
    NSColor *mint = PUAccent(PUGPU);
    PUText(device.model, NSMakeRect(3, y, 223, 32), PUFont(15, NSFontWeightSemibold),
           NSColor.whiteColor, NSTextAlignmentLeft);
    if (device.cores) PUText([NSString stringWithFormat:@"%lu GPU cores", device.cores], NSMakeRect(224, y, 113, 32),
                             PUFont(12, NSFontWeightMedium), mint, NSTextAlignmentRight);
    PUText(PUClock(_timeline.frame.sample.wall), NSMakeRect(338, y, 89, 32), PUDigits(12, NSFontWeightMedium),
           _timeline.inspecting ? PUColor(0xff97a3) : dim, NSTextAlignmentRight);
    NSArray *names = @[@"Device", @"Renderer", @"Tiler"];
    NSArray *colors = @[mint, PUAccent(PUNetwork), PUAccent(PUMemory)];
    PUHistory *h = _timeline.history;
    for (int j = 0; j < 3; j++) {
        CGFloat top = y + 41 + j * 57;
        double value = j == 0 ? device.busy : j == 1 ? device.renderer : device.tiler;
        PURound(NSMakeRect(3, top, 424, 50), 11, [colors[j] colorWithAlphaComponent:.08]);
        PUText(names[j], NSMakeRect(14, top, 78, 50), PUFont(13, NSFontWeightMedium), colors[j], NSTextAlignmentLeft);
        PUText(PUValue(PUGPU, value), NSMakeRect(351, top, 64, 50), PUDigits(17, NSFontWeightSemibold),
               NSColor.whiteColor, NSTextAlignmentRight);
        PUMiniTrace(_timeline, NSMakeRect(97, top + 11, 243, 28), colors[j], 100, ^double(NSUInteger i) {
            PUGPUDevice *d = [[h frameAt:i].graphics deviceWithID:device.identifier];
            if (!d) return -1;
            return j == 0 ? d.busy : j == 1 ? d.renderer : d.tiler;
        });
    }
    for (int j = 0; j < 2; j++) {
        CGFloat x = 3 + j * 216;
        double bytes = j ? device.allocated : device.memory;
        PURound(NSMakeRect(x, y + 219, 208, 77), 11, [NSColor.whiteColor colorWithAlphaComponent:.055]);
        PUText(j ? @"Memory allocated" : @"Memory in use", NSMakeRect(x + 12, y + 226, 182, 24),
               PUFont(12, NSFontWeightMedium), dim, NSTextAlignmentLeft);
        PUText(PUValue(PUMemory, bytes), NSMakeRect(x + 12, y + 250, 182, 36),
               PUDigits(21, NSFontWeightSemibold), NSColor.whiteColor, NSTextAlignmentLeft);
    }
    PUText(@"Individual GPU core activity is unavailable.",
           NSMakeRect(4, y + 310, 422, 24), PUFont(12, NSFontWeightMedium), dim, NSTextAlignmentLeft);
}
- (void)drawRect:(NSRect)dirty {
    NSArray<PUGPUDevice *> *devices = _timeline.frame.graphics.devices;
    if (!devices.count) {
        PUText(@"No GPU data in this sample", NSMakeRect(3, 30, 424, 30), PUFont(13, NSFontWeightMedium),
               PUColor(0xbab7c5), NSTextAlignmentCenter);
    }
    for (NSUInteger i = 0; i < devices.count; i++)
        if (NSIntersectsRect(dirty, NSMakeRect(0, i * 365, 430, 365))) [self drawDevice:devices[i] at:i * 365];
}
@end
