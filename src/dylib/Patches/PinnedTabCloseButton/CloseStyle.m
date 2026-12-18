#import "Patches/PinnedTabCloseButton/PinnedTabs.h"
#import <objc/message.h>

enum { DPCloseStyle = 0, DPCloseKeepingTabStyle = 1 };
static BOOL DPOverridingCloseStyle;

BOOL DPClickWithCloseStyle(NSView *content, uint8_t closeStyle, void (^click)(void)) {
    if (DPOverridingCloseStyle) return click(), YES;
    __attribute__((objc_precise_lifetime)) id controller = DPViewModelDelegate(DPEnclosingTab(content));
    uint8_t *style = DPIvar(controller, "requestedCloseButtonStyle");
    if (!style) return NO;
    // Dia 1.62's coalesced row content keeps its own close style, and sets closeKeepingTabButtonDeletesTab on pinned
    // tabs so that a keep-tab close deletes the pinned tab.
    __attribute__((objc_precise_lifetime)) id contentController = DPViewModelDelegate(content);
    uint8_t *contentStyle = DPIvar(contentController, "closeButtonStyle");
    BOOL *deletesTab = DPIvar(contentController, "closeKeepingTabButtonDeletesTab");
    uint8_t dia = *style, diaContentStyle = contentStyle ? *contentStyle : 0;
    BOOL diaDeletesTab = deletesTab && *deletesTab;
    *style = closeStyle;
    if (contentStyle) *contentStyle = closeStyle;
    if (deletesTab) *deletesTab = (closeStyle == DPCloseStyle);
    DPOverridingCloseStyle = YES;
    @try {
        click();
    } @finally {
        DPOverridingCloseStyle = NO;
        *style = dia;
        if (contentStyle) *contentStyle = diaContentStyle;
        if (deletesTab) *deletesTab = diaDeletesTab;
    }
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
