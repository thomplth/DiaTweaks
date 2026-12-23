#import "Patches/CommandBar/CommandBarOverlay.h"
#import "Patches/CommandBar/Tabs.h"
#import "Patches/CommandBar/HideTab.h"

static char DPRefocusKey;

BOOL DPInTabLayout(NSView *view) {
    for (; view; view = view.superview) {
        const char *name = object_getClassName(view);
        if (strstr(name, "TabSidebar") || strstr(name, "TabStrip")) return YES;
    }
    return NO;
}

NSEvent *DPTabLayoutMouseDown(DPCommandBarOverlay *overlay, NSEvent *event) {
    if ([overlay.panel hitTest:[overlay convertPoint:event.locationInWindow fromView:nil]]) return event;
    NSView *under = [overlay viewUnder:[overlay.superview convertPoint:event.locationInWindow fromView:nil]];
    NSView *button = under, *tabView = under;
    Class tabCls = objc_getClass(DPDiaTabView);
    while (button && !DPIsNewTabButton(button)) button = button.superview;
    while (tabView && !(tabCls && [tabView isKindOfClass:tabCls])) tabView = tabView.superview;
    if (!DPInTabLayout(under) || (button && DPHidesTab(DPTabID(overlay.openedTab)))) return event;
    NSString *front = overlay.inPlace ? DPActiveTabID(overlay.host) : DPTabID(overlay.returnTab);
    BOOL onFront = tabView && [DPStripTabID(tabView) isEqual:front];
    if (onFront && event.clickCount < 2) {
        if (event.type == NSEventTypeLeftMouseDown) DPSet(overlay, &DPRefocusKey, @YES);
        dispatch_async(dispatch_get_main_queue(), ^{ DPFocusBar(overlay); });
        return event;
    }
    NSWindow *window = overlay.host;
    NSString *tab = DPTabID(overlay.openedTab);
    if (!overlay.inPlace) front = DPActiveTabID(window);
    DPCancelCommandBar(overlay);
    if (onFront) return nil;  // Not on to Dia, which would take it as a double click and rename the tab.
    NSView *favorite = under;
    while (favorite && !strstr(object_getClassName(favorite), "TabDockItemView")) favorite = favorite.superview;
    if (event.type == NSEventTypeLeftMouseDown && (tabView || favorite)) DPStandInWhileSwitching(window, tab, front);
    return event;
}

// Dia may give the page the keyboard as the tab the bar is over is clicked.
void DPTabLayoutMouseUp(DPCommandBarOverlay *overlay) {
    if (!DPGet(overlay, &DPRefocusKey)) return;
    DPSet(overlay, &DPRefocusKey, nil);
    dispatch_async(dispatch_get_main_queue(), ^{ DPFocusBar(overlay); });
}
