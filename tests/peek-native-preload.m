#import "Patches/Peek/Peek.h"
#import "Patches/PeekPreload/PeekPreload.h"
#import "Patches/PeekAnimation/PeekAnimation.h"
#import "runloop.h"
#import <objc/message.h>
#import "peek-classes.h"

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

static NSTimeInterval gLookAheadDelay = 0.02;
NSTimeInterval DPPeekLookAheadDelay(void) { return gLookAheadDelay; }

DPPatch DPPeekPinnedLinks, DPPeekAnimation;
BOOL DPPeekPinnedNative;
static NSInteger gPolicy = DPCurrentTab;
static int gDecides;
BOOL DPSamplesProgressColors;

static NSEventModifierFlags gModifiers;
static NSEventModifierFlags DPEvent_modifierFlags(NSEvent *self, SEL _cmd) { return gModifiers; }

static NSWindow *gWindow;
static NSWindow *DPApp_keyWindow(NSApplication *self, SEL _cmd) { return gWindow; }

static id gMonitorToken;
static NSEventMask gMonitorMask;
static NSEvent *(^gMonitorHandler)(NSEvent *);

static id DPEvent_addLocalMonitor(Class self, SEL _cmd, NSEventMask mask, NSEvent *(^handler)(NSEvent *)) {
    gMonitorMask = mask;
    gMonitorHandler = [handler copy];
    return gMonitorToken ?: (gMonitorToken = [NSObject new]);
}

static void DPEvent_removeMonitor(Class self, SEL _cmd, id monitor) {
    if (gMonitorToken && monitor != gMonitorToken) return;
    gMonitorToken = nil;
    gMonitorHandler = nil;
}

static void DPPumpFor(NSTimeInterval seconds) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (limit.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}

static void DPFlagsChanged(NSEventModifierFlags mods) {
    gModifiers = mods;
    if (!gMonitorHandler) return;
    gMonitorHandler([NSEvent keyEventWithType:NSEventTypeFlagsChanged location:NSZeroPoint modifierFlags:mods timestamp:0 windowNumber:0
                                      context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:56]);
}

static void DPHoldShift(void) { DPFlagsChanged(NSEventModifierFlagShift); }
static void DPReleaseShift(void) { DPFlagsChanged(0); }

static void DPTypeKey(NSString *chars) {
    if (!gMonitorHandler) return;
    gMonitorHandler([NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:gModifiers timestamp:0 windowNumber:0
                                      context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:11]);
}

@interface ArcWebContents : NSObject <DPPeekPage>
@property (nonatomic, copy) NSString *tag;
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, strong) NSView *nativeView, *attachedHost;
@property (nonatomic, weak) id topBandDelegate;
@property (nonatomic) int loads, closes, detaches;
@end

@implementation ArcWebContents
- (NSView *)createPaneHostView { return [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)]; }
- (void)setTopBandColorDelegate:(id)delegate { self.topBandDelegate = delegate; }
- (void)attachToPaneHostView:(NSView *)host { self.attachedHost = host; }
- (void)detachFromPaneHostView:(NSView *)host { self.detaches++; if (self.attachedHost == host) self.attachedHost = nil; }
- (void)close { self.closes++; }
- (id)navigationController { return self; }
- (id)load:(NSURL *)url initiatorOrigin:(NSURL *)origin { self.loads++; self.url = url; return nil; }
- (void)bootstrapRendering {}
- (void)bootstrapRenderingComplete {}
@end

@interface ArcWebContentsConfiguration : NSObject
@end
@implementation ArcWebContentsConfiguration
@end

// Dia's own top band subscriber, and the colour Chromium samples off a page.
@interface DPTopBandDelegate : NSObject
@property (nonatomic) int colours;
@property (nonatomic, strong) id color;
@property (nonatomic) int crossfades;
@end

@implementation DPTopBandDelegate
- (void)webContents:(id)webContents didSampleTopBandColor:(id)color shouldCrossfade:(BOOL)shouldCrossfade {
    self.colours++;
    self.color = color;
    if (shouldCrossfade) self.crossfades++;
}
@end

@interface DPTestColor : NSObject
@end
@implementation DPTestColor
@end

static int gFactoryCreates;

@interface ArcBrowserContext : NSObject
@property (nonatomic, copy) NSString *name;
@end
@implementation ArcBrowserContext
- (id)createWebContents:(id)config {
    gFactoryCreates++;
    ArcWebContents *page = [ArcWebContents new];
    page.tag = self.name;
    return page;
}
@end

@interface ArcBrowser : ArcBrowserContext
@end
@implementation ArcBrowser
@end

@interface _TtC3ADK18WebContentChromium : NSObject
- (void)webContents:(id)webContents didChangeStatusText:(NSString *)text;
- (void)webContents:(id)webContents didCreateNewWebContent:(id)newWebContent targetURL:(NSURL *)url disposition:(NSInteger)disposition;
- (NSInteger)webContents:(id)webContents decidePolicyForNavigationAction:(id)action;
@end

static int gOriginalCalls;
static id gOriginalSource, gOriginalNew;
static NSURL *gOriginalURL;
static NSInteger gOriginalDisposition;

