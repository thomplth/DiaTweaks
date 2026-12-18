#import "Patches/NativePeek/NativePeek.h"
#import "Patches/PeekAnimation/PeekAnimation.h"
#import "Patches/PeekChat/PeekChat.h"
#import <objc/message.h>
#import <pthread.h>

static char DPPeekChatSessionKey;
static NSMapTable<NSView *, id> *DPPeekChatSessions;
static NSMapTable *DPPeekChatOrigins;

static id DPPeekChatNativeView(id page) {
    SEL sel = @selector(nativeView);
    return [page respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(page, sel) : nil;
}

// A link opened inside a Peek makes the next page in the chain, but the tab the user is on is still the one at its root.
static id DPPeekChatRootOrigin(id page) {
    id origin = page;
    for (int hop = 0; origin && hop < 8; hop++) {
        id up = [DPPeekChatOrigins objectForKey:origin];
        if (!up || up == origin) break;
        origin = up;
    }
    return origin;
}

typedef NS_ENUM(NSUInteger, DPNativePeekChatPhase) { DPChatUnshown, DPChatOpening, DPChatOpen, DPChatClosing };

// One of these per mounted Peek host: the page inside it, the tab that opened it, and the bridge that re-notifies that tab.
@interface DPNativePeekChatSession : NSObject <DPPeekChatSession>
@property (nonatomic, weak) NSView *host;
@property (nonatomic, strong) id page;
@property (nonatomic, weak) id source;
@property (nonatomic, weak) NSWindow *window;
@property (nonatomic, strong) id chatBridge;
@property (nonatomic, weak) id bridgedPage, bridgedSource;
@property (nonatomic) DPNativePeekChatPhase phase;
- (void)updatePhase;
- (BOOL)resolve;
- (void)attach;
- (void)detach;
- (void)detachQuiet;
@end

@implementation DPNativePeekChatSession

- (BOOL)isHiddenOrHasHiddenAncestor { return !self.host || self.host.isHiddenOrHasHiddenAncestor; }

- (void)updatePhase {
    DPPeekHostInfo info;
    if (self.phase == DPChatUnshown) self.phase = DPChatOpening;
    if (!DPPeekReadHost(self.host, &info)) return;
    if (info.expanded) self.phase = DPChatOpen;
    else if (self.phase == DPChatOpen && !info.animating) self.phase = DPChatClosing;
}

- (BOOL)closing {
    NSView *host = self.host;
    if (!DPPeekChat.on || !host || !host.window || host.isHiddenOrHasHiddenAncestor || DPPeekDismissing(host)) return YES;
    [self updatePhase];
    return self.phase == DPChatClosing;
}

- (BOOL)resolve {
    NSView *host = self.host;
    if (!host) return NO;
    if (self.page && ![(NSView *)DPPeekChatNativeView(self.page) isDescendantOf:host]) {
        self.page = nil;
        self.source = nil;
    }
    if (!self.page) self.page = DPPeekWebContentsUnder(host);
    if (self.page && !self.source)
        self.source = DPPeekChatRootOrigin([DPPeekChatOrigins objectForKey:self.page]) ?: DPPeekSourceWebContentsIn(host.window, host);
    self.window = host.window;
    return self.page != nil;
}

- (void)attach {
    self.bridgedPage = self.page;
    self.bridgedSource = self.source;
    DPPeekChatAttach(self);
    if (!self.chatBridge) self.bridgedPage = self.bridgedSource = nil;
}

- (void)detach {
    self.bridgedPage = self.bridgedSource = nil;
    DPPeekChatDetach(self);
}

- (void)detachQuiet {
    self.bridgedPage = self.bridgedSource = nil;
    DPPeekChatDetachQuiet(self);
}

@end

static DPNativePeekChatSession *DPPeekChatSessionOf(NSView *host) { return host ? DPGet(host, &DPPeekChatSessionKey) : nil; }

static DPNativePeekChatSession *DPPeekChatMakeSession(NSView *host) {
    DPNativePeekChatSession *session = [DPNativePeekChatSession new];
    session.host = host;
    DPSet(host, &DPPeekChatSessionKey, session);
    if (!DPPeekChatSessions) DPPeekChatSessions = [NSMapTable weakToStrongObjectsMapTable];
    [DPPeekChatSessions setObject:session forKey:host];
    return session;
}

static void DPPeekChatSyncHost(NSView *host) {
    if (!host) return;
    DPNativePeekChatSession *session = DPPeekChatSessionOf(host);
    if (!DPPeekChat.on || !host.window || host.isHiddenOrHasHiddenAncestor || DPPeekDismissing(host)) return (void)[session detach];
    if (!session) session = DPPeekChatMakeSession(host);
    [session resolve];
    if (session.closing) return (void)[session detach];
    if (!session.source || session.page == session.source) {
        BOOL held = session.chatBridge != nil;
        [session detachQuiet];
        if (held) DPPeekChatSyncWindow(host.window);
        return;
    }
    if (session.chatBridge && session.bridgedPage == session.page && session.bridgedSource == session.source) return;
    [session attach];
    DPPeekChatSyncWindow(host.window);
}

// Dia fills a host it is bringing back after laying it out empty, without asking for another layout.
static BOOL DPPeekChatSyncScheduled;

static void DPPeekChatScheduleSync(void) {
    if (DPPeekChatSyncScheduled) return;
    DPPeekChatSyncScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        DPPeekChatSyncScheduled = NO;
        if (!DPPeekChat.on) return;
        for (NSView *host in DPFindAllViews(DPPeekHostViewName())) DPPeekChatSyncHost(host);
        DPPeekChatSyncAll();
    });
}

