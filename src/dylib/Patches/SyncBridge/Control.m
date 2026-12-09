#import "SyncBridge.h"
#import "Patches/CommandBar/Tabs.h"
#import "Patches/PinnedTabCloseButton/PinnedTabs.h"
#import <objc/message.h>

typedef NS_ENUM(NSUInteger, DPBridgeAction) {
    DPBridgeFocusTab, DPBridgeCloseTab, DPBridgePinTab, DPBridgeUnpinTab,
    DPBridgeCloseGroup, DPBridgeUngroup, DPBridgeToggleGroup,
};

static NSTimeInterval DPBridgeNow(void) { return NSProcessInfo.processInfo.systemUptime; }
static NSString *const DPBridgePinStateUnknown = @"Dia could not confirm the tab's pin state";
static NSString *const DPBridgePinChangedBeforeClose = @"The tab's pin state changed on Mac — tab was not closed";
static NSString *const DPBridgeBookmarkLoading = @"retryable: bookmark model loading";
typedef NS_ENUM(NSInteger, DPBridgeBookmarkNodeType) {
    DPBridgeBookmarkBar = 3, DPBridgeBookmarkOther, DPBridgeBookmarkMobile
};
extern BOOL DPBridgeWindowIsRegular(id window, NSWindow *native);
extern BOOL DPBridgeBrowserIsRegular(id browser);
extern BOOL DPBridgeHasRegularUserDataProfile(NSString *profileID);

@interface DPBridgeControlState : NSObject
@property(nonatomic) NSTimeInterval deadline;
@property(nonatomic) uint64_t generation;
@property(nonatomic) BOOL cancelled;
@property(nonatomic) BOOL mutated;
@property(nonatomic, copy) NSString *liftedFrom;
@property(nonatomic, copy) NSString *originalFolderID;
@property(nonatomic) BOOL observedLift;
@property(nonatomic) BOOL verifiedUnpin;
@property(nonatomic) BOOL guardsPinnedClose;
@property(nonatomic, weak) NSWindow *window;
@property(nonatomic, strong) id scriptWindow;
@property(nonatomic, copy) NSString *revealedProfileID;
@property(nonatomic, strong) NSMutableOrderedSet<NSString *> *revealedGroups;
@property(nonatomic, copy) NSString *(^describeFailure)(DPBridgeControlState *, NSString *);
@property(nonatomic, copy) DPBridgeActionReply reply;
@end

@implementation DPBridgeControlState
@end

static void DPBridgeRestoreAncestors(DPBridgeControlState *state);
static NSMutableSet<DPBridgeControlState *> *DPBridgeActiveControls;

static void DPBridgeFinish(DPBridgeControlState *state, NSString *error) {
    DPBridgeActionReply reply = state.reply;
    if (!reply) return;
    state.reply = nil;
    [DPBridgeActiveControls removeObject:state];
    if (DPBridgeGeneration == state.generation) {
        if (error && state.describeFailure) error = state.describeFailure(state, error);
        if (DPBridgeWindowIsRegular(state.scriptWindow, state.window)) DPBridgeRestoreAncestors(state);
        if (state.mutated) DPBridgeMarkChanged();
    }
    state.cancelled = YES;
    reply(error);
}

void DPBridgeCancelControls(void) {
    for (DPBridgeControlState *state in DPBridgeActiveControls.allObjects)
        DPBridgeFinish(state, @"Sync Bridge is disabled");
}

static BOOL DPBridgeCanContinue(DPBridgeControlState *state) {
    if (state.cancelled || !state.reply) return NO;
    if (DPBridgeGeneration != state.generation) {
        DPBridgeFinish(state, @"Sync Bridge is disabled");
        return NO;
    }
    if (DPBridgeNow() < state.deadline) return YES;
    DPBridgeFinish(state, @"Dia did not complete the action");
    return NO;
}

static BOOL DPBridgeBeginMutation(DPBridgeControlState *state) {
    if (!DPBridgeCanContinue(state)) return NO;
    if (!DPBridgeWindowIsRegular(state.scriptWindow, state.window)) {
        DPBridgeFinish(state, @"Dia window not found");
        return NO;
    }
    state.mutated = YES;
    return YES;
}

static BOOL DPBridgeMutationSettled(DPBridgeControlState *state) {
    if (!DPBridgeCanContinue(state)) return NO;
    DPBridgeMarkChanged();
    return YES;
}

static void DPBridgeRetry(DPBridgeControlState *state, dispatch_block_t attempt) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (DPBridgeCanContinue(state)) attempt();
    });
}

static void DPBridgeVerify(DPBridgeControlState *state, NSTimeInterval deadline, BOOL (^changed)(void),
                           NSString *error, DPBridgeActionReply done) {
    if (!DPBridgeCanContinue(state)) return;
    if (changed()) return done(nil);
    if (DPBridgeNow() >= deadline) return done(error);
    DPBridgeRetry(state, ^{ DPBridgeVerify(state, deadline, changed, error, done); });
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
    BOOL favorite = [tab respondsToSelector:@selector(isPinned)] && DPMsgBool(tab, @selector(isPinned));
    return favorite || [metadata[@"pinned"] containsObject:tabID.lowercaseString];
}

static NSNumber *DPBridgeConfirmedPinState(id tab, NSDictionary *metadata, NSString *tabID) {
    if (DPBridgeTabIsPinned(tab, metadata, tabID)) return @YES;
    if ([tab respondsToSelector:@selector(isPinned)] && [metadata[@"unpinned"] containsObject:tabID.lowercaseString]) return @NO;
    return nil;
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

static void DPBridgeClickFolder(DPBridgeControlState *state, NSView *folder) {
    if (state.cancelled || DPBridgeGeneration != state.generation) return;
    NSView *target = DPIsKind(folder, DPDiaTabGroupView) ? DPBridgeFolderHeader(folder) : folder;
    [target mouseDown:DPBridgeFolderEvent(folder, NSEventTypeLeftMouseDown)];
    // mouseDown starts AppKit's click, so finish that same gesture even if its handler runs past the deadline.
    if (!state.cancelled && DPBridgeGeneration == state.generation && target.window)
        [target mouseUp:DPBridgeFolderEvent(folder, NSEventTypeLeftMouseUp)];
}

static void DPBridgeToggleFolder(DPBridgeControlState *state, NSView *folder) {
    if (DPBridgeBeginMutation(state)) DPBridgeClickFolder(state, folder);
}

static void DPBridgeRestoreAncestors(DPBridgeControlState *state) {
    NSWindow *window = state.window;
    if (!window || !state.revealedGroups.count) return;
    NSDictionary *groups = DPBridgeModel()[@"profiles"][state.revealedProfileID][@"groups"];
    NSArray *revealed = state.revealedGroups.array;
    [state.revealedGroups removeAllObjects];
    for (NSString *groupID in revealed.reverseObjectEnumerator) {
        if (state.cancelled || DPBridgeGeneration != state.generation) return;
        if (!groups[groupID] || ![DPBridgeExpandedGroups(window) containsObject:groupID]) continue;
        NSView *folder = DPBridgeFolderRow(window, groupID);
        if (folder) DPBridgeClickFolder(state, folder);
    }
}

static void DPBridgeRevealGroupAncestor(DPBridgeControlState *state, NSWindow *window, NSString *profileID,
                                        NSDictionary *metadata, NSString *itemID) {
    if (!DPBridgeCanContinue(state)) return;
    NSDictionary *parents = metadata[@"parents"];
    NSSet *expanded = DPBridgeExpandedGroups(window);
    NSMutableOrderedSet *ancestors = [NSMutableOrderedSet new];
    for (NSString *group = parents[itemID]; group && ![ancestors containsObject:group]; group = parents[group])
        [ancestors addObject:group];
    for (NSString *group in ancestors.reverseObjectEnumerator) {
        if ([expanded containsObject:group]) continue;
        NSView *folder = DPBridgeFolderRow(window, group);
        if (!folder) continue;
        if (!DPBridgeBeginMutation(state)) return;
        if (!state.revealedGroups) state.revealedGroups = [NSMutableOrderedSet new];
        state.revealedProfileID = profileID;
        [state.revealedGroups addObject:group];
        return DPBridgeClickFolder(state, folder);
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

static NSMenuItem *DPBridgeFindMenuItem(NSMenu *menu, NSString *title, BOOL enabledOnly) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.hidden) continue;
        if ([item.title caseInsensitiveCompare:title] == NSOrderedSame && (!enabledOnly || item.enabled)) return item;
        NSMenuItem *nested = DPBridgeFindMenuItem(item.submenu, title, enabledOnly);
        if (nested) return nested;
    }
    return nil;
}

