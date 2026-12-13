#import "StdPatch/StdPatch.h"

static BOOL gActive;
static NSWindow *gMain;
static NSApplicationPresentationOptions gOptions;

static BOOL isActive(NSApplication *self, SEL _cmd) { return gActive; }
static NSWindow *mainWindow(NSApplication *self, SEL _cmd) { return gMain; }
static NSApplicationPresentationOptions presentationOptions(NSApplication *self, SEL _cmd) { return gOptions; }
static void setPresentationOptions(NSApplication *self, SEL _cmd, NSApplicationPresentationOptions options) { gOptions = options; }

@interface _TtC6Window14PlatformWindow : NSWindow
@property int nativeToggles;
@property BOOL nativeFullScreen;
@end
@implementation _TtC6Window14PlatformWindow
- (void)toggleTabs:(NSMenuItem *)item { item.state = !item.state; }
- (void)toggleFullScreen:(id)sender { self.nativeToggles++; }
- (NSWindowStyleMask)styleMask { return super.styleMask | (self.nativeFullScreen ? NSWindowStyleMaskFullScreen : 0); }
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(toggleFullScreen:)) item.title = @"Enter Full Screen";
    return YES;
}
@end

#import "Patches/FullScreenInPlace/FullScreenInPlace.m"

static const NSRect DPWindowed = {{120, 80}, {900, 600}};

static _TtC6Window14PlatformWindow *makeWindow(void) {
    _TtC6Window14PlatformWindow *window = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:DPWindowed
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskClosable
          backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    [window setFrame:DPWindowed display:NO];
    window.minSize = NSMakeSize(500, 400);
    return window;
}

static NSMutableArray<NSString *> *gPosted;

static NSArray<NSString *> *takePosted(void) {
    NSArray *posted = [gPosted copy];
    [gPosted removeAllObjects];
    return posted;
}

static BOOL reportsFullScreen(NSWindow *window) { return (window.styleMask & NSWindowStyleMaskFullScreen) != 0; }

static NSMenuItem *menuItem(void) { return [[NSMenuItem alloc] initWithTitle:@"Enter Full Screen" action:@selector(toggleFullScreen:) keyEquivalent:@"f"]; }

static void expectFillsScreen(NSWindow *window, NSString *why) {
    NSRect screen = (window.screen ?: NSScreen.mainScreen).frame;
    NSCAssert(NSEqualRects(window.frame, screen), @"%@: fills %@, not %@", why, NSStringFromRect(screen), NSStringFromRect(window.frame));
    NSCAssert(!window.hasShadow && !window.movable, @"%@: no shadow and can't be dragged", why);
    NSCAssert(NSEqualSizes(window.minSize, screen.size) && NSEqualSizes(window.maxSize, screen.size), @"%@: can't be resized", why);
    NSCAssert(window.styleMask & NSWindowStyleMaskResizable, @"%@: stays resizable, or AppKit disables Enter Full Screen", why);
}

