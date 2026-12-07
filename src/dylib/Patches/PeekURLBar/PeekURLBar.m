#import "Patches/PeekURLBar/PeekURLBar.h"
#import "Patches/HideToolbar/HideToolbar.h"
#import "Patches/PeekAnimation/PeekAnimation.h"

// Dia's Peek card hosts an ordinary tab pane, so Hide Toolbar's layout hides its bar once it knows the pane is in a Peek.
BOOL DPPaneInPeek(NSView *pane) {
    const char *host = DPPeekHostViewName();
    for (NSView *view = pane.superview; view; view = view.superview)
        if (DPIsKind(view, host)) return YES;
    return NO;
}

static void DPInstallHidePeekURLBar(void) {
    if (!objc_getClass(DPPeekHostViewName()) || !objc_getClass(DPPeekViewControllerName()) || !DPPeekKnowsHost()) {
        DPHidePeekURLBar.unavailable = YES;
        DPHidePeekURLBar.on = NO;
        return (void)NSLog(@"DiaPatches: Hide URL Bar in Peek doesn't know this Dia's Peek, so it stays off");
    }
}

static NSString *DPVerifyHidePeekURLBar(DPPatch *patch) {
    for (NSView *pane in DPFindViews(DPDiaContentPane)) {
        // Dia keeps a host per window and hides it between Peeks.
        if (pane.isHiddenOrHasHiddenAncestor || !DPPaneInPeek(pane)) continue;
        NSView *bar = DPSubview(pane, DPDiaToolbar);
        if (!bar) return @"no URL bar found in Peek";
        DPToolbarHover *hover = [DPToolbarHover forPane:pane];
        if (hover.progress > 0 || (!patch->on && hover.inPlaceProgress > 0)) continue;
        BOOL hidden = (patch->on || DPHideToolbar.on) && !DPToolbarHasPermissionRequest(hover);
        NSString *problem = DPVerifyToolbarHidden(pane, bar, hidden);
        if (problem) return [problem stringByAppendingString:@" in Peek"];
    }
    return nil;
}

DP_PATCH(DPHidePeekURLBar) {
    .key = @"hidePeekURLBar",
    .order = 109,
    .title = @"Hide URL Bar in Peek",
    .detail = @"Hide the address bar across the top of Dia’s built-in Peek so the page fills the card.",
    .symbol = @"menubar.rectangle",
    .tint = @"systemMintColor",
    .section = @"Links",
    .classes = DPClasses(DPDiaContentPane, DPDiaToolbar),
    .install = DPInstallHidePeekURLBar,
    .relayout = DPRelayoutPanes,
    .verify = DPVerifyHidePeekURLBar,
    .hint = @"Works with Dia’s built-in Peek in Dia 1.59 Early Birds and later. Keep Shift-click Peek turned on in Dia → Settings → Tabs.",
};
