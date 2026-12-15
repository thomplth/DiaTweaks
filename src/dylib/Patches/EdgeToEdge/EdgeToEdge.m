#import "EdgeToEdge.h"

const CGFloat DPWindowPadding = 6;
// Dia 1.62 pads the page inside the window by TabPaneLayoutViewController.paneSpacing instead.
static const CGFloat DPPaneSpacing = 5;
NSHashTable<NSView *> *DPContainers;
static char DPRequestedFrameKey, DPRadiusKey, DPAnimationKey, DPLiftKey, DPHeaderLiftedKey, DPHeaderRetriesKey;
static NSHashTable<NSView *> *DPHeaders, *DPPaneSlots;

NSValue *DPRequestedFrame(NSView *container) {
    return DPGet(container, &DPRequestedFrameKey);
}

static NSEdgeInsets DPGaps(NSView *superview, NSRect frame) {
    NSRect bounds = superview.bounds;
    CGFloat low = NSMinY(frame) - NSMinY(bounds), high = NSMaxY(bounds) - NSMaxY(frame);
    return NSEdgeInsetsMake(superview.isFlipped ? low : high, NSMinX(frame) - NSMinX(bounds), superview.isFlipped ? high : low, NSMaxX(bounds) - NSMaxX(frame));
}

static BOOL DPIsGap(CGFloat gap, CGFloat padding) { return fabs(gap - padding) < 0.5; }

BOOL DPWindowFullScreen(NSWindow *window) {
    return window && (window.styleMask & NSWindowStyleMaskFullScreen);
}

CGFloat DPEdgeToEdgeAmount(NSView *view) {
    if (DPFullScreenOnly.progress <= 0 || DPWindowFullScreen(view.window)) return DPEdgeToEdge.progress;
    return DPEdgeToEdge.progress * (1 - DPFullScreenOnly.progress);
}

static NSRect DPCloseGaps(NSView *superview, NSRect frame, NSEdgeInsets gaps, CGFloat padding, CGFloat amount) {
    CGFloat inset = amount * padding;
    if (inset == 0) return frame;
    if (DPIsGap(gaps.left, padding)) frame.origin.x -= inset, frame.size.width += inset;
    if (DPIsGap(gaps.right, padding)) frame.size.width += inset;
    if (DPIsGap(gaps.top, padding)) {
        frame.size.height += inset;
        if (superview.isFlipped) frame.origin.y -= inset;
    }
    if (DPIsGap(gaps.bottom, padding)) {
        frame.size.height += inset;
        if (!superview.isFlipped) frame.origin.y -= inset;
    }
    return frame;
}

static NSRect DPEdgeToEdgeFrame(NSView *view, NSRect frame, CGFloat amount) {
    NSView *superview = view.superview;
    if (amount == 0 || !superview || DPChatCard(view)) return frame;
    return DPCloseGaps(superview, frame, DPGaps(superview, frame), DPWindowPadding, amount);
}

static NSView *DPEnclosingContainer(NSView *view) {
    Class container = objc_getClass(DPDiaContentContainer);
    while (view && ![view isKindOfClass:container]) view = view.superview;
    return view;
}

// A pane's gaps to the page around it. The split spacing between two panes, or beside the docked chat, isn't one.
static NSEdgeInsets DPPaneGaps(NSView *slot, NSRect frame) {
    NSView *page = DPEnclosingContainer(slot.superview);
    if (!page) return NSEdgeInsetsMake(-1, -1, -1, -1);
    return DPGaps(page, [slot.superview convertRect:frame toView:page]);
}

CGFloat DPBaseCornerRadius(NSView *container) {
    CGFloat *radius = DPIvar(container, "cornerRadius");
    return radius ? [DPDiaValue(container, &DPRadiusKey, @(*radius)) doubleValue] : 0;
}

static void DPSetCornerRadius(NSView *container, CGFloat inset, BOOL markNeedsLayout) {
    CGFloat *radius = DPIvar(container, "cornerRadius");
    if (!radius) return;
    CGFloat growth = DPWindowCornerGrowth(container.window);
    if (inset == 0 && growth == 0 && !DPGet(container, &DPRadiusKey)) return;
    CGFloat base = DPBaseCornerRadius(container), target = MAX(0, base + inset + growth);
    if (target != base) DPOverride(container, &DPRadiusKey, @(base), @(target));
    else if (DPGet(container, &DPRadiusKey)) DPSet(container, &DPRadiusKey, nil);
    CALayer *layer = DPRoundedContent(container).layer;
    BOOL changed = *radius != target;
    *radius = target;
    if (layer && layer.cornerRadius != target) {
        DPWithoutAnimation(^{ layer.cornerRadius = target; });
        changed = YES;
    }
    if (changed && markNeedsLayout) container.needsLayout = YES;
}

