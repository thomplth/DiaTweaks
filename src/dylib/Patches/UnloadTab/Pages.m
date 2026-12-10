#import "Patches/UnloadTab/Pages.h"
#import "Patches/CommandBar/Tabs.h"
#import "Commands/GroupTabs/GroupTabs.h"
#import <objc/message.h>

@interface NSObject (DPUnloadPrivate)
- (NSArray *)appleScriptWindows;
- (NSArray *)appleScriptProfiles;
- (NSArray *)appleScriptTabs;
- (id)URL;
- (NSURL *)url;
- (NSView *)nativeView;
- (NSInteger)visibility;
- (void)discard;
- (void)webContents:(id)contents finalizeDiscardRequest:(BOOL)discarded;
- (void)webContents:(id)contents didCloseWithSessionID:(id)sessionID;
@end

enum { DPPageVisible = 2 };

typedef NS_ENUM(NSUInteger, DPPagePhase) { DPPageLive, DPPageWaitingToHide, DPPageWaitingToDiscard, DPPageDiscarded };
static char DPPageLoadingContext;

@interface DPPageRecord : NSObject
@property (nonatomic) DPPagePhase phase;
@property (nonatomic) NSUInteger request;
@property (nonatomic, weak) NSWindow *window;
@property (nonatomic, copy) NSString *paneID;
@property (nonatomic, weak) id observedPage;
- (void)markDiscarded:(id)page;
@end

@implementation DPPageRecord
@synthesize phase = _phase;

- (void)stopWatchingReload {
    [self.observedPage removeObserver:self forKeyPath:@"isLoading" context:&DPPageLoadingContext];
    self.observedPage = nil;
}

- (void)setPhase:(DPPagePhase)phase {
    if (_phase == DPPageDiscarded && phase != DPPageDiscarded) [self stopWatchingReload];
    _phase = phase;
}

- (void)markDiscarded:(id)page {
    if (_phase == DPPageDiscarded) return;
    _phase = DPPageDiscarded;
    if ([page respondsToSelector:@selector(isLoading)]) {
        [page addObserver:self forKeyPath:@"isLoading" options:NSKeyValueObservingOptionNew context:&DPPageLoadingContext];
        self.observedPage = page;
    }
}

- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != &DPPageLoadingContext) return [super observeValueForKeyPath:path ofObject:object change:change context:context];
    if ([change[NSKeyValueChangeNewKey] boolValue]) self.phase = DPPageLive;
}

- (void)dealloc { [self stopWatchingReload]; }
@end

static NSMapTable<id, DPPageRecord *> *DPPages;
static NSMapTable<NSWindow *, NSMapTable<NSString *, id> *> *DPPanePages;

static void DPForgetPage(id page);

static Class DPPeekCardClass(void) {
    static Class cls;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cls = NSClassFromString(@"DPPeekCard"); });
    return cls;
}

static BOOL DPIsNonTabContainer(NSView *view) {
    Class peekCard = DPPeekCardClass();
    if (peekCard && [view isKindOfClass:peekCard]) return YES;
    if (DPIsKind(view, DPDiaAssistantPanel) || DPIsKind(view, DPDiaPopover) || DPIsKind(view, DPPeekHostViewName())) return YES;
    NSString *name = NSStringFromClass(view.class);
    return [name containsString:@"ExtensionSidePanel"] || [name containsString:@"AssistantPanel"];
}

static BOOL DPIsNonTabPage(id page) {
    if (!page) return YES;
    if ([objc_getAssociatedObject(page, NSSelectorFromString(@"dp_nonTabWebContents")) boolValue]) return YES;
    if (![page respondsToSelector:@selector(nativeView)]) return NO;
    NSView *view = ((NSView *(*)(id, SEL))objc_msgSend)(page, @selector(nativeView));
    if (![view isKindOfClass:NSView.class]) return NO;
    BOOL sawPane = NO;
    // Past the pane too: Dia's own Peek mounts a pane of its own inside its host, and that page is no tab's.
    for (NSView *up = view; up; up = up.superview) {
        if (DPIsNonTabContainer(up)) return YES;
        if (DPIsKind(up, DPDiaContentPane)) sawPane = YES;
    }
    return view.window != nil && !sawPane;
}

static void DPClearPagePane(id page, DPPageRecord *record) {
    if (!record.paneID || !record.window) return;
    NSMapTable *byPane = [DPPanePages objectForKey:record.window];
    if ([byPane objectForKey:record.paneID] == page) [byPane removeObjectForKey:record.paneID];
    record.window = nil;
    record.paneID = nil;
}

