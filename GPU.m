#import "GPU.h"
#import <IOKit/IOKitLib.h>
#import <libproc.h>
#import <sys/param.h>

static id property(io_registry_entry_t entry, CFStringRef key) {
    return CFBridgingRelease(IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0));
}

static double reading(id value, double maximum) {
    if (![value isKindOfClass:NSNumber.class]) return -1;
    double v = [value doubleValue];
    return v >= 0 && v <= maximum ? v : -1;
}

@implementation PUGPUDevice
- (instancetype)initWithID:(uint64_t)identifier model:(id)model cores:(id)cores statistics:(id)statistics {
    if (!(self = [super init])) return nil;
    _identifier = identifier;
    _model = [model isKindOfClass:NSString.class] && [model length] ? model : @"GPU";
    double count = reading(cores, UINT32_MAX);
    _cores = count > 0 ? (NSUInteger)count : 0;
    NSDictionary *stats = [statistics isKindOfClass:NSDictionary.class] ? statistics : nil;
    _busy = reading(stats[@"Device Utilization %"], 100);
    _renderer = reading(stats[@"Renderer Utilization %"], 100);
    _tiler = reading(stats[@"Tiler Utilization %"], 100);
    _memory = reading(stats[@"In use system memory"], DBL_MAX);
    _allocated = reading(stats[@"Alloc system memory"], DBL_MAX);
    return self;
}
@end

// Keep raw counters for one interval only. GPU history stores derived rates.
@interface PUGPUBaseline : NSObject
@property(nonatomic) NSString *name;
@property(nonatomic) uint64_t start;
@property(nonatomic) NSMutableData *counters;
@end
@implementation PUGPUBaseline
@end

@implementation PUGPUUsage
- (instancetype)initWithPID:(uint32_t)pid previous:(PUGPUBaseline *)previous
                    current:(PUGPUBaseline *)current seconds:(double)seconds {
    if (!(self = [super init])) return nil;
    _pid = pid;
    _start = current.start;
    _name = current.name;
    _millisecondsPerSecond = -1;
    if (previous && previous.start == _start && [previous.name isEqual:_name]) {
        NSData *a = previous.counters, *b = current.counters;
        _millisecondsPerSecond = pulse_gpu_time(a.bytes, a.length / sizeof(pulse_GPUCounter),
                                                b.bytes, b.length / sizeof(pulse_GPUCounter), seconds);
    }
    return self;
}
@end

@implementation PUGPUSample
- (instancetype)initWithDevices:(NSArray<PUGPUDevice *> *)devices owners:(NSDictionary *)owners {
    if (!(self = [super init])) return nil;
    _devices = [devices copy];
    _owners = [owners copy];
    _busiest = -1;
    for (PUGPUDevice *device in devices) _busiest = MAX(_busiest, device.busy);
    return self;
}
- (PUGPUDevice *)deviceWithID:(uint64_t)identifier {
    for (PUGPUDevice *device in _devices) if (device.identifier == identifier) return device;
    return nil;
}
- (double)timeFor:(pulse_Process)process {
    PUGPUUsage *usage = _owners[@(process.pid)];
    return process.start && usage.start == process.start ? usage.millisecondsPerSecond : -1;
}
@end

// The registry ID identifies one lifetime of an IOUserClient. Its creator
// is constant, while AppUsage and the process start check must stay live.
@interface PUGPUClient : NSObject
@property(nonatomic, readonly) NSNumber *pid;
@property(nonatomic, readonly) NSString *name;
@end

@implementation PUGPUClient
- (instancetype)initWithEntry:(io_registry_entry_t)entry {
    NSString *creator = property(entry, CFSTR("IOUserClientCreator"));
    if (![creator isKindOfClass:NSString.class] || ![creator hasPrefix:@"pid "]) return nil;
    const char *text = creator.UTF8String;
    if (!text || !isdigit(text[4])) return nil;
    char *end;
    long pid = strtol(text + 4, &end, 10);
    if (pid <= 0 || pid > INT_MAX || strncmp(end, ", ", 2)) return nil;
    if ((self = [super init])) {
        _pid = @(pid);
        const char *name = end + 2;
        _name = *name && strlen(name) <= MAXCOMLEN ? [NSString stringWithUTF8String:name] : @"GPU client";
    }
    return self;
}
@end

