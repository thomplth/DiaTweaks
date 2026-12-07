#import "Patches/Peek/Peek.h"
#import "Commands/GroupTabs/GroupTabs.h"
#import "Patches/CommandBar/Tabs.h"
#import "Patches/HideToolbar/HideToolbar.h"
#import <objc/message.h>

static NSURL *DPPeekHovered;
static __weak id DPPeekHoveredPage, DPPeekHoveredDelegate;
static NSUInteger DPPeekLookAheadTurn;

// Pages.m owns these; the fallbacks keep a harness that links this file alone building.
__attribute__((weak)) void DPPeekTrackPage(id page) {}
__attribute__((weak)) void DPPeekCoolIn(NSWindow *window) {}
__attribute__((weak)) BOOL DPPeekNativePreloadOn(void) { return NO; }

static BOOL DPPeekHoverOn(void) { return DPPeek.on || DPPeekNativePreloadOn(); }

static NSEventModifierFlags DPPeekModifiers(void) {
    return NSEvent.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask &
           ~(NSEventModifierFlagCapsLock | NSEventModifierFlagNumericPad | NSEventModifierFlagFunction);
}

static BOOL DPPeekWanted(NSInteger disposition) {
    if (!DPPeek.on || DPPeekGiving) return NO;
    BOOL elsewhere = disposition == DPForegroundTab || disposition == DPBackgroundTab || disposition == DPPopup || disposition == DPNewWindow;
    return elsewhere && DPPeekModifiers() == NSEventModifierFlagShift;
}

static void DPPeekOpenLater(id delegate, id source, NSURL *url) {
    DPPeekLookAheadTurn++;
    NSWindow *window = NSApp.keyWindow;
    NSString *originTabID = DPActiveTabID(window);
    NSPoint origin = NSEvent.mouseLocation;
    __weak NSWindow *weakWindow = window;
    __weak id weakDelegate = delegate, weakSource = source;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSWindow *win = weakWindow;
        id del = weakDelegate, src = weakSource;
        if (win && src) DPPeekOpen(win, originTabID, url, origin, del, src);
    });
}

static void DPWebContent_didCreate(id self, SEL _cmd, id webContents, id newWebContent, NSURL *url, NSInteger disposition) {
    DPPeekTrackPage(webContents);
    DPPeekTrackPage(newWebContent);
    if (!DPPeekWanted(disposition) || !(DPPeekShows(webContents) || (DPIsWebURL(url) && DPPeekCanOpen(webContents))))
        return (void)DPCallOriginal(DPWebContent_didCreate, self, webContents, newWebContent, url, disposition);
    DPCallOriginal(DPWebContent_didCreate, self, webContents, newWebContent, url, (NSInteger)DPIgnoreAction);
    if (DPPeekShows(webContents)) return DPPeekLoad(webContents, url);
    DPPeekOpenLater(self, webContents, url);
}

static BOOL DPPeekLeavesPinnedRow(id webContents, id action, NSInteger disposition, NSInteger policy) {
    BOOL stays = disposition == DPCurrentTab || disposition == DPForegroundTab;
    NSInteger type = [DPValueForKey(action, @"navigationType") integerValue];
    // navigationType 0 is a link activation; 4 is how Dia reports target=_blank clicks.
    BOOL clicked = type == 0 || (type == 4 && disposition == DPForegroundTab);
    if (DPPeekModifiers() || !stays || !clicked || (policy != DPCurrentTab && policy != DPForegroundTab)) return NO;
    NSString *from = DPDomainKey([DPValueForKey(webContents, @"url") absoluteString]), *to = DPDomainKey([DPValueForKey(action, @"url") absoluteString]);
    if (!from || !to || [DPRegistrableDomain(from) isEqual:DPRegistrableDomain(to)]) return NO;
    return !DPPeekShows(webContents) && DPPageInPinnedRow(NSApp.keyWindow, webContents);
}

static NSInteger DPWebContent_decidePolicy(id self, SEL _cmd, id webContents, id action);