static NSMenuItem *DPBridgeMenuItem(NSMenu *menu, NSString *title) {
    return DPBridgeFindMenuItem(menu, title, YES);
}

static BOOL DPBridgeRunMenuItem(DPBridgeControlState *state, NSMenu *menu, NSString *title) {
    NSMenuItem *item = DPBridgeMenuItem(menu, title);
    if (!item || !DPBridgeBeginMutation(state)) return NO;
    NSMenu *owner = item.menu;
    [owner performActionForItemAtIndex:[owner indexOfItem:item]];
    return YES;
}

static BOOL DPBridgeLiftTab(DPBridgeControlState *state) {
    if (!DPBridgeCanContinue(state)) return NO;
    NSMenu *tabs = [NSApp.mainMenu itemWithTitle:@"Tabs"].submenu;
    id<NSMenuDelegate> delegate = tabs.delegate;
    if ([delegate respondsToSelector:@selector(menuWillOpen:)]) [delegate menuWillOpen:tabs];
    if ([delegate respondsToSelector:@selector(menuNeedsUpdate:)]) [delegate menuNeedsUpdate:tabs];
    [tabs update];
    NSMenuItem *item = DPBridgeMenuItem(tabs, @"Remove from Group");
    if ([delegate respondsToSelector:@selector(menuDidClose:)]) [delegate menuDidClose:tabs];
    return item && DPBridgeBeginMutation(state) && [NSApp sendAction:item.action to:item.target from:item];
}

static void DPBridgeSelectTab(DPBridgeControlState *state, NSWindow *window, id tab) {
    if (window.isMiniaturized && DPBridgeBeginMutation(state)) [window deminiaturize:nil];
    if (DPBridgeBeginMutation(state)) [window makeKeyAndOrderFront:nil];
    if (DPBridgeBeginMutation(state)) DPFocusTab(tab);
}

static void DPBridgeCloseTabs(DPBridgeControlState *state, NSArray *tabs, NSString *windowID,
                              NSString *profileID, DPBridgeActionReply done) {
    NSMutableArray<NSString *> *ids = [NSMutableArray new];
    for (id tab in tabs) {
        NSString *tabID = DPBridgeText(tab, @selector(tabId));
        if (!tabID.length || ![tab respondsToSelector:@selector(close:)]) return done(@"Dia does not support closing these tabs");
        [ids addObject:tabID];
    }
    for (NSString *tabID in ids) {
        id tab = DPBridgeFindTab(windowID, tabID);
        if (!tab) continue;
        NSNumber *pin = DPBridgeConfirmedPinState(tab, DPBridgeModel()[@"profiles"][profileID], tabID);
        if (!pin) return done(DPBridgePinStateUnknown);
        if (pin.boolValue) return done(DPBridgePinChangedBeforeClose);
        if (!DPBridgeBeginMutation(state)) return;
        DPCloseTab(tab);
    }
    DPBridgeVerify(state, DPBridgeNow() + 1.5, ^BOOL{
        for (NSString *tabID in ids) if (DPBridgeFindTab(windowID, tabID)) return NO;
        return YES;
    }, @"Dia did not close every requested tab", done);
}

static BOOL DPBridgeClosePinnedRow(DPBridgeControlState *state, NSView *row) {
    NSView *content = DPFindView(row, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaTabContentView); });
    SEL click = NSSelectorFromString(@"closeButtonClicked");
    if (![content respondsToSelector:click] || !DPBridgeBeginMutation(state)) return NO;
    return DPClickWithCloseStyle(content, 0, ^{
        if (DPBridgeBeginMutation(state)) ((void (*)(id, SEL))objc_msgSend)(content, click);
    });
}

static void DPBridgeKeepPinnedURL(DPBridgeControlState *state, NSWindow *window, NSString *windowID, NSString *tabID,
                                  NSString *profileID, NSString *url, BOOL replacementRequested, NSTimeInterval deadline,
                                  DPBridgeActionReply done) {
    if (!DPBridgeCanContinue(state)) return;
    id tab = DPBridgeFindTab(windowID, tabID);
    if (!tab) return done(@"Dia tab not found");
    if (url && ![DPBridgeText(tab, @selector(URL)) isEqual:url])
        return done(@"Dia pinned the tab but its current URL changed before the pinned URL was verified");
    NSView *row = DPBridgeTabRow(window, tabID);
    NSView *content = DPFindView(row, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaTabContentView); });
    id attributes = DPAttributes(content);
    NSString *savedURL = DPText(DPSwiftValue(DPSwiftValue(attributes, @"stored"), @"url"));
    NSMenu *menu = row ? DPTabContextMenu(row) : nil;
    NSString *replaceTitle = @"Replace Pinned URL with Current";
    NSMenuItem *replace = DPBridgeFindMenuItem(menu, replaceTitle, NO);
    BOOL needsReplacement = replace || (savedURL.length && url.length && ![savedURL isEqual:url]) ||
        DPBridgeFindMenuItem(menu, @"Return to Pinned URL", NO) ||
        DPBridgeFindMenuItem(menu, @"Reset Pinned Tab to Base URL", NO);
    BOOL pinnedMenuReady = DPBridgeMenuItem(menu, @"Unpin") || DPBridgeMenuItem(menu, @"Edit Pinned Page");
    if (!replacementRequested && replace.enabled && DPBridgeRunMenuItem(state, menu, replaceTitle)) {
        replacementRequested = YES;
        deadline = DPBridgeNow() + 0.4;
    } else if (!needsReplacement && savedURL.length && url.length) {
        return done(nil);
    } else if (DPBridgeNow() >= deadline) {
        if (!needsReplacement && pinnedMenuReady) return done(nil);
        return done(needsReplacement || replacementRequested ? @"Dia pinned the tab but could not replace its pinned URL with the current page" :
                    @"Dia pinned the tab but could not check its pinned URL");
    } else if (!row) {
        if (DPBridgeSameID(DPActiveTabID(window), tabID)) {
            NSDictionary *metadata = DPBridgeModel()[@"profiles"][profileID];
            DPBridgeRevealGroupAncestor(state, window, profileID, metadata, tabID.lowercaseString);
        } else {
            DPBridgeSelectTab(state, window, tab);
        }
    }
    DPBridgeRetry(state, ^{
        DPBridgeKeepPinnedURL(state, window, windowID, tabID, profileID, url, replacementRequested, deadline, done);
    });
}

