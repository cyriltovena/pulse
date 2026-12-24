#import "Ports.h"
#import <arpa/inet.h>
#import <libproc.h>
#import <netinet/in.h>
#import <sys/socket.h>

static PUBinding binding(const struct in_sockinfo *info, int family) {
    if (family == AF_INET6) {
        const struct in6_addr *ip = &info->insi_laddr.ina_6;
        if (IN6_IS_ADDR_UNSPECIFIED(ip)) return PUAllInterfaces;
        if (IN6_IS_ADDR_LOOPBACK(ip)) return PULoopback;
        if (!IN6_IS_ADDR_V4MAPPED(ip)) return PUSpecificAddress;
    }
    uint32_t ip = ntohl(info->insi_laddr.ina_46.i46a_addr4.s_addr);
    if (ip == INADDR_ANY) return PUAllInterfaces;
    return (ip >> 24) == IN_LOOPBACKNET ? PULoopback : PUSpecificAddress;
}

@implementation PUPort
+ (instancetype)portWithSocket:(const struct socket_info *)socket owner:(uint32_t)index {
    if (socket->soi_family != AF_INET && socket->soi_family != AF_INET6) return nil;
    const struct in_sockinfo *address;
    if (socket->soi_kind == SOCKINFO_TCP && socket->soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN) {
        address = &socket->soi_proto.pri_tcp.tcpsi_ini;
    } else if (socket->soi_kind == SOCKINFO_IN && socket->soi_protocol == IPPROTO_UDP &&
               !socket->soi_proto.pri_in.insi_fport) {
        address = &socket->soi_proto.pri_in;
    } else {
        return nil;
    }
    if (!address->insi_lport) return nil;
    PUPort *port = [self new];
    port->_ownerIndex = index;
    port->_number = ntohs((uint16_t)address->insi_lport);
    port->_udp = socket->soi_protocol == IPPROTO_UDP;
    port->_binding = binding(address, socket->soi_family);
    return port;
}
@end

@implementation PUPortSample {
    NSMutableIndexSet *_checkedOwners;
}
- (NSUInteger)checked { return _checkedOwners.count; }
- (BOOL)checkedOwnerAt:(NSUInteger)index { return [_checkedOwners containsIndex:index]; }
- (instancetype)initWithRows:(const pulse_Process *)rows count:(NSUInteger)count {
    if (!(self = [super init])) return nil;
    _checkedOwners = [NSMutableIndexSet indexSet];
    NSMutableArray<PUPort *> *list = [NSMutableArray array];
    NSMutableData *buffer = [NSMutableData dataWithLength:256 * sizeof(struct proc_fdinfo)];
    // Do not let a process with a very large socket table stall sampling.
    uint64_t deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 40000000;
    for (uint32_t i = 0; i < count; i++) {
        if (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= deadline) break;
        pid_t pid = rows[i].pid;
        int n;
        while (true) {
            n = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buffer.mutableBytes, (int)buffer.length);
            if (n < (int)buffer.length || buffer.length >= 65536 * sizeof(struct proc_fdinfo)) break;
            buffer.length *= 2;
        }
        if (n <= 0 || n >= (int)buffer.length) continue;
        const struct proc_fdinfo *files = buffer.bytes;
        NSUInteger first = list.count;
        BOOL complete = YES;
        for (size_t j = 0; j < (size_t)n / sizeof(*files); j++) {
            if (files[j].proc_fdtype != PROX_FDTYPE_SOCKET) continue;
            if (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= deadline) { complete = NO; break; }
            struct socket_fdinfo socket;
            if (proc_pidfdinfo(pid, files[j].proc_fd, PROC_PIDFDSOCKETINFO, &socket, sizeof(socket)) != sizeof(socket)) {
                complete = NO;
                continue;
            }
            PUPort *port = [PUPort portWithSocket:&socket.psi owner:i];
            if (!port) continue;
            // Group identical IPv4 and IPv6 bindings and duplicated descriptors.
            BOOL duplicate = NO;
            for (NSUInteger k = first; k < list.count; k++) {
                PUPort *p = list[k];
                if (p.number == port.number && p.udp == port.udp && p.binding == port.binding) {
                    duplicate = YES;
                    break;
                }
            }
            if (!duplicate) [list addObject:port];
        }
        if (first < list.count) {
            struct rusage_info_v0 usage;
            if (proc_pid_rusage(pid, RUSAGE_INFO_V0, (rusage_info_t *)&usage) ||
                usage.ri_proc_start_abstime != rows[i].start) {
                [list removeObjectsInRange:NSMakeRange(first, list.count - first)];
                continue;
            }
        }
        if (complete) [_checkedOwners addIndex:i];
    }
    _ports = list;
    return self;
}
@end
