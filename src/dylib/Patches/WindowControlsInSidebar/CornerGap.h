#import "StdPatch/StdPatch.h"

static inline BOOL DPIsCornerHeader(NSView *header) { return DPIsKind(header.superview, DPDiaSidebarCorner); }
BOOL DPInFloatingSidebar(NSView *view);
static inline BOOL DPSidebarClosed(NSView *corner) {
    if (!corner.window) return NO;
    CGFloat edge = NSMaxX([corner convertRect:corner.bounds toView:nil]) - 0.5;
    __block BOOL page = NO;
    NSView *besideSidebar = DPFindView(corner.window.contentView, ^BOOL(NSView *view) {
        if (!DPIsKind(view, DPDiaContentContainer) || view.hiddenOrHasHiddenAncestor) return NO;
        page = YES;
        return NSMinX([view convertRect:view.bounds toView:nil]) >= edge;
    });
    return page && !besideSidebar;
}
NSStackView *DPHeaderRow(NSView *header);
void DPRelayoutCorner(NSView *header);
void DPRelayoutToolbars(void);
void DPInstallCornerGap(void);
NSString *DPVerifyCornerGap(void);
