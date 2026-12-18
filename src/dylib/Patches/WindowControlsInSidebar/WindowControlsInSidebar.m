#import "StdPatch/StdPatch.h"
#import "Patches/HideToolbar/HideToolbar.h"
#import "CornerGap.h"

extern DPPatch DPWindowControlsInSidebar, DPHideTrafficLights;
static char DPHeldHiddenKey, DPDiaHiddenKey, DPDiaDetachesKey, DPHeaderLightsKey;
static NSHashTable<NSView *> *DPHeaders, *DPHeld;
static BOOL DPWriting;

static BOOL DPBusy(void) { return DPWindowControlsInSidebar.on || DPHeld.count; }

static BOOL DPControlsInSidebar(NSWindow *window) {
    return DPWindowControlsInSidebar.on && !DPHideTrafficLights.on && window && !(window.styleMask & NSWindowStyleMaskFullScreen) &&
           !DPTabsAtTop(window);
}

static NSView *DPLightsIn(NSView *header) {
    return DPFindView(header, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaTrafficLights); });
}

static void DPSetLightsHidden(NSView *lights, BOOL hidden) {
    if (lights.hidden == hidden) return;
    DPWriting = YES;
    lights.hidden = hidden;
    DPWriting = NO;
}

static void DPHoldLights(NSView *header, NSView *lights, BOOL hold, BOOL hidden) {
    BOOL corner = DPIsCornerHeader(header);
    NSStackView *row = DPHeaderRow(header);
    NSNumber *dia = DPGet(lights, &DPDiaHiddenKey);
    if (!hold) {
        if (!dia) return;
        [DPHeld removeObject:lights];
        DPSet(lights, &DPHeldHiddenKey, nil);
        DPSet(lights, &DPDiaHiddenKey, nil);
        // Unhide before handing back detachesHiddenViews, or the row won't take the lights back.
        DPSetLightsHidden(lights, dia.boolValue);
        NSNumber *detaches = DPGet(row, &DPDiaDetachesKey);
        if (detaches) {
            row.detachesHiddenViews = detaches.boolValue;
            DPSet(row, &DPDiaDetachesKey, nil);
        }
        if (corner) DPRelayoutCorner(header);
        else header.needsLayout = YES;
        return;
    }
    BOOL changed = !dia || [DPGet(lights, &DPHeldHiddenKey) boolValue] != hidden;
    if (!dia) DPSet(lights, &DPDiaHiddenKey, @(lights.hidden));
    DPSet(lights, &DPHeldHiddenKey, @(hidden));
    if (!DPHeld) DPHeld = [NSHashTable weakObjectsHashTable];
    [DPHeld addObject:lights];
    if (corner && hidden && row && !row.detachesHiddenViews && !DPGet(row, &DPDiaDetachesKey)) {
        DPSet(row, &DPDiaDetachesKey, @NO);
        row.detachesHiddenViews = YES;
    }
    DPSetLightsHidden(lights, hidden);
    if (corner && changed) DPRelayoutCorner(header);
}

static void DPSidebarHeader_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPSidebarHeader_layout, self);
    if (!DPBusy()) return;
    NSView *lights = DPGet(self, &DPHeaderLightsKey) ?: DPLightsIn(self);
    if (!lights || (!DPWindowControlsInSidebar.on && !DPGet(lights, &DPDiaHiddenKey))) return;
    if (!DPHeaders) DPHeaders = [NSHashTable weakObjectsHashTable];
    [DPHeaders addObject:self];
    BOOL active = DPControlsInSidebar(self.window) && !self.hiddenOrHasHiddenAncestor;
    if (DPIsCornerHeader(self)) DPHoldLights(self, lights, active && DPSidebarClosed(self), YES);
    else DPHoldLights(self, lights, active && DPInFloatingSidebar(self), NO);
    DPSet(self, &DPHeaderLightsKey, DPGet(lights, &DPDiaHiddenKey) ? lights : nil);
}

