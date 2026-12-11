#import "StdPatch/StdPatch.h"

extern DPPatch DPFullScreenInPlace;
static char DPPlacedKey;
static const NSApplicationPresentationOptions DPPlacedOptions = NSApplicationPresentationHideDock | NSApplicationPresentationAutoHideMenuBar;

@interface DPPlacedWindow : NSObject
@property NSRect frame;
@property NSSize minSize, maxSize;
@property BOOL hasShadow, movable;
@end
@implementation DPPlacedWindow
@end

static DPPlacedWindow *DPPlaced(NSWindow *window) { return window ? DPGet(window, &DPPlacedKey) : nil; }

static NSRect DPScreenFrame(NSWindow *window) { return (window.screen ?: NSScreen.mainScreen).frame; }

static BOOL DPNativeFullScreen(NSWindow *window) { return (window.styleMask & NSWindowStyleMaskFullScreen) != 0; }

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
static void DPEnterInPlace(NSWindow *window) {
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
}

static void DPExitInPlace(NSWindow *window) {
    DPPlacedWindow *placed = DPPlaced(window);
    if (!placed) return;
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

// Dia sends a page's full screen request (a video's full screen button) with the window as sender, and only asks to leave it
// when the window is in its own Space. Filling the screen in place for it would strand the window there when the video exits.
static BOOL DPPageAsked(NSWindow *window, id sender) { return sender == window; }

static void DPWindow_toggleFullScreen(NSWindow *self, SEL _cmd, id sender) {
    if (DPPlaced(self)) {
        if (!DPPageAsked(self, sender)) DPExitInPlace(self);
        return;
    }
    if (!DPFullScreenInPlace.on || DPNativeFullScreen(self) || DPPageAsked(self, sender))
        return DPCallOriginal(DPWindow_toggleFullScreen, self, sender);
    DPEnterInPlace(self);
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
    .detail = @"Enter Full Screen and the green button fill the display on the current Desktop instead of opening a Space. Other apps stay on top of it when you switch to them.",
    .symbol = @"arrow.up.backward.and.arrow.down.forward.rectangle arrow.up.left.and.arrow.down.right",
    .tint = @"systemBrownColor",
    .section = @"Window",
    .page = @"https://github.com/thomplth/DiaTweaks/blob/main/docs/tweaks/Full-screen-in-place.md",
    .classes = DPClasses(DPDiaWindow),
    .install = DPInstallFullScreenInPlace,
    .apply = DPApplyFullScreenInPlace,
    .verify = DPVerifyFullScreenInPlace,
};
