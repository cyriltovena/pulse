#import "App.h"
#import <QuartzCore/QuartzCore.h>
#import <ServiceManagement/ServiceManagement.h>
#import <assert.h>
#import <arpa/inet.h>
#import <libproc.h>
#import <mach/mach_time.h>
#import <spawn.h>
#import <pthread.h>
#import <sys/socket.h>
#import <sys/wait.h>
#import <unistd.h>
#import "SDK.h"

// Blood registers its AppKit classes at startup. Derive test doubles from
// those same classes so they exercise the production methods and layout.
static Class testSubclass(NSString *parent, const char *name) {
    Class base = NSClassFromString(parent);
    assert(base);
    Class cls = objc_allocateClassPair(base, name, 0);
    assert(cls);
    return cls;
}
static void overrideMethod(Class cls, const char *name, id block) {
    SEL sel = sel_registerName(name);
    Method method = class_getInstanceMethod(class_getSuperclass(cls), sel);
    assert(method && class_addMethod(cls, sel, imp_implementationWithBlock(block), method_getTypeEncoding(method)));
}
#import "Engine.h"

__attribute__((constructor))
static void registerClasses(void) {
    assert(pulse_register());
}

static PUButton *button(NSView *view, NSString *label);

// Exercise the real menu without registering the test bundle at login.
@interface PULoginStub : SMAppService
@property(nonatomic) SMAppServiceStatus simulated;
@property(nonatomic) BOOL denied;
@end
@implementation PULoginStub
- (SMAppServiceStatus)status { return _simulated; }
- (BOOL)registerAndReturnError:(NSError **)error {
    if (_denied) {
        *error = [NSError errorWithDomain:@"PulseTests" code:1 userInfo:@{NSLocalizedDescriptionKey: @"Simulated denial"}];
        return NO;
    }
    _simulated = SMAppServiceStatusEnabled;
    return YES;
}
- (BOOL)unregisterAndReturnError:(NSError **)error {
    _simulated = SMAppServiceStatusNotRegistered;
    return YES;
}
@end

@interface Pulse (Test)
- (NSMenu *)options;
- (PULoginStub *)loginService;
@end

static void capture(NSView *view, NSString *name);
static void press(NSWindow *window, unsigned short key);
#import "Updates.h"

static Pulse *testDelegate(void) {
    PULoginStub *service = [PULoginStub new];
    Class cls = testSubclass(@"Pulse", "PUTestPulse");
    overrideMethod(cls, "loginService", ^PULoginStub *(id self) {
        (void)self;
        return service;
    });
    installUpdateFixtures(cls);
    objc_registerClassPair(cls);
    return [cls new];
}

static void testLogin(Pulse *app) {
    PULoginStub *service = app.loginService;
    assert([service isKindOfClass:PULoginStub.class]);
    NSMenu *menu = app.options;
    NSInteger index = [menu indexOfItemWithTitle:@"Open at Login"];
    assert(index >= 0);
    NSMenuItem *login = [menu itemAtIndex:index];
    NSMenuItem *settings = [menu itemWithTitle:@"Login Items Settings…"];
    NSMenuItem *docker = [menu itemWithTitle:@"Monitor Local Docker"];
    NSMenuItem *quit = [menu itemWithTitle:@"Quit Pulse"];
    assert(menu.numberOfItems == 7 && [menu itemAtIndex:5].isSeparatorItem);
    assert([menu itemWithTitle:@"Turn Off Automatic Updates"].hidden);
    assert(login.target == app && settings.target == app && docker.target == app);
    assert([app respondsToSelector:settings.action] && [app respondsToSelector:docker.action]);
    assert(quit.action == @selector(terminate:) && [quit.keyEquivalent isEqual:@"q"] && !quit.target);
    assert(docker.state == [NSUserDefaults.standardUserDefaults boolForKey:@"MonitorLocalDocker"]);
    assert(login.state == NSControlStateValueOff && settings.hidden);
    [menu performActionForItemAtIndex:index];
    assert(login.state == NSControlStateValueOn && service.status == SMAppServiceStatusEnabled);
    [menu performActionForItemAtIndex:index];
    assert(login.state == NSControlStateValueOff && service.status == SMAppServiceStatusNotRegistered);
    service.simulated = SMAppServiceStatusRequiresApproval;
    assert(app.options == menu && login.state == NSControlStateValueMixed && !settings.hidden);
    assert([login.title isEqual:@"Open at Login · Approval Needed"]);
    service.simulated = SMAppServiceStatusNotFound;
    assert(app.options == menu && login.state == NSControlStateValueOff && !settings.hidden);
    service.simulated = SMAppServiceStatusEnabled;
    assert(app.options == menu && login.state == NSControlStateValueOn && settings.hidden);
    assert([login.title isEqual:@"Open at Login"]);
    service.simulated = SMAppServiceStatusNotRegistered;
    service.denied = YES;
    [app.options performActionForItemAtIndex:index];
    assert(app.options == menu && login.state == NSControlStateValueOff && !settings.hidden);
    puts("PASS  Open at Login menu, external settings, approval and failure with a test service");
}

@interface PUProcess (Test)
- (instancetype)initWithUsage:(pulse_Process)usage identity:(id)identity agent:(NSString *)agent;
@end

@interface PUContainer (Test)
- (instancetype)initWithReply:(NSData *)body identifier:(NSString *)key previous:(PUContainer *)previous;
@end

static PUContainer *container(NSDictionary *stats, PUContainer *previous) {
    NSData *body = [NSJSONSerialization dataWithJSONObject:stats options:0 error:NULL];
    return [[NSClassFromString(@"PUContainer") alloc] initWithReply:body identifier:stats[@"id"] previous:previous];
}

static void testContainers(void) {
    NSMutableDictionary *stats = [@{@"name": @"/worker", @"id": [NSString stringWithFormat:@"%064d", 1],
       @"cpu_stats": @{@"cpu_usage": @{@"total_usage": @10}, @"system_cpu_usage": @100, @"online_cpus": @8},
       @"memory_stats": @{@"usage": @1024, @"stats": @{@"inactive_file": @24}}} mutableCopy];
    PUContainer *a = container(stats, nil);
    assert([a.name isEqual:@"worker"] && a.cpu < 0 && a.memory == 1000);
    stats[@"cpu_stats"] = @{@"cpu_usage": @{@"total_usage": @160}, @"system_cpu_usage": @900, @"online_cpus": @8};
    PUContainer *b = container(stats, a);
    assert(b.cpu == 150);
    NSData *body = [NSJSONSerialization dataWithJSONObject:stats options:0 error:NULL];
    stats[@"id"] = [NSString stringWithFormat:@"%064d", 2];
    assert(![[NSClassFromString(@"PUContainer") alloc] initWithReply:body identifier:stats[@"id"] previous:a]);
    stats[@"memory_stats"] = NSNull.null;
    PUContainer *c = container(stats, a);
    assert(c && c.cpu < 0 && c.memory < 0);
    stats[@"name"] = @"/worker-2";
    stats[@"cpu_stats"] = @{@"cpu_usage": @{@"total_usage": @170}, @"system_cpu_usage": @1000, @"online_cpus": @8};
    PUContainer *d = container(stats, c);
    assert([d.name isEqual:@"worker-2"] && d.cpu == 80 && d.memory < 0);
    stats[@"name"] = NSNull.null;
    assert(!container(stats, a));
    puts("PASS  Guest CPU, file cache, replaced container and unavailable statistics");
}

