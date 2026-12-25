// Compare Blood's Darwin layouts with the SDK used to build the app.
#import "pulse.h"
#import <libproc.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <mach/mach.h>
#import <stddef.h>

#define CHECK_LAYOUT(record, native) \
    _Static_assert(sizeof(record) == sizeof(native) && _Alignof(record) == _Alignof(native), #record " layout")
#define CHECK_FIELD(record, field, native, member) \
    _Static_assert(offsetof(record, field) == offsetof(native, member) && \
                   sizeof(((record *)0)->field) == sizeof(((native *)0)->member), #record "." #field)

CHECK_LAYOUT(pulse_BSDInfo, struct proc_bsdinfo);
CHECK_FIELD(pulse_BSDInfo, flags, struct proc_bsdinfo, pbi_flags);
CHECK_FIELD(pulse_BSDInfo, pid, struct proc_bsdinfo, pbi_pid);
CHECK_FIELD(pulse_BSDInfo, parent, struct proc_bsdinfo, pbi_ppid);
CHECK_FIELD(pulse_BSDInfo, uid, struct proc_bsdinfo, pbi_uid);
CHECK_FIELD(pulse_BSDInfo, real_uid, struct proc_bsdinfo, pbi_ruid);
CHECK_FIELD(pulse_BSDInfo, command, struct proc_bsdinfo, pbi_comm);
CHECK_FIELD(pulse_BSDInfo, name, struct proc_bsdinfo, pbi_name);

CHECK_LAYOUT(pulse_ResourceUsage, struct rusage_info_v0);
CHECK_FIELD(pulse_ResourceUsage, user, struct rusage_info_v0, ri_user_time);
CHECK_FIELD(pulse_ResourceUsage, system, struct rusage_info_v0, ri_system_time);
CHECK_FIELD(pulse_ResourceUsage, footprint, struct rusage_info_v0, ri_phys_footprint);
CHECK_FIELD(pulse_ResourceUsage, start, struct rusage_info_v0, ri_proc_start_abstime);

_Static_assert(PROC_PIDPATHINFO_MAXSIZE == 4096, "Executable path buffer");
_Static_assert(PROC_PIDTBSDINFO == 3 && RUSAGE_INFO_V0 == 0, "Process info flavors");
_Static_assert(PROC_FLAG_SYSTEM == 1 && PROC_FLAG_INEXIT == 4, "Process exclusion flags");
_Static_assert(TASK_AUDIT_TOKEN == 15 && TASK_AUDIT_TOKEN_COUNT == 8 && sizeof(audit_token_t) == 32, "Audit token");
_Static_assert(ESRCH == 3 && SIGKILL == 9 && SIGTERM == 15, "Process signals");

CHECK_LAYOUT(pulse_SocketInfo, struct socket_fdinfo);
CHECK_FIELD(pulse_SocketInfo, protocol, struct socket_fdinfo, psi.soi_protocol);
CHECK_FIELD(pulse_SocketInfo, family, struct socket_fdinfo, psi.soi_family);
CHECK_FIELD(pulse_SocketInfo, kind, struct socket_fdinfo, psi.soi_kind);
CHECK_FIELD(pulse_SocketInfo, foreign_port, struct socket_fdinfo, psi.soi_proto.pri_in.insi_fport);
CHECK_FIELD(pulse_SocketInfo, local_port, struct socket_fdinfo, psi.soi_proto.pri_in.insi_lport);
CHECK_FIELD(pulse_SocketInfo, local_port, struct socket_fdinfo, psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport);
CHECK_FIELD(pulse_SocketInfo, address, struct socket_fdinfo, psi.soi_proto.pri_in.insi_laddr);
CHECK_FIELD(pulse_SocketInfo, address, struct socket_fdinfo, psi.soi_proto.pri_tcp.tcpsi_ini.insi_laddr);
CHECK_FIELD(pulse_SocketInfo, tcp_state, struct socket_fdinfo, psi.soi_proto.pri_tcp.tcpsi_state);

_Static_assert(sizeof(struct proc_fdinfo) == 8 && offsetof(struct proc_fdinfo, proc_fdtype) == 4, "Descriptor");
_Static_assert(CLOCK_UPTIME_RAW == 8 && PROC_PIDLISTFDS == 1 && PROX_FDTYPE_SOCKET == 2 &&
               PROC_PIDFDSOCKETINFO == 3, "Descriptor query");
_Static_assert(AF_INET == 2 && AF_INET6 == 30 && IPPROTO_UDP == 17 && SOCKINFO_IN == 1 &&
               SOCKINFO_TCP == 2 && TSI_S_LISTEN == 1, "Socket protocol");

#import <net/if.h>
#import <net/if_mib.h>
#import <sys/sysctl.h>
CHECK_LAYOUT(pulse_VMStatistics, vm_statistics64_data_t);
CHECK_FIELD(pulse_VMStatistics, wired, vm_statistics64_data_t, wire_count);
CHECK_FIELD(pulse_VMStatistics, purgeable, vm_statistics64_data_t, purgeable_count);
CHECK_FIELD(pulse_VMStatistics, compressed, vm_statistics64_data_t, compressor_page_count);
CHECK_FIELD(pulse_VMStatistics, internal, vm_statistics64_data_t, internal_page_count);
CHECK_LAYOUT(pulse_Interface, struct ifmibdata);
CHECK_FIELD(pulse_Interface, name, struct ifmibdata, ifmd_name);
CHECK_FIELD(pulse_Interface, flags, struct ifmibdata, ifmd_flags);
CHECK_FIELD(pulse_Interface, incoming, struct ifmibdata, ifmd_data.ifi_ibytes);
CHECK_FIELD(pulse_Interface, outgoing, struct ifmibdata, ifmd_data.ifi_obytes);
_Static_assert(PROCESSOR_CPU_LOAD_INFO == 2 && CPU_STATE_MAX == 4 && CPU_STATE_USER == 0 &&
               CPU_STATE_SYSTEM == 1 && CPU_STATE_IDLE == 2 && CPU_STATE_NICE == 3, "Darwin tick order");
_Static_assert(HOST_VM_INFO64 == 4 && HOST_VM_INFO64_COUNT == 104, "Memory statistics");
_Static_assert(CTL_NET == 4 && PF_LINK == 18 && NETLINK_GENERIC == 0 && IFMIB_IFALLDATA == 3 &&
               IFDATA_GENERAL == 1 && (IFF_UP | IFF_RUNNING) == 0x41, "Network interface query");

#import <curl/curl.h>
#import <sys/stat.h>
#import <sys/param.h>
_Static_assert(MAXCOMLEN == 16, "IOUserClient name bound");
CHECK_LAYOUT(pulse_FileStatus, struct stat);
CHECK_FIELD(pulse_FileStatus, mode, struct stat, st_mode);
_Static_assert(S_IFMT == 0xf000 && S_IFSOCK == 0xc000, "Local socket");
_Static_assert(CURLOPT_URL == 10002 && CURLOPT_TIMEOUT_MS == 155 && CURLOPT_WRITEDATA == 10001 &&
               CURLINFO_RESPONSE_CODE == 2097154 && CURLOPT_UNIX_SOCKET_PATH == 10231 &&
               CURLOPT_PROXY == 10004 && CURLOPT_NOSIGNAL == 99 && CURLOPT_WRITEFUNCTION == 20011 &&
               CURLE_OK == 0, "Docker socket options");

#import <poll.h>
#import <spawn.h>
#import <fcntl.h>
#import <time.h>
CHECK_LAYOUT(pulse_LocalClock, struct tm);
CHECK_FIELD(pulse_LocalClock, second, struct tm, tm_sec);
CHECK_FIELD(pulse_LocalClock, minute, struct tm, tm_min);
CHECK_FIELD(pulse_LocalClock, hour, struct tm, tm_hour);
_Static_assert(sizeof(time_t) == 8 && sizeof(struct pollfd) == 8 && offsetof(struct pollfd, events) == 4 &&
               offsetof(struct pollfd, revents) == 6 && POLLIN == 1, "nettop stream");
_Static_assert(sizeof(posix_spawn_file_actions_t) == 8 && sizeof(posix_spawnattr_t) == 8 &&
               sizeof(mode_t) == 2 && O_WRONLY == 1, "nettop file actions");
_Static_assert((POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK) == 0x400c &&
               sizeof(sigset_t) == 4 && (1U << (SIGPIPE - 1)) == 0x1000, "nettop signal handling");
_Static_assert(F_SETFD == 2 && FD_CLOEXEC == 1 &&
               EINTR == 4 && QOS_CLASS_UTILITY == 17, "nettop process management");

_Static_assert(NSTableViewStylePlain == 4 && NSTableViewSelectionHighlightStyleNone == -1, "process table");
_Static_assert(NSControlSizeSmall == 1 && NSFocusRingTypeNone == 1 && NSScrollerStyleOverlay == 1, "list controls");
_Static_assert(NSWindowOcclusionStateVisible == 2, "visible panel");
_Static_assert(NSEventModifierFlagCommand == (1 << 20) && NSEventModifierFlagControl == (1 << 18) &&
               NSEventModifierFlagShift == (1 << 17), "key modifiers");
_Static_assert(NSEventTypeKeyDown == 10 && NSEventTypeRightMouseUp == 4, "panel events");
_Static_assert(NSVisualEffectMaterialHUDWindow == 13 && NSVisualEffectBlendingModeBehindWindow == 0 &&
               NSVisualEffectStateActive == 1, "legacy panel surface");
_Static_assert((NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp) == 20 && NSImageLeft == 2, "status button");
_Static_assert((NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel) == 128 &&
               NSBackingStoreBuffered == 2 && NSStatusWindowLevel == 25, "status panel");
_Static_assert((NSWindowCollectionBehaviorTransient | NSWindowCollectionBehaviorFullScreenAuxiliary |
                NSWindowCollectionBehaviorMoveToActiveSpace) == 266, "space behavior");
_Static_assert(SMAppServiceStatusEnabled == 1 && SMAppServiceStatusRequiresApproval == 2 &&
               SMAppServiceStatusNotFound == 3 && NSControlStateValueMixed == -1, "login service");
_Static_assert(NSApplicationActivationPolicyAccessory == 1, "menu bar app");
_Static_assert(MTLPixelFormatRGBA8Unorm == 70 && MTLStorageModeShared == 0 &&
               MTLTextureUsageShaderWrite == 2 && MTLCommandBufferStatusCompleted == 4, "Metal artwork");
_Static_assert(sizeof(MTLSize) == 24 && sizeof(MTLRegion) == 48 &&
               NSBitmapImageFileTypePNG == 4 && kCGInterpolationHigh == 3, "Bitmap output");

// Dynamic method registration bypasses Clang's override checks. Compare each
// return type and argument separately because AppKit also encodes stack offsets.
static void checkSignature(Class cls, Method method, const char *types) {
    NSMethodSignature *actual = [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(method)];
    NSMethodSignature *expected = [NSMethodSignature signatureWithObjCTypes:types];
    BOOL match = actual.numberOfArguments == expected.numberOfArguments &&
        !strcmp(actual.methodReturnType, expected.methodReturnType);
    for (NSUInteger i = 0; match && i < actual.numberOfArguments; i++) {
        match = !strcmp([actual getArgumentTypeAtIndex:i], [expected getArgumentTypeAtIndex:i]);
    }
    if (!match) fprintf(stderr, "%s %s: %s vs %s\n", class_getName(cls), sel_getName(method_getName(method)),
                        method_getTypeEncoding(method), types);
    assert(match);
}

static void testRuntimeSignatures(void) {
    // The delegate must work even when macOS omits its protocol metadata.
    Class app = objc_getClass("Pulse");
    Protocol *delegate = objc_getProtocol("NSApplicationDelegate");
    assert(app && (!delegate || class_conformsToProtocol(app, delegate)));
    assert(class_getInstanceMethod(app, @selector(applicationDidFinishLaunching:)));
    assert(class_getInstanceMethod(app, @selector(applicationShouldTerminate:)));
    assert(class_getInstanceMethod(app, @selector(applicationWillTerminate:)));

    unsigned count, overrides = 0, delegates = 0, registered = 0, methods = 0;
    Class *classes = objc_copyClassList(&count);
    for (unsigned i = 0; i < count; i++) {
        Class cls = classes[i];
        const char *name = class_getName(cls);
        if ((strncmp(name, "PU", 2) && strcmp(name, "Pulse")) || class_getImageName(cls)) continue;
        registered++;
        unsigned n, p;
        Method *list = class_copyMethodList(cls, &n);
        Protocol * __unsafe_unretained *protocols = class_copyProtocolList(cls, &p);
        for (unsigned j = 0; j < n; j++) {
            Method method = list[j];
            SEL sel = method_getName(method);
            unsigned args = 2; // self and _cmd
            for (const char *s = sel_getName(sel); *s; s++) if (*s == ':') args++;
            assert(method_getNumberOfArguments(method) == args);
            methods++;
            Method parent = class_getInstanceMethod(class_getSuperclass(cls), sel);
            if (parent) {
                checkSignature(cls, method, method_getTypeEncoding(parent));
                overrides++;
            }
            for (unsigned k = 0; k < p; k++) {
                struct objc_method_description desc = protocol_getMethodDescription(protocols[k], sel, YES, YES);
                if (!desc.name) desc = protocol_getMethodDescription(protocols[k], sel, NO, YES);
                if (!desc.name) continue;
                checkSignature(cls, method, desc.types);
                delegates++;
            }
        }
        free(list);
        free(protocols);
    }
    free(classes);
    assert(overrides && delegates);
    printf("PASS  %u native classes, %u methods, %u overrides, %u protocol signatures\n",
           registered, methods, overrides, delegates);
}