static NSView *DPPeekChatEnclosingHost(NSView *view) {
    for (NSView *each = view; each; each = each.superview)
        if (DPIsKind(each, DPPeekHostViewName())) return each;
    return nil;
}

static void DPPeekHost_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPeekHost_viewDidMoveToWindow, self);
    if (!DPPeekChat.on) return;
    if (!self.window) {
        DPNativePeekChatSession *session = DPPeekChatSessionOf(self);
        session.phase = DPChatUnshown;
        return [session detach];
    }
    DPPeekChatSyncHost(self);
    if (!DPPeekChatSessionOf(self).chatBridge) DPPeekChatScheduleSync();
}

static void DPPeekHost_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPeekHost_layout, self);
    if (!DPPeekChat.on) return;
    DPNativePeekChatSession *session = DPPeekChatSessionOf(self);
    if (!session.chatBridge || !session.source || ![(NSView *)DPPeekChatNativeView(session.page) isDescendantOf:self] ||
        session.bridgedPage != session.page || session.bridgedSource != session.source)
        return DPPeekChatSyncHost(self);
    if (!self.isHiddenOrHasHiddenAncestor && session.closing) [session detach];
}

static void DPPeekHost_setHidden(NSView *self, SEL _cmd, BOOL hidden) {
    DPNativePeekChatSession *session = DPPeekChatSessionOf(self);
    // Detach before the hide, while the tab behind is still what Dia shows, so the composer chip switches back at once.
    if (hidden) {
        if (session.chatBridge) [session detach];
        session.phase = DPChatUnshown;
    }
    DPCallOriginal(DPPeekHost_setHidden, self, hidden);
    if (DPPeekChat.on && !hidden) {
        DPPeekChatSyncHost(self);
        DPPeekChatScheduleSync();
    }
}

static void DPPeekChatPane_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPeekChatPane_viewDidMoveToWindow, self);
    if (!DPPeekChat.on || !self.window) return;
    NSView *host = DPPeekChatEnclosingHost(self);
    if (host) DPPeekChatSyncHost(host);
    DPPeekChatScheduleSync();
}

static void DPPeekChatPage_attach(id self, SEL _cmd, NSView *paneHost) {
    DPCallOriginal(DPPeekChatPage_attach, self, paneHost);
    if (!DPPeekChat.on) return;
    NSView *host = DPPeekChatEnclosingHost(paneHost);
    if (host) {
        DPNativePeekChatSession *session = DPPeekChatSessionOf(host);
        // Dia may mount the next page before it tears the old one down, and resolve would keep whichever is still there.
        if (session && session.page != self && [(NSView *)DPPeekChatNativeView(self) isDescendantOf:host]) {
            session.page = self;
            session.source = nil;
        }
        DPPeekChatSyncHost(host);
    }
    DPPeekChatScheduleSync();
}

static void DPPeekHost_removeFromSuperview(NSView *self, SEL _cmd) {
    DPNativePeekChatSession *session = DPPeekChatSessionOf(self);
    if (session) {
        if (session.chatBridge) [session detach];
        DPSet(self, &DPPeekChatSessionKey, nil);
        [DPPeekChatSessions removeObjectForKey:self];
    }
    DPCallOriginal(DPPeekHost_removeFromSuperview, self);
}

