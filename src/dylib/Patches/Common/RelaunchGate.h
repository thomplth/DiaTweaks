#import "StdPatch/StdPatch.h"

typedef NS_ENUM(NSUInteger, DPRelaunchGate) {
    DPRelaunchApplied,
    DPRelaunchPending,
    DPRelaunchTemporarilyOverridden,
};

static inline DPRelaunchGate DPRelaunchGateFor(DPPatch *patch, BOOL applied) {
    if (patch->on == applied) return DPRelaunchApplied;
    return patch->on == DPSavedOn(patch) ? DPRelaunchPending : DPRelaunchTemporarilyOverridden;
}