@implementation _TtC3ADK18WebContentChromium
- (void)webContents:(id)webContents didChangeStatusText:(NSString *)text {}
- (void)webContents:(id)webContents didCreateNewWebContent:(id)newWebContent targetURL:(NSURL *)url disposition:(NSInteger)disposition {
    gOriginalCalls++;
    gOriginalSource = webContents;
    gOriginalNew = newWebContent;
    gOriginalURL = url;
    gOriginalDisposition = disposition;
}
- (NSInteger)webContents:(id)webContents decidePolicyForNavigationAction:(id)action {
    gDecides++;
    return gPolicy;
}
@end

// The ivars DPPeekReadHost reads, spelled as Dia's Peek host view spells them.
@interface DPTestPeekHostView : NSView {
  @public
#ifdef DP_TEST_DIA_161
    NSView *$__lazy_storage_$_transitionView, *$__lazy_storage_$_cardView, *$__lazy_storage_$_contentContainerView, *$__lazy_storage_$_transitionSourceImageView;
    NSRect expandedFrame, sourceRectInWindow;
    CGFloat sourceCornerRadius, dismissalProgress;
    BOOL isExpanded, isAnimating;
#else
    NSView *transitionView, *cardView, *contentContainerView, *transitionSourceImageView;
    NSRect expandedFrame, sourceRectInWindow;
    CGFloat sourceCornerRadius, dismissalProgress;
    BOOL expanded, isAnimating;
#endif
}
@end

@implementation DPTestPeekHostView
@end

@interface DPTestPeekViewController : NSViewController {
  @public
    BOOL hasPresented, isDismissing;
}
@end

@implementation DPTestPeekViewController
@end

typedef DPTestPeekHostView DPPeekHost;

static DPPeekHost *DPMakeHost(NSWindow *window, BOOL open, BOOL animating) {
    DPPeekHost *host = [[DPPeekHost alloc] initWithFrame:window.contentView.bounds];
    DPTestHostTransition(host) = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 40, 20)];
    DPTestHostCard(host) = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
    DPTestHostContainer(host) = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
    DPTestHostSource(host) = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 40, 20)];
    host->expandedFrame = NSMakeRect(0, 0, 600, 400);
    DPTestHostExpanded(host) = open;
    host->isAnimating = animating;
    [window.contentView addSubview:host];
    return host;
}

@interface DPPreloadTestWindow : NSWindow
@end
@implementation DPPreloadTestWindow
- (BOOL)isVisible { return YES; }
@end

static ArcBrowser *gBrowser;
static _TtC3ADK18WebContentChromium *gDelegate;

static __weak NSWindow *gBrowserAskedFor;
static NSMapTable *gBrowserOfPage;
id DPBrowserOfWindow(NSWindow *window) {
    gBrowserAskedFor = window;
    return gBrowser;
}
id DPBrowserOfContents(id page) { return [gBrowserOfPage objectForKey:page]; }
NSString *DPActiveTabID(NSWindow *window) { return @"tab-1"; }
NSString *DPDomainKey(NSString *url) { return url ? [NSURL URLWithString:url].host : nil; }
NSString *DPRegistrableDomain(NSString *host) { return host; }
void DPOnLaunch(void (^block)(void)) { block(); }

void DPPeekInstallSelection(void) {}
void DPPeekInstallZoom(void) {}
void DPPeekInstallCursor(void) {}
void DPPeekInstallChat(void) {}
void DPPeekEnableChatContext(void) {}
NSString *DPPeekChatContextProblem(void) { return nil; }
NSString *DPPeekZoomProblem(void) { return nil; }
NSArray<NSView *> *DPPeekSettingsRows(void) { return @[]; }
void DPPeekChatAttach(id<DPPeekChatSession> session) {}
void DPPeekChatDetachQuiet(id<DPPeekChatSession> session) {}
void DPPeekShowTabBadge(id<DPPeekBadgeOwner> owner, id source) {}
void DPPeekSyncTabs(NSWindow *window) {}
void DPPeekPrepareHandoff(DPPeekCard *peek, void (^complete)(void)) {}
void DPPeekCompleteHandoff(DPPeekCard *peek, NSView *destination) {}
void DPPeekHandoffSelectionChanged(NSWindow *window, NSString *active) {}
void DPPeekCancelHandoffs(void) {}
void DPPeekUpdateSyncTimer(void) {}
void DPPeekHideDragZone(void) {}

DPPeekCard *DPPeekCardIn(NSWindow *window) { return nil; }
NSArray<DPPeekCard *> *DPPeekAllCards(NSWindow *window) { return @[]; }
NSArray<DPPeekCard *> *DPPeekHiddenCards(NSWindow *window) { return @[]; }
DPPeekCard *DPPeekCardForPage(id page) { return nil; }
DPPeekCard *DPPeekCardForOrigin(NSWindow *window, NSString *originTabID, id source) { return nil; }
BOOL DPPeekHasCards(void) { return NO; }
DPPeekCard *DPPeekShowCard(NSWindow *window, id<DPPeekPage> page, NSView *warmHost, NSRect screenLink) { return nil; }

NSView *DPPeekWarmHost(NSWindow *window, id<DPPeekPage> page) {
    NSView *host = [page createPaneHostView];
    NSView *holder = [[NSView alloc] initWithFrame:window.contentView.bounds];
    holder.hidden = YES;
    [window.contentView addSubview:holder];
    [holder addSubview:host];
    [page attachToPaneHostView:host];
    return host;
}

void DPPeekRetarget(NSView *host, DPPeekHostInfo *info, DPPeekState *state) {}
NSRect DPPeekLink(NSView *host, DPPeekHostInfo *info) { return NSZeroRect; }
double DPNativePeekDarkness(void) { return 0.45; }

