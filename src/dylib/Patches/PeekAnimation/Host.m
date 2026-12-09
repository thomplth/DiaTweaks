#import "Patches/PeekAnimation/PeekAnimation.h"
#import <pthread.h>

static char DPPeekStateKey;

@implementation DPPeekDimView
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

@implementation DPPeekState
- (BOOL)opening { return self.warp == DPPeekWarpOpen || self.warp == DPPeekWarpOpening; }
- (BOOL)active { return self.warp == DPPeekWarpOpening || self.warp == DPPeekWarpClosing; }
- (BOOL)flying { return self.active && CACurrentMediaTime() - self.startedAt < self.duration; }
- (BOOL)handedOff { return self.handoff == DPPeekHandedOff; }
@end

enum { DPPeekIvarTransition, DPPeekIvarCard, DPPeekIvarContainer, DPPeekIvarSource, DPPeekIvarExpanded, DPPeekIvarAnimating, DPPeekIvarFrame,
       DPPeekIvarSourceRect, DPPeekIvarSourceRadius, DPPeekIvarProgress, DPPeekIvarContent, DPPeekIvars };

static const struct {
    const char *name, *fallback;
} DPPeekIvarNames[DPPeekIvars] = {
    {"transitionView", "$__lazy_storage_$_transitionView"},
    {"cardView", "$__lazy_storage_$_cardView"},
    {"contentContainerView", "$__lazy_storage_$_contentContainerView"},
    {"transitionSourceImageView", "$__lazy_storage_$_transitionSourceImageView"},
    {"expanded", "isExpanded"},
    {"isAnimating", NULL},
    {"expandedFrame", NULL},
    {"sourceRectInWindow", NULL},
    {"sourceCornerRadius", NULL},
    {"dismissalProgress", NULL},
    {"contentView", NULL},
};

// Read once, because this class is asked about by every layer animation in the browser.
static Class DPPeekControllerClass;
Class DPPeekHostClass;
static ptrdiff_t DPPeekOffsets[DPPeekIvars], DPPeekDismissingOffset = -1;
static CFMutableSetRef DPPeekMounted;
NSInteger DPPeekMountedCount;

BOOL DPPeekKnowsHost(void) {
    Class host = objc_getClass(DPPeekHostViewName()), controller = objc_getClass(DPPeekViewControllerName());
    ptrdiff_t offsets[DPPeekIvars];
    for (int i = 0; host && i < DPPeekIvars; i++) {
        Ivar ivar = class_getInstanceVariable(host, DPPeekIvarNames[i].name);
        if (!ivar && DPPeekIvarNames[i].fallback) ivar = class_getInstanceVariable(host, DPPeekIvarNames[i].fallback);
        if (!ivar && i != DPPeekIvarContent) return NO;
        offsets[i] = ivar ? ivar_getOffset(ivar) : -1;
    }
    if (!host) return NO;
    Ivar dismissing = controller ? class_getInstanceVariable(controller, "isDismissing") : NULL;
    memcpy(DPPeekOffsets, offsets, sizeof offsets);
    DPPeekDismissingOffset = dismissing ? ivar_getOffset(dismissing) : -1;
    DPPeekHostClass = host;
    DPPeekControllerClass = controller;
    return YES;
}

static void *DPPeekSlot(NSView *host, int ivar) {
    return DPPeekOffsets[ivar] < 0 ? NULL : (uint8_t *)(__bridge void *)host + DPPeekOffsets[ivar];
}

static id DPPeekObject(NSView *host, int ivar) {
    void *slot = DPPeekSlot(host, ivar);
    return slot ? *(__unsafe_unretained id *)slot : nil;
}

static void DPPeekReadIvar(NSView *host, int ivar, void *out, size_t size) { memcpy(out, DPPeekSlot(host, ivar), size); }

BOOL DPPeekReadHost(NSView *host, DPPeekHostInfo *info) {
    *info = (DPPeekHostInfo){};
    info->transition = DPPeekObject(host, DPPeekIvarTransition);
    info->card = DPPeekObject(host, DPPeekIvarCard);
    info->container = DPPeekObject(host, DPPeekIvarContainer);
    info->source = DPPeekObject(host, DPPeekIvarSource);
    info->content = DPPeekObject(host, DPPeekIvarContent);
    DPPeekReadIvar(host, DPPeekIvarExpanded, &info->expanded, sizeof info->expanded);
    DPPeekReadIvar(host, DPPeekIvarAnimating, &info->animating, sizeof info->animating);
    DPPeekReadIvar(host, DPPeekIvarFrame, &info->expandedFrame, sizeof info->expandedFrame);
    DPPeekReadIvar(host, DPPeekIvarSourceRect, &info->sourceRect, sizeof info->sourceRect);
    DPPeekReadIvar(host, DPPeekIvarSourceRadius, &info->cornerRadius, sizeof info->cornerRadius);
    DPPeekReadIvar(host, DPPeekIvarProgress, &info->progress, sizeof info->progress);
    // Dia 1.61 makes transitionSourceImageView lazy, so Peeks opened without a source snapshot leave it nil.
    return info->transition && info->card && info->container && NSWidth(info->expandedFrame) >= 1 &&
           NSHeight(info->expandedFrame) >= 1 && isfinite(NSMinX(info->expandedFrame)) && isfinite(NSMinY(info->expandedFrame));
}

BOOL DPPeekDismissing(NSView *host) {
    NSResponder *controller = host.nextResponder;
    if (DPPeekDismissingOffset < 0 || ![controller isKindOfClass:DPPeekControllerClass]) return NO;
    return *(BOOL *)((uint8_t *)(__bridge void *)controller + DPPeekDismissingOffset);
}

