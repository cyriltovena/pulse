#import "Traffic.h"
#import <fcntl.h>
#import <poll.h>
#import <signal.h>
#import <sys/wait.h>
#import <unistd.h>
#import <util.h>

@implementation PUTrafficSample {
    NSData *_data;
}
- (instancetype)initWithData:(NSData *)data {
    if ((self = [super init])) _data = data;
    return self;
}
- (const pulse_Traffic *)rows { return _data.bytes; }
- (NSUInteger)count { return _data.length / sizeof(pulse_Traffic); }
- (pulse_Traffic)ratesFor:(pulse_Process)process {
    const pulse_Traffic *rows = self.rows;
    for (NSUInteger i = 0, n = self.count; i < n; i++) {
        if (rows[i].pid == process.pid && rows[i].start == process.start) return rows[i];
        if (rows[i].pid > process.pid) break;
    }
    return (pulse_Traffic){.down = -1, .up = -1};
}
@end

// A terminal keeps nettop line-buffered. Closing its master also gives the
// child SIGHUP if Pulse exits unexpectedly. A pipe to /dev/null for stdin
// would leave nettop spinning on EOF. Run no shell and inherit no user data.
static pid_t startMonitor(int *terminal, const char *interface) {
    char *args[] = {"/usr/bin/nettop", "-P", "-n", "-x", "-t", (char *)interface,
                    "-s", "1", "-J", "bytes_in,bytes_out", "-L", "0", NULL};
    char *environment[] = {"LANG=C", "TERM=dumb", "PATH=/usr/bin:/bin", NULL};
    long limit = sysconf(_SC_OPEN_MAX);
    if (limit <= 0) return -1;
    pid_t pid = forkpty(terminal, NULL, NULL, NULL);
    if (pid == 0) {
        // Only async-signal-safe calls between fork and exec.
        signal(SIGHUP, SIG_DFL);
        for (int fd = 3; fd < limit; fd++) close(fd);
        execve(args[0], args, environment);
        _exit(127);
    }
    return pid;
}

// nettop emits local HH:mm:ss.ffffff. Match the timestamp to this sample,
// including across midnight, rather than relabelling a buffered old report.
static double timeOffset(const char *line, double wall) {
    unsigned hour, minute, second, micros;
    int end = 0;
    if (sscanf(line, "%2u:%2u:%2u.%6u,%n", &hour, &minute, &second, &micros, &end) != 4 ||
        end != 16 || hour > 23 || minute > 59 || second > 59) return NAN;
    time_t whole = (time_t)wall;
    struct tm local;
    if (!localtime_r(&whole, &local)) return NAN;
    double stamp = hour * 3600 + minute * 60 + second + micros * 1e-6;
    double clock = local.tm_hour * 3600 + local.tm_min * 60 + local.tm_sec + (wall - whole);
    return remainder(stamp - clock, 86400);
}

@implementation PUTrafficReader {
    int _terminal;
    pid_t _pid;
    double _retry, _offset;
    unsigned _staleReports;
    NSData *_previous;
}
- (const char *)interfaceType { return "external"; }
- (void)stop {
    if (_pid <= 0) return;
    close(_terminal);
    pid_t child = _pid;
    _pid = 0;
    _previous = nil;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        while (waitpid(child, NULL, 0) < 0 && errno == EINTR) {}
    });
}
- (void)dealloc { [self stop]; }
- (void)startIfNeeded {
    double now = NSProcessInfo.processInfo.systemUptime;
    if (_pid > 0 || now < _retry) return;
    _retry = now + 15;
    _staleReports = 0;
    _pid = startMonitor(&_terminal, self.interfaceType);
    if (_pid > 0) fcntl(_terminal, F_SETFD, FD_CLOEXEC);
}

- (NSMutableData *)readReport {
    if (_pid <= 0) return nil;
    NSMutableData *report = [NSMutableData data];
    struct pollfd stream = {.fd = _terminal, .events = POLLIN};
    char bytes[4096];
    // The timer and the helper have independent scheduling jitter. Wait on
    // the worker only, then drain a burst until its last complete line.
    while (poll(&stream, 1, report.length ? 3 : 100) > 0) {
        ssize_t size = read(_terminal, bytes, sizeof(bytes));
        if (size <= 0 || report.length + size > 256 * 1024) {
            [self stop];
            return nil;
        }
        [report appendBytes:bytes length:size];
    }
    if (!report.length || ((const char *)report.bytes)[report.length - 1] != '\n') return nil;
    [report appendBytes:"" length:1];
    return report;
}

- (PUTrafficSample *)read:(const pulse_Process *)rows count:(NSUInteger)count
                     wall:(double)wall seconds:(double)seconds {
    NSMutableData *report = [self readReport];
    NSMutableData *current = [NSMutableData data];
    double offset = NAN;
    BOOL header = NO;
    char *rest = report.mutableBytes, *line;
    while (rest && (line = strsep(&rest, "\r\n"))) {
        if (!*line) continue;
        if (!strncmp(line, "time,", 5)) {
            header = !strcmp(line, "time,,bytes_in,bytes_out,");
            current.length = 0;
            offset = NAN;
            continue;
        }
        if (!header || strlen(line) <= 16) continue;
        if (isnan(offset)) offset = timeOffset(line, wall);
        if (!isfinite(offset) || fabs(offset) > .3) continue;
        pulse_NetCounter row;
        if (pulse_net_counter((const uint8_t *)line + 16, strlen(line + 16), rows, count, &row, 1))
            [current appendBytes:&row length:sizeof(row)];
    }
    // Independent one-second timers can drift. Restart at a sample boundary
    // after repeated stale timestamps, never because a valid report is empty.
    if (isfinite(offset) && fabs(offset) > .3) {
        if (++_staleReports == 2) [self stop];
    } else {
        _staleReports = 0;
    }
    if (!current.length) {
        _previous = nil;
        return nil;
    }
    double interval = seconds + offset - _offset;
    if (!seconds || interval <= 0 || interval > 1.5) interval = 0;
    NSUInteger n = current.length / sizeof(pulse_NetCounter);
    NSMutableData *rates = [NSMutableData dataWithLength:n * sizeof(pulse_Traffic)];
    NSUInteger measured = pulse_traffic(_previous.bytes, _previous.length / sizeof(pulse_NetCounter),
        current.mutableBytes, n, interval, rates.mutableBytes, n);
    _offset = offset;
    _previous = current;
    rates.length = measured * sizeof(pulse_Traffic);
    return [[PUTrafficSample alloc] initWithData:rates];
}
@end
