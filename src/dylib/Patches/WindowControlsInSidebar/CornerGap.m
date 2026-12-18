#import "StdPatch/StdPatch.h"
#import "Patches/HideToolbar/HideToolbar.h"
#import "Patches/EdgeToEdge/EdgeToEdge.h"
#import "CornerGap.h"

extern DPPatch DPWindowControlsInSidebar, DPHideTrafficLights, DPHideSidebarButton;
static char DPNavFrameKey;
static NSHashTable<NSView *> *DPShifted;

BOOL DPIsCornerHeader(NSView *header) { return DPIsKind(header.superview, DPDiaSidebarCorner); }

BOOL DPInFloatingSidebar(NSView *view) {
    for (NSView *v = view.superview; v; v = v.superview)
        if (DPIsKind(v, DPDiaFloatingSidebar)) return YES;
    return NO;
}

BOOL DPSidebarClosed(NSView *corner) {
    if (!corner.window) return NO;
    CGFloat edge = NSMaxX([corner convertRect:corner.bounds toView:nil]) - 0.5;
    __block BOOL page = NO;
    NSView *besideSidebar = DPFindView(corner.window.contentView, ^BOOL(NSView *view) {
        if (!DPIsKind(view, DPDiaContentContainer) || view.hiddenOrHasHiddenAncestor) return NO;
        page = YES;
        return NSMinX([view convertRect:view.bounds toView:nil]) >= edge;
    });
    return page && !besideSidebar;
}

NSStackView *DPHeaderRow(NSView *header) {
    for (NSView *sub in header.subviews)
        if ([sub isKindOfClass:NSStackView.class]) return (NSStackView *)sub;
    return nil;
}

static NSView *DPFindInWindow(NSWindow *window, BOOL (^match)(NSView *view)) {
    return window ? DPFindView(window.contentView.superview ?: window.contentView, match) : nil;
}

static CGFloat DPGapFor(NSWindow *window) {
    if (!window || (window.styleMask & NSWindowStyleMaskFullScreen) || DPTabsAtTop(window)) return 0;
    if (!DPWindowControlsInSidebar.on && !DPHideTrafficLights.on && !DPHideSidebarButton.on && !DPEdgeToEdgeActive()) return 0;
    NSView *header = DPFindInWindow(window, ^BOOL(NSView *view) {
        return DPIsKind(view, DPDiaSidebarHeader) && DPIsCornerHeader(view) && !view.hiddenOrHasHiddenAncestor;
    });
    if (!header || !DPSidebarClosed(header)) return 0;
    if (DPFindInWindow(window, ^BOOL(NSView *view) {
            return DPIsKind(view, DPDiaSidebarHeader) && !DPIsCornerHeader(view) && !view.hiddenOrHasHiddenAncestor && DPInFloatingSidebar(view);
        }))
        return 0;
    NSStackView *row = DPHeaderRow(header);
    // The gap is what the row loses: its width with our dropped views back in, less its width without them.
    CGFloat full = 0, kept = 0, fullSpacing = 0, keptSpacing = 0;
    for (NSView *view in row.views) {  // Detached views stay in views.
        BOOL ours = ((DPWindowControlsInSidebar.on || DPHideTrafficLights.on) && DPIsKind(view, DPDiaTrafficLights)) ||
                    (DPHideSidebarButton.on && DPHasLabel(view, @"Toggle sidebar"));
        BOOL shown = view.superview == row && !view.hidden && [row visibilityPriorityForView:view] != NSStackViewVisibilityPriorityNotVisible;
        if (!ours && !shown) continue;
        CGFloat width = NSWidth(view.frame) > 0 ? NSWidth(view.frame) : view.fittingSize.width;
        CGFloat spacing = [row customSpacingAfterView:view];
        if (spacing == NSStackViewSpacingUseDefault) spacing = row.spacing;
        full += fullSpacing + width, fullSpacing = spacing;
        if (shown) kept += keptSpacing + width, keptSpacing = spacing;
    }
    // Edge to Edge moves the row left with the toolbar's lift (Hide Window Controls owns its x); Back follows it.
    CGFloat moved = DPEdgeToEdgeActive() && !DPHideTrafficLights.on ? NSMinX(DPSidebarRowDiaFrame(row)) - NSMinX(row.frame) : 0;
    return MAX(0, full - kept) + MAX(0, moved);
}

static NSView *DPTitleIn(NSView *bar) {
    return DPFindView(bar, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaAddressField); });
}

static NSRect DPNavDiaFrame(NSView *view) { return [DPDiaValue(view, &DPNavFrameKey, @(view.frame)) rectValue]; }

