#import "EdgeToEdge.h"
#import "Patches/WindowControlsInSidebar/CornerGap.h"

extern DPPatch DPHideTrafficLights;

const CGFloat DPWindowPadding = 6;
NSHashTable<NSView *> *DPContainers;
static char DPRequestedFrameKey, DPRadiusKey, DPAnimationKey, DPLiftKey, DPHeaderLiftedKey, DPHeaderRetriesKey;
static NSHashTable<NSView *> *DPHeaders;
static Class DPDropClass, DPFlippedClass, DPPlatterClass;

// Dia 1.62 stopped clipping the views above TabPaneDropContainerView and moved the page padding onto its FlippedView;
// 1.61 already has that unmasked FlippedView, while an outer FlippedView under ContentContainerView still clips the page.
static BOOL DPIsDia162PageView(NSView *v) {
    if (!v || !DPDropClass || !DPFlippedClass) return NO;
    if (![v isKindOfClass:DPFlippedClass]) return NO;
    if (DPPlatterClass && [v isKindOfClass:DPPlatterClass]) return NO;
    if (![v.superview isKindOfClass:DPDropClass]) return NO;
    if (v.layer.masksToBounds) return NO;
    NSView *owner = nil;
    for (NSView *a = v.superview; a; a = a.superview)
        if (DPIsKind(a, DPDiaContentContainer)) owner = a;
    if (!owner || owner.layer.masksToBounds) return NO;
    for (NSView *a = v.superview; a && a != owner; a = a.superview)
        if (a.layer.masksToBounds) return NO;
    return YES;
}

NSView *DPPageViewIn(NSView *container) {
    if (!container || !DPDropClass || !DPFlippedClass) return nil;
    return DPFindView(container, ^BOOL(NSView *v) { return DPIsDia162PageView(v); });
}

static void DPClearDropPages(NSView *container) {
    if (!container || !DPDropClass || !DPFlippedClass) return;
    DPFindView(container, ^BOOL(NSView *v) {
        if ([v isKindOfClass:DPFlippedClass] && [v.superview isKindOfClass:DPDropClass]) {
            if (DPGet(v, &DPRequestedFrameKey) || DPGet(v, &DPLiftKey) || DPGet(v, &DPAnimationKey)) {
                [DPContainers removeObject:v];
                DPSet(v, &DPRequestedFrameKey, nil);
                DPSet(v, &DPAnimationKey, nil);
                DPSet(v, &DPLiftKey, nil);
            }
        }
        return NO;
    });
}

NSValue *DPRequestedFrame(NSView *container) {
    return DPGet(container, &DPRequestedFrameKey);
}

static NSEdgeInsets DPGaps(NSView *superview, NSRect frame) {
    NSRect bounds = superview.bounds;
    CGFloat low = NSMinY(frame) - NSMinY(bounds), high = NSMaxY(bounds) - NSMaxY(frame);
    return NSEdgeInsetsMake(superview.isFlipped ? low : high, NSMinX(frame) - NSMinX(bounds), superview.isFlipped ? high : low, NSMaxX(bounds) - NSMaxX(frame));
}

// Dia 1.61 pads the page by 6 pt; 1.62 keeps the container full size and pads the page view by 5 pt.
static BOOL DPIsPadding(CGFloat gap) { return fabs(gap - DPWindowPadding) < 0.5 || fabs(gap - (DPWindowPadding - 1)) < 0.5; }

BOOL DPWindowFullScreen(NSWindow *window) {
    return window && (window.styleMask & NSWindowStyleMaskFullScreen);
}

CGFloat DPEdgeToEdgeAmount(NSView *view) {
    if (DPFullScreenOnly.progress <= 0 || DPWindowFullScreen(view.window)) return DPEdgeToEdge.progress;
    return DPEdgeToEdge.progress * (1 - DPFullScreenOnly.progress);
}