static int localSocket(int type, uint16_t *port) {
    int fd = socket(AF_INET, type, 0);
    struct sockaddr_in local = { .sin_len = sizeof(local), .sin_family = AF_INET,
        .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
    socklen_t size = sizeof(local);
    assert(fd >= 0 && !bind(fd, (struct sockaddr *)&local, size));
    if (type == SOCK_STREAM) assert(!listen(fd, 1));
    assert(!getsockname(fd, (struct sockaddr *)&local, &size));
    *port = ntohs(local.sin_port);
    return fd;
}

static BOOL ownsPort(PUFrame *frame, uint16_t number, BOOL udp) {
    for (PUPort *p in frame.sockets.ports) {
        if (p.number != number || p.udp != udp) continue;
        if ([frame ownerOfPort:p].usage.pid == (uint32_t)getpid() && p.binding == PULoopback) return YES;
    }
    return NO;
}

@interface PURecord : NSObject
- (instancetype)initWithRow:(pulse_Process)row identity:(id)identity;
@end

@interface PUFrame (Test)
- (void)setRecords:(NSArray<PURecord *> *)records agents:(NSDictionary<NSNumber *, NSString *> *)agents;
- (PUProcess *)processAt:(NSUInteger)i;
- (instancetype)initWithSample:(pulse_Sample)sample;
- (void)setDocker:(PUDockerSample *)sample;
- (void)setTraffic:(PUTrafficSample *)sample;
- (NSData *)processData;
@end

static void testSocketLayout(void) {
    struct socket_fdinfo native = {};
    native.psi.soi_family = AF_INET6;
    native.psi.soi_protocol = IPPROTO_TCP;
    native.psi.soi_kind = SOCKINFO_TCP;
    native.psi.soi_proto.pri_tcp.tcpsi_state = TSI_S_LISTEN;
    native.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport = htons(8765);
    native.psi.soi_proto.pri_tcp.tcpsi_ini.insi_laddr.ina_6 = in6addr_loopback;
    pulse_SocketInfo socket;
    memcpy(&socket, &native, sizeof socket);
    pulse_BoundPort port = pulse_bound_port(&socket, 23);
    assert(port.number == 8765 && !port.udp && port.owner == 23 && port.binding == PULoopback);
    socket.tcp_state = TSI_S_ESTABLISHED;
    assert(!pulse_bound_port(&socket, 23).number);
    socket.kind = SOCKINFO_IN;
    socket.protocol = IPPROTO_UDP;
    assert(pulse_bound_port(&socket, 23).udp);
    socket.foreign_port = htons(53);
    assert(!pulse_bound_port(&socket, 23).number);
}

static void testPorts(void) {
    uint16_t tcp, udp;
    int server = localSocket(SOCK_STREAM, &tcp);
    int packet = localSocket(SOCK_DGRAM, &udp);
    PUSampler *sampler = [NSClassFromString(@"PUSampler") new];
    PUFrame *before = [sampler read];
    NSData *original = [before processData];
    assert(ownsPort(before, tcp, NO) && ownsPort(before, udp, YES));
    for (PUPort *port in before.sockets.ports) {
        pulse_Process owner = [before ownerOfPort:port].usage;
        if (owner.pid != (uint32_t)getpid()) continue;
        assert([before checkedPortsFor:owner]);
        owner.start++;
        assert(![before checkedPortsFor:owner] && ![before portsFor:owner].count);
    }
    close(server);
    close(packet);
    PUFrame *after = [sampler read];
    assert(original.length == before.visible * sizeof(pulse_Process));
    assert([original isEqualToData:[before processData]]);
    const pulse_Process *rows = original.bytes;
    for (NSUInteger i = 0; i < before.visible; i++) {
        pulse_Process found = [before usageMatching:rows[i]];
        assert(!memcmp(&found, rows + i, sizeof(found)));
        found.start++;
        assert(![before usageMatching:found].pid);
    }
    assert(![before usageMatching:(pulse_Process){0}].pid);
    assert(!ownsPort(after, tcp, NO) && !ownsPort(after, udp, YES));
    assert(ownsPort(before, tcp, NO) && ownsPort(before, udp, YES));
    puts("PASS  Local TCP and UDP owners remain attached to the exact sample after close");
}

static void testTrafficClock(void) {
    __block NSString *report;
    __block BOOL stopped = NO;
    Class cls = testSubclass(@"PUTrafficReader", "PUReportReader");
    overrideMethod(cls, "readReport", ^NSData *(id self) {
        (void)self;
        return [report dataUsingEncoding:NSUTF8StringEncoding];
    });
    overrideMethod(cls, "stop", ^(id self) { (void)self; stopped = YES; });
    objc_registerClassPair(cls);
    PUTrafficReader *reader = [cls new];
    pulse_Process target = {.pid = 42, .start = 11};
    struct tm day = {.tm_year = 126, .tm_mon = 0, .tm_mday = 1, .tm_isdst = -1};
    double midnight = mktime(&day);
    NSString *header = @"time,,bytes_in,bytes_out,\n";
    report = [header stringByAppendingString:@"23:59:59.900000,app.42,100,200,\n"];
    assert(![reader read:&target count:1 wall:midnight seconds:0].count);
    report = [header stringByAppendingString:@"00:00:00.900000,app.42,130,220,\n"];
    pulse_Traffic rates = [[reader read:&target count:1 wall:midnight+1 seconds:1] ratesFor:target];
    assert(rates.pid == 42 && fabs(rates.down - 30) < .001 && fabs(rates.up - 20) < .001);
    assert(![reader read:&target count:1 wall:midnight+2 seconds:1] && !stopped);
    assert(![reader read:&target count:1 wall:midnight+3 seconds:1] && stopped);
    report = [header stringByAppendingString:@"00:00:04.000000,app.42,160,250,\n"];
    assert(![reader read:&target count:1 wall:midnight+4 seconds:1].count);
    assert(![reader read:NULL count:0 wall:midnight+4 seconds:1] && !blood_last_trap_code());
    report = [header stringByAppendingString:@"00:00:05.000000,app.42,190,270,\n"];
    assert(![reader read:&target count:1 wall:midnight+5 seconds:1].count && !blood_last_trap_code());
    puts("PASS  Network clock rollover, stale reports, restart and fresh baseline");
}

// AppKit can hold runtime locks while the sampler starts nettop. Entering
// the fork handlers on that worker can block both threads indefinitely.
static _Thread_local unsigned forksOnThread;
static void countFork(void) { forksOnThread++; }

// Include the helper in the CPU check. An input stuck at EOF can consume
// a full core even when the parent sleeps and reports arrive on time.
static void testMonitorCPU(void) {
    pid_t children[16] = {0};
    assert(proc_listchildpids(getpid(), children, sizeof children) > 0);
    for (size_t i = 0; i < sizeof children / sizeof *children && children[i] > 0; i++) {
        char name[64];
        if (proc_name(children[i], name, sizeof name) <= 0 || strcmp(name, "nettop")) continue;
        struct rusage_info_v0 usage;
        assert(!proc_pid_rusage(children[i], RUSAGE_INFO_V0, (rusage_info_t *)&usage));
        uint64_t elapsed = mach_absolute_time() - usage.ri_proc_start_abstime;
        uint64_t cpu = usage.ri_user_time + usage.ri_system_time;
        printf("Network helper used %.2f%% of one core during the loopback test\n", 100. * cpu / elapsed);
        assert(cpu < elapsed / 2);
        return;
    }
    assert(0 && "Missing nettop child");
}

static void testTraffic(void) {
    assert(pthread_atfork(countFork, NULL, NULL) == 0);
    uint16_t port;
    int server = localSocket(SOCK_STREAM, &port);
    int client = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in local = {.sin_len = sizeof(local), .sin_family = AF_INET,
        .sin_port = htons(port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    assert(!connect(client, (struct sockaddr *)&local, sizeof(local)));
    int peer = accept(server, NULL, NULL);
    assert(peer >= 0);
    pulse_Process target = {.pid = getpid(), .start = 123};
    char buffer[8192] = {0};
    Class cls = testSubclass(@"PUTrafficReader", "PULoopbackReader");
    overrideMethod(cls, "interfaceType", ^const char *(id self) { (void)self; return "loopback"; });
    objc_registerClassPair(cls);
    PUTrafficReader *reader = [cls new];
    PUTrafficSample *sample;
    double prior = 0;
    for (int i = 0; i < 3; i++) {
        assert(send(client, buffer, sizeof(buffer), 0) == sizeof(buffer));
        assert(recv(peer, buffer, sizeof(buffer), MSG_WAITALL) == sizeof(buffer));
        if (i) usleep(970000);
        double wall = NSDate.date.timeIntervalSince1970;
        unsigned before = forksOnThread;
        [reader startIfNeeded];
        assert(forksOnThread == before);
        sample = [reader read:&target count:1 wall:wall seconds:i ? wall - prior : 0];
        prior = wall;
        if (!i) assert(!sample.count);
        if (sample.count) break;
    }
    close(peer);
    close(client);
    close(server);
    if (!sample) {
        puts("SKIP  No process traffic readings for loopback");
        return;
    }
    testMonitorCPU();
    pulse_Traffic rates = [sample ratesFor:target];
    assert(rates.pid == target.pid && rates.down > 0 && rates.up > 0);
    target.start++;
    assert(![sample ratesFor:target].pid);
    printf("PASS  Loopback process measured %.0f B/s down, %.0f B/s up, excluded PID reuse\n",
           rates.down, rates.up);
}

static void testSystemLayouts(void) {
    vm_statistics64_data_t native = {.wire_count = 982, .internal_page_count = 521, .compressor_page_count = 154,
                                     .purgeable_count = 100, .external_page_count = 1037};
    pulse_VMStatistics vm;
    memcpy(&vm, &native, sizeof vm);
    assert(pulse_memory_used(&vm, 16384) == (982 + 521 + 154 - 100) * 16384.);
    vm.purgeable = 100000;
    assert(pulse_memory_used(&vm, 16384) == -1);
    struct ifmibdata link = {.ifmd_name = "en12", .ifmd_flags = IFF_UP | IFF_RUNNING};
    link.ifmd_data.ifi_ibytes = UINT64_C(0x0123456789abcdef);
    link.ifmd_data.ifi_obytes = UINT64_C(0xabcdef0123456789);
    pulse_Interface en;
    memcpy(&en, &link, sizeof en);
    assert(pulse_link_counter(&en, false) == link.ifmd_data.ifi_ibytes);
    assert(pulse_link_counter(&en, true) == link.ifmd_data.ifi_obytes);
    en.flags = IFF_UP;
    assert(!pulse_link_counter(&en, false));
    en.flags = IFF_UP | IFF_RUNNING;
    en.name[0] = 'u';
    assert(!pulse_link_counter(&en, false));
}

static void testTargetIdentity(void) {
    pulse_Process row = {.pid = 222, .start = 300};
    pulse_BSDInfo info = {.pid = 222, .uid = 501, .real_uid = 501};
    pulse_ResourceUsage usage = {.start = 300};
    assert(pulse_target_matches(&row, 100, 501, &info, &usage));
    assert(!pulse_target_matches(&row, 222, 501, &info, &usage));
    assert(!pulse_target_matches(&row, 100, 0, &info, &usage));
    info.real_uid = 502;
    assert(!pulse_target_matches(&row, 100, 501, &info, &usage));
    info.real_uid = 501;
    info.flags = PROC_FLAG_SYSTEM;
    assert(!pulse_target_matches(&row, 100, 501, &info, &usage));
    info.flags = PROC_FLAG_INEXIT;
    assert(!pulse_target_matches(&row, 100, 501, &info, &usage));
    info.flags = 0;
    info.pid++;
    assert(!pulse_target_matches(&row, 100, 501, &info, &usage));
    info.pid--;
    usage.start++;
    assert(!pulse_target_matches(&row, 100, 501, &info, &usage));
    assert(!blood_last_trap_code());
}

static PUProcessTarget *target(pid_t pid, uint64_t start) {
    pulse_Process row = {.pid = pid, .start = start};
    PUProcess *process = [[NSClassFromString(@"PUProcess") alloc] initWithUsage:row identity:nil agent:nil];
    return [[NSClassFromString(@"PUProcessTarget") alloc] initWithProcess:process];
}

static void testProcessActions(PUStopPanel *panel) {
    assert(!target(0, 1) && !target(1, 1) && !target(getpid(), 1));
    for (int force = 0; force <= 1; force++) {
        pid_t child;
        char *arguments[] = {"/bin/sleep", "2", NULL};
        assert(posix_spawn(&child, arguments[0], NULL, NULL, arguments, NULL) == 0);
        struct rusage_info_v0 usage;
        assert(!proc_pid_rusage(child, RUSAGE_INFO_V0, (rusage_info_t *)&usage));
        uint64_t start = usage.ri_proc_start_abstime;
        assert(!target(child, start + 1));
        PUProcessTarget *action = target(child, start);
        assert(action);
        [panel present:action.process];
        assert(!panel.hidden);
        [button(panel, @"Cancel") performClick:nil];
        assert(panel.hidden && waitpid(child, NULL, WNOHANG) == 0);
        [panel present:action.process];
        [button(panel, force ? @"Force Kill" : @"Quit Process") performClick:nil];
        [button(panel, @"Done") performClick:nil];
        int status;
        assert(waitpid(child, &status, 0) == child && WIFSIGNALED(status));
        assert(WTERMSIG(status) == (force ? SIGKILL : SIGTERM));
        assert([action stopForced:force] == ESRCH);
    }
    puts("PASS  Stop panel, Cancel, identity checks, SIGTERM and SIGKILL on disposable children only");
}

@interface PUDockerSample (Test)
- (instancetype)initWithRows:(NSArray *)rows listed:(NSUInteger)listed;
@end

static PUFrame *frame(double time, double cpu) {
    return [[NSClassFromString(@"PUFrame") alloc] initWithSample:(pulse_Sample){.time = time, .wall = 1000000 + time,
        .cpu = cpu, .memory = -1, .gpu = -1, .down = -1, .up = -1}];
}

// Simulate a sampler tick already queued on the main thread at termination.
// The delivery callback consumes the retained frame even when it discards it.
static void testCancellation(Pulse *app) {
    PUHistory *history = app.dashboard.timeline.live;
    NSUInteger count = history.count;
    openUpdates(app);
    NSTimer *timer = updateValue(app, "puCheckTimer");
    assert(timer.valid);
    NSNotification *note = [NSNotification notificationWithName:NSApplicationWillTerminateNotification object:NSApp];
    [app applicationWillTerminate:note];
    [app applicationWillTerminate:note];
    [app checkForUpdates:nil];
    assert(!timer.valid && !updateValue(app, "puCheckTimer") && !app.canRestartForUpdate);
    [app.panel orderOut:nil];
    __weak PUFrame *released;
    @autoreleasepool {
        PUFrame *pending = frame([history frameAt:count - 1].sample.time + 1, 35);
        released = pending;
        pu_deliver((uintptr_t)CFBridgingRetain(pending));
    }
    assert(!released && history.count == count && !blood_last_trap_code());
    puts("PASS  Repeated cancellation drops and releases pending samples");
}

static void testSnapshotLifetime(void) {
    PUTimeline *timeline = [NSClassFromString(@"PUTimeline") new];
    __weak PUFrame *first;
    __weak PUFrame *last;
    @autoreleasepool {
        PUFrame *one = frame(1, 25);
        first = one;
        [timeline.live append:one];
        [timeline step:0];
        PUFrame *two = frame(1000, 40);
        last = two;
        [timeline.live append:two];
    }
    assert(first && last && timeline.frame == first && timeline.live.count == 1);
    [timeline goLive];
    assert(!first && timeline.frame == last);
    timeline = nil;
    assert(!last);
    puts("PASS  Held frame survives eviction and returns its storage on Go Live");
}

static void testTimeline(void) {
    PUTimeline *timeline = [NSClassFromString(@"PUTimeline") new];
    assert(!timeline.frame && timeline.peak == NSNotFound);
    [timeline selectPeak];
    [timeline step:-1];
    assert(!timeline.inspecting);

    [timeline.live append:frame(1, 50)];
    PUFrame *spike = frame(2, 95);
    [timeline.live append:spike];
    [timeline.live append:frame(3, 10)];
    [timeline inspect:2.1 target:95 radius:.1 lock:NO];
    assert(timeline.inspecting && !timeline.locked && timeline.frame == spike);
    [timeline goLive];
    [timeline selectPeak];
    assert(timeline.locked && timeline.frame == spike);
    [timeline inspect:3 target:10 radius:.1 lock:NO];
    assert(timeline.frame == spike);
    for (int i = 4; i <= 910; i++) [timeline.live append:frame(i, 20)];
    assert(timeline.live.count == 901 && timeline.live.samples[0].time == 10);
    assert(timeline.frame == spike && timeline.history.samples[timeline.index].cpu == 95);
    [timeline step:-10];
    assert(timeline.index == 0);
    [timeline step:1];
    assert(timeline.frame == spike);
    [timeline goLive];
    assert(timeline.frame.sample.time == 910 && timeline.start == 850);
    timeline.range = 900;
    [timeline inspect:200 target:20 radius:1.5 lock:YES];
    timeline.range = 60;
    assert(timeline.frame.sample.time == 200 && timeline.start <= 200 && timeline.end >= 200);
    [timeline goLive];
    [timeline.live append:frame(920, -1)];
    [timeline inspect:916 target:20 radius:.1 lock:YES];
    assert(!timeline.frame);
    [timeline step:-1];
    assert(timeline.frame.sample.time == 910);
    [timeline inspect:916 target:20 radius:.1 lock:YES];
    [timeline step:1];
    assert(timeline.frame.sample.time == 920);
    [timeline goLive];
    // Just outside the left edge, the nearest sample precedes a long gap.
    [timeline.live append:frame(980.2, 15)];
    [timeline inspect:timeline.start target:15 radius:.1 lock:YES];
    assert(!timeline.frame && timeline.end == 980.2 && timeline.peak == timeline.history.count - 1);
    [timeline step:-1];
    assert(timeline.frame.sample.time == 920 && timeline.end < 980.2);
    [timeline step:1];
    assert(timeline.frame.sample.time == 980.2);
    assert(blood_last_trap_code() == 0);
    puts("PASS  History eviction, held sample, gaps, range changes and keyboard steps");
}

// Capture only the test app's own native views, without Screen Recording access.
static void capture(NSView *view, NSString *name) {
    [view layoutSubtreeIfNeeded];
    [view displayIfNeeded];
    NSBitmapImageRep *image = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:image];
    NSString *folder = NSProcessInfo.processInfo.environment[@"PULSE_CAPTURE_DIR"] ?: @"build";
    NSString *path = [folder stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]];
    BOOL saved = [[image representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                  writeToFile:path atomically:YES];
    assert(saved);
    if ([NSProcessInfo.processInfo.environment[@"PULSE_CAPTURE_JPEG"] boolValue]) {
        NSString *jpeg = [folder stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"jpg"]];
        NSData *bytes = [image representationUsingType:NSBitmapImageFileTypeJPEG properties:@{
            NSImageCompressionFactor: @.72, NSImageFallbackBackgroundColor: PUColor(0x15121b)}];
        assert([bytes writeToFile:jpeg atomically:YES]);
    }
}

// The documentation path runs before the sampler, menu item and test
// workloads exist. Only the test executable links these fixed examples.
@interface PUDemoIdentity : NSObject
@property(nonatomic) NSString *name, *appName, *bundleID;
@end
@implementation PUDemoIdentity
@end

@interface PUTrafficSample (Test)
- (instancetype)initWithData:(NSData *)data;
@end

static void testEmptyNetworkData(void) {
    // Foundation can return NULL or a non-null pointer for a zero-byte buffer.
    for (NSData *data in @[[NSData data], [NSMutableData data]]) {
        PUTrafficSample *sample = [[NSClassFromString(@"PUTrafficSample") alloc] initWithData:data];
        assert(sample && !sample.count);
        assert(sample.rows == data.bytes && !blood_last_trap_code());
        pulse_Traffic rate = [sample ratesFor:(pulse_Process){.pid = 42, .start = 11}];
        assert(rate.down < 0 && rate.up < 0 && !blood_last_trap_code());
    }
    PUPortSample *ports = [[NSClassFromString(@"PUPortSample") alloc] initWithRows:NULL count:0];
    assert(ports && !ports.checked && !ports.ports.count && !blood_last_trap_code());
    PUTrafficReader *reader = [NSClassFromString(@"PUTrafficReader") new];
    assert(![reader read:NULL count:0 wall:1 seconds:1] && !blood_last_trap_code());
    puts("PASS  Empty port and traffic buffers preserve unavailable rates");
}

static PUTrafficSample *demoTraffic(pulse_Sample s) {
    pulse_Traffic rates[] = {
        {.pid = 727, .start = 1, .down = s.down * .52, .up = s.up * .01},
        {.pid = 731, .start = 1, .down = s.down * .20, .up = s.up * .09},
        {.pid = 805, .start = 1, .down = s.down * .12, .up = s.up * .60},
        {.pid = 914, .start = 1, .down = s.down * .08, .up = s.up * .20},
        {.pid = 960, .start = 1, .down = s.down * .05, .up = s.up * .09},
        {.pid = 971, .start = 1, .down = s.down * .02, .up = s.up * .01}
    };
    return [[NSClassFromString(@"PUTrafficSample") alloc] initWithData:[NSData dataWithBytes:rates length:sizeof(rates)]];
}

static PUProcess *demoProcess(pulse_Process row) {
    PUDemoIdentity *label = [PUDemoIdentity new];
    switch (row.pid) {
        case 727: case 731:
            label.name = row.pid == 727 ? @"Safari Helper" : @"Safari";
            label.appName = @"Safari";
            label.bundleID = @"com.apple.Safari";
            break;
        case 805: label.name = @"Xcode"; label.bundleID = @"com.apple.dt.Xcode"; break;
        case 914: label.name = @"Mail"; label.bundleID = @"com.apple.mail"; break;
        case 960: case 971: label.name = @"curl"; break;
        default: return nil;
    }
    return [[NSClassFromString(@"PUProcess") alloc] initWithUsage:row identity:label agent:nil];
}

static Class demoFrameClass(void) {
    static Class cls;
    if (cls) return cls;
    cls = testSubclass(@"PUFrame", "PUDemoFrame");
    overrideMethod(cls, "visible", ^NSUInteger(id self) { (void)self; return 412; });
    overrideMethod(cls, "total", ^NSUInteger(id self) { (void)self; return 531; });
    overrideMethod(cls, "agents", ^NSUInteger(id self) { (void)self; return 1; });
    overrideMethod(cls, "attributedCPU", ^double(PUFrame *f) { return f.sample.cpu * .955; });
    overrideMethod(cls, "processMatching:", ^PUProcess *(id self, pulse_Process row) {
        (void)self;
        return demoProcess(row);
    });
    objc_registerClassPair(cls);
    return cls;
}

static PUFrame *demoFrameOfClass(Class cls, pulse_Sample sample) {
    PUFrame *frame = [[cls alloc] initWithSample:sample];
    [frame setTraffic:demoTraffic(sample)];
    NSArray *names = @[@"swift-frontend", @"Xcode", @"Safari", @"Simulator", @"clang", @"Preview",
                       @"Codex", @"Terminal", @"Finder", @"TextEdit"];
    NSArray *bundles = @[@"", @"com.apple.dt.Xcode", @"com.apple.Safari", @"com.apple.iphonesimulator",
                         @"", @"com.apple.Preview", @"", @"com.apple.Terminal", @"com.apple.finder", @"com.apple.TextEdit"];
    const uint32_t pids[] = {4052, 805, 731, 3091, 4068, 2854, 3218, 798, 519, 1832};
    const double cpu[] = {38.2, 14.6, 8.3, 5.2, 3.9, 2.4, 1.8, 1.3, .9, .7};
    const int mib[] = {1820, 2690, 1350, 850, 426, 241, 136, 92, 116, 35};
    NSMutableArray *rows = [NSMutableArray array];
    for (NSUInteger i = 0; i < names.count; i++) {
        PUDemoIdentity *label = [PUDemoIdentity new];
        label.name = names[i];
        label.bundleID = bundles[i];
        BOOL agent = i == 0 || i == 4 || i == 6;
        pulse_Process row = {.pid = pids[i], .start = pids[i], .memory = (uint64_t)mib[i] * 1048576,
            .cpu = cpu[i] * sample.cpu / 88, .agent = agent ? pids[6] : 0, .parent_index = UINT32_MAX};
        [rows addObject:[[NSClassFromString(@"PURecord") alloc] initWithRow:row identity:label]];
    }
    [frame setRecords:rows agents:@{@(pids[6]): @"Codex"}];
    return frame;
}

static PUFrame *demoFrame(pulse_Sample sample) {
    return demoFrameOfClass(demoFrameClass(), sample);
}

static void captureDemo(void) {
    PUTimeline *timeline = [NSClassFromString(@"PUTimeline") new];
    const uint8_t load[] = {
        13, 16, 11, 12, 14, 21, 17, 26, 19, 14, 11, 18, 15, 17, 28, 41, 52, 33, 38, 22,
        17, 13, 16, 14, 11, 21, 16, 23, 18, 22, 38, 62, 49, 56, 70, 65, 88, 74, 81, 65,
        48, 37, 45, 28, 19, 15, 24, 18, 15, 19, 14, 12, 31, 39, 23, 16, 19, 15, 12, 16, 14
    };
    NSDate *base = [NSCalendar.currentCalendar dateBySettingHour:10 minute:41 second:0
        ofDate:[NSDate dateWithTimeIntervalSince1970:1700000000] options:0];
    for (NSUInteger i = 0; i < sizeof(load); i++) {
        pulse_Sample s = {.time = 100 + i, .wall = base.timeIntervalSince1970 + i, .cpu = load[i],
            .memory = (12.2 + i * .018 + .035 * load[i] + .10 * sin(i)) * 1073741824.,
            .gpu = 7 + 2 * cos(i * .6) + .42 * load[(i + 2) % sizeof(load)],
            .down = 120000 + 4400000 * exp(-pow(((double)i - 13) / 2., 2)) +
                2300000 * exp(-pow(((double)i - 36) / 5., 2)), .up = 4700 * load[i]};
        [timeline.live append:demoFrame(s)];
    }
    [timeline selectPeak];
    assert(timeline.locked && timeline.frame.sample.cpu == 88);
    PUDashboard *view = [[NSClassFromString(@"PUDashboard") alloc] initWithTimeline:timeline];
    [view setFrameSize:[view sizeForAvailableHeight:900]];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:view.bounds styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    window.contentView = view;
    [view refresh:NO];
    capture(view, @"pulse");
    [button(view, @"Network") performClick:nil];
    [view setFrameSize:[view sizeForAvailableHeight:650]];
    capture(view, @"traffic");
}

static void testScaleTransition(void) {
    PUTimeline *timeline = [NSClassFromString(@"PUTimeline") new];
    PUChart *chart = [[NSClassFromString(@"PUChart") alloc] initWithFrame:NSMakeRect(0, 0, 428, 168)];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:chart.bounds styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    window.contentView = chart;
    chart.timeline = timeline;
    [timeline.live append:frame(1, 28)];
    [timeline.live append:frame(2, 24)];
    [chart refresh:NO];
    [timeline.live append:frame(3, 57)];
    [chart refresh:YES];
    NSView *clip = chart.subviews.firstObject;
    CALayer *wave = clip.subviews.firstObject.layer;
    CALayer *tip = chart.subviews.lastObject.layer;
    assert(clip.isFlipped == chart.isFlipped && clip.subviews.firstObject.isFlipped == clip.isFlipped);
    CABasicAnimation *scale = (id)[wave animationForKey:@"transform.scale.y"];
    CAKeyframeAnimation *pan = (id)[wave animationForKey:@"transform.translation.x"];
    CAKeyframeAnimation *dot = (id)[tip animationForKey:@"position.y"];
    assert([scale.fromValue doubleValue] == 2 && pan.values.count == 3 && dot.values.count == 3);
    // Both layers hold the same sample while the ceiling changes from 30% to 60%.
    assert([pan.values[0] isEqual:pan.values[1]] && [pan.keyTimes isEqual:dot.keyTimes]);
    assert(fabs(scale.duration - dot.duration * dot.keyTimes[1].doubleValue) < .001);
    double shift = [dot.values[1] doubleValue] - [dot.values[0] doubleValue];
    assert(fabs(shift - chart.plot.size.height * (24./30 - 24./60)) < 1);
    [timeline selectPeak];
    [chart refresh:NO];
    assert(![tip animationForKey:@"position.y"] && ![wave animationForKey:@"transform.translation.x"]);
    puts("PASS  Live dot stays on the prior sample during rescale and stops in history");
}

static void testDenseChart(void) {
    // Alternate steep values at subpixel spacing to stress the stroke renderer.
    // This fixture never enters the live sampler or the saved example images.
    PUTimeline *timeline = [NSClassFromString(@"PUTimeline") new];
    timeline.range = 900;
    for (int i = 0; i <= 900; i++) {
        double v = i % 2 ? 80 + i % 20 : i % 17;
        pulse_Sample s = {.time = i, .wall = 1000000 + i, .cpu = v, .memory = (30 + v / 4) * 1073741824.,
                          .gpu = i % 7 ? 100 - v : -1, .down = v * 50, .up = v};
        [timeline.live append:[[NSClassFromString(@"PUFrame") alloc] initWithSample:s]];
    }
    PUDashboard *view = [[NSClassFromString(@"PUDashboard") alloc] initWithTimeline:timeline];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:view.bounds styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    window.contentView = view;
    NSBitmapImageRep *bitmap = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    double start = NSProcessInfo.processInfo.systemUptime;
    for (PUMetric i = PUCPU; i < PUMetricCount; i++) {
        timeline.metric = i;
        [view refresh:NO];
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:bitmap];
        assert(timeline.peak < timeline.history.count);
    }
    double elapsed = NSProcessInfo.processInfo.systemUptime - start;
    printf("PASS  Four dense 15-minute charts in %.0f ms\n", elapsed * 1000);
    assert(elapsed < 3);
}

