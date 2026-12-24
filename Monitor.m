#import "Monitor.h"
#import <AppKit/AppKit.h>
#import <libproc.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <net/if.h>
#import <net/if_mib.h>
#import <sys/sysctl.h>

static NSData *readCPU(void) {
    // host_statistics(HOST_CPU_LOAD_INFO) can repeat a cached result. Read the
    // cores together so the CPU interval matches the process interval.
    natural_t cores;
    mach_msg_type_number_t n;
    processor_info_array_t info;
    host_t host = mach_host_self();
    kern_return_t result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cores, &info, &n);
    mach_port_deallocate(mach_task_self(), host);
    if (result != KERN_SUCCESS) return nil;
    _Static_assert(CPU_STATE_MAX == 4 && CPU_STATE_USER == 0 && CPU_STATE_SYSTEM == 1 &&
                   CPU_STATE_IDLE == 2 && CPU_STATE_NICE == 3, "Darwin tick order");
    NSData *data = cores && n == cores * CPU_STATE_MAX ?
        [NSData dataWithBytes:info length:n * sizeof(*info)] : nil;
    vm_deallocate(mach_task_self(), (vm_address_t)info, n * sizeof(*info));
    return data;
}

static double readMemory(void) {
    vm_statistics64_data_t vm;
    mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
    host_t host = mach_host_self();
    kern_return_t result = host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &n);
    mach_port_deallocate(mach_task_self(), host);
    if (result != KERN_SUCCESS || n < HOST_VM_INFO64_COUNT) return -1;
    // Approximate non-reclaimable memory. File-backed cache is not app memory.
    int64_t pages = (int64_t)vm.internal_page_count + vm.wire_count +
                    vm.compressor_page_count - vm.purgeable_count;
    return pages >= 0 ? (double)pages * vm_kernel_page_size : -1;
}

typedef NSDictionary<NSString *, NSArray<NSNumber *> *> PULinks;

static PULinks *readNetwork(void) {
    int mib[] = {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFALLDATA, 0, IFDATA_GENERAL};
    size_t size = 0;
    if (sysctl(mib, 6, NULL, &size, NULL, 0) || !size) return nil;
    NSMutableData *buffer = [NSMutableData dataWithLength:size];
    struct ifmibdata *links = buffer.mutableBytes;
    if (sysctl(mib, 6, links, &size, NULL, 0) || size % sizeof(*links)) return nil;
    NSMutableDictionary *counters = [NSMutableDictionary dictionary];
    for (size_t i = 0; i < size / sizeof(*links); i++) {
        const struct ifmibdata *link = &links[i];
        // Count Wi-Fi and Ethernet once. Exclude tunnels, bridges and loopback.
        if (strncmp(link->ifmd_name, "en", 2) != 0 || !isdigit(link->ifmd_name[2]) ||
            !(link->ifmd_flags & IFF_UP) || !(link->ifmd_flags & IFF_RUNNING)) continue;
        NSString *name = @(link->ifmd_name);
        counters[name] = @[@(link->ifmd_data.ifi_ibytes), @(link->ifmd_data.ifi_obytes)];
    }
    return counters;
}

static void networkRates(PULinks *prev, PULinks *now, double seconds, pulse_Sample *sample) {
    if (!now.count || prev.count != now.count) return;
    double down = 0, up = 0;
    for (NSString *name in now) {
        if (!prev[name]) return;
        double rx = pulse_rate(prev[name][0].unsignedLongLongValue, now[name][0].unsignedLongLongValue, seconds);
        double tx = pulse_rate(prev[name][1].unsignedLongLongValue, now[name][1].unsignedLongLongValue, seconds);
        if (rx < 0 || tx < 0) return;
        down += rx;
        up += tx;
    }
    sample->down = down;
    sample->up = up;
}

static NSString *agentName(const char *name) {
    if (!strcmp(name, "codex")) return @"Codex";
    if (!strcmp(name, "claude")) return @"Claude";
    if (!strcmp(name, "cursor-agent")) return @"Cursor Agent";
    if (!strcmp(name, "opencode")) return @"OpenCode";
    if (!strcmp(name, "gemini")) return @"Gemini";
    if (!strcmp(name, "aider")) return @"Aider";
    if (!strcmp(name, "copilot")) return @"Copilot";
    return nil;
}