static void addClient(io_registry_entry_t client, NSMutableDictionary<NSNumber *, PUGPUBaseline *> *groups,
                      NSDictionary<NSNumber *, PUGPUClient *> *previous,
                      NSMutableDictionary<NSNumber *, PUGPUClient *> *current) {
    NSArray *apps = property(client, CFSTR("AppUsage"));
    if (![apps isKindOfClass:NSArray.class] || !apps.count) return;
    uint64_t identifier;
    BOOL known = IORegistryEntryGetRegistryEntryID(client, &identifier) == KERN_SUCCESS;
    PUGPUClient *owner = known ? previous[@(identifier)] : nil;
    if (!owner) owner = [[PUGPUClient alloc] initWithEntry:client];
    if (!owner) return;
    PUGPUBaseline *record = groups[owner.pid];
    if (!record) {
        record = [PUGPUBaseline new];
        record.counters = [NSMutableData data];
        record.name = owner.name;
        groups[owner.pid] = record;
    }
    if (!known) {
        record.counters = nil;
        return;
    }
    current[@(identifier)] = owner;
    for (id app in apps) {
        NSNumber *ns = [app isKindOfClass:NSDictionary.class] ? app[@"accumulatedGPUTime"] : nil;
        if (![ns isKindOfClass:NSNumber.class] || [ns compare:@0] == NSOrderedAscending) {
            record.counters = nil;
            return;
        }
        pulse_GPUCounter point = {identifier, ns.unsignedLongLongValue};
        [record.counters appendBytes:&point length:sizeof(point)];
    }
}

@implementation PUGPUReader {
    NSDictionary<NSNumber *, PUGPUBaseline *> *_previous;
    NSDictionary<NSNumber *, PUGPUClient *> *_clients;
}
- (PUGPUSample *)readWithInterval:(double)seconds {
    NSMutableArray *devices = [NSMutableArray array];
    NSMutableDictionary<NSNumber *, PUGPUBaseline *> *groups = [NSMutableDictionary dictionary];
    NSMutableDictionary *seen = [NSMutableDictionary dictionary];
    io_iterator_t services;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &services) == KERN_SUCCESS) {
        io_service_t gpu;
        while ((gpu = IOIteratorNext(services))) {
            uint64_t identifier;
            if (IORegistryEntryGetRegistryEntryID(gpu, &identifier) == KERN_SUCCESS) {
                [devices addObject:[[PUGPUDevice alloc] initWithID:identifier
                    model:property(gpu, CFSTR("model")) cores:property(gpu, CFSTR("gpu-core-count"))
                    statistics:property(gpu, CFSTR("PerformanceStatistics"))]];
            }
            io_iterator_t clients;
            if (IORegistryEntryGetChildIterator(gpu, kIOServicePlane, &clients) == KERN_SUCCESS) {
                io_registry_entry_t client;
                while ((client = IOIteratorNext(clients))) {
                    addClient(client, groups, _clients, seen);
                    IOObjectRelease(client);
                }
                IOObjectRelease(clients);
            }
            IOObjectRelease(gpu);
        }
        IOObjectRelease(services);
    }
    NSMutableDictionary *owners = [NSMutableDictionary dictionaryWithCapacity:groups.count];
    for (NSNumber *key in groups) {
        PUGPUBaseline *current = groups[key];
        struct rusage_info_v0 usage;
        if (!proc_pid_rusage(key.intValue, RUSAGE_INFO_V0, (rusage_info_t *)&usage))
            current.start = usage.ri_proc_start_abstime;
        // A protected process may have a visible GPU client. Its registry
        // identity allows a rate, but never a process action or PID-only join.
        owners[key] = [[PUGPUUsage alloc] initWithPID:key.unsignedIntValue previous:_previous[key]
                                             current:current seconds:seconds];
    }
    _clients = seen;
    _previous = groups;
    return [[PUGPUSample alloc] initWithDevices:devices owners:owners];
}
@end
