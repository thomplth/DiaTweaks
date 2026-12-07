#import "StdPatch/StdPatch.h"

extern DPPatch DPDragWindowFromPage;
static const CGFloat DPDragBand = 56, DPDragSlop = 3, DPDragScroller = 16;
static const NSEventModifierFlags DPDragKeys = NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl | NSEventModifierFlagShift;
static NSEvent *DPPressed;
static id DPMouseMonitor;

static BOOL DPIsPeekContainer(NSView *view) {
    Class card = NSClassFromString(@"DPPeekCard");
    return (card && [view isKindOfClass:card]) || DPIsKind(view, DPDiaPeekHostView) || DPIsKind(view, DPDiaPeekHostView160);
}

static NSView *DPPageTopUnder(NSEvent *event) {
    NSWindow *window = event.window;
    if (!window || !(window.styleMask & NSWindowStyleMaskTitled) || (window.styleMask & NSWindowStyleMaskFullScreen)
        || window.parentWindow || window.sheetParent || window.attachedSheet || NSCursor.currentCursor != NSCursor.arrowCursor) return nil;
    NSView *content = window.contentView;
    NSPoint hitPoint = content.superview ? [content.superview convertPoint:event.locationInWindow fromView:nil] : event.locationInWindow;
    Class pageHost = objc_getClass("WebContentsHostView");
    // Only the page under the pointer can match, so walk up from it rather than search every view in the window.
    for (NSView *view = [content hitTest:hitPoint]; view && view != content.superview; view = view.superview) {
        if (![view isKindOfClass:pageHost] || view.isHiddenOrHasHiddenAncestor) continue;
        for (NSView *up = view; up; up = up.superview) if (DPIsPeekContainer(up)) return nil;
        NSPoint point = [view convertPoint:event.locationInWindow fromView:nil];
        CGFloat fromTop = view.isFlipped ? point.y : NSHeight(view.bounds) - point.y;
        if (NSPointInRect(point, view.bounds) && fromTop <= DPDragBand && point.x <= NSMaxX(view.bounds) - DPDragScroller) return view;
    }
    return nil;
}

static NSEvent *DPDragMouse(NSEvent *event) {
    NSEvent *pressed = DPPressed;
    if (!DPDragWindowFromPage.on && !pressed) return event;
    switch (event.type) {
    case NSEventTypeLeftMouseDown:
        DPPressed = nil;
        if (!DPDragWindowFromPage.on || event.clickCount != 1 || (event.modifierFlags & DPDragKeys) || !DPPageTopUnder(event)) return event;
        DPPressed = event;
        return nil;
    case NSEventTypeLeftMouseDragged:
        if (!pressed) return event;
        if (event.window != pressed.window) {
            DPPressed = nil;
            return event;
        }
        if (hypot(event.locationInWindow.x - pressed.locationInWindow.x, event.locationInWindow.y - pressed.locationInWindow.y) < DPDragSlop) return nil;
        DPPressed = nil;
        [pressed.window performWindowDragWithEvent:pressed];
        return nil;
    default:
        DPPressed = nil;
        if (pressed) [pressed.window sendEvent:pressed];
        return event;
    }
}

static void DPApplyDragWindowFromPage(DPPatch *patch) {
    if (!patch->on) DPPressed = nil;
    DPSyncMonitor(&DPMouseMonitor, patch->on, NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp,
                  ^NSEvent *(NSEvent *event) { return DPDragMouse(event); });
}

static NSString *DPVerifyDragWindowFromPage(DPPatch *patch) {
    if (!DPTesting && !objc_getClass("WebContentsHostView")) return @"WebContentsHostView is missing";
    if ((DPMouseMonitor != nil) != patch->on) return patch->on ? @"page drag monitor isn't running" : @"page drag monitor is still running";
    return nil;
}

static void DPInstallDragWindowFromPage(void) { DPApplyDragWindowFromPage(&DPDragWindowFromPage); }

DP_PATCH(DPDragWindowFromPage) {
    .key = @"dragWindowFromPage",
    .order = 96,
    .title = @"Drag Window from Page",
    .detail = @"Drag an empty spot near the top of a page to move the window, like a title bar. Handy with the toolbar and sidebar hidden.",
    .symbol = @"macwindow.and.cursorarrow",
    .tint = @"systemBrownColor",
    .section = @"Window",
    .install = DPInstallDragWindowFromPage,
    .apply = DPApplyDragWindowFromPage,
    .verify = DPVerifyDragWindowFromPage,
};
