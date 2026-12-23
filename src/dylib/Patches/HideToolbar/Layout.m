#import "HideToolbar.h"
#import "Patches/EdgeToEdge/EdgeToEdge.h"
#import "Patches/LittleDia/LittleDia.h"
#import "Patches/PeekURLBar/PeekURLBar.h"

NSHashTable<NSView *> *DPPanes;
NSHashTable<NSView *> *DPToolbarHeaders;
static NSHashTable *DPToolbarRowClasses;
static char DPFrameKey, DPFillsKey, DPLittleDiaHidKey;
static char DPToolbarButtonsKey, DPToolbarHeaderRowKey, DPToolbarHeaderRetriesKey, DPWindowHeaderAmountKey, DPWindowTabsAtTopKey;
static char DPCornerAlphaKey;

NSRect DPLaidOutFrame(NSView *view) {
    NSArray *saved = DPGet(view, &DPFrameKey);
    return saved && NSEqualRects([saved[1] rectValue], view.frame) ? [saved[0] rectValue] : view.frame;
}

static void DPAssignFrame(NSView *view, NSRect laidOut, NSRect frame) {
    NSArray *saved = DPGet(view, &DPFrameKey);
    if (!saved || !NSEqualRects([saved[0] rectValue], laidOut) || !NSEqualRects([saved[1] rectValue], frame))
        DPOverride(view, &DPFrameKey, @(laidOut), @(frame));
    if (!NSEqualRects(view.frame, frame)) view.frame = frame;
}

CGFloat DPTop(NSView *pane, NSRect r) { return pane.isFlipped ? NSMinY(r) : NSHeight(pane.bounds) - NSMaxY(r); }
CGFloat DPBottom(NSView *pane, NSRect r) { return pane.isFlipped ? NSMaxY(r) : NSHeight(pane.bounds) - NSMinY(r); }

NSView *DPBookmarksUnder(NSView *pane, NSView *bar) {
    CGFloat barBottom = DPBottom(pane, DPLaidOutFrame(bar));
    for (NSView *sub in pane.subviews)
        if (DPIsKind(sub, DPDiaBookmarksBar) && !sub.hidden && fabs(DPTop(pane, DPLaidOutFrame(sub)) - barBottom) < 0.5) return sub;
    return nil;
}

static BOOL DPSidebarDocked(NSView *pane) {
    for (NSView *view = pane.superview; view; view = view.superview)
        if (DPIsKind(view, DPDiaContentContainer)) return DPBesideSidebar(view);
    return NO;
}

static BOOL DPShowsNewTab(NSView *pane) {
    for (NSView *sub in pane.subviews)
        for (NSView *page in sub.subviews)
            if (DPIsKind(page, DPDiaNewTabPage) && !page.hiddenOrHasHiddenAncestor) return YES;
    return NO;
}

// Only the sidebar layout has a sidebar header or footer, even with the sidebar hidden.
BOOL DPTabsAtTop(NSWindow *window) {
    if (!window) return NO;
    static NSMapTable<NSWindow *, NSView *> *markers;
    if (!markers) markers = [NSMapTable weakToWeakObjectsMapTable];
    NSView *marker = [markers objectForKey:window];
    if (marker && marker.window == window) return NO;
    marker = DPFindView(window.contentView, ^BOOL(NSView *view) {
        return DPIsKind(view, DPDiaSidebarHeader) || DPIsKind(view, DPDiaSidebarFooter);
    });
    if (marker) {
        [markers setObject:marker forKey:window];
        return NO;
    }
    [markers removeObjectForKey:window];
    return YES;
}

NSView *DPToolbarCorner(NSWindow *window) {
    return window ? DPFindView(window.contentView, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaSidebarCorner); }) : nil;
}

BOOL DPWindowSidebarDocked(NSWindow *window) {
    return window && DPFindView(window.contentView, ^BOOL(NSView *view) {
               return DPIsKind(view, DPDiaContentContainer) && !view.hiddenOrHasHiddenAncestor && DPBesideSidebar(view);
           }) != nil;
}

// From 1.61 the lights sit in a corner view over the toolbar, so with the sidebar closed they fade with it.
BOOL DPCornerFollowsToolbar(NSView *corner, NSView *bar) {
    NSWindow *window = corner.window;
    if (!window || !bar || bar.window != window || (window.styleMask & NSWindowStyleMaskFullScreen) || DPTabsAtTop(window) ||
        DPWindowSidebarDocked(window))
        return NO;
    NSRect cornerRect = [corner convertRect:corner.bounds toView:nil], barRect = [bar convertRect:bar.bounds toView:nil];
    return NSMinX(barRect) < NSMaxX(cornerRect) - 0.5;
}

