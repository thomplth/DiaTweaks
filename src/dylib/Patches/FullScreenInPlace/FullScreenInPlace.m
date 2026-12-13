#import "StdPatch/StdPatch.h"

extern DPPatch DPFullScreenInPlace;
static char DPPlacedKey;
static const NSApplicationPresentationOptions DPPlacedOptions = NSApplicationPresentationHideDock | NSApplicationPresentationAutoHideMenuBar;

@interface DPPlacedWindow : NSObject
@property NSRect frame;
@property NSSize minSize, maxSize;
@property BOOL hasShadow, movable;
@property BOOL byUser, pageFullScreen, restoreTabs;
@end
@implementation DPPlacedWindow
@end

static DPPlacedWindow *DPPlaced(NSWindow *window) { return window ? DPGet(window, &DPPlacedKey) : nil; }

static NSRect DPScreenFrame(NSWindow *window) { return (window.screen ?: NSScreen.mainScreen).frame; }

static BOOL DPNativeFullScreen(NSWindow *window) { return window && !DPPlaced(window) && (window.styleMask & NSWindowStyleMaskFullScreen); }

// AppKit only applies presentation options while Dia is the active app, but doesn't put them back when Dia returns.
static void DPSyncPresentation(void) {
    NSWindow *main = NSApp.mainWindow;
    if (DPNativeFullScreen(main)) return;
    BOOL wanted = NSApp.active && DPPlaced(main);
    NSApplicationPresentationOptions current = NSApp.presentationOptions;
    if (wanted && current != DPPlacedOptions) NSApp.presentationOptions = DPPlacedOptions;
    else if (!wanted && current == DPPlacedOptions) NSApp.presentationOptions = NSApplicationPresentationDefault;
}

static void DPPinToScreen(NSWindow *window) {
    NSRect screen = DPScreenFrame(window);
    window.minSize = screen.size;
    window.maxSize = screen.size;
    if (!NSEqualRects(window.frame, screen)) [window setFrame:screen display:YES];
}

// Removing NSWindowStyleMaskResizable would make AppKit disable Exit Full Screen and the green button, leaving no way out.
static DPPlacedWindow *DPEnterInPlace(NSWindow *window) {
    DPPlacedWindow *placed = [DPPlacedWindow new];
    placed.frame = window.frame;
    placed.minSize = window.minSize;
    placed.maxSize = window.maxSize;
    placed.hasShadow = window.hasShadow;
    placed.movable = window.movable;
    DPSet(window, &DPPlacedKey, placed);
    window.hasShadow = NO;
    window.movable = NO;
    DPPinToScreen(window);
    DPSyncPresentation();
    return placed;
}

static void DPPost(NSWindow *window, NSNotificationName name) { [NSNotificationCenter.defaultCenter postNotificationName:name object:window]; }

// Dia only asks to leave a page's full screen after it has seen the window enter full screen and the style mask say so.
// Without both, Escape and the video's own exit button leave the window filling the screen.
static void DPSetPageFullScreen(NSWindow *window, DPPlacedWindow *placed, BOOL on) {
    if (placed.pageFullScreen == on) return;
    DPPost(window, on ? NSWindowWillEnterFullScreenNotification : NSWindowWillExitFullScreenNotification);
    placed.pageFullScreen = on;
    DPPost(window, on ? NSWindowDidEnterFullScreenNotification : NSWindowDidExitFullScreenNotification);
}

static BOOL DPSetAutoHideTabs(NSWindow *window, BOOL hide) {
    if (window != NSApp.mainWindow) return NO;
    NSMenu *view = [NSApp.mainMenu itemWithTitle:@"View"].submenu;
    [view update];
    NSMenuItem *tabs = [view itemWithTitle:@"Auto-Hide Tabs"];
    if (!tabs.enabled || !tabs.action || (tabs.state == NSControlStateValueOn) == hide) return NO;
    return [NSApp sendAction:tabs.action to:tabs.target from:tabs];
}

static void DPExitInPlace(NSWindow *window) {
    DPPlacedWindow *placed = DPPlaced(window);
    if (!placed) return;
    DPSetPageFullScreen(window, placed, NO);
    if (placed.restoreTabs) DPSetAutoHideTabs(window, NO);
    DPSet(window, &DPPlacedKey, nil);
    window.minSize = placed.minSize;
    window.maxSize = placed.maxSize;
    window.hasShadow = placed.hasShadow;
    window.movable = placed.movable;
    [window setFrame:placed.frame display:YES];
    DPSyncPresentation();
}

static void DPExitAll(void) {
    for (NSWindow *window in NSApp.windows) DPExitInPlace(window);
}

// Dia sends a page's requests to enter and leave full screen (a video's full screen button, Escape) with the window as sender.
static void DPTogglePage(NSWindow *window) {
    DPPlacedWindow *placed = DPPlaced(window) ?: DPEnterInPlace(window);
    if (!placed.pageFullScreen) return DPSetPageFullScreen(window, placed, YES);
    if (placed.byUser) return DPSetPageFullScreen(window, placed, NO);
    DPExitInPlace(window);
}