static NSRect DPEdgeToEdgeFrame(NSView *view, NSRect frame, CGFloat amount) {
    NSView *superview = view.superview;
    if (amount == 0 || !superview || DPChatCard(view)) return frame;
    NSEdgeInsets gaps = DPGaps(superview, frame);
    if (DPIsPadding(gaps.left)) frame.origin.x -= amount * gaps.left, frame.size.width += amount * gaps.left;
    if (DPIsPadding(gaps.right)) frame.size.width += amount * gaps.right;
    if (DPIsPadding(gaps.top)) {
        frame.size.height += amount * gaps.top;
        if (superview.isFlipped) frame.origin.y -= amount * gaps.top;
    }
    if (DPIsPadding(gaps.bottom)) {
        frame.size.height += amount * gaps.bottom;
        if (!superview.isFlipped) frame.origin.y -= amount * gaps.bottom;
    }
    return frame;
}

static NSView *DPCornerOwner(NSView *container) {
    if (DPIsKind(container, DPDiaContentContainer)) return container;
    for (NSView *view = container.superview; view; view = view.superview)
        if (DPIsKind(view, DPDiaContentContainer)) return view;
    for (NSView *view = container; view; view = view.superview)
        if (DPIvar(view, "cornerRadius")) return view;
    return nil;
}

static CGFloat DPOwnerCornerRadius(NSView *container) {
    NSView *owner = DPCornerOwner(container);
    CGFloat *radius = owner ? DPIvar(owner, "cornerRadius") : NULL;
    return radius ? [DPDiaValue(owner, &DPRadiusKey, @(*radius)) doubleValue] : 0;
}

CGFloat DPBaseCornerRadius(NSView *container) {
    CALayer *layer = DPRoundedContent(container).layer;
    NSArray *saved = layer ? DPGet(layer, &DPRoundedBaseKey) : nil;
    if (saved) return [saved[0] doubleValue];
    if (layer && layer.cornerRadius > 0) return layer.cornerRadius;
    return DPOwnerCornerRadius(container);
}

// Dia 1.62 clips its pages at 12 pt inside a container that reports 10 pt, so each clip layer grows from its own stock radius
// to meet the window's corner (the container's radius plus the padding) as the page closes, then by the window's growth.
static BOOL DPSyncLayerRadius(CALayer *layer, CGFloat closed, CGFloat windowBase, CGFloat growth, BOOL restoring) {
    if (!layer) return NO;
    if (restoring) {
        NSArray *saved = DPGet(layer, &DPRoundedBaseKey);
        if (!saved) return NO;
        CGFloat layerBase = [saved[0] doubleValue];
        DPSet(layer, &DPRoundedBaseKey, nil);
        if (fabs(layer.cornerRadius - layerBase) <= 0.001) return NO;
        DPWithoutAnimation(^{ layer.cornerRadius = layerBase; });
        return YES;
    }
    CGFloat layerBase = [DPDiaValue(layer, &DPRoundedBaseKey, @(layer.cornerRadius)) doubleValue];
    CGFloat layerInset = closed * MAX(0, windowBase - layerBase);
    CGFloat layerTarget = MAX(0, layerBase + layerInset + growth);
    DPOverride(layer, &DPRoundedBaseKey, @(layerBase), @(layerTarget));
    if (fabs(layer.cornerRadius - layerTarget) <= 0.001) return NO;
    DPWithoutAnimation(^{ layer.cornerRadius = layerTarget; });
    return YES;
}

// Calls `block` for each pane frame and platter under `view`, without walking into their web content.
static void DPEachPaneOrPlatter(NSView *view, Class pane, Class platter, void (^block)(NSView *)) {
    for (NSView *sub in view.subviews) {
        if ((pane && [sub isKindOfClass:pane]) || (platter && [sub isKindOfClass:platter])) block(sub);
        else DPEachPaneOrPlatter(sub, pane, platter, block);
    }
}

static BOOL DPClipsCorners(CALayer *layer) {
    return layer.masksToBounds && (layer.cornerRadius > 0 || DPLayerHasSavedRadius(layer));
}

