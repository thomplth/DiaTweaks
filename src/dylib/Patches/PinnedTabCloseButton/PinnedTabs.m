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

// Swift enum tags set top bits; only a web page's attributes pass.
id DPAttributes(NSView *content) {
    __attribute__((objc_precise_lifetime)) id controller = DPViewModelDelegate(content);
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

enum { DPCloseStyle = 0, DPCloseKeepingTabStyle = 1 };
static BOOL DPKeeping;

BOOL DPClickWithCloseStyle(NSView *content, uint8_t closeStyle, void (^click)(void)) {
    if (DPKeeping) return click(), YES;
    __attribute__((objc_precise_lifetime)) id controller = DPViewModelDelegate(DPEnclosingTab(content));
    uint8_t *style = DPIvar(controller, "requestedCloseButtonStyle");
    if (!style) return NO;
    uint8_t dia = *style;
    *style = closeStyle;
    DPKeeping = YES;
    click();
    DPKeeping = NO;
    *style = dia;
    if (closeStyle == DPCloseKeepingTabStyle) {
        // Dia skips re-laying out hovered tabs after closing the page.
        __weak NSView *weakContent = content;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ weakContent.needsLayout = YES; });
    }
    return YES;
}

BOOL DPClickKeepingTab(NSView *content, void (^click)(void)) {
    return DPClickWithCloseStyle(content, DPCloseKeepingTabStyle, click);
}

BOOL DPCloseKeepingTab(NSView *content) {
    SEL clicked = NSSelectorFromString(@"closeButtonClicked");
    if (![content respondsToSelector:clicked]) return NO;
    return DPClickKeepingTab(content, ^{ ((void (*)(id, SEL))objc_msgSend)(content, clicked); });
}
