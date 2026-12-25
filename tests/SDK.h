// Compare Blood's Darwin layouts with the SDK used to build the app.
#import "pulse.h"
#import <libproc.h>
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

_Static_assert(PROC_PIDTBSDINFO == 3 && RUSAGE_INFO_V0 == 0, "Process info flavors");
_Static_assert(PROC_FLAG_SYSTEM == 1 && PROC_FLAG_INEXIT == 4, "Process exclusion flags");
_Static_assert(TASK_AUDIT_TOKEN == 15 && TASK_AUDIT_TOKEN_COUNT == 8 && sizeof(audit_token_t) == 32, "Audit token");
_Static_assert(ESRCH == 3 && SIGKILL == 9 && SIGTERM == 15, "Process signals");
