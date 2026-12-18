#import "Patches/PinnedTabCloseButton/PinnedTabs.h"

enum { DPDismiss = 2 };

static NSImage *DPMinus, *DPClose;
static char DPDiaImageKey;
static BOOL DPMinusShown, DPSettingCloseImage;

static void DPButton_setImage(NSButton *self, SEL _cmd, NSImage *image);

static void DPEnsureMinusImages(void) {
    if (DPMinus && DPClose) return;
    DPMinus = [NSImage imageWithSystemSymbolName:@"minus" accessibilityDescription:@"Close"];
    DPClose = [NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close"];
}

static id DPMinusController(NSView *content) {
    NSView *tab = DPEnclosingTab(content);
    if (!tab || !DPStateSelected(DPTabState(tab)) || !DPIsOpenPinned(content) || !DPIsSinglePaneContent(tab, content)) return nil;
    id controller = DPViewModelDelegate(tab);
    uint8_t *style = DPIvar(controller, "requestedCloseButtonStyle");
    return style && *style != DPDismiss ? controller : nil;
}

static BOOL DPMinusOn(void) { return DPPinnedTabCloseButton.on && DPPinnedTabMinusButton.on; }

static BOOL DPNeedsCloseIcon(NSView *content, NSImage *dia) {
    if (!DPPinnedTabCloseButton.on || ![dia.accessibilityDescription isEqualToString:@"remove"]) return NO;
    NSView *tab = DPEnclosingTab(content);
    if (!tab || !DPIsSinglePaneContent(tab, content)) return NO;
    __attribute__((objc_precise_lifetime)) id controller = DPViewModelDelegate(tab);
    if (!controller || DPIvar(controller, "suppressesCloseButton")) return NO;
    uint8_t *style = DPIvar(controller, "requestedCloseButtonStyle");
    if (!style || *style != 1) return NO;
    __attribute__((objc_precise_lifetime)) id attributes = DPAttributes(content);
    BOOL *pinned = DPPinnedIvar(attributes);
    if (!pinned || !*pinned) return NO;
    return DPIsSinglePaneContent(tab, content) && !(DPPinnedTabMinusButton.on && DPMinusController(content));
}

static NSButton *DPCloseButton(NSView *content) {
    void **button = DPIvar(content, "$__lazy_storage_$_closeButton");
    return button && *button ? (__bridge NSButton *)*button : nil;
}

static void DPSyncCloseImage(NSView *content) {
    BOOL active = DPPinnedTabCloseButton.on;
    if (!active && !DPMinusShown) return;
    NSButton *button = DPCloseButton(content);
    if (!button || (!active && !DPGet(button, &DPDiaImageKey))) return;
    DPHookClass(object_getClass(button), @selector(setImage:), (IMP)DPButton_setImage);
    NSImage *dia = DPDiaValue(button, &DPDiaImageKey, button.image);
    if (!dia) {
        if (!active) DPSet(button, &DPDiaImageKey, nil);
        return;
    }
    BOOL minus = DPMinusOn() && DPMinusController(content);
    BOOL needClose = !minus && DPNeedsCloseIcon(content, dia);
    if (minus || needClose) DPEnsureMinusImages();
    NSImage *target = minus ? DPMinus : (needClose ? DPClose : nil);
    if (target) DPOverride(button, &DPDiaImageKey, dia, target), DPMinusShown = YES;
    else if (DPGet(button, &DPDiaImageKey)) DPSet(button, &DPDiaImageKey, nil);
    NSImage *shown = target ?: dia;
    if (button.image != shown) {
        DPSettingCloseImage = YES;
        button.image = shown;
        DPSettingCloseImage = NO;
    }
}

static void DPButton_setImage(NSButton *self, SEL _cmd, NSImage *image) {
    DPCallOriginal(DPButton_setImage, self, image);
    if (DPSettingCloseImage || (!DPPinnedTabCloseButton.on && !DPMinusShown)) return;
    NSView *view = self.superview;
    while (view && !DPIsKind(view, DPDiaTabContentView)) view = view.superview;
    if (view && DPCloseButton(view) == self) DPSyncCloseImage(view);
}

static void DPContent_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPContent_layout, self);
    DPSyncCloseImage(self);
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
        if (!DPIvar(controller, "attributesController") && !DPIvar(controller, "paneControllers"))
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
    Class hoverButton = objc_getClass(DPDiaHoverableButton);
    if (hoverButton) DPHookClass(hoverButton, @selector(setImage:), (IMP)DPButton_setImage);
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
