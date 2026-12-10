#import "Patches/Peek/Peek.h"
#import "Patches/PeekAnimation/PeekAnimation.h"
#import "Patches/PeekTabIndicator/PeekTabIndicator.h"
#import "Patches/CommandBar/Tabs.h"
#import <pthread.h>

@interface NSObject (DPPeekTabIndicatorPage)
- (NSView *)nativeView;
@end

typedef NS_ENUM(NSUInteger, DPNativePeekPhase) { DPNativePeekMounted, DPNativePeekParked, DPNativePeekDropped };

// One native Peek Dia kept alive in its own TabPeekController while another tab is in front.
@interface DPNativePeekEntry : NSObject <DPPeekBadgeOwner>
@property (nonatomic, strong) NSView *tabBadge;
@property (nonatomic, weak) NSWindow *window, *originWindow;
@property (nonatomic, weak) id source, page;
@property (nonatomic, weak) NSView *host;
@property (nonatomic, copy) NSString *originTabID, *originContentKey;
@property (nonatomic) DPNativePeekPhase phase;
@property (nonatomic, readonly) BOOL closing, parked;
@end

@implementation DPNativePeekEntry
- (BOOL)closing { return self.phase == DPNativePeekDropped; }
- (BOOL)parked { return self.phase == DPNativePeekParked || (self.phase == DPNativePeekMounted && !self.host); }
// The badge machinery skips a hidden owner; a parked Peek only looks hidden, so its 👀 stays on the origin tab.
- (BOOL)isHidden { return self.closing; }
@end

static NSMutableArray<DPNativePeekEntry *> *DPPeekTabIndicatorEntries;
static NSTimer *DPPeekTabIndicatorTimer;
static BOOL DPPeekTabIndicatorScheduled;

NSUInteger DPPeekTabIndicatorCount(void) { return DPPeekTabIndicatorEntries.count; }
BOOL DPPeekTabIndicatorWatching(void) { return DPPeekTabIndicatorTimer != nil; }

static void DPPeekTabIndicatorSettle(void);

static void DPPeekTabIndicatorUpdateTimer(void) {
    if (!DPPeekTabIndicator.on || !DPPeekTabIndicatorEntries.count) {
        [DPPeekTabIndicatorTimer invalidate];
        DPPeekTabIndicatorTimer = nil;
        return;
    }
    if (DPPeekTabIndicatorTimer) return;
    DPPeekTabIndicatorTimer = [NSTimer timerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) { DPPeekTabIndicatorSettle(); }];
    DPPeekTabIndicatorTimer.tolerance = 0.05;
    [NSRunLoop.mainRunLoop addTimer:DPPeekTabIndicatorTimer forMode:NSRunLoopCommonModes];
}

// Dia takes a Peek down and builds the next one in one runloop turn, so what a removed host means is only known on the next turn.
static void DPPeekTabIndicatorSchedule(void) {
    if (DPPeekTabIndicatorScheduled) return;
    DPPeekTabIndicatorScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        DPPeekTabIndicatorScheduled = NO;
        DPPeekTabIndicatorSettle();
    });
}

static NSView *DPPeekTabIndicatorPageView(id page) {
    return page && [page respondsToSelector:@selector(nativeView)] ? [page nativeView] : nil;
}

static DPNativePeekEntry *DPPeekTabIndicatorEntryFor(id page) {
    if (!page) return nil;
    for (DPNativePeekEntry *entry in DPPeekTabIndicatorEntries)
        if (entry.page == page) return entry;
    return nil;
}

static DPNativePeekEntry *DPPeekTabIndicatorEntryForHost(NSView *host) {
    for (DPNativePeekEntry *entry in DPPeekTabIndicatorEntries)
        if (entry.host == host) return entry;
    return nil;
}

static void DPPeekTabIndicatorDrop(DPNativePeekEntry *entry) {
    if (!entry) return;
    entry.phase = DPNativePeekDropped;
    DPPeekHideTabBadge(entry);
    entry.host = nil;
    [DPPeekTabIndicatorEntries removeObjectIdenticalTo:entry];
    DPPeekTabIndicatorUpdateTimer();
}

