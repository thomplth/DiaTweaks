#import "Patches/UnloadTab/Pages.h"
#import "Patches/UnloadTab/Recent.h"
#import "Patches/PinnedTabCloseButton/PinnedTabs.h"

static id DPControllerOf(NSView *view) {
    return DPViewModelDelegate(view) ?: DPSwiftValue(DPSwiftValue(view, @"viewModel"), @"delegate");
}

static BOOL DPIsClosedPinned(NSView *content) {
    __attribute__((objc_precise_lifetime)) id attributes = DPAttributes(content);
    BOOL *pinned = DPPinnedIvar(attributes);
    if (!pinned || !*pinned) return NO;
    if (DPIvar(attributes, "active")) return DPSwiftValue(attributes, @"active") == nil;
    void **activeURL = DPIvar(attributes, "activeURL");
    return activeURL && !*activeURL;
}

// Dia 1.62 holds a tab's panes in one controller whose paneControllers wrap one controller per pane. NO when it holds more or fewer than one.
static BOOL DPSinglePaneOf(id content, id *outController, NSString **outKey) {
    id panes = DPSwiftValue(content, @"paneControllers");
    id entry = nil;
    if ([panes isKindOfClass:NSDictionary.class]) {
        if ([panes count] != 1) return NO;
        entry = [[panes allValues] firstObject];
        *outKey = DPUUIDsIn([[[panes allKeys] firstObject] description]).firstObject;
    } else if ([panes isKindOfClass:NSArray.class]) {
        if ([panes count] != 1) return NO;
        entry = [panes firstObject];
    } else {
        return NO;
    }
    *outController = DPSwiftValue(entry, @"controller") ?: entry;
    return *outController != nil;
}

static BOOL DPResolveTabPane(NSView *paneView, NSString *fallbackKey, id *outController, NSString **outContentID) {
    id content = DPControllerOf(paneView);
    if (!content) return NO;
    NSString *contentID = fallbackKey;
    if (DPIvar(content, "paneControllers")) {
        NSString *paneKey = nil;
        id inner = nil;
        if (!DPSinglePaneOf(content, &inner, &paneKey)) return NO;
        content = inner;
        contentID = paneKey ?: fallbackKey;
    }
    if (!contentID && (DPIvar(content, "contentID") || [content respondsToSelector:NSSelectorFromString(@"contentID")]))
        contentID = DPUUIDsIn([DPSwiftValue(content, @"contentID") description]).firstObject;
    *outController = content;
    *outContentID = contentID;
    return YES;
}

