#import "Patches/PeekPreload/PeekPreload.h"
#import "Patches/PeekAnimation/PeekAnimation.h"
#import <objc/message.h>

// Legacy DPPeek warms hovered links itself, so only one of the two runs at a time.
static BOOL DPPeekPreloadIsOn(void) { return DPPeekPreload.on && !DPPeek.on; }

static BOOL DPPeekHostKnown(void) {
    static BOOL known;
    if (!known) known = DPPeekKnowsHost();
    return known;
}

// Dia keeps a host per window and hides it between Peeks, so only a mounted host that's expanding or open means a Peek is up.
static BOOL DPPeekHostIsOpen(NSView *host, NSWindow *window) {
    if (host.window != window || host.isHiddenOrHasHiddenAncestor) return NO;
    DPPeekHostInfo info;
    return DPPeekHostKnown() && DPPeekReadHost(host, &info) ? info.expanded || info.animating : YES;
}

static BOOL DPPeekHasVisibleNativeHost(NSWindow *window) {
    if (!window) return NO;
    for (NSView *host in DPFindAllViews(DPPeekHostViewName()))
        if (DPPeekHostIsOpen(host, window)) return YES;
    return NO;
}

static NSWindow *DPPreloadWindowFor(id webContents) {
    SEL nativeView = @selector(nativeView);
    id view = [webContents respondsToSelector:nativeView] ? ((id (*)(id, SEL))objc_msgSend)(webContents, nativeView) : nil;
    NSView *native = [view isKindOfClass:NSView.class] ? view : nil;
    return native.window ?: NSApp.keyWindow;
}

static void DPPreload_didCreate(id self, SEL _cmd, id webContents, id newWebContent, NSURL *url, NSInteger disposition) {
    if (!DPPeekPreloadIsOn() || DPPeekGiving || disposition != DPPeekDisposition)
        return (void)DPCallOriginal(DPPreload_didCreate, self, webContents, newWebContent, url, disposition);
    NSWindow *window = DPPreloadWindowFor(webContents);
    // Taking the warm page drops it when the link, or the tab it was warmed for, isn't the one clicked.
    id warm = DPPeekTakeWarmForSource(window, webContents, url);
    if (warm && warm != newWebContent) {
        DPPeekTrackPage(warm);
        DPCallOriginal(DPPreload_didCreate, self, webContents, warm, url, disposition);
        DPPeekDiscardPage(newWebContent, nil);
        return;
    }
    DPCallOriginal(DPPreload_didCreate, self, webContents, newWebContent, url, disposition);
    // Nothing warm matched, so don't leave a stale renderer loading behind the Peek that just opened.
    if (window) DPPeekCoolIn(window);
}

// A warm page is only worth holding until a Peek covers the page it was warmed for.
static void DPPeekHostShown(NSView *host, NSWindow *window) {
    if (DPPeekPreloadIsOn() && window && !host.isHiddenOrHasHiddenAncestor) DPPeekCoolIn(window);
}

static void DPPreloadHost_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPreloadHost_viewDidMoveToWindow, self);
    DPPeekHostShown(self, self.window);
}

static void DPPreloadHost_setHidden(NSView *self, SEL _cmd, BOOL hidden) {
    DPCallOriginal(DPPreloadHost_setHidden, self, hidden);
    if (!hidden) DPPeekHostShown(self, self.window);
}

// Dia's delegate is a Swift class that may not exist yet at install, so this runs again at launch; hooking twice is a no-op.
static void DPPeekPreloadHookDelegate(void) {
    DPHook(DPDiaWebContent, @selector(webContents:didCreateNewWebContent:targetURL:disposition:), (IMP)DPPreload_didCreate);
}

static void DPInstallPeekPreload(void) {
    if (!objc_getClass(DPPeekHostViewName()) || !objc_getClass(DPPeekViewControllerName()) || !DPPeekKnowsHost()) {
        DPPeekPreload.unavailable = YES;
        DPPeekPreload.on = NO;
        return (void)NSLog(@"DiaPatches: Preload Peek on Hover doesn't know this Dia's Peek, so it stays off");
    }
    // The warm page's top band colour and the handoff to Dia's pane come from Peek's own page hooks.
    DPPeekInstallPages();
    DPPeekRegisterNativePreload(DPPeekPreloadIsOn, DPPeekHasVisibleNativeHost);
    DPHook(DPPeekHostViewName(), @selector(viewDidMoveToWindow), (IMP)DPPreloadHost_viewDidMoveToWindow);
    DPHook(DPPeekHostViewName(), @selector(setHidden:), (IMP)DPPreloadHost_setHidden);
    if (objc_getClass(DPDiaWebContent)) DPPeekPreloadHookDelegate();
    DPOnLaunch(^{ DPPeekPreloadHookDelegate(); });
    DPPeekSyncHoverMonitor();
}

static void DPApplyPeekPreload(DPPatch *patch) {
    DPPeekSyncHoverMonitor();
    if (!patch->on && !DPPeek.on) DPPeekCool();
}

static NSString *DPVerifyPeekPreload(DPPatch *patch) {
    Class delegate = objc_getClass(DPDiaWebContent);
    if (delegate && !DPIsHooked(delegate, @selector(webContents:didCreateNewWebContent:targetURL:disposition:), (IMP)DPPreload_didCreate))
        return @"Peek's new page never gets the warmed one";
    Class host = objc_getClass(DPPeekHostViewName());
    if (host && !DPIsHooked(host, @selector(viewDidMoveToWindow), (IMP)DPPreloadHost_viewDidMoveToWindow))
        return @"a Peek opening doesn't drop its warmed page";
    if (host && !DPIsHooked(host, @selector(setHidden:), (IMP)DPPreloadHost_setHidden)) return @"a Peek showing doesn't drop its warmed page";
    if (!patch->on && !DPPeek.on && DPPeekHasWarm()) return @"a warmed page is still loading in the background";
    return nil;
}

DP_PATCH(DPPeekPreload) {
    .key = @"peekPreload",
    .order = 107,
    .title = @"Preload Peek on Hover",
    .detail = @"Start loading a hovered link in the background when you hold Shift for 0.2 seconds so Dia’s built-in Peek opens with the page ready.",
    .symbol = @"bolt.fill",
    .tint = @"systemMintColor",
    .section = @"Links",
    .classes = DPClasses(DPDiaPeekHostView, DPDiaPeekViewController),
    .installLate = YES,
    .install = DPInstallPeekPreload,
    .apply = DPApplyPeekPreload,
    .verify = DPVerifyPeekPreload,
    .hint = @"Works with Dia’s built-in Peek in Dia 1.59 Early Birds and later. Keep Shift-click Peek turned on in Dia → Settings → Tabs.",
};
