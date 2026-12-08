#import "SyncBridge.h"
#import "Patches/CommandBar/Tabs.h"
#import "Patches/PinnedTabCloseButton/PinnedTabs.h"
#import <objc/message.h>

typedef NS_ENUM(NSUInteger, DPBridgeAction) {
    DPBridgeFocusTab, DPBridgeCloseTab, DPBridgePinTab, DPBridgeUnpinTab,
    DPBridgeCloseGroup, DPBridgeUngroup, DPBridgeToggleGroup,
};

static NSTimeInterval DPBridgeNow(void) { return NSProcessInfo.processInfo.systemUptime; }

static void DPBridgeRetry(dispatch_block_t attempt) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), attempt);
}

static void DPBridgeVerify(NSTimeInterval deadline, BOOL (^changed)(void), NSString *error, DPBridgeActionReply done) {
    if (changed()) return done(nil);
    if (DPBridgeNow() >= deadline) return done(error);
    DPBridgeRetry(^{ DPBridgeVerify(deadline, changed, error, done); });
}

static BOOL DPBridgeSameID(NSString *a, NSString *b) {
    return a.length && b.length && [a caseInsensitiveCompare:b] == NSOrderedSame;
}

static id DPBridgeScriptWindow(NSString *windowID) {
    for (id window in DPAppleScriptWindows())
        if ([DPBridgeText(window, @selector(windowId)) isEqual:windowID]) return window;
    return nil;
}

static id DPBridgeScriptTab(id owner, NSString *tabID) {
    for (id tab in DPAppleScriptTabs(owner))
        if (DPBridgeSameID(DPBridgeText(tab, @selector(tabId)), tabID)) return tab;
    return nil;
}

static id DPBridgeFindTab(NSString *windowID, NSString *tabID) {
    id window = DPBridgeScriptWindow(windowID);
    for (id profile in DPBridgeProfiles(window)) {
        id tab = DPBridgeScriptTab(profile, tabID);
        if (tab) return tab;
    }
    return DPBridgeScriptTab(window, tabID);
}

static BOOL DPBridgeTabIsPinned(id tab, NSDictionary *metadata, NSString *tabID) {
    return [metadata[@"pinned"] containsObject:tabID.lowercaseString] ||
        ([tab respondsToSelector:@selector(isPinned)] && DPMsgBool(tab, @selector(isPinned)));
}

static BOOL DPBridgeUsableRow(NSView *view) {
    for (NSView *row = view; row && ![row isKindOfClass:NSCollectionView.class] && !DPIsKind(row, DPDiaTabStrip); row = row.superview)
        if (row.hidden) return NO;
    return view.window != nil;
}

static NSView *DPBridgeTabRow(NSWindow *window, NSString *tabID) {
    return DPFindView(window.contentView, ^BOOL(NSView *view) {
        if ((!DPIsKind(view, DPDiaTabView) && !DPIsKind(view, DPDiaPinnedTab)) || !DPBridgeUsableRow(view)) return NO;
        id model = DPSwiftValue(view, @"viewModel");
        return DPBridgeSameID(DPUUIDsIn([DPSwiftValue(model, @"tabID") description]).firstObject, tabID);
    });
}

static id DPBridgeObjectIvar(id object, const char *name) {
    void *slot = DPIvar(object, name);
    return slot ? *(__unsafe_unretained id *)slot : nil;
}

static NSView *DPBridgeFolderRow(NSWindow *window, NSString *groupID) {
    return DPFindView(window.contentView, ^BOOL(NSView *view) {
        return (DPIsKind(view, DPDiaTabGroupCell) || DPIsKind(view, DPDiaTabGroupView)) &&
            DPBridgeUsableRow(view) && DPBridgeSameID(DPBridgeGroupViewID(view), groupID);
    });
}

static NSView *DPBridgeFolderHeader(NSView *folder) {
    id header = DPBridgeObjectIvar(folder, "$__lazy_storage_$_headerContentView") ?:
        DPBridgeObjectIvar(folder, "$__lazy_storage_$_headerView");
    return [header isKindOfClass:NSView.class] ? header : folder;
}

static NSEvent *DPBridgeFolderEvent(NSView *folder, NSEventType type) {
    NSView *header = DPBridgeFolderHeader(folder);
    NSPoint point = [header convertPoint:NSMakePoint(NSMidX(header.bounds), NSMidY(header.bounds)) toView:nil];
    return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:DPBridgeNow()
                         windowNumber:folder.window.windowNumber context:nil eventNumber:0 clickCount:1
                             pressure:type != NSEventTypeLeftMouseUp];
}

