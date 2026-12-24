#import "pulse.h"
#import <AppKit/AppKit.h>

// Blood borrows the object. ARC and the AppKit view hierarchy own it.
static inline pulse_Object *PURef(id object) {
    return (__bridge pulse_Object *)object;
}

static inline void PUCheckAppKit(void) {
    NSCAssert(blood_last_trap_code() == 0, @"Blood AppKit call failed: %s", blood_last_trap_msg());
}