static void DPWindow_toggleFullScreen(NSWindow *self, SEL _cmd, id sender) {
    DPPlacedWindow *placed = DPPlaced(self);
    if (!placed && (!DPFullScreenInPlace.on || DPNativeFullScreen(self))) return DPCallOriginal(DPWindow_toggleFullScreen, self, sender);
    if (sender == self) return DPTogglePage(self);
    if (placed) return DPExitInPlace(self);
    placed = DPEnterInPlace(self);
    placed.byUser = YES;
    placed.restoreTabs = DPSetAutoHideTabs(self, YES);
}

static NSWindowStyleMask DPWindow_styleMask(NSWindow *self, SEL _cmd) {
    NSWindowStyleMask mask = DPCallOriginal(DPWindow_styleMask, self);
    return DPPlaced(self).pageFullScreen ? mask | NSWindowStyleMaskFullScreen : mask;
}

// Code that reads the mask, adds a bit and writes it back would otherwise put the reported full screen bit into the real mask.
static void DPWindow_setStyleMask(NSWindow *self, SEL _cmd, NSWindowStyleMask mask) {
    if (DPPlaced(self).pageFullScreen) mask &= ~NSWindowStyleMaskFullScreen;
    DPCallOriginal(DPWindow_setStyleMask, self, mask);
}

static NSRect DPWindow_constrainFrameRect(NSWindow *self, SEL _cmd, NSRect frame, NSScreen *screen) {
    if (DPPlaced(self)) return DPScreenFrame(self);
    return DPCallOriginal(DPWindow_constrainFrameRect, self, frame, screen);
}

static BOOL DPWindow_validateMenuItem(NSWindow *self, SEL _cmd, NSMenuItem *item) {
    BOOL enabled = DPCallOriginal(DPWindow_validateMenuItem, self, item);
    if (item.action != @selector(toggleFullScreen:) || !DPPlaced(self)) return enabled;
    item.title = [[NSBundle bundleForClass:NSApplication.class] localizedStringForKey:@"Exit Full Screen" value:nil table:@"MenuCommands"];
    return YES;
}

static void DPRefit(void) {
    for (NSWindow *window in NSApp.windows)
        if (DPPlaced(window)) DPPinToScreen(window);
}

static void DPApplyFullScreenInPlace(DPPatch *patch) {
    if (!patch->on) DPExitAll();
}

static void DPInstallFullScreenInPlace(void) {
    DPHook(DPDiaWindow, @selector(toggleFullScreen:), (IMP)DPWindow_toggleFullScreen);
    DPHook(DPDiaWindow, @selector(styleMask), (IMP)DPWindow_styleMask);
    DPHook(DPDiaWindow, @selector(setStyleMask:), (IMP)DPWindow_setStyleMask);
    DPHook(DPDiaWindow, @selector(constrainFrameRect:toScreen:), (IMP)DPWindow_constrainFrameRect);
    DPHook(DPDiaWindow, @selector(validateMenuItem:), (IMP)DPWindow_validateMenuItem);
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[ NSWindowDidBecomeMainNotification, NSWindowDidResignMainNotification,
                                       NSApplicationDidBecomeActiveNotification, NSApplicationDidResignActiveNotification ])
        [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) { DPSyncPresentation(); }];
    for (NSNotificationName name in @[ NSApplicationDidChangeScreenParametersNotification, NSWindowDidChangeScreenNotification ])
        [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) { DPRefit(); }];
    [center addObserverForName:NSWindowWillCloseNotification object:nil queue:nil usingBlock:^(NSNotification *note) { DPExitInPlace(note.object); }];
    // Dia saves each window's frame as it quits; put the windowed frame back first so the next launch doesn't open at screen size.
    [center addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(NSNotification *note) { DPExitAll(); }];
}

static NSString *DPVerifyFullScreenInPlace(DPPatch *patch) {
    for (NSWindow *window in NSApp.windows) {
        if (!DPPlaced(window)) continue;
        if (!patch->on) return @"a window still fills the screen after turning off";
        if (!NSEqualRects(window.frame, DPScreenFrame(window))) return @"a window in full screen in place doesn't fill its screen";
    }
    return nil;
}

DP_PATCH(DPFullScreenInPlace) {
    .key = @"fullScreenInPlace",
    .order = 275,
    .title = @"Full Screen in Place",
    .detail = @"Full screen, from the menu, the green button or a video, fills the display on the current Desktop instead of opening a Space. Other apps stay on top of it when you switch to them.",
    .symbol = @"arrow.up.backward.and.arrow.down.forward.rectangle arrow.up.left.and.arrow.down.right",
    .tint = @"systemBrownColor",
    .section = @"Window",
    .page = @"https://github.com/thomplth/DiaTweaks/blob/main/docs/tweaks/Full-screen-in-place.md",
    .classes = DPClasses(DPDiaWindow),
    .install = DPInstallFullScreenInPlace,
    .apply = DPApplyFullScreenInPlace,
    .verify = DPVerifyFullScreenInPlace,
};