static PUButton *button(NSView *view, NSString *label) {
    for (NSView *child in view.subviews) {
        if ([child isKindOfClass:NSClassFromString(@"PUButton")] && [child.accessibilityLabel isEqual:label])
            return (PUButton *)child;
    }
    fprintf(stderr, "Missing control: %s\n", label.UTF8String);
    abort();
}

static NSEvent *pointer(PUChart *chart, NSEventType type, double time) {
    PUTimeline *timeline = chart.timeline;
    double t = (time - timeline.start) / (timeline.end - timeline.start);
    NSPoint point = NSMakePoint(NSMinX(chart.plot) + t * chart.plot.size.width, NSMidY(chart.plot));
    return [NSEvent mouseEventWithType:type location:[chart convertPoint:point toView:nil]
        modifierFlags:0 timestamp:0 windowNumber:chart.window.windowNumber context:nil
        eventNumber:0 clickCount:1 pressure:0];
}

static void press(NSWindow *window, unsigned short key) {
    [window sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:0 timestamp:0 windowNumber:window.windowNumber context:nil
        characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:key]];
}

static PUButton *visibleStop(NSView *view) {
    if (view.hidden) return nil;
    if ([view isKindOfClass:NSClassFromString(@"PUButton")] && [((PUButton *)view).title isEqual:@"Stop"])
        return (PUButton *)view;
    for (NSView *child in view.subviews) {
        PUButton *match = visibleStop(child);
        if (match) return match;
    }
    return nil;
}

