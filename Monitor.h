#import "pulse.h"
#import "Docker.h"
#import "GPU.h"
#import "Ports.h"
#import "Traffic.h"
#import <Foundation/Foundation.h>

typedef NS_ENUM(uint32_t, PUMetric) { PUCPU, PUMemory, PUGPU, PUNetwork, PUMetricCount };

typedef NS_ENUM(NSInteger, PUScope) {
    PUAll, PUAgents, PUTree, PUDocker, PUPorts, PUTCP, PUUDP, PUGPUAll, PUGPUActive, PUGPUAgents,
    PUTrafficApps, PUTrafficProcesses, PUScopeCount
};

enum { PUHistorySeconds = 15 * 60, PUHistoryCapacity = PUHistorySeconds + 2 };
static const double PUGapSeconds = 1.5;

@interface PUProcess : NSObject
@property(nonatomic, readonly) NSString *name;
@property(nonatomic, readonly) NSString *appName;
@property(nonatomic, readonly) NSString *bundleID;
@property(nonatomic, readonly) NSString *agent;
@property(nonatomic, readonly) PUProcess *parent;
@property(nonatomic, readonly) pulse_Process usage;
@end

@interface PUFrame : NSObject
@property(nonatomic, readonly) pulse_Sample sample;
@property(nonatomic, readonly) double attributedCPU;
@property(nonatomic, readonly) pulse_CPU cpuTotal;
@property(nonatomic, readonly) NSUInteger coreCount;
- (pulse_CPU)coreAt:(NSUInteger)index;
@property(nonatomic, readonly) NSUInteger visible, total, agents;
@property(nonatomic, readonly) PUDockerSample *docker;
@property(nonatomic, readonly) PUGPUSample *graphics;
@property(nonatomic, readonly) PUPortSample *sockets;
@property(nonatomic, readonly) PUTrafficSample *traffic;
- (PUProcess *)ownerOfPort:(PUPort *)port;
- (PUProcess *)processMatching:(pulse_Process)identity;
- (NSArray<PUProcess *> *)childrenOf:(pulse_Process)identity;
- (pulse_Process)usageMatching:(pulse_Process)identity;
- (NSArray<PUPort *> *)portsFor:(pulse_Process)identity;
- (BOOL)checkedPortsFor:(pulse_Process)identity;
@property(nonatomic, readonly) BOOL monitoringDocker;
@end

BOOL PUMatchesProcess(NSString *name, NSString *agent, uint32_t pid, NSString *filter);

// A display order belongs to one frame. Build process objects only for requested rows.
@interface PUProcessList : NSObject
- (instancetype)initWithFrame:(PUFrame *)frame order:(pulse_Order)order filter:(NSString *)filter;
@property(nonatomic, readonly) NSUInteger count;
@property(nonatomic, readonly) double maximum;
- (PUProcess *)processAtRow:(NSUInteger)row;
- (NSUInteger)depthAtRow:(NSUInteger)row;
@end

// Read from one serial queue. Each frame owns its measurements and shares immutable process labels.
@interface PUSampler : NSObject
@property(atomic) BOOL monitorDocker;
- (PUFrame *)read;
@end

// Access on the main thread. A copy freezes the time axis and attribution
// together, even when the live history evicts the selected sample.
@interface PUHistory : NSObject <NSCopying>
@property(nonatomic, readonly) const pulse_Sample *samples NS_RETURNS_INNER_POINTER;
@property(nonatomic, readonly) NSUInteger count;
- (PUFrame *)frameAt:(NSUInteger)index;
- (void)append:(PUFrame *)frame;
@end