static BOOL DPTabViewInfo(NSView *tab, NSString **outTabID, NSString **outContentID, NSURL **outURL) {
    id views = DPSwiftValue(tab, @"contentViews");
    NSView *paneView = nil;
    NSString *viewKey = nil;
    BOOL hasViews = NO;
    if ([views isKindOfClass:NSDictionary.class] && [views count] > 0) {
        hasViews = YES;
        if ([views count] > 1) return NO;
        paneView = [[views allValues] firstObject];
        viewKey = DPUUIDsIn([[[views allKeys] firstObject] description]).firstObject;
    } else {
        // Dia 1.62 keeps contentViews empty and draws every pane in one coalesced view.
        id coalesced = DPSwiftValue(tab, @"coalescedContentView");
        if (![coalesced isKindOfClass:NSView.class]) {
            NSView *found = DPFindView(tab, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaTabContentView); });
            if (found && DPIvar(DPControllerOf(found), "paneControllers")) coalesced = found;
        }
        if ([coalesced isKindOfClass:NSView.class]) {
            hasViews = YES;
            paneView = coalesced;
        }
    }
    if (hasViews) {
        id content = nil;
        NSString *contentID = nil;
        if (!DPResolveTabPane(paneView, viewKey, &content, &contentID)) return NO;
        *outTabID = DPUUIDsIn([DPSwiftValue(content, @"tabID") description]).firstObject
            ?: DPUUIDsIn([DPSwiftValue(DPControllerOf(paneView), @"tabID") description]).firstObject
            ?: DPUUIDsIn([DPSwiftValue(DPSwiftValue(tab, @"viewModel"), @"tabID") description]).firstObject;
        *outContentID = contentID;
        id rawURL = DPSwiftValue(content, @"webContentURL");
        if (![rawURL isKindOfClass:NSURL.class]) {
            id attributes = DPAttributes(paneView);
            id active = attributes ? DPSwiftValue(attributes, @"active") : nil;
            rawURL = active ? DPSwiftValue(active, @"url") : nil;
        }
        *outURL = [rawURL isKindOfClass:NSURL.class] ? rawURL : (*outTabID ? DPScriptTabURL(tab.window, *outTabID) : nil);
        return *outTabID != nil || *outContentID != nil;
    }
    id viewModel = DPSwiftValue(tab, @"viewModel");
    id state = DPSwiftValue(DPSwiftValue(viewModel, @"stateSubject"), @"currentValue");
    NSArray<NSString *> *ids = DPUUIDsIn([DPSwiftValue(state, @"contentIDs") description]);
    if (ids.count != 1) return NO;
    *outContentID = ids.firstObject;
    *outTabID = DPUUIDsIn([DPSwiftValue(viewModel, @"tabID") description]).firstObject;
    *outURL = *outTabID ? DPScriptTabURL(tab.window, *outTabID) : nil;
    return YES;
}

static NSString *DPPaneContentID(id pane, NSString *key) {
    return key ?: DPUUIDsIn([DPSwiftValue(pane, @"contentID") description]).firstObject
        ?: DPUUIDsIn([DPSwiftValue(pane, @"contentPaneID") description]).firstObject;
}

static BOOL DPPinnedTabInfo(NSView *dock, NSString **outTabID, NSString **outContentID) {
    id state = DPSwiftValue(DPSwiftValue(DPSwiftValue(dock, @"viewModel"), @"stateSubject"), @"currentValue");
    if ([[[DPSwiftValue(state, @"icon") description] lowercaseString] containsString:@"split"]) return NO;
    id controller = DPControllerOf(dock);
    NSString *itemDesc = controller ? [DPSwiftValue(controller, @"itemID") description] : nil;
    NSString *tabID = itemDesc && ![[itemDesc lowercaseString] containsString:@"group"] ? DPUUIDsIn(itemDesc).firstObject : nil;
    if (!tabID) return NO;
    NSString *contentID = nil;
    id controllers = DPSwiftValue(controller, @"contentControllers");
    BOOL empty = !controllers || ([controllers isKindOfClass:NSDictionary.class] && ![controllers count]);
    if (empty) {
        // Dia 1.62 keeps contentControllers empty and holds every pane in one coalesced controller.
        id coalesced = DPSwiftValue(controller, @"coalescedContentController");
        if (coalesced && DPIvar(coalesced, "paneControllers")) {
            NSString *paneKey = nil;
            id inner = nil;
            if (!DPSinglePaneOf(coalesced, &inner, &paneKey)) return NO;
            contentID = DPPaneContentID(inner, paneKey);
        }
    } else if ([controllers isKindOfClass:NSDictionary.class]) {
        if ([controllers count] > 1) return NO;
        id first = [[controllers allValues] firstObject];
        NSString *paneKey = nil;
        id inner = first;
        if (DPIvar(first, "paneControllers") && !DPSinglePaneOf(first, &inner, &paneKey)) return NO;
        contentID = paneKey ?: DPUUIDsIn([[[controllers allKeys] firstObject] description]).firstObject ?: DPPaneContentID(inner, nil);
    } else {
        NSOrderedSet<NSString *> *ids = [NSOrderedSet orderedSetWithArray:DPUUIDsIn([controllers description])];
        if (ids.count > 1) return NO;
        contentID = ids.firstObject;
    }
    *outTabID = tabID;
    *outContentID = contentID;
    return YES;
}

