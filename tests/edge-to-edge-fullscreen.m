#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import "StdPatch/StdPatch.h"
#import "SafeMode/SafeMode.h"
#import "Patches/EdgeToEdge/EdgeToEdge.h"

BOOL DPTesting = YES;
DPLaunchMode DPCurrentLaunch;
BOOL DPPaused;
DPPatch DPWindowCorners, DPHideTrafficLights, DPWindowControlsInSidebar, DPHideSidebarButton;
static CGFloat gWindowCornerGrowth;
CGFloat DPWindowCornerGrowth(NSWindow *window) {
    return window && DPWindowCorners.on && !DPWindowFullScreen(window) ? gWindowCornerGrowth : 0;
}
BOOL DPTabsAtTop(NSWindow *window) { return NO; }
BOOL DPAnimating(void) { return NO; }

@interface _TtC6Window14PlatformWindow : NSWindow
@property CGFloat fakeCornerRadius;
@property NSWindowStyleMask fakeStyleMask;
@property BOOL useFakeStyleMask;
@end
@implementation _TtC6Window14PlatformWindow
- (BOOL)isVisible { return YES; }
- (CGFloat)_cornerRadius { return self.fakeCornerRadius; }
- (void)_setCornerRadius:(CGFloat)radius { self.fakeCornerRadius = radius; }
- (void)_updateWindowCornerMask {}
- (NSWindowStyleMask)styleMask { return self.useFakeStyleMask ? self.fakeStyleMask : [super styleMask]; }
- (void)setStyleMask:(NSWindowStyleMask)mask {
    if (self.useFakeStyleMask) self.fakeStyleMask = mask;
    else [super setStyleMask:mask];
}
@end

@interface _TtC6Window20ContentContainerView : NSView {
@public
    CGFloat cornerRadius;
}
@property BOOL syncsLayerRadiusInLayout;
@end
@implementation _TtC6Window20ContentContainerView
- (void)layout {
    if (self.syncsLayerRadiusInLayout) DPRoundedContent(self).layer.cornerRadius = self->cornerRadius;
}
- (void)updateLayer {}
@end

@interface DPTestFlippedView : NSView
@end
@implementation DPTestFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface _TtC5ARCUI11FlippedView : NSView
@end
@implementation _TtC5ARCUI11FlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface _TtC15TabPresentation24TabPaneDropContainerView : NSView
@end
@implementation _TtC15TabPresentation24TabPaneDropContainerView
- (BOOL)isFlipped { return YES; }
@end

@interface _TtC15TabPresentation20WorkspacePlatterView : _TtC5ARCUI11FlippedView
@end
@implementation _TtC15TabPresentation20WorkspacePlatterView
@end

@interface _TtC5ARCUI10ShadowView : NSView
@end
@implementation _TtC5ARCUI10ShadowView
- (void)layout {}
@end

@interface _TtC13NavigationBar17NavigationBarView : NSView
@end
@implementation _TtC13NavigationBar17NavigationBarView
@end

@interface _TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView : NSView
@end
@implementation _TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView
@end

@interface _TtC10TabSidebar17SidebarHeaderView : NSView
@end
static int headerLayouts;
@implementation _TtC10TabSidebar17SidebarHeaderView
- (void)layout { headerLayouts++; }
@end

@interface _TtC10TabSidebar17SidebarCornerView : NSView
@end
@implementation _TtC10TabSidebar17SidebarCornerView
@end

typedef struct CACornerRadii { CGSize topLeft, topRight, bottomRight, bottomLeft; } CACornerRadii;

@interface CALayer (DPTestCornerRadii)
@property CACornerRadii cornerRadii;
@end

// Dia 1.62's PaneFrameView resets its clip's corners in its own layout and updateLayer passes.
@interface _TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView : NSView
@property BOOL resetsClipOnLayout;
@end
@implementation _TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView
- (void)resetClip {
    if (!self.resetsClipOnLayout) return;
    for (NSView *sub in self.subviews) {
        if (!sub.layer.masksToBounds) continue;
        sub.layer.cornerRadius = 12;
        sub.layer.maskedCorners = DPLeftCorners | DPRightCorners;
        sub.layer.cornerCurve = kCACornerCurveCircular;
        if ([sub.layer respondsToSelector:@selector(setCornerRadii:)]) sub.layer.cornerRadii = (CACornerRadii){0};
    }
}
- (void)layout { [self resetClip]; }
- (void)updateLayer { [self resetClip]; }
@end

CGFloat DPRowLift(NSRect row, NSRect toolbar, CGFloat moved);

static int failures;

static void Check(BOOL ok, NSString *what) {
    if (ok) return;
    failures++;
    printf("FAIL: %s\n", what.UTF8String);
}

static void DrainMain(void) {
    __block BOOL done = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ done = YES; });
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:1.0];
    while (!done && until.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}

static _TtC6Window14PlatformWindow *MakeWindow(NSSize size, BOOL fullScreen) {
    _TtC6Window14PlatformWindow *window = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, size.width, size.height)
                                                                                         styleMask:NSWindowStyleMaskTitled
                                                                                           backing:NSBackingStoreBuffered
                                                                                             defer:NO];
    window.useFakeStyleMask = YES;
    window.fakeStyleMask = NSWindowStyleMaskTitled | (fullScreen ? NSWindowStyleMaskFullScreen : 0);
    window.fakeCornerRadius = 16;
    window.releasedWhenClosed = NO;
    return window;
}

static void SetFullScreen(_TtC6Window14PlatformWindow *window, BOOL fullScreen) {
    window.fakeStyleMask = NSWindowStyleMaskTitled | (fullScreen ? NSWindowStyleMaskFullScreen : 0);
}

typedef struct {
    _TtC6Window20ContentContainerView *container;
    NSView *rounded, *bar, *chatHost;
} Fixture;

static Fixture MakeFixture(_TtC6Window14PlatformWindow *window, NSRect frame) {
    Fixture f = {0};
    f.container = [[_TtC6Window20ContentContainerView alloc] initWithFrame:frame];
    f.container->cornerRadius = 10;
    f.rounded = [[NSView alloc] initWithFrame:f.container.bounds];
    f.rounded.wantsLayer = YES;
    f.rounded.layer.masksToBounds = YES;
    f.rounded.layer.cornerRadius = 10;
    f.rounded.layer.cornerCurve = kCACornerCurveCircular;
    f.bar = [[_TtC13NavigationBar17NavigationBarView alloc] initWithFrame:NSMakeRect(0, NSHeight(f.container.bounds) - 40, NSWidth(f.container.bounds), 40)];
    [f.rounded addSubview:f.bar];
    NSView *chatRoot = [[NSView alloc] initWithFrame:f.rounded.bounds];
    f.chatHost = [[NSView alloc] initWithFrame:NSMakeRect(NSWidth(f.rounded.bounds) - 330, 10, 320, NSHeight(f.rounded.bounds) - 20)];
    f.chatHost.wantsLayer = YES;
    f.chatHost.layer.masksToBounds = YES;
    f.chatHost.layer.cornerRadius = 10;
    f.chatHost.hidden = YES;
    [chatRoot addSubview:f.chatHost];
    [f.rounded addSubview:chatRoot];
    [f.container addSubview:f.rounded];
    [window.contentView addSubview:f.container];
    f.container.frame = frame;
    return f;
}

static void Relayout(DPPatch *patch) {
    Check(patch->relayout != NULL, [NSString stringWithFormat:@"%@ re-applies the frame when it is toggled", patch->title]);
    if (patch->relayout) patch->relayout();
}

static void SetPatches(BOOL edgeToEdge, BOOL fullScreenOnly) {
    DPEdgeToEdge.on = edgeToEdge;
    DPEdgeToEdge.progress = edgeToEdge ? 1 : 0;
    DPFullScreenOnly.on = fullScreenOnly;
    DPFullScreenOnly.progress = fullScreenOnly ? 1 : 0;
    DPSquareSidebarCorners.on = YES;
    DPSquareSidebarCorners.progress = 1;
    DPWindowCorners.on = NO;
}

static void TestPerWindowIsolation(void) {
    SetPatches(YES, YES);
    _TtC6Window14PlatformWindow *full = MakeWindow(NSMakeSize(1440, 900), YES);
    _TtC6Window14PlatformWindow *plain = MakeWindow(NSMakeSize(900, 600), NO);
    Fixture a = MakeFixture(full, NSMakeRect(220, 6, 1214, 888));
    Fixture b = MakeFixture(plain, NSMakeRect(220, 6, 674, 588));

    Check(DPWindowFullScreen(a.container.window) && !DPWindowFullScreen(b.container.window), @"windows report their own full-screen state");
    Check(DPEdgeToEdgeAmount(a.container) == 1, @"full-screen window is edge-to-edge");
    Check(DPEdgeToEdgeAmount(b.container) == 0, @"windowed window keeps Dia's padding");

    a.container.frame = NSMakeRect(220, 6, 1214, 888);
    b.container.frame = NSMakeRect(220, 6, 674, 588);
    Check(NSEqualRects(a.container.frame, NSMakeRect(220, 0, 1220, 900)), @"full-screen container reaches the edges");
    Check(NSEqualRects(b.container.frame, NSMakeRect(220, 6, 674, 588)), @"windowed container stays where Dia put it");

    SetFullScreen(plain, YES);
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidEnterFullScreenNotification object:plain];
    DrainMain();
    Check(NSEqualRects(b.container.frame, NSMakeRect(220, 0, 680, 600)), @"entering full screen drops the padding");
    Check(NSEqualRects(a.container.frame, NSMakeRect(220, 0, 1220, 900)), @"the other window is untouched");

    SetFullScreen(plain, NO);
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidExitFullScreenNotification object:plain];
    DrainMain();
    Check(NSEqualRects(b.container.frame, NSMakeRect(220, 6, 674, 588)), @"leaving full screen brings the padding back");
}