static void DPRestoreCorner(NSView *corner) {
    NSNumber *dia = DPGet(corner, &DPCornerAlphaKey);
    if (!dia) return;
    DPSet(corner, &DPCornerAlphaKey, nil);
    if (corner.alphaValue != dia.doubleValue) corner.alphaValue = dia.doubleValue;
    for (NSView *header in corner.subviews) header.needsLayout = YES;
}

BOOL DPToolbarCornerFaded(NSView *corner) { return DPGet(corner, &DPCornerAlphaKey) != nil && corner.alphaValue < 0.01; }

static void DPFadeCorner(DPToolbarHover *hover, CGFloat alpha) {
    NSView *corner = DPToolbarCorner(hover.pane.window);
    if (!corner) return;
    BOOL docked = DPWindowSidebarDocked(corner.window);
    if (docked || DPTabsAtTop(corner.window)) return DPRestoreCorner(corner);
    if (!DPCornerFollowsToolbar(corner, hover.bar)) return;
    if (alpha >= 1) return DPRestoreCorner(corner);
    NSNumber *dia = DPGet(corner, &DPCornerAlphaKey);
    if (!dia) DPSet(corner, &DPCornerAlphaKey, dia = @(corner.alphaValue));
    CGFloat target = alpha * dia.doubleValue;
    if (corner.alphaValue == target) return;
    corner.alphaValue = target;
    // The toolbar moves as it fades, and Edge-to-Edge lines the corner's row up with it.
    for (NSView *header in corner.subviews) header.needsLayout = YES;
}

BOOL DPKeptInPlace(NSView *pane) {
    return (DPShowToolbarWithSidebar.on && DPSidebarDocked(pane)) || (DPShowToolbarOnNewTab.on && DPShowsNewTab(pane)) ||
           (DPShowToolbarWithTopTabs.on && DPTabsAtTop(pane.window));
}

NSString *DPVerifyKeptInPlace(DPPatch *patch) {
    for (NSView *pane in DPFindViews(DPDiaContentPane)) {
        DPToolbarHover *hover = [DPToolbarHover forPane:pane];
        NSView *bar = DPSubview(pane, DPDiaToolbar);
        if (!DPHideToolbar.on || !bar || bar.hiddenOrHasHiddenAncestor || hover.revealed || DPToolbarHasPermissionRequest(hover)) continue;
        if (DPHidePeekURLBar.on && DPPaneInPeek(pane)) continue;
        BOOL kept = DPKeptInPlace(pane);
        if (kept && bar.alphaValue < 0.99) return @"toolbar stays hidden where an option keeps it";
        if (!kept && bar.alphaValue > 0.01) return @"toolbar shows where nothing keeps it";
    }
    return nil;
}

static CGFloat DPHidden(DPToolbarHover *hover) {
    if (DPToolbarHasPermissionRequest(hover)) return 0;
    CGFloat hidden = DPHideToolbar.progress * (1 - hover.inPlaceProgress);
    return hover.inPeek ? MAX(hidden, DPHidePeekURLBar.progress) : hidden;
}

void DPApplyToolbarOpacity(DPToolbarHover *hover) {
    BOOL over = DPLittleDiaIsOver(hover.pane.window);
    CGFloat alpha = over ? 0 : 1 - DPHidden(hover) * (1 - hover.progress);
    CGFloat bookmarks = alpha;
    if (over) bookmarks = 0;
    else if (DPKeepBookmarksBar.on) bookmarks = 1;
    if (hover.bar && hover.bar.alphaValue != alpha) hover.bar.alphaValue = alpha;
    if (hover.bookmarks && hover.bookmarks.alphaValue != bookmarks) hover.bookmarks.alphaValue = bookmarks;
    DPFadeCorner(hover, alpha);
    DPRepaintTabs(hover.pane.window);
}

