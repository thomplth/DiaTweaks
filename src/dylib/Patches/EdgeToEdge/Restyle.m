#import "EdgeToEdge.h"

static char DPChatKey, DPPendingRestyleKey, DPCheckChatKey;

static void DPRestyleContainerBody(NSView *container, BOOL allowFrame) {
    container = DPPageViewIn(container) ?: container;
    DPSyncCornerRadius(container);
    DPApplySquareCorners(container);
    if (!allowFrame || !DPEdgeToEdgeActive() || !DPChatCard(container)) return;
    NSValue *requested = DPRequestedFrame(container);
    if (requested && !NSEqualRects(container.frame, requested.rectValue) && DPMayAdjust(container)) container.frame = requested.rectValue;
}

void DPRestyleContainer(NSView *container) { DPRestyleContainerBody(container, YES); }

static void DPQueueRestyle(NSView *container, BOOL checkChat) {
    if (checkChat) DPSet(container, &DPCheckChatKey, @YES);
    if ([DPGet(container, &DPPendingRestyleKey) boolValue]) return;
    DPSet(container, &DPPendingRestyleKey, @YES);
    __weak NSView *weak = container;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSView *container = weak;
        if (!container) return;
        BOOL check = [DPGet(container, &DPCheckChatKey) boolValue];
        DPSet(container, &DPPendingRestyleKey, nil);
        DPSet(container, &DPCheckChatKey, nil);
        if (!container.window) return;
        NSView *target = DPPageViewIn(container) ?: container;
        if (check && DPEdgeToEdgeActive()) {
            BOOL chat = DPChatCard(target) != nil;
            if ([DPGet(target, &DPChatKey) boolValue] != chat) {
                DPSet(target, &DPChatKey, @(chat));
                NSValue *requested = DPRequestedFrame(target);
                if (requested) target.frame = requested.rectValue;
            }
        }
        DPRestyleContainer(target);
    });
}

static void DPContainer_layoutOrUpdateLayer(NSView *self, SEL _cmd) {
    NSView *target = DPPageViewIn(self) ?: self;
    if (_cmd == @selector(layout)) DPSyncCornerRadius(target);
    DPCallOriginal(DPContainer_layoutOrUpdateLayer, self);
    if (_cmd == @selector(layout)) DPSyncCornerRadius(target);
    DPRestyleContainerBody(self, _cmd != @selector(updateLayer));
    if (DPEdgeToEdgeActive()) DPQueueRestyle(self, NO);
}

static void DPShadow_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPShadow_layout, self);
    if (!DPEdgeToEdgeActive()) return;
    NSView *container = self;
    while (container && !DPIsKind(container, DPDiaContentContainer)) container = container.superview;
    if (container) DPQueueRestyle(container, YES);
}

static BOOL DPPaneHasSavedCorners(NSView *pane) {
    for (NSView *sub in pane.subviews)
        if (DPLayerHasSavedRadius(sub.layer)) return YES;
    return NO;
}

// Dia 1.62 resets each pane clip's radius and corner mask in PaneFrameView's own layout and updateLayer passes, which run when the page view resizes without laying out ContentContainerView.
static void DPPaneFrame_layoutOrUpdateLayer(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPaneFrame_layoutOrUpdateLayer, self);
    if (!DPEdgeToEdgeActive() && !DPPaneHasSavedCorners(self)) return;
    NSView *container = self.superview;
    while (container && !DPIsKind(container, DPDiaContentContainer)) container = container.superview;
    if (container) DPRestyleContainerBody(container, NO);
}

// A page Dia lays out before it is in a window gets no window growth, so restyle it once it lands in one.
static void DPContainer_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPContainer_viewDidMoveToWindow, self);
    if (!self.window || !DPEdgeToEdgeActive()) return;
    DPRestyleContainerBody(self, YES);
    DPQueueRestyle(self, NO);
}

static void DPPaneFrame_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPaneFrame_viewDidMoveToWindow, self);
    if (!self.window || !DPEdgeToEdgeActive()) return;
    NSView *container = self.superview;
    while (container && !DPIsKind(container, DPDiaContentContainer)) container = container.superview;
    if (!container) return;
    DPRestyleContainerBody(container, NO);
    DPQueueRestyle(container, NO);
}

void DPInstallRestyle(void) {
    DPHook(DPDiaContentContainer, @selector(layout), (IMP)DPContainer_layoutOrUpdateLayer);
    DPHook(DPDiaContentContainer, @selector(updateLayer), (IMP)DPContainer_layoutOrUpdateLayer);
    DPHook(DPDiaContentContainer, @selector(viewDidMoveToWindow), (IMP)DPContainer_viewDidMoveToWindow);
    DPHook(DPDiaShadowView, @selector(layout), (IMP)DPShadow_layout);
    if (objc_getClass(DPDiaPaneFrame)) {
        DPHook(DPDiaPaneFrame, @selector(layout), (IMP)DPPaneFrame_layoutOrUpdateLayer);
        DPHook(DPDiaPaneFrame, @selector(updateLayer), (IMP)DPPaneFrame_layoutOrUpdateLayer);
        DPHook(DPDiaPaneFrame, @selector(viewDidMoveToWindow), (IMP)DPPaneFrame_viewDidMoveToWindow);
    }
    // AppKit flips the style mask just after each will, and a screen-sized window doesn't lay out.
    NSArray<NSNotificationName> *names = @[NSWindowWillEnterFullScreenNotification, NSWindowDidEnterFullScreenNotification,
                                           NSWindowWillExitFullScreenNotification, NSWindowDidExitFullScreenNotification];
    for (NSNotificationName name in names)
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *_) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (DPEdgeToEdgeActive()) DPRelayoutContainers(); });
        }];
}
