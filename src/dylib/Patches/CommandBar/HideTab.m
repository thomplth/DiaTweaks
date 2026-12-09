#import "Patches/CommandBar/HideTab.h"
#import "Patches/CommandBar/Tabs.h"
#import "Patches/CommandBar/CommandBarOverlay.h"

extern DPPatch DPCommandBar;

@interface DPExpectation : NSObject
@property CFTimeInterval until;
@property(strong) NSSet<NSString *> *known;
@end

@implementation DPExpectation
@end

typedef NS_ENUM(NSUInteger, DPTabHidePhase) { DPTabHidden, DPTabParked, DPTabClosing, DPTabClosingParked };
typedef NS_ENUM(NSUInteger, DPTabPresence) { DPTabUnsampled, DPTabWaitingForListing, DPTabListed };

@interface DPTabHideRecord : NSObject
@property (nonatomic, weak) NSWindow *window;
@property (nonatomic) DPTabHidePhase phase;
@property (nonatomic) DPTabPresence presence;
@property (nonatomic) CFTimeInterval missingSince;
@property (nonatomic) NSUInteger turn;
@end

@implementation DPTabHideRecord
@end

static NSMutableDictionary<NSString *, DPTabHideRecord *> *DPTabHides;
static NSMapTable<NSWindow *, DPExpectation *> *DPExpectations;

static BOOL DPTabIsParked(DPTabHideRecord *record) {
    return record.phase == DPTabParked || record.phase == DPTabClosingParked;
}

static DPTabHideRecord *DPRecordHiddenTab(NSString *tab, NSWindow *window, DPTabHidePhase phase) {
    if (!DPTabHides) DPTabHides = [NSMutableDictionary new];
    DPTabHideRecord *record = DPTabHides[tab];
    if (!record || record.window != window) DPTabHides[tab] = record = [DPTabHideRecord new];
    record.window = window;
    record.phase = phase;
    record.turn++;
    return record;
}

static void DPDrop(NSString *tab) { [DPTabHides removeObjectForKey:tab]; }

BOOL DPHiding(void) { return DPCommandBar.on && DPCommandBarHideTab.on && !DPCommandBarHideTab.unavailable; }

static DPExpectation *DPExpectationIn(NSWindow *window) {
    DPExpectation *expectation = window ? [DPExpectations objectForKey:window] : nil;
    return expectation.until > CACurrentMediaTime() ? expectation : nil;
}

static BOOL DPExpectsUnknown(NSString *tab) {
    if (!DPExpectations.count) return NO;
    CFTimeInterval now = CACurrentMediaTime();
    for (DPExpectation *expectation in DPExpectations.objectEnumerator)
        if (expectation.until > now && (!tab || ![expectation.known containsObject:tab])) return YES;
    return NO;
}

static void DPReapHiddenNow(void) {
    CFTimeInterval now = CACurrentMediaTime();
    BOOL reaped = NO;
    for (NSString *tab in DPTabHides.allKeys) {
        DPTabHideRecord *record = DPTabHides[tab];
        NSWindow *window = record.window;
        NSInteger listing = window ? DPTabListing(DPScriptWindow(window), tab) : 0;
        if (listing == 1) record.presence = DPTabListed;
        else if (listing == 0) {
            if (!window || record.presence == DPTabListed ||
                (record.presence == DPTabWaitingForListing && now - record.missingSince > 2)) {
                DPDrop(tab);
                reaped = YES;
            } else if (record.presence == DPTabUnsampled) {
                record.presence = DPTabWaitingForListing;
                record.missingSince = now;
            }
        }
    }
    if (reaped) dispatch_async(dispatch_get_main_queue(), ^{ DPRelayoutLists(); });
}

// A tab closed by any route but the bar leaves its entry behind, and a hidden tab nobody can show again would hold the list for good.
// One never yet seen listed gets two seconds to appear first.
static void DPReapHidden(void) {
    static CFTimeInterval last;
    static BOOL asyncScheduled, inDia;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inDia = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"company.thebrowser.dia"]; });
    CFTimeInterval now = CACurrentMediaTime();
    if (!DPTabHides.count) return;
    // Never block AppKit collection-view layout (prepareLayout) on a synchronous appleScriptWindows snapshot in Dia.
    BOOL steadyParked = YES;
    for (DPTabHideRecord *record in DPTabHides.objectEnumerator) {
        if (!DPTabIsParked(record) || record.presence != DPTabListed) {
            steadyParked = NO;
            break;
        }
    }
    CFTimeInterval interval = steadyParked ? 10.0 : (inDia ? 2.0 : 0.2);
    if (now - last < interval) return;
    last = now;
    if (inDia || steadyParked) {
        if (asyncScheduled) return;
        asyncScheduled = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            asyncScheduled = NO;
            DPReapHiddenNow();
        });
        return;
    }
    DPReapHiddenNow();
}

