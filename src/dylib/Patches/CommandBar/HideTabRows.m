#import "Patches/CommandBar/HideTab.h"

NSString *DPRowName(NSCollectionView *list, NSIndexPath *path) {
    id dataSource = list.dataSource;
    if (!dataSource) return nil;
    static Class cachedClass;
    static Ivar cachedIvar;
    Class cls = object_getClass(dataSource);
    Ivar implVar;
    if (cls == cachedClass) {
        implVar = cachedIvar;
    } else {
        implVar = class_getInstanceVariable(cls, "_impl");
        cachedClass = cls;
        cachedIvar = implVar;
    }
    id impl = implVar ? object_getIvar(dataSource, implVar) : nil;
    if (![impl respondsToSelector:@selector(itemIdentifierForIndexPath:)]) return nil;
    return [[impl performSelector:@selector(itemIdentifierForIndexPath:) withObject:path] description];
}

NSString *DPTabIn(NSString *rowName) {
    NSRange tab = rowName ? [rowName rangeOfString:@".tab("] : NSMakeRange(NSNotFound, 0);
    return tab.location == NSNotFound ? nil : DPUUIDsIn([rowName substringFromIndex:tab.location]).firstObject;
}

static void DPEachRow(NSCollectionView *list, void (^visit)(NSString *name, BOOL *stop)) {
    BOOL stop = NO;
    for (NSInteger section = 0; section < list.numberOfSections && !stop; section++)
        for (NSInteger item = 0, count = [list numberOfItemsInSection:section]; item < count && !stop; item++)
            visit(DPRowName(list, [NSIndexPath indexPathForItem:item inSection:section]), &stop);
}

NSArray<NSString *> *DPListedTabs(NSWindow *window) {
    NSMutableArray *tabs = [NSMutableArray array];
    for (NSCollectionView *list in DPFindViews(DPDiaTabListCollection)) {
        if (window && list.window != window) continue;
        DPEachRow(list, ^(NSString *name, BOOL *stop) { NSString *tab = DPTabIn(name); if (tab) [tabs addObject:tab]; });
    }
    return tabs;
}

static char DPListsKey;

// A swipe between spaces shows two sidebar pages; only the one listing the tab is its space.
BOOL DPListsTab(NSView *view, NSString *tabID) {
    NSView *found = view;
    while (found && !DPIsKind(found, DPDiaTabListCollection)) found = found.superview;
    if (!found || !tabID) return found == nil;
    NSCollectionView *list = (NSCollectionView *)found;
    NSInteger count = 0;
    for (NSInteger section = 0; section < list.numberOfSections; section++) count += [list numberOfItemsInSection:section];
    NSArray *cached = DPGet(list, &DPListsKey);  // Asked for every row on every frame of a swipe.
    if ([cached[0] isEqual:tabID] && [cached[1] integerValue] == count) return [cached[2] boolValue];
    __block BOOL listed = NO;
    DPEachRow(list, ^(NSString *name, BOOL *stop) { *stop = listed = [DPTabIn(name) isEqual:tabID]; });
    DPSet(list, &DPListsKey, @[ tabID, @(count), @(listed) ]);
    return listed;
}

static BOOL DPInInactiveSidebarPage(NSView *view) {
    for (NSView *cur = view; cur; cur = cur.superview) {
        const char *name = class_getName(object_getClass(cur));
        if (strstr(name, "PageHostingView")) {
            BOOL *accepts = DPIvar(cur, "acceptsHitTesting");
            return accepts && !*accepts;
        }
    }
    return NO;
}

// Pinned tabs sit above SectionID.pinned, so resetting regular there leaves only unpinned tabs.
BOOL DPOnlyListedTab(NSString *tab, NSString *closing, NSWindow *window) {
    NSMutableArray<NSString *> *regular = [NSMutableArray array];
    for (NSCollectionView *list in DPFindViews(DPDiaTabListCollection)) {
        if (list.window != window || DPInInactiveSidebarPage(list)) continue;
        DPEachRow(list, ^(NSString *name, BOOL *stop) {
            if ([name containsString:@"SectionID.pinned"]) return [regular removeAllObjects];
            NSString *rowTab = DPTabIn(name);
            if (rowTab && ![rowTab isEqual:closing]) [regular addObject:rowTab];
        });
    }
    return !regular.count || (regular.count == 1 && [regular.firstObject isEqual:tab]);
}

NSString *DPVerifyHiddenRows(void) {
    for (NSCollectionView *list in DPFindViews(DPDiaTabListCollection)) {
        if (list.isHiddenOrHasHiddenAncestor || DPInInactiveSidebarPage(list)) continue;
        for (NSIndexPath *path in list.indexPathsForVisibleItems) {
            NSView *row = [list itemAtIndexPath:path].view;
            NSString *tab = DPTabIn(DPRowName(list, path));
            BOOL hidden = DPHidesTab(tab), drawn = !row.isHiddenOrHasHiddenAncestor && row.alphaValue > 0 && NSHeight(row.frame) > 0;
            if (hidden && drawn) return @"the new tab's row shows while the bar is open";
            if (tab && !hidden && !drawn && NSHeight(row.frame) == 0) return @"a tab's row is still left out";
        }
    }
    return nil;
}