static void TestScreenSizedWindowTransition(void) {
    SetPatches(YES, YES);
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(1440, 900), NO);
    Fixture f = MakeFixture(window, NSMakeRect(0, 6, 1440, 888));
    Check(NSEqualRects(f.container.frame, NSMakeRect(0, 6, 1440, 888)), @"windowed screen-sized window keeps its padding");

    SetFullScreen(window, YES);
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidEnterFullScreenNotification object:window];
    DrainMain();
    Check(NSEqualRects(f.container.frame, NSMakeRect(0, 0, 1440, 900)), @"a screen-sized window still goes edge-to-edge in full screen");

    SetFullScreen(window, NO);
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidExitFullScreenNotification object:window];
    DrainMain();
    Check(NSEqualRects(f.container.frame, NSMakeRect(0, 6, 1440, 888)), @"and comes back when it leaves full screen");
}

static void TestLiveToggle(void) {
    SetPatches(YES, YES);
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    Fixture f = MakeFixture(window, NSMakeRect(220, 6, 674, 588));
    Check(NSEqualRects(f.container.frame, NSMakeRect(220, 6, 674, 588)), @"starts padded with the option on");

    DPFullScreenOnly.on = NO;
    DPFullScreenOnly.progress = 0;
    Relayout(&DPFullScreenOnly);
    Check(NSEqualRects(f.container.frame, NSMakeRect(220, 0, 680, 600)), @"turning the option off goes edge-to-edge at once");

    DPFullScreenOnly.on = YES;
    DPFullScreenOnly.progress = 1;
    Relayout(&DPFullScreenOnly);
    Check(NSEqualRects(f.container.frame, NSMakeRect(220, 6, 674, 588)), @"turning it back on restores the padding at once");

    DPFullScreenOnly.progress = 0.5;
    Relayout(&DPFullScreenOnly);
    Check(NSEqualRects(f.container.frame, NSMakeRect(220, 3, 677, 594)), @"the ease moves the frame by the same amount");
    DPFullScreenOnly.progress = 1;
    Relayout(&DPFullScreenOnly);
}

static void TestSquareCorners(void) {
    SetPatches(YES, YES);
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    Fixture f = MakeFixture(window, NSMakeRect(220, 6, 674, 588));
    DPRestyleContainer(f.container);
    Check(DPCornersRound(f.rounded.layer, NO) && DPCornersRound(f.rounded.layer, YES), @"windowed: all four corners stay round");

    SetFullScreen(window, YES);
    f.container.frame = NSMakeRect(220, 6, 674, 588);
    DPRestyleContainer(f.container);
    Check(!DPCornersRound(f.rounded.layer, NO) && !DPCornersRound(f.rounded.layer, YES), @"full screen: corners are square");

    SetFullScreen(window, NO);
    f.container.frame = NSMakeRect(220, 6, 674, 588);
    DPRestyleContainer(f.container);
    Check(DPCornersRound(f.rounded.layer, NO) && DPCornersRound(f.rounded.layer, YES), @"back to windowed: corners are round again");

    DPFullScreenOnly.on = NO;
    DPFullScreenOnly.progress = 0;
    f.container.frame = NSMakeRect(220, 6, 674, 588);
    DPRestyleContainer(f.container);
    Check(!DPCornersRound(f.rounded.layer, NO) && DPCornersRound(f.rounded.layer, YES), @"option off: sidebar corners are square again");
}

static void TestChatCard(void) {
    SetPatches(YES, YES);
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(1440, 900), YES);
    Fixture f = MakeFixture(window, NSMakeRect(220, 6, 1214, 888));
    f.chatHost.hidden = NO;
    Check(DPChatCard(f.container) == f.chatHost, @"the side chat is found");
    Check(!DPFullScreen(f.container), @"a chat card container is never treated as full screen");
    f.container.frame = NSMakeRect(220, 6, 1214, 888);
    Check(NSEqualRects(f.container.frame, NSMakeRect(220, 6, 1214, 888)), @"the chat card keeps Dia's padding in full screen");
    DPRestyleContainer(f.container);
    Check(DPCornersRound(f.rounded.layer, NO) && DPCornersRound(f.rounded.layer, YES), @"the chat card keeps round corners in full screen");

    f.chatHost.hidden = YES;
    f.container.frame = NSMakeRect(220, 6, 1214, 888);
    Check(NSEqualRects(f.container.frame, NSMakeRect(220, 0, 1220, 900)), @"closing the chat goes edge-to-edge again");
}

static void TestPopover(void) {
    SetPatches(YES, YES);
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    Fixture f = MakeFixture(window, NSMakeRect(6, 6, 888, 588));
    _TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView *popover =
        [[_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView alloc] initWithFrame:NSMakeRect(100, 500, 200, 200)];
    [window.contentView addSubview:popover];

    popover.frame = NSMakeRect(100, 500, 200, 200);
    Check(NSEqualRects(popover.frame, NSMakeRect(100, 500, 200, 200)), @"windowed: the popover stays where Dia put it");

    SetFullScreen(window, YES);
    f.container.frame = NSMakeRect(6, 6, 888, 588);
    popover.frame = NSMakeRect(100, 500, 200, 200);
    Check(NSEqualRects(popover.frame, NSMakeRect(106, 494, 200, 200)), @"full screen: the popover follows the page");

    SetFullScreen(window, NO);
    f.container.frame = NSMakeRect(6, 6, 888, 588);
    popover.frame = NSMakeRect(106, 494, 200, 200);
    Check(NSEqualRects(popover.frame, NSMakeRect(100, 500, 200, 200)), @"back to windowed: the popover returns to Dia's origin");
}

static void TestPauseTweaks(void) {
    SetPatches(YES, YES);
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    Fixture f = MakeFixture(window, NSMakeRect(220, 6, 674, 588));
    SetFullScreen(window, YES);
    f.container.frame = NSMakeRect(220, 6, 674, 588);
    DPRestyleContainer(f.container);
    Check(!DPCornersRound(f.rounded.layer, NO), @"full screen squares the corners before pausing");

    DPPaused = YES;
    DPEdgeToEdge.on = NO;
    DPEdgeToEdge.progress = 0;
    DPFullScreenOnly.on = NO;
    DPFullScreenOnly.progress = 0;
    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    Relayout(&DPEdgeToEdge);
    Relayout(&DPFullScreenOnly);
    Check(NSEqualRects(f.container.frame, NSMakeRect(220, 6, 674, 588)), @"paused: the frame is Dia's again");
    Check(f.container->cornerRadius == 10, @"paused: the corner radius ivar is Dia's again");
    Check(f.rounded.layer.cornerCurve == kCACornerCurveCircular, @"paused: the corner curve is Dia's again");
    Check(DPCornersRound(f.rounded.layer, NO) && DPCornersRound(f.rounded.layer, YES), @"paused: all four corners are round again");
    DPPaused = NO;
}

static void TestVerify(void) {
    SetPatches(YES, YES);
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    Fixture f = MakeFixture(window, NSMakeRect(220, 6, 674, 588));
    Check(DPFullScreenOnly.verify != NULL, @"the option has a check");
    if (!DPFullScreenOnly.verify) return;
    Check(DPFullScreenOnly.verify(&DPFullScreenOnly) == nil, @"windowed page passes the check");

    // Full screen expands the page, then the window leaves full screen before anything re-applies it.
    SetFullScreen(window, YES);
    f.container.frame = NSMakeRect(220, 6, 674, 588);
    SetFullScreen(window, NO);
    Check([DPFullScreenOnly.verify(&DPFullScreenOnly) isEqual:@"a windowed page is still edge-to-edge"],
          @"an inset windowed page fails the check");

    Relayout(&DPFullScreenOnly);
    Check(DPFullScreenOnly.verify(&DPFullScreenOnly) == nil, @"re-applying the frame clears the check");

    DPFullScreenOnly.on = NO;
    f.container.frame = NSMakeRect(220, 0, 680, 600);
    Check(DPFullScreenOnly.verify(&DPFullScreenOnly) == nil, @"the check stays quiet while the option is off");
    DPFullScreenOnly.on = YES;
    DPEdgeToEdge.on = NO;
    Check(DPFullScreenOnly.verify(&DPFullScreenOnly) == nil, @"the check stays quiet while edge-to-edge is off");
    DPEdgeToEdge.on = YES;
}

static void TestOffLeavesDiaAlone(void) {
    SetPatches(NO, NO);
    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(1440, 900), YES);
    Fixture f = MakeFixture(window, NSMakeRect(220, 6, 1214, 888));
    _TtC5ARCUI10ShadowView *shadow = [[_TtC5ARCUI10ShadowView alloc] initWithFrame:f.rounded.bounds];
    [f.rounded addSubview:shadow];
    f.chatHost.hidden = NO;
    f.rounded.layer.maskedCorners = kCALayerMinXMinYCorner;
    [f.container setFrameSize:NSMakeSize(1000, 800)];
    NSRect dia = f.container.frame;
    [f.container layout];
    [f.container updateLayer];
    [shadow layout];
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidEnterFullScreenNotification object:window];
    DrainMain();
    Check(NSEqualRects(f.container.frame, dia), @"off: a frame Dia set outside setFrame: stays put");
    Check(f.rounded.layer.maskedCorners == kCALayerMinXMinYCorner && !f.rounded.layer.mask, @"off: Dia's masked corners are untouched");
    Check(f.rounded.layer.cornerCurve == kCACornerCurveCircular, @"off: Dia's corner curve is untouched");
    Check(f.chatHost.layer.cornerCurve != kCACornerCurveContinuous, @"off: the chat card's corner curve is untouched");
    CALayer *foreign = [CALayer layer];
    foreign.cornerRadius = 10;
    foreign.mask = [CALayer layer];
    [foreign.mask addSublayer:[CALayer layer]];
    Check(!DPCornersRound(foreign, YES) && !DPCornersRound(foreign, NO), @"a mask Dia built without our two halves doesn't crash the check");
    [f.container removeFromSuperview];
}