static void DPBridgeToggleFolder(NSView *folder) {
    NSView *target = DPIsKind(folder, DPDiaTabGroupView) ? DPBridgeFolderHeader(folder) : folder;
    [target mouseDown:DPBridgeFolderEvent(folder, NSEventTypeLeftMouseDown)];
    if (target.window) [target mouseUp:DPBridgeFolderEvent(folder, NSEventTypeLeftMouseUp)];
}

static void DPBridgeRevealGroupAncestor(NSWindow *window, NSDictionary *metadata, NSString *itemID) {
    NSDictionary *parents = metadata[@"parents"];
    NSSet *expanded = DPBridgeExpandedGroups(window);
    NSMutableSet *visited = [NSMutableSet new];
    for (NSString *group = parents[itemID]; group && ![visited containsObject:group]; group = parents[group]) {
        [visited addObject:group];
        if ([expanded containsObject:group]) continue;
        NSView *folder = DPBridgeFolderRow(window, group);
        if (folder) return DPBridgeToggleFolder(folder);
    }
}

static BOOL DPBridgeCapturingFolderMenu;
static NSMenu *DPBridgeCapturedMenu;

static void DPBridgePopUpContextMenu(id self, SEL _cmd, NSMenu *menu, NSEvent *event, NSView *view) {
    if (NSThread.isMainThread && DPBridgeCapturingFolderMenu) {
        DPBridgeCapturedMenu = menu;
        return;
    }
    DPCallOriginal(DPBridgePopUpContextMenu, self, menu, event, view);
}

static BOOL DPBridgePopUpMenu(NSMenu *self, SEL _cmd, NSMenuItem *item, NSPoint point, NSView *view) {
    if (NSThread.isMainThread && DPBridgeCapturingFolderMenu) {
        DPBridgeCapturedMenu = self;
        return NO;
    }
    return DPCallOriginal(DPBridgePopUpMenu, self, item, point, view);
}

void DPBridgeInstallControls(void) {
    DPHookClass(object_getClass(NSMenu.class), @selector(popUpContextMenu:withEvent:forView:), (IMP)DPBridgePopUpContextMenu);
    DPHookClass(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), (IMP)DPBridgePopUpMenu);
}

static NSMenu *DPBridgeFolderMenu(NSView *folder) {
    NSView *target = DPIsKind(folder, DPDiaTabGroupView) ? DPBridgeFolderHeader(folder) : folder;
    DPBridgeCapturingFolderMenu = YES;
    [target rightMouseDown:DPBridgeFolderEvent(folder, NSEventTypeRightMouseDown)];
    DPBridgeCapturingFolderMenu = NO;
    NSMenu *menu = DPBridgeCapturedMenu;
    DPBridgeCapturedMenu = nil;
    return menu;
}

static NSMenuItem *DPBridgeMenuItem(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.hidden) continue;
        if ([item.title isEqual:title] && item.enabled) return item;
        NSMenuItem *nested = DPBridgeMenuItem(item.submenu, title);
        if (nested) return nested;
    }
    return nil;
}

static BOOL DPBridgeRunMenuItem(NSMenu *menu, NSString *title) {
    NSMenuItem *item = DPBridgeMenuItem(menu, title);
    if (!item) return NO;
    NSMenu *owner = item.menu;
    [owner performActionForItemAtIndex:[owner indexOfItem:item]];
    return YES;
}

static BOOL DPBridgeLiftTab(void) {
    NSMenu *tabs = [NSApp.mainMenu itemWithTitle:@"Tabs"].submenu;
    id<NSMenuDelegate> delegate = tabs.delegate;
    if ([delegate respondsToSelector:@selector(menuWillOpen:)]) [delegate menuWillOpen:tabs];
    if ([delegate respondsToSelector:@selector(menuNeedsUpdate:)]) [delegate menuNeedsUpdate:tabs];
    [tabs update];
    NSMenuItem *item = DPBridgeMenuItem(tabs, @"Remove from Group");
    if ([delegate respondsToSelector:@selector(menuDidClose:)]) [delegate menuDidClose:tabs];
    return item && [NSApp sendAction:item.action to:item.target from:item];
}