// Reuse the label across samples. Neither a PID nor an executable name alone
// identifies a process, and exec can change the name without changing the PID.
@interface PUIdentity : NSObject
@property(nonatomic, readonly) NSString *name, *appName, *bundleID, *executable;
@end

@implementation PUIdentity
- (instancetype)initWithPID:(pid_t)pid executable:(NSString *)name {
    if (!(self = [super init])) return nil;
    _executable = name;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    _name = app.localizedName ?: name;
    _bundleID = app.bundleIdentifier;
    if (_bundleID || !name.length) return self;

    // macOS truncates long helper names. Resolve the executable inside its
    // containing app, retaining only the display name and bundle identifier.
    char buffer[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid, buffer, sizeof(buffer)) <= 0) return self;
    NSString *path = [NSString stringWithUTF8String:buffer];
    if (!path.length) return self;
    NSRange contents = [path rangeOfString:@".app/Contents/"];
    if (contents.location == NSNotFound) return self;
    NSString *bundle = [path substringToIndex:contents.location + 4];
    NSDictionary *info = CFBridgingRelease(CFBundleCopyInfoDictionaryForURL(
        (__bridge CFURLRef)[NSURL fileURLWithPath:bundle isDirectory:YES]));
    NSString *executable = info[@"CFBundleExecutable"];
    NSString *binary = path.lastPathComponent;
    if (executable.length && ([binary isEqual:executable] ||
        [binary hasPrefix:[executable stringByAppendingString:@" Helper"]])) {
        _bundleID = info[@"CFBundleIdentifier"];
        _appName = bundle.lastPathComponent.stringByDeletingPathExtension;
        _name = [_appName stringByAppendingString:[binary substringFromIndex:executable.length]];
    }
    return self;
}
@end

// A quiet process can have the same counters for minutes. Share its exact
// observation across snapshots without retaining a chain of previous frames.
@interface PURecord : NSObject
@property(nonatomic, readonly) pulse_Process row;
@property(nonatomic, readonly) PUIdentity *identity;
@end
@implementation PURecord
- (instancetype)initWithRow:(pulse_Process)row identity:(PUIdentity *)identity {
    if ((self = [super init])) {
        _row = row;
        _identity = identity;
    }
    return self;
}
@end

@interface PUProcess ()
@property(nonatomic, readwrite) PUProcess *parent;
@end
@implementation PUProcess
- (instancetype)initWithUsage:(pulse_Process)usage identity:(PUIdentity *)identity agent:(NSString *)agent {
    if ((self = [super init])) {
        _usage = usage;
        _agent = agent;
        _bundleID = identity.bundleID;
        _name = usage.agent == usage.pid ? agent : identity.name;
        if (!_name.length) _name = @"Unknown process";
        _appName = identity.appName ?: _name;
    }
    return self;
}
@end

static int comparePIDs(const void *left, const void *right) {
    pid_t a = *(const pid_t *)left, b = *(const pid_t *)right;
    return (a > b) - (a < b);
}

typedef char PUName[sizeof(((struct proc_bsdinfo *)0)->pbi_name) + 1];

@interface PUFrame ()
@property(nonatomic, readwrite) NSData *coreData;
@property(nonatomic, readwrite) PUDockerSample *docker;
@property(nonatomic, readwrite) PUGPUSample *graphics;
@property(nonatomic, readwrite) BOOL monitoringDocker;
@end
@implementation PUFrame {
    NSArray<PURecord *> *_records;
    NSDictionary<NSNumber *, NSString *> *_agentsByPID;
}

- (NSUInteger)coreCount { return _coreData.length ? _coreData.length / sizeof(pulse_CPU) - 1 : 0; }
- (pulse_CPU)cpuTotal {
    return _coreData.length ? ((const pulse_CPU *)_coreData.bytes)[0] : (pulse_CPU){-1, -1, -1};
}
- (pulse_CPU)coreAt:(NSUInteger)index {
    if (index >= self.coreCount) return (pulse_CPU){-1, -1, -1};
    return ((const pulse_CPU *)_coreData.bytes)[1 + index];
}