static void DPBridgeSetTabPinned(DPBridgeControlState *state, NSWindow *window, NSString *windowID, NSString *tabID,
                                 NSString *profileID, NSString *expectedURL, BOOL pin, BOOL selected, NSTimeInterval deadline,
                                 DPBridgeActionReply done) {
    if (!DPBridgeCanContinue(state)) return;
    id tab = DPBridgeFindTab(windowID, tabID);
    if (!tab) return done(@"Dia tab not found");
    NSDictionary *metadata = DPBridgeModel()[@"profiles"][profileID];
    NSNumber *confirmedPin = DPBridgeConfirmedPinState(tab, metadata, tabID);
    if (!confirmedPin || !metadata) return done(DPBridgePinStateUnknown);
    NSString *parent = metadata[@"parents"][tabID.lowercaseString];
    if (state.originalFolderID && ![parent isEqual:state.originalFolderID]) state.observedLift = YES;
    BOOL pinned = confirmedPin.boolValue;
    NSString *url = pin ? DPBridgeText(tab, @selector(URL)) : nil;
    if (state.guardsPinnedClose && !pinned) return done(DPBridgePinChangedBeforeClose);
    if (expectedURL && ![expectedURL isEqual:url])
        return done(pinned ? @"Dia kept the tab pinned but its current URL changed before the pinned URL was verified" :
                    @"The tab's URL changed on Mac — tab was not pinned");
    if (pinned == pin) {
        if (!pin) return done(nil);
        return DPBridgeKeepPinnedURL(state, window, windowID, tabID, profileID, url, NO, DPBridgeNow() + 0.8, done);
    }
    if (DPBridgeNow() >= deadline) return done(@"Dia did not change the tab's pin state");
    NSView *row = DPBridgeTabRow(window, tabID);
    NSMenu *menu = row ? DPTabContextMenu(row) : nil;
    if (![parent isEqual:state.liftedFrom] && DPBridgeRunMenuItem(state, menu, pin ? @"Pin as Tab" : @"Unpin")) {
        return DPBridgeVerify(state, deadline, ^BOOL{
            id current = DPBridgeFindTab(windowID, tabID);
            NSDictionary *live = DPBridgeModel()[@"profiles"][profileID];
            NSNumber *confirmed = DPBridgeConfirmedPinState(current, live, tabID);
            return current && live && confirmed != nil && confirmed.boolValue == pin;
        }, @"Dia did not change the tab's pin state", ^(NSString *error) {
            if (error || !pin) return done(error);
            DPBridgeKeepPinnedURL(state, window, windowID, tabID, profileID, url, NO, DPBridgeNow() + 0.8, done);
        });
    }
    if (!selected) {
        DPBridgeSelectTab(state, window, tab);
        selected = YES;
    } else if (!row) {
        DPBridgeRevealGroupAncestor(state, window, profileID, metadata, tabID.lowercaseString);
    } else if (!pin && parent && ![parent isEqual:state.liftedFrom] && DPBridgeMenuItem(menu, @"Edit Pinned Page") &&
               DPBridgeSameID(DPActiveTabID(window), tabID) && window.isKeyWindow && DPBridgeLiftTab(state)) {
        if (!state.originalFolderID) state.originalFolderID = parent;
        state.liftedFrom = parent;
    }
    DPBridgeRetry(state, ^{
        DPBridgeSetTabPinned(state, window, windowID, tabID, profileID, expectedURL, pin, selected, deadline, done);
    });
}

static void DPBridgeChangeTabPin(DPBridgeControlState *state, DPBridgeAction action, NSWindow *window, NSString *windowID,
                                 NSString *tabID, NSString *profileID, NSString *expectedURL) {
    if (!DPBridgeCanContinue(state)) return;
    if (action != DPBridgePinTab) {
        state.originalFolderID = DPBridgeModel()[@"profiles"][profileID][@"parents"][tabID.lowercaseString];
        state.describeFailure = ^NSString *(DPBridgeControlState *currentState, NSString *error) {
            if ([error isEqual:DPBridgePinChangedBeforeClose] || [error isEqual:DPBridgePinStateUnknown]) return error;
            id tab = DPBridgeFindTab(windowID, tabID);
            if (!tab) return error;
            NSDictionary *live = DPBridgeModel()[@"profiles"][profileID];
            BOOL lifted = live ? currentState.originalFolderID &&
                ![live[@"parents"][tabID.lowercaseString] isEqual:currentState.originalFolderID] : currentState.observedLift;
            if (action == DPBridgeCloseTab) {
                BOOL unpinned = live ? !DPBridgeTabIsPinned(tab, live, tabID) : currentState.verifiedUnpin;
                if (unpinned) {
                    return lifted ? @"Tab was unpinned from its folder before close failed — still open as unpinned" :
                        @"Tab was unpinned before close failed — still open";
                }
                if (lifted) return live ? @"Tab was moved out of its folder before close failed — still open as pinned" :
                    @"Tab was moved out of its folder before close failed — still open";
            } else if (lifted) {
                return @"Tab was moved out of its folder before unpinning failed";
            }
            return error;
        };
    }
    NSString *previousTabID = DPActiveTabID(window);
    DPBridgeSetTabPinned(state, window, windowID, tabID, profileID, expectedURL, action == DPBridgePinTab,
                         NO, DPBridgeNow() + 2, ^(NSString *error) {
        if (!DPBridgeCanContinue(state)) return;
        if (action == DPBridgeCloseTab && !error) state.verifiedUnpin = YES;
        if (previousTabID && !DPBridgeSameID(previousTabID, tabID) && DPBridgeSameID(DPActiveTabID(window), tabID)) {
            DPBridgeRestoreAncestors(state);
            id previous = DPBridgeFindTab(windowID, previousTabID);
            if (DPBridgeBeginMutation(state)) DPFocusTab(previous);
        }
        if (action != DPBridgeCloseTab) return DPBridgeFinish(state, error);
        id current = DPBridgeFindTab(windowID, tabID);
        if (!current) return DPBridgeFinish(state, nil);
        if (error) return DPBridgeFinish(state, error);
        DPBridgeCloseTabs(state, @[current], windowID, profileID, ^(NSString *closeError) { DPBridgeFinish(state, closeError); });
    });
}