static void TestWindowClose(void) {
    SetPatches(YES, YES);
    NSUInteger before = DPContainers.allObjects.count;
    __weak NSView *weakContainer = nil;
    @autoreleasepool {
        _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), YES);
        Fixture f = MakeFixture(window, NSMakeRect(220, 6, 674, 588));
        f.container.frame = NSMakeRect(220, 6, 674, 588);
        weakContainer = f.container;
        Check([DPContainers containsObject:f.container], @"the container is tracked");
        [window close];
        [f.container removeFromSuperview];
    }
    Check(weakContainer == nil, @"a closed window's container is released");
    Check(DPContainers.allObjects.count == before, @"and drops out of the weak table");
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidExitFullScreenNotification object:nil];
    DrainMain();
    Check(DPContainers.allObjects.count == before, @"a late full-screen notification finds nothing to touch");
}

// Every web-content frame set pays this hook, so with nothing on it must not record anything or allocate.
static void TestOffCost(void) {
    SetPatches(NO, NO);
    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    Fixture f = MakeFixture(window, NSMakeRect(220, 6, 674, 588));
    Check(DPRequestedFrame(f.container) == nil, @"off: a page Dia placed without edge-to-edge records no frame");
    Check(![DPContainers containsObject:f.container], @"off: and isn't tracked");
    CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    for (NSUInteger i = 0; i < 20000; i++) f.container.frame = NSMakeRect(220, 6, 674 + (i & 1), 588);
    printf("off_frame_us=%.3f\n", (CFAbsoluteTimeGetCurrent() - start) * 1e6 / 20000);
    Check(DPRequestedFrame(f.container) == nil && ![DPContainers containsObject:f.container],
          @"off: setting 20000 frames still records nothing");
    Check(NSEqualRects(f.container.frame, NSMakeRect(220, 6, 675, 588)), @"off: Dia's frames are untouched");
    [f.container removeFromSuperview];
}

static CGFloat TopOf(NSView *view, NSWindow *window) {
    return NSHeight(window.contentView.bounds) - NSMidY([view convertRect:view.bounds toView:nil]);
}

// #644: in the sidebar layout the header's row (window buttons, sidebar toggle, profile label) sits level with the toolbar
// beside it, so when Edge-to-Edge lifts the toolbar the row must follow it, and be put back exactly when it's off.
static void TestSidebarHeaderFollowsToolbar(void) {
    Check(DPRowLift(NSMakeRect(0, 557, 10, 34), NSMakeRect(0, 560, 10, 40), 6) == 6, @"row lift: up to the toolbar's centre");
    Check(DPRowLift(NSMakeRect(0, 557, 10, 34), NSMakeRect(0, 559, 10, 40), 6) == 5, @"row lift: measured, not the padding");
    Check(DPRowLift(NSMakeRect(0, 557, 10, 34), NSMakeRect(0, 580, 10, 40), 6) == 0, @"row lift: never past the toolbar's own lift");
    Check(DPRowLift(NSMakeRect(0, 557, 10, 34), NSMakeRect(0, 550, 10, 40), 6) == 0, @"row lift: never down");

    SetPatches(NO, NO);
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    Fixture f = MakeFixture(window, NSMakeRect(6, 6, 888, 588));
    f.rounded.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;  // Dia keeps its toolbar at the content's top.
    f.bar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    _TtC10TabSidebar17SidebarHeaderView *header = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 550, 128, 50)];
    NSRect stock = NSMakeRect(18, 7, 104, 34);
    NSStackView *row = [[NSStackView alloc] initWithFrame:stock];
    [header addSubview:row];
    NSView *corner = [[_TtC10TabSidebar17SidebarCornerView alloc] initWithFrame:window.contentView.bounds];
    [window.contentView addSubview:corner];
    [corner addSubview:header];
    [header layout];
    Check(NSEqualRects(row.frame, stock), @"header: off leaves Dia's row alone");
    Check(fabs(TopOf(row, window) - TopOf(f.bar, window)) < 0.01, @"header: the fixture starts with the row level with the toolbar");

    SetPatches(YES, NO);
    [header layout];  // Dia lays the header out before it places the page.
    Check(NSEqualRects(row.frame, stock), @"header: nothing to follow until the toolbar is lifted");
    header.needsLayout = NO;
    f.container.frame = NSMakeRect(6, 6, 888, 588);  // Dia places the page with Edge-to-Edge on.
    Check(header.needsLayout, @"header: lifting the toolbar lays the header out again");
    [header layout];
    CGFloat lifted = 26 - TopOf(f.bar, window);
    Check(fabs(lifted - DPWindowPadding) < 0.01, ([NSString stringWithFormat:@"header: Edge-to-Edge lifted the toolbar by its padding (%.1f)", lifted]));
    Check(fabs(TopOf(row, window) - TopOf(f.bar, window)) < 0.01,
          ([NSString stringWithFormat:@"header: the row follows the toolbar up (row %.1f, toolbar %.1f)", TopOf(row, window), TopOf(f.bar, window)]));
    Check(fabs((NSMinX(stock) - NSMinX(row.frame)) - DPWindowPadding) < 0.01,
          ([NSString stringWithFormat:@"header: the row moves left as far as it went up (x %.1f, stock %.1f)", NSMinX(row.frame), NSMinX(stock)]));
    Check(NSWidth(row.frame) == NSWidth(stock) && NSHeight(row.frame) == NSHeight(stock), @"header: moving the row keeps its size");
    NSRect up = row.frame;
    [header layout];
    Check(NSEqualRects(row.frame, up), @"header: laying out again doesn't lift it twice");
    row.frame = stock;
    [header layout];
    Check(NSEqualRects(row.frame, up), @"header: lifts the row again after Dia puts it back");

    SetPatches(NO, NO);
    header.needsLayout = NO;
    Relayout(&DPEdgeToEdge);
    Check(header.needsLayout, @"header: turning Edge-to-Edge off lays the header out again");
    [header layout];
    Check(NSEqualRects(row.frame, stock), @"header: off puts Dia's exact row frame back");
    [header removeFromSuperview];
    [f.container removeFromSuperview];
}

static void RunMain(NSTimeInterval seconds) {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
}

static NSStackView *AddHeader(NSView *parent, NSRect frame, NSRect row) {
    _TtC10TabSidebar17SidebarHeaderView *header = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:frame];
    NSStackView *stack = [[NSStackView alloc] initWithFrame:row];
    [header addSubview:stack];
    [parent addSubview:header];
    return stack;
}

static NSView *AddPane(Fixture f, NSRect frame) {
    NSView *pane = [[_TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView alloc] initWithFrame:frame];
    NSView *clip = [[NSView alloc] initWithFrame:pane.bounds];
    clip.wantsLayer = YES;
    clip.layer.masksToBounds = YES;
    clip.layer.cornerRadius = 10;
    [pane addSubview:clip];
    [f.rounded addSubview:pane positioned:NSWindowBelow relativeTo:nil];
    return clip;
}

