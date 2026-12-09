#import "Patches/Peek/Peek.h"
#import "Patches/PeekAnimation/PeekAnimation.h"
#import "Patches/PeekTabIndicator/PeekTabIndicator.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <unistd.h>
#import "peek-classes.h"

static int failures;
static void Check(BOOL ok, const char *message) {
    if (!ok) { fprintf(stderr, "FAIL: %s\n", message); failures++; }
}

static char gDomain[64];
static NSMapTable<NSWindow *, id> *gScriptWindows;
static NSMutableArray *gTrackedPages;
static int gCreateCalls, gCloseCalls, gCancelCalls, gMouseCalls;
static NSMutableArray *gControllers;

@interface DPTabMock : NSObject
@property (nonatomic, copy) NSString *tabId;
@end
@implementation DPTabMock
+ (instancetype)tabWithID:(NSString *)tabId { DPTabMock *tab = [self new]; tab.tabId = tabId; return tab; }
@end

@interface DPScriptWindowMock : NSObject
@property (nonatomic, strong) NSMutableArray<DPTabMock *> *appleScriptTabs;
@property (nonatomic, copy) NSString *activeID;
@end
@implementation DPScriptWindowMock
- (id)activeTab { return self.activeID ? [DPTabMock tabWithID:self.activeID] : nil; }
@end

id DPScriptWindow(NSWindow *window) { return [gScriptWindows objectForKey:window]; }
NSString *DPTabID(id tab) { return [tab respondsToSelector:@selector(tabId)] ? [tab valueForKey:@"tabId"] : nil; }
NSString *DPActiveTabIDIn(id scriptWindow) { return DPTabID([scriptWindow valueForKey:@"activeTab"]); }
NSString *DPActiveTabID(NSWindow *window) {
    id scripted = DPScriptWindow(window);
    return scripted ? DPActiveTabIDIn(scripted) : nil;
}

// The two seams Peek's own pages provide, narrowed to what a Peek host needs to name its page and source.
void DPPeekTrackPage(id page) {
    if (!page) return;
    if (!gTrackedPages) gTrackedPages = [NSMutableArray array];
    if (![gTrackedPages containsObject:page]) [gTrackedPages addObject:page];
}

NSArray *DPPeekKnownWebContents(void) { return gTrackedPages ?: @[]; }

@interface NSObject (DPPeekTabIndicatorTestPage)
- (NSView *)nativeView;
@end

id DPPeekWebContentsUnder(NSView *container) {
    if (!container) return nil;
    for (id page in DPPeekKnownWebContents()) {
        NSView *view = [page respondsToSelector:@selector(nativeView)] ? [page nativeView] : nil;
        if (view && [view isDescendantOf:container]) return page;
    }
    return nil;
}

id DPPeekSourceWebContentsIn(NSWindow *window, NSView *excludingSubtree) {
    NSString *active = DPActiveTabID(window);
    id fallback = nil;
    for (id page in DPPeekKnownWebContents()) {
        NSView *view = [page respondsToSelector:@selector(nativeView)] ? [page nativeView] : nil;
        if (!view || view.window != window || view.isHiddenOrHasHiddenAncestor) continue;
        if (excludingSubtree && [view isDescendantOf:excludingSubtree]) continue;
        if (active && [DPPageID(page) isEqual:active]) return page;
        if (!fallback) fallback = page;
    }
    return fallback;
}

BOOL DPPeekResponderInChat(id responder) {
    if (![responder isKindOfClass:NSView.class]) return NO;
    for (NSView *view = responder; view; view = view.superview)
        if (DPIsKind(view, DPDiaAssistantPanel)) return YES;
    return NO;
}

void DPOnLaunch(void (^block)(void)) { block(); }

// The animation host reader is real; what it hands to the genie is not needed here.
DPPatch DPPeekAnimation;
double DPNativePeekDarkness(void) { return 0; }
void DPPeekRetarget(NSView *host, DPPeekHostInfo *info, DPPeekState *state) {}

@interface ArcWebContents : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, strong) NSView *nativeView;
@property (nonatomic, strong) NSURL *url;
@end

@implementation ArcWebContents
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"identifier"] ? self.identifier : nil; }
- (void)close { gCloseCalls++; }
- (void)closeWithForegroundCommitTiming:(NSInteger)timing { gCloseCalls++; }
@end

@interface _TtC3ADK18WebContentChromium : NSObject
@end

@implementation _TtC3ADK18WebContentChromium
- (void)webContents:(id)source didCreateNewWebContent:(id)page targetURL:(NSURL *)url disposition:(NSInteger)disposition {
    gCreateCalls++;
}
- (void)webContents:(id)page finalizeDiscardRequest:(BOOL)discarded {}
@end

@interface DPFocusView : NSView
@end

@implementation DPFocusView
- (BOOL)acceptsFirstResponder { return YES; }
@end

@interface _TtC10TabSidebar17SidebarHeaderView : NSView
@end
@implementation _TtC10TabSidebar17SidebarHeaderView
@end

@interface DPTestTabStrip : NSView
@end
@implementation DPTestTabStrip
@end

@interface _TtC11ContentPane15ContentPaneView : NSView
@end
@implementation _TtC11ContentPane15ContentPaneView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; }
@end

@interface _TtC20AssistantPanelUIBase22AssistantPanelRootView : DPFocusView
@end
@implementation _TtC20AssistantPanelUIBase22AssistantPanelRootView
@end

@interface _TtC15BoostCommandBar8RootView : DPFocusView
@end
@implementation _TtC15BoostCommandBar8RootView
@end

@interface DPFakeTabState : NSObject
@property (nonatomic, copy) NSString *selectionStyle, *contentID;
@property (nonatomic, strong) NSNumber *hovered;
@end

@implementation DPFakeTabState
- (NSString *)description {
    return self.contentID ? [NSString stringWithFormat:@"state(contentIDs: [%@], selectionStyle: %@)", self.contentID, self.selectionStyle ?: @"nil"]
                          : [NSString stringWithFormat:@"state(selectionStyle: %@)", self.selectionStyle ?: @"nil"];
}
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"isHovered"]) return self.hovered;
    return [key isEqualToString:@"selectionStyle"] ? self.selectionStyle : nil;
}
@end

@interface DPFakeTabSubject : NSObject
@property (nonatomic, strong) DPFakeTabState *currentValue;
@end

@implementation DPFakeTabSubject
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"currentValue"] ? self.currentValue : nil; }
@end

@interface DPFakeTabVM : NSObject
@property (nonatomic, strong) DPFakeTabSubject *stateSubject;
@end