static void DPPeekTabIndicatorDropAll(void) {
    for (DPNativePeekEntry *entry in DPPeekTabIndicatorEntries.copy) DPPeekTabIndicatorDrop(entry);
    [DPPeekTabIndicatorTimer invalidate];
    DPPeekTabIndicatorTimer = nil;
}

static void DPPeekTabIndicatorForget(id object) {
    if (!object) return;
    for (DPNativePeekEntry *entry in DPPeekTabIndicatorEntries.copy)
        if (entry.page == object || entry.source == object) DPPeekTabIndicatorDrop(entry);
}

// Web contents can close off the main thread, where badges and the entry list are off limits.
static void DPPeekTabIndicatorForgetLater(id object) {
    if (!object) return;
    if (pthread_main_np()) return DPPeekTabIndicatorForget(object);
    __weak id weak = object;
    dispatch_async(dispatch_get_main_queue(), ^{ DPPeekTabIndicatorForget(weak); });
}

// Unloading the tab a Peek came from leaves the Peek's own page parked and alive; unloading the Peek's page is what ends it.
static void DPPeekTabIndicatorUnloaded(id page) {
    if (!page) return;
    for (DPNativePeekEntry *entry in DPPeekTabIndicatorEntries.copy) {
        if (entry.page == page) DPPeekTabIndicatorDrop(entry);
        else if (entry.source == page) entry.source = nil;
    }
}

static void DPPeekTabIndicatorUnloadedLater(id page) {
    if (!page) return;
    if (pthread_main_np()) return DPPeekTabIndicatorUnloaded(page);
    __weak id weak = page;
    dispatch_async(dispatch_get_main_queue(), ^{ DPPeekTabIndicatorUnloaded(weak); });
}

static void DPPeekTabIndicatorAddTabIDs(NSMutableSet<NSString *> *ids, id owner) {
    NSArray *tabs = DPValueForKey(owner, @"appleScriptTabs");
    if (![tabs isKindOfClass:NSArray.class]) return;
    for (id tab in tabs) {
        NSString *tabID = DPTabID(tab);
        if (tabID) [ids addObject:tabID];
    }
}

static BOOL DPPeekTabIndicatorTabOpen(NSWindow *window, NSString *tabID) {
    id scripted = tabID && window ? DPScriptWindow(window) : nil;
    if (!scripted) return YES;
    NSMutableSet<NSString *> *ids = [NSMutableSet set];
    DPPeekTabIndicatorAddTabIDs(ids, scripted);
    NSArray *profiles = DPValueForKey(scripted, @"appleScriptProfiles");
    if ([profiles isKindOfClass:NSArray.class])
        for (id profile in profiles) DPPeekTabIndicatorAddTabIDs(ids, profile);
    return !ids.count || [ids containsObject:tabID];
}

// expanded and animating are what tells a Peek being put away from one merely taken off screen.
static BOOL DPPeekTabIndicatorHostState(NSView *host, NSView **card, BOOL *expanded, BOOL *animating) {
    BOOL *expandedSlot = DPIvar(host, "expanded") ?: DPIvar(host, "isExpanded");
    if (!expandedSlot) return NO;
    void *cardSlot = DPIvar(host, "cardView") ?: DPIvar(host, "$__lazy_storage_$_cardView");
    BOOL *animatingSlot = DPIvar(host, "isAnimating");
    if (card) *card = cardSlot ? *(__unsafe_unretained NSView **)cardSlot : nil;
    if (expanded) *expanded = *expandedSlot;
    if (animating) *animating = animatingSlot ? *animatingSlot : NO;
    return YES;
}

static BOOL DPPeekTabIndicatorInHost(NSView *view) {
    for (NSView *each = view; each; each = each.superview)
        if (DPIsKind(each, DPPeekHostViewName())) return YES;
    return NO;
}

static BOOL DPPeekTabIndicatorInCommandBar(id responder) {
    if (![responder isKindOfClass:NSView.class]) return NO;
    for (NSView *view = responder; view; view = view.superview)
        if (DPIsKind(view, DPDiaCommandBar)) return YES;
    return NO;
}

// A tab names itself by its tab ID or by the content IDs in its state; text that isn't UUID shaped could match any digits in a state.
static NSView *DPPeekTabIndicatorTabNamed(NSWindow *window, NSString *name) {
    if (!name.length) return nil;
    BOOL inState = name.length >= 32 && [name containsString:@"-"];
    return DPFindTabIn(window, ^BOOL(NSView *tab) {
        id state = DPTabState(tab);
        return [DPTabID(state) isEqualToString:name] || (inState && [[state description] containsString:name]);
    });
}