// `closed` is how far the page has closed its padding, 0 to 1.
static void DPSetCornerRadius(NSView *container, CGFloat closed, BOOL markNeedsLayout) {
    NSView *owner = DPCornerOwner(container);
    CGFloat *radius = owner ? DPIvar(owner, "cornerRadius") : NULL;
    if (!radius) return;
    CGFloat growth = DPWindowCornerGrowth(container.window);
    BOOL restoring = closed == 0 && growth == 0;
    if (restoring && !DPGet(owner, &DPRadiusKey)) return;
    CGFloat base = DPOwnerCornerRadius(container), windowBase = base + DPWindowPadding;
    CGFloat target = MAX(0, base + closed * DPWindowPadding + growth);
    // Kept even when it lands back on Dia's radius, since the clip layers may not and restoring is keyed on it.
    if (!restoring) DPOverride(owner, &DPRadiusKey, @(base), @(target));
    else if (DPGet(owner, &DPRadiusKey)) DPSet(owner, &DPRadiusKey, nil);
    __block BOOL changed = *radius != target;
    *radius = target;
    changed |= DPSyncLayerRadius(DPRoundedContent(container).layer, closed, windowBase, growth, restoring);
    // Dia 1.62 clips each pane of a split on its own, and the platter behind a split has its own radius too.
    NSView *searchRoot = DPPageViewIn(owner) ?: container;
    DPEachPaneOrPlatter(owner, objc_getClass(DPDiaPaneFrame), DPPlatterClass, ^(NSView *view) {
        if (DPPlatterClass && [view isKindOfClass:DPPlatterClass]) {
            CALayer *layer = view.layer;
            if (!DPClipsCorners(layer) || (growth == 0 && !DPLayerHasSavedRadius(layer))) return;
            changed |= DPSyncLayerRadius(layer, 0, windowBase, growth, restoring || growth == 0);
            return;
        }
        if (view != searchRoot && ![view isDescendantOf:searchRoot]) return;
        for (NSView *clip in view.subviews) {
            if (!DPClipsCorners(clip.layer)) continue;
            changed |= DPSyncLayerRadius(clip.layer, closed, windowBase, growth, restoring);
            break;
        }
    });
    if (changed && markNeedsLayout) container.needsLayout = YES;
}

void DPSyncCornerRadius(NSView *container) {
    BOOL active = DPEdgeToEdgeActive();
    NSView *owner = DPCornerOwner(container);
    if (!active && !DPGet(owner, &DPRadiusKey)) return;
    NSValue *requested = DPRequestedFrame(container);
    if (!requested) {
        if (!DPWindowCorners.on) return;
        CGFloat closed = 0;
        if (active && container.superview && !DPChatCard(container)) {
            NSEdgeInsets gaps = DPGaps(container.superview, container.frame);
            if (fabs(gaps.right) <= 0.5 && fabs(gaps.bottom) <= 0.5) closed = DPEdgeToEdgeAmount(container);
        }
        DPSetCornerRadius(container, closed, NO);
        return;
    }
    CGFloat amount = active ? DPEdgeToEdgeAmount(container) : 0;
    NSRect dia = requested.rectValue;
    NSRect adjusted = amount > 0 ? DPEdgeToEdgeFrame(container, dia, amount) : dia;
    DPSetCornerRadius(container, NSEqualRects(adjusted, dia) ? 0 : amount, NO);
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

static void DPRelayoutHeaders(NSWindow *window) {
    for (NSView *header in DPHeaders.allObjects)
        if (header.window == window) header.needsLayout = YES;
}

// The sidebar headers line their row up with the toolbar beside them, so lay them out again when that toolbar moves.
static void DPNoteLift(NSView *container, CGFloat lift) {
    if (fabs([DPGet(container, &DPLiftKey) doubleValue] - lift) < 0.01) return;
    DPSet(container, &DPLiftKey, lift > 0 ? @(lift) : nil);
    DPRelayoutHeaders(container.window);
}

static NSRect DPPrepareFrame(NSView *self, NSRect frame, BOOL *recordingOut) {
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
        DPSetCornerRadius(self, NSEqualRects(adjusted, frame) ? 0 : amount, YES);
        DPNoteLift(self, DPTopLift(self, frame, adjusted));
    }
    *recordingOut = recording;
    return adjusted;
}