static void DPBridgeSelectTab(NSWindow *window, id tab) {
    if (window.isMiniaturized) [window deminiaturize:nil];
    [window makeKeyAndOrderFront:nil];
    DPFocusTab(tab);
}

static void DPBridgeCloseTabs(NSArray *tabs, NSString *windowID, DPBridgeActionReply done) {
    NSMutableArray<NSString *> *ids = [NSMutableArray new];
    for (id tab in tabs) {
        NSString *tabID = DPBridgeText(tab, @selector(tabId));
        if (!tabID.length || ![tab respondsToSelector:@selector(close:)]) return done(@"Dia does not support closing these tabs");
        [ids addObject:tabID];
    }
    for (NSString *tabID in ids) DPCloseTab(DPBridgeFindTab(windowID, tabID));
    DPBridgeVerify(DPBridgeNow() + 1.5, ^BOOL{
        for (NSString *tabID in ids) if (DPBridgeFindTab(windowID, tabID)) return NO;
        return YES;
    }, @"Dia did not close every requested tab", done);
}

static BOOL DPBridgeClosePinnedRow(NSView *row) {
    NSView *content = DPFindView(row, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaTabContentView); });
    SEL click = NSSelectorFromString(@"closeButtonClicked");
    if (![content respondsToSelector:click]) return NO;
    return DPClickWithCloseStyle(content, 0, ^{ ((void (*)(id, SEL))objc_msgSend)(content, click); });
}

static void DPBridgeSetTabPinned(NSWindow *window, NSString *windowID, NSString *tabID, NSString *profileID,
                                 BOOL pin, NSString *liftedFrom, BOOL selected, NSTimeInterval deadline, DPBridgeActionReply done) {
    id tab = DPBridgeFindTab(windowID, tabID);
    if (!tab) return done(@"Dia tab not found");
    NSDictionary *metadata = DPBridgeModel()[@"profiles"][profileID];
    if (DPBridgeTabIsPinned(tab, metadata, tabID) == pin) return done(nil);
    if (DPBridgeNow() >= deadline) return done(@"Dia did not change the tab's pin state");
    NSView *row = DPBridgeTabRow(window, tabID);
    NSMenu *menu = row ? DPTabContextMenu(row) : nil;
    NSString *parent = metadata[@"parents"][tabID.lowercaseString];
    if (![parent isEqual:liftedFrom] && DPBridgeRunMenuItem(menu, pin ? @"Pin as Tab" : @"Unpin")) {
        return DPBridgeVerify(deadline, ^BOOL{
            id current = DPBridgeFindTab(windowID, tabID);
            return current && DPBridgeTabIsPinned(current, DPBridgeModel()[@"profiles"][profileID], tabID) == pin;
        }, @"Dia did not change the tab's pin state", done);
    }
    if (!selected) {
        DPBridgeSelectTab(window, tab);
        selected = YES;
    } else if (!row) {
        DPBridgeRevealGroupAncestor(window, metadata, tabID.lowercaseString);
    } else if (!pin && parent && ![parent isEqual:liftedFrom]) {
        if (menu && DPBridgeMenuItem(menu, @"Edit Pinned Page") &&
            DPBridgeSameID(DPActiveTabID(window), tabID) && window.isKeyWindow && DPBridgeLiftTab()) {
            liftedFrom = parent;
        }
    }
    DPBridgeRetry(^{ DPBridgeSetTabPinned(window, windowID, tabID, profileID, pin, liftedFrom, selected, deadline, done); });
}

static void DPBridgeChangeTabPin(DPBridgeAction action, NSWindow *window, NSString *windowID, NSString *tabID,
                                 NSString *profileID, DPBridgeActionReply done) {
    NSString *previousTabID = DPActiveTabID(window);
    DPBridgeSetTabPinned(window, windowID, tabID, profileID, action == DPBridgePinTab, nil, NO, DPBridgeNow() + 2, ^(NSString *error) {
        if (previousTabID && !DPBridgeSameID(previousTabID, tabID) && DPBridgeSameID(DPActiveTabID(window), tabID))
            DPFocusTab(DPBridgeFindTab(windowID, previousTabID));
        if (action != DPBridgeCloseTab) return done(error);
        id current = DPBridgeFindTab(windowID, tabID);
        if (!current) return done(nil);
        if (error) return done(error);
        DPBridgeCloseTabs(@[current], windowID, done);
    });
}

