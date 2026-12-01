#import "Patches/PeekAnimation/PeekAnimation.h"
#import <pthread.h>

static void DPLayer_addAnimation(CALayer *self, SEL _cmd, CAAnimation *animation, NSString *key) {
    if (DPPeekAnimation.on && DPPeekMountedCount && key && pthread_main_np() && DPPeekIntercept(self, animation, key)) return;
    DPCallOriginal(DPLayer_addAnimation, self, animation, key);
}

static void DPPeekHost_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPeekHost_layout, self);
    if (DPPeekAnimation.on) DPPeekSync(self);
}

static void DPPeekHost_updateLayer(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPeekHost_updateLayer, self);
    if (DPPeekAnimation.on) DPPeekSync(self);
}

static void DPPeekHost_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPeekHost_viewDidMoveToWindow, self);
    DPPeekMount(self, self.window != nil);
}

static void DPPeekHost_setHidden(NSView *self, SEL _cmd, BOOL hidden) {
    if (DPPeekAnimation.on) DPPeekNoteHidden(self, hidden);
    DPCallOriginal(DPPeekHost_setHidden, self, hidden);
    DPPeekHostInfo info;
    // An open that's cut short by an expand is hidden once more before it's taken away, and the handoff still needs where the warp was.
    if (hidden && DPPeekAnimation.on && !DPPeekStateOf(self, NO).opening && DPPeekReadHost(self, &info) && !info.expanded && !info.animating) DPPeekFree(self);
}

static void DPPeekHost_removeFromSuperview(NSView *self, SEL _cmd) {
    id handoff = DPPeekAnimation.on ? DPPeekBeginHandoff(self) : nil;
    DPCallOriginal(DPPeekHost_removeFromSuperview, self);
    DPPeekMount(self, NO);
    if (DPPeekAnimation.on) DPPeekFree(self);
    if (handoff) DPPeekFinishHandoff(handoff);
}

static void DPPeekController_removeFromParentViewController(NSViewController *self, SEL _cmd) {
    NSView *host = self.isViewLoaded && [self.view isKindOfClass:DPPeekHostClass] ? self.view : nil;
    id handoff = host && DPPeekAnimation.on ? DPPeekBeginHandoff(host) : nil;
    DPCallOriginal(DPPeekController_removeFromParentViewController, self);
    if (handoff) DPPeekFinishHandoff(handoff);
}

static void DPInstallPeekAnimation(void) {
    if (!NSClassFromString(@"CAMeshTransform") || !DPPeekKnowsHost()) {
        DPPeekAnimation.unavailable = YES;
        DPPeekAnimation.on = NO;
        return (void)NSLog(@"DiaPatches: Genie Animation for Peek doesn't know this Dia's Peek, so it stays off");
    }
    DPHook("CALayer", @selector(addAnimation:forKey:), (IMP)DPLayer_addAnimation);
    DPHook(DPPeekHostViewName(), @selector(viewDidMoveToWindow), (IMP)DPPeekHost_viewDidMoveToWindow);
    DPHook(DPPeekHostViewName(), @selector(layout), (IMP)DPPeekHost_layout);
    DPHook(DPPeekHostViewName(), @selector(updateLayer), (IMP)DPPeekHost_updateLayer);
    DPHook(DPPeekHostViewName(), @selector(setHidden:), (IMP)DPPeekHost_setHidden);
    DPHook(DPPeekHostViewName(), @selector(removeFromSuperview), (IMP)DPPeekHost_removeFromSuperview);
    DPHook(DPPeekViewControllerName(), @selector(removeFromParentViewController), (IMP)DPPeekController_removeFromParentViewController);
    DPPeekMountAll();
}

static void DPApplyPeekAnimation(DPPatch *patch) {
    DPPeekMountAll();
    for (NSView *host in DPFindAllViews(DPPeekHostViewName())) {
        if (patch->on) DPPeekSync(host);
        else DPPeekRestore(host);
    }
}

static NSString *DPVerifyPeekAnimation(DPPatch *patch) {
    if (!DPIsHooked(CALayer.class, @selector(addAnimation:forKey:), (IMP)DPLayer_addAnimation)) return @"Peek's animations don't reach Dia's layers";
    Class host = objc_getClass(DPPeekHostViewName()), controller = objc_getClass(DPPeekViewControllerName());
    if (host && !DPIsHooked(host, @selector(layout), (IMP)DPPeekHost_layout)) return @"Peek's backdrop doesn't follow its card";
    if (host && !DPIsHooked(host, @selector(viewDidMoveToWindow), (IMP)DPPeekHost_viewDidMoveToWindow)) return @"Peek's animations don't know when it's on screen";
    if (host && !DPIsHooked(host, @selector(removeFromSuperview), (IMP)DPPeekHost_removeFromSuperview)) return @"Peek's backdrop doesn't fade when it expands";
    if (controller && !DPIsHooked(controller, @selector(removeFromParentViewController), (IMP)DPPeekController_removeFromParentViewController))
        return @"Peek's page doesn't grow when it expands";
    for (NSView *view in DPFindViews(DPPeekHostViewName())) {
        DPPeekHostInfo info;
        NSView *dim = DPPeekDimFor(view, NO);
        if (!patch->on) {
            if (dim) return @"Peek still darkens the page after being turned off";
            if (DPPeekReadHost(view, &info))
                for (NSView *part in @[ info.transition, info.card, info.container ])
                    for (NSString *key in part.layer.animationKeys)
                        if ([key hasPrefix:@"dpPeek"]) return @"Peek still warps its card after being turned off";
        } else if (DPPeekReadHost(view, &info) && info.expanded && !view.isHiddenOrHasHiddenAncestor) {
            if (!dim || [view.subviews indexOfObject:dim] > [view.subviews indexOfObject:info.transition]) return @"Peek's backdrop isn't behind its card";
        }
    }
    return nil;
}

DP_PATCH(DPPeekAnimation) {
    .key = @"peekAnimation",
    .order = 104,
    .title = @"Genie Animation for Peek",
    .detail = @"Warp Dia’s built-in Peek out of the link you clicked and back into it when it closes, with page dimming and adjustable speed.",
    .symbol = @"wand.and.rays",
    .tint = @"systemMintColor",
    .section = @"Links",
    .classes = DPClasses(DPDiaPeekHostView, DPDiaPeekViewController),
    .install = DPInstallPeekAnimation,
    .apply = DPApplyPeekAnimation,
    .verify = DPVerifyPeekAnimation,
    .settings = DPSettingList({DPSettingBool, @"nativePeekGenie", .defaultBool = YES},
                              {DPSettingNumber, @"nativePeekDarkness", .defaultNumber = 0.45, .min = 0, .max = 1},
                              {DPSettingNumber, @"nativePeekSpeed", .defaultNumber = 0.9, .min = 0.25, .max = 3}),
    .rows = DPPeekAnimationSettingsRows,
    .hint = @"Works with Dia’s built-in Peek in Dia 1.59 Early Birds and later. Keep Shift-click Peek turned on in Dia → Settings → Tabs.",
};
