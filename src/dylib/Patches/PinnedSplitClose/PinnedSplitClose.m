#import "StdPatch/StdPatch.h"
#import "Patches/CommandBar/Tabs.h"
#import "Patches/PinnedTabCloseButton/PinnedTabs.h"

extern DPPatch DPPinnedSplitClose;

static void DPGatherViews(NSView *view, Class cls, NSMutableArray<NSView *> *out) {
    if ([view isKindOfClass:cls]) [out addObject:view];
    for (NSView *sub in view.subviews) DPGatherViews(sub, cls, out);
}

static NSArray<NSView *> *DPViewsIn(NSView *root, const char *className) {
    Class cls = className ? objc_getClass(className) : Nil;
    NSMutableArray<NSView *> *out = [NSMutableArray array];
    if (cls && root) DPGatherViews(root, cls, out);
    return out;
}

static NSUInteger DPCountViews(NSView *view, Class cls) {
    NSUInteger count = [view isKindOfClass:cls] ? 1 : 0;
    for (NSView *sub in view.subviews) count += DPCountViews(sub, cls);
    return count;
}

static id DPObjectIvar(id object, const char *name) {
    void **slot = DPIvar(object, name);
    return slot ? (__bridge id)*slot : nil;
}

// A Swift Dictionary or Array keeps its count at +16 of its storage and the empty singleton reports 0 there, so empty never reads as a split.
// Spare high bits or misalignment mark bridged Cocoa storage, which has no count there.
static NSUInteger DPStoredCount(id object, const char *name) {
    void **slot = DPIvar(object, name);
    uintptr_t storage = slot ? (uintptr_t)*slot : 0;
    if (!storage || (storage & 0xF000000000000007)) return 0;
    long count = *(long *)(storage + 16);
    return count > 0 && count < 1024 ? (NSUInteger)count : 0;
}

// tabID and itemID wrap Swift Strings (or TabItem.ID.tab(<UUID>)), never raw 16-byte UUID bytes.
static NSString *DPTabUUID(id object, NSString *key) {
    NSString *text = [DPSwiftValue(object, key) description];
    return text.length ? DPUUIDsIn(text.uppercaseString).firstObject : nil;
}

static NSUInteger DPPaneControllerCount(id controller) {
    id controllers = DPSwiftValue(controller, @"contentControllers");
    if ([controllers respondsToSelector:@selector(count)]) return [controllers count];
    return DPStoredCount(controller, "contentControllers");
}

// Dia 1.62 draws a tab, split or not, as one TabContentView whose controller holds one controller per pane. nil before that.
static NSArray *DPCombinedPanes(NSView *content) {
    __attribute__((objc_precise_lifetime)) id controller = DPViewModelDelegate(content);
    if (!DPIvar(controller, "paneControllers")) return nil;
    id panes = DPSwiftValue(controller, @"paneControllers");
    if ([panes isKindOfClass:NSDictionary.class]) panes = [panes allValues];
    NSMutableArray *controllers = [NSMutableArray array];
    for (id pane in [panes isKindOfClass:NSArray.class] ? panes : @[]) [controllers addObject:DPSwiftValue(pane, @"controller") ?: pane];
    return controllers;
}

static BOOL DPCanReadCombinedPanes(NSView *content) {
    __attribute__((objc_precise_lifetime)) id controller = DPViewModelDelegate(content);
    id panes = DPSwiftValue(controller, @"paneControllers");
    return [panes isKindOfClass:NSDictionary.class] || [panes isKindOfClass:NSArray.class];
}

// Swift enum tags set top bits; only a web page's attributes pass.
static id DPPaneAttributes(id controller) {
    void **slot = DPIvar(controller, "attributesController");
    uintptr_t raw = slot ? (uintptr_t)*slot : 0;
    if (!raw || (raw & 0xF000000000000007)) return nil;
    id attributes = (__bridge id)(void *)raw;
    return DPIsKind(attributes, DPDiaTabPageAttributes) ? attributes : nil;
}

static BOOL DPPinnedIn(id attributes) {
    BOOL *pinned = DPPinnedIvar(attributes);
    return pinned && *pinned;
}

