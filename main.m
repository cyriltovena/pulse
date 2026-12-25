#import "Menu.h"
#import "Rows.h"

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "--version")) {
            NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
            if (!version.length) return 1;
            printf("Pulse %s\n", version.UTF8String);
            return 0;
        }
        if (!pulse_register()) return 1;
        if (argc == 2 && !strcmp(argv[1], "--sample")) {
            PUSampler *sampler = [NSClassFromString(@"PUSampler") new];
            [sampler read];
            [NSThread sleepForTimeInterval:1];
            PUFrame *frame = [sampler read];
            pulse_Sample s = frame.sample;
            printf("CPU %s  Memory %s  GPU %s  Network ↓ %s ↑ %s  Processes %lu/%lu\n",
                   PUValue(PUCPU, s.cpu).UTF8String, PUValue(PUMemory, s.memory).UTF8String,
                   PUValue(PUGPU, s.gpu).UTF8String, PUValue(PUNetwork, s.down).UTF8String,
                   PUValue(PUNetwork, s.up).UTF8String, frame.visible, frame.total);
            NSString *ports = frame.sockets.checked || frame.sockets.ports.count ?
                [NSString stringWithFormat:@"%lu", frame.sockets.ports.count] : @"—";
            printf("%lu cores  User %s  System %s  Idle %s  %s ports  %lu processes with network rates\n", NSProcessInfo.processInfo.processorCount,
                   PUShare(frame.cpuTotal.user).UTF8String, PUShare(frame.cpuTotal.system).UTF8String,
                   PUShare(s.cpu < 0 ? -1 : 100 - s.cpu).UTF8String, ports.UTF8String, frame.traffic.count);
            return s.cpu < 0;
        }
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) Pulse *app = [NSClassFromString(@"Pulse") new];
        NSApp.delegate = app;
        [NSApp run];
    }
    return 0;
}