static BOOL DPPeekChatIsChatTitle(NSString *title) {
    if (![title isKindOfClass:NSString.class] || [title hasPrefix:@"Chat with Support"]) return NO;
    static NSSet<NSString *> *titles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        titles = [NSSet setWithArray:@[ @"Chat…", @"Chat", @"Toggle Chat", @"Show Chat", @"Hide Chat",
                                        @"New Chat", @"Focus Chat", @"Send Chat Prompt Now" ]];
    });
    if ([titles containsObject:title]) return YES;
    NSStringCompareOptions prefix = NSCaseInsensitiveSearch | NSAnchoredSearch;
    return [title rangeOfString:@"chat with " options:prefix].location != NSNotFound
        || [title rangeOfString:@"ask dia" options:prefix].location != NSNotFound;
}

static NSMenuItem *DPPeekChatMenuItem(NSMenu *menu, NSEvent *event, BOOL inExtensions, BOOL *fromExtensions) {
    for (NSMenuItem *item in menu.itemArray) {
        if (DPPeekIsShortcut(event, item)) {
            if (fromExtensions) *fromExtensions = inExtensions;
            return item;
        }
        if (!item.submenu) continue;
        NSMenuItem *found = DPPeekChatMenuItem(item.submenu, event, inExtensions || [item.title isEqualToString:@"Extensions"], fromExtensions);
        if (found) return found;
    }
    return nil;
}

static NSView *DPPeekChatFindButton(NSView *root, NSView *host) {
    return DPFindView(root, ^BOOL(NSView *view) {
        return !view.isHiddenOrHasHiddenAncestor && view.alphaValue > 0.05 && DPIsChatButton(view) && ![view isDescendantOf:host];
    });
}

// The host sits beside the split panes, so the pane that opened the Peek is found from its tab's own view.
static NSView *DPPeekChatSourcePane(NSView *host) {
    NSView *pane = nil;
    NSView *source = DPPeekChatNativeView(DPPeekChatSessionOf(host).source);
    for (NSView *view = [source isKindOfClass:NSView.class] ? source.superview : nil; view; view = view.superview) {
        if (DPIsKind(view, DPDiaSplitPane)) return view;
        if (!pane && DPIsKind(view, DPDiaContentPane)) pane = view;
    }
    return pane;
}

// Peek covers the toolbar, so the Chat button it hides can only be pressed from the window around it.
static BOOL DPPeekChatPressButton(NSView *host) {
    NSWindow *window = host.window;
    if (!window) return NO;
    NSView *button = DPPeekChatFindButton(DPPeekChatSourcePane(host), host) ?: DPPeekChatFindButton(window.contentView, host);
    if (!button) return NO;
    if ([button isKindOfClass:NSControl.class] && ((NSControl *)button).action &&
        [NSApp sendAction:((NSControl *)button).action to:((NSControl *)button).target from:button]) return YES;
    return [button accessibilityPerformPress];
}

static BOOL DPPeekHost_performKeyEquivalent(NSView *self, SEL _cmd, NSEvent *event) {
    BOOL handled = DPCallOriginal(DPPeekHost_performKeyEquivalent, self, event);
    DPNativePeekChatSession *session = DPPeekChatSessionOf(self);
    if (handled || !DPPeekChat.on || !session.chatBridge || self.isHiddenOrHasHiddenAncestor) return handled;
    NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask &
                               ~(NSEventModifierFlagCapsLock | NSEventModifierFlagNumericPad | NSEventModifierFlagFunction);
    if (!(mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))) return handled;
    BOOL inExtensions = NO;
    NSMenuItem *item = DPPeekChatMenuItem(NSApp.mainMenu, event, NO, &inExtensions);
    if (item) {
        BOOL chat = DPPeekChatIsChatTitle(item.title);
        if ((!chat && !inExtensions) || item.hidden) return handled;
        if ([NSApp.mainMenu performKeyEquivalent:event]) return YES;
        return chat && DPPeekChatPressButton(self);
    }
    return mods == NSEventModifierFlagCommand && DPEventIsKey(event, @"e") && DPPeekChatPressButton(self);
}

static id<DPPeekChatSession> DPPeekChatAttachedIn(NSWindow *window) {
    for (NSView *host in DPPeekChatSessions.keyEnumerator) {
        DPNativePeekChatSession *session = [DPPeekChatSessions objectForKey:host];
        if (session.chatBridge && session.window == window && !session.closing && !session.isHiddenOrHasHiddenAncestor) return session;
    }
    return nil;
}