static BOOL DPRecordPagePane(id page) {
    DPPageRecord *record = page ? [DPPages objectForKey:page] : nil;
    if (!record || ![page respondsToSelector:@selector(nativeView)]) return NO;
    if (DPIsNonTabPage(page)) {
        DPForgetPage(page);
        return NO;
    }
    NSView *view = ((NSView *(*)(id, SEL))objc_msgSend)(page, @selector(nativeView));
    if (![view isKindOfClass:NSView.class] || !view.window) return NO;
    NSView *pane = nil;
    for (NSView *up = view; up; up = up.superview) {
        if (DPIsNonTabContainer(up)) {
            DPForgetPage(page);
            return NO;
        }
        if (!pane && DPIsKind(up, DPDiaContentPane)) pane = up;
    }
    NSString *paneID = pane ? DPUUIDsIn([DPSwiftValue(pane, @"contentPaneID") description]).firstObject : nil;
    if (!paneID) return NO;
    if (record.window != view.window || ![record.paneID isEqualToString:paneID]) DPClearPagePane(page, record);
    NSMapTable<NSString *, id> *byPane = [DPPanePages objectForKey:view.window];
    if (!byPane) [DPPanePages setObject:(byPane = [NSMapTable strongToWeakObjectsMapTable]) forKey:view.window];
    [byPane setObject:page forKey:paneID];
    record.window = view.window;
    record.paneID = paneID;
    return YES;
}

void DPRecordVisiblePanePages(void) {
    for (id page in DPPages.keyEnumerator.allObjects) DPRecordPagePane(page);
}

static void DPForgetPage(id page) {
    if (!page) return;
    DPPageRecord *record = [DPPages objectForKey:page];
    DPClearPagePane(page, record);
    record.phase = DPPageLive;
    [DPPages removeObjectForKey:page];
}

id DPPageForPane(NSWindow *window, NSString *contentID) {
    if (!contentID) return nil;
    id local = window ? [[DPPanePages objectForKey:window] objectForKey:contentID] : nil;
    if (local && [DPPages objectForKey:local]) return local;
    id found = nil;
    for (NSWindow *other in DPPanePages.keyEnumerator.allObjects) {
        id candidate = [[DPPanePages objectForKey:other] objectForKey:contentID];
        if (!candidate || ![DPPages objectForKey:candidate] || candidate == found) continue;
        if (found) return nil;
        found = candidate;
    }
    return found;
}

static NSURL *DPTabURLOf(id tab) {
    NSString *text = [tab respondsToSelector:@selector(URL)] ? DPText(DPMsg(tab, @selector(URL))) : nil;
    return text.length ? [NSURL URLWithString:text] : nil;
}

static void DPEachScriptTab(void (^visit)(id tab)) {
    id windows = DPValueForKey(NSApp.delegate, @"appleScriptWindows");
    if (![windows isKindOfClass:NSArray.class]) return;
    for (id window in windows) {
        id rawProfiles = DPValueForKey(window, @"appleScriptProfiles");
        NSArray *profiles = [rawProfiles isKindOfClass:NSArray.class] ? rawProfiles : nil;
        for (id owner in profiles.count ? profiles : @[window]) {
            id tabs = DPValueForKey(owner, @"appleScriptTabs");
            if ([tabs isKindOfClass:NSArray.class]) for (id tab in tabs) visit(tab);
        }
    }
}

NSURL *DPScriptTabURL(NSWindow *window, NSString *tabID) {
    if (!tabID) return nil;
    id sw = DPScriptWindow(window);
    id tab = DPScriptTabIn(sw, tabID) ?: DPScriptTabInAnyProfile(sw, tabID);
    if (tab) return DPTabURLOf(tab);
    __block NSURL *found = nil;
    DPEachScriptTab(^(id candidate) { if (!found && [DPTabID(candidate) isEqual:tabID]) found = DPTabURLOf(candidate); });
    return found;
}

NSCountedSet<NSURL *> *DPScriptTabURLCounts(void) {
    NSCountedSet<NSURL *> *counts = [NSCountedSet set];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    DPEachScriptTab(^(id tab) {
        NSString *tid = DPTabID(tab);
        if (tid && [seen containsObject:tid]) return;
        if (tid) [seen addObject:tid];
        NSURL *url = DPTabURLOf(tab);
        if (url) [counts addObject:url];
    });
    return counts;
}

static BOOL DPIsAuxiliaryPage(id page) {
    if (!page || ![page respondsToSelector:@selector(nativeView)]) return NO;
    NSView *view = ((NSView *(*)(id, SEL))objc_msgSend)(page, @selector(nativeView));
    if (![view isKindOfClass:NSView.class]) return NO;
    if (DPIsKind(view.window, "_TtC5Popup19PlatformPopupWindow")) return YES;
    Class card = DPPeekCardClass();
    if (!card) return NO;
    for (NSView *up = view; up; up = up.superview)
        if ([up isKindOfClass:card]) return YES;
    return NO;
}