- (PUProcess *)processAt:(NSUInteger)i {
    if (i >= _visible) return nil;
    PURecord *record = _records[i];
    pulse_Process row = record.row;
    NSString *agent = row.agent ? _agentsByPID[@(row.agent)] : nil;
    return [[PUProcess alloc] initWithUsage:row identity:record.identity agent:agent];
}

- (PUProcess *)withParentAt:(NSUInteger)i {
    PUProcess *p = [self processAt:i];
    if (p) p.parent = [self processAt:p.usage.parent_index];
    return p;
}

- (PUProcess *)ownerOfPort:(PUPort *)port {
    return [self withParentAt:port.ownerIndex];
}

- (NSUInteger)indexOf:(pulse_Process)identity {
    NSUInteger lo = 0, hi = _visible;
    while (lo < hi) {
        NSUInteger mid = lo + (hi - lo) / 2;
        pulse_Process row = _records[mid].row;
        if (row.pid == identity.pid) return row.start == identity.start ? mid : _visible;
        if (row.pid < identity.pid) lo = mid + 1;
        else hi = mid;
    }
    return _visible;
}

- (pulse_Process)usageMatching:(pulse_Process)identity {
    NSUInteger i = [self indexOf:identity];
    return i < _visible ? _records[i].row : (pulse_Process){0};
}

- (PUProcess *)processMatching:(pulse_Process)identity {
    return [self withParentAt:[self indexOf:identity]];
}

- (NSArray<PUProcess *> *)childrenOf:(pulse_Process)identity {
    NSUInteger parent = [self indexOf:identity];
    if (parent >= _visible) return @[];
    NSMutableArray *children = [NSMutableArray array];
    for (NSUInteger i = 0; i < _visible; i++) {
        if (_records[i].row.parent_index == parent) [children addObject:[self processAt:i]];
    }
    return children;
}

- (NSArray<PUPort *> *)portsFor:(pulse_Process)identity {
    NSUInteger i = [self indexOf:identity];
    NSMutableArray *result = [NSMutableArray array];
    for (PUPort *port in _sockets.ports) if (port.ownerIndex == i) [result addObject:port];
    return result;
}

- (BOOL)checkedPortsFor:(pulse_Process)identity {
    NSUInteger i = [self indexOf:identity];
    return i < _visible && [_sockets checkedOwnerAt:i];
}

// Blood takes a contiguous slice. Only materialize it for sampling and ranking.
- (NSData *)processData {
    NSMutableData *data = [NSMutableData dataWithLength:_visible * sizeof(pulse_Process)];
    pulse_Process *rows = data.mutableBytes;
    NSUInteger i = 0;
    for (PURecord *record in _records) rows[i++] = record.row;
    return data;
}

- (NSArray<PUProcess *> *)processesByMemory:(BOOL)memory agentsOnly:(BOOL)agents ascending:(BOOL)ascending {
    if (!_visible) return @[];
    // Only build objects for a displayed sample. Labels belong to that
    // sample even if the app quit or the OS reused its PID in the meantime.
    NSData *data = [self processData];
    NSMutableData *buffer = [NSMutableData dataWithLength:_visible * sizeof(uint32_t)];
    uint32_t *indices = buffer.mutableBytes;
    pulse_Order order = {.memory = memory, .agents_only = agents, .ascending = ascending};
    NSUInteger n = pulse_rank(data.bytes, _visible, &order, indices, _visible);
    NSMutableDictionary<NSNumber *, PUProcess *> *selected = [NSMutableDictionary dictionaryWithCapacity:n];
    PUProcess *(^record)(NSUInteger) = ^PUProcess *(NSUInteger k) {
        PUProcess *p = selected[@(k)];
        if (!p) {
            p = [self processAt:k];
            selected[@(k)] = p;
        }
        return p;
    };
    NSMutableArray *ranking = [NSMutableArray arrayWithCapacity:n];
    for (NSUInteger j = 0; j < n; j++) {
        PUProcess *p = record(indices[j]);
        [ranking addObject:p];
        // Blood checked each parent edge against PID reuse and cycles.
        while (!p.parent && p.usage.parent_index < _visible) {
            p.parent = record(p.usage.parent_index);
            p = p.parent;
        }
    }
    return ranking;
}

