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

static id DPPaneController(id controller) {
    if (!controller || !DPIvar(controller, "paneControllers")) return nil;
    id panes = DPSwiftValue(controller, @"paneControllers");
    NSArray *values = [panes isKindOfClass:NSDictionary.class] ? [panes allValues]
                    : ([panes isKindOfClass:NSArray.class] ? panes : nil);
    if (values.count != 1) return nil;
    id entry = values.firstObject;
    return DPSwiftValue(entry, @"controller") ?: entry;
}

BOOL DPIsSinglePaneContent(NSView *tab, NSView *content) {
    __attribute__((objc_precise_lifetime)) id controller = DPViewModelDelegate(content);
    if (DPIvar(controller, "paneControllers")) return DPPaneController(controller) != nil;
    return [DPSwiftValue(tab, @"contentViews") count] == 1;
}

// Swift enum tags set top bits; only a web page's attributes pass.
id DPAttributes(NSView *content) {
    __attribute__((objc_precise_lifetime)) id controller = DPViewModelDelegate(content);
    __attribute__((objc_precise_lifetime)) id owner = DPIvar(controller, "attributesController") ? controller : DPPaneController(controller);
    if (DPIsKind(owner, DPDiaTabPageAttributes)) return owner;
    void **slot = DPIvar(owner, "attributesController");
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