static PUProcessTable *processTable(PUDashboard *view) {
    for (NSView *child in view.subviews) {
        if (![child isKindOfClass:NSScrollView.class]) continue;
        id document = [(NSScrollView *)child documentView];
        if ([document isKindOfClass:NSClassFromString(@"PUProcessTable")]) return document;
    }
    abort();
}

static NSEvent *rowEvent(PUProcessTable *table, NSInteger row, NSEventType type) {
    NSPoint location = [table convertPoint:NSMakePoint(85, NSMidY([table rectOfRow:row])) toView:nil];
    return [NSEvent mouseEventWithType:type location:location modifierFlags:0
        timestamp:0 windowNumber:table.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:0];
}

static void clickRow(PUProcessTable *table, NSInteger row) {
    [table mouseDown:rowEvent(table, row, NSEventTypeLeftMouseDown)];
    [table mouseUp:rowEvent(table, row, NSEventTypeLeftMouseUp)];
}

static NSSearchField *searchField(PUDashboard *view) {
    for (NSView *child in view.subviews)
        if ([child isKindOfClass:NSSearchField.class]) return (NSSearchField *)child;
    abort();
}

static void filterRows(PUDashboard *view, NSString *term) {
    NSSearchField *search = searchField(view);
    search.stringValue = term;
    [search.delegate controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:search]];
}

static void testControls(void) {
    // Drop temporary objects before the first action. The dashboard owns the
    // controls, and their target must not keep the dashboard alive.
    __weak PUDashboard *released;
    @autoreleasepool {
        PUDashboard *view;
        @autoreleasepool {
            view = [[NSClassFromString(@"PUDashboard") alloc] initWithTimeline:[NSClassFromString(@"PUTimeline") new]];
            released = view;
        }
        for (PUMetric i = PUCPU; i < PUMetricCount; i++) {
            PUButton *tile = button(view, PULabel(i));
            assert([tile isKindOfClass:NSClassFromString(@"PUMetricButton")] && tile.tag == i);
            assert(tile.target == view && [view respondsToSelector:tile.action]);
            assert([tile.accessibilityValue isEqual:@"—"] && tile.accessibilityHelp.length);
        }
        PUButton *live = button(view, @"Live");
        assert([live.symbol isEqual:@"circle.fill"] && !live.bordered && live.isFlipped);
        NSEvent *event = [NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSZeroPoint
            modifierFlags:0 timestamp:0 windowNumber:0 context:nil eventNumber:0 trackingNumber:1 userData:NULL];
        [live mouseEntered:event];
        assert(live.hovered && !live.selected);
        [live mouseExited:event];
        assert(!live.hovered);
        [live updateTrackingAreas];
        NSUInteger count = live.trackingAreas.count;
        [live updateTrackingAreas];
        assert(count && count == live.trackingAreas.count && !blood_last_trap_code());
        for (NSNumber *minutes in @[@5, @15, @1]) {
            NSString *label = [NSString stringWithFormat:@"Show up to %@ min", minutes];
            PUButton *range = button(view, label);
            [range performClick:nil];
            assert(range.selected && view.timeline.range == minutes.doubleValue * 60);
        }
        [view.timeline.live append:frame(1, 25)];
        [view refresh:YES];
        assert([button(view, @"CPU").accessibilityValue isEqual:@"25%"]);
        [button(view, @"Network") performClick:nil];
        [button(view, @"Open ports") performClick:nil];
        filterRows(view, @"tcp :443");
        [button(view, @"TCP listeners") performClick:nil];
        [view.timeline.live append:frame(2, 45)];
        [view refresh:YES];
        assert([searchField(view).stringValue isEqual:@"tcp :443"]);
        PUButton *port = button(view, @"Sort by port number");
        assert([port.accessibilityValue isEqual:@"Ascending"]);
        [port performClick:nil];
        [button(view, @"GPU") performClick:nil];
        assert(!searchField(view).stringValue.length);
        [button(view, @"Network") performClick:nil];
        assert(button(view, @"TCP listeners").selected && !port.hidden);
        assert([port.accessibilityValue isEqual:@"Descending"]);
        assert([button(view, @"CPU").accessibilityValue isEqual:@"45%"]);
        assert(!blood_last_trap_code());
    }
    assert(!released);
    puts("PASS  Dashboard control lifetime, range tags, empty values, port filters and accessible sort order");
}