static BOOL DPPaneIsPinned(NSView *pane) {
    for (id controller in DPCombinedPanes(pane)) {
        __attribute__((objc_precise_lifetime)) id attributes = DPPaneAttributes(controller);
        if (DPPinnedIn(attributes)) return YES;
    }
    __attribute__((objc_precise_lifetime)) id attributes = DPAttributes(pane);
    return DPPinnedIn(attributes);
}

static BOOL DPIsSplit(NSArray<NSView *> *panes) { return panes.count > 1 || DPCombinedPanes(panes.firstObject).count > 1; }

static NSString *DPPaneTabID(NSView *pane) { return DPTabUUID(DPViewModelDelegate(pane), @"tabID"); }

static BOOL DPSameID(NSString *one, NSString *other) {
    return one && other && [one caseInsensitiveCompare:other] == NSOrderedSame;
}

static BOOL DPPaneIsSplit(NSView *pane) {
    NSView *tab = DPEnclosingTab(pane);
    Class content = tab ? objc_getClass(DPDiaTabContentView) : Nil;
    return content && DPCountViews(tab, content) > 1;
}

// Rows and top tabs hold one TabContentView per pane (one for them all from 1.62), tiles one controller per pane; only the item holding the front tab is what ⌘W means.
// Without an active tab, the selected split is the one in front, and any other selected item means the front tab isn't a pinned split.
static NSView *DPFocusedPinnedSplit(NSWindow *window) {
    if (!window) return nil;
    NSString *active = DPActiveTabID(window);
    NSView *onlyRow = nil, *onlyTile = nil, *selectedSplit = nil;
    NSUInteger rows = 0, tiles = 0, selectedSplits = 0;
    BOOL otherSelected = NO;
    for (NSView *tab in DPFindViews(DPDiaTabView)) {
        if (tab.window != window || tab.isHiddenOrHasHiddenAncestor) continue;
        NSArray<NSView *> *panes = DPViewsIn(tab, DPDiaTabContentView);
        BOOL selected = DPStateSelected(DPTabState(tab));
        if (!DPIsSplit(panes)) {
            if (selected) otherSelected = YES;
            continue;
        }
        BOOL pinned = NO;
        BOOL focused = DPSameID(DPTabUUID(DPViewModelDelegate(tab), @"tabID") ?: DPTabUUID(DPSwiftValue(tab, @"viewModel"), @"tabID"), active);
        for (NSView *pane in panes) {
            if (DPPaneIsPinned(pane)) pinned = YES;
            if (DPSameID(DPPaneTabID(pane), active)) focused = YES;
        }
        if (!pinned) {
            if (selected) otherSelected = YES;
            continue;
        }
        if (focused) return tab;
        if (selected) {
            selectedSplit = tab;
            selectedSplits++;
        }
        rows++;
        onlyRow = tab;
    }
    for (NSView *tile in DPFindViews(DPDiaPinnedTab)) {
        if (tile.window != window || tile.isHiddenOrHasHiddenAncestor) continue;
        BOOL selected = DPStateSelected(DPTabState(tile));
        id controller = DPViewModelDelegate(tile);
        NSString *itemDesc = [DPSwiftValue(controller, @"itemID") description];
        // A folder's itemID carries a group UUID, which is never a tab's.
        if (DPPaneControllerCount(controller) < 2 || [itemDesc.lowercaseString containsString:@"group"]) {
            if (selected) otherSelected = YES;
            continue;
        }
        NSString *itemUUID = itemDesc.length ? DPUUIDsIn(itemDesc.uppercaseString).firstObject : nil;
        if (DPSameID(itemUUID, active)) return tile;
        if (selected) {
            selectedSplit = tile;
            selectedSplits++;
        }
        tiles++;
        onlyTile = tile;
    }
    if (active) return nil;
    if (selectedSplits == 1) return selectedSplit;
    if (selectedSplits > 1 || otherSelected) return nil;
    if (rows == 1 && !tiles) return onlyRow;
    return tiles == 1 && !rows ? onlyTile : nil;
}

// Right-clicking a pinned or favorite Split View and choosing Close unloads it in place, keeping both panes.
static BOOL DPCloseItem(NSView *item) {
    NSMenu *menu = DPTabContextMenu(item);
    NSMenuItem *close = [menu itemWithTitle:@"Close"];
    // Other locales title it differently, but it is always the one bound to ⌘W.
    for (NSMenuItem *entry in close ? @[] : menu.itemArray) {
        if (entry.submenu || ![entry.keyEquivalent.lowercaseString isEqualToString:@"w"]) continue;
        if ((entry.keyEquivalentModifierMask & NSEventModifierFlagDeviceIndependentFlagsMask) != NSEventModifierFlagCommand) continue;
        close = entry;
        break;
    }
    if (!close || close.hidden || !close.enabled) return NO;
    [menu performActionForItemAtIndex:[menu indexOfItem:close]];
    return YES;
}