// What the tab held says where the 👀 belongs. Only a Peek that is showing may fall back to the selected tab, which is
// whatever is in front otherwise.
static NSView *DPPeekTabIndicatorOriginTab(DPNativePeekEntry *entry, NSWindow *window) {
    NSView *tab = DPPeekTabIndicatorTabNamed(window, entry.originContentKey) ?: DPPeekTabIndicatorTabNamed(window, entry.originTabID)
                  ?: DPPeekTabIndicatorTabNamed(window, DPPageID(entry.source));
    NSView *host = entry.host;
    if (tab || entry.parked || host.window != window || host.isHiddenOrHasHiddenAncestor) return tab;
    return DPFindTabIn(window, ^BOOL(NSView *each) { return DPStateSelected(DPTabState(each)); });
}

// A badge Dia's row rebuild left without a row keeps its tab's content key, and refreshing finds the new row by it.
static void DPPeekTabIndicatorShowBadge(DPNativePeekEntry *entry) {
    if (!DPPeekTabIndicator.on || entry.closing || entry.tabBadge) return;
    NSWindow *window = entry.window ?: entry.originWindow;
    NSView *tab = window ? DPPeekTabIndicatorOriginTab(entry, window) : nil;
    if (!tab) return;
    DPPeekShowTabBadgeOnTab(entry, tab);
    if (!entry.originContentKey) entry.originContentKey = DPPeekTabContentKey(tab);
}

static BOOL DPPeekTabIndicatorInTabChrome(NSWindow *window, id responder) {
    if ([NSStringFromClass(window.class) containsString:@"Little"]) return YES;
    if (![responder isKindOfClass:NSView.class]) return NO;
    for (NSView *view = responder; view; view = view.superview)
        if (DPIsKind(view, DPDiaTabView) || DPIsKind(view, DPDiaPinnedTab) || DPIsKind(view, DPDiaTabStrip)
            || DPIsKind(view, DPDiaSidebarHeader) || DPIsKind(view, DPDiaSidebarFooter)) return YES;
    return NO;
}

static void DPPeekTabIndicatorRestoreFocus(NSView *host) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow *window = host.window;
        // The host can be gone or closing again by the next turn, as in a quick B to A to B or B to A and Esc.
        if (!DPPeekTabIndicator.on || !window || host.isHiddenOrHasHiddenAncestor || DPPeekDismissing(host)) return;
        NSResponder *responder = window.firstResponder;
        if ([responder isKindOfClass:NSText.class] || DPPeekResponderInChat(responder) || DPPeekTabIndicatorInCommandBar(responder)
            || DPPeekTabIndicatorInTabChrome(window, responder)) return;
        DPNativePeekEntry *entry = DPPeekTabIndicatorEntryForHost(host);
        NSView *target = DPPeekTabIndicatorPageView(entry.page);
        if (!target || ![target isDescendantOf:host]) target = DPFindView(host, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaRenderWidget); });
        if (!target) target = host;
        if (window.firstResponder != target) [window makeFirstResponder:target];
    });
}

static void DPPeekTabIndicatorAdopt(void) {
    for (NSView *host in DPFindViews(DPPeekHostViewName())) {
        if (!host.window || host.isHiddenOrHasHiddenAncestor) continue;
        id page = DPPeekWebContentsUnder(host);
        if (!page) continue;
        NSWindow *window = host.window;
        DPNativePeekEntry *entry = DPPeekTabIndicatorEntryFor(page);
        BOOL returning = entry.parked;
        if (!entry) {
            if (!DPPeekTabIndicatorEntries) DPPeekTabIndicatorEntries = [NSMutableArray array];
            entry = [DPNativePeekEntry new];
            entry.page = page;
            entry.source = DPPeekSourceWebContentsIn(window, host);
            entry.window = entry.originWindow = window;
            entry.originTabID = DPPageID(entry.source) ?: DPActiveTabID(window);
            [DPPeekTabIndicatorEntries addObject:entry];
        }
        entry.host = host;
        entry.window = window;
        if (!entry.source) entry.source = DPPeekSourceWebContentsIn(window, host);
        if (!entry.originTabID) entry.originTabID = DPPageID(entry.source) ?: DPActiveTabID(window);
        entry.phase = DPNativePeekMounted;
        DPPeekTabIndicatorShowBadge(entry);
        DPPeekRefreshTabBadge(entry);
        if (returning) DPPeekTabIndicatorRestoreFocus(host);
    }
    DPPeekTabIndicatorUpdateTimer();
}