static void DPBridgeControlTab(DPBridgeAction action, id scriptWindow, NSWindow *window, NSDictionary *params, DPBridgeActionReply done) {
    NSString *windowID = params[@"windowId"], *tabID = params[@"tabId"], *profileID = params[@"profileId"];
    if (!tabID.length) return done(@"tabId is required");
    if ((action == DPBridgePinTab || action == DPBridgeUnpinTab) && !profileID.length) return done(@"profileId is required");
    NSDictionary *model = DPBridgeModel(), *profileIDs = DPBridgeProfileIDs(model);
    id tab = nil;
    for (id profile in DPBridgeProfiles(scriptWindow)) {
        NSString *identifier = DPBridgeProfileID(profile, profileIDs);
        if (profileID.length && ![identifier isEqual:profileID]) continue;
        tab = DPBridgeScriptTab(profile, tabID);
        if (tab) { profileID = identifier; break; }
    }
    if (!tab && !profileID.length) tab = DPBridgeScriptTab(scriptWindow, tabID);
    if (!tab) return done(@"Dia tab not found");
    if (action == DPBridgeFocusTab) {
        if (![tab respondsToSelector:@selector(focus:)]) return done(@"Dia does not support focusing this tab");
        [NSApp activateIgnoringOtherApps:YES];
        DPBridgeSelectTab(window, tab);
        return done(nil);
    }
    profileID = profileID ?: @"";
    BOOL pinned = DPBridgeTabIsPinned(tab, model[@"profiles"][profileID], tabID);
    if (action == DPBridgeCloseTab && !pinned) return DPBridgeCloseTabs(@[tab], windowID, done);
    if (action == DPBridgeCloseTab && DPBridgeClosePinnedRow(DPBridgeTabRow(window, tabID))) {
        return DPBridgeVerify(DPBridgeNow() + 0.5, ^BOOL{
            return !DPBridgeFindTab(windowID, tabID);
        }, @"Dia's close button kept the pinned tab", ^(NSString *error) {
            if (!error) return done(nil);
            DPBridgeChangeTabPin(action, window, windowID, tabID, profileID, done);
        });
    }
    DPBridgeChangeTabPin(action, window, windowID, tabID, profileID, done);
}

static void DPBridgeControlGroupRow(DPBridgeAction action, NSWindow *window, id profile, NSString *profileID, NSString *groupID,
                                     BOOL pinned, NSTimeInterval deadline, DPBridgeActionReply done) {
    NSDictionary *metadata = DPBridgeModel()[@"profiles"][profileID];
    if (!metadata[@"groups"][groupID] && action == DPBridgeCloseGroup) return done(nil);
    NSView *folder = DPBridgeFolderRow(window, groupID);
    if (!folder) {
        if (DPBridgeNow() >= deadline) return done(@"Dia could not show the group header");
        id active = DPBridgeGet(DPScriptWindow(window), @selector(activeProfile));
        if (!DPBridgeSameID(DPBridgeSpace(active), DPBridgeSpace(profile))) DPFocusTab(profile);
        else DPBridgeRevealGroupAncestor(window, metadata, groupID);
        return DPBridgeRetry(^{ DPBridgeControlGroupRow(action, window, profile, profileID, groupID, pinned, deadline, done); });
    }
    if (action == DPBridgeToggleGroup) {
        BOOL wasExpanded = [DPBridgeExpandedGroups(window) containsObject:groupID];
        DPBridgeToggleFolder(folder);
        return DPBridgeVerify(deadline, ^BOOL{
            return [DPBridgeExpandedGroups(window) containsObject:groupID] != wasExpanded;
        }, @"Dia did not change the folder's expansion", done);
    }
    NSMenu *menu = DPBridgeFolderMenu(folder);
    NSString *title = action == DPBridgeUngroup ? @"Separate Tabs" : pinned ? @"Delete" : @"Close";
    if (pinned != ([menu itemWithTitle:@"Unpin"] != nil) || !DPBridgeRunMenuItem(menu, title))
        return done(@"Dia does not support this group action");
    DPBridgeVerify(deadline, ^BOOL{
        return DPBridgeModel()[@"profiles"][profileID][@"groups"][groupID] == nil;
    }, @"Dia kept the group", done);
}

static NSArray *DPBridgeGroupSessions(id group) {
    id values = DPBridgeGet(group, @selector(tabSessionIds));
    NSMutableOrderedSet *sessions = [NSMutableOrderedSet orderedSet];
    for (id value in [values isKindOfClass:NSArray.class] ? values : @[]) {
        long long sid = DPLongID(value);
        if (sid > 0) [sessions addObject:@(sid)];
    }
    return sessions.array;
}