static void TestDia161Headers(void) {
    for (NSView *c in DPFindViews(DPDiaContentContainer)) [c removeFromSuperview];
    SetPatches(NO, NO);
    DPHideTrafficLights.on = NO;
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    NSRect open = NSMakeRect(220, 6, 674, 588), closed = NSMakeRect(6, 6, 888, 588);
    Fixture f = MakeFixture(window, open);
    f.rounded.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    f.bar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    NSView *clip = AddPane(f, f.rounded.bounds);
    NSRect sidebarStock = NSMakeRect(18, 7, 166, 34), cornerStock = NSMakeRect(18, 7, 104, 34);
    NSStackView *sidebarRow = AddHeader(window.contentView, NSMakeRect(0, 550, 220, 50), sidebarStock);
    _TtC10TabSidebar17SidebarCornerView *corner = [[_TtC10TabSidebar17SidebarCornerView alloc] initWithFrame:NSMakeRect(0, 550, 128, 50)];
    [window.contentView addSubview:corner];
    NSStackView *cornerRow = AddHeader(corner, corner.bounds, cornerStock);
    NSView *sidebarHeader = sidebarRow.superview, *cornerHeader = cornerRow.superview;
    [sidebarHeader layout];
    [cornerHeader layout];
    Check(NSEqualRects(f.container.frame, open) && NSEqualRects(cornerRow.frame, cornerStock), @"1.61: off at launch leaves Dia alone");

    SetPatches(YES, NO);
    DPSquareSidebarCorners.on = YES;
    Relayout(&DPEdgeToEdge);
    Check(NSEqualRects(f.container.frame, NSMakeRect(220, 0, 680, 600)), @"1.61: turning on while Dia runs lifts web content it placed while off");
    Check(sidebarHeader.needsLayout && cornerHeader.needsLayout, @"1.61: turning on lays out headers it never saw while on");
    [sidebarHeader layout];
    [cornerHeader layout];
    CGFloat lift = 26 - TopOf(f.bar, window);
    Check(fabs(lift - DPWindowPadding) < 0.01, @"1.61: the toolbar went up by its padding");
    Check(fabs(TopOf(cornerRow, window) - TopOf(f.bar, window)) < 0.01,
          ([NSString stringWithFormat:@"1.61 sidebar open: the corner row follows the toolbar up (row %.1f, toolbar %.1f)", TopOf(cornerRow, window), TopOf(f.bar, window)]));
    Check(NSMinX(cornerRow.frame) == NSMinX(cornerStock) - lift && NSMinX(sidebarRow.frame) == NSMinX(sidebarStock) - lift,
          ([NSString stringWithFormat:@"1.61 sidebar open: both rows move left as far as they went up (corner x %.1f, sidebar x %.1f)", NSMinX(cornerRow.frame), NSMinX(sidebarRow.frame)]));
    Check(fabs(TopOf(sidebarRow, window) - TopOf(f.bar, window)) < 0.01, @"1.61 sidebar open: the sidebar's own row follows too");
    Check(!DPCornersRound(clip.layer, NO) && DPCornersRound(clip.layer, YES), @"1.61 sidebar open: the pane's corners by the sidebar go square, the window side stays round");
    NSView *right = AddPane(f, NSMakeRect(337, 0, 343, 600));
    f.container.frame = open;
    Check(DPCornersRound(right.layer, NO), @"1.61 split: a pane away from the sidebar keeps its round corners");
    [right.superview removeFromSuperview];

    cornerHeader.needsLayout = NO;
    f.container.frame = closed;
    Check(NSEqualRects(f.container.frame, NSMakeRect(0, 0, 900, 600)), @"1.61 sidebar closed: the page fills the window");
    Check(cornerHeader.needsLayout, @"1.61: sliding the toolbar sideways lays the corner header out again");
    [cornerHeader layout];
    Check(fabs(TopOf(cornerRow, window) - TopOf(f.bar, window)) < 0.01,
          ([NSString stringWithFormat:@"1.61 sidebar closed: the corner row follows the toolbar up (row %.1f, toolbar %.1f)", TopOf(cornerRow, window), TopOf(f.bar, window)]));
    Check(NSMinX(cornerRow.frame) == NSMinX(cornerStock) - lift, ([NSString stringWithFormat:@"1.61 sidebar closed: the corner row moves left by lift too (x %.1f)", NSMinX(cornerRow.frame)]));
    Check(fabs(NSMinX([cornerRow convertRect:cornerRow.bounds toView:nil]) - NSMinX([sidebarRow convertRect:sidebarRow.bounds toView:nil])) < 0.5,
          @"1.61: with Edge-to-Edge on, the row's x in the window is equal with sidebar open vs closed");
    Check(!DPCornersRound(clip.layer, NO), @"1.61 sidebar closed: the pane's left corners stay square");

    SetFullScreen(window, YES);
    [cornerHeader layout];
    Check(fabs(TopOf(cornerRow, window) - TopOf(f.bar, window)) < 0.01,
          @"1.61 full screen: the visible corner row stays level with the toolbar");
    f.container.frame = open;
    [cornerHeader layout];
    Check(NSEqualRects(cornerRow.frame, cornerStock), @"1.61 full screen: the open sidebar's row keeps Dia's place");
    SetFullScreen(window, NO);
    f.container.frame = open;
    [cornerHeader layout];
    Check(NSMinX(cornerRow.frame) == NSMinX(cornerStock) - lift, @"1.61 sidebar reopened: the corner row moves left again");
    f.container.frame = closed;
    DPHideTrafficLights.on = YES;
    [cornerHeader layout];
    Check(NSMinX(cornerRow.frame) == NSMinX(cornerStock) && fabs(TopOf(cornerRow, window) - TopOf(f.bar, window)) < 0.01,
          @"1.61 Hide Window Controls: the row still goes up but its x is left to that tweak");
    DPHideTrafficLights.on = NO;

    SetPatches(NO, NO);
    Relayout(&DPEdgeToEdge);
    [sidebarHeader layout];
    [cornerHeader layout];
    Check(NSEqualRects(f.container.frame, closed), @"1.61 off: Dia's exact page frame comes back");
    Check(NSEqualRects(cornerRow.frame, cornerStock) && NSEqualRects(sidebarRow.frame, sidebarStock), @"1.61 off: Dia's exact row frames come back");
    Check(DPCornersRound(clip.layer, NO) && DPCornersRound(clip.layer, YES) && clip.layer.maskedCorners == (DPLeftCorners | DPRightCorners),
          @"1.61 off: the pane's corners are Dia's again");
    [sidebarHeader removeFromSuperview];
    [corner removeFromSuperview];
    [f.container removeFromSuperview];

    SetPatches(YES, NO);
    Fixture g = MakeFixture(window, closed);
    [g.bar removeFromSuperview];
    [window.contentView addSubview:corner];
    NSStackView *row = AddHeader(corner, corner.bounds, cornerStock);
    NSView *header = row.superview;
    g.rounded.frame = g.container.bounds;
    [window.contentView layoutSubtreeIfNeeded];
    Check(NSEqualRects(row.frame, cornerStock), @"1.61 launch: nothing to follow before the toolbar arrives");
    headerLayouts = 0;
    RunMain(0.4);
    if (header.needsLayout) [header layout];
    Check(headerLayouts > 0, @"1.61 launch: the header keeps trying while the lifted page has no toolbar yet");
    g.bar.frame = NSMakeRect(0, NSHeight(g.rounded.bounds) - 40, NSWidth(g.rounded.bounds), 40);
    [g.rounded addSubview:g.bar];  // Nothing tells the header, so only its own retry can line it up.
    RunMain(0.4);
    if (header.needsLayout) [header layout];  // AppKit may already have run it.
    Check(fabs(TopOf(row, window) - TopOf(g.bar, window)) < 0.01,
          ([NSString stringWithFormat:@"1.61 launch: the row lines up with the toolbar that arrived late (row %.1f, toolbar %.1f)", TopOf(row, window), TopOf(g.bar, window)]));
    SetPatches(NO, NO);
    Relayout(&DPEdgeToEdge);
    [header layout];
    [header removeFromSuperview];
    [g.container removeFromSuperview];
    [window close];
}

static void TestSidebarCollapseAndTopTabs(void) {
    for (NSView *c in DPFindViews(DPDiaContentContainer)) [c removeFromSuperview];

    SetPatches(YES, NO);
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    Fixture f = MakeFixture(window, NSMakeRect(220, 6, 674, 588));
    Check(!DPCornersRound(f.rounded.layer, NO) && DPCornersRound(f.rounded.layer, YES), @"sidebar open: left corners square, right round");
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil, @"sidebar open: edge-to-edge verify passes");
    Check(DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil, @"sidebar open: square corners verify passes");

    [CATransaction flush];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.25;
        context.allowsImplicitAnimation = YES;
        f.container->cornerRadius = 10;
        f.container.frame = NSMakeRect(6, 6, 888, 588);
    } completionHandler:nil];
    Check(NSEqualRects(f.container.frame, NSMakeRect(0, 0, 900, 600)), @"sidebar collapse: container expands to full window");
    Check(!DPCornersRound(f.rounded.layer, NO) && DPCornersRound(f.rounded.layer, YES), @"sidebar collapse: left corners stay square, right round");
    Check([f.rounded.layer animationForKey:@"cornerRadii"] == nil, @"sidebar collapse: no mid-slide cornerRadii animation");

    f.container->cornerRadius = 10;
    f.container.syncsLayerRadiusInLayout = YES;
    [f.container layout];
    Check(f.container->cornerRadius == 16 && f.rounded.layer.cornerRadius == 16,
          @"sidebar collapse: layout restores 16pt cornerRadius after Dia resets ivar");
    f.container.syncsLayerRadiusInLayout = NO;
    f.container->cornerRadius = 10;
    f.rounded.layer.cornerRadius = 10;
    [f.container layout];
    Check(f.container->cornerRadius == 16 && f.rounded.layer.cornerRadius == 16,
          @"sidebar collapse: layout restores both ivar and layer cornerRadius without Dia syncing the layer");
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil, @"sidebar collapse: edge-to-edge verify passes");
    Check(DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil, @"sidebar collapse: square corners verify passes");

    DrainMain();
    for (int i = 0; i < 6; i++) {
        for (int j = 0; j < (i < 4 ? 3 : 2); j++) [f.container layout];
        f.container->cornerRadius = 10;
        f.rounded.layer.cornerRadius = 10;
        f.container.frame = NSMakeRect(220, 6, 674, 588);
    }
    Check(NSEqualRects(f.container.frame, NSMakeRect(220, 0, 680, 600)) && f.rounded.layer.cornerRadius == 16,
          @"sidebar reopen: repeated layouts interleaved with frame updates do not exhaust DPMayAdjust");
    DrainMain();
    f.container.frame = NSMakeRect(6, 6, 888, 588);

    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    Relayout(&DPSquareSidebarCorners);
    Check(DPCornersRound(f.rounded.layer, NO), @"sidebar collapsed + square corners off: left corners are round");
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil && DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil,
          @"sidebar collapsed + square corners off: verifies pass");

    SetFullScreen(window, YES);
    f.container.frame = NSMakeRect(6, 6, 888, 588);
    Check(!DPCornersRound(f.rounded.layer, NO), @"sidebar collapsed + full screen + square corners off: left corners square at monitor edge");
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil && DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil,
          @"sidebar collapsed + full screen + square corners off: verifies pass");
    [f.container removeFromSuperview];
    [window close];

    SetPatches(YES, NO);
    _TtC6Window14PlatformWindow *topWindow = MakeWindow(NSMakeSize(900, 600), NO);
    Fixture unflipped = MakeFixture(topWindow, NSMakeRect(6, 6, 888, 552));
    Check(!DPSidebarPage(unflipped.container), @"top tabs (unflipped): not treated as sidebar page");
    Check(DPCornersRound(unflipped.rounded.layer, NO) && DPCornersRound(unflipped.rounded.layer, YES),
          @"top tabs (unflipped): corners below 42pt tab strip stay round");
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil && DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil,
          @"top tabs (unflipped): verifies pass");
    [unflipped.container removeFromSuperview];

    DPTestFlippedView *flippedHost = [[DPTestFlippedView alloc] initWithFrame:topWindow.contentView.bounds];
    [topWindow.contentView addSubview:flippedHost];
    Fixture flipped = MakeFixture(topWindow, NSMakeRect(6, 42, 888, 552));
    [flippedHost addSubview:flipped.container];
    flipped.container.frame = NSMakeRect(6, 42, 888, 552);
    Check(!DPSidebarPage(flipped.container), @"top tabs (flipped): not treated as sidebar page");
    Check(DPCornersRound(flipped.rounded.layer, NO) && DPCornersRound(flipped.rounded.layer, YES),
          @"top tabs (flipped): corners below 42pt tab strip stay round");
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil && DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil,
          @"top tabs (flipped): verifies pass");
    [flipped.container removeFromSuperview];
    [topWindow close];
}