// Chromium is still deciding the navigation, so Dia gets the page once it has let go of it.
static void DPPeekOpenInDiaLater(id delegate, id source, NSURL *url) {
    __weak id weakDelegate = delegate, weakSource = source;
    dispatch_async(dispatch_get_main_queue(), ^{ DPPeekOpenInDia(weakDelegate, weakSource, url); });
}

// A link that leaves a pinned tab's site: Dia's answer, then the same question as if the link stayed in the tab.
static BOOL DPPeekPinnedLeaves(id self, SEL _cmd, id webContents, id action, NSInteger disposition, NSInteger policy) {
    BOOL leaves = DPPeekLeavesPinnedRow(webContents, action, disposition, policy);
    if (!leaves && policy == DPForegroundTab) {
        // Ask Dia as if the link stayed in the tab: only an icon-only pinned tab turns that into a new tab.
        leaves = disposition == DPCurrentTab;
        if (disposition == DPForegroundTab && !(NSEvent.modifierFlags & NSEventModifierFlagCommand))
            leaves = DPCallOriginal(DPWebContent_decidePolicy, self, webContents, DPActionStayingInTab(action)) == DPForegroundTab;
    }
    return leaves && DPIsWebURL(DPValueForKey(action, @"url"));
}

static NSInteger DPWebContent_decidePolicy(id self, SEL _cmd, id webContents, id action) {
    DPPeekTrackPage(webContents);
    NSInteger disposition = [DPValueForKey(action, @"navigationDisposition") integerValue];
    if (!DPPeek.on) {
        NSInteger policy = DPCallOriginal(DPWebContent_decidePolicy, self, webContents, action);
        // Dia opens Peek itself when it picks Peek for a link, so only a link it would keep in the pinned row is handed over.
        if (!DPPeekPinnedLinks.on || !DPPeekPinnedNative || policy == DPIgnoreAction || policy == DPPeekDisposition) return policy;
        if (!DPPeekPinnedLeaves(self, _cmd, webContents, action, disposition, policy) || !DPPeekCanOpen(webContents)) return policy;
        DPPeekOpenInDiaLater(self, webContents, DPValueForKey(action, @"url"));
        return DPIgnoreAction;
    }
    NSURL *url = DPValueForKey(action, @"url");
    if (DPPeekWanted(disposition)) {
        if (DPPeekShows(webContents)) return DPCurrentTab;
        if (!DPIsWebURL(url) || !DPPeekCanOpen(webContents)) return DPCallOriginal(DPWebContent_decidePolicy, self, webContents, action);
        DPPeekOpenLater(self, webContents, url);
        return DPIgnoreAction;
    }
    NSInteger policy = DPCallOriginal(DPWebContent_decidePolicy, self, webContents, action);
    if (!DPPeekPinnedLinks.on || !DPPeekPinnedLeaves(self, _cmd, webContents, action, disposition, policy) || !DPPeekCanOpen(webContents)) return policy;
    DPPeekOpenLater(self, webContents, url);
    return DPIgnoreAction;
}

static BOOL DPPeekLookAheadWanted(id page, NSURL *url) {
    NSEventModifierFlags mods = NSEvent.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask & ~NSEventModifierFlagCapsLock;
    return DPPeekHoverOn() && mods == NSEventModifierFlagShift && url && page && !DPPeekShows(page) && DPPeekCanOpen(page);
}

__attribute__((weak)) NSTimeInterval DPPeekLookAheadDelay(void) { return 0.2; }

static NSWindow *DPPeekWindowOfPage(id page) {
    id view = [page respondsToSelector:@selector(nativeView)] ? ((id (*)(id, SEL))objc_msgSend)(page, @selector(nativeView)) : nil;
    return [view isKindOfClass:NSView.class] ? ((NSView *)view).window : nil;
}