void DPSyncCornerRadius(NSView *container) {
    BOOL active = DPEdgeToEdgeActive();
    if (!active && !DPGet(container, &DPRadiusKey)) return;
    NSValue *requested = DPRequestedFrame(container);
    if (!requested) return;
    CGFloat amount = active ? DPEdgeToEdgeAmount(container) : 0;
    NSRect dia = requested.rectValue;
    NSRect adjusted = amount > 0 ? DPEdgeToEdgeFrame(container, dia, amount) : dia;
    DPSetCornerRadius(container, NSEqualRects(adjusted, dia) ? 0 : amount * DPWindowPadding, NO);
}

void DPAnimateLayer(NSView *container, CALayer *layer, NSString *key, id value) {
    NSArray *animation = DPGet(container, &DPAnimationKey);
    CFTimeInterval remaining = [animation.firstObject doubleValue] - CACurrentMediaTime();
    id from = [layer.presentationLayer valueForKey:key];
    DPWithoutAnimation(^{ [layer setValue:value forKey:key]; });
    if (remaining <= 0 || !from || [from isEqual:value]) return;
    CABasicAnimation *move = [CABasicAnimation animationWithKeyPath:key];
    move.fromValue = from;
    move.toValue = value;
    move.duration = remaining;
    move.timingFunction = animation.lastObject;
    [layer addAnimation:move forKey:key];
}

// How far Edge-to-Edge lifted this web content's top, which carries the toolbar with it.
static CGFloat DPTopLift(NSView *container, NSRect requested, NSRect frame) {
    return container.superview.isFlipped ? NSMinY(requested) - NSMinY(frame) : NSMaxY(frame) - NSMaxY(requested);
}

// The sidebar headers line their row up with the toolbar beside them, so lay them out again when that toolbar moves.
static void DPNoteLift(NSView *container, CGFloat lift) {
    if (fabs([DPGet(container, &DPLiftKey) doubleValue] - lift) < 0.01) return;
    DPSet(container, &DPLiftKey, lift > 0 ? @(lift) : nil);
    for (NSView *header in DPHeaders.allObjects)
        if (header.window == container.window) header.needsLayout = YES;
}

static void DPContainer_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    BOOL active = DPEdgeToEdgeActive();
    if (active) {
        NSAnimationContext *context = NSAnimationContext.currentContext;
        if (context.allowsImplicitAnimation || CATransaction.animationDuration > 0) {
            CFTimeInterval duration = context.duration ?: CATransaction.animationDuration;
            CAMediaTimingFunction *timing = context.timingFunction ?: [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionDefault];
            DPSet(self, &DPAnimationKey, @[ @(CACurrentMediaTime() + duration), timing ]);
        }
    } else if (DPGet(self, &DPAnimationKey)) {
        DPSet(self, &DPAnimationKey, nil);
    }
    // Only a live override needs Dia's frame kept: otherwise this is one NSValue and one associated write per frame set.
    BOOL recording = active || DPGet(self, &DPRequestedFrameKey) || DPGet(self, &DPAnimationKey);
    if (recording) {
        DPSet(self, &DPRequestedFrameKey, @(frame));
        [DPContainers addObject:self];
    }
    CGFloat amount = active && DPMayAdjust(self) ? DPEdgeToEdgeAmount(self) : 0;
    NSRect adjusted = amount > 0 ? DPEdgeToEdgeFrame(self, frame, amount) : frame;
    if (recording) {
        DPSetCornerRadius(self, NSEqualRects(adjusted, frame) ? 0 : amount * DPWindowPadding, YES);
        DPNoteLift(self, DPTopLift(self, frame, adjusted));
    }
    DPCallOriginal(DPContainer_setFrame, self, adjusted);
    if (recording) DPApplySquareCorners(self);
}

static void DPPaneSlot_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    if (!DPIsKind(self.superview, DPDiaPaneDropContainer)) return DPCallOriginal(DPPaneSlot_setFrame, self, frame);
    BOOL active = DPEdgeToEdgeActive();
    BOOL recording = active || DPGet(self, &DPRequestedFrameKey);
    if (recording) {
        DPSet(self, &DPRequestedFrameKey, @(frame));
        [DPPaneSlots addObject:self];
    }
    CGFloat amount = active && DPMayAdjust(self) ? DPEdgeToEdgeAmount(self) : 0;
    NSRect adjusted = amount > 0 ? DPCloseGaps(self.superview, frame, DPPaneGaps(self, frame), DPPaneSpacing, amount) : frame;
    if (recording) DPNoteLift(self, DPTopLift(self, frame, adjusted));
    DPCallOriginal(DPPaneSlot_setFrame, self, adjusted);
}

