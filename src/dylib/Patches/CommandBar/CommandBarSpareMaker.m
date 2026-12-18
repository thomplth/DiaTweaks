#import "Patches/CommandBar/CommandBarOverlay.h"
#import "Patches/CommandBar/Tabs.h"
#import "Patches/CommandBar/HideTab.h"
#import "Patches/CommandBar/AutoPip.h"

extern DPPatch DPNewTabNextToCurrent, DPCommandBarSpare;

@interface DPSpareAttempt : NSObject
@property CFTimeInterval until;
@property(strong) NSSet<NSString *> *openBefore;
@end

@implementation DPSpareAttempt
@end

static NSMapTable<NSWindow *, DPSpareAttempt *> *DPSpareAttempts;
static BOOL DPWanted = YES;
static NSTimer *DPSpareTimer;
static BOOL DPAppResigned;

void DPWantSpare(void) { DPWanted = YES; }
void DPNotMakingSpare(void) { [DPSpareAttempts removeAllObjects]; }

static DPSpareAttempt *DPSpareAttemptIn(NSWindow *window) {
    DPSpareAttempt *attempt = window ? [DPSpareAttempts objectForKey:window] : nil;
    return attempt.until > CACurrentMediaTime() ? attempt : nil;
}

static BOOL DPMakingSpareIn(NSWindow *window) { return DPSpareAttemptIn(window) != nil; }

static BOOL DPMakingAnySpare(void) {
    CFTimeInterval now = CACurrentMediaTime();
    for (DPSpareAttempt *attempt in DPSpareAttempts.objectEnumerator)
        if (attempt.until > now) return YES;
    return NO;
}

static NSSet<NSString *> *DPTabsOpenIn(id scriptWindow) {
    NSMutableSet<NSString *> *open = [NSMutableSet set];
    id profiles = DPValueForKey(scriptWindow, @"appleScriptProfiles");
    for (id space in [profiles isKindOfClass:NSArray.class] ? [profiles arrayByAddingObject:scriptWindow] : @[ scriptWindow ])
        for (id tab in DPScriptTabs(space)) if (DPTabID(tab)) [open addObject:DPTabID(tab)];
    return open;
}

void DPDropUnwantedSpares(void) {
    for (NSWindow *window in NSApp.windows)
        if (DPSpareIn(window) && (!DPSparesOn() || DPHasStrip(window))) DPDropSpare(window);
}

// Never in full screen: the spare's tab switch exits it.
static void DPMakeSpare(void) {
    DPDropUnwantedSpares();
    if (!DPSparesOn()) return DPUpdateSpareTimer();
    NSWindow *window = NSApp.keyWindow;
    if (DPTesting || !NSApp.isActive || NSApp.modalWindow || !window || window.attachedSheet) return;
    if (CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateCombinedSessionState, kCGAnyInputEventType) < 2 || NSEvent.pressedMouseButtons) return;
    if ((window.styleMask & NSWindowStyleMaskFullScreen) || DPOpenTabSwitcher()) return;
    static CFTimeInterval lookedAt;
    DPCommandBarOverlay *spare = DPSpareIn(window);
    if (spare && CACurrentMediaTime() - lookedAt > 10) {
        lookedAt = CACurrentMediaTime();
        if (!DPScriptTab(window, DPTabID(spare.openedTab))) DPDropSpare(window);
    }
    BOOL anySpare = NO;
    for (NSWindow *other in NSApp.windows)
        if (DPSpareIn(other)) { anySpare = YES; break; }
    if (!DPWanted && !anySpare && !DPMakingAnySpare()) DPWanted = YES;
    if (!DPWanted) return;
    if (DPSpareIn(window) || DPGet(window, &DPOverlayKey) || !DPIsKind(window.firstResponder, "RenderWidgetHostViewCocoa")) return;
    if (DPHidingATab(window) || DPHasStrip(window) || DPVisiblePeek(window)) return;
    for (NSWindow *child in window.childWindows) if (child.visible) return;
    if (DPBlankPage(window)) return;
    id scriptWindow = DPScriptWindow(window);
    if (!scriptWindow) return;
    id frontTab = DPValueForKey(scriptWindow, @"activeTab");
    NSString *front = DPTabID(frontTab);
    if (!front || [DPSplits(window) containsObject:front] || [DPBlanks(window) containsObject:front]) return;
    if (![DPValueForKey(frontTab, @"URL") description].length) return;
    NSMenuItem *item = DPMenuItemTitled(NSApp.mainMenu, @"New Tab");
    if (!item.action) return;
    if (!DPSpareAttempts) DPSpareAttempts = [NSMapTable weakToStrongObjectsMapTable];
    DPSpareAttempt *attempt = [DPSpareAttempt new];
    // Dia can take a second or two to build the new tab's bar when it's busy, so wait for the tab rather than the clock.
    attempt.until = CACurrentMediaTime() + 5;
    attempt.openBefore = DPTabsOpenIn(scriptWindow);
    [DPSpareAttempts setObject:attempt forKey:window];
    DPWanted = NO;
    DPNoteFrontTab(window);
    DPExpectNewTab(window);
    __weak NSResponder *typing = window.firstResponder;
    // sendAction: bypasses menu/shortcut PiP hooks, so hold PiP explicitly.
    DPHoldAutoPip();
    if (![NSApp sendAction:item.action to:item.target from:item]) {
        [DPSpareAttempts removeObjectForKey:window];
        DPStopExpecting();
        return DPWantSpare();
    }
    for (int ms = 0; ms <= 300; ms += 300)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            NSView *view = (NSView *)typing, *now = (NSView *)window.firstResponder;
            BOOL typingElsewhere = [now isKindOfClass:NSTextView.class] && !now.isHiddenOrHasHiddenAncestor;
            if (view.window == window && now != view && !typingElsewhere && !DPGet(window, &DPOverlayKey) && !DPVisiblePeek(window)) [window makeFirstResponder:view];
        });
}