// Shift also types capitals, so wait for it to stand alone; the recheck covers Shift released with nothing to cancel it.
// Hovering off a link only cools its own window's page, while letting go of Shift cools every window's.
static void DPPeekLookAhead(BOOL released) {
    id page = DPPeekHoveredPage;
    NSURL *url = DPPeekHovered;
    NSUInteger turn = ++DPPeekLookAheadTurn;
    if (!DPPeekLookAheadWanted(page, url)) {
        NSWindow *window = released ? nil : DPPeekWindowOfPage(page);
        return window ? DPPeekCoolIn(window) : DPPeekCool();
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(DPPeekLookAheadDelay() * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (turn == DPPeekLookAheadTurn && page == DPPeekHoveredPage && [url isEqual:DPPeekHovered] && DPPeekLookAheadWanted(page, url))
            DPPeekWarm(DPPeekWindowOfPage(page) ?: NSApp.keyWindow, page, url);
    });
}

// Chromium drops http:// from the status text of http links, so 127.0.0.1:8765/a and example.com/a arrive as bare hosts.
// A scheme that isn't a port number belongs to a real non-web link, which never warms.
static NSURL *DPStatusWebURL(NSString *text) {
    if (!text.length || [text rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) return nil;
    // Only a scheme before the first : / ? or # is explicit; a :// further on belongs to a query or path.
    NSRange stop = [text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@":/?#"]];
    if (stop.location != NSNotFound && [[text substringFromIndex:stop.location] hasPrefix:@"://"]) {
        NSURL *url = [NSURL URLWithString:text];
        return DPIsWebURL(url) ? url : nil;
    }
    NSRange end = [text rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]];
    NSString *head = end.location == NSNotFound ? text : [text substringToIndex:end.location];
    if (!head.length) return nil;
    NSCharacterSet *digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
    NSString *hostPart = head, *portPart = nil;
    if ([head hasPrefix:@"["]) {
        NSRange close = [head rangeOfString:@"]:"];
        if (close.location != NSNotFound) {
            hostPart = [head substringToIndex:NSMaxRange(close) - 1];
            portPart = [head substringFromIndex:NSMaxRange(close)];
        }
    } else {
        NSRange colon = [head rangeOfString:@":"];
        if (colon.location != NSNotFound) {
            hostPart = [head substringToIndex:colon.location];
            portPart = [head substringFromIndex:NSMaxRange(colon)];
        }
    }
    if (!hostPart.length) return nil;
    if (portPart && (!portPart.length || [portPart rangeOfCharacterFromSet:digits.invertedSet].location != NSNotFound)) return nil;
    BOOL localhost = [hostPart caseInsensitiveCompare:@"localhost"] == NSOrderedSame;
    BOOL bracketed = [hostPart hasPrefix:@"["] && [hostPart hasSuffix:@"]"];
    BOOL dotted = [hostPart containsString:@"."] && ![hostPart hasPrefix:@"."] && ![hostPart hasSuffix:@"."];
    if (!localhost && !bracketed && !dotted) return nil;
    NSURL *url = [NSURL URLWithString:[@"http://" stringByAppendingString:text]];
    return DPIsWebURL(url) ? url : nil;
}

static void DPWebContent_status(id self, SEL _cmd, id webContents, NSString *text) {
    DPCallOriginal(DPWebContent_status, self, webContents, text);
    DPPeekTrackPage(webContents);
    if (!DPPeekHoverOn()) return;
    if (!text.length && webContents != DPPeekHoveredPage) return;
    NSURL *url = DPStatusWebURL(text);
    DPPeekHovered = url;
    DPPeekHoveredPage = webContents;
    DPPeekHoveredDelegate = self;
    DPPeekLookAhead(NO);
}

void DPPeekOpenDragged(NSURL *url, NSPoint origin) {
    if (!DPPeek.on) return;
    id page = DPPeekHoveredPage;
    if (DPPeekShows(page)) return DPPeekLoad(page, url);
    NSWindow *window = NSApp.keyWindow;
    if (DPPeekCanOpen(page)) DPPeekOpen(window, DPActiveTabID(window), url, origin, DPPeekHoveredDelegate, page);
}

static id DPPeekMonitor;

static void DPPeekSyncMonitor(BOOL on) {
    DPSyncMonitor(&DPPeekMonitor, on, NSEventMaskFlagsChanged | NSEventMaskKeyDown, ^NSEvent *(NSEvent *event) {
        if (!DPPeekHoverOn()) return event;
        if (event.type == NSEventTypeKeyDown) DPPeekLookAheadTurn++;
        else DPPeekLookAhead(YES);
        return event;
    });
}