typedef struct {
    _TtC6Window20ContentContainerView *container;
    _TtC15TabPresentation24TabPaneDropContainerView *drop;
    _TtC15TabPresentation20WorkspacePlatterView *platter;
    _TtC5ARCUI11FlippedView *page;
    NSView *rounded;
} PageFixture;

static PageFixture MakePageFixture(_TtC6Window14PlatformWindow *window, NSRect containerFrame, NSRect pageFrame) {
    PageFixture f = {0};
    f.container = [[_TtC6Window20ContentContainerView alloc] initWithFrame:containerFrame];
    f.container->cornerRadius = 10;
    [window.contentView addSubview:f.container];
    f.drop = [[_TtC15TabPresentation24TabPaneDropContainerView alloc] initWithFrame:f.container.bounds];
    [f.container addSubview:f.drop];
    f.platter = [[_TtC15TabPresentation20WorkspacePlatterView alloc] initWithFrame:f.drop.bounds];
    f.platter.wantsLayer = YES;
    f.platter.layer.masksToBounds = YES;
    f.platter.layer.cornerRadius = 17;
    f.platter.hidden = YES;
    [f.drop addSubview:f.platter];
    f.page = [[_TtC5ARCUI11FlippedView alloc] initWithFrame:pageFrame];
    [f.drop addSubview:f.page];
    NSView *pane = [[_TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView alloc] initWithFrame:f.page.bounds];
    [f.page addSubview:pane];
    f.rounded = [[NSView alloc] initWithFrame:pane.bounds];
    f.rounded.wantsLayer = YES;
    f.rounded.layer.masksToBounds = YES;
    f.rounded.layer.cornerRadius = 12;
    f.rounded.layer.cornerCurve = kCACornerCurveCircular;
    [pane addSubview:f.rounded];
    f.container.frame = containerFrame;
    f.page.frame = pageFrame;  // Dia sets the padded page frame after inserting it.
    pane.frame = f.page.bounds;
    f.rounded.frame = pane.bounds;
    return f;
}

// Settles Dia's run loop so DPMayAdjust's per-turn count starts over, then re-applies the frames like a toggle does.
static void Reapply(void) {
    RunMain(0.02);
    Relayout(&DPEdgeToEdge);
}

static void SetWindowCorners(BOOL on, CGFloat growth) {
    DPWindowCorners.on = on;
    gWindowCornerGrowth = growth;
    Reapply();
}

// #753: Window Corners resizes the window, and Dia 1.62's page clips at 12 pt inside a container that reports 10 pt, so the page's
// corners must stay concentric with the window from their own stock radius, and come back exactly.
static void TestDia162WindowCorners(void) {
    for (NSView *c in DPFindViews(DPDiaContentContainer)) [c removeFromSuperview];
    SetPatches(NO, NO);
    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    PageFixture f = MakePageFixture(window, NSMakeRect(220, 0, 680, 600), NSMakeRect(0, 5, 675, 595));
    Check(f.rounded.layer.cornerRadius == 12 && f.container->cornerRadius == 10, @"1.62 window corners: Dia starts at 12 and 10");
    Check(DPVerifyWindowPageCorners(window) == nil, @"1.62 window corners: untouched page passes the check");

    SetWindowCorners(YES, 10);
    Check(f.rounded.layer.cornerRadius == 22, ([NSString stringWithFormat:@"1.62 window corners: a 26 pt window rounds the page to 22 (%.1f)", f.rounded.layer.cornerRadius]));
    Check(f.container->cornerRadius == 20, @"1.62 window corners: the container's radius grows by the same 10");
    Check(f.platter.layer.cornerRadius == 27, @"1.62 window corners: the hidden platter grows with the window, ready for a split");
    Check(DPVerifyWindowPageCorners(window) == nil, @"1.62 window corners: concentric page passes the check");
    f.rounded.layer.cornerRadius = 12;
    Check([DPVerifyWindowPageCorners(window) isEqual:@"web page corners aren’t concentric with the window"], @"1.62 window corners: Dia's radius under a 26 pt window fails the check");
    Reapply();
    Check(f.rounded.layer.cornerRadius == 22 && DPVerifyWindowPageCorners(window) == nil, @"1.62 window corners: laying out again puts the concentric radius back");

    SetWindowCorners(YES, 1);
    Check(f.rounded.layer.cornerRadius == 13, ([NSString stringWithFormat:@"1.62 window corners: a 17 pt window grows the page to 13, not down to 11 (%.1f)", f.rounded.layer.cornerRadius]));
    Check(DPVerifyWindowPageCorners(window) == nil, @"1.62 window corners: 17 pt passes the check");

    SetWindowCorners(YES, -6);
    Check(f.rounded.layer.cornerRadius == 6 && f.container->cornerRadius == 4, ([NSString stringWithFormat:@"1.62 window corners: a 10 pt window rounds the page to 6 (%.1f)", f.rounded.layer.cornerRadius]));
    Check(DPVerifyWindowPageCorners(window) == nil, @"1.62 window corners: 10 pt passes the check");

    SetWindowCorners(YES, -16);
    Check(f.rounded.layer.cornerRadius == 0 && f.container->cornerRadius == 0, @"1.62 window corners: a square window squares the page");
    Check(DPRoundedContent(f.container) == f.rounded, @"1.62 window corners: a square page is still found");
    Check(DPVerifyWindowPageCorners(window) == nil, @"1.62 window corners: a square window passes the check");
    SetWindowCorners(YES, 10);
    Check(f.rounded.layer.cornerRadius == 22, @"1.62 window corners: a square page rounds again from Dia's 12, not from 0");

    DPWindowCorners.on = NO;
    Check([DPVerifyWindowPageCorners(window) isEqual:@"web page corners keep the chosen radius"], @"1.62 window corners off: a page still at the chosen radius fails the check");
    SetWindowCorners(NO, 10);
    Check(f.rounded.layer.cornerRadius == 12 && f.container->cornerRadius == 10, @"1.62 window corners off: Dia's 12 and 10 come back");
    Check(f.platter.layer.cornerRadius == 17, @"1.62 window corners off: the platter is Dia's again");
    Check(DPVerifyWindowPageCorners(window) == nil, @"1.62 window corners off: the page passes the check");

    SetWindowCorners(YES, -16);
    SetWindowCorners(NO, -16);
    Check(f.rounded.layer.cornerRadius == 12 && f.container->cornerRadius == 10, @"1.62 window corners: turning off from a square window restores Dia's 12 and 10");

    // Edge-to-Edge adds the 4 pt that closes the padding to the 12 pt clip, so the page's corner meets the window's.
    SetPatches(YES, NO);
    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    SetWindowCorners(YES, 10);
    Check(f.rounded.layer.cornerRadius == 26 && f.container->cornerRadius == 26, ([NSString stringWithFormat:@"1.62 edge-to-edge + window corners: a 26 pt window rounds the page to 26 (%.1f)", f.rounded.layer.cornerRadius]));
    Check(DPVerifyWindowPageCorners(window) == nil && DPEdgeToEdge.verify(&DPEdgeToEdge) == nil, @"1.62 edge-to-edge + window corners: 26 pt passes the checks");
    SetWindowCorners(YES, -6);
    Check(f.rounded.layer.cornerRadius == 10 && f.container->cornerRadius == 10, @"1.62 edge-to-edge + window corners: a 10 pt window lands the container back on Dia's radius");
    Check(DPVerifyWindowPageCorners(window) == nil, @"1.62 edge-to-edge + window corners: 10 pt passes the check");
    SetWindowCorners(YES, -16);
    Check(f.rounded.layer.cornerRadius == 0 && f.container->cornerRadius == 0, @"1.62 edge-to-edge + window corners: a square window squares the page");
    SetPatches(NO, NO);
    SetWindowCorners(NO, 0);
    Check(f.rounded.layer.cornerRadius == 12 && f.container->cornerRadius == 10, @"1.62 edge-to-edge + window corners: both off restores 12 and 10");

    SetPatches(YES, NO);
    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    SetWindowCorners(YES, -6);
    SetPatches(NO, NO);
    SetWindowCorners(NO, 0);
    Check(f.rounded.layer.cornerRadius == 12 && f.container->cornerRadius == 10, @"1.62 edge-to-edge + 10 pt window: both off restores 12 and 10 though the container never moved");

    gWindowCornerGrowth = 0;
    [f.container removeFromSuperview];
    [window close];
}

typedef struct {
    PageFixture page;
    NSView *left, *right;
} SplitFixture;

// Dia 1.62 clips each pane of a split on its own; the platter behind them shows through between the two.
static SplitFixture MakeSplitFixture(_TtC6Window14PlatformWindow *window) {
    SplitFixture s = {0};
    s.page = MakePageFixture(window, NSMakeRect(220, 0, 680, 600), NSMakeRect(0, 5, 675, 595));
    PageFixture f = s.page;
    CGFloat height = NSHeight(f.page.bounds);
    NSView *leftPane = f.rounded.superview;
    leftPane.frame = NSMakeRect(0, 0, 337, height);
    f.rounded.frame = leftPane.bounds;
    NSView *rightPane = [[_TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView alloc] initWithFrame:NSMakeRect(342, 0, 338, height)];
    s.right = [[NSView alloc] initWithFrame:rightPane.bounds];
    s.right.wantsLayer = YES;
    s.right.layer.masksToBounds = YES;
    s.right.layer.cornerRadius = 12;
    s.right.layer.cornerCurve = kCACornerCurveCircular;
    [rightPane addSubview:s.right];
    [f.page addSubview:rightPane];
    s.left = f.rounded;
    f.platter.hidden = NO;
    f.platter.layer.maskedCorners = DPLeftCorners;
    return s;
}