- (NSArray<PUProcess *> *)treeByMemory:(BOOL)memory ascending:(BOOL)ascending {
    // Branches follow the selected order. A parent always precedes its children.
    NSMutableDictionary<NSNumber *, NSMutableArray *> *children = [NSMutableDictionary dictionary];
    NSMutableSet *seen = [NSMutableSet set];
    for (PUProcess *task in [self processesByMemory:memory agentsOnly:NO ascending:ascending]) {
        for (PUProcess *p = task; p && ![seen containsObject:p]; p = p.parent) {
            [seen addObject:p];
            NSNumber *key = @(p.parent ? p.parent.usage.pid : 0);
            if (!children[key]) children[key] = [NSMutableArray array];
            [children[key] addObject:p];
        }
    }
    NSMutableArray *result = [NSMutableArray array];
    NSMutableArray *stack = [children[@0].reverseObjectEnumerator.allObjects mutableCopy];
    while (stack.count) {
        PUProcess *p = stack.lastObject;
        [stack removeLastObject];
        [result addObject:p];
        for (PUProcess *child in children[@(p.usage.pid)].reverseObjectEnumerator)
            [stack addObject:child];
    }
    return result;
}

- (instancetype)initWithSample:(pulse_Sample)sample {
    if ((self = [super init])) {
        _sample = sample;
        _attributedCPU = -1;
    }
    return self;
}

- (void)readProcessesAfter:(PUFrame *)last elapsed:(uint64_t)elapsed
                   traffic:(PUTrafficReader *)reader seconds:(double)seconds {
    NSData *baseline = [last processData];
    const pulse_Process *previous = baseline.bytes;
    NSUInteger j = 0;
    int capacity = proc_listallpids(NULL, 0) + 128;
    NSMutableData *list = [NSMutableData dataWithLength:capacity * sizeof(pid_t)];
    pid_t *pids = list.mutableBytes;
    int count = proc_listallpids(pids, (int)list.length);
    if (count <= 0 || count >= capacity) return;
    qsort(pids, count, sizeof(pid_t), comparePIDs);

    NSMutableData *data = [NSMutableData dataWithLength:count * sizeof(pulse_Process)];
    pulse_Process *rows = data.mutableBytes;
    NSMutableArray *labels = [NSMutableArray arrayWithCapacity:count];
    NSMutableDictionary *roots = [NSMutableDictionary dictionary];
    for (int i = 0; i < count; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) continue;
        _total++;
        struct rusage_info_v0 usage;
        struct proc_bsdinfo info;
        if (proc_pid_rusage(pid, RUSAGE_INFO_V0, (rusage_info_t *)&usage) ||
            proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info)) continue;

        // Classify by exact executable name, never argv or environment.
        PUName name = {0};
        if (info.pbi_name[0]) memcpy(name, info.pbi_name, sizeof(info.pbi_name));
        else memcpy(name, info.pbi_comm, sizeof(info.pbi_comm));
        while (j < last.visible && previous[j].pid < (uint32_t)pid) j++;
        PUIdentity *identity = nil;
        if (j < last.visible && previous[j].pid == (uint32_t)pid && previous[j].start == usage.ri_proc_start_abstime)
            identity = last->_records[j].identity;
        if (!identity || strcmp(name, identity.executable.UTF8String))
            identity = [[PUIdentity alloc] initWithPID:pid executable:[NSString stringWithUTF8String:name] ?: @""];
        [labels addObject:identity];
        NSString *agent = agentName(name);
        if (agent) roots[@(pid)] = agent;
        rows[_visible++] = (pulse_Process){
            .pid = pid, .parent = info.pbi_ppid, .start = usage.ri_proc_start_abstime,
            .ticks = usage.ri_user_time + usage.ri_system_time, .memory = usage.ri_phys_footprint,
            .agent = agent ? pid : 0
        };
    }
    _attributedCPU = pulse_processes(previous, last.visible, rows, _visible,
                                     elapsed, (uint32_t)NSProcessInfo.processInfo.processorCount);
    _agents = roots.count;
    _agentsByPID = roots;
    _sockets = [[PUPortSample alloc] initWithRows:rows count:_visible];
    _traffic = [reader read:rows count:_visible wall:_sample.wall seconds:seconds];
    NSMutableArray *records = [NSMutableArray arrayWithCapacity:_visible];
    j = 0;
    for (NSUInteger i = 0; i < _visible; i++) {
        // A missing parent must compare equal even if the process count changed.
        if (rows[i].parent_index == _visible) rows[i].parent_index = UINT32_MAX;
        while (j < last.visible && previous[j].pid < rows[i].pid) j++;
        if (j < last.visible && !memcmp(previous + j, rows + i, sizeof(*rows)) &&
            last->_records[j].identity == labels[i]) {
            [records addObject:last->_records[j]];
        } else {
            [records addObject:[[PURecord alloc] initWithRow:rows[i] identity:labels[i]]];
        }
    }
    _records = [records copy];
}
@end