static void DPPeekTabIndicatorCheck(DPNativePeekEntry *entry) {
    id page = entry.page;
    if (!page) return DPPeekTabIndicatorDrop(entry);
    NSWindow *window = entry.window ?: entry.originWindow;
    if (!window || !window.contentView) return DPPeekTabIndicatorDrop(entry);
    entry.window = window;
    NSView *pageView = DPPeekTabIndicatorPageView(page);
    // Expanded into a tab or split: the page now sits in the window itself, outside any Peek.
    if (pageView && pageView.window == window && !DPPeekTabIndicatorInHost(pageView)) return DPPeekTabIndicatorDrop(entry);
    if (!DPPeekTabIndicatorTabOpen(window, entry.originTabID)) return DPPeekTabIndicatorDrop(entry);
    BOOL mounted = entry.host && entry.host.window && !entry.host.isHiddenOrHasHiddenAncestor;
    NSString *active = DPActiveTabID(window);
    // Back on the origin tab with no Peek mounted is a dismissal the hooks didn't see, not a park.
    if (!mounted && active && entry.originTabID && [active isEqualToString:entry.originTabID]) return DPPeekTabIndicatorDrop(entry);
    DPPeekTabIndicatorShowBadge(entry);
    DPPeekRefreshTabBadge(entry);
}

static void DPPeekTabIndicatorSettle(void) {
    if (!DPPeekTabIndicator.on) return;
    DPPeekTabIndicatorAdopt();
    for (DPNativePeekEntry *entry in DPPeekTabIndicatorEntries.copy) DPPeekTabIndicatorCheck(entry);
    DPPeekTabIndicatorUpdateTimer();
}

static void DPPeekTabIndicatorPark(NSView *host) {
    DPNativePeekEntry *entry = DPPeekTabIndicatorEntryForHost(host);
    if (!entry) return;
    entry.host = nil;
    entry.phase = DPNativePeekParked;
    DPPeekTabIndicatorSchedule();
}

static DPNativePeekEntry *DPPeekTabIndicatorEntryUnder(NSView *host) {
    return DPPeekTabIndicatorEntryForHost(host) ?: DPPeekTabIndicatorEntryFor(DPPeekWebContentsUnder(host));
}

static void DPPeekTabIndicatorDismiss(NSView *host) {
    DPPeekTabIndicatorDrop(DPPeekTabIndicatorEntryUnder(host));
}

static void DPPeekTabIndicatorHost_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPeekTabIndicatorHost_viewDidMoveToWindow, self);
    if (DPPeekTabIndicator.on && self.window && !self.hidden) DPPeekTabIndicatorSchedule();
}

static void DPPeekTabIndicatorHost_setHidden(NSView *self, SEL _cmd, BOOL hidden) {
    DPCallOriginal(DPPeekTabIndicatorHost_setHidden, self, hidden);
    if (!DPPeekTabIndicator.on) return;
    if (!hidden) return DPPeekTabIndicatorSchedule();
    if (DPPeekDismissing(self)) return DPPeekTabIndicatorDismiss(self);
    // Leaving a tab, Dia takes the host out of the window, then hides it, folds it and hides it again with its page still inside.
    DPNativePeekEntry *entry = DPPeekTabIndicatorEntryUnder(self);
    if (!self.window || (entry.parked && !entry.host)) return;
    BOOL expanded = YES;
    // A Peek still unfolded when it hides is being taken off screen for another tab; a folded one is closing.
    if (!DPPeekTabIndicatorHostState(self, NULL, &expanded, NULL) || expanded) DPPeekTabIndicatorPark(self);
    else DPPeekTabIndicatorDismiss(self);
}