static void DPBridgeClosePinnedTab(DPBridgeControlState *state, NSWindow *window, NSString *windowID, NSString *tabID,
                                   id profile, NSString *profileID, NSTimeInterval revealDeadline) {
    if (!DPBridgeCanContinue(state)) return;
    id tab = DPBridgeFindTab(windowID, tabID);
    if (!tab) return DPBridgeFinish(state, nil);
    NSDictionary *metadata = DPBridgeModel()[@"profiles"][profileID];
    NSNumber *pin = DPBridgeConfirmedPinState(tab, metadata, tabID);
    if (!pin) return DPBridgeFinish(state, DPBridgePinStateUnknown);
    if (!pin.boolValue) return DPBridgeFinish(state, DPBridgePinChangedBeforeClose);
    NSView *row = DPBridgeTabRow(window, tabID);
    if (row && DPBridgeClosePinnedRow(state, row)) {
        return DPBridgeVerify(state, DPBridgeNow() + 0.5, ^BOOL{
            return !DPBridgeFindTab(windowID, tabID);
        }, @"Dia's close button kept the pinned tab", ^(NSString *error) {
            if (!error) return DPBridgeFinish(state, nil);
            DPBridgeChangeTabPin(state, DPBridgeCloseTab, window, windowID, tabID, profileID, nil);
        });
    }
    NSString *key = tabID.lowercaseString;
    if (!row && metadata[@"parents"][key] && DPBridgeNow() < revealDeadline) {
        id active = DPBridgeGet(DPScriptWindow(window), @selector(activeProfile));
        if (!profile || (active && DPBridgeSameID(DPBridgeSpace(active), DPBridgeSpace(profile)))) {
            DPBridgeRevealGroupAncestor(state, window, profileID, metadata, key);
        } else if (DPBridgeBeginMutation(state)) {
            DPFocusTab(profile);
        }
        return DPBridgeRetry(state, ^{ DPBridgeClosePinnedTab(state, window, windowID, tabID, profile, profileID, revealDeadline); });
    }
    DPBridgeChangeTabPin(state, DPBridgeCloseTab, window, windowID, tabID, profileID, nil);
}

static void DPBridgeControlTab(DPBridgeControlState *state, DPBridgeAction action, id scriptWindow, NSWindow *window,
                               NSDictionary *params) {
    if (!DPBridgeCanContinue(state)) return;
    NSString *windowID = params[@"windowId"], *tabID = params[@"tabId"], *profileID = params[@"profileId"];
    NSString *expectedPin = params[@"isPinned"];
    if (action == DPBridgeCloseTab && ![expectedPin isEqual:@"0"] && ![expectedPin isEqual:@"1"])
        return DPBridgeFinish(state, @"This close request is missing pin-state confirmation — confirm again on iPhone.");
    if (!tabID.length) return DPBridgeFinish(state, @"tabId is required");
    if ((action == DPBridgePinTab || action == DPBridgeUnpinTab) && !profileID.length)
        return DPBridgeFinish(state, @"profileId is required");
    NSDictionary *model = DPBridgeModel(), *profileIDs = DPBridgeProfileIDs(model);
    id tab = nil, targetProfile = nil;
    for (id profile in DPBridgeProfiles(scriptWindow)) {
        NSString *identifier = DPBridgeProfileID(profile, profileIDs);
        if (profileID.length && ![identifier isEqual:profileID]) continue;
        tab = DPBridgeScriptTab(profile, tabID);
        if (tab) { profileID = identifier; targetProfile = profile; break; }
    }
    if (!tab && !profileID.length) tab = DPBridgeScriptTab(scriptWindow, tabID);
    if (!tab) return DPBridgeFinish(state, @"Dia tab not found");
    if (action == DPBridgeFocusTab) {
        if (![tab respondsToSelector:@selector(focus:)]) return DPBridgeFinish(state, @"Dia does not support focusing this tab");
        if (!DPBridgeBeginMutation(state)) return;
        [NSApp activateIgnoringOtherApps:YES];
        DPBridgeSelectTab(state, window, tab);
        return DPBridgeFinish(state, nil);
    }
    profileID = profileID ?: @"";
    if (action == DPBridgeCloseTab) {
        NSNumber *pin = DPBridgeConfirmedPinState(tab, model[@"profiles"][profileID], tabID);
        if (!pin) return DPBridgeFinish(state, DPBridgePinStateUnknown);
        BOOL pinned = pin.boolValue;
        if (pinned != [expectedPin isEqual:@"1"]) return DPBridgeFinish(state, DPBridgePinChangedBeforeClose);
        if (pinned) {
            state.guardsPinnedClose = YES;
            return DPBridgeClosePinnedTab(state, window, windowID, tabID, targetProfile, profileID, DPBridgeNow() + 1.5);
        }
        return DPBridgeCloseTabs(state, @[tab], windowID, profileID, ^(NSString *error) { DPBridgeFinish(state, error); });
    }
    DPBridgeChangeTabPin(state, action, window, windowID, tabID, profileID, action == DPBridgePinTab ? params[@"url"] : nil);
}

static BOOL DPBridgeGroupMembershipMatches(NSDictionary *metadata, NSString *groupID, NSSet<NSString *> *expectedTabIDs) {
    NSDictionary *parents = metadata[@"parents"], *groups = metadata[@"groups"];
    NSArray *children = groups[groupID][@"children"];
    if (!parents || !children || !expectedTabIDs) return NO;
    NSSet *childTabs = [NSSet setWithArray:DPBridgeGroupMembers(groups, children)];
    if (![childTabs isEqualToSet:expectedTabIDs]) return NO;
    NSMutableSet *members = [NSMutableSet new];
    for (NSString *itemID in parents) {
        if (groups[itemID]) continue;
        NSMutableSet *visited = [NSMutableSet new];
        for (NSString *parent = parents[itemID]; parent && ![visited containsObject:parent]; parent = parents[parent]) {
            if ([parent isEqual:groupID]) {
                [members addObject:itemID];
                break;
            }
            [visited addObject:parent];
        }
    }
    return [members isEqualToSet:expectedTabIDs];
}

