#import "StdPatch/StdPatch.h"
#import "Patches/CommandBar/Tabs.h"
#import "Patches/PinnedTabCloseButton/PinnedTabs.h"
#import "Patches/UnloadTab/Pages.h"

extern DPPatch DPPinTabShortcut;

static NSDictionary *DPDefaultPinShortcut(void) { return @{ @"keyCode" : @2, @"modifiers" : @(NSEventModifierFlagCommand), @"key" : @"D" }; }

static BOOL DPTabSelected(NSView *tab) {
    NSString *style = [[DPSwiftValue(DPTabState(tab), @"selectionStyle") description] lowercaseString];
    return style && ![style containsString:@"none"] && ![style containsString:@"above"] && ![style containsString:@"below"];
}

// Skip recycled hidden cells, but allow collapsed sidebars and auto-hidden strips.
static BOOL DPTabShown(NSView *tab) {
    for (NSView *view = tab; view && ![view isKindOfClass:NSCollectionView.class] && !DPIsKind(view, DPDiaTabStrip); view = view.superview)
        if (view.hidden) return NO;
    return YES;
}

static NSMenuItem *DPShownItem(NSMenuItem *item) { return item && !item.hidden && item.enabled ? item : nil; }

static NSMenuItem *DPPinItem(NSMenu *menu) {
    return DPShownItem([menu itemWithTitle:@"Pin as Tab"]) ?: DPShownItem([menu itemWithTitle:@"Unpin"]);
}

// Dia 1.61 adds a "Pin" item beside "Pin as Tab" and disables both on a tab that can't be pinned, such as a new tab page.
// The items have no identifier (they all run one callback action), so match "Pin as Tab" by title, never plain "Pin",
// and have the check ask only that one exists.
static BOOL DPHasPinItem(NSMenu *menu) {
    return [menu itemWithTitle:@"Pin as Tab"] || [menu itemWithTitle:@"Unpin"];
}

static NSMenuItem *DPFindShownItem(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.hidden) continue;
        NSMenuItem *found = [item.title isEqualToString:title] ? DPShownItem(item) : DPFindShownItem(item.submenu, title);
        if (found) return found;
    }
    return nil;
}

#define DPHeld __attribute__((objc_precise_lifetime))
static void DPRunItem(NSMenuItem *item) { [item.menu performActionForItemAtIndex:[item.menu indexOfItem:item]]; }

static id DPContentController(NSView *contentView) {
    return DPViewModelDelegate(contentView) ?: DPSwiftValue(DPSwiftValue(contentView, @"viewModel"), @"delegate");
}

// A tab's one pane, whether Dia 1.61 and earlier hold it in contentViews or 1.62 in one coalesced view with a controller per pane.
// hasViews says the tab has panes to read, so a split reads as no URL rather than as an empty tab.
static BOOL DPSinglePaneTabContent(NSView *tab, NSView **outView, id *outController, BOOL *outHasViews) {
    NSDictionary *views = DPSwiftValue(tab, @"contentViews");
    NSView *contentView = nil;
    if ([views isKindOfClass:NSDictionary.class] && views.count > 0) {
        *outHasViews = YES;
        if (views.count != 1) return NO;
        contentView = views.allValues.firstObject;
    } else {
        id coalesced = DPSwiftValue(tab, @"coalescedContentView");
        if (![coalesced isKindOfClass:NSView.class]) {
            *outHasViews = NO;
            return NO;
        }
        *outHasViews = YES;
        contentView = coalesced;
    }
    id controller = DPContentController(contentView);
    if (controller && DPIvar(controller, "paneControllers")) {
        id panes = DPSwiftValue(controller, @"paneControllers");
        NSArray *values = [panes isKindOfClass:NSDictionary.class] ? [panes allValues] : ([panes isKindOfClass:NSArray.class] ? panes : nil);
        if (values.count != 1) return NO;
        id entry = values.firstObject;
        controller = DPSwiftValue(entry, @"controller") ?: entry;
    }
    *outView = contentView;
    *outController = controller;
    return YES;
}