static void DPPeekTabIndicatorHost_removeFromSuperview(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPeekTabIndicatorHost_removeFromSuperview, self);
    if (DPPeekTabIndicator.on) DPPeekTabIndicatorPark(self);
}

static void DPPeekTabIndicatorHost_cancelOperation(NSView *self, SEL _cmd, id sender) {
    if (DPPeekTabIndicator.on) DPPeekTabIndicatorDismiss(self);
    DPCallOriginal(DPPeekTabIndicatorHost_cancelOperation, self, sender);
}

static void DPPeekTabIndicatorHost_mouseDown(NSView *self, SEL _cmd, NSEvent *event) {
    if (DPPeekTabIndicator.on) {
        BOOL expanded = NO;
        NSView *card = nil;
        if (DPPeekTabIndicatorHostState(self, &card, &expanded, NULL) && expanded && card) {
            NSView *hit = [self hitTest:[self convertPoint:event.locationInWindow fromView:nil]];
            if (!hit || (hit != card && ![hit isDescendantOf:card])) DPPeekTabIndicatorDismiss(self);
        }
    }
    DPCallOriginal(DPPeekTabIndicatorHost_mouseDown, self, event);
}

static void DPPeekTabIndicatorPane_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPeekTabIndicatorPane_viewDidMoveToWindow, self);
    if (!DPPeekTabIndicator.on || !DPPeekTabIndicatorEntries.count) return;
    for (DPNativePeekEntry *entry in DPPeekTabIndicatorEntries.copy) DPPeekRefreshTabBadge(entry);
}

static void DPPeekTabIndicatorPage_close(id self, SEL _cmd) {
    DPCallOriginal(DPPeekTabIndicatorPage_close, self);
    if (DPPeekTabIndicator.on) DPPeekTabIndicatorForgetLater(self);
}

static void DPPeekTabIndicatorPage_closeTiming(id self, SEL _cmd, NSInteger timing) {
    DPCallOriginal(DPPeekTabIndicatorPage_closeTiming, self, timing);
    if (DPPeekTabIndicator.on) DPPeekTabIndicatorForgetLater(self);
}

static void DPPeekTabIndicatorDiscard(id self, SEL _cmd, id page, BOOL discarded) {
    DPCallOriginal(DPPeekTabIndicatorDiscard, self, page, discarded);
    if (DPPeekTabIndicator.on && discarded) DPPeekTabIndicatorUnloadedLater(page);
}

static void DPPeekTabIndicatorCreate(id self, SEL _cmd, id source, id page, NSURL *url, NSInteger disposition) {
    DPCallOriginal(DPPeekTabIndicatorCreate, self, source, page, url, disposition);
    if (DPPeekTabIndicator.on && disposition == DPPeekDisposition) DPPeekTabIndicatorSchedule();
}

static void DPPeekTabIndicatorWindowClosing(NSNotification *note) {
    if (!DPPeekTabIndicator.on) return;
    id window = note.object;
    for (DPNativePeekEntry *entry in DPPeekTabIndicatorEntries.copy)
        if (entry.window == window || entry.originWindow == window) DPPeekTabIndicatorDrop(entry);
}

static void DPPeekTabIndicatorHookIfPresent(const char *className, SEL sel, IMP imp) {
    Class cls = className ? objc_getClass(className) : Nil;
    if (cls && class_getInstanceMethod(cls, sel)) DPHookClass(cls, sel, imp);
}

// Dia's delegate is a Swift class that may not exist yet at install, so this runs again at launch; hooking twice is a no-op.
static void DPPeekTabIndicatorHookPages(void) {
    DPPeekTabIndicatorHookIfPresent(DPDiaWebContents, @selector(close), (IMP)DPPeekTabIndicatorPage_close);
    DPPeekTabIndicatorHookIfPresent(DPDiaWebContents, @selector(closeWithForegroundCommitTiming:), (IMP)DPPeekTabIndicatorPage_closeTiming);
    DPPeekTabIndicatorHookIfPresent(DPDiaWebContent, @selector(webContents:didCreateNewWebContent:targetURL:disposition:), (IMP)DPPeekTabIndicatorCreate);
    DPPeekTabIndicatorHookIfPresent(DPDiaWebContent, @selector(webContents:finalizeDiscardRequest:), (IMP)DPPeekTabIndicatorDiscard);
}