static void DPBridgeControlGroupRow(DPBridgeControlState *state, DPBridgeAction action, NSWindow *window, id profile,
                                     NSString *profileID, NSString *groupID, BOOL pinned, NSSet<NSString *> *expectedTabIDs,
                                     NSNumber *desiredCollapsed, NSTimeInterval deadline) {
    if (!DPBridgeCanContinue(state)) return;
    NSDictionary *metadata = DPBridgeModel()[@"profiles"][profileID];
    NSDictionary *group = metadata[@"groups"][groupID];
    NSString *membershipError = pinned ? @"Folder membership changed on Mac — no tabs were closed" :
        @"Group membership changed on Mac — the new tabs were left open";
    if (action == DPBridgeCloseGroup) {
        if (!metadata) return DPBridgeFinish(state, @"Dia could not verify the group's membership");
        if (!group) return DPBridgeFinish(state, nil);
        if ([group[@"isPinned"] boolValue] != pinned) return DPBridgeFinish(state, @"The group's pin state has changed");
        if (![group[@"space"] isEqual:DPBridgeSpace(profile)] ||
            (!pinned && ![group[@"window"] isEqual:window.identifier]))
            return DPBridgeFinish(state, @"Dia group not found in this window and profile");
        if (!DPBridgeGroupMembershipMatches(metadata, groupID, expectedTabIDs))
            return DPBridgeFinish(state, membershipError);
    }
    if (!window) return DPBridgeFinish(state, @"Dia window not found");
    BOOL wasExpanded = [DPBridgeExpandedGroups(window) containsObject:groupID];
    if (action == DPBridgeToggleGroup && desiredCollapsed && desiredCollapsed.boolValue == !wasExpanded)
        return DPBridgeFinish(state, nil);
    NSView *folder = DPBridgeFolderRow(window, groupID);
    if (!folder) {
        if (DPBridgeNow() >= deadline) return DPBridgeFinish(state, @"Dia could not show the group header");
        id active = DPBridgeGet(DPScriptWindow(window), @selector(activeProfile));
        if (active && DPBridgeSameID(DPBridgeSpace(active), DPBridgeSpace(profile))) {
            DPBridgeRevealGroupAncestor(state, window, profileID, metadata, groupID);
        } else if (DPBridgeBeginMutation(state)) {
            DPFocusTab(profile);
        }
        return DPBridgeRetry(state, ^{
            DPBridgeControlGroupRow(state, action, window, profile, profileID, groupID, pinned, expectedTabIDs, desiredCollapsed, deadline);
        });
    }
    DPBridgeActionReply done = ^(NSString *error) { DPBridgeFinish(state, error); };
    if (action == DPBridgeToggleGroup) {
        DPBridgeToggleFolder(state, folder);
        return DPBridgeVerify(state, deadline, ^BOOL{
            return [DPBridgeExpandedGroups(window) containsObject:groupID] != wasExpanded;
        }, @"Dia did not change the folder's expansion", done);
    }
    if (!DPBridgeCanContinue(state)) return;
    NSMenu *menu = DPBridgeFolderMenu(folder);
    if (pinned != ([menu itemWithTitle:@"Unpin"] != nil)) return done(@"The group's pin state has changed");
    if (action == DPBridgeCloseGroup) {
        NSDictionary *live = DPBridgeModel()[@"profiles"][profileID];
        NSDictionary *liveGroup = live[@"groups"][groupID];
        if (!liveGroup || [liveGroup[@"isPinned"] boolValue] != pinned ||
            ![liveGroup[@"space"] isEqual:DPBridgeSpace(profile)] ||
            (!pinned && ![liveGroup[@"window"] isEqual:window.identifier]))
            return done(@"Dia could not verify the group's location and pin state");
        if (!DPBridgeGroupMembershipMatches(live, groupID, expectedTabIDs)) return done(membershipError);
        for (NSString *tabID in expectedTabIDs) {
            NSNumber *pin = DPBridgeConfirmedPinState(DPBridgeScriptTab(profile, tabID), live, tabID);
            if (!pin) return done(DPBridgePinStateUnknown);
            if (pin.boolValue != pinned) return done(@"A group member's pin state has changed");
        }
    }
    NSString *title = action == DPBridgeUngroup ? @"Separate Tabs" : pinned ? @"Delete" : @"Close";
    if (!DPBridgeRunMenuItem(state, menu, title)) return done(@"Dia does not support this group action");
    DPBridgeVerify(state, deadline, ^BOOL{
        NSDictionary *live = DPBridgeModel()[@"profiles"][profileID];
        return live && live[@"groups"][groupID] == nil;
    }, @"Dia kept the group", done);
}

static NSArray *DPBridgeGroupSessions(id group) {
    id values = DPBridgeGet(group, @selector(tabSessionIds));
    if (![values isKindOfClass:NSArray.class]) return nil;
    NSMutableOrderedSet *sessions = [NSMutableOrderedSet orderedSet];
    for (id value in values) {
        long long sid = DPLongID(value);
        if (sid <= 0) return nil;
        [sessions addObject:@(sid)];
    }
    return sessions.array;
}

static id DPBridgeGroupWithID(NSArray *groups, NSString *groupID) {
    for (id group in groups)
        if (DPBridgeSameID(DPBridgeText(group, @selector(groupId)), groupID)) return group;
    return nil;
}

static void DPBridgeVerifyBrowserGroup(DPBridgeControlState *state, id delegate, id browser, NSString *groupID,
                                        NSTimeInterval deadline, BOOL (^matches)(id), NSString *error) {
    if (!DPBridgeCanContinue(state)) return;
    DPLoadTabGroups(delegate, browser, ^(NSArray *groups) {
        if (!DPBridgeCanContinue(state)) return;
        if (matches(DPBridgeGroupWithID(groups, groupID))) return DPBridgeFinish(state, nil);
        if (DPBridgeNow() >= deadline) return DPBridgeFinish(state, error);
        DPBridgeRetry(state, ^{ DPBridgeVerifyBrowserGroup(state, delegate, browser, groupID, deadline, matches, error); });
    });
}

static void DPBridgeRunGroupAction(DPBridgeControlState *state, DPBridgeAction action, id browser, id group, id profile,
                                    NSString *windowID, NSString *profileID, NSSet<NSString *> *expectedTabIDs,
                                    NSNumber *desiredCollapsed) {
    if (!DPBridgeCanContinue(state)) return;
    id delegate = DPGroupingDelegate(browser);
    NSString *groupID = DPBridgeText(group, @selector(groupId));
    NSArray *sessions = DPBridgeGroupSessions(group);
    if (action == DPBridgeUngroup) {
        if (!sessions.count || ![delegate respondsToSelector:@selector(browser:removeTabsFromGroupWithSessionIds:completion:)])
            return DPBridgeFinish(state, @"Dia cannot ungroup these tabs");
        if (!DPBridgeBeginMutation(state)) return;
        return DPRemoveFromGroups(delegate, browser, sessions, ^{
            if (!DPBridgeMutationSettled(state)) return;
            DPBridgeVerifyBrowserGroup(state, delegate, browser, groupID, DPBridgeNow() + 1, ^BOOL(id current) {
                NSArray *remaining = DPBridgeGroupSessions(current);
                return !current || (remaining && !remaining.count);
            }, @"Dia kept tabs in the group");
        });
    }
    if (action == DPBridgeToggleGroup) {
        if (![group respondsToSelector:@selector(collapsed)]) return DPBridgeFinish(state, @"Dia cannot read this group's expansion");
        BOOL wasCollapsed = DPMsgBool(group, @selector(collapsed));
        BOOL collapsed = desiredCollapsed ? desiredCollapsed.boolValue : !wasCollapsed;
        if (collapsed == wasCollapsed) return DPBridgeFinish(state, nil);
        SEL selector = @selector(browser:updateTabGroupWithId:properties:completion:);
        id properties = [objc_getClass(DPDiaTabGroupProperties) new];
        if (![properties respondsToSelector:@selector(setCollapsed:)] || ![delegate respondsToSelector:selector])
            return DPBridgeFinish(state, @"Dia cannot change this group's expansion");
        if (!DPBridgeBeginMutation(state)) return;
        ((void (*)(id, SEL, id))objc_msgSend)(properties, @selector(setCollapsed:), @(collapsed));
        if (collapsed) DPFoldedAt = CACurrentMediaTime();
        void (*update)(id, SEL, id, NSString *, id, void (^)(id)) = (void *)objc_msgSend;
        return update(delegate, selector, browser, groupID, properties, ^(id result) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!DPBridgeMutationSettled(state)) return;
                DPBridgeVerifyBrowserGroup(state, delegate, browser, groupID, DPBridgeNow() + 1, ^BOOL(id current) {
                    return [current respondsToSelector:@selector(collapsed)] && DPMsgBool(current, @selector(collapsed)) == collapsed;
                }, @"Dia did not change the group's expansion");
            });
        });
    }
    NSDictionary *metadata = DPBridgeModel()[@"profiles"][profileID];
    NSString *key = groupID.lowercaseString;
    NSDictionary *liveGroup = metadata[@"groups"][key];
    if ([liveGroup[@"isPinned"] boolValue])
        return DPBridgeFinish(state, @"The group's pin state has changed");
    if (!sessions || ![liveGroup[@"window"] isEqual:windowID] || ![liveGroup[@"space"] isEqual:DPBridgeSpace(profile)])
        return DPBridgeFinish(state, @"Dia could not verify the group's membership");
    NSString *membershipError = @"Group membership changed on Mac — no tabs were closed";
    if (!DPBridgeGroupMembershipMatches(metadata, key, expectedTabIDs)) return DPBridgeFinish(state, membershipError);
    NSSet *memberSessions = [NSSet setWithArray:sessions];
    NSMutableSet *unmatched = [memberSessions mutableCopy];
    NSMutableArray *tabs = [NSMutableArray new];
    NSMutableSet *selectedIDs = [NSMutableSet new];
    for (id tab in DPAppleScriptTabs(profile)) {
        NSString *tabID = DPBridgeText(tab, @selector(tabId));
        if (!tabID.length) continue;
        long long sid = DPLongID(tabID);
        NSMutableSet *matching = [NSMutableSet setWithArray:metadata[@"sessions"][tabID.lowercaseString] ?: @[]];
        if (sid > 0) [matching addObject:@(sid)];
        [matching intersectSet:memberSessions];
        if (!matching.count) continue;
        NSNumber *pin = DPBridgeConfirmedPinState(tab, metadata, tabID);
        if (!pin) return DPBridgeFinish(state, DPBridgePinStateUnknown);
        if (pin.boolValue) return DPBridgeFinish(state, @"The group contains a pinned tab");
        if (![matching isSubsetOfSet:unmatched]) return DPBridgeFinish(state, @"Dia could not uniquely identify every group member");
        [unmatched minusSet:matching];
        [selectedIDs addObject:tabID.lowercaseString];
        [tabs addObject:tab];
    }
    if (unmatched.count || ![selectedIDs isEqualToSet:expectedTabIDs]) return DPBridgeFinish(state, membershipError);
    DPBridgeCloseTabs(state, tabs, windowID, profileID, ^(NSString *error) {
        if (error) return DPBridgeFinish(state, error);
        if (!DPBridgeCanContinue(state)) return;
        NSDictionary *live = DPBridgeModel()[@"profiles"][profileID];
        if (live && !live[@"groups"][key]) return DPBridgeFinish(state, nil);
        // Dia can keep an empty header after AppleScript close: removes the last group member.
        DPLoadTabGroups(delegate, browser, ^(NSArray *groups) {
            if (!DPBridgeCanContinue(state)) return;
            id current = DPBridgeGroupWithID(groups, groupID);
            NSArray *remaining = DPBridgeGroupSessions(current);
            if (current && !remaining) return DPBridgeFinish(state, @"Dia could not verify the group's membership");
            if (remaining.count) return DPBridgeFinish(state, @"Group membership changed on Mac — the new tabs were left open");
            DPBridgeControlGroupRow(state, DPBridgeCloseGroup, DPBridgeWindow(windowID), profile, profileID, key,
                                    NO, [NSSet set], nil, DPBridgeNow() + 1.5);
        });
    });
}