@implementation DPFakeTabVM
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"stateSubject"] ? self.stateSubject : nil; }
@end

@interface _TtC5TabUI7TabView : NSView
@property (nonatomic, strong) DPFakeTabVM *viewModel;
@end

@implementation _TtC5TabUI7TabView
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"viewModel"] ? self.viewModel : nil; }
@end

@interface _TtC5TabUI15TabDockItemView : NSView
@property (nonatomic, strong) DPFakeTabVM *viewModel;
@end

@implementation _TtC5TabUI15TabDockItemView
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"viewModel"] ? self.viewModel : nil; }
@end

@interface DPFocusTabRow : _TtC5TabUI7TabView
@end

@implementation DPFocusTabRow
- (BOOL)acceptsFirstResponder { return YES; }
@end

@interface DPTestPeekHostView : NSView {
  @public
#ifdef DP_TEST_DIA_161
    NSView *$__lazy_storage_$_transitionView, *$__lazy_storage_$_cardView, *$__lazy_storage_$_contentContainerView, *$__lazy_storage_$_transitionSourceImageView;
    BOOL isExpanded, isAnimating;
    NSRect expandedFrame, sourceRectInWindow;
    CGFloat sourceCornerRadius, dismissalProgress;
#else
    NSView *transitionView, *cardView, *contentContainerView, *transitionSourceImageView;
    BOOL expanded, isAnimating;
    NSRect expandedFrame, sourceRectInWindow;
    CGFloat sourceCornerRadius, dismissalProgress;
#endif
}
@end

@implementation DPTestPeekHostView
- (void)cancelOperation:(id)sender { gCancelCalls++; }
- (void)mouseDown:(NSEvent *)event { gMouseCalls++; }
@end

@interface DPTestPeekViewController : NSViewController {
  @public
    BOOL hasPresented, isDismissing;
}
@end
@implementation DPTestPeekViewController
@end

@interface DPPeekTabIndicatorWindow : NSWindow
@property BOOL fakeKey;
@end

@implementation DPPeekTabIndicatorWindow
- (BOOL)isVisible { return YES; }
- (BOOL)isKeyWindow { return self.fakeKey; }
@end

@interface DPLittlePeekWindow : DPPeekTabIndicatorWindow
@end
@implementation DPLittlePeekWindow
@end

static void DrainMain(void) {
    for (int turn = 0; turn < 4; turn++) {
        __block BOOL drained = NO;
        dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:20];
        while (!drained && deadline.timeIntervalSinceNow > 0)
            [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
}

static void RunLoop(CFTimeInterval seconds) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
}

static NSUInteger BadgeCount(NSView *root) {
    NSUInteger count = [NSStringFromClass(root.class) containsString:@"PeekTabBadge"] ? 1 : 0;
    for (NSView *sub in root.subviews) count += BadgeCount(sub);
    return count;
}

static void Hover(NSView *badge, BOOL entered) {
    ((void (*)(id, SEL, id))objc_msgSend)(badge, entered ? @selector(mouseEntered:) : @selector(mouseExited:), nil);
}

static NSView *BadgeOn(NSView *tab) {
    for (NSView *sub in tab.subviews)
        for (NSView *inner in sub.subviews)
            if ([inner isKindOfClass:NSTextField.class] && [((NSTextField *)inner).stringValue isEqualToString:@"👀"]) return sub;
    return nil;
}