void DPApplyToolbar(NSView *pane) {
    // Hide URL Bar in Peek hides a Peek pane's bar on its own; the ancestor walk only runs while it is on or fading.
    BOOL peek = (DPHidePeekURLBar.on || DPHidePeekURLBar.progress > 0) && DPPaneInPeek(pane);
    BOOL active = DPHideToolbar.on || DPHideToolbar.progress > 0 || peek;
    DPToolbarHover *hover = [DPToolbarHover forPane:pane];
    hover.inPeek = peek;
    BOOL over = DPLittleDiaIsOver(pane.window);
    if (!active && !hover.touched && !over && !DPGet(pane, &DPLittleDiaHidKey)) return;
    NSView *bar = DPSubview(pane, DPDiaToolbar);
    if (!bar) return;
    if (!active && !hover.touched) {
        // With the tweak off only Little Dia hides the bars, so remember that we hid them and give them back after it closes.
        BOOL hid = DPGet(pane, &DPLittleDiaHidKey) != nil;
        if (over == hid) return;
        NSView *bookmarks = DPBookmarksUnder(pane, bar);
        DPSet(pane, &DPLittleDiaHidKey, over ? @YES : nil);
        if (bar.alphaValue != !over) bar.alphaValue = !over;
        if (bookmarks && bookmarks.alphaValue != !over) bookmarks.alphaValue = !over;
        return;
    }

    NSView *bookmarks = DPBookmarksUnder(pane, bar);
    BOOL keep = DPKeepBookmarksBar.on && bookmarks;
    NSView *bars[2] = {bar, bookmarks};
    NSUInteger barCount = bookmarks && !keep ? 2 : 1;
    hover = [DPToolbarHover attachToPane:pane];
    hover.inPeek = peek;
    [hover updateForBar:bar bookmarks:bookmarks];

    CGFloat progress = active ? DPHidden(hover) : 0;
    DPApplyToolbarOpacity(hover);
    NSArray<NSView *> *subviews = pane.subviews;
    NSMutableArray<NSView *> *stack = [NSMutableArray arrayWithCapacity:subviews.count];
    NSUInteger firstSlot = NSNotFound, lastSlot = NSNotFound;
    for (NSUInteger i = 0; i < subviews.count; i++) {
        NSView *sub = subviews[i];
        BOOL managed = NO;
        for (NSUInteger j = 0; j < barCount; j++) if (sub == bars[j]) { managed = YES; break; }
        if (!managed) { [stack addObject:sub]; continue; }
        if (firstSlot == NSNotFound) firstSlot = i;
        lastSlot = i;
    }
    BOOL onTop = firstSlot == subviews.count - barCount, atBottom = lastSlot == barCount - 1;
    if (hover.revealed || hover.progress > 0) {
        if (!onTop) for (NSUInteger i = 0; i < barCount; i++) [pane addSubview:bars[i] positioned:NSWindowAbove relativeTo:nil];
        hover.barsLowered = NO;
    } else if (progress > 0) {
        if (!atBottom) for (NSUInteger i = barCount; i-- > 0;) [pane addSubview:bars[i] positioned:NSWindowBelow relativeTo:nil];
        hover.barsLowered = YES;
    } else if (hover.barsLowered) {
        for (NSUInteger i = 0; i < barCount; i++) [pane addSubview:bars[i] positioned:NSWindowAbove relativeTo:nil];
        hover.barsLowered = NO;
    }

    CGFloat edge = DPBottom(pane, DPLaidOutFrame(bars[barCount - 1])), shift = (edge - DPTop(pane, DPLaidOutFrame(bar))) * progress;
    // Hidden bars wait above the pane so the address field's text cursor can't reach the page.
    CGFloat lift = progress == 1 && !hover.revealed && hover.progress == 0 ? edge : 0;
    BOOL flipped = pane.isFlipped;
    for (NSUInteger i = 0; i < barCount; i++) {
        NSRect laidOut = DPLaidOutFrame(bars[i]), frame = laidOut;
        frame.origin.y += flipped ? -lift : lift;
        if (active) DPAssignFrame(bars[i], laidOut, frame);
        else {
            if (!NSEqualRects(bars[i].frame, laidOut)) bars[i].frame = laidOut;
            DPSet(bars[i], &DPFrameKey, nil);
        }
    }
    if (stack.count > 1) {
        [stack sortUsingComparator:^NSComparisonResult(NSView *a, NSView *b) {
            CGFloat at = DPTop(pane, DPLaidOutFrame(a)), bt = DPTop(pane, DPLaidOutFrame(b));
            if (at == bt) return NSOrderedSame;
            return at < bt ? NSOrderedAscending : NSOrderedDescending;
        }];
    }
    CGFloat paneHeight = NSHeight(pane.bounds);
    for (NSView *view in stack) {
        NSRect laidOut = DPLaidOutFrame(view);
        BOOL inColumn = fabs(DPTop(pane, laidOut) - edge) <= 0.5;
        if (!inColumn && !DPGet(view, &DPFrameKey)) continue;
        BOOL reachesBottom = inColumn && fabs(DPBottom(pane, laidOut) - paneHeight) < 0.5;
        if (inColumn && !reachesBottom) edge = DPBottom(pane, laidOut);
        NSRect frame = laidOut;
        if (inColumn && shift != 0) {
            if (reachesBottom) frame.size.height += shift;
            if (flipped) frame.origin.y -= shift;
            else if (!reachesBottom) frame.origin.y += shift;
        }
        if (active) DPAssignFrame(view, laidOut, frame);
        else {
            if (!NSEqualRects(view.frame, laidOut)) view.frame = laidOut;
            DPSet(view, &DPFrameKey, nil);
        }
        NSRect bounds = view.bounds;
        for (NSView *child in view.subviews) {
            if (active) {
                if (!DPGet(child, &DPFillsKey)) {
                    if (!NSEqualRects(child.frame, (NSRect){NSZeroPoint, laidOut.size})) continue;
                    DPSet(child, &DPFillsKey, @YES);
                }
                if (!NSEqualRects(child.frame, bounds)) child.frame = bounds;
            } else if (DPGet(child, &DPFillsKey)) {
                if (!NSEqualRects(child.frame, bounds)) child.frame = bounds;
                DPSet(child, &DPFillsKey, nil);
            }
        }
    }
    hover.touched = active;
    if (!active && !DPToolbarHasPermissionRequest(hover)) [hover detach];
    if (!peek && pane.window) {
        CGFloat headerAmount = DPHiddenToolbarHeaderAmount(pane.window);
        BOOL tabsAtTop = DPTabsAtTop(pane.window);
        NSNumber *prev = DPGet(pane.window, &DPWindowHeaderAmountKey);
        NSNumber *prevTop = DPGet(pane.window, &DPWindowTabsAtTopKey);
        BOOL layoutChanged = prevTop && prevTop.boolValue != tabsAtTop;
        DPSet(pane.window, &DPWindowTabsAtTopKey, @(tabsAtTop));
        if (headerAmount <= 0) {
            if (prev || layoutChanged) {
                DPSet(pane.window, &DPWindowHeaderAmountKey, nil);
                DPRelayoutToolbarHeaders(pane.window);
            }
        } else if (!prev || fabs(prev.doubleValue - headerAmount) > 0.001 || layoutChanged) {
            DPSet(pane.window, &DPWindowHeaderAmountKey, @(headerAmount));
            DPRelayoutToolbarHeaders(pane.window);
            if (layoutChanged) {
                __weak NSWindow *weakWindow = pane.window;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (weakWindow) DPRelayoutToolbarHeaders(weakWindow);
                });
            }
        }
    }
}

