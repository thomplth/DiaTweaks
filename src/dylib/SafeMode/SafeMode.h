#import "StdPatch/StdPatch.h"

typedef NS_ENUM(NSInteger, DPLaunchMode) {
    DPLaunchNormal,
    DPLaunchPaused,
    DPLaunchSafe,
    DPLaunchSafeWithoutSettings,
};

extern DPLaunchMode DPCurrentLaunch;
extern BOOL DPPaused;

static inline BOOL DPHooksInstalled(void) { return DPCurrentLaunch == DPLaunchNormal; }
static inline BOOL DPHooksLive(void) { return DPHooksInstalled() && !DPPaused; }
static inline BOOL DPInSafeMode(void) { return DPCurrentLaunch >= DPLaunchSafe; }
static inline BOOL DPPausedAtLaunch(void) { return DPCurrentLaunch == DPLaunchPaused; }
static inline NSInteger DPSafeLevel(void) { return DPCurrentLaunch == DPLaunchSafe ? 1 : DPCurrentLaunch == DPLaunchSafeWithoutSettings ? 2 : 0; }

BOOL DPIsChildProcess(void);
void DPBeginLaunch(void);
void DPLeaveSafeMode(void);
BOOL DPPauseSaved(void);
void DPSetPaused(BOOL paused);
BOOL DPLocalSafeModeOff(void);
void DPSetLocalSafeModeOff(BOOL off);