// The leftmost toolbar in this window whose web content Edge-to-Edge lifted, and how far it went.
static NSView *DPLiftedToolbar(NSWindow *window, CGFloat *lift) {
    NSView *best = nil;
    CGFloat bestX = CGFLOAT_MAX;
    for (NSView *container in [DPContainers.allObjects arrayByAddingObjectsFromArray:DPPaneSlots.allObjects]) {
        CGFloat moved = [DPGet(container, &DPLiftKey) doubleValue];
        if (container.window != window || moved < 0.5 || container.hiddenOrHasHiddenAncestor) continue;
        CGFloat x = NSMinX([container convertRect:container.bounds toView:nil]);
        if (x >= bestX) continue;
        NSView *bar = DPFindView(container, ^BOOL(NSView *v) {
            return DPIsKind(v, DPDiaToolbar) && !v.hiddenOrHasHiddenAncestor && v.alphaValue > 0
                && (!v.superview || NSIntersectsRect(v.frame, v.superview.bounds));
        });
        if (bar) best = bar, bestX = x, *lift = moved;
    }
    return best;
}

CGFloat DPRowLift(NSRect row, NSRect toolbar, CGFloat moved) {
    CGFloat lift = NSMidY(toolbar) - NSMidY(row);
    return lift >= 0.5 && lift <= moved + 0.5 ? lift : 0;
}

// In the sidebar layout Dia centres each header's row (window buttons, sidebar toggle, profile label) on the toolbar beside
// it, so when the toolbar goes up with the web content, the row follows it: to the toolbar's centre, never past its lift.
static void DPHeader_layout(NSView *self, SEL _cmd) {
    BOOL active = DPEdgeToEdgeActive() && !(self.window.styleMask & NSWindowStyleMaskFullScreen);
    if (!active) {
        if (DPGet(self, &DPHeaderRetriesKey)) DPSet(self, &DPHeaderRetriesKey, nil);
        if (!DPGet(self, &DPHeaderLiftedKey)) return DPCallOriginal(DPHeader_layout, self);
        DPSet(self, &DPHeaderLiftedKey, nil);
        for (NSView *sub in self.subviews) {
            if (![sub isKindOfClass:NSStackView.class]) continue;
            NSRect dia = DPSidebarRowDiaFrame(sub);
            DPAssignSidebarRowFrame(sub, dia, dia, YES);
            break;
        }
        DPCallOriginal(DPHeader_layout, self);
        return;
    }
    DPCallOriginal(DPHeader_layout, self);
    [DPHeaders addObject:self];
    NSStackView *row = nil;
    for (NSView *sub in self.subviews)
        if ([sub isKindOfClass:NSStackView.class]) { row = (NSStackView *)sub; break; }
    if (!row || self.hiddenOrHasHiddenAncestor) return;
    NSRect dia = DPSidebarRowDiaFrame(row);
    CGFloat moved = 0, lift = 0;
    NSView *bar = DPLiftedToolbar(self.window, &moved);
    if (bar) lift = DPRowLift([self convertRect:dia toView:nil], [bar convertRect:bar.bounds toView:nil], moved);
    NSRect target = dia;
    target.origin.y += self.isFlipped ? -lift : lift;
    DPSet(self, &DPHeaderLiftedKey, lift > 0 ? @YES : nil);
    DPAssignSidebarRowFrame(row, dia, target, !NSEqualRects(row.frame, target) && DPMayAdjust(row));
    NSUInteger retries = [DPGet(self, &DPHeaderRetriesKey) unsignedIntegerValue];
    BOOL settled = !bar || lift > 0 || moved <= 0;
    if (settled) {
        if (retries) DPSet(self, &DPHeaderRetriesKey, nil);
    } else if (self.window && retries < 8) {
        DPSet(self, &DPHeaderRetriesKey, @(retries + 1));
        __weak NSView *header = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ header.needsLayout = YES; });
    }
}

static NSArray<NSView *> *DPFindPaneSlots(void) {
    NSMutableArray<NSView *> *slots = [NSMutableArray new];
    for (NSView *pane in DPFindViews(DPDiaPaneFrame))
        if (DPIsKind(pane.superview.superview, DPDiaPaneDropContainer)) [slots addObject:pane.superview];
    return slots;
}