static id DPBridgeGroupWithID(NSArray *groups, NSString *groupID) {
    for (id group in groups)
        if (DPBridgeSameID(DPBridgeText(group, @selector(groupId)), groupID)) return group;
    return nil;
}

static void DPBridgeVerifyBrowserGroup(id delegate, id browser, NSString *groupID, NSTimeInterval deadline,
                                        BOOL (^matches)(id), NSString *error, DPBridgeActionReply done) {
    DPLoadTabGroups(delegate, browser, ^(NSArray *groups) {
        if (matches(DPBridgeGroupWithID(groups, groupID))) return done(nil);
        if (DPBridgeNow() >= deadline) return done(error);
        DPBridgeRetry(^{ DPBridgeVerifyBrowserGroup(delegate, browser, groupID, deadline, matches, error, done); });
    });
}

static void DPBridgeRunGroupAction(DPBridgeAction action, id browser, id group, id profile, NSString *windowID, NSString *profileID,
                                    NSDictionary *metadata, DPBridgeActionReply done) {
    id delegate = DPGroupingDelegate(browser);
    NSString *groupID = DPBridgeText(group, @selector(groupId));
    NSArray *sessions = DPBridgeGroupSessions(group);
    if (action == DPBridgeUngroup) {
        if (!sessions.count || ![delegate respondsToSelector:@selector(browser:removeTabsFromGroupWithSessionIds:completion:)])
            return done(@"Dia cannot ungroup these tabs");
        return DPRemoveFromGroups(delegate, browser, sessions, ^{
            DPBridgeVerifyBrowserGroup(delegate, browser, groupID, DPBridgeNow() + 1, ^BOOL(id current) {
                return !DPBridgeGroupSessions(current).count;
            }, @"Dia kept tabs in the group", done);
        });
    }
    if (action == DPBridgeToggleGroup) {
        SEL selector = @selector(browser:updateTabGroupWithId:properties:completion:);
        id properties = [objc_getClass(DPDiaTabGroupProperties) new];
        if (![group respondsToSelector:@selector(collapsed)] || ![properties respondsToSelector:@selector(setCollapsed:)] ||
            ![delegate respondsToSelector:selector]) return done(@"Dia cannot change this group's expansion");
        BOOL collapsed = !DPMsgBool(group, @selector(collapsed));
        ((void (*)(id, SEL, id))objc_msgSend)(properties, @selector(setCollapsed:), @(collapsed));
        if (collapsed) DPFoldedAt = CACurrentMediaTime();
        void (*update)(id, SEL, id, NSString *, id, void (^)(id)) = (void *)objc_msgSend;
        return update(delegate, selector, browser, groupID, properties, ^(id result) {
            dispatch_async(dispatch_get_main_queue(), ^{
                DPBridgeVerifyBrowserGroup(delegate, browser, groupID, DPBridgeNow() + 1, ^BOOL(id current) {
                    return [current respondsToSelector:@selector(collapsed)] && DPMsgBool(current, @selector(collapsed)) == collapsed;
                }, @"Dia did not change the group's expansion", done);
            });
        });
    }
    NSMutableSet *unmatched = [NSMutableSet setWithArray:sessions];
    NSMutableArray *tabs = [NSMutableArray new];
    for (id tab in DPAppleScriptTabs(profile)) {
        NSString *tabID = DPBridgeText(tab, @selector(tabId));
        if (!tabID.length) continue;
        long long sid = DPLongID(tabID);
        NSMutableSet *matching = [NSMutableSet setWithArray:metadata[@"sessions"][tabID.lowercaseString] ?: @[]];
        if (sid > 0) [matching addObject:@(sid)];
        [matching intersectSet:unmatched];
        if (!matching.count) continue;
        if (DPBridgeTabIsPinned(tab, metadata, tabID)) return done(@"The group contains a pinned tab");
        [unmatched minusSet:matching];
        [tabs addObject:tab];
    }
    if (unmatched.count) return done(@"Dia could not identify every group member");
    DPBridgeCloseTabs(tabs, windowID, ^(NSString *error) {
        if (error) return done(error);
        // Dia can keep an empty group header after the last member's AppleScript close:.
        DPBridgeControlGroupRow(DPBridgeCloseGroup, DPBridgeWindow(windowID), profile, profileID, groupID.lowercaseString, NO, DPBridgeNow() + 1.5, done);
    });
}

