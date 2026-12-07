#import "Patches/Peek/Peek.h"
#import "Patches/PeekAnimation/PeekAnimation.h"

BOOL DPPeekPinnedNative;

static void DPInstallPeekPinnedLinks(void) {
    DPPeekPinnedNative = objc_getClass(DPPeekHostViewName()) && objc_getClass(DPPeekViewControllerName()) && DPPeekKnowsHost();
    if (DPPeekPinnedNative || DPPeek.on) return;
    DPPeekPinnedLinks.unavailable = YES;
    DPPeekPinnedLinks.on = NO;
    NSLog(@"DiaPatches: Peek from Pinned Tabs doesn't know this Dia's Peek, so it stays off");
}

static void DPApplyPeekPinnedLinks(DPPatch *patch) {}
static NSString *DPVerifyPeekPinnedLinks(DPPatch *patch) { return DPPeekPinnedLinksProblem(); }

DP_PATCH(DPPeekPinnedLinks) {
    .key = @"peekPinnedLinks",
    .order = 111,
    .title = @"Peek from Pinned Tabs",
    .detail = @"Open a link that leaves a pinned tab’s site in Peek, like Arc, instead of in a new tab. Links on the same site still open in the pinned tab.",
    .symbol = @"pin.fill",
    .tint = @"systemMintColor",
    .section = @"Links",
    .install = DPInstallPeekPinnedLinks,
    .apply = DPApplyPeekPinnedLinks,
    .hint = @"Works with Dia’s built-in Peek in Dia 1.59 Early Birds and later. Keep Shift-click Peek turned on in Dia → Settings → Tabs.",
    .verify = DPVerifyPeekPinnedLinks,
};