static void testPeakRefresh(void) {
    PUTimeline *timeline = [NSClassFromString(@"PUTimeline") new];
    PUDashboard *view = [[NSClassFromString(@"PUDashboard") alloc] initWithTimeline:timeline];
    PUButton *peak = button(view, @"Inspect the highest visible sample");
    assert(!peak.enabled && [peak.title isEqual:@"No peak"]);
    [timeline.live append:frame(1, 25)];
    [view refresh:YES];
    assert(peak.enabled && [peak.title isEqual:@"Peak 25%"]);
    NSString *help = peak.accessibilityHelp;
    [timeline.live append:frame(2, 20)];
    [view refresh:YES];
    assert([peak.accessibilityHelp isEqual:help]);
    // The value stays the same when the earlier peak moves out of view.
    [timeline.live append:frame(70, 25)];
    [view refresh:YES];
    assert([peak.title isEqual:@"Peak 25%"] && ![peak.accessibilityHelp isEqual:help]);
    [button(view, @"GPU") performClick:nil];
    assert(!peak.enabled && [peak.title isEqual:@"No peak"]);
    [button(view, @"CPU") performClick:nil];
    assert(peak.enabled && [peak.title isEqual:@"Peak 25%"]);
    [timeline.live append:frame(71, 33)];
    [view refresh:YES];
    assert([peak.title isEqual:@"Peak 33%"] && !blood_last_trap_code());
    puts("PASS  Peak value, timestamp, expiry and missing metrics");
}

static void testTrafficGroups(void) {
    PUTimeline *timeline = [NSClassFromString(@"PUTimeline") new];
    PUFrame *sample = demoFrame((pulse_Sample){
        .time = 10, .wall = 1000000, .cpu = 20, .down = 1000, .up = 500});
    [timeline.live append:sample];
    [timeline selectPeak];
    PUDashboard *view = [[NSClassFromString(@"PUDashboard") alloc] initWithTimeline:timeline];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:view.bounds styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    window.contentView = view;
    [button(view, @"Network") performClick:nil];
    PUProcessTable *table = processTable(view);
    assert(table.numberOfRows == 5 && !visibleStop(view));
    filterRows(view, @"curl");
    assert(table.numberOfRows == 2); // Identical names alone do not form an app.
    filterRows(view, @"727");
    assert(table.numberOfRows == 1);
    NSString *label = [table viewAtColumn:0 row:0 makeIfNecessary:YES].accessibilityLabel;
    assert([label isEqual:@"Safari  ·  2 tasks  ·  Down 720 B/s  ·  Up 50 B/s"]);
    clickRow(table, 0);
    assert(button(view, @"Traffic by process").selected && table.numberOfRows == 2);
    assert(timeline.frame == sample && !visibleStop(view));
    assert([[table viewAtColumn:0 row:0 makeIfNecessary:YES].accessibilityLabel containsString:@"PID 727"]);
    filterRows(view, @"");
    assert(table.numberOfRows == 6);
    puts("PASS  Network app totals, helper search, ungrouped tools and member processes");
}

static void testDetailLifetime(void) {
    PUProcessTable *table = [[NSClassFromString(@"PUProcessTable") alloc] initWithFrame:NSMakeRect(0, 0, 430, 165)];
    // The first refresh can precede both the first sample and the first search.
    for (PUScope scope = PUDocker; scope < PUScopeCount; scope++) {
        [table showFrame:nil scope:scope sortBy:PUCPU ascending:NO live:YES animated:NO];
        assert(!table.numberOfRows && !blood_last_trap_code());
        [table showFrame:frame(1, 0) scope:scope sortBy:PUCPU ascending:YES live:NO animated:YES];
        assert(!table.numberOfRows && !blood_last_trap_code());
    }
    @autoreleasepool {
        PUFrame *f = demoFrame((pulse_Sample){.time = 10, .down = 1000, .up = 500});
        [table showFrame:f scope:PUTrafficApps sortBy:PUNetwork ascending:NO live:NO animated:NO];
    }
    assert(table.numberOfRows == 5);
    NSView *first = [table viewAtColumn:0 row:0 makeIfNecessary:YES];
    assert([first.accessibilityLabel isEqual:@"Safari  ·  2 tasks  ·  Down 720 B/s  ·  Up 50 B/s"]);
    [table showFrame:nil scope:PUTrafficApps sortBy:PUNetwork ascending:NO live:YES animated:YES];
    assert(!table.numberOfRows && !blood_last_trap_code());
    puts("PASS  Empty detail lists and ownership across autorelease pools");
}

static void testContainerOrder(void) {
    // Controlled guest counters. These rows never enter the sampler.
    NSMutableArray *boxes = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        NSMutableDictionary *stats = [@{@"name": @[@"small", @"large", @"missing"][i],
            @"id": [NSString stringWithFormat:@"%064d", i],
            @"cpu_stats": @{@"cpu_usage": @{@"total_usage": @0}, @"system_cpu_usage": @100, @"online_cpus": @2}} mutableCopy];
        PUContainer *base = container(stats, nil);
        if (i < 2) {
            stats[@"cpu_stats"] = @{@"cpu_usage": @{@"total_usage": @(40 - i * 10)}, @"system_cpu_usage": @200, @"online_cpus": @2};
            stats[@"memory_stats"] = @{@"usage": @((i + 1) * 1048576)};
        }
        [boxes addObject:container(stats, base)];
    }
    PUFrame *f = frame(2, 1);
    [f setDocker:[[NSClassFromString(@"PUDockerSample") alloc] initWithRows:boxes listed:3]];
    PUProcessTable *table = [[NSClassFromString(@"PUProcessTable") alloc] initWithFrame:NSMakeRect(0, 0, 430, 165)];
    for (int key = 0; key < 4; key++) {
        BOOL memory = key >= 2, ascending = key % 2;
        [table showFrame:f scope:PUDocker sortBy:memory ? PUMemory : PUCPU ascending:ascending live:YES animated:NO];
        NSString *first = memory == ascending ? @"small" : @"large";
        assert([[table viewAtColumn:0 row:0 makeIfNecessary:YES].accessibilityLabel hasPrefix:first]);
        assert([[table viewAtColumn:0 row:2 makeIfNecessary:YES].accessibilityLabel hasPrefix:@"missing"]);
    }
    [table showFrame:nil scope:PUDocker sortBy:PUMemory ascending:YES live:YES animated:YES];
    assert(!table.numberOfRows);
    [table showFrame:f scope:PUDocker sortBy:PUMemory ascending:YES live:YES animated:YES];
    assert(table.numberOfRows == 3 && !visibleStop(table));
    puts("PASS  Container sort directions, missing values last and live row count changes");
}

static NSArray<PUProcess *> *rankedProcesses(PUFrame *frame, PUScope scope, BOOL memory, BOOL ascending) {
    pulse_Order order = {.scope = scope, .memory = memory, .ascending = ascending};
    PUProcessList *list = [[NSClassFromString(@"PUProcessList") alloc] initWithFrame:frame order:order filter:nil];
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:list.count];
    for (NSUInteger i = 0; i < list.count; i++) [rows addObject:[list processAtRow:i]];
    return rows;
}

static void testProcessList(void) {
    __block NSUInteger reads = 0;
    Class cls = testSubclass(@"PUFrame", "PUCountedFrame");
    SEL at = @selector(processAt:);
    PUProcess *(*original)(id, SEL, NSUInteger) = (void *)class_getMethodImplementation(class_getSuperclass(cls), at);
    overrideMethod(cls, "processAt:", ^PUProcess *(id self, NSUInteger i) {
        reads++;
        return original(self, at, i);
    });
    objc_registerClassPair(cls);
    PUFrame *frame = [cls new];
    NSMutableArray *records = [NSMutableArray array];
    NSArray *names = @[@"Parent", @"agent-binary", @"Étude", @"Other"];
    for (uint32_t i = 0; i < names.count; i++) {
        PUDemoIdentity *label = [PUDemoIdentity new];
        label.name = names[i];
        pulse_Process row = {.pid = 100 + i, .start = 10 + i, .cpu = 5 + i,
            .agent = (i == 1 || i == 2) ? 101 : 0, .parent_index = i == 1 || i == 2 ? i - 1 : UINT32_MAX};
        [records addObject:[[NSClassFromString(@"PURecord") alloc] initWithRow:row identity:label]];
    }
    [frame setRecords:records agents:@{@101: @"Codex"}];
    pulse_Order order = {.scope = PUTree};
    PUProcessList *tree = [[NSClassFromString(@"PUProcessList") alloc] initWithFrame:frame order:order filter:@"étu"];
    assert(tree.count == 3 && tree.maximum == 7 && [tree depthAtRow:2] == 2);
    assert(!reads && ![tree processAtRow:3]);
    PUProcess *leaf = [tree processAtRow:2];
    assert(reads == 2 && leaf.usage.pid == 102 && [leaf.parent.name isEqual:@"Codex"]);
    assert([tree processAtRow:0].usage.pid == 100 && [tree processAtRow:1].usage.pid == 101);
    order.scope = PUAgents;
    PUProcessList *agents = [[NSClassFromString(@"PUProcessList") alloc] initWithFrame:frame order:order filter:@"codex"];
    assert(agents.count == 2 && [agents processAtRow:0].usage.pid == 102 && ![agents depthAtRow:0]);
    assert(![[[NSClassFromString(@"PUProcessList") alloc] initWithFrame:frame order:order filter:@"Other"] count]);
    order.scope = PUAll;
    PUProcessList *pid = [[NSClassFromString(@"PUProcessList") alloc] initWithFrame:frame order:order filter:@"03"];
    assert(pid.count == 1 && [pid processAtRow:0].usage.pid == 103 && ![pid processAtRow:0].parent);
    puts("PASS  Lazy rows, tree depth, localized names, agent labels and PID search");
}

