#import "StdPatch/StdPatch.h"
#import "Patches/WindowControlsInSidebar/CornerGap.h"

extern DPPatch DPCompactSidebarHeader;
static const CGFloat DPHeaderTrim = 10;
static NSHashTable<NSView *> *DPSidebars;
static NSHashTable *DPFramedClasses, *DPButtonsRowClasses;
static Class DPHeaderClass;
static char DPHeaderFrameKey, DPButtonsKey, DPRetriesKey, DPSidebarKey, DPSidebarChildKey, DPCorneredKey;

static NSRect DPLaidOutHeader(NSView *header) {
    return [DPDiaValue(header, &DPHeaderFrameKey, @(header.frame)) rectValue];
}

static NSRect DPCompactButtonsRow(NSView *row, NSView *lights, NSRect dia) {
    NSRect target = DPCorneredButtonsRow(row, lights, dia);
    // The corner's traffic lights can detach and return with a different height in full screen.
    if (DPIsCornerHeader(row.superview)) {
        for (NSView *sidebar in DPSidebars) {
            if (sidebar.window != row.window || sidebar.hiddenOrHasHiddenAncestor) continue;
            NSView *header = DPSubview(sidebar, DPDiaSidebarHeader);
            NSView *stack = DPSubview(header, "NSStackView");
            if (stack && NSHeight(stack.frame) > 0)
                target.origin.y = NSMidY([stack convertRect:stack.bounds toView:row.superview]) - NSHeight(dia) / 2;
            break;
        }
    }
    return target;
}

static void DPButtonsRow_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    if (DPCompactSidebarHeader.on) {
        NSView *lights = DPGet(self, &DPButtonsKey);
        if (lights && !lights.hiddenOrHasHiddenAncestor) {
            NSRect dia = DPSidebarRowDiaFrameFor(self, frame), cornered = DPCompactButtonsRow(self, lights, dia);
            if (!NSEqualRects(dia, cornered)) {
                DPAssignSidebarRowFrame(self, dia, cornered, NO);
                if (self.superview) DPSet(self.superview, &DPCorneredKey, self);
                frame = cornered;
            }
        }
    }
    DPCallOriginal(DPButtonsRow_setFrame, self, frame);
}

static NSView *DPNoteButtons(NSView *header) {
    NSView *lights = DPFindView(header, ^BOOL(NSView *v) { return DPIsKind(v, DPDiaTrafficLights); });
    NSView *row = lights.superview;
    if (lights && row && row != header) {
        DPSet(row, &DPButtonsKey, lights);
        Class cls = row.class;
        if (![DPButtonsRowClasses containsObject:cls]) {
            [DPButtonsRowClasses addObject:cls];
            DPHookClass(cls, @selector(setFrame:), (IMP)DPButtonsRow_setFrame);
        }
    }
    return lights;
}

static void DPHeader_layout(NSView *self, SEL _cmd) {
    if (!DPCompactSidebarHeader.on || (DPIsCornerHeader(self) && DPSidebarClosed(self))) {
        if (DPGet(self, &DPRetriesKey)) DPSet(self, &DPRetriesKey, nil);
        NSView *row = DPGet(self, &DPCorneredKey);
        if (row) {
            DPSet(row, &DPButtonsKey, nil);
            DPSet(self, &DPCorneredKey, nil);
            NSRect dia = DPSidebarRowDiaFrame(row);
            DPAssignSidebarRowFrame(row, dia, dia, row.superview == self);
            // Back may already have used the compact row's old leading inset.
            if (DPIsCornerHeader(self))
                for (NSView *bar in DPFindViews(DPDiaToolbar))
                    if (bar.window == self.window) bar.needsLayout = YES;
        }
        DPCallOriginal(DPHeader_layout, self);
        return;
    }
    DPNoteButtons(self);
    DPCallOriginal(DPHeader_layout, self);
    NSView *lights = DPNoteButtons(self), *row = lights.superview;
    // Hide Window Controls detaches the lights, leaving the sidebar toggle in the stack.
    if (!lights || lights.hiddenOrHasHiddenAncestor) {
        if (!DPIsCornerHeader(self)) return;
        row = DPSubview(self, "NSStackView");
    }
    if (!row || row == self) return;
    NSRect dia = DPSidebarRowDiaFrame(row), cornered = DPCompactButtonsRow(row, lights, dia);
    DPSet(self, &DPCorneredKey, NSEqualRects(dia, cornered) ? nil : row);
    DPAssignSidebarRowFrame(row, dia, cornered, !NSEqualRects(cornered, row.frame) && DPMayAdjust(row));
    if (!lights || lights.hiddenOrHasHiddenAncestor) return;
    NSUInteger retries = [DPGet(self, &DPRetriesKey) unsignedIntegerValue];
    if (DPNearWindowCorner(DPCloseButtonInWindow(lights))) {
        if (retries) DPSet(self, &DPRetriesKey, nil);
    } else if (self.window && !(self.window.styleMask & NSWindowStyleMaskFullScreen) && retries < 8) {
        DPSet(self, &DPRetriesKey, @(retries + 1));
        __weak NSView *header = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ header.needsLayout = YES; });
    }
}