void DPPeekSyncHoverMonitor(void) { DPPeekSyncMonitor(DPPeekHoverOn()); }

static void DPInstallPeek(void) {
    DPSamplesProgressColors = DPPeek.on;
    DPPeekInstallPages();
    DPPeekInstallSelection();
    DPPeekInstallZoom();
    DPPeekInstallCursor();
    DPPeekInstallChat();
    DPOnLaunch(^{
        DPHook(DPDiaWebContent, @selector(webContents:didCreateNewWebContent:targetURL:disposition:), (IMP)DPWebContent_didCreate);
        DPHook(DPDiaWebContent, @selector(webContents:decidePolicyForNavigationAction:), (IMP)DPWebContent_decidePolicy);
        DPHook(DPDiaWebContent, @selector(webContents:didChangeStatusText:), (IMP)DPWebContent_status);
    });
    DPPeekSyncHoverMonitor();
}

static void DPApplyPeek(DPPatch *patch) {
    DPSamplesProgressColors = patch->on;
    DPPeekSyncMonitor(patch->on || DPPeekNativePreloadOn());
    if (patch->on) DPPeekEnableChatContext();
    else DPPeekCloseAll();
}

NSString *DPPeekPinnedLinksProblem(void) {
    return DPIsHooked(objc_getClass(DPDiaWebContent), @selector(webContents:decidePolicyForNavigationAction:), (IMP)DPWebContent_decidePolicy)
        ? nil : @"pinned tab links don't reach Peek";
}

static NSString *DPVerifyPeek(DPPatch *patch) {
    Class delegate = objc_getClass(DPDiaWebContent);
    if (!DPIsHooked(delegate, @selector(webContents:decidePolicyForNavigationAction:), (IMP)DPWebContent_decidePolicy))
        return @"link clicks don't reach Peek";
    if (!DPIsHooked(delegate, @selector(webContents:didCreateNewWebContent:targetURL:disposition:), (IMP)DPWebContent_didCreate))
        return @"new windows don't reach Peek";
    if (!patch->on && DPPeekAllCards(nil).count) return @"Peek cards stayed open when turned off";
    if (patch->on) {
        NSString *context = DPPeekChatContextProblem();
        if (context) return context;
        NSCountedSet<NSWindow *> *visibleByWindow = [NSCountedSet set];
        for (DPPeekCard *peek in DPPeekAllCards(nil)) {
            if (peek.closing || peek.isHiddenOrHasHiddenAncestor || !peek.window) continue;
            [visibleByWindow addObject:peek.window];
            if ([visibleByWindow countForObject:peek.window] > 1) return @"multiple Peek cards are visible in one window";
        }
    }
    return DPPeekZoomProblem();
}

DP_PATCH(DPPeek) {
    .key = @"peek",
    .order = 104,
    .title = @"Peek on Shift-Click",
    .detail = @"Deprecated: turned off in 1.2 so Dia’s built-in Shift-Click Peek takes over. Switch it back on to use DiaTweaks’ card over the page instead.",
    .symbol = @"eye.fill",
    .tint = @"systemMintColor",
    .section = @"Links",
    .classes = DPClasses(DPDiaBrowserContext, DPDiaWebContents, DPDiaWebContentsConfiguration, DPDiaContentPane),
    .install = DPInstallPeek,
    .apply = DPApplyPeek,
    .verify = DPVerifyPeek,
    .settings = DPSettingList({DPSettingBool, @"peekToolbar", .defaultBool = YES}, {DPSettingBool, @"peekGenie", .defaultBool = YES},
                              {DPSettingNumber, @"peekDarkness", .defaultNumber = 0.45, .min = 0, .max = 1},
                              {DPSettingNumber, @"peekSpeed", .defaultNumber = 0.9, .min = 0.25, .max = 3}),
    .rows = DPPeekSettingsRows,
    .hint = @"Dia now includes its own Peek, so DiaTweaks builds on it instead. See Genie Animation for Peek, AI Side Chat in Peek, Preload Peek on Hover and Show Peek Indicator on Tabs under Links.",
};
