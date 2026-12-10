#import "StdPatch/Hide.h"

const char *const DPHideHostClasses[] = {DPDiaToolbar, DPDiaSidebarHeader, DPDiaSidebarFooter, DPDiaNewTabPage, NULL};
static char DPCollapsedFooterKey;

@interface DPCollapsedFooter : NSObject
@property (nonatomic, weak) NSView *footer;
@property (nonatomic) NSMapTable<NSView *, NSValue *> *edges;
- (void)restore;
@end

@implementation DPCollapsedFooter
- (void)restore {
    self.footer.hidden = NO;
    for (NSView *view in self.edges) {
        NSPoint edges = [self.edges objectForKey:view].pointValue;
        if (fabs(NSMaxY(view.frame) - edges.y) < 0.5)
            [view setFrameSize:NSMakeSize(NSWidth(view.frame), edges.x - NSMinY(view.frame))];
    }
}
@end

static void DPCenterSpaceSwitcher(NSView *footer) {
    if (!DPSuppressed.count) return;
    NSView *switcher = DPSubview(footer, DPDiaSpaceSwitcher);
    if (!switcher) return;
    BOOL patched = NO;
    for (NSView *sub in footer.subviews)
        if ([DPSuppressed containsObject:sub]) { patched = YES; break; }
    if (!patched) return;
    CGFloat inset = MAX(NSMinX(switcher.frame), NSWidth(footer.bounds) - NSMaxX(switcher.frame));
    NSRect frame = NSMakeRect(inset, NSMinY(switcher.frame), NSWidth(footer.bounds) - 2 * inset, NSHeight(switcher.frame));
    if (!NSEqualRects(switcher.frame, frame)) switcher.frame = frame;
}

static void DPBar_layout(NSView *self, SEL _cmd) {
    [DPHideHosts addObject:self];
    DPEnforceHides(self);
    DPCallOriginal(DPBar_layout, self);
    if (DPIsKind(self, DPDiaSidebarFooter)) DPCenterSpaceSwitcher(self);
}

static void DPSelfHost_layout(NSView *self, SEL _cmd) {
    [DPHideHosts addObject:self];
    DPEnforceHides(self);
    DPCallOriginal(DPSelfHost_layout, self);
}

void DPHostHides(const char *className) { DPHook(className, @selector(layout), (IMP)DPSelfHost_layout); }

static void DPSetHeight(NSView *view, CGFloat height) {
    if (NSHeight(view.frame) != height) [view setFrameSize:NSMakeSize(NSWidth(view.frame), height)];
}

static void DPSidebar_viewDidLayout(NSViewController *self, SEL _cmd) {
    DPCallOriginal(DPSidebar_viewDidLayout, self);
    NSView *sidebar = self.view, *footer = DPSubview(sidebar, DPDiaSidebarFooter);
    [DPHideHosts addObject:sidebar];
    DPCollapsedFooter *collapse = DPGet(sidebar, &DPCollapsedFooterKey);
    if (collapse && (collapse.footer != footer || !footer || !sidebar.isFlipped)) {
        DPSet(sidebar, &DPCollapsedFooterKey, nil);
        [collapse restore];
        collapse = nil;
    }
    if (!footer || !sidebar.isFlipped) return;
    DPEnforceHides(footer);
    if (!collapse && !DPAnyHidesOn()) return;
    BOOL empty = NO, hidden = YES;
    for (NSView *item in footer.subviews) {
        DPPatch *patch = DPHider(item);
        hidden &= item.hidden && (!patch || patch->on);
        empty |= patch != NULL;
    }
    empty &= hidden;
    if ((!empty && !collapse) || !DPMayAdjust(footer)) return;
    if (!empty) {
        DPSet(sidebar, &DPCollapsedFooterKey, nil);
        [collapse restore];
        return;
    }
    if (!collapse) {
        collapse = [DPCollapsedFooter new];
        collapse.footer = footer;
        collapse.edges = [NSMapTable weakToStrongObjectsMapTable];
        DPSet(sidebar, &DPCollapsedFooterKey, collapse);
    }
    footer.hidden = YES;
    for (NSView *sub in sidebar.subviews) {
        if (sub == footer || fabs(NSMaxY(sub.frame) - NSMinY(footer.frame)) > 0.5) continue;
        [collapse.edges setObject:[NSValue valueWithPoint:NSMakePoint(NSMaxY(sub.frame), NSMaxY(footer.frame))] forKey:sub];
        DPSetHeight(sub, NSMaxY(footer.frame) - NSMinY(sub.frame));
    }
}

static void DPTabStrip_viewWillLayout(NSViewController *self, SEL _cmd) {
    [DPHideHosts addObject:self.view];
    if (DPAnyHidesOn()) for (NSView *sub in self.view.subviews) if (DPHider(sub)) DPEnforceHides(sub);
    DPCallOriginal(DPTabStrip_viewWillLayout, self);
}

void DPInstallHideHosts(void) {
    for (const char *const *host = DPHideHostClasses; *host; host++) DPHook(*host, @selector(layout), (IMP)DPBar_layout);
    DPHook(DPDiaSidebarController, @selector(viewDidLayout), (IMP)DPSidebar_viewDidLayout);
    DPHook(DPDiaTabStripController, @selector(viewWillLayout), (IMP)DPTabStrip_viewWillLayout);
}