void DPRelayoutContainers(void) {
    // Setting a frame re-enters the hook, which adds to DPContainers, so walk a snapshot.
    for (NSView *container in DPContainers.allObjects) {
        NSValue *requested = DPRequestedFrame(container);
        if (requested) container.frame = requested.rectValue;
        container.needsLayout = container.needsDisplay = YES;
        DPRestyleContainer(container);
    }
    for (NSView *slot in DPFindPaneSlots()) [DPPaneSlots addObject:slot];
    for (NSView *slot in DPPaneSlots.allObjects) {
        NSValue *requested = DPRequestedFrame(slot);
        slot.frame = requested ? requested.rectValue : slot.frame;
    }
    for (NSView *header in DPHeaders.allObjects) header.needsLayout = YES;
}

static NSString *DPVerifyEdgeToEdge(DPPatch *patch) {
    NSArray<NSView *> *containers = DPFindViews(DPDiaContentContainer);
    if (!containers.count) return @"no web content found";
    for (NSView *container in containers) {
        NSValue *requested = DPRequestedFrame(container);
        if (!requested) {
            if (patch->on) return @"never saw Dia place the web content";
            continue;
        }
        CALayer *layer = DPRoundedContent(container).layer;
        BOOL square = patch->on && DPFullScreen(container);
        if (layer && (DPCornersRound(layer, YES) == square || (!DPSidebarPage(container) && DPCornersRound(layer, NO) == square)))
            return square ? @"corners stay round in full screen" : @"corners are square out of full screen";
        if (!patch->on || DPEdgeToEdgeAmount(container) == 0 || DPChatCard(container)) {
            if (!NSEqualRects(container.frame, requested.rectValue)) return @"web content isn't where Dia put it";
            continue;
        }
        NSEdgeInsets gaps = DPGaps(container.superview, container.frame);
        if (fabs(gaps.right) > 0.5 || fabs(gaps.bottom) > 0.5) return @"web content doesn't reach the window's edge";
        if (fabs(gaps.top - DPWindowPadding) < 0.5 || fabs(gaps.left - DPWindowPadding) < 0.5) return @"padding left around web content";
    }
    for (NSView *slot in DPFindPaneSlots()) {
        NSValue *requested = DPRequestedFrame(slot);
        if (!requested) {
            if (patch->on) return @"never saw Dia place a tab pane";
            continue;
        }
        if (!patch->on || DPEdgeToEdgeAmount(slot) == 0) {
            if (!NSEqualRects(slot.frame, requested.rectValue)) return @"tab pane isn't where Dia put it";
            continue;
        }
        NSEdgeInsets gaps = DPPaneGaps(slot, slot.frame);
        if (DPIsGap(gaps.top, DPPaneSpacing) || DPIsGap(gaps.left, DPPaneSpacing) || DPIsGap(gaps.right, DPPaneSpacing) || DPIsGap(gaps.bottom, DPPaneSpacing))
            return @"padding left around a tab pane";
    }
    return nil;
}

static void DPInstallEdgeToEdge(void) {
    DPContainers = [NSHashTable weakObjectsHashTable];
    DPHeaders = [NSHashTable weakObjectsHashTable];
    DPPaneSlots = [NSHashTable weakObjectsHashTable];
    DPHook(DPDiaContentContainer, @selector(setFrame:), (IMP)DPContainer_setFrame);
    // Dia 1.62's tab panes sit in plain FlippedViews, so this checks each one's superview before anything else.
    if (objc_getClass(DPDiaPaneDropContainer)) DPHook(DPDiaFlippedView, @selector(setFrame:), (IMP)DPPaneSlot_setFrame);
    DPHook(DPDiaSidebarHeader, @selector(layout), (IMP)DPHeader_layout);
    DPInstallRestyle();
    DPInstallPopover();
}

DP_PATCH(DPEdgeToEdge) {
    .key = @"edgeToEdge",
    .defaultOn = YES,
    .order = 10,
    .title = @"Edge-to-Edge Web Pages",
    .detail = @"Remove the padding between web pages and the window edge.",
    .symbol = @"arrow.up.left.and.arrow.down.right.rectangle.fill arrow.up.left.and.arrow.down.right.square.fill",
    .tint = @"systemBlueColor",
    .section = @"Page",
    .classes = DPClasses(DPDiaContentContainer, DPDiaShadowView),
    .install = DPInstallEdgeToEdge,
    .relayout = DPRelayoutContainers,
    .verify = DPVerifyEdgeToEdge,
};