static void testSorting(PUDashboard *view, PUFrame *frame) {
    PUProcessTable *table = processTable(view);
    assert(table && (NSUInteger)table.numberOfRows == frame.visible);
    PUButton *cpu = button(view, @"Sort by share of the entire CPU");
    PUButton *memory = button(view, @"Sort by physical footprint");
    int click = 0;
    for (PUButton *header in @[cpu, cpu, memory, memory, cpu]) {
        [header performClick:nil];
        BOOL ascending = click == 0 || click == 3;
        click++;
        assert([header.title hasSuffix:ascending ? @"↑" : @"↓"]);
        assert(view.timeline.frame == frame);
        NSArray<PUProcess *> *rows = rankedProcesses(frame, PUAll, header == memory, ascending);
        double previous = ascending ? 0 : DBL_MAX;
        BOOL missing = NO;
        for (PUProcess *p in rows) {
            double value = header == memory ? p.usage.memory : p.usage.cpu;
            if (value < 0) { missing = YES; continue; }
            assert(!missing && (ascending ? value >= previous : value <= previous));
            previous = value;
        }
        if (rows.count) {
            NSView *cell = [table viewAtColumn:0 row:0 makeIfNecessary:YES];
            assert(([cell.accessibilityLabel containsString:[NSString stringWithFormat:@"PID %u", rows.firstObject.usage.pid]]));
        }
    }
    assert([cpu.title isEqual:@"CPU ↓"]);
    [table scrollRowToVisible:table.numberOfRows - 1];
    NSString *testName = nil;
    for (PUProcess *p in rankedProcesses(frame, PUAll, NO, NO)) {
        if (p.usage.pid == (uint32_t)getpid()) { testName = p.name; break; }
    }
    assert(testName.length);
    filterRows(view, testName);
    assert(table.numberOfRows > 0 && table.enclosingScrollView.contentView.bounds.origin.y == 0);
    assert([[table viewAtColumn:0 row:0 makeIfNecessary:YES].accessibilityLabel containsString:testName]);
    filterRows(view, @"");
    assert((NSUInteger)table.numberOfRows == frame.visible);
    printf("PASS  CPU and memory headers, both directions, %lu visible processes\n", frame.visible);
}

static void testCores(PUDashboard *view, PUFrame *sample, BOOL images) {
    [button(view, @"Show CPU cores") performClick:nil];
    PUCoreView *detail = nil;
    for (NSView *child in view.subviews) {
        if (![child isKindOfClass:NSScrollView.class] || child.hidden) continue;
        id doc = [(NSScrollView *)child documentView];
        if ([doc isKindOfClass:NSClassFromString(@"PUCoreView")]) detail = doc;
    }
    assert(detail && view.timeline.frame == sample);
    assert(sample.coreCount == NSProcessInfo.processInfo.processorCount);
    assert(sample.cpuTotal.busy == sample.sample.cpu);
    assert(fabs(sample.cpuTotal.user + sample.cpuTotal.system - sample.sample.cpu) < .001);
    assert([sample coreAt:sample.coreCount].busy < 0);
    assert([detail.accessibilityValue containsString:PUShare(sample.cpuTotal.user)]);
    if (images) capture(view, @"cores");
    PUButton *tile = (PUButton *)detail.subviews.firstObject;
    assert(tile && detail.selectedCore == NSNotFound);
    [tile performClick:nil];
    assert(detail.selectedCore == 0 && tile.selected && view.timeline.frame == sample);
    assert([detail.accessibilityValue containsString:PUShare([sample coreAt:0].user)]);
    if (images) capture(view, @"core");
    [tile performClick:nil];
    assert(detail.selectedCore == NSNotFound && !tile.selected);
    [button(view, @"GPU") performClick:nil];
    assert(view.timeline.frame == sample && ![button(view, @"Show process list") isHidden]);
    [button(view, @"CPU") performClick:nil];
    [button(view, @"Show process list") performClick:nil];
    assert(view.timeline.frame == sample && detail.enclosingScrollView.hidden);
    printf("PASS  User, system and %lu core histories at the selected sample\n", sample.coreCount);
}

@interface PUDashboard (InspectorTests)
- (void)inspectProcess:(PUProcess *)process;
@end

static PUProcessView *visibleInspector(PUDashboard *view) {
    for (NSView *child in view.subviews) {
        if (![child isKindOfClass:NSScrollView.class] || child.hidden) continue;
        id doc = [(NSScrollView *)child documentView];
        if ([doc isKindOfClass:NSClassFromString(@"PUProcessView")]) return doc;
    }
    abort();
}

static PUProcessView *inspectProcess(PUDashboard *view, PUProcess *p) {
    [view inspectProcess:p];
    return visibleInspector(view);
}

static void testLiveRows(void) {
    PUTimeline *timeline = [NSClassFromString(@"PUTimeline") new];
    PUFrame *sample = demoFrame((pulse_Sample){.time = 10, .cpu = 88});
    [timeline.live append:sample];
    PUDashboard *view = [[NSClassFromString(@"PUDashboard") alloc] initWithTimeline:timeline];
    [view setFrameSize:[view sizeForAvailableHeight:650]];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:view.bounds styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    window.contentView = view;
    [view refresh:NO];
    [view layoutSubtreeIfNeeded];
    PUProcessTable *table = processTable(view);
    NSView *cell = [table viewAtColumn:0 row:0 makeIfNecessary:YES];
    assert([cell.accessibilityLabel containsString:@"PID 4052"]);
    assert([visibleStop(cell).accessibilityLabel isEqual:@"Stop swift-frontend (PID 4052)"]);
    [table mouseDown:rowEvent(table, 0, NSEventTypeLeftMouseDown)];
    [table showFrame:sample scope:PUAll sortBy:PUCPU ascending:YES live:YES animated:YES];
    assert(cell == [table viewAtColumn:0 row:0 makeIfNecessary:NO]);
    assert([cell.accessibilityLabel containsString:@"PID 1832"]);
    assert([visibleStop(cell).accessibilityLabel isEqual:@"Stop TextEdit (PID 1832)"]);
    [table mouseUp:rowEvent(table, 0, NSEventTypeLeftMouseUp)];
    PUProcessView *detail = visibleInspector(view);
    assert(detail.targetProcess.usage.pid == 4052);
    [button(detail, @"Back to list") performClick:nil];

    [table scrollRowToVisible:9];
    [view layoutSubtreeIfNeeded];
    CGFloat offset = table.visibleRect.origin.y;
    assert(offset > 0);
    [table showFrame:sample scope:PUAll sortBy:PUCPU ascending:YES live:YES animated:YES];
    assert(table.visibleRect.origin.y == offset);
    cell = [table viewAtColumn:0 row:9 makeIfNecessary:YES];
    assert([cell.accessibilityLabel containsString:@"PID 4052"]);
    [table mouseDown:rowEvent(table, 9, NSEventTypeLeftMouseDown)];
    [table mouseUp:rowEvent(table, 8, NSEventTypeLeftMouseUp)];
    assert(!detail.targetProcess);
    assert([cell accessibilityPerformPress]);
    assert(detail.targetProcess.usage.pid == 4052);
    puts("PASS  Live row reuse, scroll position, pressed identity, drag cancellation and accessibility");
}

static void testGPUOwnerLifetime(void) {
    PUGPUUsage *held;
    __weak PUGPUUsage *released;
    NSString *expected;
    @autoreleasepool {
        PUGPUReader *reader = [NSClassFromString(@"PUGPUReader") new];
        PUGPUSample *sample = [reader readWithInterval:1];
        held = sample.owners.allValues.firstObject;
        if (!held) return; // Some drivers expose no per-process counters.
        released = held;
        assert(held.name.length);
        expected = [@"Owner " stringByAppendingString:held.name];
        [reader readWithInterval:1];
    }
    assert([[@"Owner " stringByAppendingString:held.name] isEqual:expected]);
    held = nil;
    assert(!released && !blood_last_trap_code());
    puts("PASS  GPU history owns its label independently of the reader");
}

static void testGPU(PUDashboard *view, PUFrame *frame, BOOL images) {
    [button(view, @"GPU") performClick:nil];
    PUProcessTable *table = processTable(view);
    PUButton *gpu = button(view, @"Sort by GPU time per second");
    PUButton *cpu = button(view, @"Sort by share of the entire CPU");
    assert([gpu.title hasSuffix:@"↓"] && view.timeline.frame == frame);
    assert((NSUInteger)table.numberOfRows == frame.graphics.owners.count);
    assert(button(view, @"TCP listeners").hidden && !visibleStop(view));
    NSUInteger active = 0;
    for (PUGPUUsage *usage in frame.graphics.owners.allValues) {
        if (usage.millisecondsPerSecond > 0) active++;
        pulse_Process owner = {.pid = usage.pid, .start = usage.start};
        if (owner.start) assert([frame.graphics timeFor:owner] == usage.millisecondsPerSecond);
        owner.start++;
        assert([frame.graphics timeFor:owner] < 0);
    }
    for (PUButton *header in @[gpu, gpu, cpu, cpu, gpu]) {
        [header performClick:nil];
        BOOL ascending = [header.title hasSuffix:@"↑"];
        double last = ascending ? 0 : DBL_MAX;
        BOOL missing = NO;
        for (NSInteger i = 0; i < table.numberOfRows; i++) {
            NSString *label = [table viewAtColumn:0 row:i makeIfNecessary:YES].accessibilityLabel;
            NSString *field = [label componentsSeparatedByString:@"  ·  "][1];
            PUGPUUsage *row = frame.graphics.owners[@([[field substringFromIndex:4] intValue])];
            assert(row && [label containsString:PUGPUTime(row.millisecondsPerSecond)]);
            pulse_Process owner = [frame usageMatching:(pulse_Process){.pid = row.pid, .start = row.start}];
            double v = header == gpu ? row.millisecondsPerSecond : owner.pid ? owner.cpu : -1;
            if (v < 0) { missing = YES; continue; }
            assert(!missing && (ascending ? v >= last : v <= last));
            last = v;
        }
    }
    [button(view, @"Processes with GPU activity") performClick:nil];
    assert((NSUInteger)table.numberOfRows == active);
    if (images) capture(view, @"gpu-active");
    [button(view, @"All GPU processes") performClick:nil];
    [button(view, @"Show GPU details") performClick:nil];
    PUGPUView *detail = nil;
    for (NSView *child in view.subviews) {
        if (![child isKindOfClass:NSScrollView.class] || child.hidden) continue;
        id doc = [(NSScrollView *)child documentView];
        if ([doc isKindOfClass:NSClassFromString(@"PUGPUView")]) detail = doc;
    }
    assert(detail && view.timeline.frame == frame && frame.graphics.busiest == frame.sample.gpu);
    for (PUGPUDevice *d in frame.graphics.devices) {
        assert([frame.graphics deviceWithID:d.identifier] == d);
        assert([detail.accessibilityValue containsString:d.model]);
        assert([detail.accessibilityValue containsString:PUValue(PUGPU, d.renderer)]);
    }
    if (images) capture(view, @"gpu-detail");
    press(view.window, 53);
    assert(!gpu.hidden && view.timeline.frame == frame && view.timeline.locked);
    [button(view, @"CPU") performClick:nil];
    assert(button(view, @"Top visible processes").selected && !button(view, @"Sort by physical footprint").hidden);
    printf("PASS  GPU devices %lu, GPU owners %lu, activity filter, both orders, PID reuse and hardware history\n",
           frame.graphics.devices.count, frame.graphics.owners.count);
}

