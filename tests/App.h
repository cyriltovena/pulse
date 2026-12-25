// Declarations for the native integration tests only. AppKit sends these
// messages to the classes that Blood registers in the test process.
#import <AppKit/AppKit.h>
#import "pulse.h"

@interface PUContainer : NSObject
@property(nonatomic, readonly) NSString *name, *identifier;
@property(nonatomic, readonly) double cpu, memory;
@end

@interface PUDockerSample : NSObject
@property(nonatomic, readonly) NSArray<PUContainer *> *rows;
@property(nonatomic, readonly) NSUInteger listed;
@end

// Read-only access to the local engine. Call from the sampler queue.
@interface PUDockerReader : NSObject
- (PUDockerSample *)readAt:(double)time;
@end

@interface PUGPUDevice : NSObject
@property(nonatomic, readonly) uint64_t identifier;
@property(nonatomic, readonly) NSString *model;
@property(nonatomic, readonly) NSUInteger cores;
@property(nonatomic, readonly) double busy, renderer, tiler, memory, allocated;
@end

@interface PUGPUUsage : NSObject
@property(nonatomic, readonly) uint32_t pid;
@property(nonatomic, readonly) uint64_t start;
@property(nonatomic, readonly) NSString *name;
@property(nonatomic, readonly) double millisecondsPerSecond;
@end

@interface PUGPUSample : NSObject
@property(nonatomic, readonly) NSArray<PUGPUDevice *> *devices;
@property(nonatomic, readonly) NSDictionary<NSNumber *, PUGPUUsage *> *owners;
@property(nonatomic, readonly) double busiest;
- (PUGPUDevice *)deviceWithID:(uint64_t)identifier;
- (double)timeFor:(pulse_Process)process;
@end

@interface PUGPUReader : NSObject
- (PUGPUSample *)readWithInterval:(double)seconds;
@end

typedef NS_ENUM(uint8_t, PUBinding) { PULoopback, PUAllInterfaces, PUSpecificAddress };

@interface PUPort : NSObject
@property(nonatomic, readonly) uint32_t ownerIndex;
@property(nonatomic, readonly) uint16_t number;
@property(nonatomic, readonly) BOOL udp;
@property(nonatomic, readonly) PUBinding binding;
@end

// A local snapshot of TCP listeners and unconnected, bound UDP sockets.
// Never retain addresses, remote endpoints or file descriptor numbers.
@interface PUPortSample : NSObject
@property(nonatomic, readonly) NSArray<PUPort *> *ports;
@property(nonatomic, readonly) NSUInteger checked;
- (BOOL)checkedOwnerAt:(NSUInteger)index;
- (instancetype)initWithRows:(const pulse_Process *)rows count:(NSUInteger)count;
@end

@interface PUTrafficSample : NSObject
@property(nonatomic, readonly) const pulse_Traffic *rows NS_RETURNS_INNER_POINTER;
@property(nonatomic, readonly) NSUInteger count;
- (pulse_Traffic)ratesFor:(pulse_Process)process;
@end

// One system monitor per sampler, used only on the serial sampling queue.
@interface PUTrafficReader : NSObject
- (void)startIfNeeded;
- (PUTrafficSample *)read:(const pulse_Process *)rows count:(NSUInteger)count
                     wall:(double)wall seconds:(double)seconds;
@end

typedef NS_ENUM(uint32_t, PUMetric) { PUCPU, PUMemory, PUGPU, PUNetwork, PUMetricCount };

typedef NS_ENUM(NSInteger, PUScope) {
    PUAll, PUAgents, PUTree, PUDocker, PUPorts, PUTCP, PUUDP, PUGPUAll, PUGPUActive, PUGPUAgents,
    PUTrafficApps, PUTrafficProcesses, PUScopeCount
};

enum { PUHistorySeconds = 15 * 60, PUHistoryCapacity = PUHistorySeconds + 2 };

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

// Short-lived. Created only when the user reviews a live process.
@interface PUProcessTarget : NSObject
@property(nonatomic, readonly) PUProcess *process;
- (instancetype)initWithProcess:(PUProcess *)process;
- (int)stopForced:(BOOL)force;
@end