static void DPBridgeControlGroup(DPBridgeControlState *state, DPBridgeAction action, id scriptWindow, NSWindow *window,
                                 NSDictionary *params) {
    if (!DPBridgeCanContinue(state)) return;
    NSString *windowID = params[@"windowId"], *groupID = params[@"groupId"], *profileID = params[@"profileId"];
    if (!groupID.length || !profileID.length) return DPBridgeFinish(state, @"groupId and profileId are required");
    NSString *windowPrefix = [windowID stringByAppendingString:@"::"];
    if ([groupID hasPrefix:windowPrefix]) groupID = [groupID substringFromIndex:windowPrefix.length];
    groupID = groupID.lowercaseString;
    NSString *pinnedParam = params[@"isPinned"], *collapsedParam = params[@"collapsed"], *members = params[@"expectedTabIds"];
    if (action == DPBridgeCloseGroup && !members) return DPBridgeFinish(state, @"expectedTabIds is required for group deletion");
    if (action == DPBridgeCloseGroup && ![@[@"0", @"1"] containsObject:pinnedParam ?: @""])
        return DPBridgeFinish(state, @"isPinned must be 0 or 1");
    if (collapsedParam && ![@[@"0", @"1"] containsObject:collapsedParam])
        return DPBridgeFinish(state, @"collapsed must be 0 or 1");
    NSNumber *desiredCollapsed = collapsedParam ? @(collapsedParam.boolValue) : nil;
    NSSet *expectedTabIDs = members ? [NSSet setWithArray:members.length ?
                                      [members.lowercaseString componentsSeparatedByString:@","] : @[]] : nil;
    NSDictionary *model = DPBridgeModel(), *profileIDs = DPBridgeProfileIDs(model), *metadata = model[@"profiles"][profileID];
    NSDictionary *group = metadata[@"groups"][groupID];
    BOOL pinned = [group[@"isPinned"] boolValue];
    if (action == DPBridgeCloseGroup && pinned != pinnedParam.boolValue)
        return DPBridgeFinish(state, @"The group's pin state has changed");
    NSMutableArray *profiles = [NSMutableArray new];
    for (id profile in DPBridgeProfiles(scriptWindow)) {
        if (![DPBridgeProfileID(profile, profileIDs) isEqual:profileID]) continue;
        if (group && ![group[@"space"] isEqual:DPBridgeSpace(profile)]) continue;
        [profiles addObject:profile];
    }
    if (!profiles.count) return DPBridgeFinish(state, @"Dia profile not found in this window");
    if (pinned) {
        return DPBridgeControlGroupRow(state, action, window, profiles.firstObject, profileID, groupID, YES, expectedTabIDs,
                                        desiredCollapsed, DPBridgeNow() + 2);
    }
    if ([group[@"window"] length] && ![group[@"window"] isEqual:windowID])
        return DPBridgeFinish(state, @"Dia group not found in this window");
    if (profiles.count != 1) return DPBridgeFinish(state, @"Dia could not uniquely identify the group's space");
    id profile = profiles.firstObject;
    for (id browser in DPTrackedBrowsers()) {
        NSWindow *native = DPBrowserWindow(browser);
        if (native ? native != window : ![DPBridgeText(browser, @selector(windowIdentifier)) isEqual:windowID]) continue;
        if (!DPBridgeBrowserIsRegular(browser) || !DPBridgeBrowserMatchesProfile(browser, profileID, DPBridgeText(profile, @selector(name)))) continue;
        id delegate = DPGroupingDelegate(browser);
        if (![delegate respondsToSelector:@selector(browser:getAllTabGroupsWithCompletion:)]) continue;
        if (!DPBridgeCanContinue(state)) return;
        return DPLoadTabGroups(delegate, browser, ^(NSArray *groups) {
            if (!DPBridgeCanContinue(state)) return;
            id info = DPBridgeGroupWithID(groups, groupID);
            if (!info) return DPBridgeFinish(state, @"Dia tab group not found");
            DPBridgeRunGroupAction(state, action, browser, info, profile, windowID, profileID, expectedTabIDs, desiredCollapsed);
        });
    }
    DPBridgeFinish(state, @"Dia could not read groups in this profile");
}

static NSMutableDictionary<NSString *, NSDictionary *> *DPBridgeCommandResults;
static NSMutableDictionary<NSString *, NSMutableArray<DPBridgeActionReply> *> *DPBridgePendingCommands;

static NSString *DPBridgeCommandResultsPath(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/DiaPatches/command-outcomes.json"];
}

static BOOL DPBridgeSaveCommandResults(void) {
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:DPBridgeCommandResults options:0 error:&error];
    if (data && [data writeToFile:DPBridgeCommandResultsPath() options:NSDataWritingAtomic error:&error]) return YES;
    NSLog(@"DiaPatches: could not save bridge command outcomes: %@", error.localizedDescription);
    return NO;
}

