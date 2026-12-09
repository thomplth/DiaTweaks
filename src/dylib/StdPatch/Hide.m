#import "StdPatch/Hide.h"
#include <stdatomic.h>
#include <dlfcn.h>

NSHashTable<NSView *> *DPHideHosts, *DPSuppressed;
static char DPHidersKey, DPHidersUnmatchedKey, DPActiveHiderKey;
static DPPatch **DPHidePatches, **DPHideActivePatches;
static NSUInteger DPHidePatchCount, DPHideActivePatchCount;
static DPPatch *const *DPHideSource;
static NSUInteger DPHideSourceCount;
static BOOL DPAnyHideOn;
// Bumped when the rules themselves change, which is what makes a cached result worth re-checking.
static _Atomic(uint32_t) DPHidesGeneration = 1;

@interface DPHideMiss : NSObject {
@public
    uint32_t _generation;
    NSUInteger _subviews;
    const void *_superview;
    NSString *_label;
    DPPatch *_patch;
}
@end

@implementation DPHideMiss
@end

static void DPSyncAnyHidesOn(void) {
    DPHideActivePatchCount = 0;
    for (NSUInteger i = 0; i < DPHidePatchCount; i++)
        if (DPHidePatches[i]->on && !DPHidePatches[i]->unavailable) DPHideActivePatches[DPHideActivePatchCount++] = DPHidePatches[i];
    DPAnyHideOn = DPHideActivePatchCount > 0;
}

static void DPCacheHidePatches(void) {
    if (DPHideSource == DPPatches && DPHideSourceCount == DPPatchCount) return;
    free(DPHidePatches);
    free(DPHideActivePatches);
    DPHidePatches = DPPatchCount ? calloc(DPPatchCount, sizeof *DPHidePatches) : NULL;
    DPHideActivePatches = DPPatchCount ? calloc(DPPatchCount, sizeof *DPHideActivePatches) : NULL;
    DPHidePatchCount = 0;
    DPHideActivePatchCount = 0;
    DPHideSource = DPPatches;
    DPHideSourceCount = DPPatchCount;
    for (NSUInteger i = 0; i < DPPatchCount; i++)
        if (DPPatches[i]->hides) DPHidePatches[DPHidePatchCount++] = DPPatches[i];
    DPSyncAnyHidesOn();
    atomic_fetch_add(&DPHidesGeneration, 1);
}

BOOL DPAnyHidesOn(void) {
    if (DPHideSource == DPPatches && DPHideSourceCount == DPPatchCount && !DPTesting) return DPAnyHideOn;
    DPCacheHidePatches();
    DPSyncAnyHidesOn();
    return DPAnyHideOn;
}

// A layout pass asks about every view in a hide host, so a miss is remembered until its label, subviews or parent
// changes; capsule buttons and upsell bars inspect inner controls or text that can mutate later, so they re-run.
// An upsell bar re-runs after a hit too: Turn Off AI takes every bar, and its text decides the other rules later.
static NSArray<NSValue *> *DPMatchHiders(NSView *view, BOOL upsellBar) {
    DPHideMiss *miss = DPGet(view, &DPHidersUnmatchedKey);
    uint32_t generation = atomic_load_explicit(&DPHidesGeneration, memory_order_relaxed);
    NSUInteger subviewCount = view.subviews.count;
    const void *superview = (__bridge const void *)view.superview;
    NSString *label = nil;
    if (miss && miss->_generation == generation && miss->_subviews == subviewCount && miss->_superview == superview) {
        label = DPSharedLabel(view) ?: @"";
        if ([miss->_label isEqualToString:label]) return nil;
    }
    NSMutableArray<NSValue *> *hiders = nil;
    for (NSUInteger i = 0; i < DPHidePatchCount; i++) {
        DPPatch *patch = DPHidePatches[i];
        if (patch->unavailable || !patch->hides(view)) continue;
        if (!hiders) hiders = [NSMutableArray array];
        [hiders addObject:[NSValue valueWithPointer:patch]];
    }
    if (!hiders && !DPIsKind(view, DPDiaCapsuleButton) && !upsellBar) {
        if (!label) label = DPSharedLabel(view) ?: @"";
        if (!miss) {
            miss = [DPHideMiss new];
            DPSet(view, &DPHidersUnmatchedKey, miss);
        }
        miss->_generation = generation;
        miss->_subviews = subviewCount;
        miss->_superview = superview;
        miss->_label = [label copy];
    } else if (hiders) {
        if (!upsellBar) DPSet(view, &DPHidersKey, hiders);
        if (miss) DPSet(view, &DPHidersUnmatchedKey, nil);
    }
    return hiders;
}

static NSArray<NSValue *> *DPHiders(NSView *view) {
    BOOL upsellBar = DPIsKind(view, DPDiaAppsUpsellBar);
    NSArray<NSValue *> *cached = upsellBar ? nil : DPGet(view, &DPHidersKey);
    if (cached) return cached;
    DPCacheHidePatches();
    DPShareLabel(view);
    @try {
        return DPMatchHiders(view, upsellBar);
    } @finally {
        DPShareLabel(nil);
    }
}

DPPatch *DPHider(NSView *view) {
    NSArray<NSValue *> *hiders = DPHiders(view);
    for (NSValue *hider in hiders)
        if (((DPPatch *)hider.pointerValue)->on) return hider.pointerValue;
    return hiders.firstObject.pointerValue;
}

static DPPatch *DPMatchActiveHider(NSView *view);

