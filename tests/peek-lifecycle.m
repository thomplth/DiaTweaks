#import "Patches/Peek/Peek.h"
#import "runloop.h"
#import "Patches/HideToolbar/HideToolbar.h"
#import <objc/runtime.h>

static int gCloseCalls, gDetachCalls, gGiveCalls, gZoomCalls, gOrigZoomCalls;
static BOOL gGiveSucceeds = YES;
static NSURL *gGivenURL;

@interface DPFakePeekPage : NSObject <DPPeekPage>
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, copy) NSString *title;
@property (nonatomic) BOOL isLoading, isReadyToDisplay, canGoBack, canGoForward;
@property (nonatomic) double loadProgress;
@property (nonatomic) float zoomFactor;
@property (nonatomic) NSView *attachedHost;
@end

@implementation DPFakePeekPage
- (NSView *)createPaneHostView { return [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)]; }
- (void)setTopBandColorDelegate:(id)delegate {}
- (void)attachToPaneHostView:(NSView *)host { self.attachedHost = host; }
- (void)detachFromPaneHostView:(NSView *)host { gDetachCalls++; if (self.attachedHost == host) self.attachedHost = nil; }
- (void)close { gCloseCalls++; }
- (id)navigationController { return self; }
- (id)load:(NSURL *)url initiatorOrigin:(NSURL *)origin { self.url = url; return nil; }
- (void)resetZoomAndScaleFactors { self.zoomFactor = 1; gZoomCalls++; }
- (void)setZoomFactor:(float)z { _zoomFactor = z; gZoomCalls++; }
@end

@interface DPFakeFactory : NSObject
@end
@implementation DPFakeFactory
- (id)createWebContents:(id)config {
    DPFakePeekPage *p = [DPFakePeekPage new];
    p.url = [NSURL URLWithString:@"https://example.com"];
    return p;
}
@end

@interface DPFakeDelegate : NSObject
@end
@implementation DPFakeDelegate
- (void)webContents:(id)source didCreateNewWebContent:(id)page targetURL:(NSURL *)url disposition:(NSInteger)disp {
    gGiveCalls++;
    gGivenURL = url;
}
- (void)webContents:(id)page finalizeDiscardRequest:(BOOL)discarded {}
@end

@interface _TtC6Window24PlatformWindowController : NSWindowController
@end
@implementation _TtC6Window24PlatformWindowController
- (void)zoomIn:(id)sender { gOrigZoomCalls++; }
- (void)zoomInAlternate:(id)sender { gOrigZoomCalls++; }
- (void)zoomOut:(id)sender { gOrigZoomCalls++; }
- (void)resetZoom:(id)sender { gOrigZoomCalls++; }
- (BOOL)validateMenuItem:(NSMenuItem *)item { return YES; }
@end

@interface _TtC11ContentPane15ContentPaneView : NSView
@end
@implementation _TtC11ContentPane15ContentPaneView
@end

@interface ArcWebContentsConfiguration : NSObject
@end
@implementation ArcWebContentsConfiguration
@end

@interface ArcBrowserContext : NSObject
@end
@implementation ArcBrowserContext
- (id)createWebContents:(id)config { return [[DPFakeFactory new] createWebContents:config]; }
@end

@interface ArcBrowser : NSObject
@end
@implementation ArcBrowser
- (id)createWebContents:(id)config { return [[DPFakeFactory new] createWebContents:config]; }
@end

@interface ArcWebContents : DPFakePeekPage
@end
@implementation ArcWebContents
@end

@interface DPNativeViewPage : DPFakePeekPage
@property (nonatomic, strong) NSView *nativeView;
@property (nonatomic, copy) NSString *identifier;
@end
@implementation DPNativeViewPage
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"identifier"] ? self.identifier : nil; }
@end

static BOOL gNativePreload, gNativePeekOpen;
static BOOL DPNativePreloadEnabled(void) { return gNativePreload; }
static BOOL DPNativePeekIsOpen(NSWindow *window) { return gNativePeekOpen; }

@interface WebContentsViewCocoa : NSView
@end
@implementation WebContentsViewCocoa
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event source:(id)source { return nil; }
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point operation:(NSDragOperation)op {}
@end

@interface DPPeekTestWindow : NSWindow
@property NSInteger makeKeyCalls;
@property BOOL fakeMiniaturized, noDisplayLink;
@end
@implementation DPPeekTestWindow
- (CADisplayLink *)displayLinkWithTarget:(id)target selector:(SEL)selector {
    return self.noDisplayLink ? nil : [super displayLinkWithTarget:target selector:selector];
}
- (void)makeKeyWindow { self.makeKeyCalls++; }
- (BOOL)isVisible { return YES; }
- (BOOL)isMiniaturized { return self.fakeMiniaturized; }
@end

DPPatch DPPeek = { .on = YES }, DPPeekPinnedLinks = { .on = YES }, DPShowLoadingProgress;