static NSURL *DPTabURL(NSView *tab) {
    NSView *contentView = nil;
    id controller = nil;
    BOOL hasViews = NO;
    if (DPSinglePaneTabContent(tab, &contentView, &controller, &hasViews)) {
        id url = DPSwiftValue(controller, @"webContentURL");
        if ([url isKindOfClass:NSURL.class]) return url;
        id attributes = DPAttributes(contentView) ?: DPSwiftValue(controller, @"attributesController");
        id active = attributes ? DPSwiftValue(attributes, @"active") : nil;
        url = active ? DPSwiftValue(active, @"url") : nil;
        if ([url isKindOfClass:NSURL.class]) return url;
        NSString *tabID = DPUUIDsIn([DPSwiftValue(controller, @"tabID") description]).firstObject
            ?: DPUUIDsIn([DPSwiftValue(DPContentController(contentView), @"tabID") description]).firstObject
            ?: DPUUIDsIn([DPSwiftValue(DPSwiftValue(tab, @"viewModel"), @"tabID") description]).firstObject;
        if (tabID && tab.window) return DPScriptTabURL(tab.window, tabID);
        return nil;
    }
    if (hasViews) return nil;
    id vm = DPSwiftValue(tab, @"viewModel");
    id state = DPSwiftValue(DPSwiftValue(vm, @"stateSubject"), @"currentValue");
    if (DPUUIDsIn([DPSwiftValue(state, @"contentIDs") description]).count != 1) return nil;
    NSString *tabID = DPUUIDsIn([DPSwiftValue(vm, @"tabID") description]).firstObject;
    return tabID && tab.window ? DPScriptTabURL(tab.window, tabID) : nil;
}

static NSView *DPSelectedTab(NSWindow *window) {
    for (NSView *tab in DPFindViews(DPDiaTabView))
        if (tab.window == window && DPTabShown(tab) && DPTabSelected(tab)) return tab;
    return nil;
}

// Pin as Tab reuses a tab's first-ever pinned URL; replace it with the current page once pinned.
static void DPPinCurrentURL(NSWindow *window, NSURL *url, int tries) {
    if (!DPPinTabShortcut.on) return;
    NSView *tab = DPSelectedTab(window);
    DPHeld NSMenu *menu = tab && [DPTabURL(tab) isEqual:url] ? DPTabContextMenu(tab) : nil;
    if (DPShownItem([menu itemWithTitle:@"Unpin"])) {
        NSMenuItem *replace = DPFindShownItem(menu, @"Replace Pinned URL with Current");
        if (replace) DPRunItem(replace);
    } else if (tries > 0) {
        __weak NSWindow *weakWindow = window;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), ^{
            if (weakWindow) DPPinCurrentURL(weakWindow, url, tries - 1);
        });
    }
}

// Dia fills its Tabs menu only as the menu opens, so open and close it around the lookup as a click on the menu would.
static NSMenuItem *DPRemoveFromGroupItem(void) {
    NSMenu *tabs = [NSApp.mainMenu itemWithTitle:@"Tabs"].submenu;
    id<NSMenuDelegate> delegate = tabs.delegate;
    if ([delegate respondsToSelector:@selector(menuWillOpen:)]) [delegate menuWillOpen:tabs];
    if ([delegate respondsToSelector:@selector(menuNeedsUpdate:)]) [delegate menuNeedsUpdate:tabs];
    [tabs update];
    NSMenuItem *item = DPShownItem([tabs itemWithTitle:@"Remove from Group"]);
    if ([delegate respondsToSelector:@selector(menuDidClose:)]) [delegate menuDidClose:tabs];
    return item;
}

static NSString *DPTabIDOf(NSView *tab) { return DPUUIDsIn([DPSwiftValue(DPSwiftValue(tab, @"viewModel"), @"tabID") description]).firstObject; }

