#import "Monitor.h"
#import <AppKit/AppKit.h>
#import <libproc.h>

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

static NSString *displayName(pulse_Process row, PUIdentity *identity, NSString *agent) {
    NSString *name = row.agent == row.pid ? agent : identity.name;
    return name.length ? name : @"Unknown process";
}

BOOL PUMatchesProcess(NSString *name, NSString *agent, uint32_t pid, NSString *filter) {
    return !filter.length || [name localizedCaseInsensitiveContainsString:filter] ||
        [agent localizedCaseInsensitiveContainsString:filter] || [@(pid).stringValue containsString:filter];
}

@interface PUProcess ()
@property(nonatomic, readwrite) PUProcess *parent;
@end
@implementation PUProcess
- (instancetype)initWithUsage:(pulse_Process)usage identity:(PUIdentity *)identity agent:(NSString *)agent {
    if ((self = [super init])) {
        _usage = usage;
        _agent = agent;
        _bundleID = identity.bundleID;
        _name = displayName(usage, identity, agent);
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

- (NSData *)matchesForFilter:(NSString *)filter agentsOnly:(BOOL)agentsOnly {
    if (!filter.length) return nil;
    NSMutableData *mask = [NSMutableData dataWithLength:_visible];
    uint8_t *matches = mask.mutableBytes;
    NSUInteger i = 0;
    for (PURecord *record in _records) {
        pulse_Process row = record.row;
        if (!agentsOnly || row.agent) {
            NSString *agent = row.agent ? _agentsByPID[@(row.agent)] : nil;
            matches[i] = PUMatchesProcess(displayName(row, record.identity, agent), agent, row.pid, filter);
        }
        i++;
    }
    return mask;
}

- (void)setRecords:(NSArray<PURecord *> *)records agents:(NSDictionary<NSNumber *, NSString *> *)agents {
    _records = [records copy];
    _visible = _records.count;
    _agentsByPID = agents;
    _agents = agents.count;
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
    NSUInteger visible = 0;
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
        rows[visible++] = (pulse_Process){
            .pid = pid, .parent = info.pbi_ppid, .start = usage.ri_proc_start_abstime,
            .ticks = usage.ri_user_time + usage.ri_system_time, .memory = usage.ri_phys_footprint,
            .agent = agent ? pid : 0
        };
    }
    _attributedCPU = pulse_processes(previous, last.visible, rows, visible,
                                     elapsed, (uint32_t)NSProcessInfo.processInfo.processorCount);
    _sockets = [[NSClassFromString(@"PUPortSample") alloc] initWithRows:rows count:visible];
    _traffic = [reader read:rows count:visible wall:_sample.wall seconds:seconds];
    NSMutableArray *records = [NSMutableArray arrayWithCapacity:visible];
    j = 0;
    for (NSUInteger i = 0; i < visible; i++) {
        while (j < last.visible && previous[j].pid < rows[i].pid) j++;
        if (j < last.visible && !memcmp(previous + j, rows + i, sizeof(*rows)) &&
            last->_records[j].identity == labels[i]) {
            [records addObject:last->_records[j]];
        } else {
            [records addObject:[[PURecord alloc] initWithRow:rows[i] identity:labels[i]]];
        }
    }
    [self setRecords:records agents:roots];
}
@end

@implementation PUProcessList {
    PUFrame *_frame;
    NSData *_rows;
}
- (instancetype)initWithFrame:(PUFrame *)frame order:(pulse_Order)order filter:(NSString *)filter {
    if (!(self = [super init])) return nil;
    _frame = frame;
    NSData *data = [frame processData];
    NSUInteger n = data.length / sizeof(pulse_Process);
    NSData *matches = [frame matchesForFilter:filter agentsOnly:order.scope == PUAgents];
    NSMutableData *rows = [NSMutableData dataWithLength:n * sizeof(pulse_ProcessRow)];
    pulse_Ranking result = pulse_rank(data.bytes, n, &order, matches.bytes, matches.length, rows.mutableBytes, n);
    _rows = rows;
    _count = result.count;
    _maximum = result.maximum;
    return self;
}
- (PUProcess *)processAtRow:(NSUInteger)row {
    if (row >= _count) return nil;
    return [_frame withParentAt:((const pulse_ProcessRow *)_rows.bytes)[row].index];
}
- (NSUInteger)depthAtRow:(NSUInteger)row {
    return row < _count ? ((const pulse_ProcessRow *)_rows.bytes)[row].depth : 0;
}
@end

@implementation PUHistory {
    pulse_Sample _samples[PUHistoryCapacity];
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