static void testProcessView(PUDashboard *view, PUFrame *frame, BOOL images) {
    PUProcess *p = rankedProcesses(frame, PUAll, NO, NO).firstObject;
    assert(p);
    pulse_Process reused = p.usage;
    reused.start++;
    assert(![frame processMatching:reused] && ![frame usageMatching:reused].pid);
    assert(![frame childrenOf:reused].count);
    for (PUProcess *child in [frame childrenOf:p.usage]) {
        assert(child.usage.parent == p.usage.pid && child.usage.start > p.usage.start);
    }
    PUProcessView *detail = inspectProcess(view, p);
    assert(view.timeline.frame == frame && !visibleStop(view));
    assert([detail.accessibilityValue containsString:PUShare(p.usage.cpu)]);
    assert([detail.accessibilityValue containsString:@"visible child processes"]);
    if (images) capture(view, @"process");
    [button(view, @"Network") performClick:nil];
    assert(view.timeline.frame == frame && detail.targetProcess == p && !visibleStop(view));
    assert([detail.accessibilityValue containsString:@"ports"] || [detail.accessibilityValue containsString:@"Port data unavailable"]);
    [button(view, @"CPU") performClick:nil];
    assert(view.timeline.frame == frame && [detail.accessibilityValue containsString:@"visible child processes"]);
    [button(view, @"GPU") performClick:nil];
    assert(view.timeline.frame == frame && [detail.accessibilityValue containsString:@"GPU time"]);
    [button(view, @"CPU") performClick:nil];
    assert([detail.accessibilityValue containsString:@"memory"]);
    [button(detail, @"Back to list") performClick:nil];
    assert(view.timeline.frame == frame && !detail.targetProcess);
    clickRow(processTable(view), 0);
    assert(detail.targetProcess.usage.pid == p.usage.pid && !visibleStop(view));
    [button(detail, @"Back to list") performClick:nil];
    puts("PASS  Process history, stale identities, read-only inspection and return to list");
}

// Optional real workload in a capture run. Find its own busiest interval,
// which need not coincide with the busiest interval on the whole machine.
static void captureWorkload(PUDashboard *view) {
    NSString *name = NSProcessInfo.processInfo.environment[@"PULSE_CAPTURE_PROCESS"];
    if (!name.length) return;
    PUTimeline *timeline = view.timeline;
    PUProcess *task;
    PUFrame *sample;
    BOOL gpu = [NSProcessInfo.processInfo.environment[@"PULSE_CAPTURE_GPU"] boolValue];
    double peak = 0;
    for (NSUInteger i = 0; i < timeline.live.count; i++) @autoreleasepool {
        PUFrame *f = [timeline.live frameAt:i];
        for (PUProcess *p in rankedProcesses(f, PUAll, NO, NO)) {
            if (![p.name isEqual:name]) continue;
            double value = gpu ? [f.graphics timeFor:p.usage] : p.usage.cpu;
            if (value > peak) {
                peak = value;
                task = p;
                sample = f;
            }
        }
    }
    assert(task);
    [timeline inspect:sample.sample.time target:sample.sample.cpu radius:0 lock:YES];
    [view refresh:NO];
    assert(timeline.frame == sample);
    capture(view, @"workload");
    [button(view, @"Top processes with their visible parents") performClick:nil];
    capture(view, @"workload-tree");
    [button(view, @"Top visible processes") performClick:nil];
    if (task.parent) {
        BOOL found = NO;
        for (PUProcess *child in [sample childrenOf:task.parent.usage])
            if (child.usage.pid == task.usage.pid && child.usage.start == task.usage.start) found = YES;
        assert(found);
        PUProcessView *parentView = inspectProcess(view, task.parent);
        capture(view, @"workload-parent");
        [button(parentView, @"Back to list") performClick:nil];
    }
    PUProcessView *detail = inspectProcess(view, task);
    capture(view, @"workload-process");
    if ([sample.graphics timeFor:task.usage] > 0) {
        [button(view, @"GPU") performClick:nil];
        assert([detail.accessibilityValue containsString:PUGPUTime([sample.graphics timeFor:task.usage])]);
        capture(view, @"workload-gpu-process");
        [button(detail, @"Back to list") performClick:nil];
        capture(view, @"workload-gpu");
        [button(view, @"Show GPU details") performClick:nil];
        capture(view, @"workload-gpu-detail");
        [button(view, @"Show process list") performClick:nil];
        [button(view, @"CPU") performClick:nil];
        detail = inspectProcess(view, task);
    }
    [view goLive];
    assert(![timeline.frame processMatching:task.usage] && !visibleStop(view));
    capture(view, @"workload-after");
    [button(detail, @"Back to list") performClick:nil];
    printf("PASS  Measured %s (PID %u) at %s, %.1f%% of this Mac, then verified exit\n",
           name.UTF8String, task.usage.pid, PUClock(sample.sample.wall).UTF8String, task.usage.cpu);
}

static void testMetricLabels(void) {
    _Static_assert(NSTextAlignmentLeft == 0 && NSTextAlignmentCenter == (TARGET_ABI_USES_IOS_VALUES ? 1 : 2) &&
                   NSTextAlignmentRight == (TARGET_ABI_USES_IOS_VALUES ? 2 : 1),
                   "Check the macOS paragraph alignment constants");
    NSArray *symbols = @[@"cpu", @"memorychip", @"square.3.layers.3d", @"arrow.up.arrow.down"];
    for (PUMetric i = PUCPU; i < PUMetricCount; i++) assert([PUSymbolName(i) isEqual:symbols[i]]);
    assert([PUValue(PUCPU, -1) isEqual:@"—"] && [PUValue(PUCPU, .49) isEqual:@"<1%"]);
    assert([PUValue(PUMemory, 1024) isEqual:@"<1 MiB"]);
    assert([PUValue(PUMemory, 1073741824.) isEqual:@"1.0 GiB"]);
    assert([PUValue(PUNetwork, 999) isEqual:@"999 B/s"] && [PUValue(PUNetwork, 1000) isEqual:@"1.0 KB/s"]);
    assert([PUValue(PUNetwork, 10000000) isEqual:@"10 MB/s"]);
    assert([PUShare(.01) isEqual:@"<0.1%"] && [PUGPUTime(100) isEqual:@"100 ms/s"]);
    assert([PUGPUTime(.049) isEqual:@"<0.1 ms/s"] && [PUShare(1.25) isEqual:@"1.2%"]);
    assert(!blood_last_trap_code());
}

static void testHeart(void) {
    PUHeart *heart = [[NSClassFromString(@"PUHeart") alloc] initWithFrame:NSMakeRect(0, 0, 34, 34)];
    heart.wantsLayer = YES;
    [heart updateLayer];
    assert(heart.wantsUpdateLayer && heart.layer.contents);
    [heart beat:1];
    CAKeyframeAnimation *surface = (id)[heart.layer animationForKey:@"contraction"];
    CAKeyframeAnimation *scale = (id)[heart.layer animationForKey:@"beat"];
    assert(surface.values.count == 31 && scale.values.count == 31);
    assert([surface.calculationMode isEqual:kCAAnimationDiscrete]);
    assert(surface.duration == .72 && scale.duration == surface.duration);
    assert(surface.values.firstObject == heart.layer.contents && surface.values.lastObject == heart.layer.contents);
    assert(surface.values[6] != heart.layer.contents && [scale.values[6] doubleValue] == 1.16);
    [heart beat:0];
    assert(!heart.layer.animationKeys.count && heart.layer.contents && !blood_last_trap_code());
    puts("PASS  Native heart layer, keyframe surfaces, scale, duration and zero motion");
}