static BOOL DPBridgePruneCommandResults(void) {
    NSTimeInterval cutoff = NSDate.date.timeIntervalSince1970 - 900;
    NSUInteger count = DPBridgeCommandResults.count;
    for (NSString *commandID in DPBridgeCommandResults.allKeys) {
        NSDictionary *result = DPBridgeCommandResults[commandID];
        if (!DPBridgePendingCommands[commandID] && [result[@"timestamp"] doubleValue] < cutoff)
            [DPBridgeCommandResults removeObjectForKey:commandID];
    }
    return count != DPBridgeCommandResults.count;
}

void DPBridgeLoadCommandResults(void) {
    if (DPBridgeCommandResults) return;
    DPBridgeCommandResults = [NSMutableDictionary new];
    DPBridgePendingCommands = [NSMutableDictionary new];
    NSData *data = [NSData dataWithContentsOfFile:DPBridgeCommandResultsPath()];
    id stored = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![stored isKindOfClass:NSDictionary.class]) return;
    for (NSString *commandID in stored) {
        id entry = stored[commandID];
        if (!commandID.length || ![entry isKindOfClass:NSDictionary.class] || ![entry[@"timestamp"] isKindOfClass:NSNumber.class]) continue;
        if ([@[@"executed", @"in_progress"] containsObject:entry[@"status"] ?: @""]) {
            DPBridgeCommandResults[commandID] = @{@"status": entry[@"status"], @"timestamp": entry[@"timestamp"]};
        } else if ([entry[@"status"] isEqual:@"failed"] && [entry[@"error"] isKindOfClass:NSString.class]) {
            DPBridgeCommandResults[commandID] = @{@"status": @"failed", @"error": entry[@"error"], @"timestamp": entry[@"timestamp"]};
        }
    }
    if (DPBridgePruneCommandResults()) DPBridgeSaveCommandResults();
}

void DPBridgeReadCommandStatus(NSString *commandID, DPBridgeReply reply) {
    DPBridgeLoadCommandResults();
    if (DPBridgePruneCommandResults()) DPBridgeSaveCommandResults();
    NSDictionary *result = DPBridgeCommandResults[commandID];
    NSMutableDictionary *status = [@{@"state": result[@"status"] ?: @"unknown"} mutableCopy];
    status[@"error"] = result[@"error"];
    if ([result[@"status"] isEqual:@"in_progress"]) status[@"isRunning"] = @(DPBridgePendingCommands[commandID] != nil);
    reply(status);
}

static void DPBridgeRunJournaledCommand(NSString *commandID, BOOL canRetryInterrupted,
                                          void (^run)(DPBridgeActionReply), DPBridgeActionReply reply) {
    if (!commandID.length) return run(reply);
    DPBridgeLoadCommandResults();
    if (DPBridgePruneCommandResults()) DPBridgeSaveCommandResults();
    NSDictionary *result = DPBridgeCommandResults[commandID];
    NSMutableArray *replies = DPBridgePendingCommands[commandID];
    if (replies) {
        [replies addObject:[reply copy]];
        return;
    }
    if (result && ![result[@"status"] isEqual:@"in_progress"]) return reply(result[@"error"]);
    if (result && !canRetryInterrupted) return reply(@"retryable: command outcome pending");
    DPBridgeCommandResults[commandID] = @{@"status": @"in_progress", @"timestamp": @(NSDate.date.timeIntervalSince1970)};
    if (!DPBridgeSaveCommandResults()) {
        DPBridgeCommandResults[commandID] = result;
        return reply(@"retryable: command journal unavailable");
    }
    replies = [NSMutableArray arrayWithObject:[reply copy]];
    DPBridgePendingCommands[commandID] = replies;
    run(^(NSString *error) {
        [DPBridgePendingCommands removeObjectForKey:commandID];
        if ([error hasPrefix:@"retryable: "]) {
            DPBridgeCommandResults[commandID] = result;
        } else {
            NSMutableDictionary *completed = [@{@"status": error ? @"failed" : @"executed",
                                                @"timestamp": @(NSDate.date.timeIntervalSince1970)} mutableCopy];
            completed[@"error"] = error;
            DPBridgeCommandResults[commandID] = completed;
        }
        DPBridgePruneCommandResults();
        DPBridgeSaveCommandResults();
        for (DPBridgeActionReply send in replies) send(error);
    });
}

void DPBridgeRunCommand(NSString *commandID, void (^run)(DPBridgeActionReply), DPBridgeActionReply reply) {
    DPBridgeRunJournaledCommand(commandID, NO, run, reply);
}

static __weak id DPBridgeArcApplication;

static NSInteger DPBridgeInitializeArcApplication(id self, SEL _cmd, id configuration) {
    NSInteger result = DPCallOriginal(DPBridgeInitializeArcApplication, self, configuration);
    if (result == 0) DPBridgeArcApplication = self;
    return result;
}

static id DPBridgeBookmarkContext(NSString *profileID) {
    const NSUInteger regularContext = 0;
    id application = DPBridgeArcApplication;
    SEL get = @selector(getBrowserContext:type:);
    if (![application respondsToSelector:get]) return nil;
    if (!DPBridgeHasRegularUserDataProfile(profileID)) {
        BOOL known = NO;
        for (id attributes in DPBridgeGet(application, @selector(availableBrowserContextAttributes))) {
            if ([DPBridgeText(attributes, @selector(directoryBasename)) isEqualToString:profileID]) { known = YES; break; }
        }
        if (!known) return nil;
    }
    id context = ((id (*)(id, SEL, NSString *, NSUInteger))objc_msgSend)(application, get, profileID, regularContext);
    if (context) {
        id contextID = DPBridgeGet(context, @selector(id));
        if (DPIsKind(context, DPDiaBrowserContext) && [contextID respondsToSelector:@selector(isIncognito)] &&
            !DPMsgBool(contextID, @selector(isIncognito)) && !DPBridgeIsPrivateContext(context) &&
            [DPBridgeText(contextID, @selector(directoryBasename)) isEqualToString:profileID]) return context;
        return nil;
    }
    SEL load = @selector(loadBrowserContext:type:completion:);
    if (![application respondsToSelector:load]) return nil;
    static NSMutableSet<NSString *> *loading;
    if (!loading) loading = [NSMutableSet new];
    if ([loading containsObject:profileID]) return nil;
    [loading addObject:profileID];
    void (^loaded)(id) = ^(id loadedContext) {
        dispatch_async(dispatch_get_main_queue(), ^{ [loading removeObject:profileID]; });
    };
    ((void (*)(id, SEL, NSString *, NSUInteger, void (^)(id)))objc_msgSend)(application, load, profileID, regularContext, loaded);
    return nil;
}

void DPBridgeInstallBookmarkContextLookup(void) {
    DPHook("ArcBrowserApplication", @selector(initialize:), (IMP)DPBridgeInitializeArcApplication);
}