static id DPPageAt(NSURL *url, NSString *contentID) {
    id found = nil;
    for (id page in DPPages.keyEnumerator.allObjects) {
        if (DPIsNonTabPage(page)) {
            DPForgetPage(page);
            continue;
        }
        if (![DPValueForKey(page, @"url") isEqual:url]) continue;
        if (DPIsAuxiliaryPage(page)) continue;
        NSString *owner = [DPPages objectForKey:page].paneID;
        if (contentID && owner && ![owner isEqualToString:contentID]) continue;
        if (found) return nil;
        found = page;
    }
    return found;
}

// A tab with no page of its own would be taken for another tab's page at the same address.
id DPPageByURL(NSString *tabID, NSString *contentID, NSURL *url) {
    if (!url || !tabID) return nil;
    NSMutableSet<NSString *> *sharing = [NSMutableSet set];
    DPEachScriptTab(^(id tab) {
        if (![DPTabURLOf(tab) isEqual:url]) return;
        NSString *tid = DPTabID(tab);
        if (tid) [sharing addObject:tid];
    });
    return sharing.count == 1 && [sharing containsObject:tabID] ? DPPageAt(url, contentID) : nil;
}

BOOL DPPageIsDiscarded(id page) { return page && [DPPages objectForKey:page].phase == DPPageDiscarded; }

BOOL DPPageIsVisible(id page) {
    return page && [page respondsToSelector:@selector(visibility)]
        && ((NSInteger (*)(id, SEL))objc_msgSend)(page, @selector(visibility)) == DPPageVisible;
}

BOOL DPPageIsTracked(id page) { return page && [DPPages objectForKey:page] && !DPIsNonTabPage(page); }

void DPUnloadPage(id page, id before) {
    DPPageRecord *record = page ? [DPPages objectForKey:page] : nil;
    if (!record || record.phase == DPPageDiscarded) return;
    if (!before) {
        if (!DPPageIsVisible(page) && [page respondsToSelector:@selector(discard)]) {
            record.phase = DPPageLive;
            [page performSelector:@selector(discard)];
        }
        return;
    }
    record.phase = DPPageWaitingToHide;
    NSUInteger request = ++record.request;
    DPFocusTab(before);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (record.request == request && record.phase == DPPageWaitingToHide) record.phase = DPPageLive;
    });
}

static void DPPage_setVisibility(id self, SEL _cmd, NSInteger visibility) {
    if ([self respondsToSelector:@selector(visibility)] && [self respondsToSelector:@selector(discard)]) {
        if (DPIsNonTabPage(self)) DPForgetPage(self);
        else {
            if (![DPPages objectForKey:self]) [DPPages setObject:[DPPageRecord new] forKey:self];
            DPRecordPagePane(self);
        }
    }
    DPCallOriginal(DPPage_setVisibility, self, visibility);
    DPPageRecord *record = [DPPages objectForKey:self];
    if (!record) return;
    if (DPIsNonTabPage(self)) return DPForgetPage(self);
    BOOL recorded = DPRecordPagePane(self);
    if (visibility == DPPageVisible) {
        if (record.phase != DPPageWaitingToHide) record.phase = DPPageLive;
        if (!recorded && DPUnloadTab.on) {
            __weak id weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{ if (weakSelf) DPRecordPagePane(weakSelf); });
        }
    } else if (record.phase == DPPageWaitingToHide) {
        record.phase = DPPageWaitingToDiscard;
        NSUInteger request = record.request;
        __weak id weakSelf = self;
        // Chromium declines a discard requested right after the page is hidden.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (record.request != request || record.phase != DPPageWaitingToDiscard) return;
            record.phase = DPPageLive;
            id page = weakSelf;
            if (DPUnloadTab.on && page && [DPPages objectForKey:page] == record && !DPPageIsVisible(page) && !DPIsNonTabPage(page))
                [page performSelector:@selector(discard)];
        });
    }
}

// Discard can be declined (e.g. playing audio), so only the finalize callback marks it unloaded.
static void DPWebContent_finalizeDiscard(id self, SEL _cmd, id page, BOOL discarded) {
    DPCallOriginal(DPWebContent_finalizeDiscard, self, page, discarded);
    if (discarded && page) [[DPPages objectForKey:page] markDiscarded:page];
}

static void DPWebContent_didClose(id self, SEL _cmd, id page, id sessionID) {
    __attribute__((objc_precise_lifetime)) id closing = page;
    DPCallOriginal(DPWebContent_didClose, self, closing, sessionID);
    DPForgetPage(closing);
}

void DPInstallUnloadPages(void) {
    DPPages = [NSMapTable weakToStrongObjectsMapTable];
    DPPanePages = [NSMapTable weakToStrongObjectsMapTable];
    DPHook(DPDiaWebContents, @selector(setVisibility:), (IMP)DPPage_setVisibility);
    DPOnLaunch(^{
        DPHook(DPDiaWebContent, @selector(webContents:finalizeDiscardRequest:), (IMP)DPWebContent_finalizeDiscard);
        DPHook(DPDiaWebContent, @selector(webContents:didCloseWithSessionID:), (IMP)DPWebContent_didClose);
    });
}
