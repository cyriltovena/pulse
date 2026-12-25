#import "Monitor.h"
#import <AppKit/AppKit.h>
#import <libproc.h>

@interface PUIdentity : NSObject
@property(nonatomic, readonly) NSString *name, *appName, *bundleID, *executable;
- (instancetype)initWithPID:(pid_t)pid executable:(NSString *)name;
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
- (instancetype)initWithUsage:(pulse_Process)usage identity:(PUIdentity *)identity agent:(NSString *)agent;
@end

@interface PUFrame ()
@property(nonatomic, readwrite) NSUInteger total;
@property(nonatomic, readwrite) double attributedCPU;
@property(nonatomic, readwrite) PUPortSample *sockets;
@property(nonatomic, readwrite) PUTrafficSample *traffic;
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
    return [[NSClassFromString(@"PUProcess") alloc] initWithUsage:row identity:record.identity agent:agent];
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

- (NSArray *)records { return _records; }
@end