// Layout enforcement only needs an active hide rule; skipping off rules avoids running expensive predicates like Turn Off AI.
static DPPatch *DPActiveHider(NSView *view) {
    if (DPTesting) {
        DPPatch *hider = DPHider(view);
        return hider && hider->on ? hider : NULL;
    }
    if (!DPAnyHidesOn()) return NULL;
    DPShareLabel(view);
    @try {
        return DPMatchActiveHider(view);
    } @finally {
        DPShareLabel(nil);
    }
}

static DPPatch *DPMatchActiveHider(NSView *view) {
    BOOL upsellBar = DPIsKind(view, DPDiaAppsUpsellBar);
    uint32_t generation = atomic_load_explicit(&DPHidesGeneration, memory_order_relaxed);
    NSUInteger subviewCount = view.subviews.count;
    const void *superview = (__bridge const void *)view.superview;
    DPHideMiss *cached = upsellBar ? nil : DPGet(view, &DPActiveHiderKey);
    NSString *label = nil;
    if (cached && cached->_generation == generation && cached->_subviews == subviewCount && cached->_superview == superview) {
        label = DPSharedLabel(view) ?: @"";
        if ([cached->_label isEqualToString:label]) return cached->_patch;
    }
    DPPatch *found = NULL;
    for (NSUInteger i = 0; i < DPHideActivePatchCount; i++) {
        DPPatch *patch = DPHideActivePatches[i];
        if (patch->on && !patch->unavailable && patch->hides(view)) {
            found = patch;
            break;
        }
    }
    if (!upsellBar && (found || !DPIsKind(view, DPDiaCapsuleButton))) {
        if (!label) label = DPSharedLabel(view) ?: @"";
        if (!cached) {
            cached = [DPHideMiss new];
            DPSet(view, &DPActiveHiderKey, cached);
        }
        cached->_generation = generation;
        cached->_subviews = subviewCount;
        cached->_superview = superview;
        cached->_label = [label copy];
        cached->_patch = found;
    }
    return found;
}

static _Thread_local __unsafe_unretained NSView *DPSettingHidden;

static void DPHidden_setHidden(NSView *self, SEL _cmd, BOOL hidden) {
    if (DPSettingHidden == self) return DPCallOriginal(DPHidden_setHidden, self, hidden);
    BOOL suppress = !hidden && DPAnyHidesOn() && DPActiveHider(self);
    if (suppress) [DPSuppressed addObject:self];
    else [DPSuppressed removeObject:self];
    NSView *outer = DPSettingHidden;
    DPSettingHidden = self;
    DPCallOriginal(DPHidden_setHidden, self, hidden || suppress);
    DPSettingHidden = outer;
}

// Before the window shows, Dia only hides views that report visible, so lie to Dia's code then.
static BOOL DPHidden_isHidden(NSView *self, SEL _cmd) {
    Dl_info caller;
    if (!self.window.isVisible && [DPSuppressed containsObject:self] && dladdr(__builtin_return_address(0), &caller)
        && caller.dli_fname && strstr(caller.dli_fname, "/Dia.app/"))
        return NO;
    return DPCallOriginal(DPHidden_isHidden, self);
}

static void DPHidden_viewDidMoveToWindow(NSView *self, SEL _cmd);

static void DPEnforce(NSView *view) {
    DPHookClass(view.class, @selector(viewDidMoveToWindow), (IMP)DPHidden_viewDidMoveToWindow);
    DPHookClass(view.class, @selector(setHidden:), (IMP)DPHidden_setHidden);
    DPHookClass(view.class, @selector(isHidden), (IMP)DPHidden_isHidden);
    if (!view.hidden) DPHidden_setHidden(view, @selector(setHidden:), NO);
}

static void DPHidden_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPHidden_viewDidMoveToWindow, self);
    if (DPActiveHider(self)) DPEnforce(self);
}

static void DPEnforceHidesIn(NSView *root) {
    if (DPActiveHider(root)) return DPEnforce(root);
    for (NSView *sub in root.subviews) DPEnforceHidesIn(sub);
}

void DPEnforceHides(NSView *root) {
    if (DPAnyHidesOn()) DPEnforceHidesIn(root);
}

void DPApplyHides(DPPatch *patch) {
    DPCacheHidePatches();
    DPSyncAnyHidesOn();
    atomic_fetch_add(&DPHidesGeneration, 1);
    if (patch->on) for (NSView *host in DPHideHosts.allObjects) DPEnforceHides(host);
    else for (NSView *view in DPSuppressed.allObjects) if (!DPActiveHider(view)) view.hidden = NO;
    DPRelayoutViews(DPHideHosts);
}

static NSString *DPProblem(NSView *view, DPPatch *patch) {
    if ([DPHiders(view) containsObject:[NSValue valueWithPointer:patch]]) {
        if (patch->on && !view.hiddenOrHasHiddenAncestor) return @"button still shows";
        return !DPActiveHider(view) && [DPSuppressed containsObject:view] ? @"button still hidden" : nil;
    }
    for (NSView *sub in view.subviews) {
        NSString *problem = DPProblem(sub, patch);
        if (problem) return problem;
    }
    return nil;
}

NSString *DPVerifyHides(DPPatch *patch) {
    NSHashTable<NSView *> *hosts = [DPHideHosts copy];
    for (const char *const *name = DPHideHostClasses; *name; name++) for (NSView *host in DPFindViews(*name)) [hosts addObject:host];
    if (!hosts.count) return @"no toolbar or tab bar found";
    for (NSView *host in hosts) {
        NSString *problem = host.window.isVisible ? DPProblem(host, patch) : nil;
        if (problem) return problem;
    }
    return nil;
}

void DPInstallHides(void) {
    DPHideHosts = [NSHashTable weakObjectsHashTable];
    DPSuppressed = [NSHashTable weakObjectsHashTable];
    DPCacheHidePatches();
    if (DPHidePatchCount) DPInstallHideHosts();
}