static DPFakeFactory *gFactory;
id DPBrowserOfWindow(NSWindow *window) { return gFactory; }
double DPPeekDarkness(void) { return 0.45; }
double DPPeekResponse(void) { return 0.2; }
BOOL DPPeekGenie(void) { return NO; }
BOOL DPPeekShowsToolbar(void) { return NO; }
NSView *DPPeekControls(id target, SEL action) { return [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 28, 100)]; }
void DPPeekResetControlHints(NSView *controls) {}
void DPPeekAddToolbar(DPPeekCard *peek) {}
CGFloat DPPeekToolbarInset(DPPeekCard *peek) { return 0; }
void DPPeekPlaceToolbar(DPPeekCard *peek) {}
void DPPeekNavigate(id page, DPPeekStep step) {}
void DPPeekEditToolbarAddress(DPPeekCard *peek) {}
BOOL DPPeekCopyURL(DPPeekCard *peek, NSEvent *event) { return NO; }
BOOL DPPeekIsShortcut(NSEvent *event, NSMenuItem *item) { return NO; }
BOOL DPPeekFindShortcut(DPPeekCard *peek, NSEvent *event, NSEventModifierFlags mods) { return NO; }
BOOL DPPeekHideFind(DPPeekCard *peek) { return NO; }
void DPPeekLayoutHints(NSView *controls, CGFloat availableRight) {}
CATransform3D DPPeekScaled(NSView *view, CGFloat scale) { return CATransform3DIdentity; }
static NSString *gActiveID = @"tab-1";
id DPScriptWindow(NSWindow *window) { return nil; }
NSString *DPTabID(id tab) { return nil; }
NSString *DPActiveTabIDIn(id scriptWindow) { return gActiveID; }
NSString *DPActiveTabID(NSWindow *window) { return gActiveID; }
void DPOnLaunch(void (^block)(void)) { block(); }
float DPZoomStep(float now, int direction) { return direction > 0 ? now + 0.1f : now - 0.1f; }
BOOL DPEventIsKey(NSEvent *event, NSString *key) { return NO; }
void DPPeekOpenDragged(NSURL *url, NSPoint origin) {}
BOOL DPPeekKnowsHost(void) { return NO; }
void DPPeekNoteDraggedLink(NSWindow *window, NSRect screenLink) {}
CAMetalLayer *DPProgressShaderLayer(void) { return nil; }
void DPProgressColors(NSView *pane, NSString *choice, simd_float3 *primary, simd_float3 *secondary) {}
void DPDrawProgressShader(CAMetalLayer *layer, CGFloat progress, CGFloat cycle, simd_float3 primary, simd_float3 secondary) {}

DPPatch DPHideToolbar, DPRevealToolbarOnHover;
NSNotificationName const DPPatchesDidChangeNotification = @"DPPeekTestPatchesChanged";
BOOL DPKeptInPlace(NSView *pane) { return NO; }
BOOL DPPeekEditingAddress(NSView *address) { return NO; }
NSView *DPPeekToolbarAddress(NSView *toolbar) { return nil; }
NSView *DPPeekToolbarFor(id page) { return [NSView new]; }
void DPPeekEditAddress(NSView *address) {}
const CGFloat DPPeekToolbarHeight = 30;
#define DPPeekAddToolbar DPTestRealAddToolbar
#define DPPeekToolbarInset DPTestRealToolbarInset
#define DPPeekPlaceToolbar DPTestRealPlaceToolbar
#define DPPeekEditToolbarAddress DPTestRealEditToolbarAddress
#import "Patches/Peek/ToolbarRules.m"
#undef DPPeekAddToolbar
#undef DPPeekToolbarInset
#undef DPPeekPlaceToolbar
#undef DPPeekEditToolbarAddress
NSString *DPChoice(DPPatch *patch) { return nil; }
#import "Patches/HideToolbar/ProgressLine.m"
#import "Patches/Peek/Glow.m"
#import "Patches/Peek/Tab.m"
#import "Patches/Peek/Selection.m"
#import "Patches/Peek/Motion.m"
#import "Patches/Peek/Keys.m"
#import "Patches/Peek/Visibility.m"
#import "Patches/Peek/Chat.m"
#import "Patches/Peek/ChatContext.m"
#import "Patches/Peek/Card.m"
#import "Patches/Peek/Pages.m"
#import "Patches/Peek/Handoff.m"
#import "Patches/Peek/Zoom.m"
#import "Patches/Peek/DragLinks.m"

@interface DPOrderProbeCover : DPPeekCover
@property BOOL attachedAtOrderOut;
@end
@implementation DPOrderProbeCover
- (void)orderOut:(id)sender {
    self.attachedAtOrderOut = self.parentWindow != nil;
    [super orderOut:sender];
}
@end

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

static void DrainMain(void) {
    __block BOOL drained = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1.0];
    while (!drained && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}