static void DPContainer_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    if (!DPEdgeToEdgeActive() && !DPGet(self, &DPRequestedFrameKey) && !DPGet(self, &DPAnimationKey) && !DPGet(self, &DPLiftKey)) {
        DPCallOriginal(DPContainer_setFrame, self, frame);
        return;
    }
    // 1.62 puts the padded page view inside this container; that view carries the frame adjustment instead.
    if (DPPageViewIn(self)) {
        if (DPGet(self, &DPRequestedFrameKey) || DPGet(self, &DPLiftKey)) {
            [DPContainers removeObject:self];
            DPSet(self, &DPRequestedFrameKey, nil);
            DPSet(self, &DPAnimationKey, nil);
            DPSet(self, &DPLiftKey, nil);
        }
        // The outer container moves with the sidebar even when the page's local origin stays put.
        CGFloat x = NSMinX(self.frame);
        DPCallOriginal(DPContainer_setFrame, self, frame);
        if (fabs(x - NSMinX(self.frame)) >= 0.5) DPRelayoutHeaders(self.window);
        return;
    }
    DPClearDropPages(self);
    BOOL recording = NO;
    NSRect adjusted = DPPrepareFrame(self, frame, &recording);
    CGFloat wasX = NSMinX(self.frame);
    DPCallOriginal(DPContainer_setFrame, self, adjusted);
    if (recording) DPApplySquareCorners(self);
    if (recording && fabs(wasX - NSMinX(adjusted)) >= 0.5 && DPGet(self, &DPLiftKey)) DPRelayoutHeaders(self.window);
}

static void DPPage_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    if (!DPIsDia162PageView(self)) {
        if (DPGet(self, &DPRequestedFrameKey) || DPGet(self, &DPLiftKey)) {
            [DPContainers removeObject:self];
            DPSet(self, &DPRequestedFrameKey, nil);
            DPSet(self, &DPAnimationKey, nil);
            DPSet(self, &DPLiftKey, nil);
        }
        DPCallOriginal(DPPage_setFrame, self, frame);
        return;
    }
    BOOL recording = NO;
    NSRect adjusted = DPPrepareFrame(self, frame, &recording);
    CGFloat wasX = NSMinX(self.frame);
    DPCallOriginal(DPPage_setFrame, self, adjusted);
    if (recording) DPApplySquareCorners(self);
    if (recording && fabs(wasX - NSMinX(adjusted)) >= 0.5 && DPGet(self, &DPLiftKey)) DPRelayoutHeaders(self.window);
}