static void expectWindowed(NSWindow *window, NSString *why) {
    NSCAssert(NSEqualRects(window.frame, DPWindowed), @"%@: back at %@, not %@", why, NSStringFromRect(DPWindowed), NSStringFromRect(window.frame));
    NSCAssert(window.hasShadow && window.movable && NSEqualSizes(window.minSize, NSMakeSize(500, 400)), @"%@: shadow, dragging and size limits come back", why);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSCAssert(NSScreen.mainScreen, @"needs a display");
        DPHookClass(NSApplication.class, @selector(isActive), (IMP)isActive);
        DPHookClass(NSApplication.class, @selector(mainWindow), (IMP)mainWindow);
        DPHookClass(NSApplication.class, @selector(presentationOptions), (IMP)presentationOptions);
        DPHookClass(NSApplication.class, @selector(setPresentationOptions:), (IMP)setPresentationOptions);
        DPInstallFullScreenInPlace();
        gPosted = [NSMutableArray new];
        for (NSNotificationName name in @[ NSWindowWillEnterFullScreenNotification, NSWindowDidEnterFullScreenNotification,
                                           NSWindowWillExitFullScreenNotification, NSWindowDidExitFullScreenNotification ])
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
                [gPosted addObject:[note.name stringByReplacingOccurrencesOfString:@"NSWindow" withString:@""]];
            }];
        NSArray *entered = @[ @"WillEnterFullScreenNotification", @"DidEnterFullScreenNotification" ];
        NSArray *exited = @[ @"WillExitFullScreenNotification", @"DidExitFullScreenNotification" ];

        _TtC6Window14PlatformWindow *window = makeWindow();
        [window toggleFullScreen:menuItem()];
        NSCAssert(window.nativeToggles == 1 && !DPPlaced(window), @"with the tweak off, Enter Full Screen goes to its own Space");
        window.nativeToggles = 0;

        DPFullScreenInPlace.on = YES;
        gActive = YES;
        gMain = window;
        NSApp.mainMenu = [NSMenu new];
        NSMenuItem *view = [NSApp.mainMenu addItemWithTitle:@"View" action:nil keyEquivalent:@""];
        view.submenu = [NSMenu new];
        NSMenuItem *tabs = [view.submenu addItemWithTitle:@"Auto-Hide Tabs" action:@selector(toggleTabs:) keyEquivalent:@"s"];
        tabs.target = window;
        [window toggleFullScreen:menuItem()];
        NSCAssert(tabs.state, @"entering app full screen hides visible tabs");
        [window toggleFullScreen:menuItem()];
        NSCAssert(!tabs.state, @"leaving app full screen restores visible tabs");
        [window toggleTabs:tabs];
        [window toggleFullScreen:menuItem()];
        [window toggleFullScreen:menuItem()];
        NSCAssert(tabs.state, @"tabs already set to auto-hide stay that way");
        [window toggleTabs:tabs];
        [window toggleFullScreen:menuItem()];
        [window toggleTabs:tabs];
        NSCAssert(!tabs.state, @"Command-S reveals tabs while the window still fills the screen");
        NSCAssert(window.nativeToggles == 0, @"Enter Full Screen from the menu doesn't open a Space");
        expectFillsScreen(window, @"Enter Full Screen from the menu");
        NSCAssert(gOptions == (NSApplicationPresentationHideDock | NSApplicationPresentationAutoHideMenuBar), @"the Dock and menu bar hide while Dia is in front");
        NSCAssert(!DPVerifyFullScreenInPlace(&DPFullScreenInPlace), @"verifies while a window fills the screen");

        NSRect constrained = [window constrainFrameRect:NSInsetRect(DPWindowed, 10, 10) toScreen:window.screen];
        NSCAssert(NSEqualRects(constrained, window.frame), @"a window filling the screen stays over the menu bar");

        NSMenuItem *item = menuItem();
        NSString *exit = [[NSBundle bundleForClass:NSApplication.class] localizedStringForKey:@"Exit Full Screen" value:nil table:@"MenuCommands"];
        BOOL enabled = [window validateMenuItem:item];
        NSCAssert(enabled && [item.title isEqualToString:exit], @"the menu offers Exit Full Screen while the window fills the screen");

        gActive = NO;
        [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidResignActiveNotification object:NSApp];
        NSCAssert(gOptions == NSApplicationPresentationDefault, @"another app in front gets its menu bar and Dock back");
        gActive = YES;
        [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp];
        NSCAssert(gOptions == (NSApplicationPresentationHideDock | NSApplicationPresentationAutoHideMenuBar), @"coming back to Dia hides them again");

        NSCAssert(!reportsFullScreen(window) && !takePosted().count, @"Dia isn't told it's in full screen when the user fills the screen");
        [window toggleFullScreen:window];
        NSCAssert(window.nativeToggles == 0 && reportsFullScreen(window) && [takePosted() isEqual:entered], @"a video going full screen in a window that already fills the screen tells Dia it entered full screen");
        expectFillsScreen(window, @"a video going full screen in a window that already fills the screen");
        [window toggleFullScreen:window];
        NSCAssert(!reportsFullScreen(window) && [takePosted() isEqual:exited], @"the video leaving full screen tells Dia it left");
        expectFillsScreen(window, @"a video leaving full screen in a window the user filled the screen with");

        [window toggleFullScreen:[NSButton new]];
        NSCAssert(window.nativeToggles == 0, @"the green button doesn't open a Space");
        NSCAssert(!tabs.state, @"exiting after Command-S keeps the tabs visible");
        expectWindowed(window, @"the green button on a window filling the screen");
        NSCAssert(gOptions == NSApplicationPresentationDefault, @"the Dock and menu bar come back with the window");
        [window validateMenuItem:item];
        NSCAssert([item.title isEqualToString:@"Enter Full Screen"], @"the menu offers Enter Full Screen again");

        [window toggleFullScreen:window];
        NSCAssert(window.nativeToggles == 0, @"a video's full screen button doesn't open a Space");
        expectFillsScreen(window, @"a video's full screen button");
        NSCAssert(reportsFullScreen(window) && [takePosted() isEqual:entered], @"Dia is told a window filled for a video entered full screen");
        window.styleMask = window.styleMask | NSWindowStyleMaskMiniaturizable;
        [window toggleFullScreen:window];
        expectWindowed(window, @"the video leaving full screen");
        NSCAssert(!reportsFullScreen(window) && [takePosted() isEqual:exited], @"Dia is told the window left full screen with the video");
        NSCAssert(!reportsFullScreen(window), @"writing back the reported style mask doesn't leave the window marked full screen");

        [window toggleFullScreen:window];
        takePosted();
        [window toggleFullScreen:menuItem()];
        expectWindowed(window, @"Exit Full Screen during a video");
        NSCAssert(!reportsFullScreen(window) && [takePosted() isEqual:exited], @"Exit Full Screen during a video tells Dia it left full screen");

        window.nativeFullScreen = YES;
        [window toggleFullScreen:menuItem()];
        NSCAssert(window.nativeToggles == 1 && !DPPlaced(window), @"Exit Full Screen leaves a Space as usual");
        window.nativeFullScreen = NO;
        window.nativeToggles = 0;

        [window toggleFullScreen:[NSButton new]];
        expectFillsScreen(window, @"the green button");
        DPFullScreenInPlace.on = NO;
        NSCAssert(DPVerifyFullScreenInPlace(&DPFullScreenInPlace), @"verify catches a window left filling the screen after turning off");
        DPApplyFullScreenInPlace(&DPFullScreenInPlace);
        expectWindowed(window, @"turning the tweak off");
        NSCAssert(!DPVerifyFullScreenInPlace(&DPFullScreenInPlace), @"verifies once turned off");

        DPFullScreenInPlace.on = YES;
        [window toggleFullScreen:menuItem()];
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:window];
        NSCAssert(!DPPlaced(window), @"closing a window filling the screen forgets it");
        NSCAssert(gOptions == NSApplicationPresentationDefault || gMain == window, @"closing doesn't leave the Dock hidden for another window");
    }
    puts("full-screen-in-place: ok");
    return 0;
}