CGFloat DPHiddenToolbarHeaderAmount(NSWindow *window) {
    if ((!DPHideToolbar.on && DPHideToolbar.progress <= 0) || !window || (window.styleMask & NSWindowStyleMaskFullScreen))
        return 0;
    NSView *best = nil;
    CGFloat bestX = CGFLOAT_MAX;
    for (NSView *pane in DPPanes) {
        if (pane.window != window || pane.hiddenOrHasHiddenAncestor || DPPaneInPeek(pane)) continue;
        CGFloat x = NSMinX([pane convertRect:pane.bounds toView:nil]);
        if (!best || x < bestX) { best = pane; bestX = x; }
    }
    if (!best) {
        best = DPFindView(window.contentView, ^BOOL(NSView *v) {
            return DPIsKind(v, DPDiaContentPane) && !v.hiddenOrHasHiddenAncestor && !DPPaneInPeek(v);
        });
    }
    if (best) {
        DPToolbarHover *hover = [DPToolbarHover forPane:best];
        CGFloat inPlace = hover ? hover.inPlaceProgress : (DPKeptInPlace(best) ? 1 : 0);
        return DPHideToolbar.progress * (1 - inPlace);
    }
    if (DPShowToolbarWithTopTabs.on && DPTabsAtTop(window)) return 0;
    return DPHideToolbar.progress;
}