@implementation DPPeekCard
- (NSRect)cardFrame { return self.bounds; }
- (void)close:(DPPeekExit)exit {}
- (void)handOverTo:(NSView *)destination attach:(void (^)(void))attach {}
@end

#import "Patches/Peek/Pages.m"
#import "Patches/PeekPreload/PeekPreload.m"

static id DPPeekSourcePage;

static ArcWebContents *DPMakeSource(NSWindow *window, NSString *url) {
    ArcWebContents *page = [ArcWebContents new];
    page.url = [NSURL URLWithString:url];
    DPPeekSourcePage = page;
    page.nativeView = [[NSView alloc] initWithFrame:window.contentView.bounds];
    [window.contentView addSubview:page.nativeView];
    return page;
}

static void DPHover(id page, NSString *text) { [gDelegate webContents:page didChangeStatusText:text]; }

// A pinned row, as Dia draws one: a selected tab whose context menu offers Unpin.
@interface DPPinValue : NSObject
@property (nonatomic, copy) NSDictionary *values;
@property (nonatomic, copy) NSString *text;
@end
@implementation DPPinValue
- (id)safeSwiftValueForKey:(NSString *)key { return self.values[key]; }
- (NSString *)description { return self.text ?: [super description]; }
@end

@interface DPPinTarget : NSObject
@end
@implementation DPPinTarget
- (void)pinOrUnpin:(id)sender {}
@end

@interface _TtC5TabUI7TabView : NSView
@property (nonatomic, strong) DPPinValue *model;
@property (nonatomic, strong) NSMenu *contextMenu;
@end
@implementation _TtC5TabUI7TabView
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqual:@"viewModel"] ? self.model : nil; }
- (NSMenu *)menuForEvent:(NSEvent *)event { return self.contextMenu; }
@end

// What Dia hands its delegate for a navigation.
@interface DPPinAction : NSObject
@property (nonatomic) NSInteger navigationDisposition, navigationType;
@property (nonatomic, strong) NSURL *url;
@end
@implementation DPPinAction
@end

static DPPinTarget *gPinTarget;

static _TtC5TabUI7TabView *DPShowPinTab(NSString *item) {
    DPPinValue *state = [DPPinValue new];
    state.text = @"TabState(contentIDs: [])";
    state.values = @{ @"selectionStyle" : @"selected" };
    DPPinValue *subject = [DPPinValue new];
    subject.values = @{ @"currentValue" : state };
    DPPinValue *model = [DPPinValue new];
    model.values = @{ @"stateSubject" : subject };
    _TtC5TabUI7TabView *tab = [[_TtC5TabUI7TabView alloc] initWithFrame:NSMakeRect(0, 560, 200, 30)];
    tab.model = model;
    if (!gPinTarget) gPinTarget = [DPPinTarget new];
    tab.contextMenu = [[NSMenu alloc] initWithTitle:@"Tab"];
    [tab.contextMenu addItemWithTitle:item action:@selector(pinOrUnpin:) keyEquivalent:@""].target = gPinTarget;
    [gWindow.contentView addSubview:tab];
    return tab;
}

static ArcWebContents *gDecidedFrom;

// A link clicked in a fresh page each time, so no remembered pinned-row answer carries over.
static NSInteger DPDecide(NSString *from, NSString *to, NSInteger disposition, NSInteger type, NSInteger policy) {
    ArcWebContents *page = gDecidedFrom = DPMakeSource(gWindow, from);
    gOriginalCalls = 0;
    gOriginalNew = nil;
    gOriginalURL = nil;
    gOriginalDisposition = -1;
    DPPinAction *action = [DPPinAction new];
    action.navigationDisposition = disposition;
    action.navigationType = type;
    action.url = [NSURL URLWithString:to];
    gPolicy = policy;
    gDecides = 0;
    return [gDelegate webContents:page decidePolicyForNavigationAction:action];
}

// Whether Dia was handed the link as a new page with Peek's disposition, as a Shift-click hands it one.
static BOOL DPHandedToDia(NSString *to) {
    DPDrainMainQueue(0);
    return gOriginalCalls == 1 && gOriginalNew && gOriginalNew != gDecidedFrom && [gOriginalURL isEqual:[NSURL URLWithString:to]] &&
           gOriginalDisposition == DPPeekDisposition;
}

