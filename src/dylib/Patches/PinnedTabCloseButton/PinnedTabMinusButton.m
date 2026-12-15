#import "Patches/PinnedTabCloseButton/PinnedTabs.h"

enum { DPDismiss = 2 };

static NSImage *DPMinus, *DPClose;
static char DPDiaImageKey;
static BOOL DPMinusShown;

static void DPEnsureMinusImages(void) {
    if (DPMinus && DPClose) return;
    DPMinus = [NSImage imageWithSystemSymbolName:@"minus" accessibilityDescription:@"Close"];
    DPClose = [NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close"];
}

static id DPMinusController(NSView *content) {
    NSView *tab = DPEnclosingTab(content);
    if (!tab || !DPStateSelected(DPTabState(tab)) || !DPIsOpenPinned(content) || DPTabPageCount(tab) != 1) return nil;
    id controller = DPViewModelDelegate(tab);
    uint8_t *style = DPIvar(controller, "requestedCloseButtonStyle");
    return style && *style != DPDismiss ? controller : nil;
}

static BOOL DPMinusOn(void) { return DPPinnedTabCloseButton.on && DPPinnedTabMinusButton.on; }

static BOOL DPNeedsCloseIcon(NSView *content, NSImage *dia) {
    if (!DPPinnedTabCloseButton.on || ![dia.accessibilityDescription isEqualToString:@"remove"]) return NO;
    NSView *tab = DPEnclosingTab(content);
    if (!tab) return NO;
    __attribute__((objc_precise_lifetime)) id controller = DPViewModelDelegate(tab);
    if (!controller || DPIvar(controller, "suppressesCloseButton")) return NO;
    uint8_t *style = DPIvar(controller, "requestedCloseButtonStyle");
    if (!style || *style != 1) return NO;
    __attribute__((objc_precise_lifetime)) id attributes = DPAttributes(content);
    BOOL *pinned = DPPinnedIvar(attributes);
    if (!pinned || !*pinned) return NO;
    return DPTabPageCount(tab) == 1 && !(DPPinnedTabMinusButton.on && DPMinusController(content));
}

static NSButton *DPCloseButton(NSView *content) {
    void **button = DPIvar(content, "$__lazy_storage_$_closeButton");
    return button && *button ? (__bridge NSButton *)*button : nil;
}

static void DPContent_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPContent_layout, self);
    BOOL active = DPPinnedTabCloseButton.on;
    if (!active && !DPMinusShown) return;
    NSButton *button = DPCloseButton(self);
    if (!button || (!active && !DPGet(button, &DPDiaImageKey))) return;
    NSImage *dia = DPDiaValue(button, &DPDiaImageKey, button.image);
    if (!dia) {
        if (!active) DPSet(button, &DPDiaImageKey, nil);
        return;
    }
    BOOL minus = DPMinusOn() && DPMinusController(self);
    BOOL needClose = !minus && DPNeedsCloseIcon(self, dia);
    if (minus || needClose) DPEnsureMinusImages();
    NSImage *target = minus ? DPMinus : (needClose ? DPClose : nil);
    if (target) DPOverride(button, &DPDiaImageKey, dia, target), DPMinusShown = YES;
    else if (DPGet(button, &DPDiaImageKey)) DPSet(button, &DPDiaImageKey, nil);
    NSImage *shown = target ?: dia;
    if (button.image != shown) button.image = shown;
}

// Gate on the shown icon so a stale minus still keeps the tab pinned.
static void DPContent_closeButtonClicked(NSView *self, SEL _cmd) {
    NSImage *shown = DPCloseButton(self).image;
    if (DPMinusOn() && shown && shown == DPMinus
        && DPClickKeepingTab(self, ^{ DPCallOriginal(DPContent_closeButtonClicked, self); }))
        return;
    if (DPPinnedTabCloseButton.on && shown && shown == DPClose
        && DPClickWithCloseStyle(self, 0, ^{ DPCallOriginal(DPContent_closeButtonClicked, self); }))
        return;
    DPCallOriginal(DPContent_closeButtonClicked, self);
}

static void DPApplyPinnedTabMinusButton(DPPatch *patch) { DPRelayoutTabContents(); }

static NSString *DPVerifyPinnedTabMinusButton(DPPatch *patch) {
    for (NSView *content in DPFindViews(DPDiaTabContentView)) {
        id controller = DPViewModelDelegate(content);
        NSButton *button = DPCloseButton(content);
        if (!controller || !button || content.needsLayout) continue;
        id page = DPPageController(content);
        if (page ? !DPIvar(page, "attributesController") : !DPSwiftValue(controller, @"paneControllers"))
            return @"can't tell which tabs have a page open";
        id attributes = DPAttributes(content);
        if (attributes && !DPAttributesKnowOpenState(attributes))
            return @"can't tell which tabs have a page open";
        BOOL minus = DPMinus && button.image == DPMinus;
        if (DPMinusOn() && DPMinusController(content) && !minus) return @"open pinned tab has no minus button";
        if (!DPMinusOn() && minus) return @"tab keeps the minus button";
    }
    return nil;
}

static void DPInstallPinnedTabMinusButton(void) {
    DPHook(DPDiaTabContentView, @selector(layout), (IMP)DPContent_layout);
    DPHook(DPDiaTabContentView, NSSelectorFromString(@"closeButtonClicked"), (IMP)DPContent_closeButtonClicked);
}

DP_PATCH(DPPinnedTabMinusButton) {
    .key = @"pinnedTabMinusButton",
    .order = 86,
    .title = @"Minus Button on Open Pinned Tabs",
    .detail = @"Show a minus button instead on the pinned tab you’re on when it has a page open, in or out of a folder, as in Arc. It closes the page and keeps the tab pinned. Other pinned tabs keep the close button.",
    .symbol = @"minus.circle.fill",
    .tint = @"systemTealColor",
    .requires = @"pinnedTabCloseButton",
    .classes = DPClasses(DPDiaTabView, DPDiaTabContentView, DPDiaTabPageAttributes),
    .install = DPInstallPinnedTabMinusButton,
    .apply = DPApplyPinnedTabMinusButton,
    .verify = DPVerifyPinnedTabMinusButton,
};