static void DPHeader_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    // Only the sidebar's own header makes room for the pinned tabs; trimming 1.60's corner header just drops its buttons.
    if (!DPCompactSidebarHeader.on || !DPGet(self.superview, &DPSidebarKey)) {
        if (DPGet(self, &DPHeaderFrameKey)) DPSet(self, &DPHeaderFrameKey, nil);
        return DPCallOriginal(DPHeader_setFrame, self, frame);
    }
    NSArray *values = DPGet(self, &DPHeaderFrameKey);
    if (!values || ![values[1] isEqual:[NSValue valueWithRect:frame]]) {
        NSRect laidOut = frame;
        frame.size.height = MAX(0, NSHeight(laidOut) - DPHeaderTrim);
        DPOverride(self, &DPHeaderFrameKey, [NSValue valueWithRect:laidOut], [NSValue valueWithRect:frame]);
    }
    DPCallOriginal(DPHeader_setFrame, self, frame);
}

// Rewritten in setFrame:, not after layout, to avoid a second pass that jitters during resize. Unrelated views of a hooked
// sidebar subview class bail out before messaging superview or touching a weak table.
static void DPCompactFrame_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    if (DPCompactSidebarHeader.on && DPGet(self, &DPSidebarChildKey)) {
        NSView *sidebar = self.superview;
        if (DPGet(sidebar, &DPSidebarKey)) {
            NSView *header = DPSubview(sidebar, DPDiaSidebarHeader);
            NSRect laidOut = header ? DPLaidOutHeader(header) : NSZeroRect;
            if (header && !NSIsEmptyRect(laidOut) && fabs(NSMinY(frame) - NSMaxY(laidOut)) < 0.5) {
                frame.origin.y = MAX(0, NSMaxY(laidOut) - DPHeaderTrim);
                frame.size.height += DPHeaderTrim;
            }
        } else {
            DPSet(self, &DPSidebarChildKey, nil);
        }
    }
    DPCallOriginal(DPCompactFrame_setFrame, self, frame);
}

static void DPHookSidebarChildren(NSView *sidebar) {
    if (!sidebar) return;
    DPSet(sidebar, &DPSidebarKey, @YES);
    for (NSView *sub in sidebar.subviews) {
        if (DPHeaderClass && [sub isKindOfClass:DPHeaderClass]) continue;
        DPSet(sub, &DPSidebarChildKey, @YES);
        Class cls = sub.class;
        if ([DPFramedClasses containsObject:cls]) continue;
        [DPFramedClasses addObject:cls];
        DPHookClass(cls, @selector(setFrame:), (IMP)DPCompactFrame_setFrame);
    }
}

static void DPSidebar_viewWillLayout(NSViewController *self, SEL _cmd) {
    if (!DPGet(self.view, &DPSidebarKey)) {
        DPSet(self.view, &DPSidebarKey, @YES);
        [DPSidebars addObject:self.view];
    }
    if (DPCompactSidebarHeader.on) DPHookSidebarChildren(self.view);
    DPCallOriginal(DPSidebar_viewWillLayout, self);
}