// The leftmost toolbar in this window whose web content Edge-to-Edge lifted, and how far it went. At launch Dia lifts
// the content before it puts the toolbar inside, so `lifted` reports content lifted without one.
static NSView *DPLiftedToolbar(NSWindow *window, CGFloat *lift, BOOL *lifted) {
    NSView *best = nil;
    CGFloat bestX = CGFLOAT_MAX;
    for (NSView *container in DPContainers.allObjects) {
        CGFloat moved = [DPGet(container, &DPLiftKey) doubleValue];
        if (container.window != window || moved < 0.5 || container.hiddenOrHasHiddenAncestor) continue;
        *lifted = YES;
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

// Dia centres each header's row (window buttons, sidebar toggle, profile label) on the toolbar beside it, so when the toolbar
// goes up with the web content the row follows it, and goes left as far, keeping one inset from the window's corner with the
// sidebar open or closed. In full screen only the closed sidebar's row follows.
static void DPHeader_layout(NSView *self, SEL _cmd) {
    BOOL edge = DPEdgeToEdgeActive(), closed = edge && DPIsCornerHeader(self) && DPSidebarClosed(self);
    if (edge) [DPHeaders addObject:self];
    if (!edge || (!closed && (self.window.styleMask & NSWindowStyleMaskFullScreen))) {
        if (DPGet(self, &DPHeaderRetriesKey)) DPSet(self, &DPHeaderRetriesKey, nil);
        if (!DPGet(self, &DPHeaderLiftedKey)) return DPCallOriginal(DPHeader_layout, self);
        DPSet(self, &DPHeaderLiftedKey, nil);
        NSStackView *row = DPHeaderRow(self);
        NSRect dia = DPSidebarRowDiaFrame(row);
        DPAssignSidebarRowFrame(row, dia, dia, YES);
        DPCallOriginal(DPHeader_layout, self);
        return;
    }
    DPCallOriginal(DPHeader_layout, self);
    NSStackView *row = DPHeaderRow(self);
    if (!row || self.hiddenOrHasHiddenAncestor) return;
    NSRect dia = DPSidebarRowDiaFrame(row);
    CGFloat moved = 0, lift = 0;
    BOOL lifted = NO;
    NSView *bar = DPLiftedToolbar(self.window, &moved, &lifted);
    NSRect barInWindow = bar ? [bar convertRect:bar.bounds toView:nil] : NSZeroRect;
    NSRect rowInWindow = [self convertRect:dia toView:nil];
    // The open sidebar's row sits beside the toolbar, not over it.
    if (bar && (!closed || NSIntersectsRect(rowInWindow, barInWindow))) lift = DPRowLift(rowInWindow, barInWindow, moved);
    NSRect target = dia;
    target.origin.y += self.isFlipped ? -lift : lift;
    // Hide Window Controls owns the row's x.
    if (!DPHideTrafficLights.on) target.origin.x -= MIN(lift, MAX(0, NSMinX(dia)));
    DPSet(self, &DPHeaderLiftedKey, lift > 0 ? @YES : nil);
    NSRect before = row.frame;
    DPAssignSidebarRowFrame(row, dia, target, !NSEqualRects(row.frame, target) && DPMayAdjust(row));
    if (DPIsCornerHeader(self) && !NSEqualRects(before, row.frame)) DPRelayoutToolbars();
    NSUInteger retries = [DPGet(self, &DPHeaderRetriesKey) unsignedIntegerValue];
    BOOL settled = bar || !lifted;
    if (settled) {
        if (retries) DPSet(self, &DPHeaderRetriesKey, nil);
    } else if (self.window && retries < 8) {
        DPSet(self, &DPHeaderRetriesKey, @(retries + 1));
        __weak NSView *header = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ header.needsLayout = YES; });
    }
}

void DPRelayoutContainers(void) {
    // The hooks only record containers and headers while the tweak is on.
    for (NSView *container in DPFindViews(DPDiaContentContainer)) {
        NSView *page = DPPageViewIn(container);
        if (page) {
            [DPContainers removeObject:container];
            [DPContainers addObject:page];
        } else {
            DPClearDropPages(container);
            [DPContainers addObject:container];
        }
    }
    // Setting a frame re-enters the hook, which adds to DPContainers, so walk a snapshot.
    for (NSView *container in DPContainers.allObjects) {
        NSValue *requested = DPRequestedFrame(container);
        container.frame = requested ? requested.rectValue : container.frame;
        container.needsLayout = container.needsDisplay = YES;
        DPRestyleContainer(container);
    }
    for (NSView *header in DPFindViews(DPDiaSidebarHeader)) [DPHeaders addObject:header];
    for (NSView *header in DPHeaders.allObjects) header.needsLayout = YES;
    // Dia places toolbar buttons in window coordinates but lays the toolbar out again only when it resizes.
    for (NSView *bar in DPFindViews(DPDiaToolbar)) bar.needsLayout = YES;
}