static void DPPlace(NSView *view, NSRect dia, NSRect ours) {
    DPOverride(view, &DPNavFrameKey, @(dia), @(ours));
    if (!DPShifted) DPShifted = [NSHashTable weakObjectsHashTable];
    [DPShifted addObject:view];
    if (!NSEqualRects(view.frame, ours)) view.frame = ours;
}

static void DPRestore(NSView *view) {
    if (!DPGet(view, &DPNavFrameKey)) return;
    NSRect dia = DPNavDiaFrame(view);
    DPSet(view, &DPNavFrameKey, nil);
    [DPShifted removeObject:view];
    if (!NSEqualRects(view.frame, dia)) view.frame = dia;
}

// Dia reserves the leading space from a width it measured once with the lights, so close up after each of its passes.
static void DPLayoutLeadingGroup(NSView *bar) {
    NSView *title = DPTitleIn(bar), *content = title.superview;
    if (!content) return;
    CGFloat gap = DPGapFor(bar.window);
    NSRect titleDia = DPNavDiaFrame(title);
    NSMutableArray<NSView *> *group = [NSMutableArray array];
    for (NSView *sub in content.subviews) {
        if (sub == title) continue;
        NSRect dia = DPNavDiaFrame(sub);
        if (gap > 0 && !sub.hidden && NSWidth(dia) > 0 && NSMaxX(dia) <= NSMinX(titleDia) + 0.5) {
            [group addObject:sub];
            gap = MIN(gap, NSMinX(dia));
        } else {
            DPRestore(sub);
        }
    }
    if (gap <= 0 || !group.count) {
        for (NSView *sub in group) DPRestore(sub);
        return DPRestore(title);
    }
    for (NSView *sub in group) {
        NSRect dia = DPNavDiaFrame(sub);
        DPPlace(sub, dia, NSOffsetRect(dia, -gap, 0));
    }
    DPPlace(title, titleDia, NSMakeRect(NSMinX(titleDia) - gap, NSMinY(titleDia), NSWidth(titleDia) + gap, NSHeight(titleDia)));
}

static BOOL DPGapInUse(void) { return DPWindowControlsInSidebar.on || DPHideTrafficLights.on || DPHideSidebarButton.on || DPEdgeToEdgeActive() || DPShifted.count; }

static void DPRelayoutToolbarsIn(NSWindow *window) {
    for (NSView *bar in DPFindViews(DPDiaToolbar))
        if (bar.window == window) bar.needsLayout = YES;
}

static void DPToolbarController_viewWillLayout(NSViewController *self, SEL _cmd) {
    DPCallOriginal(DPToolbarController_viewWillLayout, self);
    if (DPGapInUse() && self.viewLoaded) DPLayoutLeadingGroup(self.view);
}

static void DPFloatingSidebar_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPFloatingSidebar_layout, self);
    if (DPGapInUse()) DPRelayoutToolbarsIn(self.window);
}

void DPRelayoutToolbars(void) {
    for (NSView *bar in DPFindViews(DPDiaToolbar)) bar.needsLayout = YES;
}

void DPRelayoutCorner(NSView *header) {
    NSView *corner = header.superview;
    corner.superview.needsLayout = YES;
    corner.needsLayout = header.needsLayout = YES;
    DPRelayoutToolbarsIn(header.window);
}

void DPInstallCornerGap(void) {
    DPHook(DPDiaToolbarController, @selector(viewWillLayout), (IMP)DPToolbarController_viewWillLayout);
    DPHook(DPDiaFloatingSidebar, @selector(layout), (IMP)DPFloatingSidebar_layout);
}

NSString *DPVerifyCornerGap(void) {
    for (NSView *bar in DPFindViews(DPDiaToolbar)) {
        if (bar.hiddenOrHasHiddenAncestor) continue;
        NSView *title = DPTitleIn(bar), *content = title.superview;
        if (!content) continue;
        CGFloat gap = DPGapFor(bar.window);
        NSRect titleDia = DPNavDiaFrame(title);
        for (NSView *sub in content.subviews) {
            NSRect dia = DPNavDiaFrame(sub);
            BOOL leading = !sub.hidden && NSWidth(dia) > 0 && NSMaxX(dia) <= NSMinX(titleDia) + 0.5;
            CGFloat shift = gap <= 0 ? 0 : sub == title ? gap : leading ? MIN(gap, NSMinX(dia)) : 0;
            if (fabs(NSMinX(sub.frame) - (NSMinX(dia) - shift)) > 0.5)
                return gap > 0 ? @"the toolbar keeps the window controls' space" : @"toolbar buttons moved";
        }
    }
    return nil;
}