static BOOL PanesAre(SplitFixture s, CGFloat left, CGFloat right, CGFloat platter) {
    return s.left.layer.cornerRadius == left && s.right.layer.cornerRadius == right && s.page.platter.layer.cornerRadius == platter;
}

// #744: both panes of a Dia 1.62 split round with the window and square only where they meet its edge.
static void TestDia162Split(void) {
    for (NSView *c in DPFindViews(DPDiaContentContainer)) [c removeFromSuperview];
    SetPatches(NO, NO);
    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    SplitFixture s = MakeSplitFixture(window);
    PageFixture f = s.page;
    Check(DPRoundedContent(f.container) == s.left, @"1.62 split: the first pane is the page's rounded content");
    Check(PanesAre(s, 12, 12, 17), @"1.62 split: Dia starts with 12, 12 and a 17 pt platter");

    SetWindowCorners(YES, 10);
    Check(PanesAre(s, 22, 22, 27), ([NSString stringWithFormat:@"1.62 split + window corners: both panes round to 22 and the platter to 27 (%.1f, %.1f, %.1f)",
                                      s.left.layer.cornerRadius, s.right.layer.cornerRadius, f.platter.layer.cornerRadius]));
    Check(f.container->cornerRadius == 20, @"1.62 split + window corners: the container grows by the same 10");
    Check(DPVerifyWindowPageCorners(window) == nil, @"1.62 split + window corners: passes the check");
    SetWindowCorners(YES, -16);
    Check(PanesAre(s, 0, 0, 1), @"1.62 split + a square window: both panes go square and the platter to 1");
    Check(DPVerifyWindowPageCorners(window) == nil, @"1.62 split + a square window: passes the check");
    SetWindowCorners(YES, 10);
    Check(PanesAre(s, 22, 22, 27), @"1.62 split + window corners: a square split rounds again from Dia's radii");
    SetWindowCorners(NO, 0);
    Check(PanesAre(s, 12, 12, 17), @"1.62 split + window corners off: 12, 12 and 17 come back");
    Check(f.container->cornerRadius == 10 && DPVerifyWindowPageCorners(window) == nil, @"1.62 split + window corners off: Dia's container radius and the check come back");
    Check(f.platter.layer.maskedCorners == DPLeftCorners && !DPLayerHasSavedRadius(f.platter.layer), @"1.62 split + window corners off: the platter keeps nothing of ours");

    // Square Corners Next to Sidebar squares only the outer corners, so the divider between the panes stays round.
    SetPatches(YES, NO);
    DPSquareSidebarCorners.on = YES;
    DPSquareSidebarCorners.progress = 1;
    Reapply();
    Check(NSEqualRects(f.page.frame, NSMakeRect(0, 0, 680, 600)), @"1.62 split + edge-to-edge: the page fills the drop container");
    Check(PanesAre(s, 16, 16, 17), ([NSString stringWithFormat:@"1.62 split + edge-to-edge: panes close to 16 and the platter stays 17 (%.1f, %.1f, %.1f)",
                                      s.left.layer.cornerRadius, s.right.layer.cornerRadius, f.platter.layer.cornerRadius]));
    Check(!DPCornersRound(s.left.layer, NO) && DPCornersRound(s.left.layer, YES), @"1.62 split by the sidebar: the left pane is square by the sidebar and round at the divider");
    Check(DPCornersRound(s.right.layer, NO) && DPCornersRound(s.right.layer, YES), @"1.62 split by the sidebar: the right pane stays round");
    Check(!DPCornersRound(f.platter.layer, NO), @"1.62 split by the sidebar: the platter is square by the sidebar");
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil && DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil, @"1.62 split by the sidebar: verifies pass");

    SetWindowCorners(YES, 10);
    Check(PanesAre(s, 26, 26, 27), @"1.62 split + edge-to-edge + window corners: panes meet the 26 pt window");
    Check(!DPCornersRound(s.left.layer, NO) && DPCornersRound(s.left.layer, YES) && DPCornersRound(s.right.layer, NO) && DPCornersRound(s.right.layer, YES),
          @"1.62 split + edge-to-edge + window corners: only the sidebar corner is square");
    Check(DPVerifyWindowPageCorners(window) == nil && DPEdgeToEdge.verify(&DPEdgeToEdge) == nil, @"1.62 split + edge-to-edge + window corners: verifies pass");
    typedef _TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView PaneFrame;
    PaneFrame *leftFrame = (PaneFrame *)s.left.superview, *rightFrame = (PaneFrame *)s.right.superview;
    leftFrame.resetsClipOnLayout = YES;
    rightFrame.resetsClipOnLayout = YES;
    [leftFrame layout];
    [rightFrame updateLayer];
    Check(PanesAre(s, 26, 26, 27), ([NSString stringWithFormat:@"1.62 split: the panes' own layout and updateLayer don't leave Dia's 12 (%.1f, %.1f, %.1f)",
                                      s.left.layer.cornerRadius, s.right.layer.cornerRadius, f.platter.layer.cornerRadius]));
    Check(!DPCornersRound(s.left.layer, NO) && DPCornersRound(s.left.layer, YES) && DPCornersRound(s.right.layer, NO) && DPCornersRound(s.right.layer, YES),
          @"1.62 split: the panes keep their square sidebar corner after their own layout");
    Check(DPVerifyWindowPageCorners(window) == nil && DPEdgeToEdge.verify(&DPEdgeToEdge) == nil && DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil,
          @"1.62 split: verifies pass after the panes' own layout");

    s.right.layer.cornerRadius = 12;
    Check(s.left.layer.cornerRadius == 26 && [DPVerifyWindowPageCorners(window) isEqual:@"web page corners aren’t concentric with the window"],
          @"1.62 split: a second pane left at Dia's radius fails the check");
    [rightFrame layout];
    Check(s.right.layer.cornerRadius == 26 && DPVerifyWindowPageCorners(window) == nil, @"1.62 split: the pane's own layout restores its concentric radius");

    SetWindowCorners(NO, 0);
    Check(PanesAre(s, 16, 16, 17), @"1.62 split + edge-to-edge: window corners off leaves only the padding closed");

    SetFullScreen(window, YES);
    Reapply();
    Check(!DPCornersRound(s.left.layer, NO) && DPCornersRound(s.left.layer, YES), @"1.62 split in full screen: the left pane is square at the window's edge and round at the divider");
    Check(DPCornersRound(s.right.layer, NO) && !DPCornersRound(s.right.layer, YES), @"1.62 split in full screen: the right pane is round at the divider and square at the window's edge");
    Check(!DPCornersRound(f.platter.layer, NO), @"1.62 split in full screen: the platter stays square");
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil, @"1.62 split in full screen: edge-to-edge verifies");
    Check(DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil, @"1.62 split in full screen: square corners verify");

    SetFullScreen(window, NO);
    SetPatches(NO, NO);
    Reapply();
    Check(NSEqualRects(f.page.frame, NSMakeRect(0, 5, 675, 595)), @"1.62 split off: Dia's padded page frame returns");
    Check(PanesAre(s, 12, 12, 17), @"1.62 split off: 12, 12 and 17 come back");
    Check(DPCornersRound(s.left.layer, NO) && DPCornersRound(s.left.layer, YES) && DPCornersRound(s.right.layer, NO) && DPCornersRound(s.right.layer, YES),
          @"1.62 split off: every pane corner is round");
    Check(f.platter.layer.maskedCorners == DPLeftCorners && f.platter.layer.mask == nil, @"1.62 split off: the platter's corners are Dia's");
    Check(s.left.layer.cornerCurve == kCACornerCurveCircular && s.right.layer.cornerCurve == kCACornerCurveCircular, @"1.62 split off: the panes' corner curves are Dia's");
    Check(f.container->cornerRadius == 10, @"1.62 split off: the container's radius is Dia's");

    [leftFrame layout];
    [rightFrame updateLayer];
    Check(PanesAre(s, 12, 12, 17) && s.left.layer.maskedCorners == (DPLeftCorners | DPRightCorners) && s.right.layer.maskedCorners == (DPLeftCorners | DPRightCorners),
          @"1.62 split off: the panes' own layout leaves Dia's 12 and every corner alone");
    Check(s.left.layer.cornerCurve == kCACornerCurveCircular && s.right.layer.cornerCurve == kCACornerCurveCircular, @"1.62 split off: the panes' own layout leaves Dia's curve alone");
    Check(!DPLayerHasSavedRadius(s.left.layer) && !DPLayerHasSavedRadius(s.right.layer), @"1.62 split off: the panes' own layout saves nothing of ours");
    leftFrame.resetsClipOnLayout = NO;
    rightFrame.resetsClipOnLayout = NO;

    gWindowCornerGrowth = 0;
    [f.container removeFromSuperview];
    [window close];
}

typedef struct {
    _TtC6Window20ContentContainerView *container;
    _TtC5ARCUI11FlippedView *outerClip;
    _TtC15TabPresentation24TabPaneDropContainerView *drop;
    _TtC15TabPresentation20WorkspacePlatterView *platter;
    _TtC5ARCUI11FlippedView *page;
    NSView *pane, *clip;
} Dia161Fixture;