static DPPeekTestWindow *MakeWindow(NSRect frame) {
    DPPeekTestWindow *window = [[DPPeekTestWindow alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskTitled
                                                                    backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:window.contentView.bounds];
    [window.contentView addSubview:pane];
    return window;
}

static DPPeekCover *MakeCover(NSWindow *window, NSString *originTabID) {
    DPPeekCover *cover = [[DPPeekCover alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskBorderless
                                                         backing:NSBackingStoreBuffered defer:NO];
    cover.releasedWhenClosed = NO;
    cover.originTabID = originTabID;
    [window addChildWindow:cover ordered:NSWindowAbove];
    return cover;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        gFactory = [DPFakeFactory new];
        DPPeekInstallPages();
        DPPeekInstallZoom();
        DPInstallPeekDragLinks();

        DPPeekTestWindow *window = [[DPPeekTestWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                       styleMask:NSWindowStyleMaskTitled
                                                                         backing:NSBackingStoreBuffered defer:NO];
        DPPeekBarZone *zone = [DPPeekBarZone new];
        [window.contentView addSubview:zone];
        zone.revealed = YES;
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.04]];
        CHECK(zone.reveal > 0 && zone.reveal < 1, "a toolbar that is sliding has a fractional reveal");
        [zone removeFromSuperview];
        [window.contentView addSubview:zone];
        zone.revealed = YES;
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
        CHECK(zone.reveal == 1, "a toolbar detached while sliding finishes at its reveal target");
        [zone removeFromSuperview];

        NSView *loadingPane = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 80)];
        [window.contentView addSubview:loadingPane];
        DPShowProgressLine(loadingPane, 0.7);
        DPFinishProgressLine(loadingPane);
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.17]];
        DPShowProgressLine(loadingPane, 0.05);
        DPProgressLineView *line = DPLineIn(loadingPane);
        CHECK(line.alphaValue == 1 && line.fraction == 0.05, "a new load during a fade shows only the new progress");
        DPFinishProgressLine(loadingPane);
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.18]];
        CHECK(DPLineIn(loadingPane) == line && line.alphaValue > 0, "an earlier fade cannot remove the current load's progress line");
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.2]];
        CHECK(!DPLineIn(loadingPane), "the current progress line goes away when its own fade finishes");
        [loadingPane removeFromSuperview];

        DPPeekCard *warping = [[DPPeekCard alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
        warping.card = [[NSView alloc] initWithFrame:NSMakeRect(20, 20, 360, 260)];
        warping.clip = [NSView new];
        warping.shade = [NSView new];
        warping.dim = [NSView new];
        warping.card.wantsLayer = warping.clip.wantsLayer = warping.shade.wantsLayer = warping.dim.wantsLayer = YES;
        warping.clip.layer.cornerRadius = 12;
        warping.link = NSMakeRect(25, 20, 30, 14);
        DPPeekTravel(warping, YES);
        [warping animateOut:nil];
        CAKeyframeAnimation *reverse = (CAKeyframeAnimation *)[warping.clip.layer animationForKey:@"peek"];
        CHECK([reverse.values.firstObject doubleValue] > 20, "closing during the opening warp starts near the link instead of the fully open card");

        DPFakePeekPage *glowPage = [DPFakePeekPage new];
        DPPeekGlow *glow = (DPPeekGlow *)DPPeekGlowFor(glowPage);
        glow.frame = NSMakeRect(0, 0, 200, 24);
        [window.contentView addSubview:glow];
        glow.shown = 0.5;
        [glow layoutSubtreeIfNeeded];
        CHECK(!glow.needsLayout, "DPPeekGlow fallback line mode does not set needsLayout inside layout");
        CHECK(fabs(NSWidth(glow.line.frame) - 100) < 0.5, "DPPeekGlow sets fallback line width during layout");
        glow.shown = 0.75;
        [glow draw];
        CHECK(!glow.needsLayout && fabs(NSWidth(glow.line.frame) - 150) < 0.5, "DPPeekGlow draw updates line directly without relayout");
        [glow viewDidChangeBackingProperties];
        CHECK(glow.needsLayout, "DPPeekGlow marks needsLayout on backing scale change");
        glowPage.isLoading = YES;
        glowPage.loadProgress = 0.4;
        window.fakeMiniaturized = YES;
        glow.shown = 0;
        [glow step];
        CHECK(glow.phase == DPGlowIdle && glow.shown == 0, "DPPeekGlow skips 60fps step work while window is miniaturized");
        window.fakeMiniaturized = NO;
        glowPage.isLoading = NO;
        [glow step];
        CHECK(glow.frames.valid && glow.frames.timeInterval >= 0.2, "an idle glow only looks a few times a second");
        glowPage.isLoading = YES;
        [glow step];
        CHECK(glow.phase == DPGlowLoading && glow.frames.timeInterval < 0.02, "a loading page's glow draws at 60 Hz");
        glowPage.isLoading = NO;
        [glow step];
        CHECK(glow.phase == DPGlowFinishing && glow.frames.timeInterval < 0.02, "the glow keeps drawing while it finishes");
        glow.phase = DPGlowIdle;
        [glow step];
        CHECK(glow.frames.timeInterval >= 0.2, "a settled glow goes back to idling");
        glow.hidden = YES;
        CHECK(glow.frames == nil, "a hidden glow stops its timer");
        glow.hidden = NO;
        CHECK(glow.frames.valid, "showing the glow again restarts it");
        [glow removeFromSuperview];
        CHECK(glow.frames == nil, "a glow off the window stops its timer");

        _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:window.contentView.bounds];
        [window.contentView addSubview:pane];
        __weak DPPeekTabBadge *weakBadge = nil;
        @autoreleasepool {
            DPPeekTabBadge *badge = [[DPPeekTabBadge alloc] initWithFrame:NSMakeRect(0, 0, 16, 16)];
            weakBadge = badge;
            [window.contentView addSubview:badge];
            [badge removeFromSuperview];
        }
        CHECK(weakBadge == nil, "DPPeekTabBadge deallocates cleanly with no retain cycle");

        DPPeek.on = YES;
        DPFakePeekPage *source = [DPFakePeekPage new];
        DPPeekWarm(window, source, [NSURL URLWithString:@"https://example.com/warm"]);
        CHECK([DPPeekWarmSlots objectForKey:window].view.superview != nil, "warm page attached before close-all");
        DPShowZone(window, NSMakePoint(100, 100), nil);
        CHECK(DPCurrentZone.panel != nil && DPCurrentZone.releaseTimer.valid, "drag zone shown before close-all");

        pane.postsFrameChangedNotifications = NO;
        DPFakePeekPage *cardPage = [DPFakePeekPage new];
        cardPage.url = [NSURL URLWithString:@"https://example.com/card"];
        DPPeekCard *card = DPPeekShowCard(window, cardPage, nil, NSMakeRect(10, 10, 40, 20));
        card.originTabID = @"tab-1";
        card.source = source;
        cardPage.isReadyToDisplay = YES;
        NSDate *openingDeadline = [NSDate dateWithTimeIntervalSinceNow:1];
        while (card.card.alphaValue == 0 && openingDeadline.timeIntervalSinceNow > 0)
            [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:openingDeadline];
        CHECK(card.phase == DPPeekCardOpening && card.card.alphaValue == 1 && card.controls.alphaValue == 0,
              "the card is visible while its opening animation still hides the controls");
        gActiveID = @"tab-2";
        DPPeekSyncTabs(window);
        CHECK(card.phase == DPPeekCardParked, "changing tabs parks the opening Peek");
        gActiveID = @"tab-1";
        DPPeekSyncTabs(window);
        CHECK(card.phase == DPPeekCardShown && !card.hidden && card.controls.alphaValue == 1,
              "returning to a Peek parked while opening reveals its controls");
        CHECK(card && DPPeekCardIn(window) == card && card.monitor != nil && card.paneObserver != nil && DPPeekSyncTimer.valid,
              "card opens with monitor, observer, and sync timer");
        gActiveID = @"tab-2";
        DPPeekSyncTabs(window);
        DPFakePeekPage *cardPage2 = [DPFakePeekPage new];
        cardPage2.url = [NSURL URLWithString:@"https://example.com/card2"];
        DPPeekCard *card2 = DPPeekShowCard(window, cardPage2, nil, NSMakeRect(10, 10, 40, 20));
        card2.originTabID = @"tab-2";
        card2.source = source;
        CHECK(card.hidden && card2 && !card2.hidden && DPPeekAllCards(window).count == 2 && DPPeekHiddenCards(window).count == 1,
              "both hidden and visible cards tracked before close-all");
        CHECK(pane.postsFrameChangedNotifications, "a watched pane posts frame changes while a card follows it");

        DPPeek.on = NO;
        DPPeekCloseAll();
        CHECK(DPPeekAllCards(nil).count == 0 && card.superview == nil && card2.superview == nil && card.monitor == nil && card.paneObserver == nil,
              "DPPeekCloseAll tears down visible+hidden cards, monitors, and observers");
        CHECK(!pane.postsFrameChangedNotifications, "closing every card turns the pane's frame notifications back off");
        CHECK(DPPeekSyncTimer == nil, "DPPeekCloseAll invalidates selection sync timer");
        CHECK([DPPeekWarmSlots objectForKey:window] == nil, "DPPeekCloseAll cools pre-warmed page");
        CHECK(DPCurrentZone.phase == DPDragZoneFading && DPCurrentZone.releaseTimer == nil, "DPPeekCloseAll hides drag zone and stops timer");
        gActiveID = @"tab-1";

        DPPeek.on = YES;
        DPPeekTestWindow *warmA = MakeWindow(NSMakeRect(-30000, -30000, 600, 400)), *warmB = MakeWindow(NSMakeRect(-29000, -30000, 600, 400));
        gDetachCalls = 0;
        DPPeekWarm(warmA, source, [NSURL URLWithString:@"https://a.example/"]);
        DPPeekWarm(warmB, source, [NSURL URLWithString:@"https://b.example/"]);
        CHECK(gDetachCalls == 0, "hovering a link in a second window keeps the first window's warm page");
        DPPeekCoolIn(warmB);
        CHECK(gDetachCalls == 1, "cooling one window leaves the other warm");
        DPPeekCool();
        CHECK(gDetachCalls == 2, "cooling everything cools every window");
        DPPeekCool();
        CHECK(gDetachCalls == 2, "nothing is left to cool");
        [warmA close];
        [warmB close];

        DPPeekTestWindow *idleWindow = MakeWindow(NSMakeRect(-30000, -29000, 600, 400));
        NSURL *idleURL = [NSURL URLWithString:@"https://idle.example/"];
        gDetachCalls = 0;
        DPPeekWarmIdle = 10;
        DPPeekWarm(idleWindow, source, idleURL);
        DPPeekWarmSlot *idleSlot = [DPPeekWarmSlots objectForKey:idleWindow];
        NSUInteger idleStamp = idleSlot.stamp;
        DPPeekWarm(idleWindow, source, idleURL);
        CHECK([DPPeekWarmSlots objectForKey:idleWindow] == idleSlot && idleSlot.stamp == idleStamp + 1 && gDetachCalls == 0,
              "hovering the warmed link again keeps its page and pushes the idle cool-down back");
        DPFakePeekPage *otherSource = [DPFakePeekPage new];
        DPPeekCloseForSource(otherSource);
        CHECK([DPPeekWarmSlots objectForKey:idleWindow] == idleSlot, "closing an unrelated tab leaves the warmed page alone");
        DPPeekCloseForSource(source);
        CHECK([DPPeekWarmSlots objectForKey:idleWindow] == nil && gDetachCalls == 1 && !DPPeekHasWarm(),
              "closing the source tab drops the page warmed for it");
        DPPeekWarmIdle = 0.05;
        DPPeekWarm(idleWindow, source, idleURL);
        CHECK(DPPeekHasWarm(), "a freshly hovered link warms a page");
        CHECK(DPPumpUntil(^BOOL { return [DPPeekWarmSlots objectForKey:idleWindow] == nil; }) && gDetachCalls == 2,
              "a warmed page nobody opens cools itself once the idle timeout passes");
        DPPeekWarmIdle = 25;
        [idleWindow close];

        {
            DPPeekTestWindow *nativeWindow = MakeWindow(NSMakeRect(-29000, -29000, 600, 400));
            NSURL *url = [NSURL URLWithString:@"https://native.example/a"], *otherURL = [NSURL URLWithString:@"https://native.example/b"];
            DPPeek.on = NO;

            CHECK(!DPPeekNativePreloadOn(), "native preload is off until a tweak registers");
            DPPeekRegisterNativePreload(DPNativePreloadEnabled, DPNativePeekIsOpen);
            CHECK(!DPPeekNativePreloadOn(), "a registered native preload starts off");
            gNativePreload = YES;
            CHECK(DPPeekNativePreloadOn(), "a registered native preload follows its own switch");

            DPPeekWarm(nativeWindow, source, url);
            CHECK(DPPeekHasWarm() && [DPPeekWarmSlots objectForKey:nativeWindow], "hover preloading warms a page for a native tweak with DPPeek off");
            gNativePeekOpen = YES;
            DPPeekWarm(nativeWindow, source, otherURL);
            CHECK([[DPPeekWarmSlots objectForKey:nativeWindow].url isEqual:url], "an open native Peek keeps a different link from re-warming");
            DPPeekCoolIn(nativeWindow);
            DPPeekWarm(nativeWindow, source, url);
            CHECK(!DPPeekHasWarm(), "an open native Peek stops warming altogether");
            gNativePeekOpen = NO;

            DPFakePeekPage *claimed = nil;
            gDetachCalls = 0;
            DPPeekWarm(nativeWindow, source, url);
            claimed = [DPPeekWarmSlots objectForKey:nativeWindow].page;
            NSView *claimedHost = [DPPeekWarmSlots objectForKey:nativeWindow].view;
            CHECK(claimed && objc_getAssociatedObject(claimed, NSSelectorFromString(@"dp_nonTabWebContents")), "a warm page is marked as not a tab's page");
            id taken = DPPeekTakeWarmForURL(nativeWindow, url);
            CHECK(taken == claimed && !DPPeekHasWarm(), "taking the warm page for its URL hands it over and empties the slot");
            CHECK(gDetachCalls == 1 && claimedHost.superview == nil && claimed.attachedHost == nil, "the taken page is detached from its warm host");
            CHECK(!objc_getAssociatedObject(claimed, NSSelectorFromString(@"dp_nonTabWebContents")), "the taken page counts as a tab page again");
            CHECK(DPPeekTakeWarmForURL(nativeWindow, url) == nil, "nothing is left to take once the warm page is taken");

            gDetachCalls = gCloseCalls = 0;
            DPPeekWarm(nativeWindow, source, url);
            id stale = [DPPeekWarmSlots objectForKey:nativeWindow].page;
            CHECK(DPPeekTakeWarmForURL(nativeWindow, otherURL) == nil && !DPPeekHasWarm() && gDetachCalls == 1 && stale != nil,
                  "a warm page for another URL is discarded instead of handed over");
            CHECK(DPPeekTakeWarmForURL(nil, url) == nil, "no window, no warm page");

            DPFakePeekPage *otherSource = [DPFakePeekPage new];
            gDetachCalls = 0;
            DPPeekWarm(nativeWindow, source, url);
            id forSource = [DPPeekWarmSlots objectForKey:nativeWindow].page;
            CHECK(DPPeekTakeWarmForSource(nativeWindow, otherSource, url) == nil && !DPPeekHasWarm() && gDetachCalls == 1 && forSource != nil,
                  "a warm page for another tab is discarded instead of handed over");
            DPPeekWarm(nativeWindow, source, url);
            forSource = [DPPeekWarmSlots objectForKey:nativeWindow].page;
            CHECK(DPPeekTakeWarmForSource(nativeWindow, source, url) == forSource && !DPPeekHasWarm(), "the tab a page was warmed for takes it");
            DPPeekWarm(nativeWindow, source, url);
            forSource = [DPPeekWarmSlots objectForKey:nativeWindow].page;
            CHECK(DPPeekTakeWarmForSource(nativeWindow, nil, url) == forSource, "naming no tab takes whatever was warmed");
            DPPeekWarm(nativeWindow, source, url);
            DPPeekWarm(nativeWindow, otherSource, url);
            CHECK([DPPeekWarmSlots objectForKey:nativeWindow].source == otherSource && [DPPeekWarmSlots objectForKey:nativeWindow].page != forSource,
                  "warming the same link for another tab doesn't reuse the first tab's page");
            DPPeekCoolIn(nativeWindow);

            gDetachCalls = 0;
            NSView *spareHost = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
            [nativeWindow.contentView addSubview:spareHost];
            DPPeekDiscardPage([DPFakePeekPage new], spareHost);
            CHECK(gDetachCalls == 1 && spareHost.superview == nil, "DPPeekDiscardPage detaches the page from its host");
            DPPeekDiscardPage(nil, nil);

            DPPeekRegisterNativePreload(NULL, NULL);
            gNativePreload = NO;
            CHECK(!DPPeekNativePreloadOn(), "unregistering native preload turns it off");
            DPPeekCool();
            [nativeWindow close];
            DPPeek.on = YES;
        }

        {
            DPPeekTestWindow *trackWindow = MakeWindow(NSMakeRect(-28000, -29000, 600, 400));
            NSView *hostA = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 400)], *hostB = [[NSView alloc] initWithFrame:NSMakeRect(300, 0, 300, 400)];
            [trackWindow.contentView addSubview:hostA];
            [trackWindow.contentView addSubview:hostB];
            DPNativeViewPage *tabPage = [DPNativeViewPage new], *peekPage = [DPNativeViewPage new], *looseTab = [DPNativeViewPage new];
            tabPage.nativeView = [[NSView alloc] initWithFrame:hostA.bounds];
            peekPage.nativeView = [[NSView alloc] initWithFrame:hostB.bounds];
            [hostA addSubview:tabPage.nativeView];
            [hostB addSubview:peekPage.nativeView];
            tabPage.identifier = @"AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA";
            peekPage.identifier = @"BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB";

            CHECK(![DPPeekKnownWebContents() containsObject:tabPage], "a page nobody has shown us is not tracked");
            DPPeekTrackPage(tabPage);
            DPPeekTrackPage(tabPage);
            DPPeekTrackPage(peekPage);
            DPPeekTrackPage(nil);
            NSUInteger tabCopies = 0;
            for (id page in DPPeekKnownWebContents()) if (page == tabPage) tabCopies++;
            CHECK(tabCopies == 1 && [DPPeekKnownWebContents() containsObject:peekPage], "tracked pages are listed once");

            __weak DPNativeViewPage *weakDying = nil;
            @autoreleasepool {
                DPNativeViewPage *dying = [DPNativeViewPage new];
                DPPeekTrackPage(dying);
                weakDying = dying;
                CHECK([DPPeekKnownWebContents() containsObject:dying], "a tracked page is listed while it lives");
            }
            CHECK(weakDying == nil && ![DPPeekKnownWebContents() containsObject:weakDying], "tracking never keeps a page alive");

            CHECK(DPPeekWebContentsUnder(hostA) == tabPage && DPPeekWebContentsUnder(hostB) == peekPage, "a container maps back to the page shown in it");
            CHECK(DPPeekWebContentsUnder(trackWindow.contentView) != nil, "the window's content view contains a tracked page");
            CHECK(DPPeekWebContentsUnder(tabPage.nativeView) == tabPage, "a page's own view maps back to it");
            CHECK(DPPeekWebContentsUnder(nil) == nil && DPPeekWebContentsUnder([NSView new]) == nil, "an unrelated or missing container maps to no page");
            DPPeekTrackPage(looseTab);
            CHECK(DPPeekWebContentsUnder(hostA) == tabPage, "a tracked page without a view is never matched");

            CHECK(DPPeekSourceWebContentsIn(trackWindow, hostB) == tabPage, "the source is the visible page outside the excluded Peek subtree");
            CHECK(DPPeekSourceWebContentsIn(trackWindow, nil) != nil, "with nothing excluded some visible page is the source");
            gActiveID = peekPage.identifier;
            CHECK(DPPeekSourceWebContentsIn(trackWindow, nil) == peekPage, "the page matching the active tab wins among visible pages");
            gActiveID = tabPage.identifier;
            CHECK(DPPeekSourceWebContentsIn(trackWindow, nil) == tabPage, "the active tab's page wins whichever view it is in");
            gActiveID = @"tab-1";
            hostA.hidden = YES;
            CHECK(DPPeekSourceWebContentsIn(trackWindow, hostB) == nil, "a hidden page is never the source");
            CHECK(DPPeekSourceWebContentsIn(trackWindow, nil) == peekPage, "only the visible page remains");
            hostA.hidden = NO;
            NSWindow *elsewhere = MakeWindow(NSMakeRect(-27000, -29000, 600, 400));
            CHECK(DPPeekSourceWebContentsIn(elsewhere, nil) == nil && DPPeekSourceWebContentsIn(nil, nil) == nil, "a window showing none of the pages has no source");
            [elsewhere close];
            [trackWindow close];
        }

        DPPeekTestWindow *dragWindow = MakeWindow(NSMakeRect(-30000, -28000, 600, 400));
        NSUInteger (^zones)(NSWindow *) = ^NSUInteger(NSWindow *host) {
            NSUInteger count = 0;
            for (NSWindow *child in host.childWindows) if ([child.contentView isKindOfClass:DPPeekZone.class]) count++;
            return count;
        };
        DPPeekDragZoneFade = 0.03;
        DPShowZone(dragWindow, NSMakePoint(100, 100), nil);
        NSPanel *firstZone = DPCurrentZone.panel;
        DPPeekHideDragZone();
        DPShowZone(dragWindow, NSMakePoint(160, 120), nil);
        CHECK(DPCurrentZone.panel == firstZone && zones(dragWindow) == 1, "a drag begun while the last zone fades out takes over its panel");
        [DPCurrentZone.releaseTimer invalidate];  // The pointer is still down in the drag, which the release timer would otherwise see as let go.
        DPDrainMainQueue(0.08);
        CHECK(DPCurrentZone.panel == firstZone && firstZone.parentWindow == dragWindow && zones(dragWindow) == 1,
              "the fade-out's pending removal leaves the reused panel in place");
        DPPeekHideDragZone();
        CHECK(DPPumpUntil(^BOOL { return zones(dragWindow) == 0 && firstZone.parentWindow == nil; }),
              "a hidden zone is taken off its window once the fade-out ends");
        DPShowZone(dragWindow, NSMakePoint(100, 100), nil);
        CHECK(DPCurrentZone.panel != firstZone && zones(dragWindow) == 1, "a drag after the fade-out gets a fresh panel");
        DPPeekHideDragZone();
        CHECK(DPPumpUntil(^BOOL { return zones(dragWindow) == 0 && DPCurrentZone == nil; }), "the last hidden zone leaves its window too");
        DPPeekDragZoneFade = 0.35;
        [dragWindow close];

        DPOrderProbeCover *probeCover = [[DPOrderProbeCover alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100) styleMask:NSWindowStyleMaskBorderless
                                                                              backing:NSBackingStoreBuffered defer:NO];
        probeCover.releasedWhenClosed = NO;
        [window addChildWindow:probeCover ordered:NSWindowAbove];
        [probeCover dismiss];
        CHECK(!probeCover.attachedAtOrderOut && probeCover.parentWindow == nil, "dismissing a cover detaches it from its window before ordering it out");

        DPPeek.on = NO;
        gCloseCalls = 0;
        DPFakePeekPage *warmOff = [DPFakePeekPage new];
        warmOff.url = [NSURL URLWithString:@"about:blank"];
        DPPeekOpenFrom(window, @"tab-1", [NSURL URLWithString:@"https://example.com"], NSMakeRect(0, 0, 20, 10), nil, source, warmOff, nil);
        CHECK(DPPeekAllCards(window).count == 0 && gCloseCalls == 1, "DPPeekOpenFrom discards warm page and refuses to open when Peek is off");

        DPPeek.on = YES;
        gCloseCalls = 0;
        DPFakePeekPage *existing = [DPFakePeekPage new];
        existing.url = [NSURL URLWithString:@"https://example.com/1"];
        DPPeekCard *blocking = DPPeekShowCard(window, existing, nil, NSMakeRect(0, 0, 20, 10));
        CHECK(blocking != nil, "blocking card opens");

        _TtC6Window24PlatformWindowController *wc = [[_TtC6Window24PlatformWindowController alloc] initWithWindow:window];
        gZoomCalls = gOrigZoomCalls = 0;
        DPPeek.on = YES;
        [wc zoomIn:nil];
        CHECK(gZoomCalls == 1 && gOrigZoomCalls == 0, "zoom reaches Peek when on");
        DPPeek.on = NO;
        [wc zoomIn:nil];
        CHECK(gZoomCalls == 1 && gOrigZoomCalls == 1, "zoom passes through to Dia when Peek is off");
        DPPeek.on = YES;

        DPFakeDelegate *delegate = [DPFakeDelegate new];
        blocking.sourceDelegate = delegate;
        blocking.source = source;
        [blocking close:DPPeekTab]; // marks closing=YES and starts DPPeekGrowth CADisplayLink!
        CHECK(blocking.closing && DPPeekCardIn(window) == nil && DPPeekAllCards(window).count == 1,
              "expanding card is closing and still tracked by DPPeekAllCards");
        window.makeKeyCalls = 0;
        gGiveCalls = 0;
        gDetachCalls = 0;
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:window];
        CHECK(DPPeekAllCards(window).count == 0 && blocking.superview == nil && gDetachCalls >= 1,
              "window close synchronously tears down expanding card");
        CHECK(DPGet(blocking, &DPGrowthKey) == nil, "window close cancels DPPeekGrowth display link");
        CHECK(window.makeKeyCalls == 0 && gGiveCalls == 0, "window close does not call makeKeyWindow or DPPeekGive");

        DPFakePeekPage *detachedPage = [DPFakePeekPage new];
        detachedPage.url = [NSURL URLWithString:@"about:blank"];
        DPPeekCard *detached = [DPPeekCard new];
        detached.page = detachedPage;
        detached.sourceDelegate = delegate;
        detached.source = source;
        gGiveCalls = gCloseCalls = 0;
        [detached finish:DPPeekTab];
        CHECK(gGiveCalls == 0 && gCloseCalls == 1, "finish: on detached card discards page without giving to delegate");

        gGiveSucceeds = NO;
        gCloseCalls = 0;
        DPFakePeekPage *unattached = [DPFakePeekPage new];
        unattached.url = [NSURL URLWithString:@"about:blank"];
        CHECK(!DPPeekGive(unattached, delegate, nil, unattached.url, DPPeekTab), "DPPeekGive returns NO without source");

        DPFakePeekPage *made = (DPFakePeekPage *)DPPeekMakePage(window, source, ^(id p) {});
        CHECK([objc_getAssociatedObject(made, NSSelectorFromString(@"dp_nonTabWebContents")) boolValue],
              "DPPeekMakePage tags page with dp_nonTabWebContents");
        gGiveCalls = 0;
        CHECK(DPPeekGive(made, delegate, source, made.url, DPPeekTab) && gGiveCalls == 1,
              "DPPeekGive adopts Peek page into real tab");
        CHECK(objc_getAssociatedObject(made, NSSelectorFromString(@"dp_nonTabWebContents")) == nil,
              "DPPeekGive clears dp_nonTabWebContents marker when promoting to real tab");

        gCloseCalls = 0;
        DPPeekDiscard(nil, nil);
        DPPeekCloseWhenBlank(nil, 40);
        CHECK(gCloseCalls == 0, "nil page discard/closeWhenBlank is a safe no-op");

        DPPeek.on = YES;
        gCloseCalls = 0;
        DPPeekWarm(window, source, [NSURL URLWithString:@"https://closed-window.example/warm"]);
        CHECK([DPPeekWarmSlots objectForKey:window] == nil, "DPPeekWarm refuses closed window");
        DPFakePeekPage *closedWarm = [DPFakePeekPage new];
        closedWarm.url = [NSURL URLWithString:@"about:blank"];
        DPPeekOpenFrom(window, @"tab-1", [NSURL URLWithString:@"https://closed-window.example/"], NSMakeRect(0, 0, 20, 10), delegate, source, closedWarm, nil);
        CHECK(DPPeekAllCards(window).count == 0 && gCloseCalls == 1,
              "DPPeekOpenFrom refuses closed window and discards warm page");

        DPPeekTestWindow *window2 = [[DPPeekTestWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                        styleMask:NSWindowStyleMaskTitled
                                                                          backing:NSBackingStoreBuffered defer:NO];
        _TtC11ContentPane15ContentPaneView *pane2 = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:window2.contentView.bounds];
        [window2.contentView addSubview:pane2];
        DPFakePeekPage *expandPage = [DPFakePeekPage new];
        expandPage.url = [NSURL URLWithString:@"about:blank"];
        DPPeekCard *expanding = DPPeekShowCard(window2, expandPage, nil, NSMakeRect(10, 10, 40, 20));
        expanding.sourceDelegate = delegate;
        expanding.source = source;
        gGiveCalls = gCloseCalls = 0;
        [expanding close:DPPeekTab];
        DPPeekGrowth *growth = DPGet(expanding, &DPGrowthKey);
        CHECK(growth != nil, "expanding card creates DPPeekGrowth driver");
        [expanding removeFromSuperview];
        [growth step];
        CHECK(gGiveCalls == 0 && gCloseCalls == 1 && expanding.page == nil && DPGet(expanding, &DPGrowthKey) == nil,
              "detached DPPeekGrowth step invokes done and discards page without leaking");

        {
            DPPeekTestWindow *window3 = MakeWindow(NSMakeRect(-30000, -30000, 600, 400));
            DPPeekCover *cover = MakeCover(window3, @"tab-1");
            CHECK(DPPeekHandoffActive(), "handoff cover counts as an active handoff");
            DPPeekUpdateSyncTimer();
            CHECK(DPPeekSyncTimer != nil, "handoff cover keeps the sync timer alive");

            __block int promoted = 0;
            cover.promote = ^{ promoted++; };
            DPPeekHandoffSelectionChanged(window3, @"tab-1");
            CHECK(cover.parentWindow == window3 && promoted == 0, "handoff cover survives its origin tab");
            DPPeekHandoffSelectionChanged(window3, @"tab-2");
            DrainMain();
            CHECK(cover.parentWindow == nil && promoted == 1, "tab switch dismisses the cover and still promotes");

            DPPeekCover *settled = MakeCover(window3, @"tab-1");
            settled.destinationTabID = @"tab-2";
            DPPeekHandoffSelectionChanged(window3, @"tab-2");
            CHECK(settled.parentWindow == window3, "cover stays while its destination tab is selected");
            DPPeekHandoffSelectionChanged(window3, @"tab-3");
            CHECK(settled.parentWindow == nil, "cover leaves when another tab is selected");

            DPPeekCover *closing = MakeCover(window3, @"tab-1");
            __block int closingPromoted = 0;
            closing.promote = ^{ closingPromoted++; };
            DPPeekHandoffSelectionChanged(window3, nil);
            DrainMain();
            CHECK(closing.parentWindow == nil && closingPromoted == 0, "window close cancels the handoff without promoting");

            DPPeekCover *paused = MakeCover(window3, @"tab-1");
            __block int pausedPromoted = 0;
            paused.promote = ^{ pausedPromoted++; };
            DPPeek.on = NO;
            DPPeekCloseAll();
            DrainMain();
            CHECK(paused.parentWindow == nil && pausedPromoted == 0, "turning Peek off cancels the handoff without promoting");
            DPPeek.on = YES;
            CHECK(!DPPeekHandoffActive() && DPPeekSyncTimer == nil, "no handoff cover or sync timer survives teardown");
            [window3 close];
        }

        {
            DPPeekTestWindow *window5 = MakeWindow(NSMakeRect(-30000, -30000, 600, 400));
            window5.noDisplayLink = YES;
            DPPeekCard *coverCard = DPPeekShowCard(window5, [DPFakePeekPage new], nil, NSMakeRect(10, 10, 40, 20));
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGContextRef bitmap = CGBitmapContextCreate(NULL, 4, 4, 8, 16, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
            CGImageRef shot = CGBitmapContextCreateImage(bitmap);
            __block int promotedNow = 0;
            DPPeekShowCover(coverCard, shot, ^{ promotedNow++; });
            CHECK(coverCard && promotedNow == 1 && !DPPeekCoverIn(window5) && DPGet(coverCard, &DPPeekCoverKey) == nil,
                  "a window that gives the cover no display ticks takes it down and promotes at once");
            CGImageRelease(shot);
            CGContextRelease(bitmap);
            CGColorSpaceRelease(space);
            [coverCard handOverTo:nil attach:nil];
            [window5 close];
        }

        {
            DPPeekTestWindow *window4 = MakeWindow(NSMakeRect(-30000, -30000, 600, 400));
            NSView *destination = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            [window4.contentView addSubview:destination];

            DPFakePeekPage *promotedPage = [DPFakePeekPage new];
            promotedPage.url = [NSURL URLWithString:@"https://example.com/promote"];
            DPPeekCard *card = DPPeekShowCard(window4, promotedPage, nil, NSMakeRect(10, 10, 40, 20));
            card.grown = 1;
            __block BOOL mountedDuringAttach = NO;
            gDetachCalls = 0;
            [card handOverTo:destination attach:^{
                mountedDuringAttach = card.superview != nil;
                promotedPage.attachedHost = destination;
            }];
            CHECK(mountedDuringAttach, "promotion attaches the page while the expanded card is still mounted");
            CHECK(promotedPage.attachedHost == destination && gDetachCalls == 1 && card.superview == nil && card.page == nil,
                  "promotion detaches the page from the card and unmounts it");
            CHECK(DPPeekAllCards(window4).count == 0, "promoted card leaves the tracked cards");

            DPFakePeekPage *smallPage = [DPFakePeekPage new];
            smallPage.url = [NSURL URLWithString:@"https://example.com/small"];
            DPPeekCard *small = DPPeekShowCard(window4, smallPage, nil, NSMakeRect(10, 10, 40, 20));
            __block BOOL unmountedDuringAttach = NO;
            [small handOverTo:destination attach:^{ unmountedDuringAttach = small.superview == nil; }];
            CHECK(unmountedDuringAttach, "a card that never expanded unmounts before its page attaches");
            [window4 close];
        }

        {
            DPPeekTestWindow *window5 = MakeWindow(NSMakeRect(-30000, -30000, 600, 400));
            DPFakeDelegate *delegate = [DPFakeDelegate new];
            DPFakePeekPage *source5 = [DPFakePeekPage new];
            DPFakePeekPage *loading = [DPFakePeekPage new];
            loading.url = [NSURL URLWithString:@"about:blank"];
            DPPeekCard *card = DPPeekShowCard(window5, loading, nil, NSMakeRect(10, 10, 40, 20));
            card.sourceDelegate = delegate;
            card.source = source5;
            card.requestedURL = [NSURL URLWithString:@"https://clicked.example/article"];
            gGiveCalls = 0;
            gGivenURL = nil;
            [card finish:DPPeekTab];
            CHECK(gGiveCalls == 1 && [gGivenURL.absoluteString isEqualToString:@"https://clicked.example/article"],
                  "promoting a still-loading preview opens the clicked URL");
            CHECK(!DPPeekHandoffActive(), "an offscreen window skips the handoff cover");
            [window5 close];
        }

        {
            DPPeekTestWindow *window6 = MakeWindow(NSMakeRect(-30000, -30000, 600, 400));
            ArcWebContents *page = [ArcWebContents new];
            page.url = [NSURL URLWithString:@"https://example.com/tab"];
            DPPeekCard *card = DPPeekShowCard(window6, page, nil, NSMakeRect(10, 10, 40, 20));
            NSView *tabHost = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            [window6.contentView addSubview:tabHost];
            gDetachCalls = 0;
            [page attachToPaneHostView:tabHost];
            CHECK(page.attachedHost == tabHost && gDetachCalls == 1 && card.superview == nil && card.page == nil,
                  "attaching a Peek page to a tab hands the card over and attaches the page");
            [window6 close];
        }

        if (failures) return 1;
        puts("PASS: Peek glow fallback, off-tweak teardown, window close, handoff, and timer lifecycle");
    }
    return 0;
}