static BOOL DPTabOpen(NSView *tab, NSString *tabID) {
    id state = DPSwiftValue(DPSwiftValue(DPSwiftValue(tab, @"viewModel"), @"stateSubject"), @"currentValue");
    NSString *style = [[DPSwiftValue(state, @"selectionStyle") description] lowercaseString];
    if (style && ![style isEqualToString:@"nil"] && ![style containsString:@"none"] && ![style containsString:@"above"] && ![style containsString:@"below"])
        return YES;
    return tabID && tab.window && [tabID isEqualToString:DPActiveTabID(tab.window)];
}

static char DPUnloadItemKey;

static void DPRemoveUnloadItems(NSMenu *menu) {
    for (NSMenuItem *item in [menu.itemArray copy])
        if (DPGet(item, &DPUnloadItemKey)) [menu removeItem:item];
}

static void DPAddUnloadMenuItem(NSMenu *menu, NSView *tab, NSString *tabID, id page, NSView *closePane) {
    BOOL open = DPTabOpen(tab, tabID);
    BOOL visible = page ? DPPageIsVisible(page) : open;
    NSWindow *window = tab.window;
    id before = visible && open ? DPTabBefore(window) : nil;
    NSString *tabIDCopy = [tabID copy];
    __weak NSWindow *weakWindow = window;
    __weak NSView *weakTab = tab, *weakClosePane = closePane;
    __weak id weakPage = page;
    NSMenuItem *item = DPMenuItem(@"Unload Tab", ^{
        if (!DPUnloadTab.on) return;
        NSWindow *win = weakWindow;
        NSView *targetTab = weakTab, *targetClose = weakClosePane;
        id targetPage = weakPage;
        BOOL isOpen = targetTab && DPTabOpen(targetTab, tabIDCopy);
        if (targetPage) {
            if (!DPPageIsTracked(targetPage) || DPPageIsDiscarded(targetPage)) return;
            BOOL isVisible = DPPageIsVisible(targetPage);
            id targetBefore = isVisible && isOpen && win ? DPTabBefore(win) : nil;
            if (isVisible && !targetBefore) return;
            if (targetBefore && win) DPForgetFrontTab(win);
            DPUnloadPage(targetPage, targetBefore);
            return;
        }
        if (!targetClose || !targetClose.window || DPIsClosedPinned(targetClose)) return;
        id targetBefore = isOpen && win ? DPTabBefore(win) : nil;
        if (targetBefore && win) DPForgetFrontTab(win);
        if (targetBefore) DPFocusTab(targetBefore);
        DPMarkOwnClose();
        DPCloseKeepingTab(targetClose);
    });
    DPSet(item, &DPUnloadItemKey, @YES);
    item.image = [NSImage imageWithSystemSymbolName:@"moon.zzz" accessibilityDescription:nil];
    // By name: CI's SDK predates macOS 27. 1 is NSMenuItemImageVisibilityVisible.
    if (@available(macOS 27, *)) DPSetValueForKey(item, @"preferredImageVisibility", @1);
    item.enabled = closePane != nil || !visible || before != nil;
    NSInteger index = [menu indexOfItemWithTitle:@"Close"];
    if (index < 0) index = [menu indexOfItemWithTitle:@"Close Tab"];
    if (index < 0) index = [menu indexOfItemWithTitle:@"Delete"];
    [menu insertItem:item atIndex:index < 0 ? menu.numberOfItems : index];
}

