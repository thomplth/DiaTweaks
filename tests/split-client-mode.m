#import "Patches/SplitClientHello/SplitClientHello.m"

BOOL DPTesting = YES;
_Atomic(bool) DPSplitting;
NSNotificationName const DPPatchesDidChangeNotification = @"DPSplitTestChanged";
void DPInstallSplitSend(void) {}
void DPOnLaunch(void (^block)(void)) {}
void DPAddLaunchFlag(NSString *flag) {}
void DPDropLaunchFlag(NSString *flag) {}
BOOL DPSavedOn(DPPatch *patch) { return patch->on; }
void DPSetPatch(DPPatch *patch, BOOL on, BOOL save) { patch->on = on; }
void DPHandOffAndQuit(NSArray<NSString *> *args) {}

int main(void) {
    @autoreleasepool {
        DPSplitClientHello.on = YES;
        DPInstallSplitClientHello();
        DPSplitClientHello.on = NO;
        DPApplySplitClientHello(&DPSplitClientHello);
        DPCheckInProcess(YES);
        NSCAssert(!DPSplitClientHello.on && !DPSplitClientHello.unavailable && !atomic_load(&DPSplitting),
                  @"a late network helper probe leaves a tweak the user already disabled alone");

        DPSplitClientHello.on = YES;
        DPApplySplitClientHello(&DPSplitClientHello);
        NSCAssert(!DPSplitClientHello.on && DPSplitClientHello.unavailable && !atomic_load(&DPSplitting),
                  @"a failed probe prevents later activation in the same process");
        puts("all split client mode checks passed");
    }
    return 0;
}
