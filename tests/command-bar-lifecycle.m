#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import "Patches/CommandBar/CommandBar.m"
#import "Patches/CommandBar/Tabs.h"
#import "Patches/HideNewTabLogo/HideNewTabLogo.m"
#import "Patches/KeepWindowsActive/KeepWindowsActive.m"
#import "runloop.h"
DPLaunchMode DPCurrentLaunch;
DPPatch *const *DPPatches;
NSUInteger DPPatchCount;
BOOL DPPaused;
NSNotificationName const DPPatchesDidChangeNotification = @"DPPatchesDidChange";

static NSString *DPTestSuiteName(void) { return [NSString stringWithFormat:@"com.diapatches.command-bar-lifecycle.%d", getpid()]; }

@interface NSUserDefaults (DPLifecycleSuite)
- (instancetype)dp_lifecycleInitWithSuiteName:(NSString *)suite;
@end
@implementation NSUserDefaults (DPLifecycleSuite)
- (instancetype)dp_lifecycleInitWithSuiteName:(NSString *)suite {
    return [self dp_lifecycleInitWithSuiteName:[suite isEqual:@"com.diapatches"] ? DPTestSuiteName() : suite];
}
@end

static BOOL gHiding;
static int gOpenAttempts;
static int gCleanHideTabCalls, gUpdateSpareTimerCalls, gForgetSpareCalls, gDropSpareCalls, gClearCatchUpCalls, gFinishHandOverCalls, gCancelPopoverCalls, gHandToDiaCalls;
static DPCommandBarOverlay *gHandedOver;
static NSString *gChoice = @"macos";
static NSArray<NSWindow *> *gWindows;
DPPatch DPNewTabNextToCurrent;

@interface ArcWebContentsNavigationController : NSObject
@property NSURL *loadedURL, *origin;
@property NSInteger transition;
@property BOOL typedHTTP;
- (id)load:(NSURL *)url initiatorOrigin:(NSURL *)origin transition:(NSInteger)transition fromAddressBar:(BOOL)address typedWithHttpScheme:(BOOL)http;
@end

@implementation ArcWebContentsNavigationController
- (id)load:(NSURL *)url initiatorOrigin:(NSURL *)origin transition:(NSInteger)transition fromAddressBar:(BOOL)address typedWithHttpScheme:(BOOL)http {
    self.loadedURL = url;
    self.origin = origin;
    self.transition = transition;
    self.typedHTTP = http;
    return self;
}
@end

@interface ArcWebContents : NSObject
@property ArcWebContentsNavigationController *navigationController;
@property BOOL closed;
- (void)close;
@end

@implementation ArcWebContents
- (void)close { self.closed = YES; }
- (instancetype)init {
    if ((self = [super init])) _navigationController = [ArcWebContentsNavigationController new];
    return self;
}
@end

@interface DPBarTestDelegate : NSObject
@property ArcWebContents *foreground;
@property id resultBrowser;
- (void)browser:(id)browser didCreateNewWebContents:(id)page isActive:(BOOL)active;
@end

@implementation DPBarTestDelegate
- (void)browser:(id)browser didCreateNewWebContents:(id)page isActive:(BOOL)active {
    self.resultBrowser = browser;
    if (active) self.foreground = page;
}
@end

static ArcWebContents *gBarSource;
static NSObject *gResultBrowser;
static __weak DPBarTestDelegate *gBarDelegate;
static BOOL gFailBarPage, gUnsupportedBarPage;
static ArcWebContents *gCreatedBarPage;
id DPBrowserOfContents(id page) { return page == gBarSource ? gResultBrowser : nil; }
id DPBrowserOfWindow(NSWindow *window) { return nil; }
id DPGroupingDelegate(id browser) { return browser && browser == gResultBrowser ? gBarDelegate : nil; }
id DPPeekSourceWebContentsIn(NSWindow *window, NSView *excludingSubtree) { return gBarSource; }
id DPMakeTabPage(NSWindow *window, id source) {
    if (gFailBarPage) return nil;
    gCreatedBarPage = [ArcWebContents new];
    if (gUnsupportedBarPage) gCreatedBarPage.navigationController = nil;
    return gCreatedBarPage;
}

NSString *DPChoice(DPPatch *patch) { return gChoice; }
void DPInstallAutoPipHold(void) {}
static int gHolds;
void DPHoldAutoPip(void) { gHolds++; }
BOOL DPHiding(void) { return gHiding; }
void DPExpectNewTab(NSWindow *window) {}
void DPStopExpecting(void) { gOpenAttempts++; }
static NSMutableArray<NSString *> *gHiddenRowIDs;
static NSString *gStandIn;
void DPHideTabRow(NSString *tabID, NSWindow *window) { [gHiddenRowIDs addObject:tabID ?: @""]; }
static NSMutableArray<NSArray *> *gShownRows, *gNotedSpares, *gNotedOpenTabs;
void DPShowTabRow(NSString *tabID, BOOL closing) { [gShownRows addObject:@[ tabID ?: @"", @(closing) ]]; }
BOOL DPHidesTab(NSString *tabID) { return NO; }
void DPParkTab(NSString *tabID, BOOL parked) {}
void DPHideBlank(NSString *tabID, BOOL hidden, NSWindow *window) {}
BOOL DPParksTab(NSString *tabID) { return NO; }
void DPFreezeLists(NSWindow *window) {}
static BOOL gHidingATab;
static int gRelayouts;
BOOL DPHidingATab(NSWindow *window) { return gHidingATab; }
BOOL DPParkingAny(void) { return NO; }
void DPRelayoutLists(void) { gRelayouts++; }
BOOL DPOnlyListedTab(NSString *tabID, NSString *closingID, NSWindow *window) { return NO; }
void DPStandInFor(NSWindow *window, NSString *tabID) { gStandIn = tabID; }
void DPStandInForTab(NSWindow *window, NSString *tabID) {}
void DPStandInWhileSwitching(NSWindow *window, NSString *tabID, NSString *leaving) {}
NSString *DPVerifyStandIn(NSWindow *window, NSString *tabID) { return nil; }
void DPCleanHideTab(void) { gCleanHideTabCalls++; }
BOOL DPInTabLayout(NSView *view) { return NO; }
NSEvent *DPTabLayoutMouseDown(DPCommandBarOverlay *overlay, NSEvent *event) { return event; }
void DPTabLayoutMouseUp(DPCommandBarOverlay *overlay) {}
void DPHandOver(DPCommandBarOverlay *overlay) {}
void DPFinishHandOver(NSWindow *window) { gFinishHandOverCalls++; }
DPCommandBarOverlay *DPTakeHandOver(NSWindow *window) { DPCommandBarOverlay *o = gHandedOver; gHandedOver = nil; return o; }
void DPClearCatchUp(NSWindow *window) { gClearCatchUpCalls++; }
NSEvent *DPHandToDia(NSWindow *window, NSEvent *event, BOOL newTab) { gHandToDiaCalls++; return nil; }
BOOL DPWaitForDia(NSWindow *window, NSEvent *event, BOOL newTab) { return NO; }
void DPDiaCaughtUp(NSWindow *window) {}
BOOL DPParkSpare(DPCommandBarOverlay *overlay) { return NO; }
void DPParkIfSpare(DPCommandBarOverlay *overlay) {}
static BOOL gShowSpare;
BOOL DPShowSpare(NSWindow *window) { return gShowSpare; }
void DPDropSpare(NSWindow *window) { gDropSpareCalls++; }
void DPForgetSpare(NSWindow *window) { gForgetSpareCalls++; }
void DPUpdateSpareTimer(void) { gUpdateSpareTimerCalls++; }
static DPCommandBarOverlay *gSpare;
DPCommandBarOverlay *DPSpareIn(NSWindow *window) { return gSpare.host == window ? gSpare : nil; }
void DPNoteSpare(NSString *tabID, BOOL parked) { [gNotedSpares addObject:@[ tabID ?: @"", @(parked) ]]; }
void DPNoteOpenTab(NSString *tabID, BOOL open) { [gNotedOpenTabs addObject:@[ tabID ?: @"", @(open) ]]; }
static int gAdoptSpareCalls;
BOOL DPAdoptSpare(NSWindow *window, NSView *page) { gAdoptSpareCalls++; return NO; }
static BOOL gStepOver;
static int gStepOverCalls;
BOOL DPStepOverSpare(NSWindow *window) {
    gStepOverCalls++;
    return gStepOver;
}
void DPNotMakingSpare(void) {}
NSView *DPCommandBarPart(NSView *commandBar, const char *className) {
    return DPFindView(commandBar, ^BOOL(NSView *view) { return DPIsKind(view, className); });
}
NSView *DPGoButton(NSView *toolbar) {
    NSStackView *stack = toolbar.subviews.firstObject;
    return [stack isKindOfClass:NSStackView.class] ? stack.views.lastObject : nil;
}

static NSMapTable *gMonitorHandlers;
static id DPEvent_addLocalMonitor(Class self, SEL _cmd, NSEventMask mask, NSEvent *(^handler)(NSEvent *)) {
    id token = DPCallOriginal(DPEvent_addLocalMonitor, self, mask, handler);
    if (!gMonitorHandlers) gMonitorHandlers = [NSMapTable strongToStrongObjectsMapTable];
    if (token && handler) [gMonitorHandlers setObject:[handler copy] forKey:token];
    return token;
}
static void DPEvent_removeMonitor(Class self, SEL _cmd, id monitor) {
    if (monitor) [gMonitorHandlers removeObjectForKey:monitor];
    DPCallOriginal(DPEvent_removeMonitor, self, monitor);
}

@interface DPFakeCommandBarView : NSView {
  @public
    id viewModel;
}
@end
@implementation DPFakeCommandBarView
@end

@interface DPFakeCommandBarViewModel : NSObject {
  @public
    __weak id delegate;
}
@end
@implementation DPFakeCommandBarViewModel
@end

@interface DPFakeCommandBarController : NSObject {
  @public
    __weak id delegate;
    uint64_t supertabSessionID[2];
}
@end
@implementation DPFakeCommandBarController
@end

@interface DPFakeNewTabPageViewModel : NSObject {
  @public
    id cliaOnboardingViewModel;
}
@end
@implementation DPFakeNewTabPageViewModel
@end

@interface DPFakeNewTabPageController : NSObject {
  @public
    BOOL isTornDown;
    uint64_t pendingCliaCommandBarResult[2];
    DPFakeNewTabPageViewModel *viewModel;
}
@end
@implementation DPFakeNewTabPageController
- (instancetype)init {
    if ((self = [super init])) {
        pendingCliaCommandBarResult[0] = 0x0000004000000800ULL;
        pendingCliaCommandBarResult[1] = 0ULL;
    }
    return self;
}
@end

@interface _TtC6Window14PlatformWindow : NSWindow
@property (strong) NSWindow *fakeSheet;
@property (weak) NSResponder *fakeResponder;
@property NSUInteger focusRequests;
@end
@implementation _TtC6Window14PlatformWindow
- (NSWindow *)attachedSheet { return self.fakeSheet; }
- (NSResponder *)firstResponder { return self.fakeResponder ?: [super firstResponder]; }
- (BOOL)makeFirstResponder:(NSResponder *)responder {
    self.focusRequests++;
    return [super makeFirstResponder:responder];
}
- (BOOL)isVisible { return NO; }
@end

@interface DPPeekCard : NSView
@property BOOL closing;
@property (strong) NSView *toolbar;
@end
@implementation DPPeekCard
@end

@interface _TtC20AssistantPanelUIBase22AssistantPanelRootView : NSView
@end
@implementation _TtC20AssistantPanelUIBase22AssistantPanelRootView
@end

@interface _TtC5Popup19PlatformPopupWindow : NSWindow
@end
@implementation _TtC5Popup19PlatformPopupWindow
@end

@interface DPFakeNewTabPage : NSView
@end
@implementation DPFakeNewTabPage
@end

@interface DPFakeTabListView : NSView
- (void)handleBackgroundDoubleClick:(id)gesture;
@end
@implementation DPFakeTabListView
- (void)handleBackgroundDoubleClick:(id)gesture {}
@end

// Dia's Swift AppDelegate computes a fresh DiaAppleScriptWindow snapshot per KVC read with no backing ivar.
@interface DPSnapshotAppDelegate : NSObject <NSApplicationDelegate>
@property(copy) NSArray *(^snapshot)(void);
@end
@implementation DPSnapshotAppDelegate
- (NSArray *)appleScriptWindows { return self.snapshot ? self.snapshot() : @[]; }
@end

@interface DPFakePopoverText : NSTextView
@end
@implementation DPFakePopoverText
- (void)doCommandBySelector:(SEL)sel { if (sel == @selector(cancelOperation:)) gCancelPopoverCalls++; }
@end

@interface DPCountingPanel : NSView
@property NSInteger frameWrites;
@end
@implementation DPCountingPanel
- (void)setFrame:(NSRect)frame { self.frameWrites++; [super setFrame:frame]; }
@end

// Compact Command Bar keeps the panel 48 pt short of the height Dia sets, and DPTrim reports the difference.
@interface DPTrimmedPanel : _TtC20AssistantPanelUIBase22AssistantPanelRootView
@property BOOL compact;
@property CGFloat trim, kept;
@end
@implementation DPTrimmedPanel
- (void)setFrameSize:(NSSize)size {
    if (self.compact && size.height != self.kept) {
        self.trim = 48;
        size.height -= self.trim;
        self.kept = size.height;
    } else if (!self.compact) self.trim = 0;
    [super setFrameSize:size];
}
@end

CGFloat DPTrim(NSView *container) { return [container isKindOfClass:DPTrimmedPanel.class] ? ((DPTrimmedPanel *)container).trim : 0; }

@interface DPFakeSuggestions : NSView
@property CGFloat rows;
@end
@implementation DPFakeSuggestions
- (NSSize)intrinsicContentSize { return NSMakeSize(NSViewNoIntrinsicMetric, self.rows); }
@end

@interface _TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView : NSView
@property BOOL layoutAnimated;
@end
@implementation _TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView
- (void)layoutSubtreeIfNeeded {
    self.layoutAnimated = NSAnimationContext.currentContext.allowsImplicitAnimation;
    [super layoutSubtreeIfNeeded];
}
@end

@interface DPCountingMenu : NSMenu
@end
static int gMenuWalks;
@implementation DPCountingMenu
- (NSArray<NSMenuItem *> *)itemArray {
    gMenuWalks++;
    return [super itemArray];
}
@end

static NSArray<NSWindow *> *DPApp_windows(NSApplication *self, SEL _cmd) { return gWindows; }
static NSWindow *gKeyWindow, *gMainWindow;
static NSWindow *DPApp_keyWindow(NSApplication *self, SEL _cmd) { return gKeyWindow; }
static NSWindow *DPApp_mainWindow(NSApplication *self, SEL _cmd) { return gMainWindow; }

@interface _TtC5TabUI14TabContentView : NSView
@property int closes;
@end
@implementation _TtC5TabUI14TabContentView
- (void)closeButtonClicked { self.closes++; }
@end

@interface DPFakeTab : NSObject
@property(copy) NSString *tabId, *URL;
@property BOOL closed;
@property(copy) void (^onFocus)(DPFakeTab *tab);
@end
@implementation DPFakeTab
- (void)close:(id)sender { self.closed = YES; }
- (void)focus:(id)sender { if (self.onFocus) self.onFocus(self); }
@end

@interface DPFakeSpace : NSObject
@property(strong) NSMutableArray<DPFakeTab *> *appleScriptTabs;
@end
@implementation DPFakeSpace
@end