static NSString *DPVerifyEdgeToEdge(DPPatch *patch) {
    NSArray<NSView *> *containers = DPFindViews(DPDiaContentContainer);
    if (!containers.count) return @"no web content found";
    for (NSView *container in containers) {
        NSView *page = DPPageViewIn(container), *subject = page ?: container;
        NSValue *requested = DPRequestedFrame(subject);
        if (!requested) {
            if (patch->on) return @"never saw Dia place the web content";
            continue;
        }
        // A Dia 1.62 split clips each pane on its own, so the page's two outer edges can be different layers.
        CALayer *left = nil, *right = nil;
        DPEdgeClips(container, &left, &right);
        BOOL square = (patch->on && DPFullScreen(container)) || (DPWindowCorners.on && right && right.cornerRadius < 0.5);
        if (left && right && (DPCornersRound(right, YES) == square || (!DPSidebarPage(container) && DPCornersRound(left, NO) == square)))
            return square ? @"corners stay round in full screen" : @"corners are square out of full screen";
        if (!patch->on || DPEdgeToEdgeAmount(subject) == 0 || DPChatCard(subject)) {
            if (!NSEqualRects(subject.frame, requested.rectValue)) return @"web content isn't where Dia put it";
            continue;
        }
        NSEdgeInsets gaps = DPGaps(subject.superview, subject.frame);
        if (fabs(gaps.right) > 0.5 || fabs(gaps.bottom) > 0.5) return @"web content doesn't reach the window's edge";
        if (DPIsPadding(gaps.top) || DPIsPadding(gaps.left)) return @"padding left around web content";
    }
    return nil;
}

// Checks the page corners Window Corners sets, which Edge-to-Edge's own check can't: they change with the window's radius out of full screen.
NSString *DPVerifyWindowPageCorners(NSWindow *window) {
    if (!window || DPWindowFullScreen(window)) return nil;
    for (NSView *container in DPFindViews(DPDiaContentContainer)) {
        if (container.window != window || container.hiddenOrHasHiddenAncestor) continue;
        NSView *subject = DPPageViewIn(container) ?: container;
        NSValue *requested = DPRequestedFrame(subject);
        if (!requested) {
            if (DPWindowCorners.on && DPWindowCornerGrowth(window) != 0) return @"never saw Dia place the web content";
            continue;
        }
        if (DPChatCard(subject)) continue;
        CALayer *left = nil, *right = nil;
        DPEdgeClips(container, &left, &right);
        if (!left) continue;
        CGFloat amount = (DPEdgeToEdge.on || DPEdgeToEdge.progress > 0) ? DPEdgeToEdgeAmount(subject) : 0;
        NSRect dia = requested.rectValue, adjusted = amount > 0 ? DPEdgeToEdgeFrame(subject, dia, amount) : dia;
        CGFloat closed = NSEqualRects(adjusted, dia) ? 0 : amount;
        CGFloat windowBase = DPOwnerCornerRadius(subject) + DPWindowPadding;
        CALayer *clips[] = { left, right != left ? right : nil };
        for (size_t i = 0; i < 2; i++) {
            CALayer *layer = clips[i];
            if (!layer) continue;
            NSArray *saved = DPGet(layer, &DPRoundedBaseKey);
            CGFloat layerBase = saved ? [saved[0] doubleValue] : layer.cornerRadius;
            CGFloat expected = MAX(0, layerBase + closed * MAX(0, windowBase - layerBase) + DPWindowCornerGrowth(window));
            if (fabs(layer.cornerRadius - expected) > 0.5)
                return DPWindowCorners.on ? @"web page corners aren’t concentric with the window" : @"web page corners keep the chosen radius";
        }
    }
    return nil;
}

static void DPInstallEdgeToEdge(void) {
    DPContainers = [NSHashTable weakObjectsHashTable];
    DPHeaders = [NSHashTable weakObjectsHashTable];
    DPDropClass = objc_getClass(DPDiaDropContainer);
    DPFlippedClass = objc_getClass(DPDiaFlippedView);
    DPPlatterClass = objc_getClass(DPDiaWorkspacePlatter);
    DPHook(DPDiaContentContainer, @selector(setFrame:), (IMP)DPContainer_setFrame);
    if (DPDropClass && DPFlippedClass) DPHook(DPDiaFlippedView, @selector(setFrame:), (IMP)DPPage_setFrame);
    DPHook(DPDiaSidebarHeader, @selector(layout), (IMP)DPHeader_layout);
    DPInstallCornerGap();
    DPInstallRestyle();
    DPInstallPopover();
}

DP_PATCH(DPEdgeToEdge) {
    .key = @"edgeToEdge",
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