BOOL DPHidingATab(NSWindow *window) {
    if (!DPHiding()) return NO;
    DPReapHidden();
    for (DPTabHideRecord *record in DPTabHides.objectEnumerator) {
        NSWindow *owner = record.window;
        if (owner && !DPTabIsParked(record) && (!window || owner == window)) return YES;
    }
    return window ? DPExpectationIn(window) != nil : DPExpectsUnknown(nil);
}

BOOL DPParksTab(NSString *tab) {
    DPTabHideRecord *record = tab ? DPTabHides[tab] : nil;
    return DPHiding() && record.window && DPTabIsParked(record);
}

BOOL DPParkingAny(void) {
    if (!DPHiding() || !DPTabHides.count) return NO;
    DPReapHidden();
    for (DPTabHideRecord *record in DPTabHides.objectEnumerator)
        if (record.window && DPTabIsParked(record)) return YES;
    return NO;
}

static void DPRelayoutWhileMounting(NSString *tab);

void DPHideBlank(NSString *tabID, BOOL hidden, NSWindow *window) {
    if (!tabID || !window) return;
    if (hidden) {
        if (!DPHiding()) return;
        DPRecordHiddenTab(tabID, window, DPTabParked);
        DPRelayoutWhileMounting(tabID);
    } else if (DPTabHides[tabID]) {
        DPDrop(tabID);
        DPRelayoutLists();
    }
}

// The sidebar can still be mounting, or filling in its rows, when a tab is hidden; each look finds a row the last one couldn't name.
static void DPRelayoutWhileMounting(NSString *tab) {
    DPRelayoutLists();
    for (int ms = 50; ms < 1000; ms *= 3)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (DPTabHides[tab].window) DPRelayoutLists();
        });
}

void DPParkTab(NSString *tabID, BOOL parked) {
    DPTabHideRecord *record = tabID ? DPTabHides[tabID] : nil;
    if (!record.window) return;
    BOOL closing = record.phase == DPTabClosing || record.phase == DPTabClosingParked;
    record.phase = parked ? (closing ? DPTabClosingParked : DPTabParked) : (closing ? DPTabClosing : DPTabHidden);
    if (parked) DPRelayoutWhileMounting(tabID);
    else DPRelayoutLists();
}

BOOL DPHiddenTab(NSString *tab) { return DPHiding() && tab && DPTabHides[tab].window; }

BOOL DPHidesTab(NSString *tab) {
    if (!DPHiding() || !tab) return NO;
    DPTabHideRecord *record = DPTabHides[tab];
    return record ? record.window != nil : DPExpectsUnknown(tab);
}

static void DPStopExpectingIn(NSWindow *window) {
    if (!window || ![DPExpectations objectForKey:window]) return;
    [DPExpectations removeObjectForKey:window];
    DPRelayoutLists();
}

void DPExpectNewTab(NSWindow *window) {
    if (!window || !DPHiding() || DPExpectationIn(window)) return;
    NSMutableSet *known = [NSMutableSet setWithArray:DPListedTabs(nil)];
    id windows = DPValueForKey(NSApp.delegate, @"appleScriptWindows");
    if ([windows isKindOfClass:NSArray.class])
        for (id scripted in windows)
            for (id tab in DPScriptTabs(scripted)) if (DPTabID(tab)) [known addObject:DPTabID(tab)];
    for (NSView *tab in DPFindViews(DPDiaTabView)) if (DPStripTabID(tab)) [known addObject:DPStripTabID(tab)];
    DPExpectation *expectation = [DPExpectation new];
    expectation.known = known;
    expectation.until = CACurrentMediaTime() + 1;
    if (!DPExpectations) DPExpectations = [NSMapTable weakToStrongObjectsMapTable];
    [DPExpectations setObject:expectation forKey:window];
    DPFreezeLists(window);
    DPHoldStrips(window);
    __weak NSWindow *weak = window;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC + 10 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        NSWindow *expecting = weak;
        if (expecting && [DPExpectations objectForKey:expecting] == expectation) DPStopExpectingIn(expecting);
    });
}

void DPStopExpecting(void) {
    if (!DPExpectations.count) return;
    [DPExpectations removeAllObjects];
    DPRelayoutLists();
}

// A tab the list already held isn't the one being waited for, but a bar open over it still hides it once the wait is over.
static void DPHideTabRowAfter(DPExpectation *expectation, NSString *tabID, NSWindow *window) {
    __weak NSWindow *weak = window;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((expectation.until - CACurrentMediaTime() + 0.02) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DPCommandBarOverlay *overlay = DPGet(weak, &DPOverlayKey);
        if ([DPTabID(overlay.openedTab) isEqual:tabID]) DPHideTabRow(tabID, weak);
    });
}

