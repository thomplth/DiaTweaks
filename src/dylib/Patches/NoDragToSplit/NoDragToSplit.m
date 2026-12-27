#import "Patches/Common/RelaunchGate.h"
#import "Updates/Updates.h"

extern DPPatch DPNoDragToSplit;

static NSString *const DPFlagOverridesKey = @"transientFeatureFlagOverrides";
static NSString *const DPDragToSplitOffOverride = @"drag-to-combine-tabs-into-split-enabled=false";
static BOOL DPLaunchedWithoutDragToSplit;

// Dia reads transientFeatureFlagOverrides as one flag=value. Joining a second one with a comma, semicolon or space makes
// Dia ignore both, so this replaces any override Dia was launched with.
static void DPOverrideFlagForThisLaunch(NSString *override) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *arguments = [[defaults volatileDomainForName:NSArgumentDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    arguments[DPFlagOverridesKey] = override;
    [defaults setVolatileDomain:arguments forName:NSArgumentDomain];
}

static void DPInstallNoDragToSplit(void) {
    DPLaunchedWithoutDragToSplit = DPNoDragToSplit.on;
    if (DPLaunchedWithoutDragToSplit) DPOverrideFlagForThisLaunch(DPDragToSplitOffOverride);
}

static void DPApplyNoDragToSplit(DPPatch *patch) {
    if (DPTesting || DPRelaunchGateFor(patch, DPLaunchedWithoutDragToSplit) != DPRelaunchPending) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = patch->on ? @"Relaunch Dia to stop dragged tabs from making splits" : @"Relaunch Dia to let dragged tabs make splits again";
    alert.informativeText = @"Dia only reads this setting when it opens.";
    [alert addButtonWithTitle:@"Relaunch"];
    [alert addButtonWithTitle:@"Later"];
    if ([alert runModal] == NSAlertFirstButtonReturn) DPHandOffAndQuit(@[ @"apply" ]);
}

DP_PATCH(DPNoDragToSplit) {
    .key = @"noDragToSplit",
    .order = 108,
    .title = @"Don’t split tabs by dragging",
    .detail = @"Dragging a tab in the sidebar only moves it. Dia otherwise merges it into a Split View with the tab you pause over. You can still make splits from menus. Relaunch Dia after changing this.",
    .symbol = @"rectangle.split.2x1.slash rectangle.split.2x1",
    .tint = @"systemTealColor",
    .section = @"Sidebar & Tab Bar",
    .page = @"https://github.com/thomplth/DiaTweaks/blob/main/docs/tweaks/Dont-split-tabs-by-dragging.md",
    .classes = DPClasses(DPDiaSplitDropHint),
    .relaunch = YES,
    .install = DPInstallNoDragToSplit,
    .apply = DPApplyNoDragToSplit,
};
