#import "Style.h"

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
static inline NSString *PUPortScope(PUPort *port) {
    return (__bridge NSString *)pulse_port_scope((__bridge pulse_Object *)port);
}
static inline NSString *PUPortType(PUPort *port) {
    return (__bridge NSString *)pulse_port_type((__bridge pulse_Object *)port);
}
static inline NSString *PUShare(double percent) { return (__bridge NSString *)pulse_share(percent); }
static inline NSString *PUGPUTime(double time) { return (__bridge NSString *)pulse_gpu_label(time); }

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
