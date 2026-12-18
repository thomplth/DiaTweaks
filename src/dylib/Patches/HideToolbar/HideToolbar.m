#import "HideToolbar.h"
#import "Patches/PeekURLBar/PeekURLBar.h"

// Hidden bars stay in Dia's layout: hiding them makes Dia reflow in ways it won't undo.
static NSView *DPToolbar_hitTest(NSView *self, SEL _cmd, NSPoint point) {
    if (!DPHideToolbar.on && !DPHidePeekURLBar.on) return DPCallOriginal(DPToolbar_hitTest, self, point);
    DPToolbarHover *hover = [DPToolbarHover forPane:self.superview];
    BOOL peek = DPHidePeekURLBar.on && hover.inPeek;
    if (!DPHideToolbar.on && !peek) return DPCallOriginal(DPToolbar_hitTest, self, point);
    BOOL hidden = hover.progress == 0 && (hover.inPlaceProgress == 0 || peek)
        && !DPToolbarHasPermissionRequest(hover) && (self == hover.bar || (self == hover.bookmarks && !DPKeepBookmarksBar.on));
    return hidden ? nil : DPCallOriginal(DPToolbar_hitTest, self, point);
}

static NSView *DPCorner_hitTest(NSView *self, SEL _cmd, NSPoint point) {
    return DPToolbarCornerFaded(self) ? nil : DPCallOriginal(DPCorner_hitTest, self, point);
}

static void DPPane_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPane_layout, self);
    [DPPanes addObject:self];
    DPApplyToolbar(self);
}

static void DPInstallHideToolbar(void) {
    DPPanes = [NSHashTable weakObjectsHashTable];
    DPHook(DPDiaContentPane, @selector(layout), (IMP)DPPane_layout);
    DPHook(DPDiaToolbar, @selector(hitTest:), (IMP)DPToolbar_hitTest);
    DPHook(DPDiaBookmarksBar, @selector(hitTest:), (IMP)DPToolbar_hitTest);
    DPHook(DPDiaSidebarCorner, @selector(hitTest:), (IMP)DPCorner_hitTest);
    DPInstallToolbarHeaderHook();
    DPInstallToolbarPermissionReveal();
}

static BOOL DPToolbarAnimating(void) {
    for (NSView *pane in DPPanes) {
        DPToolbarHover *hover = [DPToolbarHover forPane:pane];
        if (hover.animation.valid || hover.inPlaceAnimation.valid) return YES;
    }
    return NO;
}

NSString *DPVerifyToolbarHidden(NSView *pane, NSView *bar, BOOL hidden) {
    NSView *bookmarks = DPBookmarksUnder(pane, bar);
    NSArray<NSView *> *bars = bookmarks && !DPKeepBookmarksBar.on ? @[bar, bookmarks] : @[bar];
    BOOL found = NO;
    for (NSView *view in bars) {
        if (fabs(view.alphaValue - (hidden ? 0 : 1)) > 0.01) return hidden ? @"toolbar still shows" : @"toolbar is invisible";
        if (hidden && [view hitTest:NSMakePoint(NSMidX(view.frame), NSMidY(view.frame))]) return @"toolbar still takes clicks";
        if (hidden && DPBottom(pane, view.frame) > 0.5) return @"toolbar still sets the cursor over the page";
    }
    CGFloat edge = DPBottom(pane, DPLaidOutFrame(bars.lastObject));
    for (NSView *view in pane.subviews) {
        NSRect laidOut = DPLaidOutFrame(view);
        if ([bars containsObject:view] || view.hidden || fabs(DPTop(pane, laidOut) - edge) > 0.5) continue;
        found = YES;
        CGFloat shift = hidden ? edge - DPTop(pane, DPLaidOutFrame(bar)) : 0;
        if (fabs(DPTop(pane, view.frame) - (DPTop(pane, laidOut) - shift)) > 0.5)
            return hidden ? @"page didn't move up into the toolbar's place" : @"page isn't below the toolbar";
    }
    return found ? nil : @"no page found below the toolbar";
}

static NSString *DPVerifyHideToolbar(DPPatch *patch) {
    NSArray<NSView *> *panes = DPFindViews(DPDiaContentPane);
    if (!panes.count) return @"no toolbar found";
    for (NSView *pane in panes) {
        NSView *bar = DPSubview(pane, DPDiaToolbar);
        if (!bar) return @"no toolbar found";
        DPToolbarHover *hover = [DPToolbarHover forPane:pane];
        if (hover.progress > 0 || hover.inPlaceProgress > 0) continue;
        BOOL peek = DPHidePeekURLBar.on && DPPaneInPeek(pane);
        BOOL hidden = (patch->on || peek) && !DPToolbarHasPermissionRequest(hover);
        NSString *problem = DPVerifyToolbarHidden(pane, bar, hidden);
        if (problem) return problem;
        NSView *corner = DPToolbarCorner(pane.window);
        if (!corner || !DPCornerFollowsToolbar(corner, bar)) continue;
        if (hidden && patch->on && !peek) {
            if (corner.alphaValue > 0.01) return @"window buttons still show over the hidden toolbar";
            if ([corner hitTest:NSMakePoint(NSMidX(corner.frame), NSMidY(corner.frame))]) return @"window buttons still take clicks over the hidden toolbar";
        } else if (!patch->on && fabs(corner.alphaValue - 1) > 0.01) {
            return @"window buttons stay faded";
        }
    }
    if (patch->on) {
        for (NSView *header in DPFindViews(DPDiaSidebarHeader)) {
            if (header.hiddenOrHasHiddenAncestor || !header.window
                || (header.window.styleMask & NSWindowStyleMaskFullScreen)
                || DPHiddenToolbarHeaderAmount(header.window) < 0.99)
                continue;
            NSView *lights = DPFindView(header, ^BOOL(NSView *v) { return DPIsKind(v, DPDiaTrafficLights); });
            if (!lights || lights.hiddenOrHasHiddenAncestor) continue;
            NSRect close = DPCloseButtonInWindow(lights);
            if (DPNearWindowCorner(close)
                && (fabs(NSMinX(close) - DPTopTabsButtonInset) >= 0.5 || fabs(NSMinY(close) - DPTopTabsButtonInset) >= 0.5))
                return @"window buttons aren't in the corner while the toolbar is hidden";
        }
    }
    return nil;
}

DP_PATCH(DPHideToolbar) {
    .key = @"hideToolbar",
    .order = 30,
    .title = @"Hide Toolbar",
    .detail = @"Hide the bar with the address field, navigation buttons and extensions. It opens for website permission prompts.",
    .symbol = @"menubar.arrow.up.rectangle",
    .tint = @"systemIndigoColor",
    .section = @"Toolbar",
    .classes = DPClasses(DPDiaContentPane, DPDiaToolbar),
    .install = DPInstallHideToolbar,
    .relayout = DPRelayoutPanes,
    .verify = DPVerifyHideToolbar,
    .animating = DPToolbarAnimating,
};