static void DPCollectSidebarHeaders(NSView *view, Class cls, NSMutableSet<NSView *> *out) {
    if (!view || !cls) return;
    if ([view isKindOfClass:cls]) [out addObject:view];
    for (NSView *sub in view.subviews) DPCollectSidebarHeaders(sub, cls, out);
}

void DPRelayoutToolbarHeaders(NSWindow *window) {
    NSMutableSet<NSView *> *headers = [NSMutableSet set];
    for (NSView *header in DPToolbarHeaders)
        if (!window || header.window == window) [headers addObject:header];
    if ((DPHideToolbar.on || DPHideToolbar.progress > 0) && (!window || !headers.count)) {
        Class cls = objc_getClass(DPDiaSidebarHeader);
        if (cls) {
            if (window) DPCollectSidebarHeaders(window.contentView, cls, headers);
            else {
                for (NSView *header in DPFindAllViews(DPDiaSidebarHeader)) [headers addObject:header];
                for (NSView *pane in DPPanes)
                    if (pane.window) DPCollectSidebarHeaders(pane.window.contentView, cls, headers);
            }
        }
    }
    for (NSView *header in headers) {
        header.needsLayout = YES;
        [header layoutSubtreeIfNeeded];
    }
}

static void DPToolbarButtonsRow_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    if (DPHideToolbar.on && DPHiddenToolbarHeaderAmount(self.window) >= 1) {
        NSView *lights = DPGet(self, &DPToolbarButtonsKey);
        if (lights && !lights.hiddenOrHasHiddenAncestor) {
            NSRect dia = DPSidebarRowDiaFrameFor(self, frame), cornered = DPCorneredButtonsRow(self, lights, dia);
            if (!NSEqualRects(dia, cornered)) {
                DPAssignSidebarRowFrame(self, dia, cornered, NO);
                if (self.superview) DPSet(self.superview, &DPToolbarHeaderRowKey, self);
                frame = cornered;
            }
        }
    }
    DPCallOriginal(DPToolbarButtonsRow_setFrame, self, frame);
}

static NSView *DPNoteToolbarButtons(NSView *header) {
    NSView *lights = DPFindView(header, ^BOOL(NSView *v) { return DPIsKind(v, DPDiaTrafficLights); });
    NSView *row = lights.superview;
    if (!lights || !row || row == header) return lights;
    DPSet(row, &DPToolbarButtonsKey, lights);
    if (DPHideToolbar.on || DPHideToolbar.progress > 0) {
        if (!DPToolbarRowClasses) {
            NSPointerFunctionsOptions opaque = NSPointerFunctionsOpaqueMemory | NSPointerFunctionsObjectPointerPersonality;
            DPToolbarRowClasses = [NSHashTable hashTableWithOptions:opaque];
        }
        Class cls = row.class;
        if (![DPToolbarRowClasses containsObject:cls]) {
            [DPToolbarRowClasses addObject:cls];
            DPHookClass(cls, @selector(setFrame:), (IMP)DPToolbarButtonsRow_setFrame);
        }
    }
    return lights;
}