static DPPeekTabIndicatorWindow *MakeWindowOf(Class kind, NSRect frame) {
    DPPeekTabIndicatorWindow *window = [[kind alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.fakeKey = YES;
    return window;
}

static DPPeekTabIndicatorWindow *MakeWindow(NSRect frame) { return MakeWindowOf(DPPeekTabIndicatorWindow.class, frame); }

static _TtC5TabUI7TabView *MakeTabRow(NSView *parent, NSString *contentID, NSString *style) {
    _TtC5TabUI7TabView *tab = [[_TtC5TabUI7TabView alloc] initWithFrame:NSMakeRect(0, 0, 180, 32)];
    DPFakeTabVM *vm = [DPFakeTabVM new];
    vm.stateSubject = [DPFakeTabSubject new];
    vm.stateSubject.currentValue = [DPFakeTabState new];
    vm.stateSubject.currentValue.contentID = contentID;
    vm.stateSubject.currentValue.selectionStyle = style;
    tab.viewModel = vm;
    [parent addSubview:tab];
    return tab;
}

static _TtC5TabUI15TabDockItemView *MakePinnedTile(NSView *parent, NSString *contentID, NSString *style) {
    _TtC5TabUI15TabDockItemView *tile = [[_TtC5TabUI15TabDockItemView alloc] initWithFrame:NSMakeRect(0, 0, 44, 44)];
    DPFakeTabVM *vm = [DPFakeTabVM new];
    vm.stateSubject = [DPFakeTabSubject new];
    vm.stateSubject.currentValue = [DPFakeTabState new];
    vm.stateSubject.currentValue.contentID = contentID;
    vm.stateSubject.currentValue.selectionStyle = style;
    tile.viewModel = vm;
    [parent addSubview:tile];
    return tile;
}

static DPTestPeekHostView *MakeHost(NSView *parent, ArcWebContents *page, BOOL expanded) {
    DPTestPeekHostView *host =
        [[DPTestPeekHostView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
    DPTestHostTransition(host) = [[NSView alloc] initWithFrame:host.bounds];
    DPTestHostCard(host) = [[DPFocusView alloc] initWithFrame:NSMakeRect(100, 100, 400, 250)];
    DPTestHostContainer(host) = [[DPFocusView alloc] initWithFrame:DPTestHostCard(host).bounds];
    DPTestHostSource(host) = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    host->expandedFrame = DPTestHostCard(host).frame;
    DPTestHostExpanded(host) = expanded;
    [host addSubview:DPTestHostTransition(host)];
    [host addSubview:DPTestHostCard(host)];
    [DPTestHostCard(host) addSubview:DPTestHostContainer(host)];
    if (page.nativeView) [DPTestHostContainer(host) addSubview:page.nativeView];
    // Dia's controller stays the host's next responder after the host leaves the window.
    DPTestPeekViewController *controller = [DPTestPeekViewController new];
    controller.view = host;
    if (!gControllers) gControllers = [NSMutableArray array];
    [gControllers addObject:controller];
    [parent addSubview:host];
    return host;
}

static DPTestPeekViewController *ControllerOf(NSView *host) {
    return (id)host.nextResponder;
}

// A window with two tabs and a source page that states no ID, as Dia 1.59 often does, and a Peek page to park.
@interface DPParkRig : NSObject
@property (nonatomic, strong) DPPeekTabIndicatorWindow *window;
@property (nonatomic, strong) DPScriptWindowMock *script;
@property (nonatomic, strong) _TtC11ContentPane15ContentPaneView *pane;
@property (nonatomic, strong) _TtC10TabSidebar17SidebarHeaderView *sidebar;
@property (nonatomic, strong) ArcWebContents *source, *peek;
@end
@implementation DPParkRig
@end

static DPParkRig *MakeRig(Class windowKind, NSRect frame, NSString *uuidX, NSString *uuidY) {
    DPParkRig *rig = [DPParkRig new];
    rig.window = MakeWindowOf(windowKind, frame);
    rig.script = [DPScriptWindowMock new];
    rig.script.appleScriptTabs = [NSMutableArray arrayWithObjects:[DPTabMock tabWithID:uuidX], [DPTabMock tabWithID:uuidY], nil];
    rig.script.activeID = uuidX;
    [gScriptWindows setObject:rig.script forKey:rig.window];
    rig.pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:rig.window.contentView.bounds];
    [rig.window.contentView addSubview:rig.pane];
    rig.sidebar = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 200, 400)];
    [rig.window.contentView addSubview:rig.sidebar];
    DPFocusView *pageHost = [[DPFocusView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    [rig.pane addSubview:pageHost];
    rig.source = [ArcWebContents new];
    rig.source.nativeView = [[DPFocusView alloc] initWithFrame:pageHost.bounds];
    [pageHost addSubview:rig.source.nativeView];
    DPPeekTrackPage(rig.source);
    rig.peek = [ArcWebContents new];
    rig.peek.identifier = [NSUUID UUID].UUIDString;
    rig.peek.nativeView = [[DPFocusView alloc] initWithFrame:NSMakeRect(0, 0, 400, 250)];
    DPPeekTrackPage(rig.peek);
    return rig;
}

static void SwitchTo(DPParkRig *rig, NSString *uuid, _TtC5TabUI7TabView *from, _TtC5TabUI7TabView *to) {
    rig.script.activeID = uuid;
    from.viewModel.stateSubject.currentValue.selectionStyle = @"none";
    to.viewModel.stateSubject.currentValue.selectionStyle = @"selected";
}

static NSEvent *ClickEvent(NSWindow *window, NSPoint point) {
    return [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point modifierFlags:0
                             timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber
                               context:nil eventNumber:0 clickCount:1 pressure:1];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        id entry = [NSClassFromString(@"DPNativePeekEntry") new];
        @autoreleasepool {
            NSView *host = [NSView new];
            [entry setValue:host forKey:@"host"];
        }
        Check(![entry valueForKey:@"host"] && [[entry valueForKey:@"parked"] boolValue],
              "a native Peek whose weak host disappeared is treated as parked even if no hide hook ran");
        Check(DPTestPeekNamesOnly(YES), "only this Dia's Peek classes are registered");
        snprintf(gDomain, sizeof gDomain, "com.diapatches.peek-tab-indicator-test.%d", getpid());
        setenv("DIATWEAKS_DOMAIN", gDomain, 1);
        gScriptWindows = [NSMapTable weakToStrongObjectsMapTable];

        NSString *uuidA = @"AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA", *uuidB = @"BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB";
        NSString *uuidC = @"CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC", *uuidPeek = @"DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD";
        NSString *uuidPin = @"EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE";

        // The contract Settings, the bug form and the wiki all read.
        Check([DPPeekTabIndicator.key isEqualToString:@"peekTabIndicator"], "the tweak keeps its key");
        Check(DPPeekTabIndicator.order == 108, "the tweak sits at order 108");
        Check([DPPeekTabIndicator.title isEqualToString:@"Show Peek Indicator on Tabs"], "the title is spelled as agreed");
        Check([DPPeekTabIndicator.symbol isEqualToString:@"eye.circle.fill"], "the tweak draws an eye");
        Check([DPPeekTabIndicator.tint isEqualToString:@"systemMintColor"], "the tweak wears the Links tint");
        Check([DPPeekTabIndicator.section isEqualToString:@"Links"], "the tweak lives in Links");
        Check(!DPPeekTabIndicator.defaultOn && !DPPeekTabIndicator.experimental, "the tweak starts off and isn't experimental");
        Check([DPPeekTabIndicator.detail isEqualToString:@"Dia parks an open Peek on its tab when you switch away, with nothing to show where you "
                                                           @"left it. Mark tabs holding a Peek with 👀 in the sidebar, tab bar and pinned tabs."],
              "the detail is the agreed copy");
        Check(DPPeekTabIndicator.detail.length <= 280, "the detail fits in a settings row");
        for (NSString *field in @[ DPPeekTabIndicator.title, DPPeekTabIndicator.detail, DPPeekTabIndicator.section, DPPeekTabIndicator.hint ])
            Check(![field containsString:@"'"], "no straight apostrophes in the copy");
        Check([DPPeekTabIndicator.hint isEqualToString:@"Works with Dia’s built-in Peek in Dia 1.59 Early Birds and later. "
                                                    @"Keep Shift-click Peek turned on in Dia → Settings → Tabs."], "the hint points at Dia's own switch");
        for (const char *const *name = DPPeekTabIndicator.classes; name && *name; name++)
            Check(DPTestPeekHasClass(*name), "the tweak names Dia classes that exist");
        Check(DPPeekTabIndicator.settings == NULL, "the 👀 has no sub-switch of its own");
        Check(DPPeekTabIndicator.rows == NULL, "the tweak adds no rows to Settings");

        DPPeekTabIndicatorWindow *window = MakeWindow(NSMakeRect(-30000, -30000, 900, 600));
        DPScriptWindowMock *sw = [DPScriptWindowMock new];
        sw.appleScriptTabs = [NSMutableArray arrayWithObjects:[DPTabMock tabWithID:uuidA], [DPTabMock tabWithID:uuidB],
                                                                 [DPTabMock tabWithID:uuidC], nil];
        sw.activeID = uuidA;
        [gScriptWindows setObject:sw forKey:window];

        _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:window.contentView.bounds];
        [window.contentView addSubview:pane];
        _TtC10TabSidebar17SidebarHeaderView *sidebar = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 200, 600)];
        [window.contentView addSubview:sidebar];
        DPFocusView *pageHost = [[DPFocusView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
        [pane addSubview:pageHost];

        ArcWebContents *sourceA = [ArcWebContents new];
        sourceA.identifier = uuidA;
        sourceA.nativeView = [[DPFocusView alloc] initWithFrame:pageHost.bounds];
        [pageHost addSubview:sourceA.nativeView];
        DPPeekTrackPage(sourceA);

        ArcWebContents *peekPage = [ArcWebContents new];
        peekPage.identifier = uuidPeek;
        peekPage.nativeView = [[DPFocusView alloc] initWithFrame:NSMakeRect(0, 0, 400, 250)];
        DPPeekTrackPage(peekPage);

        _TtC5TabUI7TabView *rowA = MakeTabRow(sidebar, uuidA, @"selected");

        DPPeekTabIndicator.install();
        Check(DPPeekTabIndicator.verify(&DPPeekTabIndicator) == nil, "verify passes before the tweak is ever turned on");

        // Off by default: a mounted Peek leaves no trace at all.
        DPTestPeekHostView *host = MakeHost(pane, peekPage, YES);
        DrainMain();
        Check(!DPPeekTabIndicator.on, "the tweak is off by default");
        Check(DPPeekTabIndicatorCount() == 0 && !DPPeekTabIndicatorWatching() && BadgeCount(window.contentView) == 0,
              "an off tweak parks nothing, watches nothing and badges nothing");

        gCreateCalls = 0;
        _TtC3ADK18WebContentChromium *delegate = [_TtC3ADK18WebContentChromium new];
        [delegate webContents:sourceA didCreateNewWebContent:peekPage targetURL:[NSURL URLWithString:@"https://peek.example"]
                  disposition:DPPeekDisposition];
        DrainMain();
        Check(gCreateCalls == 1 && DPPeekTabIndicatorCount() == 0, "an off tweak still lets Dia create the Peek and parks nothing");

        // Turning it on picks up a Peek that was already open.
        DPPeekTabIndicator.on = YES;
        DPPeekTabIndicator.apply(&DPPeekTabIndicator);
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1, "turning the tweak on adopts the Peek that is already open");
        Check(DPPeekTabIndicatorWatching(), "a parked Peek starts the tab watcher");
        Check(BadgeOn(rowA) != nil, "the 👀 lands on the sidebar tab that opened Peek");
        Check(DPPeekTabIndicator.verify(&DPPeekTabIndicator) == nil, "verify passes with a parked Peek");

        {
            NSView *badge = BadgeOn(rowA);
            Hover(badge, YES);
            Check(badge.hidden, "hovering an unpinned sidebar tab hides its 👀");
            Hover(badge, NO);
            Check(!badge.hidden, "leaving the tab brings the 👀 back");
        }

        // Tab switch away: Dia unmounts the host and builds a new one later.
        [host removeFromSuperview];
        sw.activeID = uuidB;
        rowA.viewModel.stateSubject.currentValue.selectionStyle = @"none";
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1 && DPPeekTabIndicatorWatching(), "switching tabs leaves the Peek parked");
        Check(BadgeOn(rowA) != nil, "the 👀 stays on the tab that opened Peek while it is parked");

        // The sidebar recycles the tab's cell under the badge.
        _TtC5TabUI7TabView *recycledA = MakeTabRow(sidebar, uuidA, @"none");
        [rowA removeFromSuperview];
        Check(BadgeOn(recycledA) == nil && BadgeOn(rowA) != nil, "the 👀 is left on the recycled-away cell until the watcher looks");
        RunLoop(0.4);
        Check(BadgeOn(recycledA) != nil, "the 0.25s watcher re-places the 👀 on the tab's new cell");
        Check(BadgeOn(rowA) == nil, "the 👀 leaves the recycled cell behind");

        // Tab switch back: Dia builds a new host around the same Peek page.
        [window makeFirstResponder:pane];
        DPTestPeekHostView *host2 = MakeHost(pane, peekPage, YES);
        sw.activeID = uuidA;
        recycledA.viewModel.stateSubject.currentValue.selectionStyle = @"selected";
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1, "coming back to the tab keeps the one parked Peek");
        Check(BadgeOn(recycledA) != nil, "the 👀 stays on the tab once it is in front again");
        Check(window.firstResponder == peekPage.nativeView, "coming back to a parked Peek puts the keyboard back in it");

        // Coming back must not steal focus from something the user is typing in.
        [host2 removeFromSuperview];
        sw.activeID = uuidB;
        DrainMain();
        NSTextView *field = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        [window.contentView addSubview:field];
        [window makeFirstResponder:field];
        DPTestPeekHostView *host3 = MakeHost(pane, peekPage, YES);
        sw.activeID = uuidA;
        DrainMain();
        Check(window.firstResponder == field, "a parked Peek never takes focus out of a text field");

        [host3 removeFromSuperview];
        sw.activeID = uuidB;
        DrainMain();
        _TtC20AssistantPanelUIBase22AssistantPanelRootView *chat = [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
        [window.contentView addSubview:chat];
        [window makeFirstResponder:chat];
        DPTestPeekHostView *host4 = MakeHost(pane, peekPage, YES);
        sw.activeID = uuidA;
        DrainMain();
        Check(window.firstResponder == chat, "a parked Peek never takes focus out of AI Side Chat");

        [host4 removeFromSuperview];
        sw.activeID = uuidB;
        DrainMain();
        _TtC15BoostCommandBar8RootView *commandBar = [[_TtC15BoostCommandBar8RootView alloc] initWithFrame:NSMakeRect(0, 0, 200, 60)];
        [window.contentView addSubview:commandBar];
        [window makeFirstResponder:commandBar];
        DPTestPeekHostView *host5 = MakeHost(pane, peekPage, YES);
        sw.activeID = uuidA;
        DrainMain();
        Check(window.firstResponder == commandBar, "a parked Peek never takes focus out of the Command Bar");

        // Esc.
        gCancelCalls = 0;
        [host5 cancelOperation:nil];
        Check(gCancelCalls == 1, "Esc still reaches Dia's own Peek");
        Check(DPPeekTabIndicatorCount() == 0 && BadgeCount(window.contentView) == 0 && !DPPeekTabIndicatorWatching(),
              "Esc drops the parked Peek, its 👀 and the watcher");

        // A close animation that never sees Esc: folded and animating when it hides.
        DPTestPeekHostView *host6 = MakeHost(pane, peekPage, YES);
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1 && BadgeOn(recycledA) != nil, "a reopened Peek is parked with its 👀");
        DPTestHostExpanded(host6) = NO;
        host6->isAnimating = YES;
        [host6 setHidden:YES];
        Check(DPPeekTabIndicatorCount() == 0 && BadgeOn(recycledA) == nil && !DPPeekTabIndicatorWatching(),
              "a Peek folding itself away drops the parking and the 👀");

        // Dia 1.59 leaves a tab with a Peek open by taking the host out of the window, hiding it, folding it and hiding it again,
        // all before the page is moved out of it.
        DPTestPeekHostView *awayHost = MakeHost(pane, peekPage, YES);
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1 && BadgeOn(recycledA) != nil, "a Peek is parked before its tab is left");
        sw.activeID = uuidB;
        recycledA.viewModel.stateSubject.currentValue.selectionStyle = @"none";
        [awayHost removeFromSuperview];
        [awayHost setHidden:YES];
        DPTestHostExpanded(awayHost) = NO;
        [awayHost setHidden:YES];
        Check(awayHost.window == nil && [peekPage.nativeView isDescendantOf:awayHost], "the page is still inside the host that left the window");
        Check(DPPeekTabIndicatorCount() == 1 && BadgeOn(recycledA) != nil, "Dia hiding a folded Peek that left with its tab keeps it parked and its 👀");
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1 && BadgeOn(recycledA) != nil && DPPeekTabIndicatorWatching(), "the parked Peek and its 👀 survive the next turn");

        // A hide that lands on the host being built for the way back isn't a close either.
        DPTestPeekHostView *returningHost = MakeHost(pane, peekPage, NO);
        [returningHost setHidden:YES];
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1 && BadgeOn(recycledA) != nil, "a folded host hidden before it is adopted leaves the parking alone");
        [returningHost removeFromSuperview];
        [peekPage.nativeView removeFromSuperview];
        [DPTestHostContainer(awayHost) addSubview:peekPage.nativeView];

        sw.activeID = uuidA;
        recycledA.viewModel.stateSubject.currentValue.selectionStyle = @"selected";
        [awayHost cancelOperation:nil];
        Check(DPPeekTabIndicatorCount() == 0 && BadgeOn(recycledA) == nil, "Esc still closes a parked Peek");

        // Closing from Dia's own controls flags the controller, and the hide that follows still means closed.
        DPTestPeekHostView *closingHost = MakeHost(pane, peekPage, YES);
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1, "a Peek is parked before it is closed");
        [closingHost removeFromSuperview];
        ControllerOf(closingHost)->isDismissing = YES;
        DPTestHostExpanded(closingHost) = NO;
        [closingHost setHidden:YES];
        Check(DPPeekTabIndicatorCount() == 0 && BadgeOn(recycledA) == nil && !DPPeekTabIndicatorWatching(), "a Peek Dia is dismissing drops the parking and the 👀 even after it left the window");

        // Expanding into a tab: the page lands in the window outside every Peek, and Dia switches to the new tab.
        DPTestPeekHostView *host7 = MakeHost(pane, peekPage, YES);
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1, "a Peek is parked before it expands");
        NSString *uuidExpanded = @"12121212-3434-5656-7878-909090909090";
        [sw.appleScriptTabs addObject:[DPTabMock tabWithID:uuidExpanded]];
        sw.activeID = uuidExpanded;
        recycledA.viewModel.stateSubject.currentValue.selectionStyle = @"none";
        [peekPage.nativeView removeFromSuperview];
        [pane addSubview:peekPage.nativeView];
        [host7 removeFromSuperview];
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 0 && BadgeOn(recycledA) == nil, "expanding a Peek into a tab drops the parking");
        [peekPage.nativeView removeFromSuperview];
        [sw.appleScriptTabs removeLastObject];
        sw.activeID = uuidA;
        recycledA.viewModel.stateSubject.currentValue.selectionStyle = @"selected";

        // A click on the backdrop, but not on the card.
        DPTestPeekHostView *host8 = MakeHost(pane, peekPage, YES);
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1, "a Peek is parked before the backdrop is clicked");
        gMouseCalls = 0;
        [host8 mouseDown:ClickEvent(window, [host8 convertPoint:NSMakePoint(150, 150) toView:nil])];
        Check(gMouseCalls == 1 && DPPeekTabIndicatorCount() == 1, "clicking inside the Peek card keeps it parked");
        [host8 mouseDown:ClickEvent(window, [host8 convertPoint:NSMakePoint(5, 5) toView:nil])];
        Check(gMouseCalls == 2 && DPPeekTabIndicatorCount() == 0 && BadgeOn(recycledA) == nil, "clicking the backdrop closes the parking");
        [host8 removeFromSuperview];

        // The origin tab's own page closing.
        DPTestPeekHostView *host9 = MakeHost(pane, peekPage, YES);
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1, "a Peek is parked before its tab closes");
        gCloseCalls = 0;
        [sourceA close];
        Check(gCloseCalls == 1, "closing a page still reaches Dia's own page");
        Check(DPPeekTabIndicatorCount() == 0 && BadgeOn(recycledA) == nil && !DPPeekTabIndicatorWatching(),
              "closing the page behind a parked Peek drops it and the 👀");
        [host9 removeFromSuperview];

        // Unloading the parked Peek's own page.
        ArcWebContents *peekPage2 = [ArcWebContents new];
        peekPage2.identifier = @"FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF";
        peekPage2.nativeView = [[DPFocusView alloc] initWithFrame:NSMakeRect(0, 0, 400, 250)];
        DPPeekTrackPage(peekPage2);
        DPTestPeekHostView *host10 = MakeHost(pane, peekPage2, YES);
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1, "a Peek with its own page is parked");
        [delegate webContents:peekPage2 finalizeDiscardRequest:NO];
        Check(DPPeekTabIndicatorCount() == 1, "a declined discard leaves the parking alone");
        [delegate webContents:peekPage2 finalizeDiscardRequest:YES];
        Check(DPPeekTabIndicatorCount() == 0 && BadgeOn(recycledA) == nil, "an unloaded Peek page drops the parking");
        [host10 removeFromSuperview];

        // The tab that opened the Peek going away.
        DPTestPeekHostView *host11 = MakeHost(pane, peekPage, YES);
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1, "a Peek is parked before its tab is closed");
        [sw.appleScriptTabs removeObjectAtIndex:0];
        RunLoop(0.4);
        Check(DPPeekTabIndicatorCount() == 0 && BadgeOn(recycledA) == nil && !DPPeekTabIndicatorWatching(),
              "the watcher drops a Peek whose tab is gone");
        [host11 removeFromSuperview];

        // A tab coming back into Dia's list gets its 👀 again.
        [sw.appleScriptTabs insertObject:[DPTabMock tabWithID:uuidA] atIndex:0];
        sw.activeID = uuidA;
        DPTestPeekHostView *host12 = MakeHost(pane, peekPage, YES);
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1 && BadgeOn(recycledA) != nil, "a fresh Peek brings its 👀 back");
        RunLoop(0.4);
        Check(BadgeOn(recycledA) != nil && BadgeCount(window.contentView) == 1, "the watcher keeps one 👀 on the tab");
        [host12 removeFromSuperview];
        DrainMain();
        [host12 cancelOperation:nil];
        Check(DPPeekTabIndicatorCount() == 0, "the last parked Peek can still be dismissed");
        [host12 cancelOperation:nil];

        // A Peek opened after the tweak is on is adopted as its host mounts.
        ArcWebContents *peekPage3 = [ArcWebContents new];
        peekPage3.identifier = @"11111111-2222-3333-4444-555555555555";
        peekPage3.nativeView = [[DPFocusView alloc] initWithFrame:NSMakeRect(0, 0, 400, 250)];
        DPPeekTrackPage(peekPage3);
        gCreateCalls = 0;
        [delegate webContents:sourceA didCreateNewWebContent:peekPage3 targetURL:[NSURL URLWithString:@"https://peek3.example"]
                  disposition:DPPeekDisposition];
        DPTestPeekHostView *host13 = MakeHost(pane, peekPage3, YES);
        DrainMain();
        Check(gCreateCalls == 1 && DPPeekTabIndicatorCount() == 1 && BadgeOn(recycledA) != nil,
              "a Peek opened with the tweak on is parked as soon as its host mounts");
        [host13 removeFromSuperview];
        sw.activeID = uuidB;
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 1, "the adopted Peek stays parked when its tab is left");

        // Dia rebuilding a tab's row while its Peek is parked must never move the 👀 to whichever tab is in front.
        {
            NSString *uuidX = @"01010101-0101-0101-0101-010101010101", *uuidY = @"02020202-0202-0202-0202-020202020202";
            NSUInteger base = DPPeekTabIndicatorCount();
            DPParkRig *rig = MakeRig(DPPeekTabIndicatorWindow.class, NSMakeRect(-26000, -30000, 700, 500), uuidX, uuidY);
            _TtC5TabUI7TabView *rowX = MakeTabRow(rig.sidebar, uuidX, @"selected"), *rowY = MakeTabRow(rig.sidebar, uuidY, @"none");
            Check(DPPageID(rig.source) == nil, "the source page states no ID, as Dia 1.59 often leaves it");
            DPTestPeekHostView *rigHost = MakeHost(rig.pane, rig.peek, YES);
            DrainMain();
            Check(DPPeekTabIndicatorCount() == base + 1 && BadgeOn(rowX) != nil && BadgeOn(rowY) == nil, "a Peek is badged on the tab in front when it mounts");

            [rigHost removeFromSuperview];
            SwitchTo(rig, uuidY, rowX, rowY);
            DrainMain();
            Check(DPPeekTabIndicatorCount() == base + 1 && BadgeOn(rowX) != nil && BadgeOn(rowY) == nil, "the 👀 stays on the origin tab when another is in front");

            [BadgeOn(rowX) removeFromSuperview];
            [rowX removeFromSuperview];
            RunLoop(0.45);
            Check(BadgeOn(rowY) == nil && BadgeCount(rig.window.contentView) == 0,
                  "with the origin row gone the 👀 waits instead of landing on the tab in front");
            _TtC5TabUI7TabView *newX = MakeTabRow(rig.sidebar, uuidX, @"none");
            RunLoop(0.45);
            Check(BadgeOn(newX) != nil && BadgeOn(rowY) == nil && BadgeCount(rig.window.contentView) == 1, "the 👀 comes back to its own rebuilt row");

            // Dia can rebuild a row under the pointer, and then no mouseExited ever follows.
            NSView *badge = BadgeOn(newX);
            Hover(badge, YES);
            Check(badge.hidden, "the pointer on the origin row hides its 👀");
            newX.viewModel.stateSubject.currentValue.hovered = @YES;
            RunLoop(0.45);
            Check(badge.hidden, "a row the pointer is still on keeps its 👀 out of the way");
            newX.viewModel.stateSubject.currentValue.hovered = @NO;
            RunLoop(0.45);
            Check(!badge.hidden && BadgeOn(newX) == badge, "a hover Dia ended without a mouseExited doesn't leave the 👀 hidden for good");

            // Unloading the tab a Peek came from leaves the parked Peek alone; unloading the Peek's page ends it.
            [delegate webContents:rig.source finalizeDiscardRequest:NO];
            Check(DPPeekTabIndicatorCount() == base + 1, "a declined unload of the origin tab leaves the parking alone");
            [delegate webContents:rig.source finalizeDiscardRequest:YES];
            Check(DPPeekTabIndicatorCount() == base + 1 && BadgeOn(newX) == badge && DPPeekTabIndicatorWatching(),
                  "unloading the tab that opened a parked Peek keeps the Peek and its 👀");
            RunLoop(0.45);
            Check(DPPeekTabIndicatorCount() == base + 1 && BadgeOn(newX) == badge, "and the next look at the tabs keeps them too");
            [delegate webContents:rig.peek finalizeDiscardRequest:YES];
            Check(DPPeekTabIndicatorCount() == base && BadgeCount(rig.window.contentView) == 0, "unloading the Peek's own page still ends the parking");
            [rig.window close];
        }

        // A parked Peek whose tab has no row yet never badges the tab in front either.
        {
            NSString *uuidX = @"03030303-0303-0303-0303-030303030303", *uuidY = @"04040404-0404-0404-0404-040404040404";
            NSUInteger base = DPPeekTabIndicatorCount();
            DPParkRig *rig = MakeRig(DPPeekTabIndicatorWindow.class, NSMakeRect(-25000, -30000, 700, 500), uuidX, uuidY);
            _TtC5TabUI7TabView *rowY = MakeTabRow(rig.sidebar, uuidY, @"none");
            DPTestPeekHostView *rigHost = MakeHost(rig.pane, rig.peek, YES);
            DrainMain();
            Check(DPPeekTabIndicatorCount() == base + 1 && BadgeCount(rig.window.contentView) == 0, "a Peek whose tab has no row yet has no 👀 to place");
            [rigHost removeFromSuperview];
            rig.script.activeID = uuidY;
            rowY.viewModel.stateSubject.currentValue.selectionStyle = @"selected";
            RunLoop(0.45);
            Check(DPPeekTabIndicatorCount() == base + 1 && BadgeCount(rig.window.contentView) == 0, "a parked Peek never takes the tab in front for its own");
            Check(DPPeekTabIndicator.verify(&DPPeekTabIndicator) == nil, "verify doesn't ask the tab in front for a parked Peek's 👀");
            _TtC5TabUI7TabView *rowX = MakeTabRow(rig.sidebar, uuidX, @"none");
            RunLoop(0.45);
            Check(BadgeOn(rowX) != nil && BadgeOn(rowY) == nil, "the 👀 lands on the origin tab once its row exists");
            [rig.window close];
            Check(DPPeekTabIndicatorCount() == base, "closing the window drops its Peek");
        }

        // Back on a parked Peek, focus is only restored while the Peek is still showing and the keyboard isn't in tab or sidebar controls.
        {
            NSString *uuidX = @"05050505-0505-0505-0505-050505050505", *uuidY = @"06060606-0606-0606-0606-060606060606";
            NSUInteger base = DPPeekTabIndicatorCount();
            DPParkRig *rig = MakeRig(DPPeekTabIndicatorWindow.class, NSMakeRect(-24000, -30000, 700, 500), uuidX, uuidY);
            _TtC5TabUI7TabView *rowX = MakeTabRow(rig.sidebar, uuidX, @"selected"), *rowY = MakeTabRow(rig.sidebar, uuidY, @"none");
            DPFocusTabRow *focusRow = [[DPFocusTabRow alloc] initWithFrame:NSMakeRect(0, 100, 180, 32)];
            DPFocusView *sidebarControl = [[DPFocusView alloc] initWithFrame:NSMakeRect(0, 140, 80, 20)];
            [rig.sidebar addSubview:focusRow];
            [rig.sidebar addSubview:sidebarControl];
            DPTestPeekHostView *current = MakeHost(rig.pane, rig.peek, YES);
            DrainMain();
            Check(DPPeekTabIndicatorCount() == base + 1, "a Peek is adopted before it is parked for the focus checks");

            // A: the keyboard is on a tab row.
            [current removeFromSuperview];
            SwitchTo(rig, uuidY, rowX, rowY);
            DrainMain();
            [rig.window makeFirstResponder:focusRow];
            SwitchTo(rig, uuidX, rowY, rowX);
            current = MakeHost(rig.pane, rig.peek, YES);
            DrainMain();
            Check(rig.window.firstResponder == focusRow, "coming back to a parked Peek never takes the keyboard out of a tab row");

            // B: the keyboard is in the sidebar.
            [current removeFromSuperview];
            SwitchTo(rig, uuidY, rowX, rowY);
            DrainMain();
            [rig.window makeFirstResponder:sidebarControl];
            SwitchTo(rig, uuidX, rowY, rowX);
            current = MakeHost(rig.pane, rig.peek, YES);
            DrainMain();
            Check(rig.window.firstResponder == sidebarControl, "nor out of a sidebar control");

            // C: the Peek is parked again before the next turn, as in B to A to B.
            [current removeFromSuperview];
            SwitchTo(rig, uuidY, rowX, rowY);
            DrainMain();
            [rig.window makeFirstResponder:rig.pane];
            SwitchTo(rig, uuidX, rowY, rowX);
            current = MakeHost(rig.pane, rig.peek, YES);
            DPTestPeekHostView *hiding = current;
            dispatch_async(dispatch_get_main_queue(), ^{
                SwitchTo(rig, uuidY, rowX, rowY);
                [hiding setHidden:YES];
            });
            DrainMain();
            Check(rig.window.firstResponder == rig.pane && DPPeekTabIndicatorCount() == base + 1, "a Peek hidden again before the next turn isn't given the keyboard");

            // D: the Peek is being dismissed, as in B to A and Esc.
            [current removeFromSuperview];
            DrainMain();
            [rig.window makeFirstResponder:rig.pane];
            SwitchTo(rig, uuidX, rowY, rowX);
            current = MakeHost(rig.pane, rig.peek, YES);
            DPTestPeekHostView *closing = current;
            dispatch_async(dispatch_get_main_queue(), ^{ ControllerOf(closing)->isDismissing = YES; });
            DrainMain();
            Check(rig.window.firstResponder == rig.pane && DPPeekTabIndicatorCount() == base + 1, "a Peek Dia is dismissing isn't given the keyboard");
            ControllerOf(closing)->isDismissing = NO;

            // E: with nothing in the way, the Peek does get it back.
            [current removeFromSuperview];
            SwitchTo(rig, uuidY, rowX, rowY);
            DrainMain();
            [rig.window makeFirstResponder:rig.pane];
            SwitchTo(rig, uuidX, rowY, rowX);
            current = MakeHost(rig.pane, rig.peek, YES);
            DrainMain();
            Check(rig.window.firstResponder == rig.peek.nativeView, "with nothing in the way a parked Peek still gets the keyboard back");
            [current cancelOperation:nil];
            Check(DPPeekTabIndicatorCount() == base, "Esc ends the Peek");
            [current removeFromSuperview];
            [rig.window close];
        }

        // Little Dia has no tab strip to come back to, so it keeps its own focus.
        {
            NSString *uuidX = @"07070707-0707-0707-0707-070707070707", *uuidY = @"08080808-0808-0808-0808-080808080808";
            NSUInteger base = DPPeekTabIndicatorCount();
            DPParkRig *rig = MakeRig(DPLittlePeekWindow.class, NSMakeRect(-23000, -30000, 700, 500), uuidX, uuidY);
            _TtC5TabUI7TabView *rowX = MakeTabRow(rig.sidebar, uuidX, @"selected"), *rowY = MakeTabRow(rig.sidebar, uuidY, @"none");
            DPTestPeekHostView *current = MakeHost(rig.pane, rig.peek, YES);
            DrainMain();
            [current removeFromSuperview];
            SwitchTo(rig, uuidY, rowX, rowY);
            DrainMain();
            [rig.window makeFirstResponder:rig.pane];
            SwitchTo(rig, uuidX, rowY, rowX);
            current = MakeHost(rig.pane, rig.peek, YES);
            DrainMain();
            Check(DPPeekTabIndicatorCount() == base + 1 && rig.window.firstResponder == rig.pane, "a Little Dia window keeps its focus when its Peek returns");
            [current removeFromSuperview];
            [rig.window close];
            Check(DPPeekTabIndicatorCount() == base, "closing the window drops its Peek");
        }

        // A second window with the tab bar on top.
        DPPeekTabIndicatorWindow *topWindow = MakeWindow(NSMakeRect(-29000, -30000, 800, 500));
        DPScriptWindowMock *topScript = [DPScriptWindowMock new];
        topScript.appleScriptTabs = [NSMutableArray arrayWithObjects:[DPTabMock tabWithID:uuidB], [DPTabMock tabWithID:uuidC], nil];
        topScript.activeID = uuidB;
        [gScriptWindows setObject:topScript forKey:topWindow];
        _TtC11ContentPane15ContentPaneView *topPane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:topWindow.contentView.bounds];
        [topWindow.contentView addSubview:topPane];
        DPTestTabStrip *strip = [[DPTestTabStrip alloc] initWithFrame:NSMakeRect(0, 450, 800, 40)];
        [topWindow.contentView addSubview:strip];
        DPFocusView *topPageHost = [[DPFocusView alloc] initWithFrame:NSMakeRect(0, 0, 800, 440)];
        [topPane addSubview:topPageHost];
        ArcWebContents *sourceB = [ArcWebContents new];
        sourceB.identifier = uuidB;
        sourceB.nativeView = [[DPFocusView alloc] initWithFrame:topPageHost.bounds];
        [topPageHost addSubview:sourceB.nativeView];
        DPPeekTrackPage(sourceB);
        _TtC5TabUI7TabView *topRowB = MakeTabRow(strip, uuidB, @"selected");
        ArcWebContents *peekPage4 = [ArcWebContents new];
        peekPage4.identifier = @"66666666-7777-8888-9999-000000000000";
        peekPage4.nativeView = [[DPFocusView alloc] initWithFrame:NSMakeRect(0, 0, 400, 250)];
        DPPeekTrackPage(peekPage4);
        DPTestPeekHostView *host14 = MakeHost(topPane, peekPage4, YES);
        DrainMain();
        Check(DPPeekTabIndicatorCount() == 2 && BadgeOn(topRowB) != nil, "a Peek in a top-tab window badges the top tab row");

        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:topWindow];
        Check(DPPeekTabIndicatorCount() == 1 && BadgeCount(topWindow.contentView) == 0,
              "closing a window drops only that window's parked Peeks");
        [host14 removeFromSuperview];
        [topWindow close];

        // Pinned tabs: a badge that stays put under the pointer.
        DPPeekTabIndicatorWindow *pinWindow = MakeWindow(NSMakeRect(-28000, -30000, 600, 400));
        DPScriptWindowMock *pinScript = [DPScriptWindowMock new];
        pinScript.appleScriptTabs = [NSMutableArray arrayWithObjects:[DPTabMock tabWithID:uuidPin], nil];
        pinScript.activeID = uuidPin;
        [gScriptWindows setObject:pinScript forKey:pinWindow];
        _TtC11ContentPane15ContentPaneView *pinPane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:pinWindow.contentView.bounds];
        [pinWindow.contentView addSubview:pinPane];
        _TtC5TabUI15TabDockItemView *pinTile = MakePinnedTile(pinPane, uuidPin, @"selected");
        ArcWebContents *pinSource = [ArcWebContents new];
        pinSource.identifier = uuidPin;
        pinSource.nativeView = [[DPFocusView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
        [pinPane addSubview:pinSource.nativeView];
        DPPeekTrackPage(pinSource);
        ArcWebContents *pinPeek = [ArcWebContents new];
        pinPeek.identifier = @"ABABABAB-ABAB-ABAB-ABAB-ABABABABABAB";
        pinPeek.nativeView = [[DPFocusView alloc] initWithFrame:NSMakeRect(0, 0, 400, 250)];
        DPPeekTrackPage(pinPeek);
        DPTestPeekHostView *host15 = MakeHost(pinPane, pinPeek, YES);
        DrainMain();
        Check(BadgeOn(pinTile) != nil, "a Peek opened from a pinned tab badges the pinned tile");
        {
            NSView *pinnedBadge = BadgeOn(pinTile);
            Hover(pinnedBadge, YES);
            Check(!pinnedBadge.hidden, "hovering a pinned tile keeps its 👀");
        }

        // Turning the tweak off, with a Peek open in each window.
        Check(DPPeekTabIndicatorCount() == 2, "two windows hold their own parked Peeks");
        DPPeekTabIndicator.on = NO;
        DPPeekTabIndicator.apply(&DPPeekTabIndicator);
        Check(DPPeekTabIndicatorCount() == 0 && !DPPeekTabIndicatorWatching(), "turning the tweak off drops every parked Peek and the watcher");
        Check(BadgeCount(window.contentView) == 0 && BadgeCount(pinWindow.contentView) == 0, "turning the tweak off removes every 👀");
        Check(DPPeekTabIndicator.verify(&DPPeekTabIndicator) == nil, "verify passes once the tweak is off");
        Check(host15.superview == pinPane && DPTestHostCard(host15).superview == host15 && DPTestHostTransition(host15).superview == host15,
              "turning the tweak off leaves Dia's own Peek views alone");
        gCancelCalls = 0;
        [host15 cancelOperation:nil];
        Check(gCancelCalls == 1 && DPTestHostCard(host15).superview == host15, "an off tweak lets Esc through without touching the Peek");
        RunLoop(0.3);
        Check(DPPeekTabIndicatorCount() == 0 && BadgeCount(pinWindow.contentView) == 0, "an off tweak adopts nothing new");

        [host15 removeFromSuperview];
        [pinWindow close];
        [window close];

        NSUInteger total = failures;
        // The switches this run saved are scratch: forget them in cfprefsd and on disk.
        NSUserDefaults *defaults = DPSettingsDefaults();
        [defaults removePersistentDomainForName:@(gDomain)];
        [defaults synchronize];
        NSString *plist = [NSString stringWithFormat:@"%@/Library/Preferences/%s.plist", NSHomeDirectory(), gDomain];
        NSTask *forget = [NSTask new];
        forget.launchPath = @"/usr/bin/defaults";
        forget.arguments = @[ @"delete", @(gDomain) ];
        forget.standardOutput = forget.standardError = [NSFileHandle fileHandleWithNullDevice];
        @try { [forget launch]; [forget waitUntilExit]; } @catch (NSException *exception) {}
        [NSFileManager.defaultManager removeItemAtPath:plist error:NULL];
        printf("peek-tab-indicator: %lu failures\n", (unsigned long)total);
    }
    return failures ? 1 : 0;
}
