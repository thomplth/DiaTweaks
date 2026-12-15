#import "Patches/PinnedTabCloseButton/PinnedTabs.h"
#import <objc/message.h>

extern void *swift_unknownObjectWeakLoadStrong(void *reference);

// Swift weak reference, unreadable via DPSwiftValue.
id DPViewModelDelegate(NSView *view) {
    void **viewModel = DPIvar(view, "viewModel");
    void *delegate = viewModel && *viewModel ? DPIvar((__bridge id)*viewModel, "delegate") : NULL;
    return delegate ? (__bridge_transfer id)swift_unknownObjectWeakLoadStrong(delegate) : nil;
}

NSView *DPEnclosingTab(NSView *view) {
    while (view && !DPIsKind(view, DPDiaTabView)) view = view.superview;
    return view;
}

static void DPCollectPinnedViews(NSView *view, Class cls, NSMutableArray<NSView *> *out) {
    if ([view isKindOfClass:cls]) [out addObject:view];
    for (NSView *sub in view.subviews) DPCollectPinnedViews(sub, cls, out);
}

void DPRelayoutTabContents(void) {
    Class cls = objc_getClass(DPDiaTabContentView);
    if (!cls) return;
    NSMutableArray<NSView *> *views = [NSMutableArray new];
    for (NSWindow *window in NSApp.windows) DPCollectPinnedViews(window.contentView, cls, views);
    for (NSView *content in views) content.needsLayout = YES;
}

// Dia 1.62 gives each row one coalesced content view, whose controller keeps each page's own controller in paneControllers.
id DPPageController(NSView *content) {
    id controller = DPViewModelDelegate(content);
    if (!controller || DPIvar(controller, "attributesController")) return controller;
    id panes = DPSwiftValue(controller, @"paneControllers");
    if (![panes isKindOfClass:NSDictionary.class] || [panes count] != 1) return nil;
    return DPSwiftValue([panes allValues].firstObject, @"controller");
}

NSUInteger DPTabPageCount(NSView *tab) {
    NSUInteger views = [DPSwiftValue(tab, @"contentViews") count];
    return views ?: DPCoalescedPageIDs(tab).count;
}

// Swift enum tags set top bits; only a web page's attributes pass.
id DPAttributes(NSView *content) {
    __attribute__((objc_precise_lifetime)) id controller = DPPageController(content);
    void **slot = DPIvar(controller, "attributesController");
    uintptr_t raw = slot ? (uintptr_t)*slot : 0;
    if (!raw || (raw & 0xF000000000000007)) return nil;
    id attributes = (__bridge id)(void *)raw;
    return DPIsKind(attributes, DPDiaTabPageAttributes) ? attributes : nil;
}

BOOL DPIsOpenPinned(NSView *content) {
    __attribute__((objc_precise_lifetime)) id attributes = DPAttributes(content);
    BOOL *pinned = DPPinnedIvar(attributes);
    if (!pinned || !*pinned) return NO;
    // active is an optional struct whose raw bytes aren't zero when nil.
    if (DPIvar(attributes, "active")) return DPSwiftValue(attributes, @"active") != nil;
    void **activeURL = DPIvar(attributes, "activeURL");
    return activeURL && *activeURL;
}