// A tab in a pinned folder offers no Unpin, and Remove from Group lifts it only one folder, so lift it until Unpin shows.
static BOOL DPUnpinFromFolder(NSWindow *window, NSString *tabID, int tries) {
    NSView *tab = DPSelectedTab(window);
    if (!DPPinTabShortcut.on || !tabID || ![DPTabIDOf(tab) isEqual:tabID]) return NO;
    DPHeld NSMenu *menu = DPTabContextMenu(tab);
    NSMenuItem *unpin = DPShownItem([menu itemWithTitle:@"Unpin"]);
    if (unpin) return DPRunItem(unpin), YES;
    NSMenuItem *lift = DPFindShownItem(menu, @"Edit Pinned Page") ? DPRemoveFromGroupItem() : nil;
    if (lift) [NSApp sendAction:lift.action to:lift.target from:lift];
    if (!lift || tries <= 0) return lift != nil;
    __weak NSWindow *weakWindow = window;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), ^{
        if (weakWindow) DPUnpinFromFolder(weakWindow, tabID, tries - 1);
    });
    return YES;
}

static void DPInstallPinTabShortcut(void) {
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        if (!DPPinTabShortcut.on || !event.window || !DPShortcutMatches(event, &DPPinTabShortcut)) return event;
        NSView *tab = DPSelectedTab(event.window);
        DPHeld NSMenu *menu = tab ? DPTabContextMenu(tab) : nil;
        NSMenuItem *item = DPPinItem(menu);
        if (!item && event.isARepeat) return DPFindShownItem(menu, @"Edit Pinned Page") ? nil : event;
        if (!item) return DPUnpinFromFolder(event.window, DPTabIDOf(tab), 20) ? nil : event;
        if (event.isARepeat) return nil;
        BOOL pinning = [item.title isEqualToString:@"Pin as Tab"];
        NSURL *url = DPTabURL(tab);
        DPRunItem(item);
        if (pinning && url) DPPinCurrentURL(event.window, url, 20);
        return nil;
    }];
}

static NSString *DPVerifyPinTabShortcut(DPPatch *patch) {
    if (!patch->on) return nil;
    BOOL any = NO, hasPinItem = NO;
    for (NSView *tab in DPFindViews(DPDiaTabView)) {
        if (!DPTabShown(tab)) continue;
        any = YES;
        if (!hasPinItem && DPHasPinItem(DPTabContextMenu(tab))) hasPinItem = YES;
        NSView *contentView = nil;
        id controller = nil;
        BOOL hasViews = NO;
        if (!DPSinglePaneTabContent(tab, &contentView, &controller, &hasViews) || !controller) continue;
        BOOL hasWebURL = DPIvar(controller, "webContentURL") || [controller respondsToSelector:NSSelectorFromString(@"webContentURL")];
        BOOL hasAttrs = DPIvar(controller, "attributesController") || [controller respondsToSelector:NSSelectorFromString(@"attributesController")];
        if (!hasWebURL && !hasAttrs && !DPTabURL(tab)) return @"can't read a tab's URL";
        if (DPTabSelected(tab)) {
            NSString *tabID = DPUUIDsIn([DPSwiftValue(controller, @"tabID") description]).firstObject
                ?: DPUUIDsIn([DPSwiftValue(DPContentController(contentView), @"tabID") description]).firstObject;
            NSURL *scriptURL = tabID && tab.window ? DPScriptTabURL(tab.window, tabID) : nil;
            if ([scriptURL.scheme hasPrefix:@"http"] && !DPTabURL(tab)) return @"can't read the selected tab's URL";
        }
    }
    return any && !hasPinItem ? @"no tab's menu has Pin as Tab or Unpin" : nil;
}

DP_PATCH(DPPinTabShortcut) {
    .key = @"pinTabShortcut",
    .order = 83,
    .title = @"Pin Tab Shortcut",
    .detail = @"Press a shortcut, ⌘D unless you set another, to move the tab you’re on to the bottom of your pinned tabs, as in Arc. Press it on a pinned tab, in a folder or not, to unpin it.",
    .symbol = @"pin.fill",
    .tint = @"systemTealColor",
    .section = @"Sidebar & Tab Bar",
    .group = @"pinnedTabs",
    .classes = DPClasses(DPDiaTabView),
    .shortcut = @"pinTabShortcutKey",
    .defaultShortcut = DPDefaultPinShortcut,
    .install = DPInstallPinTabShortcut,
    .verify = DPVerifyPinTabShortcut,
};
