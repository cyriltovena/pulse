#import <sys/un.h>

// Serve a private Unix socket. The production reader must go through libcurl,
// including the HTTP status check, without connecting to the user's engine.
static void replyToDocker(int server, NSString *path, unsigned status, NSString *body) {
    int fd = accept(server, NULL, NULL);
    assert(fd >= 0);
    char request[1024] = {0};
    size_t n = 0;
    while (!strstr(request, "\r\n\r\n")) {
        ssize_t got = read(fd, request + n, sizeof(request) - n - 1);
        assert(got > 0);
        n += got;
    }
    NSString *expected = [NSString stringWithFormat:@"GET /v1.44/%@ HTTP/", path];
    assert(!strncmp(request, expected.UTF8String, expected.length));
    NSString *response = [NSString stringWithFormat:
        @"HTTP/1.1 %u Test\r\nConnection: close\r\nContent-Length: %lu\r\n\r\n%@", status, body.length, body];
    assert(write(fd, response.UTF8String, response.length) == (ssize_t)response.length);
    close(fd);
}

static void testLocalEngine(void) {
    char dir[] = "/tmp/pulse-engine.XXXXXX";
    assert(mkdtemp(dir));
    NSString *path = [NSString stringWithFormat:@"%s/api", dir];
    struct sockaddr_un address = {.sun_family = AF_UNIX, .sun_len = sizeof(address)};
    assert(strlcpy(address.sun_path, path.fileSystemRepresentation, sizeof(address.sun_path)) < sizeof(address.sun_path));
    int server = socket(AF_UNIX, SOCK_STREAM, 0);
    assert(server >= 0 && !bind(server, (struct sockaddr *)&address, sizeof(address)) && !listen(server, 2));
    struct stat info;
    assert(!stat(address.sun_path, &info) && pulse_socket_file((const pulse_FileStatus *)&info));
    Class cls = testSubclass(@"PUDockerReader", "PUTestDocker");
    overrideMethod(cls, "socketPath", ^NSString *(id self) { (void)self; return path; });
    objc_registerClassPair(cls);
    PUDockerReader *reader = [cls new];
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *key = [NSString stringWithFormat:@"%064d", 1];
        NSString *stats = [NSString stringWithFormat:@"containers/%@/stats?stream=false&one-shot=true", key];
        NSString *list = [NSString stringWithFormat:@"[{\"Id\":\"%@\"}]", key];
        NSString *body = [NSString stringWithFormat:
            @"{\"id\":\"%@\",\"name\":\"/demo\",\"memory_stats\":{\"usage\":1024,\"stats\":{\"inactive_file\":24}}}", key];
        replyToDocker(server, @"containers/json", 200, list);
        replyToDocker(server, stats, 200, body);
        replyToDocker(server, stats, 404, body);
        replyToDocker(server, @"containers/json", 503, list);
        replyToDocker(server, @"containers/json", 200, @"[]");
    });
    PUDockerSample *first = [reader readAt:10];
    assert(first.listed == 1 && [first.rows.firstObject.name isEqual:@"demo"] && first.rows.firstObject.memory == 1000);
    PUDockerSample *missing = [reader readAt:11];
    assert(missing.listed == 1 && !missing.rows.count && first.rows.count == 1);
    assert(![reader readAt:15] && ![reader readAt:29]);
    PUDockerSample *empty = [reader readAt:30];
    assert(empty && !empty.listed && !empty.rows.count);
    assert(!dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)));
    close(server);
    assert(!unlink(address.sun_path) && !rmdir(dir));
    NSMutableData *full = [NSMutableData dataWithLength:2 * 1024 * 1024 - 1];
    const uint8_t bytes[] = "ok";
    assert(pu_receive(bytes, 2, SIZE_MAX, PURef(full)) == 0);
    assert(pu_receive(bytes, 1, 1, PURef(full)) == 1);
    assert(pu_receive(bytes, 1, 1, PURef(full)) == 0);
    puts("PASS  Local Docker socket, HTTP errors, retry, reply limit and snapshot isolation");
}