static void DPInstallPeekTabIndicator(void) {
    if (!objc_getClass(DPPeekHostViewName()) || !objc_getClass(DPPeekViewControllerName()) || !DPPeekKnowsHost()) {
        DPPeekTabIndicator.unavailable = YES;
        DPPeekTabIndicator.on = NO;
        return (void)NSLog(@"DiaPatches: Show Peek Indicator on Tabs doesn't know this Dia's Peek, so it stays off");
    }
    DPPeekTabIndicatorHookIfPresent(DPPeekHostViewName(), @selector(viewDidMoveToWindow), (IMP)DPPeekTabIndicatorHost_viewDidMoveToWindow);
    DPPeekTabIndicatorHookIfPresent(DPPeekHostViewName(), @selector(setHidden:), (IMP)DPPeekTabIndicatorHost_setHidden);
    DPPeekTabIndicatorHookIfPresent(DPPeekHostViewName(), @selector(removeFromSuperview), (IMP)DPPeekTabIndicatorHost_removeFromSuperview);
    DPPeekTabIndicatorHookIfPresent(DPPeekHostViewName(), @selector(cancelOperation:), (IMP)DPPeekTabIndicatorHost_cancelOperation);
    DPPeekTabIndicatorHookIfPresent(DPPeekHostViewName(), @selector(mouseDown:), (IMP)DPPeekTabIndicatorHost_mouseDown);
    DPPeekTabIndicatorHookIfPresent(DPDiaContentPane, @selector(viewDidMoveToWindow), (IMP)DPPeekTabIndicatorPane_viewDidMoveToWindow);
    [NSNotificationCenter.defaultCenter addObserverForName:NSWindowWillCloseNotification object:nil queue:nil
                                                usingBlock:^(NSNotification *note) { DPPeekTabIndicatorWindowClosing(note); }];
    DPPeekTabIndicatorHookPages();
    DPOnLaunch(^{ DPPeekTabIndicatorHookPages(); });
}

static void DPApplyPeekTabIndicator(DPPatch *patch) {
    if (!patch->on) return DPPeekTabIndicatorDropAll();
    DPPeekTabIndicatorAdopt();
}

static NSString *DPVerifyPeekTabIndicator(DPPatch *patch) {
    Class host = objc_getClass(DPPeekHostViewName());
    if (host && !DPIsHooked(host, @selector(removeFromSuperview), (IMP)DPPeekTabIndicatorHost_removeFromSuperview))
        return @"Peeks don’t know when their tab is left";
    if (host && !DPIsHooked(host, @selector(setHidden:), (IMP)DPPeekTabIndicatorHost_setHidden)) return @"Peeks don’t know when they close";
    if (!patch->on) {
        if (DPPeekTabIndicatorCount()) return @"Peeks kept their 👀 when the tweak turned off";
        if (DPPeekTabIndicatorWatching()) return @"tabs kept watching for Peek when the tweak turned off";
        return nil;
    }
    if (DPPeekTabIndicatorCount() && !DPPeekTabIndicatorWatching()) return @"tabs holding a Peek aren’t watching for it";
    for (DPNativePeekEntry *entry in DPPeekTabIndicatorEntries)
        if (!entry.tabBadge && DPPeekTabIndicatorOriginTab(entry, entry.window ?: entry.originWindow))
            return @"the tab that opened Peek has no 👀";
    return nil;
}

DP_PATCH(DPPeekTabIndicator) {
    .key = @"peekTabIndicator",
    .order = 108,
    .title = @"Show Peek Indicator on Tabs",
    .detail = @"Dia parks an open Peek on its tab when you switch away, with nothing to show where you left it. "
              @"Mark tabs holding a Peek with 👀 in the sidebar, tab bar and pinned tabs.",
    .symbol = @"eye.circle.fill",
    .tint = @"systemMintColor",
    .section = @"Links",
    .classes = DPClasses(DPDiaPeekHostView, DPDiaPeekViewController),
    .install = DPInstallPeekTabIndicator,
    .apply = DPApplyPeekTabIndicator,
    .verify = DPVerifyPeekTabIndicator,
    .hint = @"Works with Dia’s built-in Peek in Dia 1.59 Early Birds and later. Keep Shift-click Peek turned on in Dia → Settings → Tabs.",
};
