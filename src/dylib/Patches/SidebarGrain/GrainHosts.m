#import "SidebarGrain.h"

NSHashTable<NSView *> *DPGrainHosts;
static NSMapTable<NSView *, NSView *> *DPGrainPages;
static char DPGrainViewKey;

static BOOL DPHasSidebarChrome(NSView *host) {
    return (DPSubview(host, DPDiaSidebarHeader) && !DPIsKind(host, DPDiaSidebarCorner)) || DPSubview(host, DPDiaSidebarFooter);
}

static BOOL DPHasSidebar(NSView *view, NSView *strip) {
    if (DPIsKind(view, DPDiaSidebarHeader) || DPIsKind(view, DPDiaSidebarFooter)) return YES;
    if (view == strip || DPIsKind(view, DPDiaContentContainer)) return NO;
    for (NSView *sub in view.subviews) if (DPHasSidebar(sub, strip)) return YES;
    return NO;
}

BOOL DPGrainHostAvailable(NSView *host) {
    if (!host.window) return NO;
    if (DPIsKind(host, DPDiaTabStrip)) return !DPHasSidebar(host.window.contentView, host);
    return DPHasSidebarChrome(host);
}

NSRect DPGrainHostBounds(NSView *host) {
    NSRect bounds = host.bounds;
    if (!DPIsKind(host, DPDiaTabStrip)) return bounds;
    if (!DPGrainPages) DPGrainPages = [NSMapTable weakToWeakObjectsMapTable];
    NSView *content = [DPGrainPages objectForKey:host];
    if (!content.window || content.window != host.window) {
        content = DPFindView(host.window.contentView, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaContentContainer); });
        [DPGrainPages setObject:content forKey:host];
    }
    if (!content) return NSZeroRect;
    NSRect page = [host convertRect:content.bounds fromView:content];
    CGFloat edge = host.isFlipped ? NSMinY(page) : NSMaxY(page);
    NSRect chrome = host.isFlipped ? NSMakeRect(NSMinX(bounds), NSMinY(bounds), NSWidth(bounds), MAX(0, edge - NSMinY(bounds))) :
        NSMakeRect(NSMinX(bounds), MAX(NSMinY(bounds), edge), NSWidth(bounds), MAX(0, NSMaxY(bounds) - edge));
    return NSIntersectionRect(bounds, chrome);
}

static void DPUpdateGrainHost(NSView *host, BOOL reloadSettings) {
    DPSidebarGrainView *grain = DPGet(host, &DPGrainViewKey);
    if (!DPSidebarGrain.on || !DPGrainHostAvailable(host)) {
        if (!grain) return;
        [grain removeFromSuperview];
        DPSet(host, &DPGrainViewKey, nil);
        return;
    }
    NSRect bounds = DPGrainHostBounds(host);
    if (!grain) {
        grain = [[DPSidebarGrainView alloc] initWithFrame:bounds];
        grain.tracksWindowActivity = YES;
        DPSet(host, &DPGrainViewKey, grain);
    }
    if (grain.superview != host) {
        [host addSubview:grain positioned:NSWindowBelow relativeTo:nil];
        reloadSettings = YES;
    }
    if (!NSEqualRects(grain.frame, bounds)) grain.frame = bounds;
    if (reloadSettings) [grain reloadSettings];
}

static void DPUpdateGrainHosts(BOOL reloadSettings) {
    if (!DPSidebarGrain.on) DPCloseGrainPopover();
    for (NSView *host in DPGrainHosts) DPUpdateGrainHost(host, reloadSettings);
}

void DPTrackGrainHost(NSView *host) {
    if (!DPGrainHosts) DPGrainHosts = [NSHashTable weakObjectsHashTable];
    [DPGrainHosts addObject:host];
    if (!DPSidebarGrain.on && !DPGet(host, &DPGrainViewKey)) return;
    DPUpdateGrainHosts(NO);
}

void DPRefreshSidebarGrain(void) { DPUpdateGrainHosts(YES); }

void DPRefreshSidebarGrainFrames(void) { DPUpdateGrainHosts(NO); }

NSString *DPVerifyGrainHosts(DPPatch *patch) {
    NSMutableArray<NSView *> *hosts = [NSMutableArray new];
    for (NSView *header in DPFindViews(DPDiaSidebarHeader)) {
        NSView *host = header.superview;
        if (!header.hiddenOrHasHiddenAncestor && host && !DPIsKind(host, DPDiaSidebarCorner) && ![hosts containsObject:host])
            [hosts addObject:host];
    }
    for (NSView *footer in DPFindViews(DPDiaSidebarFooter)) {
        NSView *host = footer.superview;
        if (!footer.hiddenOrHasHiddenAncestor && host && ![hosts containsObject:host])
            [hosts addObject:host];
    }
    for (NSView *strip in DPFindViews(DPDiaTabStrip))
        if (!strip.hiddenOrHasHiddenAncestor && DPGrainHostAvailable(strip)) [hosts addObject:strip];
    for (NSView *host in hosts) {
        DPSidebarGrainView *grain = DPGet(host, &DPGrainViewKey);
        BOOL installed = grain && grain.superview == host;
        if (installed != patch->on) return patch->on ? @"tab texture is missing" : @"tab texture stayed attached";
    }
    return nil;
}