@interface DPFakeScriptWindow : NSObject
@property(copy) NSString *windowId;
@property(strong) DPFakeTab *activeTab;
@property(strong) NSArray<DPFakeSpace *> *appleScriptProfiles;
@property(strong) DPFakeSpace *front;
- (NSArray<DPFakeTab *> *)appleScriptTabs;
@end
@implementation DPFakeScriptWindow
- (NSArray<DPFakeTab *> *)appleScriptTabs { return self.front.appleScriptTabs ?: @[]; }
@end

static int gScriptReads;

@interface DPFakeAppDelegate : NSObject
@property(nonatomic, strong) NSArray<DPFakeScriptWindow *> *appleScriptWindows;
@end
@implementation DPFakeAppDelegate
@synthesize appleScriptWindows = _appleScriptWindows;
- (NSArray *)appleScriptWindows { gScriptReads++; return _appleScriptWindows; }
@end

static DPFakeTab *DPTab(NSString *identifier, NSString *URL) {
    DPFakeTab *tab = [DPFakeTab new];
    tab.tabId = identifier;
    tab.URL = URL;
    return tab;
}

static DPFakeSpace *DPSpace(NSArray<DPFakeTab *> *tabs) {
    DPFakeSpace *space = [DPFakeSpace new];
    space.appleScriptTabs = tabs.mutableCopy;
    return space;
}

// Switching space brings another space's tabs forward, leaving the old ones listed only under their own space.
static void DPSwitchTo(DPFakeScriptWindow *script, DPFakeSpace *space) {
    script.front = space;
    script.activeTab = space.appleScriptTabs.firstObject;
}

static DPCommandBarOverlay *DPBarFor(NSWindow *window, DPFakeTab *opened, DPFakeTab *returnTab) {
    DPCommandBarOverlay *overlay = [[DPCommandBarOverlay alloc] initWithFrame:window.contentView.bounds];
    overlay.host = window;
    overlay.openedTab = opened;
    overlay.returnTab = returnTab;
    overlay.startURL = opened.URL;
    DPSet(window, &DPOverlayKey, overlay);
    return overlay;
}

static DPFakeAppDelegate *gDelegate;

static BOOL DPLast(NSArray<NSArray *> *rows, NSString *tabID, BOOL flag) { return [rows.lastObject isEqual:@[ tabID, @(flag) ]]; }
static BOOL DPHas(NSArray<NSArray *> *rows, NSString *tabID, BOOL flag) { return [rows containsObject:@[ tabID, @(flag) ]]; }

@interface DPScene : NSObject
@property(strong) NSWindow *window;
@property(strong) DPFakeScriptWindow *script;
@property(strong) DPFakeSpace *old, *next;
@property(strong) DPFakeTab *back, *bar;
@property(strong) DPCommandBarOverlay *overlay;
@end
@implementation DPScene
- (instancetype)initIn:(NSWindow *)window {
    if ((self = [super init])) {
        NSString *name = window.identifier;
        _window = window;
        _back = DPTab([name stringByAppendingString:@"-back"], @"https://example.org");
        _bar = DPTab([name stringByAppendingString:@"-bar"], @"");
        _old = DPSpace(@[ _back, _bar ]);
        _next = DPSpace(@[ DPTab([name stringByAppendingString:@"-next"], @"https://example.com") ]);
        _script = [DPFakeScriptWindow new];
        _script.windowId = name;
        _script.appleScriptProfiles = @[ _old, _next ];
        DPSwitchTo(_script, _old);
        _script.activeTab = _bar;
        NSMutableArray *scripts = [(gDelegate.appleScriptWindows ?: @[]) filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"windowId != %@", name]].mutableCopy;
        [scripts addObject:_script];
        gDelegate.appleScriptWindows = scripts;
        _overlay = DPBarFor(window, _bar, _back);
        DPSet(window, &DPRecentKey, @[ _back.tabId, _bar.tabId ]);
    }
    return self;
}
- (void)leave { DPSwitchTo(self.script, self.next); }
- (void)watch { DPCommandBarOverlay *overlay = self.overlay; if (overlay.host) DPWatchNewTab(overlay, nil); }
- (BOOL)open { return self.overlay.host != nil && DPGet(self.window, &DPOverlayKey) == self.overlay; }
@end

static NSEvent *DPKey(NSWindow *window, NSString *ch, unsigned short code) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
                           timestamp:1 windowNumber:window.windowNumber context:nil
                          characters:ch charactersIgnoringModifiers:ch isARepeat:NO keyCode:code];
}

static NSEvent *DPTyped(NSWindow *window, NSString *chars, NSEventModifierFlags mods) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:mods timestamp:1 windowNumber:window.windowNumber
                             context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:0];
}

static int failures;
NSPoint DPSpotlightTopLeft(NSRect window, NSRect screen, CGFloat width, CGFloat collapsedHeight, CGFloat height);
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

static void DPSpin(NSTimeInterval seconds) { DPDrainMainQueue(seconds); }

static DPCommandBarOverlay *DPOpenBar(Class pageCls, NSString *name, BOOL panelFirst, NSView **page, NSView **panel) {
    _TtC6Window14PlatformWindow *window = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                        styleMask:NSWindowStyleMaskTitled
                                                                                          backing:NSBackingStoreBuffered defer:NO];
    window.identifier = name;
    gWindows = @[ window ];
    DPFakeTab *back = DPTab([name stringByAppendingString:@"-back"], @"https://example.org"), *bar = DPTab([name stringByAppendingString:@"-bar"], @"");
    DPFakeScriptWindow *script = [DPFakeScriptWindow new];
    script.windowId = name;
    script.front = DPSpace(@[ back, bar ]);
    script.appleScriptProfiles = @[ script.front ];
    script.activeTab = bar;
    gDelegate.appleScriptWindows = @[ script ];
    DPSet(window, &DPRecentKey, @[ back.tabId, bar.tabId ]);
    *page = [[pageCls alloc] initWithFrame:window.contentView.bounds];
    NSView *root = [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)];
    root.wantsLayer = YES;
    CABasicAnimation *slide = [CABasicAnimation animationWithKeyPath:@"position"];
    slide.fromValue = [NSValue valueWithPoint:NSMakePoint(200, 200)];
    slide.duration = 5;
    [root.layer addAnimation:slide forKey:@"slide"];
    *panel = root;
    if (panelFirst) [*page addSubview:root];
    [window.contentView addSubview:*page];
    if (!panelFirst) [*page addSubview:root];
    DPSpin(0.4);
    return DPGet(window, &DPOverlayKey);
}

static BOOL DPRecentHas(NSWindow *window, NSString *tabID) { return [(NSArray *)DPGet(window, &DPRecentKey) containsObject:tabID]; }
static BOOL DPRecentIs(NSWindow *window, DPFakeTab *previous, DPFakeTab *latest) {
    return [(NSArray *)DPGet(window, &DPRecentKey) isEqual:@[ previous.tabId, latest.tabId ]];
}

// #623: a bar tab that was closed must not stay the tab the next new tab is said to have come from.
static void DPCheckRepeatedNewTab(Class pageCls, Class stripCls, BOOL hiding, BOOL stripped, BOOL byKey) {
    gHiding = hiding;
    NSString *name = [NSString stringWithFormat:@"window-repeat-%d%d%d", hiding, stripped, byKey];
    NSString *mode = [NSString stringWithFormat:@"%@, %@, %@", hiding ? @"Hide New Tab on" : @"Hide New Tab off", stripped ? @"tabs at top" : @"sidebar", byKey ? @"Cmd+T" : @"Esc"];
    _TtC6Window14PlatformWindow *window = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                        styleMask:NSWindowStyleMaskTitled
                                                                                          backing:NSBackingStoreBuffered defer:NO];
    window.identifier = name;
    gWindows = @[ window ];
    if (stripped) [window.contentView addSubview:[[stripCls alloc] initWithFrame:NSMakeRect(0, 0, 600, 40)]];
    DPFakeTab *site = DPTab([name stringByAppendingString:@"-site"], @"https://google.com");
    DPFakeScriptWindow *script = [DPFakeScriptWindow new];
    script.windowId = name;
    script.front = DPSpace(@[ DPTab([name stringByAppendingString:@"-other"], @"https://example.org"), site ]);
    script.appleScriptProfiles = @[ script.front ];
    script.activeTab = site;
    gDelegate.appleScriptWindows = @[ script ];
    DPNoteActiveTab(window, script, NULL);
    for (int round = 1; round <= 3; round++) {
        NSString *what = [NSString stringWithFormat:@"%@, open %d", mode, round];
        DPFakeTab *tab = DPTab([NSString stringWithFormat:@"%@-new%d", name, round], @"");
        [script.front.appleScriptTabs addObject:tab];
        script.activeTab = tab;
        NSView *page = [[pageCls alloc] initWithFrame:window.contentView.bounds];
        [page addSubview:[[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)]];
        [window.contentView addSubview:page];
        DPSpin(0.15);
        DPCommandBarOverlay *bar = DPGet(window, &DPOverlayKey);
        CHECK(bar && bar.openedTab == tab && bar.returnTab == site && !DPGet(page, &DPOwnBarKey) && ![DPBlanks(window) containsObject:tab.tabId],
              [@"Cmd+T opens the floating bar over the page, not Dia's own New Tab page: " stringByAppendingString:what].UTF8String);
        if (!bar) break;
        script.activeTab = site;
        if (byKey) DPCommandBarKey(DPKey(window, @"t", 17));
        else DPCancelCommandBar(bar);
        CHECK(!bar.host && tab.closed && !site.closed, [@"cancelling the bar closes only its own tab: " stringByAppendingString:what].UTF8String);
        CHECK(!DPRecentHas(window, tab.tabId), [@"a closed bar tab leaves the recent tabs: " stringByAppendingString:what].UTF8String);
        [script.front.appleScriptTabs removeObject:tab];
        [page removeFromSuperview];
    }
    [script.front.appleScriptTabs removeObjectAtIndex:0];
    _TtC5TabUI14TabContentView *row = [[_TtC5TabUI14TabContentView alloc] initWithFrame:NSMakeRect(0, 0, 200, 37)];
    [window.contentView addSubview:row];
    [row closeButtonClicked];
    DPFakeTab *replacement = DPTab([name stringByAppendingString:@"-replacement"], @"");
    [script.front.appleScriptTabs addObject:replacement];
    [script.front.appleScriptTabs removeObject:site];
    script.activeTab = replacement;
    NSView *page = [[pageCls alloc] initWithFrame:window.contentView.bounds];
    [page addSubview:[[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)]];
    [window.contentView addSubview:page];
    DPSpin(0.05);
    CHECK(!DPGet(window, &DPOverlayKey) && page.hidden && [DPBlanks(window) containsObject:replacement.tabId],
          [@"closing the last tab afterwards still leaves a blank, not a bar: " stringByAppendingString:mode].UTF8String);
    [page removeFromSuperview];
    [row removeFromSuperview];
    DPSet(window, &DPBlankKey, nil);
}

typedef NS_ENUM(NSInteger, DPMountNotes) { DPMountsQuiet, DPMountsWhileLoading, DPMountsOnFocus };

// #628: once a result has loaded in the bar's tab, the next new tab's bar opens over that tab, not over the tab the first bar went back to.
static void DPCheckNewTabAfterPick(Class pageCls, Class stripCls, BOOL hiding, BOOL stripped, DPMountNotes notes) {
    gHiding = hiding;
    NSString *name = [NSString stringWithFormat:@"window-pick-%d%d%ld", hiding, stripped, (long)notes];
    NSString *mode = [NSString stringWithFormat:@"%@, %@, %@", hiding ? @"Hide New Tab on" : @"Hide New Tab off", stripped ? @"tabs at top" : @"sidebar",
                      notes == DPMountsQuiet ? @"no mount notes" : notes == DPMountsWhileLoading ? @"mount while the result loads" : @"mount as Dia switches"];
    _TtC6Window14PlatformWindow *window = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                        styleMask:NSWindowStyleMaskTitled
                                                                                          backing:NSBackingStoreBuffered defer:NO];
    window.identifier = name;
    gWindows = @[ window ];
    if (stripped) [window.contentView addSubview:[[stripCls alloc] initWithFrame:NSMakeRect(0, 0, 600, 40)]];
    DPFakeTab *google = DPTab([name stringByAppendingString:@"-google"], @"https://google.com");
    DPFakeScriptWindow *script = [DPFakeScriptWindow new];
    script.windowId = name;
    script.front = DPSpace(@[ DPTab([name stringByAppendingString:@"-other"], @"https://example.org"), google ]);
    script.appleScriptProfiles = @[ script.front ];
    script.activeTab = google;
    gDelegate.appleScriptWindows = @[ script ];
    DPNoteActiveTab(window, script, NULL);
    // Switching tabs mounts nothing new on its own, though Dia's mounts name whichever tab it calls active when they happen.
    void (^focuses)(DPFakeTab *) = ^(DPFakeTab *tab) {
        if (notes == DPMountsOnFocus) DPNoteActiveTab(window, script, NULL);
        script.activeTab = tab;
    };
    google.onFocus = focuses;

    DPFakeTab *youtube = DPTab([name stringByAppendingString:@"-youtube"], @"");
    youtube.onFocus = focuses;
    [script.front.appleScriptTabs addObject:youtube];
    script.activeTab = youtube;
    NSView *page = [[pageCls alloc] initWithFrame:window.contentView.bounds];
    NSView *panel = [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)];
    NSTextView *field = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 23)];
    field.string = @"youtube.com";
    [panel addSubview:field];
    [page addSubview:panel];
    [window.contentView addSubview:page];
    DPSpin(0.05);
    DPCommandBarOverlay *first = DPGet(window, &DPOverlayKey);
    NSString *what = [@"after a result is picked: " stringByAppendingString:mode];
    CHECK(first && first.openedTab == youtube && first.returnTab == google && script.activeTab == google,
          [@"⌘T opens the bar over the page, which Dia shows meanwhile: " stringByAppendingString:what].UTF8String);
    if (!first) return;

    first.picked = YES;
    field.string = @"";
    youtube.URL = @"https://youtube.com";
    if (notes == DPMountsWhileLoading) DPNoteActiveTab(window, script, NULL);
    DPWatchNewTab(first, nil);
    CHECK(!first.host && !youtube.closed && !google.closed && script.activeTab == youtube && DPGet(window, &DPOverlayKey) == nil,
          [@"the picked result's tab is kept and in front: " stringByAppendingString:what].UTF8String);
    [page removeFromSuperview];

    for (int round = 1; round <= 3; round++) {
        NSString *again = [NSString stringWithFormat:@"%@, ⌘T %d", what, round];
        gHandToDiaCalls = 0;
        NSString *letter = @[ @"t", @"е", @"τ" ][round - 1];  // English, Russian, Greek
        CHECK(DPCommandBarKey(DPKey(window, letter, 17)) == nil && gHandToDiaCalls == 1, [@"⌘T goes on to Dia for a new tab: " stringByAppendingString:again].UTF8String);
        DPFakeTab *fresh = DPTab([NSString stringWithFormat:@"%@-new%d", name, round], @"");
        fresh.onFocus = focuses;
        [script.front.appleScriptTabs addObject:fresh];
        script.activeTab = fresh;
        NSView *newPage = [[pageCls alloc] initWithFrame:window.contentView.bounds];
        [newPage addSubview:[[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)]];
        [window.contentView addSubview:newPage];
        DPSpin(0.05);
        DPCommandBarOverlay *bar = DPGet(window, &DPOverlayKey);
        CHECK(bar && bar.openedTab == fresh && bar.returnTab == youtube && script.activeTab == youtube && !DPGet(newPage, &DPOwnBarKey),
              [@"the bar opens over the page the result loaded in, not the page the first bar left: " stringByAppendingString:again].UTF8String);
        if (!bar) break;
        DPCommandBarKey(DPKey(window, @"t", 17));
        CHECK(!bar.host && fresh.closed && !youtube.closed && !google.closed && script.activeTab == youtube,
              [@"⌘T again closes only the bar's own tab: " stringByAppendingString:again].UTF8String);
        [script.front.appleScriptTabs removeObject:fresh];
        [newPage removeFromSuperview];
    }
    DPSet(window, &DPBlankKey, nil);
}