static BOOL DPOverlayOnTop(NSWindow *window) {
    if (window.attachedSheet) return YES;
    for (NSView *sub in window.contentView.subviews)
        if (DPIsKind(sub, "DPCommandBarOverlay") && !sub.isHiddenOrHasHiddenAncestor) return YES;
    // Dia 1.59 and later draw their own Peek in a host view.
    return DPFindView(window.contentView, ^BOOL(NSView *view) {
        return !view.isHiddenOrHasHiddenAncestor && (DPIsKind(view, "DPPeekCard") || DPIsKind(view, "_TtC15TabPresentation12PeekHostView")
                                                      || DPIsKind(view, "_TtC15TabPresentation21WorkspacePeekHostView"));
    }) != nil;
}

static void DPWindowController_closeFocusedContent(id self, SEL _cmd, id sender) {
    if (DPPinnedSplitClose.on) {
        NSWindow *window = DPValueForKey(self, @"window");
        if (window && window == NSApp.keyWindow && !DPOverlayOnTop(window)) {
            NSView *item = DPFocusedPinnedSplit(window);
            if (item && DPCloseItem(item)) return;
        }
    }
    DPCallOriginal(DPWindowController_closeFocusedContent, self, sender);
}

static char DPOriginalIconKey;

static NSImageView *DPIconView(NSView *content) {
    id standard = DPObjectIvar(content, "$__lazy_storage_$_standardIconView");
    if ([standard isKindOfClass:NSImageView.class]) return standard;
    static const char *const containers[] = {"$__lazy_storage_$_iconView", "$__lazy_storage_$_iconContainerView"};
    for (size_t i = 0; i < sizeof containers / sizeof *containers; i++) {
        NSView *container = DPObjectIvar(content, containers[i]);
        NSImageView *found = (NSImageView *)DPFindView(container, ^BOOL(NSView *view) { return [view isKindOfClass:NSImageView.class]; });
        if (found) return found;
    }
    return nil;
}

static NSImage *DPSplitIcon(void) {
    static NSImage *icon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightRegular];
        icon = [[NSImage imageWithSystemSymbolName:@"rectangle.split.2x1" accessibilityDescription:nil] imageWithSymbolConfiguration:config];
    });
    return icon;
}

// Dia leaves a Split View's icon slot empty and may hide it, so both are recorded and only what this tweak changed is put back.
static void DPShowSplitIcon(NSView *content, BOOL on) {
    NSImageView *icon = DPIconView(content);
    if (!icon) return;
    NSMutableDictionary *original = DPGet(icon, &DPOriginalIconKey);
    if (on) {
        if (!original) {
            if (icon.image) return;
            original = [NSMutableDictionary dictionaryWithObject:NSNull.null forKey:@"image"];
            DPSet(icon, &DPOriginalIconKey, original);
        }
        if (!icon.image) icon.image = DPSplitIcon();
        if (icon.hidden) {
            if (!original[@"hidden"]) original[@"hidden"] = @YES;
            icon.hidden = NO;
        }
        return;
    }
    if (![original isKindOfClass:NSMutableDictionary.class]) return;
    if (icon.image == DPSplitIcon()) icon.image = original[@"image"] == NSNull.null ? nil : original[@"image"];
    if (original[@"hidden"]) icon.hidden = [original[@"hidden"] boolValue];
    DPSet(icon, &DPOriginalIconKey, nil);
}

static void DPContent_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPContent_layout, self);
    // Dia 1.62 draws a split's site icons itself.
    if (!DPPinnedSplitClose.on || DPCombinedPanes(self) || !DPPaneIsPinned(self) || !DPPaneIsSplit(self)) return;
    DPShowSplitIcon(self, YES);
}

static NSArray<NSView *> *DPAllContents(void) {
    Class cls = objc_getClass(DPDiaTabContentView);
    NSMutableArray<NSView *> *out = [NSMutableArray array];
    if (!cls) return out;
    for (NSWindow *window in NSApp.windows) DPGatherViews(window.contentView, cls, out);
    return out;
}

