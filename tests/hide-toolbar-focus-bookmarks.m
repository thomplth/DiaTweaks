#import <AppKit/AppKit.h>
#import "Patches/HideToolbar/HideToolbar.h"

NSNotificationName const DPPatchesDidChangeNotification = @"DPPatchesDidChange";

static BOOL gAppActive = YES, gLittleDiaOver;
static NSWindow *gKeyWindow;
static NSPoint gMouse;

static BOOL DPApp_isActive(NSApplication *self, SEL _cmd) { return gAppActive; }
static BOOL DPWindow_isKeyWindow(NSWindow *self, SEL _cmd) { return self == gKeyWindow; }
static NSPoint DPEvent_mouseLocation(NSEvent *self, SEL _cmd) { return gMouse; }
static NSUInteger DPEvent_pressedMouseButtons(NSEvent *self, SEL _cmd) { return 0; }

static BOOL gBesideSidebar;
BOOL DPBesideSidebar(NSView *container) { return gBesideSidebar; }
DPPatch DPHidePeekURLBar;
BOOL DPPaneInPeek(NSView *pane) { return NO; }
BOOL DPLittleDiaIsOver(NSWindow *window) { return gLittleDiaOver; }
void DPRepaintTabs(NSWindow *window) {}
NSString *DPChoice(DPPatch *patch) { return @"dia"; }

@interface _TtC11ContentPane15ContentPaneView : NSView
@end
@implementation _TtC11ContentPane15ContentPaneView
- (BOOL)isFlipped { return YES; }
@end

@interface _TtC13NavigationBar17NavigationBarView : NSView
@end
@implementation _TtC13NavigationBar17NavigationBarView
@end

@interface _TtC11BookmarkBar15BookmarkBarView : NSView
@end
@implementation _TtC11BookmarkBar15BookmarkBarView
@end

@interface _TtC6Window20ContentContainerView : NSView
@end
@implementation _TtC6Window20ContentContainerView
@end

@interface _TtC10TabSidebar17SidebarHeaderView : NSView
@end
@implementation _TtC10TabSidebar17SidebarHeaderView
@end

@interface _TtC5ARCUI21WindowStandardButtons : NSView
@end
@implementation _TtC5ARCUI21WindowStandardButtons
@end

@interface _TtC13NavigationBar31WebsitePermissionRequestPopover : NSPopover
@property BOOL opened;
- (void)popoverDidClose:(NSNotification *)note;
@end
@implementation _TtC13NavigationBar31WebsitePermissionRequestPopover
- (BOOL)isShown { return self.opened; }
- (void)showRelativeToRect:(NSRect)rect ofView:(NSView *)anchor preferredEdge:(NSRectEdge)edge {
    NSView *bar = anchor.superview;
    self.opened = bar.alphaValue == 1 && [bar hitTest:NSMakePoint(NSMidX(bar.frame), NSMidY(bar.frame))];
}
- (void)popoverDidClose:(NSNotification *)note { self.opened = NO; }
@end

@interface _TtC10TabSidebar17SidebarCornerView : NSView
@end
@implementation _TtC10TabSidebar17SidebarCornerView
@end

@interface _TtC10TabSidebar26SidebarContainerFooterView : NSView
@end
@implementation _TtC10TabSidebar26SidebarContainerFooterView
@end

@interface DPTestFlippedSidebar : NSView
@end
@implementation DPTestFlippedSidebar
- (BOOL)isFlipped { return YES; }
@end

@interface DPFocusView : NSView
@end
@implementation DPFocusView
- (BOOL)acceptsFirstResponder { return YES; }
@end

@interface DPVisibleWindow : NSWindow
@end
@implementation DPVisibleWindow
- (BOOL)isVisible { return YES; }
@end

#import "Patches/HideToolbar/HideToolbar.m"
#import "Patches/HideToolbar/Layout.m"
#import "Patches/HideToolbar/Hover.m"
#import "Patches/HideToolbar/Permission.m"
#import "Patches/HideToolbar/RevealOnHover.m"
#import "Patches/HideToolbar/KeepBookmarks.m"
#import "Patches/HideToolbar/ShowWithSidebar.m"
#import "Patches/HideToolbar/ShowOnNewTab.m"
#import "Patches/HideToolbar/ShowWithTopTabs.m"

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