static NSMenu *DPTab_menuForEvent(NSView *self, SEL _cmd, NSEvent *event) {
    NSMenu *menu = DPCallOriginal(DPTab_menuForEvent, self, event);
    if (!menu) return nil;
    DPRemoveUnloadItems(menu);
    if (!DPUnloadTab.on || [menu itemWithTitle:@"Unload Tab"]) return menu;
    DPRecordVisiblePanePages();
    NSView *pane = DPFindView(self, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaTabContentView); });
    if (pane && DPIsClosedPinned(pane)) return menu;
    NSString *tabID = nil, *contentID = nil;
    NSURL *url = nil;
    if (!DPTabViewInfo(self, &tabID, &contentID, &url)) return menu;
    id page = DPPageForPane(self.window, contentID) ?: DPPageByURL(tabID, contentID, url);
    if (page && DPPageIsDiscarded(page)) return menu;
    NSView *closePane = !page && pane && DPIsOpenPinned(pane) && [pane respondsToSelector:NSSelectorFromString(@"closeButtonClicked")] ? pane : nil;
    if (!page && !closePane) return menu;
    DPAddUnloadMenuItem(menu, self, tabID, page, closePane);
    return menu;
}

static NSMenu *DPPinnedTab_menuForEvent(NSView *self, SEL _cmd, NSEvent *event) {
    NSMenu *menu = DPCallOriginal(DPPinnedTab_menuForEvent, self, event);
    if (!menu) return nil;
    DPRemoveUnloadItems(menu);
    if (!DPUnloadTab.on || [menu itemWithTitle:@"Unload Tab"]) return menu;
    DPRecordVisiblePanePages();
    NSString *tabID = nil, *contentID = nil;
    if (!DPPinnedTabInfo(self, &tabID, &contentID)) return menu;
    id page = DPPageForPane(self.window, contentID) ?: DPPageByURL(tabID, contentID, DPScriptTabURL(self.window, tabID));
    if (!page || DPPageIsDiscarded(page)) return menu;
    DPAddUnloadMenuItem(menu, self, tabID, page, nil);
    return menu;
}

static NSArray<NSString *> *DPGroupTabIDs(NSView *group) {
    id tabs = DPSwiftValue(DPControllerOf(group), @"tabControllers");
    if (![tabs isKindOfClass:NSDictionary.class]) return nil;
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (id key in tabs) {
        NSString *tabID = DPUUIDsIn([key description]).firstObject;
        if (tabID) [ids addObject:tabID];
    }
    return ids;
}

static id DPGroupTabPage(NSWindow *window, NSString *tabID) {
    for (NSView *tab in DPFindViews(DPDiaTabView)) {
        NSString *shownID = nil, *contentID = nil;
        NSURL *url = nil;
        if (tab.window == window && DPTabViewInfo(tab, &shownID, &contentID, &url) && [shownID isEqualToString:tabID])
            return DPPageForPane(window, contentID) ?: DPPageByURL(tabID, contentID, url);
    }
    return DPPageByURL(tabID, nil, DPScriptTabURL(window, tabID));
}

static NSUInteger DPUnloadGroupTabs(NSWindow *window, NSArray<NSString *> *tabIDs, BOOL dryRun, NSUInteger *outLoaded) {
    NSString *front = DPActiveTabID(window);
    id before = front && [tabIDs containsObject:front] ? DPTabBefore(window) : nil;
    if ([tabIDs containsObject:DPTabID(before)]) before = nil;
    NSUInteger loaded = 0, unloadable = 0;
    id frontPage = nil;
    for (NSString *tabID in tabIDs) {
        id page = DPGroupTabPage(window, tabID);
        if (!page || !DPPageIsTracked(page) || DPPageIsDiscarded(page)) continue;
        loaded++;
        if ([tabID isEqualToString:front]) {
            if (!before) continue;
            frontPage = page;
        } else if (DPPageIsVisible(page)) continue;
        unloadable++;
        if (!dryRun && page != frontPage) DPUnloadPage(page, nil);
    }
    if (!dryRun && frontPage) {
        DPForgetFrontTab(window);
        DPUnloadPage(frontPage, before);
    }
    if (outLoaded) *outLoaded = loaded;
    return unloadable;
}