static void DPTrafficLights_setHidden(NSView *self, SEL _cmd, BOOL hidden) {
    NSNumber *held = DPWriting ? nil : DPGet(self, &DPHeldHiddenKey);
    if (held) {
        DPSet(self, &DPDiaHiddenKey, @(hidden));
        hidden = held.boolValue;
    }
    DPCallOriginal(DPTrafficLights_setHidden, self, hidden);
}

// Dia doesn't lay the corner header out again when the sidebar opens or closes.
static void DPContainer_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    CGFloat wasX = NSMinX(self.frame);
    DPCallOriginal(DPContainer_setFrame, self, frame);
    if (!DPBusy() || fabs(wasX - NSMinX(self.frame)) < 0.5) return;
    for (NSView *header in DPHeaders.allObjects)
        if (!self.window || header.window == self.window) header.needsLayout = YES;
}

static void DPFloatingSidebar_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPFloatingSidebar_layout, self);
    if (!DPWindowControlsInSidebar.on) return;
    DPFindView(self, ^BOOL(NSView *view) {
        if (DPIsKind(view, DPDiaSidebarHeader)) view.needsLayout = YES;
        return NO;
    });
}

static void DPInstallWindowControlsInSidebar(void) {
    DPHook(DPDiaSidebarHeader, @selector(layout), (IMP)DPSidebarHeader_layout);
    DPHook(DPDiaTrafficLights, @selector(setHidden:), (IMP)DPTrafficLights_setHidden);
    DPHook(DPDiaContentContainer, @selector(setFrame:), (IMP)DPContainer_setFrame);
    DPHook(DPDiaFloatingSidebar, @selector(layout), (IMP)DPFloatingSidebar_layout);
    DPInstallCornerGap();
}

static void DPApplyWindowControlsInSidebar(DPPatch *patch) {
    for (NSView *header in DPFindViews(DPDiaSidebarHeader)) header.needsLayout = YES;
    DPRelayoutToolbars();
}

static NSString *DPVerifyWindowControlsInSidebar(DPPatch *patch) {
    for (NSView *header in DPFindViews(DPDiaSidebarHeader)) {
        NSView *lights = DPGet(header, &DPHeaderLightsKey) ?: DPLightsIn(header);
        if (!lights) continue;
        BOOL held = DPGet(lights, &DPDiaHiddenKey) != nil;
        if (!patch->on) {
            if (held) return @"window control state left after turning off";
            continue;
        }
        if (header.hiddenOrHasHiddenAncestor || !DPControlsInSidebar(header.window)) continue;
        if (DPIsCornerHeader(header)) {
            if (DPSidebarClosed(header)) {
                if (!lights.hiddenOrHasHiddenAncestor) return @"window controls still show in the toolbar";
            } else if (held || lights.hidden) {
                return @"window controls changed while the sidebar is open";
            }
        } else if (DPInFloatingSidebar(header)) {
            if (lights.hidden) return @"window controls are hidden in the floating sidebar";
        } else if (held) {
            return @"window controls changed while the sidebar is open";
        }
    }
    return patch->on && !DPHideTrafficLights.on ? DPVerifyCornerGap() : nil;
}

DP_PATCH(DPWindowControlsInSidebar) {
    .key = @"windowControlsInSidebar",
    .order = 97,
    .title = @"Window Controls in Sidebar",
    .detail = @"Keep the close, minimize and zoom buttons in the sidebar when it’s hidden, instead of in the toolbar.",
    .symbol = @"circle.grid.2x1.left.filled",
    .tint = @"systemBrownColor",
    .section = @"Window",
    .disabledBy = @"hideTrafficLights",
    .classes = DPClasses(DPDiaTrafficLights, DPDiaSidebarHeader, DPDiaSidebarCorner),
    .install = DPInstallWindowControlsInSidebar,
    .apply = DPApplyWindowControlsInSidebar,
    .verify = DPVerifyWindowControlsInSidebar,
};
