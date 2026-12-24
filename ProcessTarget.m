#import "ProcessTarget.h"
#import <libproc.h>
#import <mach/mach.h>
#import <signal.h>
#import <unistd.h>

static BOOL matchesUserProcess(pulse_Process row) {
    pid_t pid = (pid_t)row.pid;
    if (pid <= 1 || pid == getpid() || !row.start || !getuid()) return NO;
    struct proc_bsdinfo info;
    struct rusage_info_v0 usage;
    return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) == sizeof(info) &&
           info.pbi_uid == getuid() && info.pbi_ruid == getuid() &&
           !(info.pbi_flags & (PROC_FLAG_SYSTEM | PROC_FLAG_INEXIT)) &&
           !proc_pid_rusage(pid, RUSAGE_INFO_V0, (rusage_info_t *)&usage) &&
           usage.ri_proc_start_abstime == row.start;
}

@implementation PUProcessTarget {
    audit_token_t _token;
}
- (instancetype)initWithProcess:(PUProcess *)process {
    if (!(self = [super init])) return nil;
    if (!matchesUserProcess(process.usage)) return nil;
    task_name_t task;
    if (task_name_for_pid(mach_task_self(), process.usage.pid, &task) != KERN_SUCCESS) return nil;
    mach_msg_type_number_t count = TASK_AUDIT_TOKEN_COUNT;
    kern_return_t result = task_info(task, TASK_AUDIT_TOKEN, (task_info_t)&_token, &count);
    mach_port_deallocate(mach_task_self(), task);
    if (result != KERN_SUCCESS || count != TASK_AUDIT_TOKEN_COUNT || !matchesUserProcess(process.usage))
        return nil;
    _process = process;
    return self;
}

- (int)stopForced:(BOOL)force {
    if (!matchesUserProcess(_process.usage)) return ESRCH;
    // Let the kernel verify the PID version at delivery, even if the process
    // exits between the check above and the signal. Never fall back to a PID.
    return proc_signal_with_audittoken(&_token, force ? SIGKILL : SIGTERM);
}
@end