// #628: each way of asking Dia for a new tab notes the tab in front first, unless a new tab's bar has Dia on the tab it came from.
static void DPCheckFrontTabNoted(Class pageCls, Class stripCls, Class plusCls, Class tabListCls) {
    gHiding = NO;
    _TtC6Window14PlatformWindow *window = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                        styleMask:NSWindowStyleMaskTitled
                                                                                          backing:NSBackingStoreBuffered defer:NO];
    window.identifier = @"window-front";
    gWindows = @[ window ];
    DPFakeTab *site = DPTab(@"front-site", @"https://google.com"), *stale = DPTab(@"front-stale", @"https://example.org");
    DPFakeScriptWindow *script = [DPFakeScriptWindow new];
    script.windowId = @"window-front";
    script.front = DPSpace(@[ stale, site ]);
    script.appleScriptProfiles = @[ script.front ];
    script.activeTab = site;
    gDelegate.appleScriptWindows = @[ script ];
    void (^goStale)(void) = ^{ DPSet(window, &DPRecentKey, @[ site.tabId, stale.tabId ]); };

    goStale();
    DPCommandBarKey(DPKey(window, @"t", 17));
    CHECK(DPRecentIs(window, stale, site), "⌘T notes the tab in front before Dia makes a new one");
    goStale();
    CHECK(!DPClickedNewTab(window) && DPRecentIs(window, stale, site), "the New Tab button notes the tab in front");
    NSView *strip = [[stripCls alloc] initWithFrame:NSMakeRect(0, 0, 600, 40)], *plus = [[plusCls alloc] initWithFrame:NSMakeRect(0, 0, 28, 28)];
    [strip addSubview:plus];
    [window.contentView addSubview:strip];
    goStale();
    [plus mouseDown:DPKey(window, @"", 0)];
    CHECK(DPRecentIs(window, stale, site), "the tab strip + button notes the tab in front even with Hide New Tab off");
    [strip removeFromSuperview];
    DPFakeTabListView *tabList = [[tabListCls alloc] initWithFrame:NSMakeRect(0, 0, 200, 300)];
    [window.contentView addSubview:tabList];
    goStale();
    [tabList handleBackgroundDoubleClick:nil];
    CHECK(DPRecentIs(window, stale, site), "double-clicking the sidebar background notes the tab in front even with Hide New Tab off");
    [tabList removeFromSuperview];
    goStale();
    gKeyWindow = window;
    NSMenuItem *newTabItem = [[NSMenuItem alloc] initWithTitle:@"New Tab" action:nil keyEquivalent:@""];
    [NSNotificationCenter.defaultCenter postNotificationName:NSMenuWillSendActionNotification object:nil userInfo:@{ @"MenuItem" : newTabItem }];
    CHECK(DPRecentIs(window, stale, site), "File > New Tab notes the tab in front");
    goStale();
    NSMenuItem *other = [[NSMenuItem alloc] initWithTitle:@"New Group" action:nil keyEquivalent:@""];
    [NSNotificationCenter.defaultCenter postNotificationName:NSMenuWillSendActionNotification object:nil userInfo:@{ @"MenuItem" : other }];
    CHECK(DPRecentIs(window, site, stale), "other menu actions leave the recent tabs alone");
    DPSet(window, &DPNewGroupAtKey, nil);
    DPSet(window, &DPClosedAtKey, @(NSProcessInfo.processInfo.systemUptime));
    [NSNotificationCenter.defaultCenter postNotificationName:NSMenuWillSendActionNotification object:nil userInfo:@{ @"MenuItem" : newTabItem }];
    DPFakeTab *menuTab = DPTab(@"front-menu", @"");
    [script.front.appleScriptTabs addObject:menuTab];
    script.activeTab = menuTab;
    NSView *menuPage = [[pageCls alloc] initWithFrame:window.contentView.bounds];
    [menuPage addSubview:[[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)]];
    [window.contentView addSubview:menuPage];
    DPSpin(0.05);
    DPCommandBarOverlay *menuBar = DPGet(window, &DPOverlayKey);
    CHECK(menuBar && menuBar.openedTab == menuTab, "File > New Tab right after closing a tab opens the bar");
    if (menuBar) DPDismiss(menuBar, NO);
    [menuPage removeFromSuperview];
    [script.front.appleScriptTabs removeObject:menuTab];
    script.activeTab = site;
    DPSet(window, &DPBlankKey, nil);
    DPSet(window, &DPClosedAtKey, nil);
    gKeyWindow = nil;

    // A new tab's bar leaves the tab it came from in front, so the tab in front says nothing new.
    DPFakeTab *bar = DPTab(@"front-bar", @"");
    [script.front.appleScriptTabs addObject:bar];
    DPCommandBarOverlay *overlay = DPBarFor(window, bar, site);
    DPSet(window, &DPRecentKey, @[ site.tabId, bar.tabId ]);
    DPNoteFrontTab(window);
    CHECK(DPRecentIs(window, site, bar), "a new tab's bar open leaves the recent tabs alone");
    DPDismiss(overlay, NO);
    DPNoteFrontTab(window);
    CHECK(DPRecentIs(window, bar, site), "and once it is closed the tab in front is noted again");
    [script.front.appleScriptTabs removeObject:bar];
    DPNoteFrontTab(nil);

    // Dia's AppDelegate builds a fresh DiaAppleScriptWindow snapshot per read; noting the front tab before Dia mounts
    // the new tab page inside the same event must not leave the pre-new-tab snapshot cached when the page mounts.
    id savedDelegate = NSApp.delegate;
    __block DPFakeTab *liveActive = site;
    NSMutableArray<DPFakeTab *> *liveTabs = @[ stale, site ].mutableCopy;
    DPSnapshotAppDelegate *snapDelegate = [DPSnapshotAppDelegate new];
    snapDelegate.snapshot = ^NSArray * {
        DPFakeScriptWindow *snap = [DPFakeScriptWindow new];
        snap.windowId = @"window-front";
        snap.front = DPSpace(liveTabs);
        snap.appleScriptProfiles = @[ snap.front ];
        snap.activeTab = liveActive;
        return @[ snap ];
    };
    NSApp.delegate = snapDelegate;
    DPClearScriptWindowCache();
    goStale();
    DPCommandBarKey(DPKey(window, @"t", 17));
    DPFakeTab *sameTurn = DPTab(@"front-same-turn", @"");
    [liveTabs addObject:sameTurn];
    liveActive = sameTurn;
    NSView *sameTurnPage = [[pageCls alloc] initWithFrame:window.contentView.bounds];
    [sameTurnPage addSubview:[[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)]];
    [window.contentView addSubview:sameTurnPage];
    DPSpin(0.05);
    DPCommandBarOverlay *lifted = DPGet(window, &DPOverlayKey);
    CHECK(lifted && [DPTabID(lifted.openedTab) isEqual:sameTurn.tabId] && [DPTabID(lifted.returnTab) isEqual:site.tabId] && !DPGet(sameTurnPage, &DPOwnBarKey),
          "noting the front tab does not cache a pre-new-tab script window snapshot across a same-event new tab mount");
    if (lifted) DPDismiss(lifted, NO);
    [sameTurnPage removeFromSuperview];
    NSApp.delegate = savedDelegate;
    DPClearScriptWindowCache();
}

// #622: ⌘L's bar opens where it stays, before any ⌘T has measured a bar for the window.
static void DPCheckFirstCommandL(Class popoverCls, Class barCls, Class suggestionsCls, Class toolbarCls, NSString *position, BOOL compact) {
    gChoice = position;
    NSString *name = [NSString stringWithFormat:@"window-first-l-%@-%d", position, compact];
    NSString *mode = [NSString stringWithFormat:@"%@, Compact Command Bar %@", position, compact ? @"on" : @"off"];
    NSRect visible = NSScreen.mainScreen ? NSScreen.mainScreen.visibleFrame : NSMakeRect(0, 0, 1400, 1000);
    _TtC6Window14PlatformWindow *window = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 700, MIN(1000, NSHeight(visible) - 100))
                                                                                        styleMask:NSWindowStyleMaskTitled
                                                                                          backing:NSBackingStoreBuffered defer:NO];
    window.identifier = name;
    [window setFrameTopLeftPoint:NSMakePoint(NSMinX(visible), NSMaxY(visible))];
    gWindows = @[ window ];
    DPFakeTab *site = DPTab([name stringByAppendingString:@"-site"], @"https://example.org");
    DPFakeScriptWindow *script = [DPFakeScriptWindow new];
    script.windowId = name;
    script.front = DPSpace(@[ site ]);
    script.appleScriptProfiles = @[ script.front ];
    script.activeTab = site;
    gDelegate.appleScriptWindows = @[ script ];

    DPTrimmedPanel *panel = [[DPTrimmedPanel alloc] initWithFrame:NSMakeRect(40, 40, 500, 108)];
    panel.compact = compact;
    NSView *commandBar = [[barCls alloc] initWithFrame:panel.bounds];
    DPFakeSuggestions *suggestions = [[suggestionsCls alloc] initWithFrame:NSMakeRect(0, 60, 500, 0)];
    [commandBar addSubview:suggestions];
    [commandBar addSubview:[[toolbarCls alloc] initWithFrame:NSMakeRect(0, 0, 500, 48)]];
    [panel addSubview:commandBar];
    NSView *popover = [[popoverCls alloc] initWithFrame:window.contentView.bounds];
    [popover addSubview:panel];
    [window.contentView addSubview:popover];

    DPCommandBarOverlay *bar = DPGet(window, &DPOverlayKey);
    CHECK(bar != nil && DPGet(window, &DPAnchorKey) == nil, [@"⌘L lifts its bar in a window no ⌘T has measured: " stringByAppendingString:mode].UTF8String);
    if (!bar) return [popover removeFromSuperview];
    CGFloat want = NSMinY(DPBarFrame(bar, NSMakeSize(500, 108), 108));
    NSMutableArray<NSString *> *moved = [NSMutableArray array];
    void (^settled)(NSString *) = ^(NSString *step) {
        if (NSMinY(panel.frame) != want) [moved addObject:[NSString stringWithFormat:@"%@ %.0f", step, NSMinY(panel.frame) - want]];
    };
    NSRect (^diaSizes)(CGFloat) = ^NSRect(CGFloat height) { return NSMakeRect(40, 40, 500, height); };
    settled(@"lifted");
    panel.frame = diaSizes(108);
    settled(@"Dia sizes it");
    [bar layout];
    settled(@"overlay layout");
    DPSpin(0.6);
    CHECK(bar.alphaValue == 1, [@"⌘L's bar shows once built: " stringByAppendingString:mode].UTF8String);
    settled(@"shown");
    panel.frame = diaSizes(108);
    [bar layout];
    settled(@"Dia sizes it again");
    suggestions.rows = 160;
    panel.frame = diaSizes(108 + 168);
    settled(@"suggestions grow");
    [bar layout];
    settled(@"layout with suggestions");
    suggestions.rows = 0;
    panel.frame = diaSizes(108);
    [bar layout];
    settled(@"suggestions go");
    panel.compact = !compact;
    [panel setFrameSize:NSMakeSize(500, 108)];
    [bar layout];
    settled(@"Compact Command Bar toggled");
    panel.frame = diaSizes(108);
    [bar layout];
    settled(@"Dia sizes it after the toggle");

    DPCommandBarOverlay *newTabBar = [[DPCommandBarOverlay alloc] initWithFrame:window.contentView.bounds];
    newTabBar.host = window;
    NSView *newTabPage = [[NSView alloc] initWithFrame:NSZeroRect];
    newTabBar.page = newTabPage;
    NSView *newTabPanel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 108)];
    [newTabPanel addSubview:[[barCls alloc] initWithFrame:newTabPanel.bounds]];
    newTabBar.panel = newTabPanel;
    [newTabBar frameForPanelSize:NSMakeSize(500, 108)];
    CHECK([DPGet(window, &DPAnchorKey) doubleValue] == 108, [@"the new tab bar measures the same height ⌘L opened with: " stringByAppendingString:mode].UTF8String);
    [bar layout];
    settled(@"⌘T measured the window");
    panel.frame = diaSizes(108);
    settled(@"Dia sizes it after ⌘T");
    NSString *shifts = [NSString stringWithFormat:@"⌘L's bar stays put from its first frame (%@): %@", mode, [moved componentsJoinedByString:@", "]];
    CHECK(!moved.count, shifts.UTF8String);
    [popover removeFromSuperview];
    CHECK(!DPGet(window, &DPOverlayKey), [@"closing the popover closes the lifted bar: " stringByAppendingString:mode].UTF8String);
}