void DPParkIfSpare(DPCommandBarOverlay *overlay) {
    NSWindow *window = overlay.host;
    NSString *tabID = DPTabID(overlay.openedTab);
    DPSpareAttempt *attempt = DPSpareAttemptIn(window);
    if (!attempt || (tabID && [attempt.openBefore containsObject:tabID])) return;
    [DPSpareAttempts removeObjectForKey:window];
    overlay.hidden = YES;
    if (DPParkSpare(overlay)) return;
    DPCancelCommandBar(overlay);
    DPWantSpare();
}

BOOL DPSparesOn(void) { return DPHiding() && DPCommandBarSpare.on && !DPNewTabNextToCurrent.on; }

// DPMakeSpare does nothing while Dia isn't the active app, so the timer only runs while it is.
void DPUpdateSpareTimer(void) {
    if (DPSparesOn() && !DPAppResigned) {
        if (DPSpareTimer) return;
        DPSpareTimer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) { DPMakeSpare(); }];
        DPSpareTimer.tolerance = 0.5;
    } else {
        [DPSpareTimer invalidate];
        DPSpareTimer = nil;
    }
}

static void DPRefreshSpares(void) {
    DPDropUnwantedSpares();
    DPUpdateSpareTimer();
}

static NSInteger DPTabStepOf(id sender) {
    NSString *title = [sender isKindOfClass:NSMenuItem.class] ? [sender title] : nil;
    return [title isEqual:@"Next Tab"] ? 1 : [title isEqual:@"Previous Tab"] ? -1 : 0;
}

static void DPCycleAfterClose(NSWindow *window, NSString *tabID, NSMenuItem *item, id target, int tries) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (window != NSApp.keyWindow) return;
        if (tries && DPScriptTab(window, tabID)) return DPCycleAfterClose(window, tabID, item, target, tries - 1);
        [NSApp sendAction:item.action to:target from:item];
    });
}

static BOOL DPTabStep_sendAction(NSApplication *self, SEL _cmd, SEL action, id target, id sender) {
    if (!DPSparesOn() || ![sender isKindOfClass:NSMenuItem.class]) return DPCallOriginal(DPTabStep_sendAction, self, action, target, sender);
    NSMenuItem *item = sender;
    NSWindow *window = self.keyWindow;
    if ([item.title hasPrefix:@"Tab Switcher ("] && DPSpareIn(window)) {
        NSString *tabID = DPTabID(DPSpareIn(window).openedTab);
        DPDropSpare(window);
        DPCycleAfterClose(window, tabID, item, target, 9);
        return YES;
    }
    NSInteger step = DPTabStepOf(sender);
    if (step && DPSkipSpare(window, step)) return YES;
    return DPCallOriginal(DPTabStep_sendAction, self, action, target, sender);
}

static void DPInstallSpares(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:DPPatchesDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DPRefreshSpares(); }];
    [NSNotificationCenter.defaultCenter addObserverForName:NSMenuWillSendActionNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        if (DPSparesOn()) DPNoteTabStep(NSApp.keyWindow, DPTabStepOf(note.userInfo[@"MenuItem"]));
    }];
    DPHookClass(NSApplication.class, @selector(sendAction:to:from:), (IMP)DPTabStep_sendAction);
    for (NSNotificationName name in @[NSApplicationDidBecomeActiveNotification, NSApplicationDidResignActiveNotification])
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            DPAppResigned = [note.name isEqualToString:NSApplicationDidResignActiveNotification];
            DPUpdateSpareTimer();
        }];
    DPOnLaunch(^{
        DPAppResigned = !NSApp.isActive;
        DPUpdateSpareTimer();
        DPCloseLeftBarTabs();
    });
}

static void DPApplySpares(DPPatch *patch) { DPRefreshSpares(); }

static NSString *DPVerifySpares(DPPatch *patch) {
    for (NSWindow *window in NSApp.windows)
        if (DPSpareIn(window) && !DPSparesOn()) return @"a spare is still kept with the option off";
    return nil;
}

DP_PATCH(DPCommandBarSpare) {
    .key = @"commandBarSpare",
    .experimental = YES,
    .order = 89,
    .title = @"Open the Bar Instantly",
    .detail = @"Keep a new tab ready, hidden, so the command bar opens at once instead of waiting for Dia to make one. Needs tabs in the sidebar, and isn’t used with Open New Tabs Next to Current.",
    .symbol = @"bolt.fill",
    .tint = @"systemOrangeColor",
    .requires = @"commandBarHideTab",
    .section = @"Behavior",
    .classes = DPClasses(DPDiaNewTabPage, DPDiaTabListCollection, DPDiaTabListLayout),
    .install = DPInstallSpares,
    .apply = DPApplySpares,
    .verify = DPVerifySpares,
};