// A tab no ⌘T announced (launch, or one Dia took over a second to open) has no layout from before it to hold, so its row just closes up.
void DPHideTabRow(NSString *tabID, NSWindow *window) {
    if (!tabID.length || !window || !DPHiding()) return;
    DPExpectation *expectation = DPExpectationIn(window);
    BOOL expected = expectation && ![expectation.known containsObject:tabID];
    if (expectation && !expected) return DPHideTabRowAfter(expectation, tabID, window);
    DPRecordHiddenTab(tabID, window, DPTabIsParked(DPTabHides[tabID]) ? DPTabParked : DPTabHidden);
    if (expected) {
        [DPExpectations removeObjectForKey:window];
        DPFreezeLists(window);
        DPHoldStrips(window);
    }
    DPRelayoutWhileMounting(tabID);
}

void DPShowTabRow(NSString *tabID, BOOL closing) {
    DPTabHideRecord *record = tabID ? DPTabHides[tabID] : nil;
    if (!record) return;
    // Keep a closing tab hidden for 1 s so it doesn't flash in the list on its way out.
    if (closing) {
        record.phase = DPTabIsParked(record) ? DPTabClosingParked : DPTabClosing;
        NSUInteger turn = ++record.turn;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (DPTabHides[tabID] == record && record.turn == turn) DPShowTabRow(tabID, NO);
        });
        return;
    }
    DPDrop(tabID);
    DPRelayoutLists();
}

void DPForgetWindow(NSWindow *window) {
    BOOL had = window && [DPExpectations objectForKey:window];
    if (had) [DPExpectations removeObjectForKey:window];
    for (NSString *tab in DPTabHides.allKeys) {
        if (DPTabHides[tab].window != window) continue;
        DPDrop(tab);
        had = YES;
    }
    if (had) DPRelayoutLists();
}

void DPCleanHideTab(void) {
    [DPExpectations removeAllObjects];
    [DPTabHides removeAllObjects];
    DPReleaseStrips();
    DPShowHiddenBars();
    DPRelayoutLists();
    DPRefreshStandIns();
}

static void DPApplyHideTab(DPPatch *patch) {
    for (NSView *background in DPFindViews(DPDiaTabBackground)) DPNoteLook(background);
    if (!DPHiding()) {
        DPDropUnwantedSpares();
        DPUpdateSpareTimer();
        DPCleanHideTab();
        return;
    }
    DPRelayoutLists();
    DPRefreshStandIns();
}

static NSString *DPVerifyHideTab(DPPatch *patch) { return DPVerifyHiddenRows(); }

// Full-screen transitions rebuild the tab list, so close any bar over a hidden tab first.
static void DPCloseBar(NSWindow *window) {
    DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
    if (overlay.openedTab && DPHidesTab(DPTabID(overlay.openedTab))) DPCancelCommandBar(overlay);
}

static void DPInstallHideTab(void) {
    if (!DPSelectionLayoutKnown()) {
        DPCommandBarHideTab.unavailable = YES;
        DPCommandBarHideTab.on = NO;
        NSLog(@"DiaPatches: Hide New Tab Until Opened doesn't know how this Dia lays out a tab's selection, so it stays off");
        return;
    }
    DPInstallFrozenLists();
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:NSMenuWillSendActionNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (!DPHiding()) return;
        NSMenuItem *item = note.userInfo[@"MenuItem"];
        if ([item.title isEqualToString:@"New Tab"] && NSApp.keyWindow) DPExpectNewTab(NSApp.keyWindow);
    }];
    [center addObserverForName:NSWindowWillCloseNotification object:nil queue:nil usingBlock:^(NSNotification *note) { DPForgetWindow(note.object); }];
    for (NSNotificationName name in @[ NSWindowWillEnterFullScreenNotification, NSWindowWillExitFullScreenNotification ])
        [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) { if (DPHiding()) DPCloseBar(note.object); }];
    DPInstallHiddenStripTab();
    DPInstallStandIn();
    DPInstallPress();
}

DP_PATCH(DPCommandBarHideTab) {
    .key = @"commandBarHideTab",
    .experimental = YES,
    .order = 88,
    .title = @"Hide New Tab Until Opened",
    .detail = @"Keep the new tab out of the sidebar and the tab bar while the command bar is open. The New Tab button shows as selected instead, and clicking it again closes the bar. The tab shows once you choose a result.",
    .symbol = @"eye.slash.fill",
    .tint = @"systemOrangeColor",
    .requires = @"commandBar",
    .section = @"Behavior",
    .classes = DPClasses(DPDiaTabListCollection, DPDiaTabListLayout, DPDiaTabStripTabs, DPDiaTabView, DPDiaTabContentView, DPDiaTabBackground, DPDiaNewTabButton, DPDiaTabSurfaceButton),
    .install = DPInstallHideTab,
    .apply = DPApplyHideTab,
    .verify = DPVerifyHideTab,
};