// Peek from Pinned Tabs hands a link that leaves a pinned tab's site to Dia's own Peek, through the call Dia's Shift-click ends in.
static void DPTestPinnedNative(void) {
    gModifiers = 0;
    BOOL peekWas = DPPeek.on, pinnedWas = DPPeekPinnedLinks.on;
    DPPeek.on = NO;
    DPPeekPinnedLinks.on = YES;
    DPPeekPinnedNative = YES;
    _TtC5TabUI7TabView *tab = DPShowPinTab(@"Unpin");
    NSString *pinned = @"https://pinned.example/a";

    CHECK(DPDecide(pinned, @"https://elsewhere.test/b", DPCurrentTab, 0, DPCurrentTab) == DPIgnoreAction && gDecides == 1,
          "a link that leaves a pinned tab's site doesn't navigate the tab, asking Dia once");
    CHECK(DPHandedToDia(@"https://elsewhere.test/b"), "and Dia is handed it as a new page with Peek's disposition, from the pinned tab");
    CHECK(DPDecide(pinned, @"https://pinned.example/c", DPCurrentTab, 0, DPCurrentTab) == DPCurrentTab && !DPHandedToDia(@"https://pinned.example/c"),
          "a link on the same site stays in the tab");
    CHECK(DPDecide(pinned, @"https://elsewhere.test/b", DPForegroundTab, 4, DPForegroundTab) == DPIgnoreAction && DPHandedToDia(@"https://elsewhere.test/b"),
          "a target=_blank link that leaves the site opens in Dia's own Peek too");
    CHECK(DPDecide(pinned, @"mailto:someone@elsewhere.test", DPCurrentTab, 0, DPCurrentTab) == DPCurrentTab, "a link that isn't a web page is left to Dia");
    CHECK(DPDecide(pinned, @"https://elsewhere.test/b", DPCurrentTab, 0, DPPeekDisposition) == DPPeekDisposition && gDecides == 1 &&
              !DPHandedToDia(@"https://elsewhere.test/b"),
          "when Dia already opens Peek for the link, its answer goes through untouched and nothing opens twice");
    gModifiers = NSEventModifierFlagCommand;
    CHECK(DPDecide(pinned, @"https://elsewhere.test/b", DPCurrentTab, 0, DPCurrentTab) == DPCurrentTab, "a modified click is left to Dia");
    gModifiers = 0;

    DPPeekPinnedLinks.on = NO;
    CHECK(DPDecide(pinned, @"https://elsewhere.test/b", DPCurrentTab, 0, DPCurrentTab) == DPCurrentTab, "with the tweak off the link stays in the tab");
    DPPeekPinnedLinks.on = YES;
    DPPeekPinnedNative = NO;
    CHECK(DPDecide(pinned, @"https://elsewhere.test/b", DPCurrentTab, 0, DPCurrentTab) == DPCurrentTab, "a Dia whose Peek isn't known keeps its own answer");
    DPPeekPinnedNative = YES;

    [tab removeFromSuperview];
    tab = DPShowPinTab(@"Pin");
    CHECK(DPDecide(pinned, @"https://elsewhere.test/b", DPCurrentTab, 0, DPCurrentTab) == DPCurrentTab, "a tab that isn't pinned keeps its links");
    [tab removeFromSuperview];

    tab = DPShowPinTab(@"Unpin");
    DPPeek.on = YES;
    DPDecide(pinned, @"https://elsewhere.test/b", DPCurrentTab, 0, DPCurrentTab);
    CHECK(!DPHandedToDia(@"https://elsewhere.test/b"), "with DiaTweaks' own Peek on, the link goes to its card as before, never to Dia's");
    [tab removeFromSuperview];
    DPPeek.on = peekWas;
    DPPeekPinnedLinks.on = pinnedWas;
    gPolicy = DPCurrentTab;
}

static void DPDidCreate(id source, id fresh, NSURL *url, NSInteger disposition) {
    [gDelegate webContents:source didCreateNewWebContent:fresh targetURL:url disposition:disposition];
}