static void DPAddGroupUnloadItem(NSMenu *menu, NSView *group) {
    NSInteger index = [menu indexOfItemWithTitle:@"Close"];
    if (index < 0) return;
    DPRecordVisiblePanePages();
    NSWindow *window = group.window;
    NSArray<NSString *> *tabIDs = DPGroupTabIDs(group);
    NSUInteger loaded = 0;
    NSUInteger unloadable = window ? DPUnloadGroupTabs(window, tabIDs, YES, &loaded) : 0;
    if (!loaded) return;
    __weak NSWindow *weakWindow = window;
    NSMenuItem *item = DPMenuItem(@"Unload Tabs in Group", ^{
        NSWindow *win = weakWindow;
        if (!DPUnloadTab.on || !win) return;
        DPRecordVisiblePanePages();
        DPUnloadGroupTabs(win, tabIDs, NO, NULL);
    });
    DPSet(item, &DPUnloadItemKey, @YES);
    // Dia's group menu throws a layout exception for any item image.
    item.enabled = unloadable > 0;
    [menu insertItem:item atIndex:index];
}

static BOOL DPIsGroupView(NSView *view) { return DPIsKind(view, DPDiaTabGroupView) || DPIsKind(view, DPDiaTabGroupCell); }

// Dia builds a group's menu in rightMouseDown: and pops it up straight away; menuForEvent: never runs.
static BOOL DPMenu_popUp(NSMenu *self, SEL _cmd, NSMenuItem *item, NSPoint location, NSView *view) {
    if (DPIsGroupView(view)) {
        DPRemoveUnloadItems(self);
        if (DPUnloadTab.on) DPAddGroupUnloadItem(self, view);
    }
    return DPCallOriginal(DPMenu_popUp, self, item, location, view);
}

static NSString *DPVerifyTab(NSView *tab, BOOL on, BOOL dock, NSCountedSet<NSURL *> *urls) {
    NSMenu *menu = DPTabContextMenu(tab);
    if (!menu) return nil;
    NSMenuItem *item = [menu itemWithTitle:@"Unload Tab"];
    if (!on) return item ? (dock ? @"pinned tab still offers Unload Tab" : @"tab still offers Unload Tab") : nil;
    NSString *tabID = nil, *contentID = nil;
    NSURL *url = nil;
    if (dock) {
        if (!DPPinnedTabInfo(tab, &tabID, &contentID)) return nil;
        url = DPScriptTabURL(tab.window, tabID);
    } else {
        NSView *pane = DPFindView(tab, ^BOOL(NSView *v) { return DPIsKind(v, DPDiaTabContentView); });
        id attributes = pane ? DPAttributes(pane) : nil;
        if (attributes && !DPAttributesKnowOpenState(attributes)) return @"can't tell which pinned tabs are unloaded";
        if (pane && DPIsClosedPinned(pane)) return item ? @"closed pinned tab still offers Unload Tab" : nil;
        if (!DPTabViewInfo(tab, &tabID, &contentID, &url)) return nil;
        if (pane) {
            id content = nil;
            NSString *unusedID = nil;
            if (DPResolveTabPane(pane, nil, &content, &unusedID) && content
                && !DPIvar(content, "webContentURL") && ![content respondsToSelector:NSSelectorFromString(@"webContentURL")]
                && !DPIvar(content, "attributesController") && ![content respondsToSelector:NSSelectorFromString(@"attributesController")]
                && !url)
                return @"can't read tab URLs";
        }
    }
    id page = DPPageForPane(tab.window, contentID) ?: DPPageByURL(tabID, contentID, url);
    if (page && DPPageIsDiscarded(page)) return item ? @"unloaded tab still offers Unload Tab" : nil;
    BOOL front = DPTabOpen(tab, tabID);
    if (!page) {
        if (dock) return item ? @"unloaded pinned tab still offers Unload Tab" : nil;
        NSURL *checkURL = url ?: (tabID ? DPScriptTabURL(tab.window, tabID) : nil);
        if (front && !url && [checkURL.scheme hasPrefix:@"http"]) return @"can't read the tab in front's URL";
        if (!front || ![checkURL.scheme hasPrefix:@"http"] || [urls countForObject:checkURL] > 1) return nil;
    }
    if (!item) return dock ? @"loaded pinned tab has no Unload Tab" : front ? @"tab in front has no Unload Tab" : @"loaded tab has no Unload Tab";
    id scriptTabs = DPValueForKey(DPScriptWindow(tab.window), @"appleScriptTabs");
    if (front && !item.enabled && [scriptTabs isKindOfClass:NSArray.class] && [scriptTabs count] > 1)
        return dock ? @"Unload Tab can't leave the pinned tab in front" : @"Unload Tab can't leave the tab in front";
    return nil;
}