// Dia 1.61 has the drop container, platter and an unmasked FlippedView too, but ContentContainerView still carries the page padding
// and an outer FlippedView clips the page at its radius. With `again` Dia sets the page's frame once more after the outer view clips.
static Dia161Fixture MakeDia161Fixture(NSView *host, NSRect frame, BOOL again) {
    Dia161Fixture f = {0};
    f.container = [[_TtC6Window20ContentContainerView alloc] initWithFrame:frame];
    f.container->cornerRadius = 10;
    [host addSubview:f.container];
    f.outerClip = [[_TtC5ARCUI11FlippedView alloc] initWithFrame:f.container.bounds];
    f.outerClip.wantsLayer = YES;
    [f.container addSubview:f.outerClip];
    f.drop = [[_TtC15TabPresentation24TabPaneDropContainerView alloc] initWithFrame:f.outerClip.bounds];
    [f.outerClip addSubview:f.drop];
    f.platter = [[_TtC15TabPresentation20WorkspacePlatterView alloc] initWithFrame:f.drop.bounds];
    f.platter.wantsLayer = YES;
    f.platter.layer.masksToBounds = YES;
    f.platter.layer.cornerRadius = 10;
    f.platter.hidden = YES;
    [f.drop addSubview:f.platter];
    f.page = [[_TtC5ARCUI11FlippedView alloc] initWithFrame:f.drop.bounds];
    f.page.wantsLayer = YES;
    f.page.layer.masksToBounds = NO;
    [f.drop addSubview:f.page];
    f.page.frame = f.drop.bounds;  // Before the outer view clips, this looks like Dia 1.62's page view.
    Check(DPRequestedFrame(f.page) != nil, @"1.61 drop container: a frame set before the outer view clips is recorded as a 1.62 page's would be");
    f.outerClip.layer.masksToBounds = YES;
    f.outerClip.layer.cornerRadius = 10;
    f.outerClip.layer.cornerCurve = kCACornerCurveCircular;
    if (again) {
        f.page.frame = f.drop.bounds;
        Check(DPRequestedFrame(f.page) == nil && ![DPContainers containsObject:f.page], @"1.61 drop container: the next frame set on the page forgets the early record");
    }
    f.pane = [[_TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView alloc] initWithFrame:f.page.bounds];
    [f.page addSubview:f.pane];
    f.clip = [[NSView alloc] initWithFrame:f.pane.bounds];
    f.clip.wantsLayer = YES;
    f.clip.layer.masksToBounds = YES;
    f.clip.layer.cornerRadius = 10;
    f.clip.layer.cornerCurve = kCACornerCurveCircular;
    [f.pane addSubview:f.clip];
    f.container.frame = frame;  // Dia places the container once its pane is in.
    Check(DPRequestedFrame(f.page) == nil && ![DPContainers containsObject:f.page], @"1.61 drop container: placing the container forgets an early record on the page");
    f.outerClip.frame = f.container.bounds;
    f.drop.frame = f.outerClip.bounds;
    f.platter.frame = f.drop.bounds;
    if (again) f.page.frame = f.drop.bounds;
    f.pane.frame = f.page.bounds;
    f.clip.frame = f.pane.bounds;
    return f;
}

static NSString *Named(NSString *name, NSString *what) { return [NSString stringWithFormat:@"%@: %@", name, what]; }

// Dia 1.61.0's unmasked FlippedView sits under a clipping one, so it is not the 1.62 page view and ContentContainerView keeps the padding and the frame adjustment.
static void CheckDia161DropContainer(NSString *name, NSRect padded, NSRect full, BOOL sidebar, BOOL again) {
    for (NSView *c in DPFindViews(DPDiaContentContainer)) [c removeFromSuperview];
    SetPatches(YES, NO);
    DPSquareSidebarCorners.on = YES;
    DPSquareSidebarCorners.progress = 1;
    SetWindowCorners(YES, 8);
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    // With top tabs the tab strip is above the page, so Dia's window view is flipped there.
    NSView *host = window.contentView;
    if (!sidebar) {
        host = [[DPTestFlippedView alloc] initWithFrame:window.contentView.bounds];
        [window.contentView addSubview:host];
    }
    Dia161Fixture f = MakeDia161Fixture(host, padded, again);
    Reapply();
    Check(DPPageViewIn(f.container) == nil, Named(name, @"the FlippedView under the outer clip is not taken for the page view"));
    Check(DPRequestedFrame(f.page) == nil && ![DPContainers containsObject:f.page], Named(name, @"the FlippedView under the outer clip is not tracked"));
    Check([DPContainers containsObject:f.container] && DPRequestedFrame(f.container) && NSEqualRects(DPRequestedFrame(f.container).rectValue, padded),
          Named(name, @"ContentContainerView is tracked with Dia's padded frame"));
    Check(NSEqualRects(f.container.frame, full), Named(name, ([NSString stringWithFormat:@"the container closes its padding (%@)", NSStringFromRect(f.container.frame)])));
    Check(DPRoundedContent(f.container) == f.outerClip, Named(name, @"the outer clip is the page's rounded content"));
    Check(f.outerClip.layer.cornerRadius == 24 && f.clip.layer.cornerRadius == 24 && f.container->cornerRadius == 24,
          Named(name, ([NSString stringWithFormat:@"a 24 pt window rounds the outer clip and the pane clip to 24 (%.1f, %.1f, %.1f)",
                                                    f.outerClip.layer.cornerRadius, f.clip.layer.cornerRadius, f.container->cornerRadius])));
    BOOL outerLeft = DPCornersRound(f.outerClip.layer, NO), clipLeft = DPCornersRound(f.clip.layer, NO);
    Check(DPCornersRound(f.outerClip.layer, YES) && DPCornersRound(f.clip.layer, YES), Named(name, @"the right corners stay round"));
    Check(outerLeft == !sidebar && clipLeft == !sidebar, Named(name, sidebar ? @"the left corners by the sidebar are square" : @"the left corners stay round below the tabs"));
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil, Named(name, ([NSString stringWithFormat:@"edge-to-edge verifies (%@)", DPEdgeToEdge.verify(&DPEdgeToEdge)])));
    Check(DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil, Named(name, @"square corners verify"));
    Check(DPVerifyWindowPageCorners(window) == nil, Named(name, ([NSString stringWithFormat:@"window corners verify (%@)", DPVerifyWindowPageCorners(window)])));

    SetPatches(NO, NO);
    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    SetWindowCorners(NO, 0);
    Check(NSEqualRects(f.container.frame, padded), Named(name, ([NSString stringWithFormat:@"off: Dia's padded frame returns (%@)", NSStringFromRect(f.container.frame)])));
    Check(f.outerClip.layer.cornerRadius == 10 && f.clip.layer.cornerRadius == 10 && f.platter.layer.cornerRadius == 10 && f.container->cornerRadius == 10,
          Named(name, ([NSString stringWithFormat:@"off: Dia's 10 comes back (%.1f, %.1f, %.1f, %.1f)", f.outerClip.layer.cornerRadius, f.clip.layer.cornerRadius, f.platter.layer.cornerRadius, f.container->cornerRadius])));
    Check(f.outerClip.layer.cornerCurve == kCACornerCurveCircular && f.clip.layer.cornerCurve == kCACornerCurveCircular, Named(name, @"off: the curves are circular"));
    Check(DPCornersRound(f.outerClip.layer, NO) && DPCornersRound(f.outerClip.layer, YES) && DPCornersRound(f.clip.layer, NO) && DPCornersRound(f.clip.layer, YES),
          Named(name, @"off: every corner is round"));
    Check(!DPLayerHasSavedRadius(f.outerClip.layer) && !DPLayerHasSavedRadius(f.clip.layer), Named(name, @"off: the layers keep nothing of ours"));
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil && DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil && DPVerifyWindowPageCorners(window) == nil,
          Named(name, @"off: verifies pass"));
    gWindowCornerGrowth = 0;
    [f.container removeFromSuperview];
    [window close];
}

// Dia 1.61.0 has the drop container, platter and unmasked FlippedView too; an outer FlippedView clips and ContentContainerView carries the padding.
static void TestDia161DropContainer(void) {
    NSRect sidebarPadded = NSMakeRect(220, 6, 674, 588), sidebarFull = NSMakeRect(220, 0, 680, 600);
    NSRect topPadded = NSMakeRect(6, 42, 888, 552), topFull = NSMakeRect(0, 42, 900, 558);
    CheckDia161DropContainer(@"1.61 drop container, sidebar", sidebarPadded, sidebarFull, YES, YES);
    CheckDia161DropContainer(@"1.61 drop container, top tabs", topPadded, topFull, NO, YES);
    // Without a later frame on the page, the early record is dropped when the container is placed or laid out again.
    CheckDia161DropContainer(@"1.61 drop container, early frame only", sidebarPadded, sidebarFull, YES, NO);
}

