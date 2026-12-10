#import "Patches/Common/RelaunchGate.h"
#import "SplitClientHello.h"
#import "Updates/Updates.h"
#include <libproc.h>
#include <sys/sysctl.h>

typedef NS_ENUM(NSUInteger, DPSplitMode) { DPSplitNotRequested, DPSplitRequestedInProcess, DPSplitFoundHelper };
static DPSplitMode DPSplitLaunchMode;

static void DPDisableUnsupportedSplit(DPPatch *patch) {
    patch->unavailable = YES;
    DPSetPatch(patch, NO, NO);
    [NSNotificationCenter.defaultCenter postNotificationName:DPPatchesDidChangeNotification object:nil];
}

static BOOL DPNetworkServiceInHelper(void) {
    pid_t children[512];
    int bytes = proc_listpids(PROC_PPID_ONLY, (uint32_t)getpid(), children, sizeof children);
    static const char service[] = "--utility-sub-type=network.mojom.NetworkService";
    for (int i = 0; i < bytes / (int)sizeof *children; i++) {
        char arguments[16384];
        size_t size = sizeof arguments;
        int name[] = { CTL_KERN, KERN_PROCARGS2, children[i] };
        if (sysctl(name, 3, arguments, &size, NULL, 0) == 0 && memmem(arguments, size, service, sizeof service - 1)) return YES;
    }
    return NO;
}

static void DPCheckInProcess(BOOL helperRunning) {
    if (DPSplitLaunchMode != DPSplitRequestedInProcess || !helperRunning) return;
    NSLog(@"DiaPatches: Split TLS ClientHello is off: this Dia keeps its network service in a helper");
    DPSplitLaunchMode = DPSplitFoundHelper;
    atomic_store_explicit(&DPSplitting, false, memory_order_release);
    if (DPSplitClientHello.on) DPDisableUnsupportedSplit(&DPSplitClientHello);
}

static void DPInstallSplitClientHello(void) {
    DPInstallSplitSend();
    BOOL requested = DPSplitClientHello.on;
    DPSplitLaunchMode = requested ? DPSplitRequestedInProcess : DPSplitNotRequested;
    atomic_store_explicit(&DPSplitting, requested, memory_order_release);
    if (!requested) {
        DPDropLaunchFlag(@"--enable-features=NetworkServiceInProcess2");
        return;
    }
    DPAddLaunchFlag(@"--enable-features=NetworkServiceInProcess2");
    DPOnLaunch(^{ dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ DPCheckInProcess(DPNetworkServiceInHelper()); }); });
}

static void DPApplySplitClientHello(DPPatch *patch) {
    BOOL inProcess = DPSplitLaunchMode == DPSplitRequestedInProcess;
    atomic_store_explicit(&DPSplitting, patch->on && inProcess, memory_order_release);
    if (DPSplitLaunchMode == DPSplitFoundHelper && patch->on) return DPDisableUnsupportedSplit(patch);
    if (DPTesting || DPRelaunchGateFor(patch, inProcess) != DPRelaunchPending) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = patch->on ? @"Relaunch Dia to split ClientHellos" : @"Relaunch Dia to sandbox its network service again";
    alert.informativeText = patch->on ? @"Until then, Dia sends them whole. After, its network code runs outside its sandbox." : @"Until then, its network code keeps running outside its sandbox.";
    [alert addButtonWithTitle:@"Relaunch"];
    [alert addButtonWithTitle:@"Later"];
    if ([alert runModal] == NSAlertFirstButtonReturn) DPHandOffAndQuit(@[ @"apply" ]);
}

DP_PATCH(DPSplitClientHello) {
    .key = @"splitClientHello",
    .experimental = YES,
    .order = 120,
    .section = @"Network",
    .title = @"Split TLS ClientHello",
    .detail = @"Send each HTTPS connection’s first message in two pieces, cut inside the site’s name, to get past networks that block sites by name. Not HTTP/3, DNS or address blocks, and a few servers refuse it. While on, Dia’s network code runs inside Dia, outside its sandbox.",
    .symbol = @"network.badge.shield.half.filled network",
    .tint = @"systemCyanColor",
    .relaunch = YES,
    .install = DPInstallSplitClientHello,
    .apply = DPApplySplitClientHello,
};