static NSString *DPVerifyGroup(NSView *group, NSCountedSet<NSURL *> *urls) {
    NSArray<NSString *> *tabIDs = DPGroupTabIDs(group);
    // Dia keeps a group whose tabs were all closed.
    if (tabIDs && !tabIDs.count) return nil;
    for (NSString *tabID in tabIDs) {
        NSURL *url = DPScriptTabURL(group.window, tabID);
        if (url && [urls countForObject:url]) return nil;
    }
    return @"can't tell which tabs are in a group";
}

static NSString *DPVerifyUnloadTab(DPPatch *patch) {
    if (!DPIsHooked(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), (IMP)DPMenu_popUp)) return @"group menus don't reach Unload Tabs";
    DPRecordVisiblePanePages();
    NSCountedSet<NSURL *> *urls = DPScriptTabURLCounts();
    if (patch->on) {
        const char *groups[2] = {DPDiaTabGroupView, DPDiaTabGroupCell};
        for (int i = 0; i < 2; i++)
            for (NSView *group in DPFindViews(groups[i]))
                if (group.window && !group.isHiddenOrHasHiddenAncestor) {
                    NSString *err = DPVerifyGroup(group, urls);
                    if (err) return err;
                }
    }
    const char *kinds[2] = {DPDiaTabView, DPDiaPinnedTab};
    for (int i = 0; i < 2; i++)
        for (NSView *tab in DPFindViews(kinds[i]))
            if (tab.window && !tab.isHiddenOrHasHiddenAncestor) {
                NSString *err = DPVerifyTab(tab, patch->on, i == 1, urls);
                if (err) return err;
            }
    return nil;
}

static void DPInstallUnloadTab(void) {
    DPInstallUnloadPages();
    DPHook(DPDiaTabView, @selector(menuForEvent:), (IMP)DPTab_menuForEvent);
    DPHook(DPDiaPinnedTab, @selector(menuForEvent:), (IMP)DPPinnedTab_menuForEvent);
    DPHook("NSMenu", @selector(popUpMenuPositioningItem:atLocation:inView:), (IMP)DPMenu_popUp);
    DPWatchFrontTabs();
}

DP_PATCH(DPUnloadTab) {
    .key = @"unloadTab",
    .order = 86,
    .section = @"Tabs",
    .title = @"Unload Tabs",
    .detail = @"Right-click a tab or pinned tab and choose Unload Tab to free its memory, or right-click a tab group and choose Unload Tabs in Group. Tabs stay where they are and load again when you open them. Unloading the tab you’re on takes you back to the one you were on before.",
    .symbol = @"moon.zzz.fill",
    .tint = @"systemPinkColor",
    .classes = DPClasses(DPDiaWebContents, DPDiaTabView, DPDiaPinnedTab, DPDiaContentPane, DPDiaTabGroupView, DPDiaTabGroupCell),
    .install = DPInstallUnloadTab,
    .verify = DPVerifyUnloadTab,
};
