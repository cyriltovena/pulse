#import "Docker.h"
#import "Monitor.h"
#import <curl/curl.h>
#import <sys/stat.h>

// Limit both the work per sample and the size of any reply from a local socket.
enum { PUDockerLimit = 24, PUMaxReply = 2 * 1024 * 1024 };

static size_t receive(char *bytes, size_t size, size_t count, void *context) {
    NSMutableData *data = (__bridge NSMutableData *)context;
    if (size == 0 || count > (PUMaxReply - data.length) / size) return 0;
    [data appendBytes:bytes length:size * count];
    return size * count;
}

static NSString *localSocket(void) {
    for (NSString *path in @[@"/var/run/docker.sock", @"~/.docker/run/docker.sock", @"~/.orbstack/run/docker.sock"]) {
        NSString *file = path.stringByExpandingTildeInPath;
        struct stat info;
        if (stat(file.fileSystemRepresentation, &info) == 0 && S_ISSOCK(info.st_mode)) return file;
    }
    return nil;
}

@implementation PUContainer {
    pulse_GuestCPU _counters;
}
- (instancetype)initWithReply:(NSData *)body identifier:(NSString *)key previous:(PUContainer *)previous {
    if (!(self = [super init])) return nil;
    pulse_GuestCPU before = [previous.identifier isEqual:key] ? previous->_counters : (pulse_GuestCPU){0};
    // A decoded UTF-8 name never exceeds the bounded JSON reply.
    NSMutableData *name = [NSMutableData dataWithLength:body.length];
    const uint8_t *identifier = (const uint8_t *)key.UTF8String;
    pulse_ContainerStats stats = pulse_container_stats(body.bytes, body.length, identifier,
        [key lengthOfBytesUsingEncoding:NSUTF8StringEncoding], &before, name.mutableBytes, name.length);
    if (!stats.name_len) return nil;
    _identifier = key;
    _name = [[NSString alloc] initWithBytes:name.bytes length:stats.name_len encoding:NSUTF8StringEncoding];
    if (!_name) return nil;
    _counters = stats.counters;
    _cpu = stats.cpu;
    _memory = stats.memory;
    return self;
}
@end

@implementation PUDockerSample
- (instancetype)initWithRows:(NSArray *)rows listed:(NSUInteger)listed {
    if ((self = [super init])) {
        _rows = [rows copy];
        _listed = listed;
    }
    return self;
}
@end

@implementation PUDockerReader {
    CURL *_connection;
    NSArray<NSString *> *_ids;
    NSUInteger _listed;
    NSDictionary<NSString *, PUContainer *> *_previous;
    double _refresh, _retry, _last, _deadline;
}
- (void)dealloc {
    if (_connection) curl_easy_cleanup(_connection);
}

- (NSData *)get:(NSString *)path {
    long remaining = (long)((_deadline - NSProcessInfo.processInfo.systemUptime) * 1000);
    if (remaining <= 0) return nil;
    NSMutableData *body = [NSMutableData data];
    NSString *url = [@"http://localhost/v1.44/" stringByAppendingString:path];
    curl_easy_setopt(_connection, CURLOPT_URL, url.UTF8String);
    curl_easy_setopt(_connection, CURLOPT_TIMEOUT_MS, remaining);
    curl_easy_setopt(_connection, CURLOPT_WRITEDATA, (__bridge void *)body);
    if (curl_easy_perform(_connection) != CURLE_OK) return nil;
    long status = 0;
    curl_easy_getinfo(_connection, CURLINFO_RESPONSE_CODE, &status);
    if (status != 200) return nil;
    return body;
}

- (NSArray<NSString *> *)containerIDs {
    // Drop the list payload immediately. Only opaque IDs enter the cache.
    @autoreleasepool {
        NSData *list = [self get:@"containers/json"];
        if (!list) return nil;
        uint8_t keys[PUDockerLimit][64];
        int64_t listed = pulse_container_ids(list.bytes, list.length, &keys[0][0], sizeof(keys));
        if (listed < 0) return nil;
        _listed = (NSUInteger)listed;
        NSMutableArray *ids = [NSMutableArray array];
        for (NSUInteger i = 0; i < MIN(PUDockerLimit, _listed); i++) {
            [ids addObject:[[NSString alloc] initWithBytes:keys[i] length:64 encoding:NSASCIIStringEncoding]];
        }
        return ids;
    }
}

- (PUDockerSample *)readAt:(double)time {
    if (time < _retry) return nil;
    if (!_connection) {
        _retry = time + 15;
        NSString *socket = localSocket();
        if (!socket) return nil;
        _connection = curl_easy_init();
        if (!_connection) return nil;
        // Never consult a remote Docker context, environment proxy or redirects.
        if (curl_easy_setopt(_connection, CURLOPT_UNIX_SOCKET_PATH, socket.fileSystemRepresentation) != CURLE_OK ||
            curl_easy_setopt(_connection, CURLOPT_PROXY, "") != CURLE_OK) {
            curl_easy_cleanup(_connection);
            _connection = NULL;
            return nil;
        }
        curl_easy_setopt(_connection, CURLOPT_NOSIGNAL, 1L);
        curl_easy_setopt(_connection, CURLOPT_WRITEFUNCTION, receive);
        _retry = 0;
    }
    _deadline = NSProcessInfo.processInfo.systemUptime + .15;
    if (!_ids || time >= _refresh) {
        _ids = [self containerIDs];
        _refresh = time + 5;
        if (!_ids) {
            _retry = time + 15;
            _previous = nil;
            curl_easy_cleanup(_connection);
            _connection = NULL;
            return nil;
        }
    }
    if (time - _last > PUGapSeconds) _previous = nil;
    NSMutableDictionary *next = [NSMutableDictionary dictionary];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *key in _ids) @autoreleasepool {
        NSString *path = [NSString stringWithFormat:@"containers/%@/stats?stream=false&one-shot=true", key];
        NSData *body = [self get:path];
        if (!body) continue;
        PUContainer *row = [[PUContainer alloc] initWithReply:body identifier:key previous:_previous[key]];
        if (!row) continue;
        next[key] = row;
        [rows addObject:row];
    }
    _previous = next;
    _last = time;
    return [[PUDockerSample alloc] initWithRows:rows listed:_listed];
}
@end