static id<DPPeekChatSession> DPPeekChatAttachedFor(id webContents) {
    for (NSView *host in DPPeekChatSessions.keyEnumerator) {
        DPNativePeekChatSession *session = [DPPeekChatSessions objectForKey:host];
        if (session.chatBridge && session.source == webContents) return session;
    }
    return nil;
}

static BOOL DPPeekChatIsOn(void) { return DPPeekChat.on; }

// The Peek's own web content is made for disposition 11 before it is mounted, so this is the only place its tab is still known.
static void DPWebContent_didCreate(id self, SEL _cmd, id webContents, id newWebContent, NSURL *url, NSInteger disposition) {
    DPCallOriginal(DPWebContent_didCreate, self, webContents, newWebContent, url, disposition);
    if (!DPPeekChat.on || disposition != DPPeekDisposition || !webContents || !newWebContent || webContents == newWebContent) return;
    DPPeekTrackPage(webContents);
    DPPeekTrackPage(newWebContent);
    if (!DPPeekChatOrigins) DPPeekChatOrigins = [NSMapTable weakToWeakObjectsMapTable];
    id origin = DPPeekChatRootOrigin(webContents);
    if (!origin || origin == newWebContent) return;
    [DPPeekChatOrigins setObject:origin forKey:newWebContent];
    for (NSView *host in DPPeekChatSessions.keyEnumerator.allObjects) {
        DPNativePeekChatSession *session = [DPPeekChatSessions objectForKey:host];
        if (session.page != newWebContent || session.source == origin) continue;
        if (session.chatBridge) [session detachQuiet];
        session.source = origin;
        if (!session.closing) [session attach];
    }
    DPPeekChatSyncAll();
}

// The tab can also be gone already, which zeroes its weak source and leaves a bridge with nothing to re-notify.
static void DPPeekChatForgetSource(id closed) {
    BOOL touched = NO;
    for (NSView *host in DPPeekChatSessions.keyEnumerator.allObjects) {
        DPNativePeekChatSession *session = [DPPeekChatSessions objectForKey:host];
        if (!((closed && session.source == closed) || (session.chatBridge && !session.source))) continue;
        [session detachQuiet];
        session.source = nil;
        touched = YES;
    }
    if (touched) DPPeekChatSyncAll();
}

// Dia closes pages from any thread, but the sessions and the chips they restore are AppKit state.
static void DPWebContents_close(id self, SEL _cmd) {
    if (DPPeekChat.on) {
        if (pthread_main_np()) DPPeekChatForgetSource(self);
        else {
            __weak id weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{ if (DPPeekChat.on) DPPeekChatForgetSource(weakSelf); });
        }
    }
    DPCallOriginal(DPWebContents_close, self);
}

static void DPPeekChatDetachAll(void) {
    for (NSView *host in DPPeekChatSessions.keyEnumerator.allObjects) {
        DPNativePeekChatSession *session = [DPPeekChatSessions objectForKey:host];
        if (session.chatBridge) [session detach];
        DPSet(host, &DPPeekChatSessionKey, nil);
        [DPPeekChatSessions removeObjectForKey:host];
    }
}

// Dia's delegate is a Swift class that may not exist yet at install, so this runs again at launch; hooking twice is a no-op.
static void DPPeekChatHookPages(void) {
    DPHook(DPDiaWebContent, @selector(webContents:didCreateNewWebContent:targetURL:disposition:), (IMP)DPWebContent_didCreate);
    DPHook(DPDiaWebContents, @selector(close), (IMP)DPWebContents_close);
    if (objc_getClass(DPDiaContentPane)) DPHook(DPDiaContentPane, @selector(viewDidMoveToWindow), (IMP)DPPeekChatPane_viewDidMoveToWindow);
    Class page = objc_getClass(DPDiaWebContents);
    if (page && class_getInstanceMethod(page, @selector(attachToPaneHostView:)))
        DPHook(DPDiaWebContents, @selector(attachToPaneHostView:), (IMP)DPPeekChatPage_attach);
}