// Dia reuses the corner header when the sidebar slides out of the way.
static void DPContainer_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    CGFloat x = NSMinX(self.frame);
    DPCallOriginal(DPContainer_setFrame, self, frame);
    if (!DPCompactSidebarHeader.on || fabs(x - NSMinX(self.frame)) < 0.5) return;
    NSView *corner = DPSubview(self.superview, DPDiaSidebarCorner);
    DPSubview(corner, DPDiaSidebarHeader).needsLayout = YES;
}

static void DPInstallCompactSidebarHeader(void) {
    DPHook(DPDiaContentContainer, @selector(setFrame:), (IMP)DPContainer_setFrame);
    DPSidebars = [NSHashTable weakObjectsHashTable];
    NSPointerFunctionsOptions opaque = NSPointerFunctionsOpaqueMemory | NSPointerFunctionsObjectPointerPersonality;
    DPFramedClasses = [NSHashTable hashTableWithOptions:opaque];
    DPButtonsRowClasses = [NSHashTable hashTableWithOptions:opaque];
    DPHeaderClass = objc_getClass(DPDiaSidebarHeader);
    DPHook(DPDiaSidebarController, @selector(viewWillLayout), (IMP)DPSidebar_viewWillLayout);
    DPHook(DPDiaSidebarHeader, @selector(layout), (IMP)DPHeader_layout);
    DPHook(DPDiaSidebarHeader, @selector(setFrame:), (IMP)DPHeader_setFrame);
}

static void DPApplyCompactSidebarHeader(DPPatch *patch) {
    for (NSView *sidebar in DPSidebars.allObjects)
        if (patch->on) DPHookSidebarChildren(sidebar);
    for (NSView *header in DPFindViews(DPDiaSidebarHeader)) header.needsLayout = YES;  // Also 1.60's corner header.
    DPRelayoutViews(DPSidebars);
}

static NSString *DPVerifyCompactSidebarHeader(DPPatch *patch) {
    for (NSView *header in DPFindViews(DPDiaSidebarHeader)) {
        if (header.hiddenOrHasHiddenAncestor || (DPIsCornerHeader(header) && DPSidebarClosed(header))) continue;
        if (DPGet(header.superview, &DPSidebarKey) && header.superview.isFlipped) {
            CGFloat trimmed = NSHeight(DPLaidOutHeader(header)) - NSHeight(header.frame);
            if (fabs(trimmed - (patch->on ? DPHeaderTrim : 0)) > 0.5) return patch->on ? @"header is full height" : @"header is still trimmed";
        }
        NSView *lights = DPFindView(header, ^BOOL(NSView *v) { return DPIsKind(v, DPDiaTrafficLights); });
        NSRect close = lights && !lights.hiddenOrHasHiddenAncestor ? DPCloseButtonInWindow(lights) : NSZeroRect;
        BOOL cornered = fabs(NSMinX(close) - DPTopTabsButtonInset) < 0.5 && fabs(NSMinY(close) - DPTopTabsButtonInset) < 0.5;
        BOOL fullScreen = (header.window.styleMask & NSWindowStyleMaskFullScreen) != 0;
        if (patch->on && !fullScreen && !NSIsEmptyRect(close) && !cornered) return @"window buttons aren't where top tabs put them";
    }
    return nil;
}

DP_PATCH(DPCompactSidebarHeader) {
    .key = @"compactSidebarHeader",
    .order = 76,
    .section = @"Sidebar & Tab Bar",
    .title = @"Compact Sidebar Header",
    .detail = @"Move the pinned tabs up into the empty space under the window buttons.",
    .symbol = @"arrow.up.to.line.square.fill",
    .tint = @"systemTealColor",
    .classes = DPClasses(DPDiaSidebarController, DPDiaSidebarHeader, DPDiaTrafficLights),
    .install = DPInstallCompactSidebarHeader,
    .apply = DPApplyCompactSidebarHeader,
    .verify = DPVerifyCompactSidebarHeader,
};