static void DPApplyPinnedSplitClose(DPPatch *patch) {
    if (!patch->on) for (NSView *content in DPAllContents()) DPShowSplitIcon(content, NO);
    DPRelayoutTabContents();
}

static NSString *DPVerifyPinnedSplitClose(DPPatch *patch) {
    if (!DPIsHooked(objc_getClass(DPDiaWindowController), @selector(closeFocusedContent:), (IMP)DPWindowController_closeFocusedContent))
        return @"⌘W does not reach the tweak";
    if (!DPIsHooked(objc_getClass(DPDiaTabContentView), @selector(layout), (IMP)DPContent_layout))
        return @"tab content layout does not reach the tweak";
    for (NSView *content in DPFindViews(DPDiaTabContentView)) {
        if (content.needsLayout) continue;
        __attribute__((objc_precise_lifetime)) id attributes = DPAttributes(content);
        if (attributes && !DPPinnedIvar(attributes)) return @"can't tell which tabs are pinned";
        NSArray *combined = DPCombinedPanes(content);
        if (combined && !DPCanReadCombinedPanes(content)) return @"can't read a tab's panes";
        for (id controller in combined) {
            if (!DPIvar(controller, "attributesController")) return @"can't tell which tabs are pinned";
            __attribute__((objc_precise_lifetime)) id paneAttributes = DPPaneAttributes(controller);
            if (paneAttributes && !DPPinnedIvar(paneAttributes)) return @"can't tell which tabs are pinned";
        }
        if (combined || !DPPaneIsPinned(content) || !DPPaneIsSplit(content)) continue;
        NSImageView *icon = DPIconView(content);
        if (!icon) continue;
        if (patch->on && !icon.image) return @"a pinned split pane has no icon";
        if (!patch->on && DPGet(icon, &DPOriginalIconKey)) return @"a pinned split pane still shows the split icon";
    }
    if (!patch->on) return nil;
    for (NSView *tab in DPFindViews(DPDiaTabView)) {
        if (tab.isHiddenOrHasHiddenAncestor) continue;
        NSArray<NSView *> *panes = DPViewsIn(tab, DPDiaTabContentView);
        if (!DPIsSplit(panes) || !(DPViewModelDelegate(tab) || DPViewModelDelegate(panes.firstObject))) continue;
        BOOL pinned = NO;
        for (NSView *pane in panes) pinned = pinned || DPPaneIsPinned(pane);
        if (pinned && !(DPTabUUID(DPViewModelDelegate(tab), @"tabID") ?: DPPaneTabID(panes.firstObject))) return @"can't read a pinned split's tab ID";
    }
    for (NSView *tile in DPFindViews(DPDiaPinnedTab)) {
        if (tile.isHiddenOrHasHiddenAncestor) continue;
        id controller = DPViewModelDelegate(tile);
        if (!controller || DPPaneControllerCount(controller) < 2 || [[[DPSwiftValue(controller, @"itemID") description] lowercaseString] containsString:@"group"]) continue;
        if (!DPTabUUID(controller, @"itemID")) return @"can't read a favorite split's tab ID";
    }
    return nil;
}

static void DPInstallPinnedSplitClose(void) {
    DPHook(DPDiaWindowController, @selector(closeFocusedContent:), (IMP)DPWindowController_closeFocusedContent);
    DPHook(DPDiaTabContentView, @selector(layout), (IMP)DPContent_layout);
}

DP_PATCH(DPPinnedSplitClose) {
    .key = @"pinnedSplitClose",
    .order = 83,
    .section = @"Sidebar & Tab Bar",
    .group = @"pinnedTabs",
    .title = @"Unload Pinned Splits",
    .detail = @"Press ⌘W on a pinned or favorite Split View to unload it in place, keeping both panes, as right-clicking it and choosing Close does. Pinned splits also get a split icon so you can tell them apart.",
    .symbol = @"rectangle.split.2x1.fill",
    .tint = @"systemTealColor",
    .classes = DPClasses(DPDiaWindowController, DPDiaTabView, DPDiaTabContentView, DPDiaPinnedTab),
    .install = DPInstallPinnedSplitClose,
    .apply = DPApplyPinnedSplitClose,
    .verify = DPVerifyPinnedSplitClose,
};