static void DPToolbarHeader_layout(NSView *self, SEL _cmd) {
    if (!DPHideToolbar.on && DPHideToolbar.progress <= 0 && !DPGet(self, &DPToolbarHeaderRowKey)) {
        if (DPGet(self, &DPToolbarHeaderRetriesKey)) DPSet(self, &DPToolbarHeaderRetriesKey, nil);
        return DPCallOriginal(DPToolbarHeader_layout, self);
    }
    if (!DPToolbarHeaders) DPToolbarHeaders = [NSHashTable weakObjectsHashTable];
    [DPToolbarHeaders addObject:self];
    CGFloat amount = DPHiddenToolbarHeaderAmount(self.window);
    if (amount <= 0) {
        if (DPGet(self, &DPToolbarHeaderRetriesKey)) DPSet(self, &DPToolbarHeaderRetriesKey, nil);
        NSView *row = DPGet(self, &DPToolbarHeaderRowKey);
        if (row) {
            DPSet(self, &DPToolbarHeaderRowKey, nil);
            NSRect dia = DPSidebarRowDiaFrame(row);
            DPAssignSidebarRowFrame(row, dia, dia, row.superview == self);
        }
        DPCallOriginal(DPToolbarHeader_layout, self);
        return;
    }
    DPNoteToolbarButtons(self);
    DPCallOriginal(DPToolbarHeader_layout, self);
    NSView *lights = DPNoteToolbarButtons(self), *row = (lights && lights.superview && lights.superview != self) ? lights.superview : nil;
    if (!row) {
        for (NSView *sub in self.subviews)
            if ([sub isKindOfClass:NSStackView.class]) { row = sub; break; }
    }
    if (!row || self.hiddenOrHasHiddenAncestor) return;
    NSRect dia = DPSidebarRowDiaFrame(row), base = row.frame, fullTarget = dia;
    BOOL visibleLights = lights && !lights.hiddenOrHasHiddenAncestor;
    if (visibleLights) {
        fullTarget = DPCorneredButtonsRow(row, lights, dia);
    } else if (self.window && !(self.window.styleMask & NSWindowStyleMaskFullScreen) && !DPTabsAtTop(self.window)) {
        NSView *close = [self.window standardWindowButton:NSWindowCloseButton];
        CGFloat closeHeight = close ? NSHeight(close.frame) : 14;
        NSView *frameView = self.window.contentView.superview ?: self.window.contentView;
        if (frameView) {
            CGFloat cornerMidY = NSHeight(frameView.bounds) - (DPTopTabsButtonInset + closeHeight / 2);
            CGFloat lift = cornerMidY - NSMidY([self convertRect:dia toView:nil]);
            if (lift >= 0.5 && lift <= 6.5) fullTarget.origin.y += self.isFlipped ? -lift : lift;
        }
    }
    NSRect target = amount >= 1
        ? fullTarget
        : NSMakeRect(NSMinX(base) + (NSMinX(fullTarget) - NSMinX(base)) * amount,
                     NSMinY(base) + (NSMinY(fullTarget) - NSMinY(base)) * amount,
                     NSWidth(fullTarget), NSHeight(fullTarget));
    DPSet(self, &DPToolbarHeaderRowKey, NSEqualRects(dia, target) ? nil : row);
    DPAssignSidebarRowFrame(row, dia, target, !NSEqualRects(row.frame, target) && DPMayAdjust(row));
    NSUInteger retries = [DPGet(self, &DPToolbarHeaderRetriesKey) unsignedIntegerValue];
    BOOL settled = visibleLights ? DPNearWindowCorner(DPCloseButtonInWindow(lights))
                                 : ([self.window standardWindowButton:NSWindowCloseButton] != nil);
    if (settled) {
        if (retries) DPSet(self, &DPToolbarHeaderRetriesKey, nil);
    } else if (DPHideToolbar.on && self.window && !(self.window.styleMask & NSWindowStyleMaskFullScreen) && retries < 8) {
        DPSet(self, &DPToolbarHeaderRetriesKey, @(retries + 1));
        __weak NSView *header = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ header.needsLayout = YES; });
    }
}

static void DPToolbarHeader_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPToolbarHeader_viewDidMoveToWindow, self);
    if (self.window) {
        if (!DPToolbarHeaders) DPToolbarHeaders = [NSHashTable weakObjectsHashTable];
        [DPToolbarHeaders addObject:self];
        if (DPHideToolbar.on || DPHideToolbar.progress > 0) self.needsLayout = YES;
    }
}

void DPInstallToolbarHeaderHook(void) {
    DPToolbarHeaders = [NSHashTable weakObjectsHashTable];
    NSPointerFunctionsOptions opaque = NSPointerFunctionsOpaqueMemory | NSPointerFunctionsObjectPointerPersonality;
    DPToolbarRowClasses = [NSHashTable hashTableWithOptions:opaque];
    DPHook(DPDiaSidebarHeader, @selector(layout), (IMP)DPToolbarHeader_layout);
    if (objc_getClass(DPDiaSidebarHeader))
        DPHook(DPDiaSidebarHeader, @selector(viewDidMoveToWindow), (IMP)DPToolbarHeader_viewDidMoveToWindow);
}

void DPRelayoutPanes(void) {
    DPRelayoutViews(DPPanes);
    DPRelayoutToolbarHeaders(nil);
    if (!DPHideToolbar.on && DPHideToolbar.progress <= 0)
        for (NSView *corner in DPFindAllViews(DPDiaSidebarCorner)) DPRestoreCorner(corner);
}

void DPApplyRelayoutPanes(DPPatch *patch) { DPRelayoutPanes(); }