static NSArray *DPBridgeBookmarkChildren(id folder) {
    id children = DPBridgeGet(folder, @selector(liveChildren));
    if (![children isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *result = [NSMutableArray new];
    for (id node in children) {
        NSString *nodeID = DPBridgeText(node, @selector(nodeID));
        NSString *uuid = DPBridgeText(node, @selector(uuid));
        if (!DPIsKind(node, "ArcBookmarkTreeNode") || !nodeID.length || !uuid.length ||
            ![node respondsToSelector:@selector(isFolder)]) return nil;
        BOOL isFolder = DPMsgBool(node, @selector(isFolder));
        NSArray *nested = isFolder ? DPBridgeBookmarkChildren(node) : @[];
        NSURL *url = DPBridgeGet(node, @selector(url));
        if (!nested || (!isFolder && !url.absoluteString.length)) return nil;
        NSMutableDictionary *raw = [@{@"id": nodeID, @"guid": uuid.lowercaseString, @"kind": isFolder ? @"folder" : @"url",
            @"title": DPBridgeText(node, @selector(title)) ?: @"", @"children": nested} mutableCopy];
        if (!isFolder) raw[@"url"] = url.absoluteString;
        NSDate *added = DPBridgeGet(node, @selector(dateAdded)), *modified = DPBridgeGet(node, @selector(dateFolderModified));
        if (added) raw[@"dateAdded"] = @(added.timeIntervalSinceReferenceDate);
        if (modified && isFolder) raw[@"dateModified"] = @(modified.timeIntervalSinceReferenceDate);
        [result addObject:raw];
    }
    return result;
}

void DPBridgeBookmarkTree(NSDictionary *params, DPBridgeReply reply, DPBridgeActionReply done) {
    NSString *profileID = params[@"profileId"];
    if (!profileID.length) return done(@"profileId is required");
    id root = DPBridgeGet(DPBridgeBookmarkContext(profileID), @selector(getBookmarksTree));
    NSArray *folders = DPBridgeGet(root, @selector(liveChildren));
    if (!folders) return done(DPBridgeBookmarkLoading);
    NSDictionary *keys = @{@(DPBridgeBookmarkBar): @"bookmarkBar", @(DPBridgeBookmarkOther): @"other", @(DPBridgeBookmarkMobile): @"synced"};
    NSMutableDictionary *tree = [@{@"profileID": profileID, @"updatedAt": @(NSDate.date.timeIntervalSinceReferenceDate)} mutableCopy];
    for (id folder in folders) {
        if (![folder respondsToSelector:@selector(nodeType)]) return done(@"Dia could not read the live bookmark tree");
        NSInteger type = ((NSInteger (*)(id, SEL))objc_msgSend)(folder, @selector(nodeType));
        NSString *key = keys[@(type)];
        if (!key) continue;
        NSArray *children = DPBridgeBookmarkChildren(folder);
        if (!children) return done(@"Dia could not read the live bookmark tree");
        tree[key] = children;
    }
    if (!tree[@"bookmarkBar"] || !tree[@"other"]) return done(DPBridgeBookmarkLoading);
    if (!tree[@"synced"]) tree[@"synced"] = @[];
    reply(tree);
}

static void DPBridgeAddBookmark(NSDictionary<NSString *, NSString *> *params, DPBridgeActionReply done) {
    NSString *profileID = params[@"profileId"], *folderID = params[@"folderId"], *title = params[@"title"];
    NSURL *url = [NSURL URLWithString:params[@"url"] ?: @""];
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:params[@"bookmarkUuid"] ?: @""];
    if (!profileID.length || !url.scheme.length || !uuid) return done(@"profileId, an absolute URL, and bookmarkUuid are required");
    NSString *bookmarkUUID = uuid.UUIDString.lowercaseString;
    id context = DPBridgeBookmarkContext(profileID);
    if (!context) return done(DPBridgeBookmarkLoading);
    SEL add = @selector(addBookmark:withUrl:withParent:withIndexInParent:withUuid:);
    if (![context respondsToSelector:add] || ![context respondsToSelector:@selector(getBookmarksTree)])
        return done(@"This version of Dia cannot add bookmarks through Sync Bridge. Quit Dia and try again.");
    id root = DPBridgeGet(context, @selector(getBookmarksTree));
    if (!root) return done(DPBridgeBookmarkLoading);
    id parent = nil;
    NSMutableArray *nodes = [NSMutableArray arrayWithObject:root];
    while (nodes.count) {
        id node = nodes.lastObject;
        [nodes removeLastObject];
        if (!DPIsKind(node, "ArcBookmarkTreeNode") || ![node respondsToSelector:@selector(isFolder)] ||
            ![node respondsToSelector:@selector(nodeType)]) return done(@"Dia could not read the live bookmark tree");
        NSString *nodeUUID = DPBridgeText(node, @selector(uuid));
        if (DPBridgeSameID(nodeUUID, bookmarkUUID)) return done(nil);
        if (!DPMsgBool(node, @selector(isFolder))) continue;
        if (folderID.length ? [DPBridgeText(node, @selector(nodeID)) isEqualToString:folderID] || DPBridgeSameID(nodeUUID, folderID)
            : ((NSInteger (*)(id, SEL))objc_msgSend)(node, @selector(nodeType)) == DPBridgeBookmarkBar) parent = node;
        id children = DPBridgeGet(node, @selector(liveChildren));
        if (![children isKindOfClass:NSArray.class]) return done(@"Dia could not read the live bookmark tree");
        [nodes addObjectsFromArray:children];
    }
    if (!parent) return done(@"The destination bookmark folder no longer exists");
    NSArray *children = DPBridgeGet(parent, @selector(liveChildren));
    if (!children) return done(@"The destination bookmark folder no longer exists");
    BOOL (*addBookmark)(id, SEL, NSString *, NSURL *, id, NSInteger, NSString *) = (void *)objc_msgSend;
    BOOL added = addBookmark(context, add, title.length ? title : url.absoluteString, url, parent, (NSInteger)children.count, bookmarkUUID);
    done(added ? nil : @"Dia could not add the bookmark");
}

BOOL DPBridgeControl(NSString *method, NSDictionary<NSString *, NSString *> *params, DPBridgeActionReply reply) {
    if ([method isEqualToString:@"addBookmark"]) {
        DPBridgeRunJournaledCommand(params[@"commandId"], YES, ^(DPBridgeActionReply done) { DPBridgeAddBookmark(params, done); }, reply);
        return YES;
    }
    static NSArray *methods;
    if (!methods) methods = @[@"focusTab", @"closeTab", @"pinTab", @"unpinTab", @"closeTabGroup", @"ungroupTabGroup", @"toggleCollapseTabGroup"];
    NSUInteger action = [methods indexOfObject:method];
    if (action == NSNotFound) return NO;
    uint64_t startGen = DPBridgeGeneration;
    DPBridgeRunCommand(params[@"commandId"], ^(DPBridgeActionReply done) {
        NSString *windowID = params[@"windowId"];
        if (!windowID.length) return done(@"windowId is required");
        id scriptWindow = DPBridgeScriptWindow(windowID);
        NSWindow *window = DPBridgeWindow(windowID);
        if (!scriptWindow || !DPBridgeWindowIsRegular(scriptWindow, window)) return done(@"Dia window not found");
        DPBridgeControlState *state = [DPBridgeControlState new];
        state.generation = startGen;
        state.deadline = DPBridgeNow() + 5;
        state.window = window;
        state.scriptWindow = scriptWindow;
        state.reply = done;
        if (!DPBridgeActiveControls) DPBridgeActiveControls = [NSMutableSet new];
        [DPBridgeActiveControls addObject:state];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            DPBridgeCanContinue(state);
        });
        if (action <= DPBridgeUnpinTab) DPBridgeControlTab(state, action, scriptWindow, window, params);
        else DPBridgeControlGroup(state, action, scriptWindow, window, params);
    }, reply);
    return YES;
}
