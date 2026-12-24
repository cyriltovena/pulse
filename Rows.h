#import "Style.h"

typedef NS_ENUM(NSInteger, PUScope) {
    PUAll, PUAgents, PUTree, PUDocker, PUPorts, PUTCP, PUUDP, PUGPUAll, PUGPUActive, PUGPUAgents,
    PUTrafficApps, PUTrafficProcesses, PUScopeCount
};

static inline BOOL PUIsPortScope(PUScope scope) {
    return scope >= PUPorts && scope <= PUUDP;
}

static inline BOOL PUIsGPUScope(PUScope scope) {
    return scope >= PUGPUAll && scope <= PUGPUAgents;
}

static inline BOOL PUIsTrafficScope(PUScope scope) {
    return scope == PUTrafficApps || scope == PUTrafficProcesses;
}

NSImage *PUAppIcon(NSString *bundle);
NSString *PUPortScope(PUPort *port);
NSString *PUPortType(PUPort *port);
NSString *PUShare(double percent);
NSString *PUGPUTime(double millisecondsPerSecond);

@interface PUProcessTable : NSTableView
@property(nonatomic, copy) NSString *filter;
@property(nonatomic, copy) NSString *trafficBundle;
@property(nonatomic) BOOL sortUpload;
@property(nonatomic, copy) void (^showMembers)(PUProcess *);
@property(nonatomic, copy) void (^inspect)(PUProcess *);
@property(nonatomic, copy) void (^requestStop)(PUProcess *);
- (void)showFrame:(PUFrame *)frame scope:(PUScope)scope sortBy:(PUMetric)metric
        ascending:(BOOL)ascending live:(BOOL)live animated:(BOOL)animated;
@end