@interface PUTimeline : NSObject
@property(nonatomic, readonly) PUHistory *live;
@property(nonatomic, readonly) PUHistory *history;
@property(nonatomic, readonly) PUFrame *frame;
@property(nonatomic, readonly) BOOL inspecting, locked;
@property(nonatomic, readonly) double start, end, cursor;
@property(nonatomic, readonly) NSUInteger peak, index;
@property(nonatomic) double range;
@property(nonatomic) PUMetric metric;
- (void)inspect:(double)time target:(double)value radius:(double)radius lock:(BOOL)lock;
- (void)selectPeak;
- (void)step:(NSInteger)amount;
- (void)goLive;
@end

@interface PUHeart : NSView
- (void)beat:(double)strength;
@end

@interface PUButton : NSButton
@property(nonatomic, readonly) BOOL hovered;
@property(nonatomic) BOOL selected;
@property(nonatomic) NSString *symbol;
@property(nonatomic) NSColor *tint;
@end

@interface PUMetricButton : PUButton
@property(nonatomic) PUTimeline *timeline;
@end

@interface PUChart : NSView
@property(nonatomic) PUTimeline *timeline;
@property(nonatomic, readonly) NSRect plot;
- (void)refresh:(BOOL)animated;
@end

@interface PUCoreView : NSView
@property(nonatomic, readonly) NSUInteger selectedCore;
- (instancetype)initWithTimeline:(PUTimeline *)timeline;
- (void)refresh;
@end

@interface PUGPUView : NSView
- (instancetype)initWithTimeline:(PUTimeline *)timeline;
- (void)refresh;
@end

@interface PUProcessView : NSView
@property(nonatomic) PUProcess *targetProcess;
- (instancetype)initWithTimeline:(PUTimeline *)timeline;
- (void)refresh;
@end

@interface PUProcessTable : NSTableView
@property(nonatomic, copy) NSString *filter;
@property(nonatomic, copy) NSString *trafficBundle;
@property(nonatomic) BOOL sortUpload;
- (void)showFrame:(PUFrame *)frame scope:(PUScope)scope sortBy:(PUMetric)metric
        ascending:(BOOL)ascending live:(BOOL)live animated:(BOOL)animated;
@end

@interface PUStopPanel : NSView
- (void)present:(PUProcess *)process;
- (void)dismiss;
@end

@interface PUDashboard : NSView
@property(nonatomic, readonly) PUTimeline *timeline;
@property(nonatomic, readonly) PUChart *chart;
@property(nonatomic) BOOL pinned;
- (instancetype)initWithTimeline:(PUTimeline *)timeline;
- (NSSize)sizeForAvailableHeight:(CGFloat)height;
- (void)refresh:(BOOL)animated;
- (void)showNotice:(NSString *)message;
- (void)goLive;
- (void)dismissInspection;
- (BOOL)handleKey:(NSEvent *)event;
@end

@interface Pulse : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property(nonatomic, readonly) NSStatusItem *item;
@property(nonatomic, readonly) NSPanel *panel;
@property(nonatomic, readonly) PUDashboard *dashboard;
- (void)toggle:(id)sender;
@end

static inline pulse_Object *PURef(id object) { return (__bridge pulse_Object *)object; }
static inline NSImage *PUStatusTrace(PUHistory *history) { return (__bridge NSImage *)pulse_status_trace(PURef(history)); }
static inline NSImage *PUHeartImage(void) { return (__bridge NSImage *)pulse_heart_image(); }
static inline NSColor *PUColor(unsigned hex) { return (__bridge NSColor *)pulse_color(hex); }
static inline NSString *PULabel(PUMetric metric) { return (__bridge NSString *)pulse_label(metric); }
static inline NSString *PUSymbolName(PUMetric metric) { return (__bridge NSString *)pulse_symbol_name(metric); }
static inline NSString *PUValue(PUMetric metric, double value) {
    return (__bridge NSString *)pulse_reading(metric, value);
}
static inline NSString *PUClock(double wall) { return (__bridge NSString *)pulse_clock(wall); }
static inline NSString *PUPortType(PUPort *port) { return (__bridge NSString *)pulse_port_type(PURef(port)); }
static inline NSString *PUShare(double percent) { return (__bridge NSString *)pulse_share(percent); }
static inline NSString *PUGPUTime(double time) { return (__bridge NSString *)pulse_gpu_label(time); }