int main(void) {
    @autoreleasepool {
        unsetenv("DIATWEAKS_DOMAIN");
        method_exchangeImplementations(class_getInstanceMethod(NSUserDefaults.class, @selector(initWithSuiteName:)),
                                       class_getInstanceMethod(NSUserDefaults.class, @selector(dp_lifecycleInitWithSuiteName:)));
        [NSApplication sharedApplication];
        gShownRows = [NSMutableArray array];
        gHiddenRowIDs = [NSMutableArray array];
        gNotedSpares = [NSMutableArray array];
        gNotedOpenTabs = [NSMutableArray array];
        DPHookClass(NSApp.class, @selector(windows), (IMP)DPApp_windows);
        DPHookClass(NSApp.class, @selector(keyWindow), (IMP)DPApp_keyWindow);
        DPHookClass(NSApp.class, @selector(mainWindow), (IMP)DPApp_mainWindow);
        DPHookClass(object_getClass(NSEvent.class), @selector(addLocalMonitorForEventsMatchingMask:handler:), (IMP)DPEvent_addLocalMonitor);
        DPHookClass(object_getClass(NSEvent.class), @selector(removeMonitor:), (IMP)DPEvent_removeMonitor);

        Class ntpCls = objc_allocateClassPair(DPFakeNewTabPage.class, DPDiaNewTabPage, 0);
        objc_registerClassPair(ntpCls);
        Class paneCls = objc_allocateClassPair(NSView.class, DPDiaContentPane, 0);
        objc_registerClassPair(paneCls);
        Class tabListCls = objc_allocateClassPair(DPFakeTabListView.class, DPDiaTabList, 0);
        objc_registerClassPair(tabListCls);
        Class stripCls = objc_allocateClassPair(NSView.class, DPDiaTabStripTabs, 0);
        objc_registerClassPair(stripCls);
        Class plusCls = objc_allocateClassPair(NSView.class, DPDiaTabSurfaceButton, 0);
        objc_registerClassPair(plusCls);
        // Registered before the first lookup, as in Dia: a class that isn't there is only looked for again when a library loads.
        Class barCls = objc_allocateClassPair(DPFakeCommandBarView.class, DPDiaCommandBar, 0);
        objc_registerClassPair(barCls);
        Class suggestionsCls = objc_allocateClassPair(DPFakeSuggestions.class, DPDiaCommandBarSuggestions, 0);
        objc_registerClassPair(suggestionsCls);

        NSMenu *mainMenu = [[DPCountingMenu alloc] initWithTitle:@"Main"];
        NSMenuItem *fileRoot = [[NSMenuItem alloc] initWithTitle:@"File" action:nil keyEquivalent:@""];
        NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
        [fileMenu addItemWithTitle:@"New Tab" action:@selector(newTab:) keyEquivalent:@"t"];
        [fileMenu addItemWithTitle:@"Open Command Bar" action:@selector(openBar:) keyEquivalent:@"l"];
        fileRoot.submenu = fileMenu;
        [mainMenu addItem:fileRoot];
        NSApp.mainMenu = mainMenu;

        DPCommandBar.on = YES;

        _TtC5Popup19PlatformPopupWindow *littleDia = [[_TtC5Popup19PlatformPopupWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 400, 300)
                                                                                                        styleMask:NSWindowStyleMaskTitled
                                                                                                          backing:NSBackingStoreBuffered defer:NO];
        NSEvent *littleL = DPKey(littleDia, @"l", 37), *littleT = DPKey(littleDia, @"t", 17);
        CHECK(DPCommandBarKey(littleL) == littleL && DPCommandBarKey(littleT) == littleT,
              "DPCommandBarKey passes through Cmd+L / Cmd+T in Little Dia windows");

        _TtC6Window14PlatformWindow *browser = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                             styleMask:NSWindowStyleMaskTitled
                                                                                               backing:NSBackingStoreBuffered defer:NO];
        browser.fakeSheet = littleDia;
        NSEvent *sheetL = DPKey(browser, @"l", 37);
        CHECK(DPCommandBarKey(sheetL) == sheetL, "DPCommandBarKey passes through when browser window has an attached sheet");
        browser.fakeSheet = nil;

        __weak NSTimer *weakTimer = nil;
        @autoreleasepool {
            DPCommandBarOverlay *temp = [[DPCommandBarOverlay alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:60 repeats:YES block:^(NSTimer *timer) {}];
            temp.watch = t;
            weakTimer = t;
            CHECK(t.valid, "watch timer starts valid");
        }
        CHECK(weakTimer == nil || !weakTimer.valid, "DPCommandBarOverlay -dealloc invalidates watch timer");

        gWindows = @[ browser ];
        NSView *page = [[ntpCls alloc] initWithFrame:browser.contentView.bounds];
        [browser.contentView addSubview:page];
        _TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView *popover =
            [[_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView alloc] initWithFrame:NSMakeRect(0, 0, 200, 50)];
        [popover addSubview:[[DPFakePopoverText alloc] initWithFrame:popover.bounds]];
        [browser.contentView addSubview:popover];

        DPCommandBarOverlay *overlay = [[DPCommandBarOverlay alloc] initWithFrame:browser.contentView.bounds];
        overlay.host = browser;
        overlay.page = page;
        [browser.contentView addSubview:overlay];
        DPSet(browser, &DPOverlayKey, overlay);
        overlay.needsLayout = NO;

        gChoice = @"window";
        DPCountingPanel *countingPanel = [[DPCountingPanel alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)];
        overlay.panel = countingPanel;
        [overlay addSubview:countingPanel];
        [overlay layout];
        NSInteger afterFirst = countingPanel.frameWrites;
        [overlay layout];
        [overlay layout];
        CHECK(afterFirst == 1 && countingPanel.frameWrites == 1,
              "DPCommandBarOverlay -layout skips redundant panel setFrame: when target rect is unchanged");
        overlay.panel = nil;
        [countingPanel removeFromSuperview];
        overlay.needsLayout = NO;
        DPApplyCommandBar(&DPCommandBarBlur);
        CHECK(overlay.needsLayout && gCancelPopoverCalls == 0,
              "DPApplyCommandBar marks overlay needsLayout and sub-patch toggle does not close Cmd+L popover");

        DPSet(page, &DPBlankKey, @YES);
        page.hidden = YES;
        gCleanHideTabCalls = gUpdateSpareTimerCalls = gDropSpareCalls = gClearCatchUpCalls = gFinishHandOverCalls = 0;
        DPCommandBar.on = NO;
        DPApplyCommandBar(&DPCommandBar);
        CHECK(!page.hidden && DPGet(page, &DPBlankKey) == nil, "turning CommandBar off unhides blank page even in non-visible window");
        CHECK(gCleanHideTabCalls == 1 && gUpdateSpareTimerCalls == 1 && gDropSpareCalls == 1 && gClearCatchUpCalls == 1 && gFinishHandOverCalls == 1,
              "turning CommandBar off cleans HideTab, spare timer, spares, catch-up, and hand-over");

        Class toolbarCls = objc_allocateClassPair(NSView.class, DPDiaCommandBarToolbar, 0);
        objc_registerClassPair(toolbarCls);
        Class groupCls = objc_allocateClassPair(NSView.class, DPDiaCommandBarResponseGroup, 0);
        objc_registerClassPair(groupCls);
        DPInstallCommandBar();
        CHECK(!DPIsHooked(NSStackView.class, @selector(layoutSubtreeIfNeeded), (IMP)DPBarControls_layoutSubtreeIfNeeded),
              "leaving the bar off at launch avoids hooking stack layout");
        DPCommandBar.on = YES;
        DPWatchCommandBarKeys(YES);
        NSView *openingToolbar = [toolbarCls new];
        NSStackView *openingStack = [NSStackView new];
        NSView *openingGroup = [groupCls new];
        [openingToolbar addSubview:openingStack];
        [openingStack addArrangedSubview:openingGroup];
        openingStack.needsLayout = openingGroup.needsLayout = YES;
        DPOpeningInPlace = browser;
        [openingGroup layoutSubtreeIfNeeded];
        [openingStack layoutSubtreeIfNeeded];
        CHECK(openingGroup.needsLayout && openingStack.needsLayout, "detached bar controls keep their pending layout during an in-place open");
        [browser.contentView addSubview:openingToolbar];
        [openingStack layoutSubtreeIfNeeded];
        CHECK(!openingStack.needsLayout && !openingGroup.needsLayout, "the attached toolbar still lays out its controls during the open");
        DPOpeningInPlace = nil;
        [openingToolbar removeFromSuperview];
        openingGroup.needsLayout = YES;
        [openingGroup layoutSubtreeIfNeeded];
        CHECK(!openingGroup.needsLayout, "detached controls outside an in-place open keep their normal layout");

        __typeof__(popover) shortcutPopover = [[popover.class alloc] initWithFrame:browser.contentView.bounds];
        NSView *shortcutPanel = [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 100)];
        [shortcutPanel addSubview:[[NSTextView alloc] initWithFrame:shortcutPanel.bounds]];
        [shortcutPopover addSubview:shortcutPanel];
        DPFakeAppDelegate *shortcutDelegate = [DPFakeAppDelegate new];
        browser.identifier = @"in-place-opening";
        NSApp.delegate = (id)shortcutDelegate;
        DPClearScriptWindowCache();
        gScriptReads = 0;
        NSUInteger focusBeforeLift = browser.focusRequests;
        DPOpeningInPlace = browser;
        [browser.contentView addSubview:shortcutPopover];
        DPOpeningInPlace = nil;
        CHECK(gScriptReads == 0, "opening in place does not read the scripting bridge");
        CHECK(browser.focusRequests == focusBeforeLift, "lifting the native popover lets Dia focus the field first");
        DPCommandBarOverlay *shortcutBar = DPGet(browser, &DPOverlayKey);
        CHECK(shortcutBar.inPlace && !shortcutBar.textWatch, "Dia owns text layout and dismissal for the in-place popover");
        [NSAnimationContext beginGrouping];
        NSAnimationContext.currentContext.allowsImplicitAnimation = YES;
        [shortcutPopover layoutSubtreeIfNeeded];
        CHECK(!shortcutPopover.layoutAnimated && NSAnimationContext.currentContext.allowsImplicitAnimation,
              "the deferred opening layout suppresses animation inside the popover only");
        [shortcutPopover layoutSubtreeIfNeeded];
        CHECK(shortcutPopover.layoutAnimated, "later command bar layouts retain Dia's animation setting");
        [NSAnimationContext endGrouping];
        [shortcutPopover removeFromSuperview];
        NSApp.delegate = nil;
        gBarSource = [ArcWebContents new];
        DPBarTestDelegate *barDelegate = [DPBarTestDelegate new];
        gBarDelegate = barDelegate;
        gResultBrowser = [NSObject new];
        ArcWebContentsNavigationController *sourceController = gBarSource.navigationController;
        NSURL *destination = [NSURL URLWithString:@"http://example.org/result"], *origin = [NSURL URLWithString:@"https://example.org/"];
        NSWindow *priorKeyWindow = gKeyWindow;
        gKeyWindow = browser;
        CHECK(DPBeginBarNavigation(browser), "a supported page can host the bar before opening a tab");
        ArcWebContentsNavigationController *unrelated = [ArcWebContentsNavigationController new];
        [unrelated load:destination initiatorOrigin:nil transition:0 fromAddressBar:YES typedWithHttpScheme:NO];
        CHECK(unrelated.loadedURL == destination && !barDelegate.foreground, "a different page's navigation never takes the bar's route");
        DPEndBarNavigation(browser, YES);
        id receipt = [sourceController load:destination initiatorOrigin:origin transition:3 fromAddressBar:YES typedWithHttpScheme:YES];
        ArcWebContentsNavigationController *result = barDelegate.foreground.navigationController;
        CHECK(receipt == result && result.loadedURL == destination && result.origin == origin && result.transition == 3 && result.typedHTTP && !sourceController.loadedURL,
              "after dismissal, Dia's exact navigation goes to one foreground tab and leaves the source alone");
        CHECK(barDelegate.resultBrowser == gResultBrowser, "Dia creates the result as a new tab in its own browser, with its normal placement");
        gFailBarPage = YES;
        CHECK(DPBeginBarNavigation(browser), "a failed page creation can be tested");
        CHECK(![sourceController load:destination initiatorOrigin:nil transition:0 fromAddressBar:YES typedWithHttpScheme:NO]
              && !sourceController.loadedURL, "failed new-tab creation leaves the source URL untouched");
        gFailBarPage = NO;
        gUnsupportedBarPage = YES;
        CHECK(DPBeginBarNavigation(browser), "an unsupported destination controller can be tested");
        CHECK(![sourceController load:destination initiatorOrigin:nil transition:0 fromAddressBar:YES typedWithHttpScheme:NO]
              && !sourceController.loadedURL && gCreatedBarPage.closed, "an unsupported new page is closed without navigating the source");
        gUnsupportedBarPage = NO;
        gCreatedBarPage = nil;
        CHECK(DPBeginBarNavigation(browser), "the in-place bar can reopen after submitting");
        DPEndBarNavigation(browser, NO);
        [sourceController load:destination initiatorOrigin:nil transition:0 fromAddressBar:YES typedWithHttpScheme:NO];
        CHECK(sourceController.loadedURL == destination && barDelegate.foreground.navigationController == result,
              "cancelling restores normal address bar navigation");
        gBarSource = nil;
        gResultBrowser = nil;
        gKeyWindow = priorKeyWindow;
        DPCommandBarOverlay *openOverlay = [[DPCommandBarOverlay alloc] initWithFrame:browser.contentView.bounds];
        openOverlay.host = browser;
        openOverlay.watch = [NSTimer scheduledTimerWithTimeInterval:60 repeats:YES block:^(NSTimer *timer) {}];
        DPSet(browser, &DPOverlayKey, openOverlay);
        gHandedOver = [[DPCommandBarOverlay alloc] initWithFrame:browser.contentView.bounds];
        gHandedOver.host = browser;
        gForgetSpareCalls = gClearCatchUpCalls = 0;
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillCloseNotification object:browser];
        CHECK(DPGet(browser, &DPOverlayKey) == nil && !openOverlay.watch.valid && gHandedOver == nil && gForgetSpareCalls == 1 && gClearCatchUpCalls == 1,
              "NSWindowWillCloseNotification cleans up open overlay, handed-over overlay, spare, and catch-up");

        DPPeekCard *peekCard = [[DPPeekCard alloc] initWithFrame:browser.contentView.bounds];
        peekCard.toolbar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 38)];
        [browser.contentView addSubview:peekCard];
        gHandToDiaCalls = 0;
        NSEvent *peekL = DPKey(browser, @"l", 37), *peekT = DPKey(browser, @"t", 17);
        CHECK(DPCommandBarKey(peekL) == peekL && gHandToDiaCalls == 0,
              "Cmd+L over visible Peek with toolbar bypasses DPHandToDia");
        CHECK(DPCommandBarKey(peekT) == nil && gHandToDiaCalls == 1,
              "Cmd+T over visible Peek still hands off to Command Bar");
        _TtC20AssistantPanelUIBase22AssistantPanelRootView *sideChat =
            [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 200, 400)];
        NSView *chatField = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        [sideChat addSubview:chatField];
        [browser.contentView addSubview:sideChat];
        browser.fakeResponder = chatField;
        CHECK(DPCommandBarKey(peekL) == nil && gHandToDiaCalls == 2,
              "Cmd+L with focus inside Side Chat still reaches Command Bar");
        browser.fakeResponder = nil;
        [sideChat removeFromSuperview];
        [peekCard removeFromSuperview];

        NSView *blankPage = [[ntpCls alloc] initWithFrame:browser.contentView.bounds];
        [browser.contentView addSubview:blankPage];
        DPSet(blankPage, &DPBlankKey, @YES);
        [DPBlanks(browser) addObject:@"blank-tab"];
        browser.identifier = @"window-a";
        DPFakeTab *blankTab = DPTab(@"blank-tab", @""), *otherTab = DPTab(@"other-tab", @"https://example.org");
        DPFakeSpace *only = DPSpace(@[ blankTab, otherTab ]);
        DPFakeScriptWindow *script = [DPFakeScriptWindow new];
        script.windowId = @"window-a";
        script.appleScriptProfiles = @[ only ];
        DPSwitchTo(script, only);
        gDelegate = [DPFakeAppDelegate new];
        gDelegate.appleScriptWindows = @[ script ];
        NSApp.delegate = (id)gDelegate;
        gHiding = YES;
        NSTextView *rename = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        [browser.contentView addSubview:rename];
        NSTextView *blankText = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        [blankPage addSubview:blankText];
        NSView *plain = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        [browser.contentView addSubview:plain];
        NSEvent *typed = DPTyped(browser, @"a", 0);
        int before = gOpenAttempts;
        browser.fakeResponder = nil;
        CHECK(DPCommandBarKey(typed) == typed && gOpenAttempts == before + 1, "typing with nothing focused opens the bar over the blank tab");
        browser.fakeResponder = plain;
        before = gOpenAttempts;
        DPCommandBarKey(typed);
        CHECK(gOpenAttempts == before + 1, "typing with a non-text view focused still opens the bar");
        browser.fakeResponder = blankText;
        before = gOpenAttempts;
        DPCommandBarKey(typed);
        CHECK(gOpenAttempts == before + 1, "typing in the blank tab's own text still opens the bar");
        browser.fakeResponder = rename;
        before = gOpenAttempts;
        CHECK(DPCommandBarKey(typed) == typed && gOpenAttempts == before, "typing in a rename field doesn't open the bar");
        NSTextField *label = [NSTextField textFieldWithString:@""];
        NSTextView *fieldEditor = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        fieldEditor.fieldEditor = YES;
        fieldEditor.delegate = (id)label;
        [browser.contentView addSubview:fieldEditor];
        browser.fakeResponder = fieldEditor;
        DPCommandBarKey(typed);
        CHECK(gOpenAttempts == before, "typing in a text field's editor doesn't open the bar");
        [fieldEditor removeFromSuperview];
        NSView *sideChatInput = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        _TtC20AssistantPanelUIBase22AssistantPanelRootView *chatPanel =
            [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 200, 400)];
        [chatPanel addSubview:sideChatInput];
        [browser.contentView addSubview:chatPanel];
        browser.fakeResponder = sideChatInput;
        DPCommandBarKey(typed);
        CHECK(gOpenAttempts == before, "typing in a Side Chat page doesn't open the bar");
        [chatPanel removeFromSuperview];
        DPPeekCard *typingPeek = [[DPPeekCard alloc] initWithFrame:browser.contentView.bounds];
        NSView *peekPage = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
        [typingPeek addSubview:peekPage];
        [browser.contentView addSubview:typingPeek];
        browser.fakeResponder = peekPage;
        DPCommandBarKey(typed);
        CHECK(gOpenAttempts == before, "typing in a visible Peek page doesn't open the bar");
        typingPeek.hidden = YES;
        DPCommandBarKey(typed);
        CHECK(gOpenAttempts == before + 1, "a hidden Peek doesn't swallow typing on the blank tab");
        [typingPeek removeFromSuperview];
        browser.fakeResponder = nil;
        before = gOpenAttempts;
        DPCommandBarKey(DPTyped(browser, @"a", NSEventModifierFlagCommand));
        DPCommandBarKey(DPTyped(browser, @"a", NSEventModifierFlagControl));
        DPCommandBarKey(DPTyped(browser, @"\x1b", 0));
        DPCommandBarKey(DPTyped(browser, @"\x7f", 0));
        CHECK(gOpenAttempts == before, "shortcuts and control characters don't open the bar");
        DPCommandBarKey(DPTyped(browser, @"å", NSEventModifierFlagOption));
        CHECK(gOpenAttempts == before + 1, "Option-typed characters still open the bar");
        before = gOpenAttempts;
        script.activeTab = otherTab;
        DPCommandBarKey(typed);
        script.activeTab = blankTab;
        gHiding = NO;
        DPCommandBarKey(typed);
        gHiding = YES;
        CHECK(gOpenAttempts == before, "typing doesn't open the bar off the blank tab or with Hide New Tab off");
        [blankPage removeFromSuperview];
        [rename removeFromSuperview];
        [plain removeFromSuperview];
        [DPBlanks(browser) removeAllObjects];
        gHiding = NO;

        gHiding = YES;
        browser.identifier = @"window-a";
        _TtC6Window14PlatformWindow *browserB = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                                styleMask:NSWindowStyleMaskTitled
                                                                                                  backing:NSBackingStoreBuffered defer:NO];
        browserB.identifier = @"window-b";
        DPScene *scene = [[DPScene alloc] initIn:browser];
        [scene watch];
        CHECK([scene open] && !scene.bar.closed && scene.overlay.listlessSince == 0, "the bar stays while its tab is in the space in front");
        [gShownRows removeAllObjects];
        [gNotedSpares removeAllObjects];
        [scene leave];
        [scene watch];
        CHECK(!scene.overlay.host && DPGet(browser, &DPOverlayKey) == nil, "the bar closes when another space comes forward");
        CHECK(scene.bar.closed, "the bar's unused new tab closes, even if the space in front has a single tab");
        CHECK(!scene.back.closed, "the tab the bar was opened from stays");
        CHECK(!DPRecentHas(browser, scene.bar.tabId), "a bar tab closed for another space leaves the recent tabs");
        CHECK(DPLast(gShownRows, scene.bar.tabId, YES), "the closing tab's row stays hidden on its way out");
        CHECK(DPHas(gNotedSpares, scene.bar.tabId, NO) && !DPHas(gNotedSpares, scene.bar.tabId, YES),
              "a tab left behind in another space is no longer noted as a spare");

        scene = [[DPScene alloc] initIn:browser];
        scene.script.front = DPSpace(@[]);
        scene.script.activeTab = nil;
        [scene watch];
        CHECK([scene open] && !scene.bar.closed && scene.overlay.listlessSince > 0, "a swipe listing no tabs waits instead of deciding");
        [scene leave];
        [scene watch];
        CHECK(!scene.overlay.host && scene.bar.closed, "the tab closes once the swipe settles on another space");

        scene = [[DPScene alloc] initIn:browser];
        scene.script.front = DPSpace(@[]);
        [scene watch];
        scene.overlay.listlessSince = CACurrentMediaTime() - 10;
        [scene watch];
        CHECK(!scene.overlay.host && scene.bar.closed, "a space listing no tabs for good stops waiting");

        scene = [[DPScene alloc] initIn:browser];
        scene.bar.URL = @"https://example.net";
        [scene leave];
        [scene watch];
        CHECK(!scene.overlay.host && !scene.bar.closed && DPLast(gShownRows, scene.bar.tabId, NO),
              "a tab a result is loading in is kept when another space comes forward");

        scene = [[DPScene alloc] initIn:browser];
        NSView *barPanel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 40)];
        NSTextView *barField = [[NSTextView alloc] initWithFrame:barPanel.bounds];
        barField.string = @"example.net";
        [barPanel addSubview:barField];
        scene.overlay.panel = barPanel;
        scene.overlay.keyMonitor = DPWatchKeys(scene.overlay);
        [barField insertText:@"" replacementRange:NSMakeRange(0, barField.string.length)];
        DPDrainMainQueue(0);
        CHECK(scene.open && scene.overlay.alphaValue == 1, "clearing unsubmitted text leaves the command bar visible");
        [barField insertText:@"example.net" replacementRange:NSMakeRange(0, 0)];
        scene.overlay.picked = YES;
        barField.string = @"";
        CHECK(scene.overlay.alphaValue == 0 && scene.open, "a submitted field disappears before deferred tab cleanup");
        DPDrainMainQueue(0);
        CHECK(!scene.open && !scene.bar.closed, "Dia clearing submitted text directly dismisses the bar without waiting for the tab watcher");
        if (scene.open) DPDismiss(scene.overlay, NO);

        scene = [[DPScene alloc] initIn:browser];
        scene.overlay.panel = barPanel;
        barField.string = @"example.net";
        scene.overlay.picked = YES;
        [scene leave];
        [scene watch];
        CHECK(!scene.overlay.host && !scene.bar.closed, "a tab whose result was just picked is kept before its page starts loading");

        scene = [[DPScene alloc] initIn:browser];
        [scene.old.appleScriptTabs removeObject:scene.back];
        [scene leave];
        [scene watch];
        CHECK(!scene.overlay.host && !scene.bar.closed, "a space's only tab is kept");

        scene = [[DPScene alloc] initIn:browser];
        scene.overlay.overBlank = YES;
        [scene leave];
        [scene watch];
        CHECK(!scene.overlay.host && !scene.bar.closed, "a tab opened over a blank tab is kept");

        scene = [[DPScene alloc] initIn:browser];
        gHiding = NO;
        [scene leave];
        [scene watch];
        gHiding = YES;
        CHECK(!scene.overlay.host && !scene.bar.closed, "with Hide New Tab off, the visible new tab is left as it was");

        scene = [[DPScene alloc] initIn:browser];
        scene.script.windowId = @"unknown";
        [scene watch];
        CHECK(!scene.overlay.host && !scene.bar.closed, "a window Dia no longer lists doesn't leave the bar waiting for good");

        scene = [[DPScene alloc] initIn:browser];
        gSpare = scene.overlay;
        [scene leave];
        [scene watch];
        CHECK(scene.overlay.host == browser && !scene.bar.closed, "a parked spare is left alone when another space comes forward");
        gSpare = nil;
        [scene.overlay.watch invalidate];
        DPDismiss(scene.overlay, NO);

        DPScene *first = [[DPScene alloc] initIn:browser], *second = [[DPScene alloc] initIn:browserB];
        [second leave];
        [first watch];
        [second watch];
        CHECK([first open] && !first.bar.closed, "switching space in one window leaves another window's bar and tab alone");
        CHECK(!second.overlay.host && second.bar.closed && !second.back.closed, "switching space in a window closes only that window's bar tab");
        [first leave];
        [first watch];
        CHECK(!first.overlay.host && first.bar.closed, "the other window's bar closes on its own switch");

        NSView *barPage = [[ntpCls alloc] initWithFrame:browser.contentView.bounds];
        [browser.contentView addSubview:barPage];
        scene = [[DPScene alloc] initIn:browser];
        scene.overlay.page = barPage;
        [scene leave];
        DPCancelCommandBar(scene.overlay);
        CHECK(!scene.overlay.host && scene.bar.closed && !scene.back.closed, "cancelling a bar left in another space closes its tab even if the space in front has one tab");
        scene = [[DPScene alloc] initIn:browser];
        scene.overlay.page = barPage;
        [scene.old.appleScriptTabs removeObject:scene.back];
        scene.overlay.returnTab = scene.back;
        [scene leave];
        DPCancelCommandBar(scene.overlay);
        CHECK(!scene.overlay.host && !scene.bar.closed, "cancelling a bar left in another space keeps its space's only tab");
        scene = [[DPScene alloc] initIn:browser];
        scene.overlay.page = barPage;
        DPCancelCommandBar(scene.overlay);
        CHECK(!scene.overlay.host && scene.bar.closed, "cancelling a bar in the space in front still closes its tab");
        CHECK(!DPRecentHas(browser, scene.bar.tabId), "a cancelled bar's closed tab leaves the recent tabs");
        scene = [[DPScene alloc] initIn:browser];
        scene.overlay.page = barPage;
        DPFakeTab *elsewhere = DPTab(@"window-a-elsewhere", @"https://example.net");
        [scene.old.appleScriptTabs addObject:elsewhere];
        scene.script.activeTab = elsewhere;
        [scene watch];
        CHECK(!scene.overlay.host && scene.bar.closed && !scene.back.closed && !elsewhere.closed && !DPRecentHas(browser, scene.bar.tabId),
              "a bar left behind by a tab switch closes its tab and drops it from the recent tabs");
        [barPage removeFromSuperview];
        gHiding = NO;

        gHiding = YES;
        DPCommandBar.on = YES;
        _TtC6Window14PlatformWindow *noteWindow = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                                  styleMask:NSWindowStyleMaskTitled
                                                                                                    backing:NSBackingStoreBuffered defer:NO];
        noteWindow.identifier = @"window-note";
        gWindows = @[ noteWindow ];
        NSView *notePage = [[ntpCls alloc] initWithFrame:noteWindow.contentView.bounds];
        [noteWindow.contentView addSubview:notePage];
        _TtC20AssistantPanelUIBase22AssistantPanelRootView *notePanel =
            [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)];
        [notePage addSubview:notePanel];
        DPFakeTab *noteBack = DPTab(@"note-back", @"https://example.org"), *noteBar = DPTab(@"note-bar", @"");
        DPFakeSpace *noteSpace = DPSpace(@[ noteBack, noteBar ]);
        DPFakeScriptWindow *noteScript = [DPFakeScriptWindow new];
        noteScript.windowId = @"window-note";
        noteScript.appleScriptProfiles = @[ noteSpace ];
        noteScript.front = noteSpace;
        noteScript.activeTab = noteBar;
        gDelegate.appleScriptWindows = @[ noteScript ];
        DPSet(noteWindow, &DPRecentKey, @[ @"note-back", @"note-bar" ]);
        [gNotedOpenTabs removeAllObjects];
        DPPresentCommandBar(notePage, NO);
        CHECK(DPHas(gNotedOpenTabs, @"note-bar", YES), "opening the bar over a new tab notes it as an open bar tab");
        DPCommandBarOverlay *noteOverlay = DPGet(noteWindow, &DPOverlayKey);
        CHECK(noteOverlay != nil, "the bar opens over the new tab");
        [gNotedSpares removeAllObjects];
        DPDismiss(noteOverlay, NO);
        CHECK(DPHas(gNotedSpares, @"note-bar", NO), "dismissing the bar stops noting its open bar tab");
        NSUInteger shownAfterDismiss = gShownRows.count, sparesAfterDismiss = gNotedSpares.count;
        DPDismiss(noteOverlay, YES);
        CHECK(gShownRows.count == shownAfterDismiss && gNotedSpares.count == sparesAfterDismiss,
              "a second dismissal does not touch the tab row or spare records");
        [notePage removeFromSuperview];
        gHiding = NO;

        _TtC6Window14PlatformWindow *stepWindow = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                                  styleMask:NSWindowStyleMaskTitled
                                                                                                    backing:NSBackingStoreBuffered defer:NO];
        stepWindow.identifier = @"window-step";
        gWindows = @[ stepWindow ];
        DPFakeTab *stepLeft = DPTab(@"step-left", @"https://example.org"), *stepSpare = DPTab(@"step-spare", @"");
        DPFakeSpace *stepSpace = DPSpace(@[ stepLeft, stepSpare ]);
        DPFakeScriptWindow *stepScript = [DPFakeScriptWindow new];
        stepScript.windowId = @"window-step";
        stepScript.appleScriptProfiles = @[ stepSpace ];
        stepScript.front = stepSpace;
        stepScript.activeTab = stepLeft;
        gDelegate.appleScriptWindows = @[ stepScript ];
        DPNoteActiveTab(stepWindow, stepScript, NULL);
        stepScript.activeTab = stepSpare;
        gStepOver = YES;
        gStepOverCalls = 0;
        gAdoptSpareCalls = 0;
        NSView *stepPage = [[ntpCls alloc] initWithFrame:stepWindow.contentView.bounds];
        [stepPage addSubview:[[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)]];
        [stepWindow.contentView addSubview:stepPage];
        DPSpin(0.05);
        CHECK(gStepOverCalls == 1, "a new tab page mounted by switching tabs offers the spare to be stepped over");
        CHECK(gAdoptSpareCalls == 0 && !DPGet(stepWindow, &DPOverlayKey), "a stepped-over spare is neither adopted nor given a bar");
        [stepPage removeFromSuperview];
        gStepOver = NO;

        DPFakeTab *raceBack = DPTab(@"race-back", @"https://example.org"), *raceBar = DPTab(@"race-bar", @""),
                  *raceNext = DPTab(@"race-next", @"https://example.com");
        DPFakeSpace *raceSpace = DPSpace(@[ raceBack, raceBar, raceNext ]);
        stepScript.appleScriptProfiles = @[ raceSpace ];
        stepScript.front = raceSpace;
        __block int raceBackFocuses = 0;
        raceBack.onFocus = ^(DPFakeTab *tab) { raceBackFocuses++; };
        raceNext.onFocus = ^(DPFakeTab *tab) { stepScript.activeTab = tab; };
        stepScript.activeTab = raceBar;
        DPCommandBarOverlay *raceOverlay = DPBarFor(stepWindow, raceBar, raceBack);
        [stepWindow.contentView addSubview:raceOverlay];
        DPGoBack(raceOverlay);
        stepScript.activeTab = raceNext;
        DPSpin(0.3);
        CHECK(raceBackFocuses == 1 && stepScript.activeTab == raceNext,
              "a tab the user switches to while the bar returns to its page isn't switched back");
        raceBackFocuses = 0;
        stepScript.activeTab = raceBar;
        DPGoBack(raceOverlay);
        DPSpin(0.3);
        CHECK(raceBackFocuses == 2, "the bar tries its page again when Dia is still on the bar's own tab");
        DPDismiss(raceOverlay, NO);

        gHiding = YES;
        DPCommandBar.on = YES;
        _TtC6Window14PlatformWindow *launch = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                              styleMask:NSWindowStyleMaskTitled
                                                                                                backing:NSBackingStoreBuffered defer:NO];
        launch.identifier = @"window-launch";
        gWindows = @[ launch ];
        DPFakeTab *launchTab = DPTab(@"launch-new", @""), *launchOther = DPTab(@"launch-other", @"https://example.org");
        DPFakeScriptWindow *launchScript = [DPFakeScriptWindow new];
        launchScript.windowId = @"window-launch";
        launchScript.front = DPSpace(@[ launchOther, launchTab ]);
        launchScript.appleScriptProfiles = @[ launchScript.front ];
        launchScript.activeTab = launchTab;
        gDelegate.appleScriptWindows = @[ launchScript ];
        NSView *launchPage = [[ntpCls alloc] initWithFrame:launch.contentView.bounds];
        [launchPage addSubview:[[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)]];
        [gHiddenRowIDs removeAllObjects];
        gStandIn = nil;
        [launch.contentView addSubview:launchPage];
        DPCommandBarOverlay *launchBar = DPGet(launch, &DPOverlayKey);
        CHECK(launchBar && !launchBar.returnTab, "the bar opens over a launch tab with no tab to go back to");
        CHECK([gHiddenRowIDs containsObject:@"launch-new"] && [gStandIn isEqual:@"launch-new"],
              "the launch tab's row hides behind the bar and the New Tab button stands in for it");
        DPDismiss(launchBar, NO);
        [launchPage removeFromSuperview];

        _TtC6Window14PlatformWindow *closer = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                              styleMask:NSWindowStyleMaskTitled
                                                                                                backing:NSBackingStoreBuffered defer:NO];
        closer.identifier = @"window-closer";
        gWindows = @[ closer ];
        DPFakeTab *closedTab = DPTab(@"closed-tab", @"https://example.org"), *replacement = DPTab(@"replacement-tab", @"");
        DPFakeScriptWindow *closerScript = [DPFakeScriptWindow new];
        closerScript.windowId = @"window-closer";
        closerScript.front = DPSpace(@[ closedTab ]);
        closerScript.appleScriptProfiles = @[ closerScript.front ];
        closerScript.activeTab = closedTab;
        gDelegate.appleScriptWindows = @[ closerScript ];
        DPNoteActiveTab(closer, closerScript, NULL);
        _TtC5TabUI14TabContentView *closedRow = [[_TtC5TabUI14TabContentView alloc] initWithFrame:NSMakeRect(0, 0, 200, 37)];
        [closer.contentView addSubview:closedRow];
        [closedRow closeButtonClicked];
        CHECK(closedRow.closes == 1, "the sidebar's X still reaches Dia");
        [closerScript.front.appleScriptTabs addObject:replacement];
        closerScript.activeTab = replacement;
        DPNoteActiveTab(closer, closerScript, NULL);
        NSView *replacementPage = [[ntpCls alloc] initWithFrame:closer.contentView.bounds];
        [replacementPage addSubview:[[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)]];
        [closer.contentView addSubview:replacementPage];
        CHECK(DPGet(closer, &DPOverlayKey) == nil && replacementPage.hidden && [DPBlanks(closer) containsObject:@"replacement-tab"] && !DPGet(replacementPage, &DPOwnBarKey),
              "closing the last tab with the sidebar's X leaves its replacement blank, not a bar going back to the closed tab or Dia's own page");
        [replacementPage removeFromSuperview];

        DPCheckRepeatedNewTab(ntpCls, stripCls, NO, NO, YES);
        DPCheckRepeatedNewTab(ntpCls, stripCls, NO, YES, NO);
        DPCheckRepeatedNewTab(ntpCls, stripCls, YES, NO, NO);
        DPCheckRepeatedNewTab(ntpCls, stripCls, YES, YES, YES);
        for (NSNumber *hiding in @[ @NO, @YES ])
            for (NSNumber *stripped in @[ @NO, @YES ])
                for (NSNumber *notes in @[ @(DPMountsQuiet), @(DPMountsWhileLoading), @(DPMountsOnFocus) ])
                    DPCheckNewTabAfterPick(ntpCls, stripCls, hiding.boolValue, stripped.boolValue, (DPMountNotes)notes.integerValue);
        DPCheckFrontTabNoted(ntpCls, stripCls, plusCls, tabListCls);
        gHiding = YES;

        _TtC6Window14PlatformWindow *gone = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                           styleMask:NSWindowStyleMaskTitled
                                                                                             backing:NSBackingStoreBuffered defer:NO];
        gone.identifier = @"window-gone";
        gWindows = @[ gone ];
        DPFakeTab *goneKeep = DPTab(@"gone-keep", @"https://example.org"), *goneClosed = DPTab(@"gone-closed", @""), *goneNew = DPTab(@"gone-new", @"");
        DPFakeScriptWindow *goneScript = [DPFakeScriptWindow new];
        goneScript.windowId = @"window-gone";
        goneScript.front = DPSpace(@[ goneKeep, goneClosed ]);
        goneScript.appleScriptProfiles = @[ goneScript.front ];
        goneScript.activeTab = goneClosed;
        gDelegate.appleScriptWindows = @[ goneScript ];
        DPNoteActiveTab(gone, goneScript, NULL);
        [goneScript.front.appleScriptTabs removeObject:goneClosed];
        [goneScript.front.appleScriptTabs addObject:goneNew];
        NSView *gonePage = [[ntpCls alloc] initWithFrame:gone.contentView.bounds];
        [gonePage addSubview:[[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)]];
        [gone.contentView addSubview:gonePage];
        CHECK(DPGet(gone, &DPOverlayKey) == nil && !gonePage.hidden && DPGet(gonePage, &DPOwnBarKey),
              "a tab Dia still names active after closing by any route leaves the survivor's own page, not a bar for the closed tab");
        goneScript.activeTab = goneNew;
        DPNoteActiveTab(gone, goneScript, NULL);
        CHECK(![DPSeenTabs(gone) containsObject:@"gone-closed"] && [DPSeenTabs(gone) containsObject:@"gone-keep"] && ![DPKeptTabs(gone) containsObject:@"gone-closed"],
              "a closed tab leaves the seen and kept sets, and only its own window's");
        [gonePage removeFromSuperview];
        NSMenuItem *closeOthers = [[NSMenuItem alloc] initWithTitle:@"Close Other Tabs" action:nil keyEquivalent:@""];
        gKeyWindow = littleDia;
        gMainWindow = gone;
        [NSNotificationCenter.defaultCenter postNotificationName:NSMenuWillSendActionNotification object:nil userInfo:@{ @"MenuItem" : closeOthers }];
        CHECK(DPGet(gone, &DPClosedAtKey) != nil && DPGet(littleDia, &DPClosedAtKey) == nil && fabs([DPGet(gone, &DPClosedAtKey) doubleValue] - NSProcessInfo.processInfo.systemUptime) < 5,
              "a close from the menu stamps the browser window it acts on, not whichever window is key");
        gKeyWindow = gMainWindow = nil;
        DPSet(gone, &DPClosedAtKey, nil);

        DPFakeTab *noID = DPTab(nil, @""), *emptyID = DPTab(@"", @"");
        DPFakeScriptWindow *idsScript = [DPFakeScriptWindow new];
        idsScript.windowId = @"window-ids";
        idsScript.front = DPSpace(@[ noID, emptyID ]);
        idsScript.activeTab = emptyID;
        gDelegate.appleScriptWindows = @[ idsScript ];
        gone.identifier = @"window-ids";
        BOOL emptySeen = YES;
        CHECK(!DPNoteActiveTab(gone, idsScript, &emptySeen) && !emptySeen, "tabs whose ID Dia hasn't given yet are not one tab already seen");

        DPFakeTab *lateOther = DPTab(@"late-other", @"https://example.org"), *lateTab = DPTab(nil, @"");
        DPFakeScriptWindow *lateScript = [DPFakeScriptWindow new];
        _TtC6Window14PlatformWindow *late = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                           styleMask:NSWindowStyleMaskTitled
                                                                                             backing:NSBackingStoreBuffered defer:NO];
        late.identifier = @"window-late";
        gWindows = @[ late ];
        lateScript.windowId = @"window-late";
        lateScript.front = DPSpace(@[ lateOther, lateTab ]);
        lateScript.appleScriptProfiles = @[ lateScript.front ];
        lateScript.activeTab = lateTab;
        gDelegate.appleScriptWindows = @[ lateScript ];
        NSView *latePage = [[ntpCls alloc] initWithFrame:late.contentView.bounds];
        [latePage addSubview:[[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)]];
        [gHiddenRowIDs removeAllObjects];
        gStandIn = nil;
        [late.contentView addSubview:latePage];
        DPCommandBarOverlay *lateBar = DPGet(late, &DPOverlayKey);
        CHECK(lateBar != nil, "the bar opens over a tab Dia hasn't named yet");
        lateTab.tabId = @"launch-late";
        DPSpin(0.4);
        CHECK([gHiddenRowIDs containsObject:@"launch-late"] && [gStandIn isEqual:@"launch-late"],
              "a launch tab named after its page mounts still hides its row and stands the New Tab button in for it");
        DPDismiss(lateBar, NO);
        [latePage removeFromSuperview];
        gone.identifier = @"window-gone";

        _TtC6Window14PlatformWindow *grouping = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                                styleMask:NSWindowStyleMaskTitled
                                                                                                  backing:NSBackingStoreBuffered defer:NO];
        grouping.identifier = @"window-grouping";
        gWindows = @[ grouping ];
        gKeyWindow = grouping;
        DPFakeTab *groupFront = DPTab(@"group-front", @"https://example.org"), *groupTab = DPTab(@"group-tab", @"");
        DPFakeScriptWindow *groupScript = [DPFakeScriptWindow new];
        groupScript.windowId = @"window-grouping";
        groupScript.front = DPSpace(@[ groupFront, groupTab ]);
        groupScript.appleScriptProfiles = @[ groupScript.front ];
        groupScript.activeTab = groupFront;
        gDelegate.appleScriptWindows = @[ groupScript ];
        DPNoteActiveTab(grouping, groupScript, NULL);
        NSMenuItem *newGroup = [[NSMenuItem alloc] initWithTitle:@"New Group" action:nil keyEquivalent:@""];
        [NSNotificationCenter.defaultCenter postNotificationName:NSMenuWillSendActionNotification object:nil userInfo:@{ @"MenuItem" : newGroup }];
        groupScript.activeTab = groupTab;
        NSView *groupPage = [[ntpCls alloc] initWithFrame:grouping.contentView.bounds];
        [groupPage addSubview:[[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 400, 60)]];
        [grouping.contentView addSubview:groupPage];
        CHECK(DPGet(grouping, &DPOverlayKey) == nil && !groupPage.hidden && DPGet(groupPage, &DPOwnBarKey),
              "New Group's new tab keeps Dia's page so the group's name field keeps the keyboard");
        [groupPage removeFromSuperview];
        DPFakeTab *groupBarTab = DPTab(@"group-bar", @"");
        [groupScript.front.appleScriptTabs addObject:groupBarTab];
        DPCommandBarOverlay *groupBar = DPBarFor(grouping, groupBarTab, groupTab);
        NSView *backPage = [[ntpCls alloc] initWithFrame:grouping.contentView.bounds];
        [grouping.contentView addSubview:backPage];
        CHECK(DPGet(grouping, &DPOverlayKey) == groupBar && !groupBarTab.closed && DPGet(backPage, &DPOwnBarKey),
              "⌘T from the group's empty tab keeps the bar when it switches back to that tab's own page");
        [backPage removeFromSuperview];
        [groupBar.watch invalidate];
        DPDismiss(groupBar, NO);
        gKeyWindow = nil;
        gHiding = NO;

        NSWindow *addressBarHost;
        gChoice = @"window";
        NSView *barHost = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
        DPCommandBarOverlay *newTabBar = [[DPCommandBarOverlay alloc] initWithFrame:barHost.bounds];
        newTabBar.host = browser;
        addressBarHost = browser;
        NSView *newTabPage = [[NSView alloc] initWithFrame:NSZeroRect];
        newTabBar.page = newTabPage;
        NSView *newTabPanel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 60)], *newTabRoot = [[barCls alloc] initWithFrame:NSMakeRect(0, 0, 500, 60)];
        [newTabPanel addSubview:newTabRoot];
        [newTabBar addSubview:newTabPanel];
        newTabBar.panel = newTabPanel;
        [barHost addSubview:newTabBar];
        CGFloat newTabTop = NSMinY([newTabBar frameForPanelSize:NSMakeSize(500, 60)]);
        DPCommandBarOverlay *addressBar = [[DPCommandBarOverlay alloc] initWithFrame:barHost.bounds];
        addressBar.host = addressBarHost;
        addressBar.page = popover;
        NSView *addressPanel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 84)];
        [addressBar addSubview:addressPanel];
        addressBar.panel = addressPanel;
        [barHost addSubview:addressBar];
        CHECK(NSMinY([addressBar frameForPanelSize:NSMakeSize(500, 84)]) == newTabTop, "⌘L's bar opens with its top where ⌘T's was");
        [addressBar removeFromSuperview];
        gHiding = NO;
        for (NSString *position in @[ @"macos", @"window", @"page" ])
            for (NSNumber *panelFirst in @[ @YES, @NO ]) {
                gChoice = position;
                NSView *openPage, *openPanel;
                DPCommandBarOverlay *opened = DPOpenBar(ntpCls, [NSString stringWithFormat:@"window-open-%@-%@", position, panelFirst], panelFirst.boolValue, &openPage, &openPanel);
                NSString *what = [NSString stringWithFormat:@"the bar (%@, %@ first) opens at its anchor on its first frame", position, panelFirst.boolValue ? @"panel" : @"page"];
                CHECK(opened && openPanel.superview == opened && NSEqualRects(openPanel.frame, [opened frameForPanelSize:openPanel.frame.size]) && ![openPanel.layer animationForKey:@"slide"],
                      what.UTF8String);
                [opened.watch invalidate];
                DPDismiss(opened, NO);
                [openPage removeFromSuperview];
            }
        gChoice = @"window";

        NSView *lonePage, *lonePanel;
        DPCommandBarOverlay *loneBar = DPOpenBar(ntpCls, @"window-lone", YES, &lonePage, &lonePanel);
        NSTextView *loneText = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 20)];
        [lonePage addSubview:loneText];
        [loneBar.host makeFirstResponder:loneText];
        NSWindow *loneWindow = loneBar.host;
        loneBar.returnTab = nil;
        [loneBar.watch invalidate];
        DPCancelCommandBar(loneBar);
        NSResponder *loneFocus = loneWindow.firstResponder;
        CHECK(lonePage.hidden && lonePanel.superview && [lonePanel isDescendantOf:lonePage], "cancelling a bar with nowhere to go leaves its tab blank");
        CHECK(!([loneFocus isKindOfClass:NSView.class] && [(NSView *)loneFocus isDescendantOf:lonePage]),
              "a blank tab never keeps typing in its hidden bar");
        CHECK(![loneWindow makeFirstResponder:loneText] && loneWindow.firstResponder != loneText, "Dia can't hand a blank tab's hidden bar the keyboard again");
        NSTextView *elsewhereText = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 20)];
        [loneWindow.contentView addSubview:elsewhereText];
        CHECK([loneWindow makeFirstResponder:elsewhereText] && loneWindow.firstResponder == elsewhereText, "views outside a blank tab still take the keyboard");
        [elsewhereText removeFromSuperview];
        [lonePage removeFromSuperview];

        // #619: each window keeps its own bar height, so one window's new tab bar never places another window's Cmd+L popover.
        DPCommandBarOverlay *newTabBarA = [[DPCommandBarOverlay alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
        newTabBarA.host = browser;
        NSView *newTabPageA = [[ntpCls alloc] initWithFrame:NSZeroRect];
        newTabBarA.page = newTabPageA;
        NSView *panelA = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 60)];
        [panelA addSubview:[[barCls alloc] initWithFrame:NSMakeRect(0, 0, 500, 60)]];
        newTabBarA.panel = panelA;
        CGFloat topA = NSMinY([newTabBarA frameForPanelSize:NSMakeSize(500, 60)]);
        DPCommandBarOverlay *popoverBarB = [[DPCommandBarOverlay alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
        popoverBarB.host = browserB;
        popoverBarB.page = popover;
        NSView *panelB = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 84)];
        popoverBarB.panel = panelB;
        CGFloat topB = NSMinY([popoverBarB frameForPanelSize:NSMakeSize(500, 84)]);
        CHECK(topA == round(NSMidY(newTabBarA.bounds) - 30), "the new tab bar places its top from its own one line height");
        CHECK(topB == round(NSMidY(popoverBarB.bounds) - 42),
              "a window without a bar of its own places Cmd+L from its own height, not another window's");

        for (NSString *position in @[ @"macos", @"window", @"page" ])
            for (NSNumber *compact in @[ @NO, @YES ])
                DPCheckFirstCommandL(popover.class, barCls, suggestionsCls, toolbarCls, position, compact.boolValue);
        gChoice = @"window";

        // #618: mounting a content pane with the bar off must not walk Dia's scripting bridge.
        NSView *offPane = [[paneCls alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        [browser.contentView addSubview:offPane];
        DPCommandBar.on = NO;
        gScriptReads = 0;
        DPContentPane_viewDidMoveToWindow(offPane, @selector(viewDidMoveToWindow));
        DPNewTabPage_viewDidMoveToWindow([[ntpCls alloc] initWithFrame:NSZeroRect], @selector(viewDidMoveToWindow));
        CHECK(gScriptReads == 0, "mounting content panes with Command Bar off never reads Dia's scripting bridge");
        DPCommandBar.on = YES;
        gScriptReads = 0;
        DPContentPane_viewDidMoveToWindow(offPane, @selector(viewDidMoveToWindow));
        CHECK(gScriptReads > 0, "and with the bar on it still notes the tab it mounted for");
        [offPane removeFromSuperview];

        // #619: dragging a shade slider refreshes the shade it made instead of building a new one per tick.
        NSUserDefaults *tuning = [[NSUserDefaults alloc] initWithSuiteName:@"com.diapatches"];
        DPCommandBar.on = YES;
        DPCommandBarBlur.on = YES;
        DPCommandBarDarken.on = YES;
        DPCommandBarShadow.on = YES;
        DPCommandBarOverlay *shadeBar = [[DPCommandBarOverlay alloc] initWithFrame:NSMakeRect(0, 0, 600, 400)];
        shadeBar.host = browser;
        shadeBar.returnTab = DPTab(@"shade-back", @"https://example.org");
        NSView *shadePanel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 60)];
        shadeBar.panel = shadePanel;
        DPShowShade(shadeBar);
        NSView *firstShade = shadeBar.shade, *firstBlur = shadeBar.windowBlur;
        NSShadow *firstShadow = shadeBar.panel.shadow;
        for (int i = 0; i < 100; i++) {
            [tuning setDouble:i / 100.0 forKey:@"commandBarDarkness"];
            [tuning setDouble:10 + i / 100.0 forKey:@"commandBarBlurRadius"];
            DPShowShade(shadeBar);
        }
        CHECK(firstShade != nil && shadeBar.shade == firstShade && shadeBar.windowBlur == firstBlur,
              "100 slider ticks keep the same shade and blur views");
        CHECK(firstShadow != nil && [shadeBar.panel.shadow.shadowColor isEqual:firstShadow.shadowColor],
              "refreshing the shade leaves the panel's shadow as it was");
        DPCommandBarBlur.on = NO;
        DPCommandBarDarken.on = NO;
        DPShowShade(shadeBar);
        CHECK(!shadeBar.shade && !shadeBar.windowBlur && shadeBar.panel.shadow,
              "shadow without blur or dimming does not add a transparent page layer");
        [tuning removeObjectForKey:@"commandBarDarkness"];
        [tuning removeObjectForKey:@"commandBarBlurRadius"];
        DPCommandBarBlur.on = YES;
        DPCommandBarDarken.on = YES;

        setenv("DIATWEAKS_DOMAIN", "com.diapatches.lifecycle-domain", 1);
        NSUserDefaults *scratch = [[NSUserDefaults alloc] initWithSuiteName:@"com.diapatches.lifecycle-domain"];
        [scratch setDouble:0.5 forKey:@"commandBarHeight"];
        CHECK(DPTuned(DPHeightKey) == 0.5, "the bar's saved tuning follows DIATWEAKS_DOMAIN");
        [scratch removePersistentDomainForName:@"com.diapatches.lifecycle-domain"];
        unsetenv("DIATWEAKS_DOMAIN");

        NSScrollView *fieldScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 10, 200, 23)];
        NSTextView *field = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 200, 23)];
        field.font = [NSFont systemFontOfSize:16];
        field.verticallyResizable = YES;
        fieldScroll.documentView = field;
        [newTabRoot addSubview:fieldScroll];
        newTabPanel.frame = [newTabBar frameForPanelSize:newTabPanel.frame.size];
        newTabBar.keyMonitor = DPWatchKeys(newTabBar);
        [field insertText:@"a query long enough to wrap onto a second line in the floating bar" replacementRange:NSMakeRange(0, 0)];
        CHECK(NSHeight(newTabPanel.frame) == 60 + 23 && NSMinY(newTabPanel.frame) == newTabTop, "the bar grows a line downward once its text wraps");
        [field insertText:@"short" replacementRange:NSMakeRange(0, field.string.length)];
        CHECK(NSHeight(newTabPanel.frame) == 60 && NSMinY(newTabPanel.frame) == newTabTop, "the bar shrinks back to one line");
        DPStopWatching(newTabBar);
        CHECK(newTabBar.textWatch == nil, "closing the bar stops watching its text");
        CFAbsoluteTime textStart = CFAbsoluteTimeGetCurrent();
        for (int i = 0; i < 20000; i++) { @autoreleasepool { DPBarText(newTabBar); } }
        printf("bar_text_us=%.3f\n", (CFAbsoluteTimeGetCurrent() - textStart) * 1e6 / 20000);

        Class logoCls = objc_allocateClassPair(NSView.class, "_TtC10NewTabPage8LogoView", 0);
        objc_registerClassPair(logoCls);
        NSView *logoPage = [[ntpCls alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)], *logo = [[logoCls alloc] initWithFrame:NSMakeRect(0, 0, 40, 40)];
        [logoPage addSubview:logo];
        CHECK(DPHideNewTabLogo.hides(logo) && !DPHideNewTabLogo.hides([[logoCls alloc] initWithFrame:NSZeroRect]) && !DPHideNewTabLogo.hides(logoPage),
              "#598: Hide New Tab Logo matches Dia 1.58's logo view, only on a new tab page");
        CHECK(!strcmp(DPHideNewTabLogo.classes[0], DPDiaNewTabPage) && !DPHideNewTabLogo.classes[1],
              "Hide New Tab Logo stays available without the older logo classes");

        Class settingsCls = objc_allocateClassPair(NSViewController.class, DPDiaSettingsController, 0);
        objc_registerClassPair(settingsCls);
        DPKeepWindowsActive.install();
        NSWindow *settings = [[NSWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 300, 200) styleMask:NSWindowStyleMaskTitled
                                                           backing:NSBackingStoreBuffered defer:NO];
        NSViewController *settingsController = [settingsCls new];
        settingsController.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        settings.contentViewController = settingsController;
        NSWindow *behind = [[NSWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 300, 200) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        DPKeepWindowsActive.on = YES;
        CHECK(behind._hasActiveAppearance && behind.hasKeyAppearance, "Keep Windows Active keeps a browser window looking active");
        CHECK(settings._hasActiveAppearance == DPAppKitAnswer(settings, @selector(_hasActiveAppearance)) && settings.hasKeyAppearance == DPAppKitAnswer(settings, @selector(hasKeyAppearance)),
              "the Settings window itself isn't kept looking active");
        DPKeepWindowsActive.on = NO;
        CHECK(behind._hasActiveAppearance == DPAppKitAnswer(behind, @selector(_hasActiveAppearance)), "Keep Windows Active off leaves AppKit's answer");

        DPCommandBar.on = YES;
        gHiding = YES;
        _TtC6Window14PlatformWindow *clicks = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                              styleMask:NSWindowStyleMaskTitled
                                                                                                backing:NSBackingStoreBuffered defer:NO];
        clicks.identifier = @"window-clicks";
        gWindows = @[ clicks ];
        NSView *strip = [[stripCls alloc] initWithFrame:NSMakeRect(0, 0, 600, 40)], *plus = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 28, 28)];
        [strip addSubview:plus];
        [clicks.contentView addSubview:strip];
        gShowSpare = YES;
        gHolds = 0;
        DPPlusButton_mouseDown(plus, @selector(mouseDown:), nil);
        DPTabList_backgroundDoubleClick(strip, @selector(handleBackgroundDoubleClick:), nil);
        DPNewTabButton_mouseDown(plus, @selector(mouseDown:), nil);
        CHECK(gHolds == 3, "a New Tab click the bar takes itself still holds Auto PiP");
        gShowSpare = NO;
        [strip removeFromSuperview];
        gHidingATab = YES;
        gRelayouts = 0;
        NSView *tabList = [[tabListCls alloc] initWithFrame:NSMakeRect(0, 0, 200, 300)];
        [clicks.contentView addSubview:tabList];
        CHECK(gRelayouts > 0, "a sidebar mounting while a tab is hidden lays out again to park its row");
        gHidingATab = NO;
        [tabList removeFromSuperview];

        [fileMenu addItemWithTitle:@"Close Tab" action:@selector(closeTab:) keyEquivalent:@"w"];
        NSEvent *chord = DPTyped(clicks, @"x", NSEventModifierFlagCommand);
        DPCommandBarKey(chord);
        gMenuWalks = 0;
        for (int i = 0; i < 50; i++) DPCommandBarKey(chord);
        CHECK(gMenuWalks == 0, "⌘-chords match Dia's menu items without walking the whole menu each key press");
        CHECK(DPGet(clicks, &DPClosedAtKey) == nil, "only Close Tab's own chord stamps a close");
        DPCommandBarKey(DPKey(clicks, @"w", 13));
        CHECK(DPGet(clicks, &DPClosedAtKey) != nil && fabs([DPGet(clicks, &DPClosedAtKey) doubleValue] - NSProcessInfo.processInfo.systemUptime) < 5,
              "Close Tab's chord stamps a close on the clock the other stamps use");
        DPSet(clicks, &DPClosedAtKey, nil);
        gShowSpare = YES;
        NSEvent *russianT = DPKey(clicks, @"е", 17);
        CHECK(!DPCommandBarKey(russianT) && !DPCommandBarKey(DPKey(clicks, @"τ", 17)),
              "Russian and Greek Command-T use the prepared bar");
        gShowSpare = NO;
        CHECK(!DPIsShortcut(DPKey(clicks, @"е", 14), @"New Tab") && !DPIsShortcut(DPKey(clicks, @"x", 17), @"New Tab"),
              "a different physical key or ASCII letter stays with Dia");
        CHECK(!DPIsShortcut(DPKey(clicks, @"", 17), @"New Tab"), "ignore keys without text");
        NSMenuItem *replaced = [fileMenu itemWithTitle:@"New Tab"];
        [fileMenu removeItem:replaced];
        [fileMenu addItemWithTitle:@"New Tab" action:@selector(newTab:) keyEquivalent:@"y"];
        CHECK(DPIsShortcut(DPKey(clicks, @"y", 16), @"New Tab") && !DPIsShortcut(DPKey(clicks, @"t", 17), @"New Tab"),
              "a menu item Dia replaces is looked up again");
        CHECK(!DPIsShortcut(DPKey(clicks, @"е", 17), @"New Tab") && DPIsShortcut(DPKey(clicks, @"н", 16), @"New Tab"),
              "the physical key follows a remapped New Tab shortcut");
        [fileMenu itemWithTitle:@"New Tab"].keyEquivalent = @"t";

        DPCommandBar.on = NO;
        DPApplyCommandBar(&DPCommandBar);
        CHECK(DPKeyMonitor == nil && DPCommandBarKey(russianT) == russianT, "with the bar off Command-T stays with Dia");
        DPCommandBar.on = YES;
        DPApplyCommandBar(&DPCommandBar);
        id monitor = DPKeyMonitor;
        DPApplyCommandBar(&DPCommandBarBlur);
        CHECK(monitor && DPKeyMonitor == monitor, "turning the bar on watches keys once");
        DPCommandBar.on = NO;
        DPApplyCommandBar(&DPCommandBar);
        CHECK(DPKeyMonitor == nil, "turning the bar off removes its key monitor");
        gHiding = NO;

        // #685: Dia 1.60+ Chat submits from the lifted command bar without clearing text or setting tab.URL.
        Class buttonCls = objc_allocateClassPair(NSView.class, DPDiaCommandBarButton, 0);
        objc_registerClassPair(buttonCls);
        Class chevronCls = objc_allocateClassPair(NSView.class, "_TtC5ARCUI15HoverableButton", 0);
        objc_registerClassPair(chevronCls);

        DPCommandBar.on = YES;
        gChoice = @"window";
        void (^sendToBar)(DPCommandBarOverlay *, NSEvent *) = ^(DPCommandBarOverlay *bar, NSEvent *event) {
            NSEvent *(^handler)(NSEvent *) = [gMonitorHandlers objectForKey:bar.keyMonitor];
            CHECK(handler != nil, "lifted bar installs a key and click monitor");
            if (handler) handler(event);
        };
        NSEvent *(^pressReturn)(NSWindow *) = ^NSEvent *(NSWindow *win) {
            return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:1
                                windowNumber:win.windowNumber context:nil characters:@"\r" charactersIgnoringModifiers:@"\r"
                                   isARepeat:NO keyCode:36];
        };
        NSEvent *(^clickView)(NSWindow *, NSView *) = ^NSEvent *(NSWindow *win, NSView *target) {
            NSPoint pt = [target convertPoint:NSMakePoint(NSMidX(target.bounds), NSMidY(target.bounds)) toView:nil];
            return [NSEvent mouseEventWithType:NSEventTypeLeftMouseUp location:pt modifierFlags:0 timestamp:1
                                  windowNumber:win.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
        };

        void (^checkChatMode)(NSString *, void (^)(DPFakeCommandBarController *, DPFakeNewTabPageController *)) =
            ^(NSString *label, void (^mutate)(DPFakeCommandBarController *, DPFakeNewTabPageController *)) {
                _TtC6Window14PlatformWindow *win = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                                  styleMask:NSWindowStyleMaskTitled
                                                                                                    backing:NSBackingStoreBuffered defer:NO];
                win.identifier = [@"window-chat-" stringByAppendingString:label];
                gWindows = @[ win ];
                DPFakeTab *returnTab = DPTab([win.identifier stringByAppendingString:@"-return"], @"https://example.com");
                DPFakeTab *openedTab = DPTab([win.identifier stringByAppendingString:@"-opened"], nil);
                DPFakeScriptWindow *chatScript = [DPFakeScriptWindow new];
                chatScript.windowId = win.identifier;
                chatScript.front = DPSpace(@[ returnTab, openedTab ]);
                chatScript.appleScriptProfiles = @[ chatScript.front ];
                chatScript.activeTab = returnTab;
                returnTab.onFocus = ^(DPFakeTab *tab) { chatScript.activeTab = tab; };
                openedTab.onFocus = ^(DPFakeTab *tab) { chatScript.activeTab = tab; };
                gDelegate.appleScriptWindows = @[ chatScript ];
                DPNoteActiveTab(win, chatScript, NULL);

                chatScript.activeTab = openedTab;
                DPFakeNewTabPageViewModel *ntpVM = [DPFakeNewTabPageViewModel new];
                DPFakeNewTabPageController *ntpc = [DPFakeNewTabPageController new];
                ntpc->viewModel = ntpVM;
                DPFakeCommandBarController *cbc = [DPFakeCommandBarController new];
                cbc->delegate = ntpc;
                cbc->supertabSessionID[0] = 0x1111111111111111ULL;
                cbc->supertabSessionID[1] = 0x2222222222222222ULL;
                DPFakeCommandBarViewModel *cbVM = [DPFakeCommandBarViewModel new];
                cbVM->delegate = cbc;

                NSView *chatPage = [[ntpCls alloc] initWithFrame:win.contentView.bounds];
                NSView *home = [[NSView alloc] initWithFrame:chatPage.bounds];
                NSView *chatPanel = [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 500, 60)];
                DPFakeCommandBarView *cbView = [[barCls alloc] initWithFrame:chatPanel.bounds];
                cbView->viewModel = cbVM;
                NSTextView *chatText = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 23)];
                [cbView addSubview:chatText];
                [chatPanel addSubview:cbView];
                [home addSubview:chatPanel];
                [chatPage addSubview:home];
                [win.contentView addSubview:chatPage];
                DPSpin(0.05);

                const uint64_t nonePending[2] = { 0x0000004000000800ULL, 0ULL };
                DPCommandBarOverlay *lifted = DPGet(win, &DPOverlayKey);
                CHECK(lifted && lifted.openedTab == openedTab && lifted.returnTab == returnTab && chatScript.activeTab == returnTab
                          && [lifted.startPending isEqualToData:[NSData dataWithBytes:nonePending length:sizeof(nonePending)]],
                      [@"bar lifts over returnTab and records initial chat state: " stringByAppendingString:label].UTF8String);
                if (!lifted) return [chatPage removeFromSuperview];

                chatText.string = @"explain quantum computing";
                sendToBar(lifted, pressReturn(win));
                mutate(cbc, ntpc);
                DPWatchNewTab(lifted, nil);
                CHECK(!lifted.host && DPGet(win, &DPOverlayKey) == nil && chatPanel.superview == home && !openedTab.closed
                          && openedTab.URL == nil && [chatText.string isEqualToString:@"explain quantum computing"]
                          && chatScript.activeTab == openedTab,
                      [@"chat submit dismisses overlay, restores panel, keeps and focuses openedTab: " stringByAppendingString:label].UTF8String);
                [chatPage removeFromSuperview];
            };

        // 1. Supertab Chat submit (supertabSessionID changes while URL stays nil and text stays non-empty).
        checkChatMode(@"supertab", ^(DPFakeCommandBarController *cbc, DPFakeNewTabPageController *ntpc) {
            cbc->supertabSessionID[0] = 0x9999999999999999ULL;
        });

        // 1b. Supertab Chat submit after NewTabPageController has already deallocated (weak delegate zeroes cleanly).
        {
            _TtC6Window14PlatformWindow *win = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                              styleMask:NSWindowStyleMaskTitled
                                                                                                backing:NSBackingStoreBuffered defer:NO];
            win.identifier = @"window-chat-supertab-dealloc";
            gWindows = @[ win ];
            DPFakeTab *returnTab = DPTab(@"dealloc-return", @"https://example.com");
            DPFakeTab *openedTab = DPTab(@"dealloc-opened", nil);
            DPFakeScriptWindow *chatScript = [DPFakeScriptWindow new];
            chatScript.windowId = win.identifier;
            chatScript.front = DPSpace(@[ returnTab, openedTab ]);
            chatScript.appleScriptProfiles = @[ chatScript.front ];
            chatScript.activeTab = returnTab;
            returnTab.onFocus = ^(DPFakeTab *tab) { chatScript.activeTab = tab; };
            openedTab.onFocus = ^(DPFakeTab *tab) { chatScript.activeTab = tab; };
            gDelegate.appleScriptWindows = @[ chatScript ];
            DPNoteActiveTab(win, chatScript, NULL);
            chatScript.activeTab = openedTab;

            DPFakeCommandBarController *cbc = [DPFakeCommandBarController new];
            cbc->supertabSessionID[0] = 0xaaaaULL;
            DPFakeCommandBarViewModel *cbVM = [DPFakeCommandBarViewModel new];
            cbVM->delegate = cbc;
            NSView *chatPage = [[ntpCls alloc] initWithFrame:win.contentView.bounds];
            NSView *home = [[NSView alloc] initWithFrame:chatPage.bounds];
            NSView *chatPanel = [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 500, 60)];
            DPFakeCommandBarView *cbView = [[barCls alloc] initWithFrame:chatPanel.bounds];
            cbView->viewModel = cbVM;
            NSTextView *chatText = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 300, 23)];
            [cbView addSubview:chatText];
            [chatPanel addSubview:cbView];
            [home addSubview:chatPanel];
            [chatPage addSubview:home];
            @autoreleasepool {
                DPFakeNewTabPageController *ephemeral = [DPFakeNewTabPageController new];
                cbc->delegate = ephemeral;
                [win.contentView addSubview:chatPage];
                DPSpin(0.05);
            }
            DPCommandBarOverlay *lifted = DPGet(win, &DPOverlayKey);
            CHECK(lifted && cbc->delegate == nil, "weak NewTabPageController delegate zeroes on dealloc");
            chatText.string = @"explain quantum computing";
            cbc->supertabSessionID[0] = 0xbbbbULL;
            DPWatchNewTab(lifted, nil);
            CHECK(!lifted.host && chatPanel.superview == home && !openedTab.closed && chatScript.activeTab == openedTab,
                  "supertabSessionID change still hands off when NewTabPageController has deallocated");
            [chatPage removeFromSuperview];
        }

        // 2. Clia onboarding Chat submit (pendingCliaCommandBarResult transitions from .none extra inhabitant to .some, or cliaOnboardingViewModel non-nil).
        checkChatMode(@"clia-pending", ^(DPFakeCommandBarController *cbc, DPFakeNewTabPageController *ntpc) {
            ntpc->pendingCliaCommandBarResult[0] = 0x1122334455667788ULL;
            ntpc->pendingCliaCommandBarResult[1] = 1ULL;
        });
        checkChatMode(@"clia-onboard-vm", ^(DPFakeCommandBarController *cbc, DPFakeNewTabPageController *ntpc) {
            ntpc->viewModel->cliaOnboardingViewModel = [NSObject new];
        });

        // 3. NewTabPageController.isTornDown == YES while URL == nil and text stays non-empty.
        checkChatMode(@"torn-down", ^(DPFakeCommandBarController *cbc, DPFakeNewTabPageController *ntpc) {
            ntpc->isTornDown = YES;
        });

        // 4 & 5. ResponseCommandGroupView / HoverableButton click submits, and @-mention Return keeps overlay open.
        {
            _TtC6Window14PlatformWindow *win = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                                              styleMask:NSWindowStyleMaskTitled
                                                                                                backing:NSBackingStoreBuffered defer:NO];
            win.identifier = @"window-chat-clicks-mention";
            gWindows = @[ win ];
            DPFakeTab *returnTab = DPTab(@"cm-return", @"https://example.com");
            DPFakeTab *openedTab = DPTab(@"cm-opened", nil);
            DPFakeScriptWindow *chatScript = [DPFakeScriptWindow new];
            chatScript.windowId = win.identifier;
            chatScript.front = DPSpace(@[ returnTab, openedTab ]);
            chatScript.appleScriptProfiles = @[ chatScript.front ];
            chatScript.activeTab = returnTab;
            returnTab.onFocus = ^(DPFakeTab *tab) { chatScript.activeTab = tab; };
            openedTab.onFocus = ^(DPFakeTab *tab) { chatScript.activeTab = tab; };
            gDelegate.appleScriptWindows = @[ chatScript ];
            DPNoteActiveTab(win, chatScript, NULL);
            chatScript.activeTab = openedTab;

            DPFakeNewTabPageViewModel *ntpVM = [DPFakeNewTabPageViewModel new];
            DPFakeNewTabPageController *ntpc = [DPFakeNewTabPageController new];
            ntpc->viewModel = ntpVM;
            DPFakeCommandBarController *cbc = [DPFakeCommandBarController new];
            cbc->delegate = ntpc;
            cbc->supertabSessionID[0] = 0x1234ULL;
            DPFakeCommandBarViewModel *cbVM = [DPFakeCommandBarViewModel new];
            cbVM->delegate = cbc;

            NSView *chatPage = [[ntpCls alloc] initWithFrame:win.contentView.bounds];
            NSView *chatPanel = [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 500, 100)];
            DPFakeCommandBarView *cbView = [[barCls alloc] initWithFrame:chatPanel.bounds];
            cbView->viewModel = cbVM;
            NSTextView *chatText = [[NSTextView alloc] initWithFrame:NSMakeRect(10, 56, 480, 24)];
            chatText.string = @"@Example what is this page about";
            [cbView addSubview:chatText];

            NSView *toolbar = [[toolbarCls alloc] initWithFrame:NSMakeRect(0, 0, 500, 48)];
            NSStackView *stack = [[NSStackView alloc] initWithFrame:toolbar.bounds];
            NSView *addContext = [[buttonCls alloc] initWithFrame:NSMakeRect(10, 8, 60, 32)];
            NSView *group = [[groupCls alloc] initWithFrame:NSMakeRect(80, 8, 220, 32)];
            NSView *fastButton = [[buttonCls alloc] initWithFrame:NSMakeRect(0, 0, 120, 32)];
            NSView *fastLabel = [[NSView alloc] initWithFrame:NSMakeRect(8, 6, 60, 20)];
            NSView *fastChevron = [[chevronCls alloc] initWithFrame:NSMakeRect(92, 6, 20, 20)];
            [fastButton addSubview:fastLabel];
            [fastButton addSubview:fastChevron];
            NSView *separator = [[NSView alloc] initWithFrame:NSMakeRect(130, 4, 20, 24)];
            [group addSubview:fastButton];
            [group addSubview:separator];
            NSView *goButton = [[buttonCls alloc] initWithFrame:NSMakeRect(320, 8, 80, 32)];
            NSView *goLabel = [[NSView alloc] initWithFrame:NSMakeRect(8, 6, 40, 20)];
            NSView *goChevron = [[chevronCls alloc] initWithFrame:NSMakeRect(54, 6, 20, 20)];
            [goButton addSubview:goLabel];
            [goButton addSubview:goChevron];
            for (NSView *item in @[ addContext, group, goButton ]) {
                [item.widthAnchor constraintEqualToConstant:NSWidth(item.frame)].active = YES;
                [item.heightAnchor constraintEqualToConstant:NSHeight(item.frame)].active = YES;
            }
            [stack addView:addContext inGravity:NSStackViewGravityLeading];
            [stack addView:group inGravity:NSStackViewGravityLeading];
            [stack addView:goButton inGravity:NSStackViewGravityTrailing];
            [toolbar addSubview:stack];
            [cbView addSubview:toolbar];
            [chatPanel addSubview:cbView];
            [chatPage addSubview:chatPanel];
            [win.contentView addSubview:chatPage];
            DPSpin(0.05);
            [chatPanel layoutSubtreeIfNeeded];

            DPCommandBarOverlay *lifted = DPGet(win, &DPOverlayKey);
            CHECK(lifted && !lifted.picked, "bar starts unpicked");
            if (lifted) {
                sendToBar(lifted, clickView(win, fastChevron));
                CHECK(!lifted.picked, "clicking HoverableButton chevron inside ResponseCommandGroupView ToolbarButton leaves picked NO");
                sendToBar(lifted, clickView(win, goChevron));
                CHECK(!lifted.picked, "clicking HoverableButton chevron inside Go button leaves picked NO");
                sendToBar(lifted, clickView(win, separator));
                CHECK(!lifted.picked, "clicking non-button separator inside ResponseCommandGroupView leaves picked NO");
                sendToBar(lifted, clickView(win, addContext));
                CHECK(!lifted.picked, "clicking a non-Go ToolbarButton outside ResponseCommandGroupView leaves picked NO");
                sendToBar(lifted, clickView(win, fastLabel));
                CHECK(lifted.picked, "clicking ToolbarButton inside ResponseCommandGroupView sets picked YES");
                lifted.picked = NO;
                sendToBar(lifted, clickView(win, goLabel));
                CHECK(lifted.picked, "clicking Go button outside its chevron sets picked YES");

                // 5. Selecting an @ mention with Return leaves URL nil, text non-empty, and chat state (including non-zero .none pendingCliaCommandBarResult) unchanged: bar stays open over returnTab.
                lifted.picked = NO;
                sendToBar(lifted, pressReturn(win));
                DPSpin(0.12);
                DPWatchNewTab(lifted, nil);
                CHECK(!DPChatStarted(lifted) && lifted.picked && lifted.host == win && DPGet(win, &DPOverlayKey) == lifted
                          && chatPanel.superview == lifted && !openedTab.closed && chatScript.activeTab == returnTab,
                      "Return on an @ mention with unchanged non-zero .none pendingCliaCommandBarResult keeps overlay open over returnTab");

                ntpc->pendingCliaCommandBarResult[0] = 0x1122334455667788ULL;
                ntpc->pendingCliaCommandBarResult[1] = 1ULL;
                CHECK(DPChatStarted(lifted), "changing pendingCliaCommandBarResult to .some triggers DPChatStarted");
                DPWatchNewTab(lifted, nil);
                CHECK(!lifted.host && DPGet(win, &DPOverlayKey) == nil && chatPanel.superview == chatPage
                          && !openedTab.closed && chatScript.activeTab == openedTab,
                      "changing pendingCliaCommandBarResult to .some dismisses overlay and focuses openedTab");
            }
            [chatPage removeFromSuperview];
        }
        DPCommandBar.on = NO;
        DPApplyCommandBar(&DPCommandBar);

        // Like Spotlight: over a full-screen window it's the screen's spot; a small window off to one side keeps it centred.
        NSRect screen = NSMakeRect(0, 0, 2560, 1415);
        NSPoint spot = DPSpotlightTopLeft(NSMakeRect(0, 0, 2560, 1440), screen, 600, 52, 0.3);
        CHECK(spot.x == 980 && fabs(spot.y - (1415 - (1415 - 52) * 0.3)) < 0.01, "Spotlight position over a full-screen window is the screen's");
        spot = DPSpotlightTopLeft(NSMakeRect(1700, 100, 800, 700), screen, 600, 52, 0.3);
        CHECK(spot.x == 1800 && fabs(spot.y - (800 - (700 - 52) * 0.3)) < 0.01, "Spotlight position stays centred over a small window to one side");
        spot = DPSpotlightTopLeft(NSMakeRect(2200, 300, 1000, 800), screen, 600, 52, 0.3);
        CHECK(spot.x == 2080, "Spotlight position centres over the part of a window that's on screen");
        spot = DPSpotlightTopLeft(NSMakeRect(3000, 300, 1000, 800), screen, 600, 52, 0.3);
        CHECK(spot.x == 3200, "Spotlight position falls back to the window when none of it is on this screen");

        [[[NSUserDefaults alloc] initWithSuiteName:@"com.diapatches"] removePersistentDomainForName:DPTestSuiteName()];
        if (failures) return 1;
        puts("PASS: CommandBar key-window guard, dealloc/window-close cleanup, and off-tweak teardown");
    }
    return 0;
}