static void testPanel(Pulse *app, BOOL images) {
    assert(PUHeartImage());
    PUDashboard *view = app.dashboard;
    PUTimeline *timeline = view.timeline;
    assert(timeline.live.count >= 2 && timeline.frame.sample.cpu >= 0);
    NSImage *trace = PUStatusTrace(timeline.live);
    assert(NSEqualSizes(trace.size, NSMakeSize(45, 20)) && trace.representations.count == 1);
    NSImageRep *rep = trace.representations.firstObject;
    assert([rep copy] == rep && rep.hasAlpha);
    [app.item.button performClick:nil];
    assert(app.panel.isVisible);
    [app.panel.contentView layoutSubtreeIfNeeded];
    assert(NSEqualSizes(view.bounds.size, app.panel.contentView.bounds.size));
    assert(app.panel.canBecomeKeyWindow && [view isDescendantOf:app.panel.contentView]);
    Class glass = NSClassFromString(@"NSGlassEffectView");
    if (glass) assert([app.panel.contentView isKindOfClass:glass]);
    else {
        NSVisualEffectView *surface = (id)app.panel.contentView;
        assert([surface isKindOfClass:NSVisualEffectView.class] && surface.material == NSVisualEffectMaterialHUDWindow);
        assert(surface.layer.masksToBounds && surface.layer.cornerRadius == 22);
    }
    if (images) {
        capture(view, @"live");
        capture(app.item.button, @"menubar");
        captureWorkload(view);
    }
    PUFrame *expected = [timeline.live frameAt:timeline.peak];
    [button(view, @"Inspect the highest visible sample") performClick:nil];
    assert(timeline.locked && timeline.frame == expected && !visibleStop(view));
    if (images) capture(view, @"peak");
    testCores(view, expected, images);
    testGPU(view, expected, images);
    testProcessView(view, expected, images);
    testSorting(view, expected);
    [button(view, @"Coding agents and their visible child processes") performClick:nil];
    assert(timeline.frame == expected);
    if (images) capture(view, @"agents");
    [button(view, @"Top processes with their visible parents") performClick:nil];
    assert(timeline.frame == expected);
    NSArray *tree = rankedProcesses(expected, PUTree, NO, NO);
    NSMutableSet *seen = [NSMutableSet set];
    for (PUProcess *p in tree) {
        assert(![seen containsObject:@(p.usage.pid)] && (!p.parent || [seen containsObject:@(p.parent.usage.pid)]));
        [seen addObject:@(p.usage.pid)];
    }
    for (PUProcess *p in rankedProcesses(expected, PUAll, NO, NO)) assert([seen containsObject:@(p.usage.pid)]);
    if (images) capture(view, @"tree");
    PUButton *allPorts = button(view, @"TCP listeners and bound UDP ports");
    PUButton *treeButton = button(view, @"Top processes with their visible parents");
    assert(allPorts.hidden && treeButton.selected);
    [button(view, @"Network") performClick:nil];
    assert(button(view, @"Network traffic").selected && button(view, @"Traffic by app").selected);
    PUProcessTable *table = processTable(view);
    assert((NSUInteger)table.numberOfRows <= expected.traffic.count && allPorts.hidden);
    if (images) capture(view, @"traffic");
    [button(view, @"Traffic by process") performClick:nil];
    assert((NSUInteger)table.numberOfRows == expected.traffic.count);
    for (NSString *label in @[@"Sort by upload rate", @"Sort by download rate"]) {
        PUButton *sort = button(view, label);
        for (int i = 0; i < 2; i++) {
            [sort performClick:nil];
            assert([sort.title hasSuffix:i ? @"↑" : @"↓"]);
            double previous = i ? 0 : DBL_MAX;
            for (NSInteger row = 0; row < table.numberOfRows; row++) {
                NSString *text = [table viewAtColumn:0 row:row makeIfNecessary:YES].accessibilityLabel;
                NSString *field = [text componentsSeparatedByString:@"  ·  "][1];
                unsigned pid = [[field substringFromIndex:4] intValue];
                NSUInteger index = 0;
                while (index < expected.traffic.count && expected.traffic.rows[index].pid != pid) index++;
                assert(index < expected.traffic.count);
                pulse_Traffic rate = expected.traffic.rows[index];
                double value = table.sortUpload ? rate.up : rate.down;
                assert(i ? value >= previous : value <= previous);
                previous = value;
            }
        }
    }
    if (table.numberOfRows) {
        clickRow(table, 0);
        assert(table.enclosingScrollView.hidden && !visibleStop(view));
        if (images) capture(view, @"traffic-detail");
        press(view.window, 53);
        assert(!table.enclosingScrollView.hidden && view.timeline.frame == expected);
    }
    [button(view, @"Open ports") performClick:nil];
    assert(!allPorts.hidden && allPorts.selected && treeButton.hidden);
    PUButton *port = button(view, @"Sort by port number");
    assert(timeline.frame == expected && !visibleStop(view) && [port.title isEqual:@"Port ↑"]);
    NSUInteger tcpCount = 0, udpCount = 0;
    for (PUPort *socket in expected.sockets.ports) {
        if (socket.udp) udpCount++;
        else tcpCount++;
    }
    assert((NSUInteger)table.numberOfRows == tcpCount + udpCount);
    if (images) capture(view, @"ports");
    NSSearchField *search = searchField(view);
    assert([search.placeholderString containsString:@"Port"]);
    assert(NSMinX(search.searchButtonBounds) == 6 && NSMinX(search.searchTextBounds) == 24);
    assert(NSMaxX(search.searchTextBounds) + 2 == NSMinX(search.cancelButtonBounds));
    assert(NSMaxX(search.cancelButtonBounds) + 6 == NSMaxX(search.bounds));
    if (expected.sockets.ports.count) {
        PUPort *sample = expected.sockets.ports.firstObject;
        PUProcess *owner = [expected ownerOfPort:sample];
        NSString *query = [NSString stringWithFormat:@"%@ :%u pid:%u", PUPortType(sample), sample.number, owner.usage.pid];
        // Let AppKit send the change notification through the actual field editor.
        [search selectText:nil];
        NSTextView *editor = (NSTextView *)search.currentEditor;
        assert(editor.isFieldEditor && app.panel.firstResponder == editor);
        [editor insertText:query replacementRange:editor.selectedRange];
        assert([search.stringValue isEqual:query] && table.numberOfRows > 0 && timeline.frame == expected);
        [button(view, sample.udp ? @"TCP listeners" : @"Bound UDP ports") performClick:nil];
        assert(!table.numberOfRows && [search.stringValue isEqual:query]);
        [allPorts performClick:nil];
        assert(table.numberOfRows > 0);
        if (images) capture(view, @"filtered-ports");
        [search selectText:nil];
        [search.currentEditor deleteBackward:nil];
        assert(!search.stringValue.length && (NSUInteger)table.numberOfRows == tcpCount + udpCount);
        assert([app.panel makeFirstResponder:view]);
    }
    for (int direction = 0; direction < 2; direction++) {
        [port performClick:nil];
        assert([port.title isEqual:direction ? @"Port ↑" : @"Port ↓"]);
        NSInteger previous = direction ? 0 : 65536;
        for (NSInteger i = 0; i < table.numberOfRows; i++) {
            NSString *label = [table viewAtColumn:0 row:i makeIfNecessary:YES].accessibilityLabel;
            NSString *field = [label componentsSeparatedByString:@"  ·  "][2];
            NSInteger number = [field componentsSeparatedByString:@" "].lastObject.integerValue;
            assert(number > 0 && (direction ? number >= previous : number <= previous));
            previous = number;
        }
    }
    [button(view, @"TCP listeners") performClick:nil];
    assert((NSUInteger)table.numberOfRows == tcpCount && timeline.frame == expected);
    [button(view, @"Bound UDP ports") performClick:nil];
    assert((NSUInteger)table.numberOfRows == udpCount && timeline.frame == expected);
    [button(view, @"CPU") performClick:nil];
    assert(treeButton.selected && !treeButton.hidden && allPorts.hidden && timeline.frame == expected);
    printf("PASS  %lu process traffic rates, both orders, held sample, port search and TCP/UDP filters\n",
           expected.traffic.count);
    [button(view, @"Local Docker containers") performClick:nil];
    assert(timeline.frame == expected && !visibleStop(view));
    if (images) capture(view, @"docker");
    [button(view, @"Top visible processes") performClick:nil];
    for (PUMetric i = PUMemory; i < PUMetricCount; i++) {
        [button(view, PULabel(i)) performClick:nil];
        assert(timeline.metric == i && timeline.frame == expected);
        if (images) capture(view, PULabel(i).lowercaseString);
    }
    [button(view, @"CPU") performClick:nil];
    [button(view, @"Show up to 5 min") performClick:nil];
    assert(timeline.range == 300 && timeline.frame == expected);
    [button(view, @"Back to live") performClick:nil];
    assert(!timeline.inspecting);
    PUChart *chart = view.chart;
    PUFrame *last = timeline.frame;
    PUFrame *before = [timeline.live frameAt:timeline.live.count - 2];
    NSEvent *hover = pointer(chart, NSEventTypeMouseMoved, before.sample.time);
    [chart mouseMoved:hover];
    assert(!timeline.locked && timeline.frame == before);
    [chart mouseExited:hover];
    assert(!timeline.inspecting);
    [chart mouseDown:pointer(chart, NSEventTypeLeftMouseDown, before.sample.time)];
    assert(timeline.locked && timeline.frame == before);
    [chart mouseDragged:pointer(chart, NSEventTypeLeftMouseDragged, last.sample.time)];
    [chart mouseExited:hover];
    assert(timeline.locked && timeline.frame == last);
    press(app.panel, 123);  // Left
    assert(timeline.frame == before);
    press(app.panel, 49);   // Space
    assert(!timeline.inspecting && app.canRestartForUpdate);
    [button(view, @"Show CPU cores") performClick:nil];
    assert(!timeline.inspecting && !app.canRestartForUpdate);
    [button(view, @"Show process list") performClick:nil];
    PUProcessView *inspected = inspectProcess(view, rankedProcesses(timeline.frame, PUAll, NO, NO).firstObject);
    assert(!timeline.inspecting && inspected.targetProcess && !app.canRestartForUpdate);
    [button(inspected, @"Back to list") performClick:nil];
    assert(app.canRestartForUpdate);
    [view layoutSubtreeIfNeeded];
    PUStopPanel *panel = nil;
    for (NSView *child in view.subviews)
        if ([child isKindOfClass:NSClassFromString(@"PUStopPanel")]) panel = (PUStopPanel *)child;
    assert(panel && panel.hidden);
    PUButton *stop = visibleStop(view);
    if (stop) {
        [stop performClick:nil];
        assert(!panel.hidden && timeline.locked && !app.canRestartForUpdate);
        assert([panel.accessibilityLabel containsString:@"CPU "]);
        if (images) capture(view, @"stop");
        press(app.panel, 53); // Escape
        assert(panel.hidden && !timeline.inspecting);
        assert([button(view, @"Live").symbol isEqual:@"circle.fill"]);
    }
    testProcessActions(panel);
    assert([view sizeForAvailableHeight:900].height == 815);
    assert([view sizeForAvailableHeight:740].height == 716);
    NSSize compact = [view sizeForAvailableHeight:560];
    assert(compact.height <= 560);
    [app.panel setContentSize:compact];
    [view layoutSubtreeIfNeeded];
    assert(view.bounds.size.height == compact.height);
    for (NSView *child in view.subviews) assert(!child.toolTip.length);
    if (images) capture(view, @"compact");
    [button(view, @"Keep Pulse open") performClick:nil];
    assert(view.pinned);
    press(app.panel, 53);
    assert(!app.panel.isVisible);
    [app applicationShouldHandleReopen:NSApp hasVisibleWindows:NO];
    assert(app.panel.isVisible && view.pinned && !timeline.inspecting);
    [button(view, @"Unpin Pulse") performClick:nil];
    [app.item.button performClick:nil];
    assert(!app.panel.isVisible);
    puts("PASS  AppKit status item, peak, filters, metrics, hover, drag, keys, compact panel and pin");
}

static void runPanelTests(BOOL images, void (^tests)(Pulse *)) {
    Pulse *app = testDelegate();
    NSApp.delegate = app;
    // Keep the main dispatch queue free for samples and URL session callbacks.
    [NSTimer scheduledTimerWithTimeInterval:images ? 32 : 2 repeats:NO block:^(NSTimer *timer) {
        (void)timer;
        tests(app);
        [NSApp terminate:nil];
    }];
    [NSApp run];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--demo")) {
            [NSApplication sharedApplication];
            [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
            captureDemo();
            return 0;
        }
        BOOL live = argc == 2 && !strcmp(argv[1], "--live-updates");
        BOOL updates = argc == 2 && !strcmp(argv[1], "--updates");
        NSString *quit = argc == 3 && !strcmp(argv[1], "--update-quit") ? @(argv[2]) : nil;
        if (updates || live || quit) {
            [NSApplication sharedApplication];
            [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
            runPanelTests(NO, ^(Pulse *app) {
                if (live) testLiveUpdates(app);
                else if (updates) testUpdates(app, YES);
                else testHomebrewQuit(app, quit);
            });
            return 0;
        }
        BOOL images = argc > 1 && !strcmp(argv[1], "--capture");
        testRuntimeSignatures();
        testSystemLayouts();
        testTargetIdentity();
        testProcessList();
        testTimeline();
        testSnapshotLifetime();
        testContainers();
        testLocalEngine();
        testSocketLayout();
        testPorts();
        testEmptyNetworkData();
        testTrafficClock();
        testTraffic();
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        testMetricLabels();
        testHeart();
        testGPUOwnerLifetime();
        testDetailLifetime();
        testContainerOrder();
        testControls();
        testPeakRefresh();
        testTrafficGroups();
        testLiveRows();
        testScaleTransition();
        runPanelTests(images, ^(Pulse *app) {
            testPanel(app, images);
            testLogin(app);
            testUpdates(app, images);
            testDenseChart();
            testCancellation(app);
        });
    }
    return 0;
}