// Dia 1.62 moved the padding into a FlippedView inside TabPaneDropContainerView and put a hidden platter in front of it.
static void TestDia162PageView(void) {
    for (NSView *c in DPFindViews(DPDiaContentContainer)) [c removeFromSuperview];
    SetPatches(YES, NO);
    DPSquareSidebarCorners.on = YES;
    DPSquareSidebarCorners.progress = 1;
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    PageFixture f = MakePageFixture(window, NSMakeRect(220, 0, 680, 600), NSMakeRect(0, 5, 675, 595));
    Check(NSEqualRects(f.container.frame, NSMakeRect(220, 0, 680, 600)), @"1.62: ContentContainerView keeps Dia's frame");
    Check(NSEqualRects(f.page.frame, NSMakeRect(0, 0, 680, 600)), @"1.62: padded page view fills the drop container");
    Check(DPRequestedFrame(f.page) && NSEqualRects(DPRequestedFrame(f.page).rectValue, NSMakeRect(0, 5, 675, 595)),
          @"1.62: the page view remembers Dia's padded frame");
    Check(DPPageViewIn(f.container) == f.page, @"1.62: the page view is found inside the content container");
    Check([DPContainers containsObject:f.page] && ![DPContainers containsObject:f.container], @"1.62: only the page view is tracked");
    Check(DPRoundedContent(f.container) == f.rounded, @"1.62: the hidden platter is not taken for page content");
    Check(f.platter.layer.cornerRadius == 17, @"1.62: the hidden platter is left alone");
    Check(f.rounded.layer.cornerRadius == 16 && f.container->cornerRadius == 16, @"1.62: the page corners grow by the padding");
    Check(!DPCornersRound(f.rounded.layer, NO) && DPCornersRound(f.rounded.layer, YES), @"1.62 sidebar open: left corners square, right round");
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil, @"1.62 sidebar open: edge-to-edge verify passes");
    Check(DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil, @"1.62 sidebar open: square corners verify passes");

    DPFullScreenOnly.on = YES;
    DPFullScreenOnly.progress = 1;
    Relayout(&DPFullScreenOnly);
    Check(NSEqualRects(f.page.frame, NSMakeRect(0, 5, 675, 595)), @"1.62 Full Screen Only: windowed page keeps its padding");
    Check(f.rounded.layer.cornerRadius == 12, @"1.62 Full Screen Only: windowed page keeps Dia's corner radius");
    Check(DPCornersRound(f.rounded.layer, NO) && DPCornersRound(f.rounded.layer, YES), @"1.62 Full Screen Only: windowed corners stay round");
    DPFullScreenOnly.on = NO;
    DPFullScreenOnly.progress = 0;
    Relayout(&DPFullScreenOnly);
    Check(NSEqualRects(f.page.frame, NSMakeRect(0, 0, 680, 600)) && f.rounded.layer.cornerRadius == 16,
          @"1.62 Full Screen Only off: the page fills and grows its corners again");

    SetPatches(NO, NO);
    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    Relayout(&DPEdgeToEdge);
    Check(NSEqualRects(f.page.frame, NSMakeRect(0, 5, 675, 595)), @"1.62 off: Dia's padded page frame returns");
    Check(f.rounded.layer.cornerRadius == 12 && f.container->cornerRadius == 10, @"1.62 off: Dia's corner radii come back");
    Check(DPCornersRound(f.rounded.layer, NO) && DPCornersRound(f.rounded.layer, YES), @"1.62 off: all corners are round");

    SetPatches(YES, NO);
    DPSquareSidebarCorners.on = YES;
    DPSquareSidebarCorners.progress = 1;
    Relayout(&DPEdgeToEdge);
    Check(NSEqualRects(f.page.frame, NSMakeRect(0, 0, 680, 600)) && f.rounded.layer.cornerRadius == 16,
          @"1.62 on: the page fills and grows its corners after a toggle");
    [f.container removeFromSuperview];
    [window close];

    _TtC6Window14PlatformWindow *top = MakeWindow(NSMakeSize(900, 600), NO);
    PageFixture g = MakePageFixture(top, NSMakeRect(0, 42, 900, 558), NSMakeRect(5, 5, 890, 548));
    Check(NSEqualRects(g.page.frame, NSMakeRect(0, 0, 900, 558)), @"1.62 top tabs: the page fills the content area below the tabs");
    Check(!DPSidebarPage(g.container), @"1.62 top tabs: not treated as a sidebar page");
    Check(g.rounded.layer.cornerRadius == 16 && DPCornersRound(g.rounded.layer, NO) && DPCornersRound(g.rounded.layer, YES),
          @"1.62 top tabs: corners round at the grown radius");
    Check(DPEdgeToEdge.verify(&DPEdgeToEdge) == nil && DPSquareSidebarCorners.verify(&DPSquareSidebarCorners) == nil,
          @"1.62 top tabs: verifies pass");
    [g.container removeFromSuperview];
    [top close];

    TestDia162WindowCorners();
    TestDia162Split();
}

static void CheckSquarePage(NSString *name, NSWindow *window, NSArray<NSView *> *clips) {
    for (NSView *clip in clips)
        Check(clip.layer.cornerRadius == 0 && !DPCornersRound(clip.layer, NO) && !DPCornersRound(clip.layer, YES),
              Named(name, ([NSString stringWithFormat:@"every page corner is square (%.1f)", clip.layer.cornerRadius])));
    NSString *edge = DPEdgeToEdge.verify(&DPEdgeToEdge), *side = DPSquareSidebarCorners.verify(&DPSquareSidebarCorners), *page = DPVerifyWindowPageCorners(window);
    Check(edge == nil, Named(name, ([NSString stringWithFormat:@"edge-to-edge verifies (%@)", edge])));
    Check(side == nil, Named(name, ([NSString stringWithFormat:@"square corners verify (%@)", side])));
    Check(page == nil, Named(name, ([NSString stringWithFormat:@"window corners verify (%@)", page])));
    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    Reapply();
    side = DPSquareSidebarCorners.verify(&DPSquareSidebarCorners);
    Check(side == nil, Named(name, ([NSString stringWithFormat:@"square corners off still verifies on a square window (%@)", side])));
    DPSquareSidebarCorners.on = YES;
    DPSquareSidebarCorners.progress = 1;
    Reapply();
}

static void EndSquareWindow(NSView *container, NSWindow *window) {
    SetPatches(NO, NO);
    DPSquareSidebarCorners.on = NO;
    DPSquareSidebarCorners.progress = 0;
    SetWindowCorners(NO, 0);
    [container removeFromSuperview];
    [window close];
}

// #773: Edge-to-Edge, Square Corners Next to Sidebar and a 0 pt Window Corners square every page corner, and every check agrees.
static void TestSquareWindowPages(void) {
    for (int top = 0; top < 2; top++) {
        for (NSView *c in DPFindViews(DPDiaContentContainer)) [c removeFromSuperview];
        SetPatches(YES, NO);
        SetWindowCorners(YES, -16);
        _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
        PageFixture f = top ? MakePageFixture(window, NSMakeRect(0, 42, 900, 558), NSMakeRect(5, 5, 890, 548))
                            : MakePageFixture(window, NSMakeRect(220, 0, 680, 600), NSMakeRect(0, 5, 675, 595));
        Reapply();
        CheckSquarePage(top ? @"#773 1.62 top tabs" : @"#773 1.62 sidebar", window, @[ f.rounded ]);
        EndSquareWindow(f.container, window);
    }
    for (int top = 0; top < 2; top++) {
        for (NSView *c in DPFindViews(DPDiaContentContainer)) [c removeFromSuperview];
        SetPatches(YES, NO);
        SetWindowCorners(YES, -16);
        _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
        NSView *host = window.contentView;
        if (top) {
            host = [[DPTestFlippedView alloc] initWithFrame:window.contentView.bounds];
            [window.contentView addSubview:host];
        }
        Dia161Fixture f = MakeDia161Fixture(host, top ? NSMakeRect(6, 42, 888, 552) : NSMakeRect(220, 6, 674, 588), YES);
        Reapply();
        CheckSquarePage(top ? @"#773 1.61 top tabs" : @"#773 1.61 sidebar", window, @[ f.outerClip, f.clip ]);
        EndSquareWindow(f.container, window);
    }

    // Dia lays a new window's page out before the page is in the window, where there is no window radius to follow yet.
    for (NSView *c in DPFindViews(DPDiaContentContainer)) [c removeFromSuperview];
    SetPatches(YES, NO);
    SetWindowCorners(YES, -16);
    _TtC6Window14PlatformWindow *window = MakeWindow(NSMakeSize(900, 600), NO);
    _TtC6Window20ContentContainerView *container = [[_TtC6Window20ContentContainerView alloc] initWithFrame:NSMakeRect(220, 0, 680, 600)];
    container->cornerRadius = 10;
    NSView *drop = [[_TtC15TabPresentation24TabPaneDropContainerView alloc] initWithFrame:container.bounds];
    [container addSubview:drop];
    NSView *page = [[_TtC5ARCUI11FlippedView alloc] initWithFrame:NSMakeRect(0, 5, 675, 595)];
    [drop addSubview:page];
    NSView *pane = [[_TtCC15TabPresentation27TabPaneLayoutViewController13PaneFrameView alloc] initWithFrame:page.bounds];
    [page addSubview:pane];
    NSView *clip = [[NSView alloc] initWithFrame:pane.bounds];
    clip.wantsLayer = YES;
    clip.layer.masksToBounds = YES;
    clip.layer.cornerRadius = 12;
    clip.layer.cornerCurve = kCACornerCurveCircular;
    [pane addSubview:clip];
    page.frame = NSMakeRect(0, 5, 675, 595);
    pane.frame = page.bounds;
    clip.frame = pane.bounds;
    Check(container.window == nil && clip.layer.cornerRadius == 16,
          ([NSString stringWithFormat:@"#773 detached: a page laid out outside a window closes its padding to 16 (%.1f)", clip.layer.cornerRadius]));
    [window.contentView addSubview:container];
    // Checked before any run loop turn, since AppKit's own layout pass of the window may never come.
    Check(clip.layer.cornerRadius == 0 && !DPCornersRound(clip.layer, YES),
          ([NSString stringWithFormat:@"#773 detached: the page squares its corners as soon as it is in a 0 pt window (%.1f)", clip.layer.cornerRadius]));
    DrainMain();
    Check(clip.layer.cornerRadius == 0 && !DPCornersRound(clip.layer, YES),
          ([NSString stringWithFormat:@"#773 detached: the page stays square after the queued restyle (%.1f)", clip.layer.cornerRadius]));
    NSString *edge = DPEdgeToEdge.verify(&DPEdgeToEdge), *pageProblem = DPVerifyWindowPageCorners(window);
    Check(edge == nil, ([NSString stringWithFormat:@"#773 detached: edge-to-edge verifies (%@)", edge]));
    Check(pageProblem == nil, ([NSString stringWithFormat:@"#773 detached: window corners verify (%@)", pageProblem]));
    EndSquareWindow(container, window);
    gWindowCornerGrowth = 0;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        DPEdgeToEdge.install();
        TestPerWindowIsolation();
        TestScreenSizedWindowTransition();
        TestLiveToggle();
        TestSquareCorners();
        TestChatCard();
        TestPopover();
        TestPauseTweaks();
        TestVerify();
        TestOffLeavesDiaAlone();
        TestWindowClose();
        TestOffCost();
        TestSidebarHeaderFollowsToolbar();
        TestDia161Headers();
        TestSidebarCollapseAndTopTabs();
        TestDia161DropContainer();
        TestDia162PageView();
        TestSquareWindowPages();
    }
    if (failures) return 1;
    puts("PASS: per-window full-screen edge-to-edge, transitions, live toggles, corners, chat card, popover, pause, verify, off, and Dia 1.61/1.62 layouts");
    return 0;
}