@implementation PUSampler {
    NSData *_previous;
    uint64_t _ticks;
    double _time;
    PULinks *_links;
    PUFrame *_lastFrame;
    PUDockerReader *_docker;
    PUGPUReader *_graphics;
    PUTrafficReader *_traffic;
}

- (PUFrame *)read {
    mach_timebase_info_data_t scale;
    mach_timebase_info(&scale);
    double time = (double)mach_continuous_time() * scale.numer / scale.denom / 1e9;
    uint64_t ticks = mach_absolute_time();
    double seconds = time - _time;
    BOOL continuous = _ticks && seconds > 0 && seconds <= PUGapSeconds;
    if (!_traffic || !continuous) _traffic = [PUTrafficReader new];
    [_traffic startIfNeeded];
    pulse_Sample sample = {.time = time, .wall = NSDate.date.timeIntervalSince1970,
                           .cpu = -1, .memory = readMemory(), .gpu = -1, .down = -1, .up = -1};
    NSData *next = readCPU();
    NSMutableData *loads;
    if (continuous && next.length && next.length == _previous.length) {
        NSUInteger states = next.length / sizeof(uint32_t);
        NSUInteger count = states / CPU_STATE_MAX + 1;
        loads = [NSMutableData dataWithLength:count * sizeof(pulse_CPU)];
        sample.cpu = pulse_update(_previous.bytes, states, next.bytes, states, loads.mutableBytes, count);
    }
    _previous = next;
    PULinks *links = readNetwork();
    if (continuous) networkRates(_links, links, seconds, &sample);
    _links = links;

    if (!_graphics) _graphics = [PUGPUReader new];
    PUGPUSample *graphics = [_graphics readWithInterval:continuous ? seconds : 0];
    sample.gpu = graphics.busiest;
    PUFrame *frame = [[PUFrame alloc] initWithSample:sample];
    frame.graphics = graphics;
    frame.coreData = loads;
    [frame readProcessesAfter:_lastFrame elapsed:continuous ? ticks - _ticks : 0
                      traffic:_traffic seconds:continuous ? seconds : 0];
    _lastFrame = frame;
    frame.monitoringDocker = self.monitorDocker;
    if (frame.monitoringDocker) {
        if (!_docker) _docker = [PUDockerReader new];
        frame.docker = [_docker readAt:time];
    } else {
        _docker = nil;
    }
    _ticks = ticks;
    _time = time;
    return frame;
}
@end

@implementation PUHistory {
    pulse_Sample _samples[PUHistorySeconds + 2];
    NSMutableArray<PUFrame *> *_frames;
}
- (instancetype)init {
    if ((self = [super init])) _frames = [NSMutableArray array];
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    PUHistory *copy = [[PUHistory allocWithZone:zone] init];
    memcpy(copy->_samples, _samples, self.count * sizeof(*_samples));
    [copy->_frames addObjectsFromArray:_frames];
    return copy;
}
- (const pulse_Sample *)samples { return _samples; }
- (NSUInteger)count { return _frames.count; }
- (PUFrame *)frameAt:(NSUInteger)index { return index < self.count ? _frames[index] : nil; }
- (void)append:(PUFrame *)frame {
    pulse_Sample sample = frame.sample;
    NSUInteger count = pulse_append(_samples, sizeof(_samples)/sizeof(*_samples), self.count,
                                    &sample, PUHistorySeconds);
    [_frames addObject:frame];
    if (count < _frames.count) [_frames removeObjectsInRange:NSMakeRange(0, _frames.count - count)];
}
@end