static void PumpUntil(BOOL (^done)(void)) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:10];
    while (!done() && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSView *oldPane = [NSView new];
        DPToolbarHover *detached = [DPToolbarHover attachToPane:oldPane];
        [detached detach];
        detached.revealed = YES;
        detached.inPlace = YES;
        CHECK(!detached.revealed && !detached.inPlace && !detached.animation && !detached.inPlaceAnimation,
              "late toolbar changes cannot restart either motion after detaching from the pane");
        DPHookClass(NSApp.class, @selector(isActive), (IMP)DPApp_isActive);
        DPHookClass(NSWindow.class, @selector(isKeyWindow), (IMP)DPWindow_isKeyWindow);
        DPHookClass(object_getClass(NSEvent.class), @selector(mouseLocation), (IMP)DPEvent_mouseLocation);
        DPHookClass(object_getClass(NSEvent.class), @selector(pressedMouseButtons), (IMP)DPEvent_pressedMouseButtons);

        DPHideToolbar.on = NO;
        DPHideToolbar.progress = 0;
        DPRevealToolbarOnHover.on = NO;
        DPShowToolbarWithSidebar.on = NO;
        DPShowToolbarOnNewTab.on = NO;
        DPShowToolbarWithTopTabs.on = NO;
        DPKeepBookmarksBar.on = NO;
        DPHideToolbar.install();

        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 800, 600)
                                                       styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered defer:NO];
        gKeyWindow = window;
        _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600)];
        _TtC13NavigationBar17NavigationBarView *bar = [[_TtC13NavigationBar17NavigationBarView alloc] initWithFrame:NSMakeRect(0, 0, 800, 44)];
        _TtC11BookmarkBar15BookmarkBarView *bookmarks = [[_TtC11BookmarkBar15BookmarkBarView alloc] initWithFrame:NSMakeRect(0, 44, 800, 28)];
        NSView *page = [[NSView alloc] initWithFrame:NSMakeRect(0, 72, 800, 528)];
        [pane addSubview:bar];
        [pane addSubview:bookmarks];
        [pane addSubview:page];
        [window.contentView addSubview:pane];

        DPHideToolbar.on = YES;
        DPHideToolbar.progress = 1;
        DPRevealToolbarOnHover.on = YES;
        [pane layout];
        DPToolbarHover *hover = [DPToolbarHover forPane:pane];
        CHECK(hover != nil, "hover attached");
        CHECK(hover.paneTracking != nil, "whole-pane tracking area added for overshoot");
        CHECK(!hover.revealed && bar.alphaValue == 0, "toolbar hidden at rest");

        gMouse = NSMakePoint(500, 810);  // just above the window's top edge (800)
        CHECK([hover pointerAbovePage], "a pointer just above the window counts as overshoot");
        gMouse = NSMakePoint(500, 900);  // far above the window, e.g. another display
        CHECK(![hover pointerAbovePage], "a pointer far above the window isn't overshoot");
        gMouse = NSMakePoint(500, 810);
        [hover mouseExited:nil];
        CHECK(hover.revealed, "overshoot above the page reveals the toolbar");
        CHECK(hover.hideTimer != nil, "hide timer armed while the pointer is above the page");

        gMouse = NSMakePoint(500, 400);
        PumpUntil(^{ return (BOOL)!hover.revealed; });
        CHECK(!hover.revealed, "moving back down hides the toolbar");

        DPRevealToolbarOnHover.on = NO;
        [pane layout];
        hover = [DPToolbarHover forPane:pane];
        CHECK(hover.tracking == nil, "no hover strip when Show Toolbar on Hover is off");
        CHECK(!hover.revealed, "toolbar hidden before focus");

        DPFocusView *field = [[DPFocusView alloc] initWithFrame:NSMakeRect(10, 10, 100, 20)];
        [bar addSubview:field];
        [window makeFirstResponder:field];
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidUpdateNotification object:window];
        CHECK(hover.revealed, "focus in the hidden bar reveals the toolbar");
        CHECK(hover.hideTimer != nil, "hide timer armed while the bar has focus");

        [window makeFirstResponder:page];
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidUpdateNotification object:window];
        PumpUntil(^{ return (BOOL)!hover.revealed; });
        CHECK(!hover.revealed, "losing focus hides the toolbar");

        __weak NSView *goneWatch = nil;
        @autoreleasepool {
            DPFocusView *gone = [[DPFocusView alloc] initWithFrame:NSMakeRect(10, 100, 100, 20)];
            goneWatch = gone;
            [page addSubview:gone];
            [window makeFirstResponder:gone];
            [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidUpdateNotification object:window];
            [window makeFirstResponder:nil];
            [gone removeFromSuperview];
        }
        __unsafe_unretained id lastResponder = object_getIvar(hover, class_getInstanceVariable(DPToolbarHover.class, "_lastResponder"));
        CHECK(goneWatch == nil && lastResponder == nil, "a freed responder's address can't be mistaken for the next responder's");

        gKeyWindow = nil;
        [window makeFirstResponder:field];
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidUpdateNotification object:window];
        CHECK(!hover.revealed, "a background window doesn't reveal its toolbar");
        gKeyWindow = window;

        DPHideToolbar.on = NO;
        DPHideToolbar.progress = 0;
        [pane layout];
        [window makeFirstResponder:field];
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidUpdateNotification object:window];
        CHECK(!hover.revealed, "no reveal when Hide Toolbar is off");
        DPHideToolbar.on = YES;
        DPHideToolbar.progress = 1;
        [pane layout];

        DPRevealToolbarOnHover.on = NO;
        DPKeepBookmarksBar.on = YES;
        [pane layout];
        hover = [DPToolbarHover forPane:pane];
        CHECK(bookmarks.alphaValue == 1, "bookmarks stay visible while the toolbar hides");
        CHECK(bar.alphaValue == 0, "toolbar still hides");
        CHECK(NSMinY(bookmarks.frame) == 0, "bookmarks move up to the top of the page");
        CHECK(NSMinY(page.frame) == 28, "page moves up by the toolbar's height only");
        CHECK([bookmarks hitTest:NSMakePoint(400, 14)] != nil, "bookmarks still take clicks");

        DPKeepBookmarksBar.on = NO;
        [pane layout];
        CHECK(bookmarks.alphaValue == 0, "bookmarks hide with the toolbar again");
        CHECK(NSMinY(page.frame) == 0, "page fills the pane again");
        CHECK(NSMinY(DPLaidOutFrame(bookmarks)) == 44, "bookmarks keep their laid-out place");

        DPHideToolbar.on = NO;
        DPHideToolbar.progress = 0;
        [pane layout];
        CHECK([DPToolbarHover forPane:pane] == nil, "hover detached when Hide Toolbar is off");
        CHECK(bar.alphaValue == 1 && bookmarks.alphaValue == 1, "bars visible again");
        CHECK(NSEqualRects(bar.frame, NSMakeRect(0, 0, 800, 44)) && NSEqualRects(bookmarks.frame, NSMakeRect(0, 44, 800, 28))
                  && NSEqualRects(page.frame, NSMakeRect(0, 72, 800, 528)),
              "frames restored when Hide Toolbar is off");

        NSWindow *cwin = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 900, 600)
                                                     styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
                                                       backing:NSBackingStoreBuffered defer:NO];
        _TtC10TabSidebar17SidebarHeaderView *cornerHeader = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 550, 128, 50)];
        NSStackView *cornerRow = [[NSStackView alloc] initWithFrame:NSMakeRect(18, 7, 104, 34)];
        _TtC5ARCUI21WindowStandardButtons *lights = [[_TtC5ARCUI21WindowStandardButtons alloc] initWithFrame:NSMakeRect(0, 0, 60, 34)];
        [cornerRow addSubview:lights];
        [cornerHeader addSubview:cornerRow];

        DPTestFlippedSidebar *sidebar = [[DPTestFlippedSidebar alloc] initWithFrame:NSMakeRect(0, 0, 220, 600)];
        _TtC10TabSidebar17SidebarHeaderView *sbHeader = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 220, 52)];
        NSStackView *sbRow = [[NSStackView alloc] initWithFrame:NSMakeRect(18, 9, 166, 34)];
        _TtC5ARCUI21WindowStandardButtons *sbLights = [[_TtC5ARCUI21WindowStandardButtons alloc] initWithFrame:NSMakeRect(0, 0, 60, 34)];
        sbLights.hidden = YES;
        NSButton *workspaceBtn = [[NSButton alloc] initWithFrame:NSMakeRect(68, 4, 80, 26)];
        [sbRow addSubview:sbLights];
        [sbRow addSubview:workspaceBtn];
        [sbHeader addSubview:sbRow];
        _TtC10TabSidebar26SidebarContainerFooterView *footer =
            [[_TtC10TabSidebar26SidebarContainerFooterView alloc] initWithFrame:NSMakeRect(0, 560, 220, 40)];
        [sidebar addSubview:sbHeader];
        [sidebar addSubview:footer];

        _TtC6Window20ContentContainerView *cont = [[_TtC6Window20ContentContainerView alloc] initWithFrame:NSMakeRect(220, 6, 674, 588)];
        _TtC11ContentPane15ContentPaneView *cp = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:NSMakeRect(0, 0, 674, 588)];
        _TtC13NavigationBar17NavigationBarView *cb = [[_TtC13NavigationBar17NavigationBarView alloc] initWithFrame:NSMakeRect(0, 0, 674, 42)];
        NSView *cpage = [[NSView alloc] initWithFrame:NSMakeRect(0, 42, 674, 546)];
        [cp addSubview:cb];
        [cp addSubview:cpage];
        [cont addSubview:cp];

        [cwin.contentView addSubview:sidebar];
        [cwin.contentView addSubview:cont];
        [cwin.contentView addSubview:cornerHeader];

        DPHideToolbar.on = NO;
        DPHideToolbar.progress = 0;
        [cp layout];
        [cornerHeader layout];
        [sbHeader layout];
        NSRect closeRect = DPCloseButtonInWindow(lights);
        CHECK(fabs(NSMinX(closeRect) - 18) < 0.5 && fabs(NSMinY(closeRect) - 19) < 0.5,
              "window buttons stay at stock (18, 19) when Hide Toolbar is off");
        CHECK(NSEqualRects(sbRow.frame, NSMakeRect(18, 9, 166, 34)), "sidebar header row stays at stock frame when Hide Toolbar is off");

        DPHideToolbar.on = YES;
        DPHideToolbar.progress = 1;
        DPRelayoutPanes();
        closeRect = DPCloseButtonInWindow(lights);
        CHECK(fabs(NSMinX(closeRect) - 14) < 0.5 && fabs(NSMinY(closeRect) - 14) < 0.5,
              "window buttons corner to (14, 14) when Hide Toolbar is on");
        CHECK(NSEqualRects(sbRow.frame, NSMakeRect(18, 14, 166, 34)), "sidebar header row lifts by 5pt to align with cornered buttons");
        [cornerHeader layout];
        [sbHeader layout];
        closeRect = DPCloseButtonInWindow(lights);
        CHECK(fabs(NSMinX(closeRect) - 14) < 0.5 && fabs(NSMinY(closeRect) - 14) < 0.5,
              "repeated corner header layout does not double-shift window buttons");
        CHECK(NSEqualRects(sbRow.frame, NSMakeRect(18, 14, 166, 34)), "repeated sidebar header layout does not double-lift row");

        DPToolbarHover *ch = [DPToolbarHover forPane:cp];
        ch.revealed = YES;
        ch.progress = 1;
        [cp layout];
        [cornerHeader layout];
        closeRect = DPCloseButtonInWindow(lights);
        CHECK(fabs(NSMinX(closeRect) - 14) < 0.5 && fabs(NSMinY(closeRect) - 14) < 0.5,
              "window buttons stay cornered during hover reveal");
        ch.revealed = NO;
        ch.progress = 0;

        gBesideSidebar = YES;
        DPShowToolbarWithSidebar.on = YES;
        ch.inPlace = YES;
        ch.inPlaceProgress = 1;
        [cp layout];
        closeRect = DPCloseButtonInWindow(lights);
        CHECK(fabs(NSMinX(closeRect) - 18) < 0.5 && fabs(NSMinY(closeRect) - 19) < 0.5,
              "window buttons return to stock (18, 19) when Show Toolbar with Sidebar keeps toolbar in place");
        CHECK(NSEqualRects(sbRow.frame, NSMakeRect(18, 9, 166, 34)),
              "sidebar header row returns to stock when toolbar is kept in place");
        gBesideSidebar = NO;
        ch.inPlace = NO;
        ch.inPlaceProgress = 0;
        [cp layout];
        closeRect = DPCloseButtonInWindow(lights);
        CHECK(fabs(NSMinX(closeRect) - 14) < 0.5 && fabs(NSMinY(closeRect) - 14) < 0.5,
              "window buttons corner back to (14, 14) when toolbar hides again");
        CHECK(NSEqualRects(sbRow.frame, NSMakeRect(18, 14, 166, 34)),
              "sidebar header row lifts back to (18, 14) when toolbar hides again");
        DPShowToolbarWithSidebar.on = NO;

        DPHideToolbar.on = NO;
        DPHideToolbar.progress = 0;
        DPRelayoutPanes();
        CHECK(NSEqualRects(cornerRow.frame, NSMakeRect(18, 7, 104, 34)), "corner row restores exact stock frame when Hide Toolbar turns off");
        CHECK(NSEqualRects(sbRow.frame, NSMakeRect(18, 9, 166, 34)), "sidebar row restores exact stock frame when Hide Toolbar turns off");

        NSWindow *nwin = [[DPVisibleWindow alloc] initWithContentRect:NSMakeRect(200, 200, 900, 600)
                                                     styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
                                                       backing:NSBackingStoreBuffered defer:NO];
        _TtC10TabSidebar17SidebarCornerView *corner = [[_TtC10TabSidebar17SidebarCornerView alloc] initWithFrame:NSMakeRect(0, 550, 128, 50)];
        _TtC10TabSidebar17SidebarHeaderView *nHeader = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:corner.bounds];
        NSStackView *nRow = [[NSStackView alloc] initWithFrame:NSMakeRect(18, 9, 104, 34)];
        _TtC5ARCUI21WindowStandardButtons *nLights = [[_TtC5ARCUI21WindowStandardButtons alloc] initWithFrame:NSMakeRect(0, 0, 60, 34)];
        [nRow addSubview:nLights];
        [nHeader addSubview:nRow];
        [corner addSubview:nHeader];
        _TtC10TabSidebar26SidebarContainerFooterView *nFooter =
            [[_TtC10TabSidebar26SidebarContainerFooterView alloc] initWithFrame:NSMakeRect(-200, 560, 190, 40)];
        _TtC6Window20ContentContainerView *ncont = [[_TtC6Window20ContentContainerView alloc] initWithFrame:NSMakeRect(6, 6, 888, 588)];
        _TtC11ContentPane15ContentPaneView *ncp = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:NSMakeRect(0, 0, 888, 588)];
        _TtC13NavigationBar17NavigationBarView *nbar = [[_TtC13NavigationBar17NavigationBarView alloc] initWithFrame:NSMakeRect(0, 0, 888, 42)];
        NSView *npage = [[NSView alloc] initWithFrame:NSMakeRect(0, 42, 888, 546)];
        [ncp addSubview:nbar];
        [ncp addSubview:npage];
        [ncont addSubview:ncp];
        [nwin.contentView addSubview:nFooter];
        [nwin.contentView addSubview:ncont];
        [nwin.contentView addSubview:corner];
        NSPoint overCorner = NSMakePoint(64, 575);
        BOOL (^underCorner)(void) = ^BOOL {
            NSView *hit = [nwin.contentView hitTest:overCorner];
            return hit && ![hit isDescendantOf:corner];
        };

        gBesideSidebar = NO;  // The sidebar is closed: the page starts at the window's edge, under the corner.
        DPHideToolbar.on = NO;
        DPHideToolbar.progress = 0;
        [ncp layout];
        [nHeader layout];
        CHECK(corner.alphaValue == 1 && [corner hitTest:overCorner] != nil && NSEqualRects(nRow.frame, NSMakeRect(18, 9, 104, 34)),
              "1.61: with Hide Toolbar off the corner is as Dia shows it");
        DPHideToolbar.on = YES;
        DPHideToolbar.progress = 1;
        DPRelayoutPanes();
        [ncp layout];
        [nHeader layout];
        CHECK(nbar.alphaValue == 0 && corner.alphaValue == 0, "1.61 sidebar closed: the corner's lights and toggle hide with the toolbar");
        CHECK([corner hitTest:overCorner] == nil && underCorner(), "1.61 sidebar closed: the hidden corner takes no clicks, the page under it does");
        NSRect c = DPCloseButtonInWindow(nLights);
        CHECK(fabs(NSMinX(c) - DPTopTabsButtonInset) < 0.5 && fabs(NSMinY(c) - DPTopTabsButtonInset) < 0.5,
              "1.61 sidebar closed: the corner's buttons sit in the 14 pt window corner, where the open sidebar puts them");
        CHECK(DPHideToolbar.verify(&DPHideToolbar) == nil, "1.61 sidebar closed: Hide Toolbar's verify passes with the corner's buttons cornered");

        DPToolbarHover *nh = [DPToolbarHover forPane:ncp];
        nh.revealed = YES;
        for (CGFloat step = 0.25; step <= 1; step += 0.25) {
            nh.progress = step;
            DPApplyToolbarOpacity(nh);
            CHECK(fabs(corner.alphaValue - nbar.alphaValue) < 0.001 && fabs(nbar.alphaValue - step) < 0.001, "1.61: the corner fades in with the toolbar, frame by frame");
        }
        CHECK([corner hitTest:overCorner] != nil, "1.61: the revealed corner's toggle takes clicks");
        nh.revealed = NO;
        nh.progress = 0;
        DPApplyToolbarOpacity(nh);
        CHECK(corner.alphaValue == 0 && [corner hitTest:overCorner] == nil, "1.61: the corner hides again with the toolbar");

        NSView *siteButton = [[NSView alloc] initWithFrame:NSMakeRect(300, 0, 30, 42)];
        [nbar addSubview:siteButton];
        _TtC13NavigationBar31WebsitePermissionRequestPopover *prompt = [_TtC13NavigationBar31WebsitePermissionRequestPopover new];
        [prompt showRelativeToRect:siteButton.bounds ofView:siteButton preferredEdge:NSMaxYEdge];
        CHECK(prompt.opened && nbar.alphaValue == 1 && corner.alphaValue == 1 && [corner hitTest:overCorner] != nil,
              "1.61: a permission prompt reveals the toolbar and the corner with it");
        [prompt popoverDidClose:nil];
        CHECK(nbar.alphaValue == 0 && corner.alphaValue == 0 && [corner hitTest:overCorner] == nil, "1.61: closing the prompt hides both again");
        [siteButton removeFromSuperview];

        gBesideSidebar = YES;
        ncont.frame = NSMakeRect(190, 6, 704, 588);
        [ncp layout];
        CHECK(corner.alphaValue == 1 && [corner hitTest:overCorner] != nil, "1.61: opening the sidebar with the toolbar hidden shows the lights");
        c = DPCloseButtonInWindow(nLights);
        CHECK(fabs(NSMinX(c) - DPTopTabsButtonInset) < 0.5 && fabs(NSMinY(c) - DPTopTabsButtonInset) < 0.5,
              "1.61: the corner's buttons do not move when the sidebar opens or closes");
        gBesideSidebar = NO;
        ncont.frame = NSMakeRect(6, 6, 888, 588);
        [ncp layout];
        CHECK(corner.alphaValue == 0, "1.61: closing it again hides the corner");
        c = DPCloseButtonInWindow(nLights);
        CHECK(fabs(NSMinX(c) - DPTopTabsButtonInset) < 0.5 && fabs(NSMinY(c) - DPTopTabsButtonInset) < 0.5,
              "1.61: the corner's buttons do not move when the sidebar opens or closes");

        DPHideToolbar.on = NO;
        DPHideToolbar.progress = 0;
        DPRelayoutPanes();
        [ncp layout];
        [nHeader layout];
        CHECK(corner.alphaValue == 1 && [corner hitTest:overCorner] != nil && NSEqualRects(nRow.frame, NSMakeRect(18, 9, 104, 34)) && !underCorner(),
              "1.61: Hide Toolbar off gives the corner Dia's alpha, clicks and frame back");

        [nFooter removeFromSuperview];
        CHECK(!DPTabsAtTop(nwin) && [DPTabLayout() isEqualToString:@"vertical"],
              "1.63 footerless sidebar: window still reads as vertical sidebar layout, not top tabs");
        DPShowToolbarWithTopTabs.on = YES;
        DPHideToolbar.on = YES;
        DPHideToolbar.progress = 1;
        gBesideSidebar = NO;
        [ncp layout];
        CHECK(nbar.alphaValue == 0 && corner.alphaValue == 0 && DPHideToolbar.verify(&DPHideToolbar) == nil,
              "1.63 footerless sidebar: Show Toolbar with Top Tabs does not keep toolbar or corner visible");
        DPShowToolbarWithTopTabs.on = NO;
        DPHideToolbar.on = NO;
        DPHideToolbar.progress = 0;
        DPRelayoutPanes();
        [ncp layout];
        [nHeader layout];

        if (failures) return 1;
        puts("PASS: Hide Toolbar overshoot, focus reveal, and Keep Bookmarks Bar");
    }
    return 0;
}