static void DPBridgeControlGroup(DPBridgeAction action, id scriptWindow, NSWindow *window, NSDictionary *params, DPBridgeActionReply done) {
    NSString *windowID = params[@"windowId"], *groupID = params[@"groupId"], *profileID = params[@"profileId"];
    if (!groupID.length || !profileID.length) return done(@"groupId and profileId are required");
    NSString *windowPrefix = [windowID stringByAppendingString:@"::"];
    if ([groupID hasPrefix:windowPrefix]) groupID = [groupID substringFromIndex:windowPrefix.length];
    groupID = groupID.lowercaseString;
    NSString *pinnedParam = params[@"isPinned"];
    if (action == DPBridgeCloseGroup && ![@[@"0", @"1"] containsObject:pinnedParam ?: @""])
        return done(@"isPinned must be 0 or 1");
    NSDictionary *model = DPBridgeModel(), *profileIDs = DPBridgeProfileIDs(model), *metadata = model[@"profiles"][profileID];
    NSDictionary *group = metadata[@"groups"][groupID];
    BOOL pinned = [group[@"isPinned"] boolValue];
    if (action == DPBridgeCloseGroup && pinned != pinnedParam.boolValue) return done(@"The group's pin state has changed");
    NSMutableArray *profiles = [NSMutableArray new];
    for (id profile in DPBridgeProfiles(scriptWindow)) {
        if (![DPBridgeProfileID(profile, profileIDs) isEqual:profileID]) continue;
        if (group && ![group[@"space"] isEqual:DPBridgeSpace(profile)]) continue;
        [profiles addObject:profile];
    }
    if (!profiles.count) return done(@"Dia profile not found in this window");
    if (pinned) return DPBridgeControlGroupRow(action, window, profiles.firstObject, profileID, groupID, YES, DPBridgeNow() + 2, done);
    if ([group[@"window"] length] && ![group[@"window"] isEqual:windowID]) return done(@"Dia group not found in this window");
    if (profiles.count != 1) return done(@"Dia could not uniquely identify the group's space");
    id profile = profiles.firstObject;
    for (id browser in DPTrackedBrowsers()) {
        NSWindow *native = DPBrowserWindow(browser);
        if (native ? native != window : ![DPBridgeText(browser, @selector(windowIdentifier)) isEqual:windowID]) continue;
        if (DPBridgeIsPrivateBrowser(browser) || !DPBridgeBrowserMatchesProfile(browser, profileID, DPBridgeText(profile, @selector(name)))) continue;
        id delegate = DPGroupingDelegate(browser);
        if (![delegate respondsToSelector:@selector(browser:getAllTabGroupsWithCompletion:)]) continue;
        return DPLoadTabGroups(delegate, browser, ^(NSArray *groups) {
            id info = DPBridgeGroupWithID(groups, groupID);
            if (!info) return done(@"Dia tab group not found");
            DPBridgeRunGroupAction(action, browser, info, profile, windowID, profileID, metadata, done);
        });
    }
    done(@"Dia could not read groups in this profile");
}

BOOL DPBridgeControl(NSString *method, NSDictionary<NSString *, NSString *> *params, DPBridgeActionReply reply) {
    static NSArray *methods;
    if (!methods) methods = @[@"focusTab", @"closeTab", @"pinTab", @"unpinTab", @"closeTabGroup", @"ungroupTabGroup", @"toggleCollapseTabGroup"];
    NSUInteger action = [methods indexOfObject:method];
    if (action == NSNotFound) return NO;
    NSString *windowID = params[@"windowId"];
    id scriptWindow = DPBridgeScriptWindow(windowID);
    NSWindow *window = DPBridgeWindow(windowID);
    if (!windowID.length) reply(@"windowId is required");
    else if (!scriptWindow || !window || DPBridgeIsPrivateWindow(scriptWindow, window)) reply(@"Dia window not found");
    else {
        __block BOOL replied = NO;
        DPBridgeActionReply done = ^(NSString *error) {
            if (replied) return;
            replied = YES;
            reply(error);
        };
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ done(@"Dia did not complete the action"); });
        if (action <= DPBridgeUnpinTab) DPBridgeControlTab(action, scriptWindow, window, params, done);
        else DPBridgeControlGroup(action, scriptWindow, window, params, done);
    }
    return YES;
}