static BOOL DPWarmFor(NSWindow *window, NSString *hover, ArcWebContents **page, NSView **host) {
    DPHover(DPPeekSourcePage, hover);
    BOOL warmed = DPPumpUntil(^BOOL { return [DPPeekWarmSlots objectForKey:window] != nil; });
    DPPeekWarmSlot *slot = [DPPeekWarmSlots objectForKey:window];
    if (page) *page = slot.page;
    if (host) *host = slot.view;
    return warmed;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        CHECK(DPTestPeekNamesOnly(YES), "only this Dia's Peek classes are registered");
        DPHookClass(object_getClass(NSEvent.class), @selector(modifierFlags), (IMP)DPEvent_modifierFlags);
        DPHookClass(object_getClass(NSEvent.class), @selector(addLocalMonitorForEventsMatchingMask:handler:), (IMP)DPEvent_addLocalMonitor);
        DPHookClass(object_getClass(NSEvent.class), @selector(removeMonitor:), (IMP)DPEvent_removeMonitor);
        DPHookClass(NSApp.class, @selector(keyWindow), (IMP)DPApp_keyWindow);

        gWindow = [[DPPreloadTestWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 900, 600) styleMask:NSWindowStyleMaskTitled
                                                        backing:NSBackingStoreBuffered defer:NO];
        gWindow.releasedWhenClosed = NO;
        gBrowser = [ArcBrowser new];
        gDelegate = [_TtC3ADK18WebContentChromium new];
        ArcWebContents *source = DPMakeSource(gWindow, @"https://example.com/a");
        DPPeekSourcePage = source;

        NSURL *urlB = [NSURL URLWithString:@"https://example.com/b"];
        NSURL *urlC = [NSURL URLWithString:@"https://example.com/c"];

        DPPeek.on = NO;
        DPPeekPinnedLinks.on = NO;
        DPPeek.install();
        DPPeekPreload.install();

        CHECK(!DPPeekPreload.unavailable, "the tweak finds Dia's Peek");
        CHECK(!DPPeekPreload.defaultOn && !DPPeekPreload.experimental, "Preload Peek on Hover starts off");
        CHECK(!DPPeekPreloadIsOn(), "the tweak's native preload is off until it's turned on");
        CHECK(gMonitorHandler == nil, "installing the tweak while it's off doesn't watch the keyboard");

        gOriginalCalls = 0;
        ArcWebContents *straight = [ArcWebContents new];
        DPDidCreate(source, straight, urlB, DPPeekDisposition);
        CHECK(gOriginalCalls == 1 && gOriginalNew == straight && straight.loads == 0 && straight.closes == 0 && !DPPeekHasWarm(),
              "with the tweak off Dia's new page goes straight through untouched");

        gFactoryCreates = 0;
        DPHoldShift();
        DPHover(source, urlB.absoluteString);
        DPPumpFor(0.12);
        CHECK(!DPPeekHasWarm() && gFactoryCreates == 0, "with the tweak off a Shift-hover warms nothing");

        DPPeekPreload.on = YES;
        DPPeekPreload.apply(&DPPeekPreload);
        CHECK(gMonitorHandler != nil && (gMonitorMask & NSEventMaskFlagsChanged) && (gMonitorMask & NSEventMaskKeyDown),
              "turning the tweak on watches Shift and typing");

        {
            DPHoldShift();
            gFactoryCreates = 0;
            ArcWebContents *warm = nil;
            NSView *warmHost = nil;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "holding Shift over a link warms a page for the window");
            CHECK(warm != nil && [warm.url isEqual:urlB] && gFactoryCreates == 1, "the warm page is a new renderer loading the hovered link");
            CHECK(warmHost.window == gWindow && warmHost.isHiddenOrHasHiddenAncestor && warm.attachedHost == warmHost,
                  "the warm page loads in a hidden view of the window");
            CHECK(objc_getAssociatedObject(warm, NSSelectorFromString(@"dp_nonTabWebContents")) != nil, "a warm page isn't a tab's page");

            DPPeekPreload.on = NO;
            CHECK([DPPeekPreload.verify(&DPPeekPreload) isEqualToString:@"a warmed page is still loading in the background"],
                  "verify catches a warm page left behind with the tweak off");
            DPPeekPreload.on = YES;
            CHECK(DPPeekPreload.verify(&DPPeekPreload) == nil, "verify passes with the tweak on");

            DPPeekCoolIn(gWindow);
            CHECK(!DPPeekHasWarm() && warm.closes == 1 && warmHost.superview == nil && warm.attachedHost == nil,
                  "cooling the window closes the warm page and lets go of its hidden host");
        }

        {
            DPPeekWarmIdle = 0.08;
            ArcWebContents *warm = nil;
            NSView *warmHost = nil;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "a hovered link warms a page while the window is idle");
            CHECK(DPPumpUntil(^BOOL { return !DPPeekHasWarm(); }), "a warm page nobody opens cools itself");
            CHECK(warm.closes == 1 && warmHost.superview == nil, "the idle warm page is closed and detached");
            DPPeekWarmIdle = 25;
        }

        {
            ArcWebContents *warm = nil;
            NSView *warmHost = nil;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "a hovered link warms a page while Shift is held");
            DPReleaseShift();
            CHECK(!DPPeekHasWarm() && warm.closes == 1 && warmHost.superview == nil, "letting go of Shift drops the page it was warming");
            DPHoldShift();
        }

        {
            ArcWebContents *warm = nil;
            NSView *warmHost = nil;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "the hovered link warms a page to hand over");
            gOriginalCalls = 0;
            gOriginalNew = nil;
            ArcWebContents *fresh = [ArcWebContents new];
            DPDidCreate(source, fresh, urlB, DPPeekDisposition);
            CHECK(gOriginalCalls == 1 && gOriginalNew == warm && gOriginalSource == source && [gOriginalURL isEqual:urlB]
                      && gOriginalDisposition == DPPeekDisposition,
                  "Dia's Peek opens the pre-warmed page instead of the fresh one");
            CHECK(!DPPeekHasWarm() && warmHost.superview == nil && warm.attachedHost == nil, "the warmed page leaves its hidden host for the Peek");
            CHECK(warm.closes == 0 && objc_getAssociatedObject(warm, NSSelectorFromString(@"dp_nonTabWebContents")) == nil,
                  "the handed-over page counts as a tab's page and stays open");
            CHECK(fresh.loads == 1 && fresh.closes == 1 && [fresh.url.absoluteString isEqual:@"about:blank"],
                  "the fresh page Dia made is blanked and closed instead of left running");
        }

        {
            ArcWebContents *warm = nil;
            NSView *warmHost = nil;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "the hovered link warms a page again");
            gOriginalCalls = 0;
            gOriginalNew = nil;
            ArcWebContents *other = [ArcWebContents new];
            DPDidCreate(source, other, urlC, DPPeekDisposition);
            CHECK(gOriginalCalls == 1 && gOriginalNew == other && [gOriginalURL isEqual:urlC], "a Shift-click on another link keeps Dia's fresh page");
            CHECK(!DPPeekHasWarm() && warm.closes == 1 && warmHost.superview == nil, "the page warmed for the other link is closed");
            CHECK(other.closes == 0 && other.loads == 0, "the page Dia keeps isn't discarded");
        }

        {
            ArcWebContents *warm = nil;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, nil), "a hover warms a page before an unrelated new tab");
            gOriginalCalls = 0;
            ArcWebContents *popup = [ArcWebContents new];
            DPDidCreate(source, popup, urlB, DPForegroundTab);
            CHECK(gOriginalCalls == 1 && gOriginalNew == popup && DPPeekHasWarm(), "a new tab keeps its own page and leaves the warm one alone");
            DPPeekGiving = YES;
            ArcWebContents *given = [ArcWebContents new];
            DPDidCreate(source, given, urlB, DPPeekDisposition);
            DPPeekGiving = NO;
            CHECK(gOriginalNew == given && DPPeekHasWarm(), "a page Dia gives itself doesn't take the warm one");
            DPPeekCoolIn(gWindow);
        }

        {
            DPPeekHost *host = DPMakeHost(gWindow, YES, NO);
            gFactoryCreates = 0;
            DPHover(source, @"https://example.com/d");
            DPPumpFor(0.15);
            CHECK(!DPPeekHasWarm() && gFactoryCreates == 0, "an open Peek keeps the next hover from warming a page");

            DPTestHostExpanded(host) = NO;
            ArcWebContents *warm = nil;
            NSView *warmHost = nil;
            CHECK(DPWarmFor(gWindow, @"https://example.com/e", &warm, &warmHost), "a leftover closed Peek host still lets a hover warm a page");

            host.hidden = YES;
            CHECK(DPPeekHasWarm(), "hiding the host leaves the warm page alone");
            host.hidden = NO;
            CHECK(!DPPeekHasWarm() && warm.closes == 1, "showing a Peek drops the page warmed behind it");

            CHECK(DPWarmFor(gWindow, @"https://example.com/f", &warm, &warmHost), "a hover warms a page while the host is off screen");
            [host removeFromSuperview];
            [gWindow.contentView addSubview:host];
            CHECK(!DPPeekHasWarm() && warm.closes == 1, "a Peek host coming back on screen drops the warm page");
            [host removeFromSuperview];
        }

        {
            gLookAheadDelay = 0.2;
            gFactoryCreates = 0;
            DPHoldShift();
            DPHover(source, @"https://example.com/g");
            DPTypeKey(@"G");
            DPPumpFor(0.3);
            CHECK(!DPPeekHasWarm() && gFactoryCreates == 0, "typing a capital letter never warms the link under the pointer");

            DPHover(source, @"https://example.com/h");
            DPReleaseShift();
            DPPumpFor(0.3);
            CHECK(!DPPeekHasWarm() && gFactoryCreates == 0, "releasing Shift before the delay passes never warms");

            DPHoldShift();
            DPHover(source, @"https://example.com/i");
            DPHover(source, @"");
            DPPumpFor(0.3);
            CHECK(!DPPeekHasWarm() && gFactoryCreates == 0, "moving off the link never warms");
            gLookAheadDelay = 0.02;
        }

        {
            DPHoldShift();
            ArcWebContents *warm = nil;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, nil), "a hover warms a page before the tweak is turned off");
            DPPeekPreload.on = NO;
            DPPeekPreload.apply(&DPPeekPreload);
            CHECK(!DPPeekHasWarm() && warm.closes == 1, "turning the tweak off drops the warm page straight away");
            CHECK(gMonitorHandler == nil, "turning the tweak off stops watching the keyboard");
            CHECK(DPPeekPreload.verify(&DPPeekPreload) == nil, "verify passes with the tweak off");

            DPPeekPreload.on = YES;
            DPPeekPreload.apply(&DPPeekPreload);
            CHECK(DPPeekPreload.verify(&DPPeekPreload) == nil, "verify passes with the tweak on");

            DPPeek.on = YES;
            CHECK(!DPPeekPreloadIsOn(), "DiaTweaks' own Peek owns hover preloading while it's on");
            DPPeek.on = NO;
            DPPeekPreload.apply(&DPPeekPreload);
            CHECK(gMonitorHandler != nil, "the tweak watches the keyboard again once DiaTweaks' Peek is off");
        }

        {
            DPHoldShift();
            CHECK(DPIsWebURL([NSURL URLWithString:@"http://127.0.0.1:8765/b.html"]), "an http link is a web URL");
            CHECK(DPIsWebURL([NSURL URLWithString:@"https://example.com/a"]), "an https link is a web URL");
            CHECK(!DPIsWebURL([NSURL URLWithString:@"127.0.0.1:8765/b.html"]), "a bare host and port isn't a web URL");
            CHECK(!DPIsWebURL([NSURL URLWithString:@"/relative/path"]), "a relative path isn't a web URL");
            CHECK(!DPIsWebURL([NSURL URLWithString:@"mailto:hi@ja.mt"]), "a mailto link isn't a web URL");
            CHECK(!DPIsWebURL(nil) && !DPIsWebURL((NSURL *)@"https://example.com"), "only a URL can be a web URL");

            // Chromium drops http:// from the status text of an http link, so a bare host and port has to be read as one.
            ArcWebContents *warm = nil;
            CHECK(DPWarmFor(gWindow, @"127.0.0.1:8765/b.html", &warm, nil), "a hovered http link without its scheme warms a page");
            CHECK([warm.url.absoluteString isEqualToString:@"http://127.0.0.1:8765/b.html"], "the warm page loads the bare host as http");
            DPPeekCoolIn(gWindow);

            CHECK(DPWarmFor(gWindow, @"example.com/path?a=1", &warm, nil), "a bare host with a path and a query warms a page");
            CHECK([warm.url.absoluteString isEqualToString:@"http://example.com/path?a=1"], "the bare host gets http in front of it");
            DPPeekCoolIn(gWindow);

            CHECK(DPWarmFor(gWindow, @"localhost:3000/test", &warm, nil), "localhost with a port warms a page");
            CHECK([warm.url.absoluteString isEqualToString:@"http://localhost:3000/test"], "localhost keeps its port");
            DPPeekCoolIn(gWindow);

            CHECK(DPWarmFor(gWindow, @"127.0.0.1:8765/b.html", &warm, nil) && DPIsWebURL(warm.url), "the page warmed for a bare host is a real web page");

            gFactoryCreates = 0;
            for (NSString *text in @[ @"mailto:hi@ja.mt", @"javascript:void(0)", @"about:blank", @"/relative/path", @"Loading...", @"mailto:a@b.com?u=https://x",
                                      @"file:///tmp/x", @"tel:5551234?u=https://x", @"mailto:1234?u=http://x/y" ]) {
                DPHover(source, text);
                DPPumpFor(0.05);
                CHECK(!DPPeekHasWarm() && gFactoryCreates == 0, "a status bubble that names no web link warms nothing");
            }

            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, nil), "a web link warms a page before a mailto hover");
            DPHover(source, @"mailto:hi@ja.mt");
            CHECK(!DPPeekHasWarm() && warm.closes == 1, "moving from the link onto a mailto link drops the warm page");
        }

        {
            ArcWebContents *warm = nil;
            NSView *warmHost = nil;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "the hovered link warms a page for the colour test");
            DPPeekTopBandCatcher *catcher = warm.topBandDelegate;
            CHECK([catcher isKindOfClass:DPPeekTopBandCatcher.class], "a warmed page hands its top band colour to a catcher");

            DPTopBandDelegate *dia = [DPTopBandDelegate new];
            DPTestColor *color = [DPTestColor new];
            [catcher webContents:warm didSampleTopBandColor:color shouldCrossfade:YES];
            CHECK(dia.colours == 0, "Dia isn't listening for the colour while the page is only warmed");

            ArcWebContents *fresh = [ArcWebContents new];
            DPDidCreate(source, fresh, urlB, DPPeekDisposition);
            CHECK(gOriginalNew == warm, "Dia's Peek takes the warm page over");
            [warm setTopBandColorDelegate:dia];
            CHECK(dia.colours == 1 && dia.color == color && dia.crossfades == 0,
                  "Dia's own delegate hears the colour sampled while the page warmed, without a crossfade");

            NSView *pane = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
            [gWindow.contentView addSubview:pane];
            [warm attachToPaneHostView:pane];
            CHECK(dia.colours == 2 && dia.color == color && dia.crossfades == 0,
                  "mounting the page in Dia's pane replays the colour for the pane's own subscriber");
            CHECK(warm.attachedHost == pane, "the warm page is attached to Dia's pane");
            CHECK(DPGet(warm, &DPPeekTopBandKey) == nil, "the page drops the catcher once Dia has the colour");
            [pane removeFromSuperview];
        }

        {
            DPHoldShift();
            gBrowserOfPage = [NSMapTable weakToStrongObjectsMapTable];
            // Chromium drops http:// from the status text, so a :// further along belongs to the query, path or fragment.
            NSArray<NSArray<NSString *> *> *hovers = @[
                @[ @"example.com/login?next=https://foo.com", @"http://example.com/login?next=https://foo.com" ],
                @[ @"127.0.0.1:8765/go?u=http://bar", @"http://127.0.0.1:8765/go?u=http://bar" ],
                @[ @"example.com?u=https://x", @"http://example.com?u=https://x" ],
                @[ @"example.com#https://x", @"http://example.com#https://x" ],
                @[ @"example.com/go?u=https://x", @"http://example.com/go?u=https://x" ],
                @[ @"[::1]:8080/go?u=https://x", @"http://[::1]:8080/go?u=https://x" ],
                @[ @"https://a.com/x", @"https://a.com/x" ],
                @[ @"https://a.com/x?u=https://b.com", @"https://a.com/x?u=https://b.com" ],
            ];
            for (NSArray<NSString *> *pair in hovers) {
                ArcWebContents *warm = nil;
                NSString *warms = [NSString stringWithFormat:@"hovering %@ warms a page", pair[0]];
                CHECK(DPWarmFor(gWindow, pair[0], &warm, nil), warms.UTF8String);
                NSString *loads = [NSString stringWithFormat:@"%@ loads %@, not %@", pair[0], pair[1], warm.url.absoluteString];
                CHECK([warm.url.absoluteString isEqualToString:pair[1]], loads.UTF8String);
                DPPeekCoolIn(gWindow);
            }
        }

        {
            DPHoldShift();
            ArcWebContents *tab2 = DPMakeSource(gWindow, @"https://example.com/other");
            DPPeekSourcePage = source;
            ArcWebContents *warm = nil;
            NSView *warmHost = nil;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "the first tab warms a link");
            gOriginalCalls = 0;
            gOriginalNew = nil;
            ArcWebContents *fresh = [ArcWebContents new];
            DPDidCreate(tab2, fresh, urlB, DPPeekDisposition);
            CHECK(gOriginalCalls == 1 && gOriginalNew == fresh && gOriginalSource == tab2,
                  "another tab Shift-clicking the same link keeps its own page, which belongs to its own profile");
            CHECK(!DPPeekHasWarm() && warm.closes == 1 && warmHost.superview == nil && fresh.closes == 0 && fresh.loads == 0,
                  "the page warmed for the first tab is closed and the second tab's page is left alone");

            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "the first tab warms the link again");
            CHECK(DPPeekTakeWarmForSource(gWindow, tab2, urlB) == nil && !DPPeekHasWarm() && warm.closes == 1 && warmHost.superview == nil,
                  "taking a warm page for another tab discards it");
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "and the first tab warms it once more");
            CHECK(DPPeekTakeWarmForSource(gWindow, source, urlB) == warm && warm.closes == 0 && !DPPeekHasWarm() && warmHost.superview == nil,
                  "the tab a page was warmed for gets it");
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "the page is warmed once more");
            CHECK(DPPeekTakeWarmForURL(gWindow, urlB) == warm && warm.closes == 0, "asking by link alone still takes the warm page");

            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "the first tab warms a link before the second hovers it");
            gFactoryCreates = 0;
            DPPeekSourcePage = tab2;
            DPHover(tab2, urlB.absoluteString);
            DPPeekWarmSlot *slot = nil;
            BOOL rewarmed = DPPumpUntil(^BOOL { return [DPPeekWarmSlots objectForKey:gWindow].source == tab2; });
            slot = [DPPeekWarmSlots objectForKey:gWindow];
            CHECK(rewarmed && slot.page != warm && warm.closes == 1 && gFactoryCreates == 1,
                  "hovering the same link from another tab warms a page of its own rather than reusing the first tab's");
            DPPeekCoolIn(gWindow);

            // Opening from the card path takes the same care.
            DPPeekSourcePage = source;
            DPPeek.on = YES;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, &warmHost), "the first tab warms for a DiaTweaks card");
            gFactoryCreates = 0;
            gOriginalNew = nil;
            DPPeekOpen(gWindow, @"tab-1", urlB, NSZeroPoint, gDelegate, tab2);
            CHECK(gOriginalNew != nil && gOriginalNew != warm && warm.closes == 1 && gFactoryCreates == 1 && !DPPeekHasWarm(),
                  "a card opened from another tab discards the warm page and builds its own");
            DPPumpFor(0.05);
            DPPeek.on = NO;
        }

        {
            DPHoldShift();
            ArcBrowser *profileA = [ArcBrowser new], *profileB = [ArcBrowser new];
            profileA.name = @"A";
            profileB.name = @"B";
            ArcBrowser *frontBrowser = gBrowser;
            gBrowser = profileA;
            ArcWebContents *restored = DPMakeSource(gWindow, @"https://example.com/restored");
            DPPeekSourcePage = restored;
            [gBrowserOfPage setObject:profileB forKey:restored];
            ArcWebContents *warm = nil;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, nil), "a restored tab warms a page");
            CHECK([warm.tag isEqualToString:@"B"], "the warm page belongs to the profile that owns the restored tab, not the window's front profile");
            DPPeekCoolIn(gWindow);
            [gBrowserOfPage removeObjectForKey:restored];
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warm, nil) && [warm.tag isEqualToString:@"A"],
                  "a tab nobody can place falls back to the window's browser");
            DPPeekCoolIn(gWindow);
            gBrowser = frontBrowser;
            DPPeekSourcePage = source;
        }

        {
            DPHoldShift();
            DPPreloadTestWindow *second = [[DPPreloadTestWindow alloc] initWithContentRect:NSMakeRect(-30000, -29000, 900, 600) styleMask:NSWindowStyleMaskTitled
                                                                                  backing:NSBackingStoreBuffered defer:NO];
            second.releasedWhenClosed = NO;
            ArcWebContents *far = DPMakeSource(second, @"https://example.com/far");
            gBrowserAskedFor = nil;
            CHECK(DPPeekCanOpen(far) && gBrowserAskedFor == second, "a page in another window asks for that window's browser, not the key window's");
            CHECK(DPPeekSearchURL(far, @"x") != nil && gBrowserAskedFor == second, "and so does a search typed for it");

            ArcWebContents *warmHere = nil, *warmFar = nil;
            DPPeekSourcePage = source;
            CHECK(DPWarmFor(gWindow, urlB.absoluteString, &warmHere, nil), "the key window's tab warms a page");
            DPPeekSourcePage = far;
            DPHover(far, @"https://example.com/far2");
            BOOL farWarm = DPPumpUntil(^BOOL { return [DPPeekWarmSlots objectForKey:second] != nil; });
            warmFar = [DPPeekWarmSlots objectForKey:second].page;
            CHECK(farWarm && warmFar != nil && [DPPeekWarmSlots objectForKey:gWindow].page == warmHere,
                  "hovering a link in another window warms a page there, leaving the key window's alone");
            DPHover(far, @"");
            CHECK([DPPeekWarmSlots objectForKey:second] == nil && warmFar.closes == 1 && [DPPeekWarmSlots objectForKey:gWindow].page == warmHere && warmHere.closes == 0,
                  "moving off a link only drops the page warmed in its own window");
            DPReleaseShift();
            CHECK(!DPPeekHasWarm() && warmHere.closes == 1, "letting go of Shift drops every window's warm page");
            DPHoldShift();
            [second close];
            DPPeekSourcePage = source;
        }

        Class delegateClass = objc_getClass(DPDiaWebContent);
        CHECK(DPIsHooked(delegateClass, @selector(webContents:didCreateNewWebContent:targetURL:disposition:), (IMP)DPPreload_didCreate),
              "Dia's new-page hook keeps the tweak outermost, so it sees a warm page first");
        CHECK(DPPeekPreloadIsOn() && DPPeekPreload.verify(&DPPeekPreload) == nil, "verify keeps passing after a full run");

        DPPeekCool();
        CHECK(!DPPeekHasWarm(), "no warm page is left at the end");
        DPPeekPreload.on = NO;
        DPPeekPreload.apply(&DPPeekPreload);
        [gWindow close];

        if (failures) printf("%d FAILURES\n", failures);
        else printf("all peek-preload checks passed\n");
        DPTestPinnedNative();
        return failures != 0;
    }
}