NSString *DPPeekWindowTabID(NSWindow *window) {
    NSString *identifier = window.identifier;
    id windows = identifier ? DPValueForKey(NSApp.delegate, @"appleScriptWindows") : nil;
    if (![windows isKindOfClass:NSArray.class]) return nil;
    for (id scripted in windows) {
        if (![[DPValueForKey(scripted, @"windowId") description] isEqualToString:identifier]) continue;
        id tab = DPValueForKey(scripted, @"activeTab");
        id tabID = DPValueForKey(tab, @"tabId");
        return [tabID isKindOfClass:NSString.class] && [tabID length] ? tabID : nil;
    }
    return nil;
}

NSView *DPPeekHostAbove(NSView *view) {
    for (int hops = 0; view && hops < 5; hops++, view = view.superview)
        if ([view isKindOfClass:DPPeekHostClass]) return view;
    return nil;
}

// Not retained: a host that goes without being counted out only keeps the slow path on, and nothing reads the entries.
void DPPeekMount(NSView *host, BOOL mounted) {
    if (!pthread_main_np()) return;
    if (!DPPeekMounted) DPPeekMounted = CFSetCreateMutable(NULL, 0, NULL);
    if (mounted && host.window) CFSetAddValue(DPPeekMounted, (__bridge void *)host);
    else CFSetRemoveValue(DPPeekMounted, (__bridge void *)host);
    DPPeekMountedCount = CFSetGetCount(DPPeekMounted);
}

void DPPeekMountAll(void) {
    if (!pthread_main_np()) return;
    if (DPPeekMounted) CFSetRemoveAllValues(DPPeekMounted);
    DPPeekMountedCount = 0;
    for (NSView *host in DPFindAllViews(DPPeekHostViewName())) DPPeekMount(host, host.window != nil);
}

DPPeekState *DPPeekStateOf(NSView *host, BOOL create) {
    DPPeekState *state = DPGet(host, &DPPeekStateKey);
    if (!state && create) DPSet(host, &DPPeekStateKey, state = [DPPeekState new]);
    return state;
}

DPPeekDimView *DPPeekDimFor(NSView *host, BOOL create) {
    for (NSView *sub in host.subviews)
        if ([sub isKindOfClass:DPPeekDimView.class]) return (DPPeekDimView *)sub;
    if (!create) return nil;
    DPPeekDimView *dim = [[DPPeekDimView alloc] initWithFrame:host.bounds];
    dim.wantsLayer = YES;
    dim.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [host addSubview:dim positioned:NSWindowBelow relativeTo:nil];
    return dim;
}

static void DPPeekStrip(CALayer *layer) {
    for (NSString *key in layer.animationKeys)
        if ([key hasPrefix:@"dpPeek"]) [layer removeAnimationForKey:key];
}

void DPPeekStripHost(NSView *host, const DPPeekHostInfo *info) {
    DPPeekStrip(info->transition.layer);
    DPPeekStrip(info->card.layer);
    DPPeekStrip(info->container.layer);
    DPPeekStrip(DPPeekDimFor(host, NO).layer);
}

// A held close keeps the whole mesh in the render server until its layers go, so let go of it as soon as nothing can show it.
void DPPeekFree(NSView *host) {
    DPPeekHostInfo info;
    if (DPPeekReadHost(host, &info)) DPPeekStripHost(host, &info);
    DPPeekState *state = DPPeekStateOf(host, NO);
    state.warp = state.opening ? DPPeekWarpOpen : DPPeekWarpClosed;
}

static CGColorRef DPPeekTint(void) {
    static CGColorRef tint;
    static double darkness = -1;
    double now = DPNativePeekDarkness();
    if (!tint || now != darkness) {
        CGColorRelease(tint);
        tint = CGColorCreateGenericGray(0, now);
        darkness = now;
    }
    return tint;
}

void DPPeekSync(NSView *host) {
    DPPeekHostInfo info;
    if (!DPPeekAnimation.on || !DPPeekReadHost(host, &info)) return;
    DPPeekState *state = DPPeekStateOf(host, info.expanded);
    if (state.flying && info.animating &&
        (!NSEqualRects(state.cardFrame, info.expandedFrame) || !NSEqualRects(state.areaFrame, host.bounds)))
        DPPeekRetarget(host, &info, state);
    if (!info.expanded) return;
    if (info.content) state.content = info.content;
    // Which tab the Peek is on tells leaving it for another tab from expanding it; the frames of an animation don't need asking again.
    if ((!info.animating || !state.tabID) && !host.isHiddenOrHasHiddenAncestor && host.window) {
        NSString *tab = DPPeekWindowTabID(host.window);
        if (tab) state.tabID = tab;
    }
    DPPeekDimView *dim = DPPeekDimFor(host, YES);
    DPWithoutAnimation(^{
        if (!NSEqualRects(dim.frame, host.bounds)) dim.frame = host.bounds;
        CGColorRef tint = DPPeekTint();
        if (!dim.layer.backgroundColor || !CGColorEqualToColor(dim.layer.backgroundColor, tint)) dim.layer.backgroundColor = tint;
        if (info.animating) return;
        state.radius = info.card.layer.cornerRadius;
        state.shadow = info.card.layer.shadowOpacity;
        state.geometryConfirmed = YES;
        if (!state.flying) state.warp = DPPeekWarpOpen;
        dim.alphaValue = MAX(0, MIN(1, 1 - info.progress));
    });
}

void DPPeekRestore(NSView *host) {
    DPPeekFree(host);
    [DPPeekDimFor(host, NO) removeFromSuperview];
    DPSet(host, &DPPeekStateKey, nil);
}

void DPPeekRetintAll(void) {
    for (NSView *host in DPFindAllViews(DPPeekHostViewName())) DPPeekSync(host);
}