static void DPInstallPeekChat(void) {
    if (!objc_getClass(DPPeekHostViewName()) || !objc_getClass(DPPeekViewControllerName()) || !DPPeekKnowsHost()) {
        DPPeekChat.unavailable = YES;
        DPPeekChat.on = NO;
        return (void)NSLog(@"DiaPatches: AI Side Chat in Peek doesn't know this Dia's Peek, so it stays off");
    }
    DPNativePeekInstall();
    DPPeekInstallChatContext();
    DPHook(DPPeekHostViewName(), @selector(viewDidMoveToWindow), (IMP)DPPeekHost_viewDidMoveToWindow);
    DPHook(DPPeekHostViewName(), @selector(layout), (IMP)DPPeekHost_layout);
    DPHook(DPPeekHostViewName(), @selector(setHidden:), (IMP)DPPeekHost_setHidden);
    DPHook(DPPeekHostViewName(), @selector(removeFromSuperview), (IMP)DPPeekHost_removeFromSuperview);
    DPHook(DPPeekHostViewName(), @selector(performKeyEquivalent:), (IMP)DPPeekHost_performKeyEquivalent);
    DPPeekRegisterChatProvider(DPPeekChatIsOn, DPPeekChatAttachedIn, DPPeekChatAttachedFor);
    if (objc_getClass(DPDiaContentPane)) DPHook(DPDiaContentPane, @selector(viewDidMoveToWindow), (IMP)DPPeekChatPane_viewDidMoveToWindow);
    if (objc_getClass(DPDiaWebContent) && objc_getClass(DPDiaWebContents)) DPPeekChatHookPages();
    if (DPPeekChat.on) DPPeekEnableChatContext();
    DPOnLaunch(^{
        DPPeekChatHookPages();
        if (DPPeekChat.on) DPPeekEnableChatContext();
    });
}

static void DPApplyPeekChat(DPPatch *patch) {
    if (patch->on) {
        DPPeekEnableChatContext();
        for (NSView *host in DPFindAllViews(DPPeekHostViewName())) DPPeekChatSyncHost(host);
        DPPeekChatSyncAll();
        return;
    }
    DPPeekChatDetachAll();
    DPPeekChatSyncAll();
}

static NSString *DPVerifyPeekChat(DPPatch *patch) {
    Class host = objc_getClass(DPPeekHostViewName());
    if (!host) return patch->on ? @"AI Side Chat can't find Dia's Peek" : nil;
    if (!DPIsHooked(host, @selector(layout), (IMP)DPPeekHost_layout)) return @"AI Side Chat doesn't follow Dia's Peek as it opens";
    if (!DPIsHooked(host, @selector(viewDidMoveToWindow), (IMP)DPPeekHost_viewDidMoveToWindow)) return @"AI Side Chat misses Dia's Peek when it is first shown";
    if (!DPIsHooked(host, @selector(setHidden:), (IMP)DPPeekHost_setHidden)) return @"AI Side Chat doesn't let go when Dia hides Peek";
    if (!DPIsHooked(host, @selector(removeFromSuperview), (IMP)DPPeekHost_removeFromSuperview)) return @"AI Side Chat doesn't let go when Dia closes Peek";
    if (!DPIsHooked(host, @selector(performKeyEquivalent:), (IMP)DPPeekHost_performKeyEquivalent)) return @"⌘E doesn't reach Chat from inside Peek";
    Class pane = objc_getClass(DPDiaContentPane);
    if (pane && !DPIsHooked(pane, @selector(viewDidMoveToWindow), (IMP)DPPeekChatPane_viewDidMoveToWindow))
        return @"AI Side Chat misses a Peek page that comes back to its tab";
    Class page = objc_getClass(DPDiaWebContents);
    if (page && class_getInstanceMethod(page, @selector(attachToPaneHostView:)) &&
        !DPIsHooked(page, @selector(attachToPaneHostView:), (IMP)DPPeekChatPage_attach))
        return @"AI Side Chat misses a Peek page mounted after its host laid out";
    if (patch->on) return DPPeekChatContextProblem();
    for (NSView *view in DPPeekChatSessions.keyEnumerator.allObjects)
        if (((DPNativePeekChatSession *)[DPPeekChatSessions objectForKey:view]).chatBridge)
            return @"AI Side Chat still follows Dia's Peek after being turned off";
    return nil;
}

DP_PATCH(DPPeekChat) {
    .key = @"peekChat",
    .order = 106,
    .title = @"AI Side Chat in Peek",
    .detail = @"Point Ask Dia and AI Side Chat at the page open in Dia’s built-in Peek instead of the tab behind it, updating the composer chip and restoring your tab when Peek closes.",
    .symbol = @"bubble.left.and.bubble.right.fill",
    .tint = @"systemMintColor",
    .section = @"Links",
    .classes = DPClasses(DPDiaPeekHostView, DPDiaPeekViewController),
    .install = DPInstallPeekChat,
    .apply = DPApplyPeekChat,
    .verify = DPVerifyPeekChat,
    .hint = @"Works with Dia’s built-in Peek in Dia 1.59 Early Birds and later. Keep Shift-click Peek turned on in Dia → Settings → Tabs.",
};
