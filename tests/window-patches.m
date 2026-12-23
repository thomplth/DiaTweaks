#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import "StdPatch/StdPatch.h"
#import "StdPatch/Hide.h"
#import "Patches/EdgeToEdge/EdgeToEdge.h"
#import "Patches/WindowControlsInSidebar/CornerGap.h"
#import "Patches/CompactCommandBar/CompactCommandBar.h"
#import "Patches/CommandBar/HideTab.h"
#import "runloop.h"

@interface DPFakeDefaults : NSObject
@property (strong) NSMutableDictionary<NSString *, id> *store;
@end
@implementation DPFakeDefaults
- (instancetype)init {
    if ((self = [super init])) _store = [NSMutableDictionary dictionary];
    return self;
}
- (id)objectForKey:(NSString *)key { return self.store[key]; }
- (BOOL)boolForKey:(NSString *)key { return [self.store[key] boolValue]; }
- (void)setBool:(BOOL)v forKey:(NSString *)key { self.store[key] = @(v); }
- (void)setDouble:(double)v forKey:(NSString *)key { self.store[key] = @(v); }
- (void)setObject:(id)v forKey:(NSString *)key {
    if (v) self.store[key] = v;
    else [self.store removeObjectForKey:key];
}
- (void)removeObjectForKey:(NSString *)key { [self.store removeObjectForKey:key]; }
@end

static DPFakeDefaults *gFakeDefaults;
static id DPDefaults_initWithSuite(NSUserDefaults *self, SEL _cmd, NSString *name) {
    if ([name isEqualToString:@"com.diapatches"]) return gFakeDefaults;
    return DPCallOriginal(DPDefaults_initWithSuite, self, name);
}

extern DPPatch DPWindowCorners, DPWindowMaterial, DPTranslucentSidebar, DPPrivateWindowTheme, DPHideTrafficLights, DPWindowControlsInSidebar, DPHideSidebarButton;
extern DPPatch DPCompactCommandBar, DPCompactWithChat, DPHideCommandBarChat, DPTurnOffAI, DPHideSetupSuggestions, DPEdgeToEdge;

static int gRoundCornerControlsCalls, gEdgeRelayoutCalls, gWindowDragCalls;
static BOOL gIsPrivate, gHiding = YES;
static CGFloat gHiddenSuggestionsHeight;
static NSString *gMaterialChoice = @"material.7";

static void DPStubEdgeRelayout(void) { gEdgeRelayoutCalls++; }
DPPatch DPEdgeToEdge = { .on = NO, .relayout = DPStubEdgeRelayout };
DPPatch DPTranslucentSidebar = { .on = NO };
DPPatch DPCompactWithChat = { .on = NO };
DPPatch DPHideCommandBarChat = { .on = NO };
DPPatch DPTurnOffAI = { .on = NO };
DPPatch DPHideSetupSuggestions = { .on = NO };

BOOL DPTesting = YES;
void DPOnLaunch(void (^block)(void)) {}
NSString *DPChoice(DPPatch *patch) { return gMaterialChoice; }
void DPApplyHides(DPPatch *patch) {}
NSString *DPVerifyHides(DPPatch *patch) { return nil; }
void DPRoundCornerControls(NSView *container) { gRoundCornerControlsCalls++; }
NSString *DPVerifyWindowPageCorners(NSWindow *window) { return nil; }
CGPathRef DPReshapeCorners(CGPathRef path, CGFloat extent, CGFloat rightScale, CGFloat leftScale) { return path; }
CAAnimation *DPReshapeDiaAnimation(CALayer *layer, CAAnimation *animation) { return animation; }
CGPathRef DPReshapeSetPath(CALayer *layer, BOOL shadow, CGPathRef path) { return path; }
CGFloat DPHiddenSuggestionsHeight(NSView *suggestions) { return gHiddenSuggestionsHeight; }

BOOL DPHiding(void) { return gHiding; }
BOOL DPHidesTab(NSString *tabID) { return gHiding && [tabID isEqual:@"parked-1"]; }
BOOL DPHidingATab(NSWindow *window) { return NO; }
BOOL DPParkingAny(void) { return gHiding; }
void DPRefreshStandIns(void) {}
NSString *DPRowName(NSCollectionView *list, NSIndexPath *path) { return path.item == 0 ? @".tab(parked-1)" : @".tab(real-2)"; }
NSString *DPTabIn(NSString *rowName) { return [rowName containsString:@"parked-1"] ? @"parked-1" : @"real-2"; }

@interface DPFakeContextID : NSObject
@property BOOL incognito;
- (BOOL)isIncognito;
@end
@implementation DPFakeContextID
- (BOOL)isIncognito { return self.incognito; }
@end

@interface DPFakeContext : NSObject
@property (strong) DPFakeContextID *id;
@property (copy) NSString *userVisibleName;
@end
@implementation DPFakeContext
@end

@interface DPFakeBrowser : NSObject
@property (strong) DPFakeContext *context;
@end
@implementation DPFakeBrowser
@end

id DPBrowserOfWindow(NSWindow *window) { return DPGet(window, "browser"); }
id DPMsg(id object, SEL sel) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    return [object performSelector:sel];
#pragma clang diagnostic pop
}
BOOL DPMsgBool(id object, SEL sel) { return ((BOOL (*)(id, SEL))objc_msgSend)(object, sel); }

@interface _TtC6Window14PlatformWindow : NSWindow
@property (nonatomic) CGFloat fakeCornerRadius;
@property (nonatomic) BOOL fakeVisible;
@end
@implementation _TtC6Window14PlatformWindow
- (CGFloat)_cornerRadius { return self.fakeCornerRadius; }
- (void)_setCornerRadius:(CGFloat)r { self.fakeCornerRadius = r; }
- (void)_updateWindowCornerMask {}
- (BOOL)isVisible { return self.fakeVisible; }
- (void)performWindowDragWithEvent:(NSEvent *)event { gWindowDragCalls++; }
@end

@interface DPRadiuslessWindow : _TtC6Window14PlatformWindow
@property NSInteger setterCalls;
@end
@implementation DPRadiuslessWindow
- (BOOL)respondsToSelector:(SEL)sel { return sel != @selector(_setCornerRadius:) && [super respondsToSelector:sel]; }
- (void)_setCornerRadius:(CGFloat)r { self.setterCalls++; }
@end

// AppKit reads a radius under 1 as its 16 pt default, and on macOS 27.3 can report 0 for it or store 1 as 0.
@interface DPDefaultSentinelWindow : _TtC6Window14PlatformWindow
@property BOOL clampsSubOneToZero;
@end
@implementation DPDefaultSentinelWindow
- (void)_setCornerRadius:(CGFloat)r { self.fakeCornerRadius = (r <= 1 && self.clampsSubOneToZero) ? 0 : r; }
@end

@interface _TtC6Window24PlatformWindowThemeFrame : NSView
@end
@implementation _TtC6Window24PlatformWindowThemeFrame
@end

@interface _TtC15WindowTreatment31WindowBackgroundOverlayTintView : NSView
@end
@implementation _TtC15WindowTreatment31WindowBackgroundOverlayTintView
@end

@interface _TtC5ARCUI19BackgroundColorView : NSView
@end
@implementation _TtC5ARCUI19BackgroundColorView
@end

@interface _TtC5ARCUI12GradientView : NSView
@end
@implementation _TtC5ARCUI12GradientView
- (void)updateLayer {}
@end

@interface _TtC6Window28FloatingSidebarContainerView : NSView
@end
@implementation _TtC6Window28FloatingSidebarContainerView
@end

static int gSubviewReads;

@interface DPSpyFloatingSidebar : _TtC6Window28FloatingSidebarContainerView
@end
@implementation DPSpyFloatingSidebar
- (NSArray<NSView *> *)subviews { gSubviewReads++; return super.subviews; }
@end

@interface DPSpyThemeFrame : _TtC6Window24PlatformWindowThemeFrame
@end
@implementation DPSpyThemeFrame
- (NSArray<NSView *> *)subviews { gSubviewReads++; return super.subviews; }
@end

@interface _TtC15WindowTreatment24WindowBackgroundBaseView : NSView
@end
@implementation _TtC15WindowTreatment24WindowBackgroundBaseView
@end

@interface _TtGC5ARCUI25WindowFrameBackgroundViewC15WindowTreatment24WindowBackgroundBaseView_ : NSView
@end
@implementation _TtGC5ARCUI25WindowFrameBackgroundViewC15WindowTreatment24WindowBackgroundBaseView_
@end

@interface _TtC6Window20ContentContainerView : NSView
@end
@implementation _TtC6Window20ContentContainerView
@end

@interface _TtC13NavigationBar17NavigationBarView : NSView
@end
@implementation _TtC13NavigationBar17NavigationBarView
@end

@interface _TtC13NavigationBar16AssistantBarView : NSView
@end
@implementation _TtC13NavigationBar16AssistantBarView
@end

// Dia 1.61's closed-sidebar toolbar: Back at the corner's toggle + 5, from a width measured once with the lights.
@interface _TtC13NavigationBar27NavigationBarViewController : NSViewController
@property NSView *content, *back, *forward, *reload, *titleView, *chat;
@property CGFloat leading;
@property BOOL skipsUnchanged;  // Like a pass that only sets the frames that changed.
@end
@implementation _TtC13NavigationBar27NavigationBarViewController
- (void)place:(NSView *)view at:(NSRect)frame {
    if (!self.skipsUnchanged || !NSEqualRects(view.frame, frame)) view.frame = frame;
}
- (void)viewWillLayout {
    CGFloat width = NSWidth(self.content.bounds);
    if (!self.skipsUnchanged) {
        [self place:self.back at:NSMakeRect(self.leading, 6, 30, 30)];
        [self place:self.forward at:NSMakeRect(self.leading + 35, 6, 30, 30)];
        [self place:self.reload at:NSMakeRect(self.leading + 70, 6, 30, 30)];
        [self place:self.titleView at:NSMakeRect(self.leading + 105, 6, width - 82 - (self.leading + 105), 30)];
        [self place:self.chat at:NSMakeRect(width - 78, 7, 72, 28)];
    }
}
@end

@interface _TtC10TabSidebar17SidebarHeaderView : NSView
@end
@implementation _TtC10TabSidebar17SidebarHeaderView
@end

@interface _TtC5ARCUI21WindowStandardButtons : NSView
@end
@implementation _TtC5ARCUI21WindowStandardButtons
@end

@interface _TtC10TabSidebar17SidebarCornerView : NSView
@end
@implementation _TtC10TabSidebar17SidebarCornerView
@end

// Stands in for the Swift stored properties Dia's header keeps, which DPIvar finds by name.
@interface DPIvarSidebarHeader : _TtC10TabSidebar17SidebarHeaderView {
  @public
    BOOL shouldDisplayWindowControls, isLeadingControlsHidden;
}
@end
@implementation DPIvarSidebarHeader
@end

static BOOL gTabsAtTop;
BOOL DPTabsAtTop(NSWindow *window) { return gTabsAtTop; }

@interface _TtC10TabSidebar26SidebarContainerFooterView : NSView
@end
@implementation _TtC10TabSidebar26SidebarContainerFooterView
@end

@interface _TtCC8TabStrip31TabStripContainerViewControllerP33_466228EC43BE4F33691D8E9BB7BFDE208RootView : NSView
@end
@implementation _TtCC8TabStrip31TabStripContainerViewControllerP33_466228EC43BE4F33691D8E9BB7BFDE208RootView
@end

@interface _TtC15BoostCommandBar8RootView : NSView
@end
@implementation _TtC15BoostCommandBar8RootView
@end

@interface _TtC15BoostCommandBar18InputContainerView : NSView
@end
@implementation _TtC15BoostCommandBar18InputContainerView
@end

@interface _TtC15BoostCommandBar17TextContainerView : NSView
@end
@implementation _TtC15BoostCommandBar17TextContainerView
@end

@interface _TtC15BoostCommandBar15SuggestionsView : NSView
@property(nonatomic) CGFloat intrinsicHeight;
@end
@implementation _TtC15BoostCommandBar15SuggestionsView
- (NSSize)intrinsicContentSize { return self.intrinsicHeight >= 0 ? NSMakeSize(NSWidth(self.bounds), self.intrinsicHeight) : [super intrinsicContentSize]; }
@end

@interface _TtC15BoostCommandBar11ToolbarView : NSView
@end
@implementation _TtC15BoostCommandBar11ToolbarView
@end

static int gLabelReads;

@interface _TtC15BoostCommandBar13ToolbarButton : NSView
@end
@implementation _TtC15BoostCommandBar13ToolbarButton
- (NSString *)accessibilityLabel { gLabelReads++; return [super accessibilityLabel]; }
@end

static int gMaterialReads;

@interface DPCountingEffect : NSVisualEffectView
@end
@implementation DPCountingEffect
- (NSVisualEffectMaterial)material { gMaterialReads++; return [super material]; }
@end

@interface DPCountingStack : NSStackView
@property NSInteger priorityCalls;
@end
@implementation DPCountingStack
- (void)setVisibilityPriority:(NSStackViewVisibilityPriority)priority forView:(NSView *)view {
    self.priorityCalls++;
    [super setVisibilityPriority:priority forView:view];
}
@end

@interface _TtC20AssistantPanelUIBase22AssistantPanelRootView : NSView
@end
@implementation _TtC20AssistantPanelUIBase22AssistantPanelRootView
@end

@interface _TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView : NSView
@end
@implementation _TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView
@end

@interface _TtC7TabList27TabListCollectionViewLayout : NSCollectionViewLayout
@end
@implementation _TtC7TabList27TabListCollectionViewLayout
- (NSSize)collectionViewContentSize { return NSMakeSize(200, 60); }
- (NSCollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)path {
    NSCollectionViewLayoutAttributes *a = [NSCollectionViewLayoutAttributes layoutAttributesForItemWithIndexPath:path];
    a.frame = NSMakeRect(0, path.item * 30, 200, 30);
    return a;
}
- (NSArray<NSCollectionViewLayoutAttributes *> *)layoutAttributesForElementsInRect:(NSRect)rect {
    return @[ [self layoutAttributesForItemAtIndexPath:[NSIndexPath indexPathForItem:0 inSection:0]],
              [self layoutAttributesForItemAtIndexPath:[NSIndexPath indexPathForItem:1 inSection:0]] ];
}
@end

@interface _TtCC7TabList11TabListView14CollectionView : NSCollectionView
@end
@implementation _TtCC7TabList11TabListView14CollectionView
- (NSInteger)numberOfSections { return 1; }
- (NSInteger)numberOfItemsInSection:(NSInteger)section { return 2; }
@end

@interface WebContentsHostView : NSView
@end
@implementation WebContentsHostView
@end

#import "Patches/DragWindowFromPage/DragWindowFromPage.m"

static NSArray<NSWindow *> *gFakeWindows;
static NSArray<NSWindow *> *DPApp_windows(NSApplication *self, SEL _cmd) { return gFakeWindows; }
static NSArray<NSWindow *> *DPApp_orderedWindows(NSApplication *self, SEL _cmd) { return gFakeWindows; }

// Dia's Swift classes, under the names the patches look them up by.
static Class DPRegisterClass(const char *name, Class superclass) {
    Class cls = objc_getClass(name);
    if (cls) return cls;
    cls = objc_allocateClassPair(superclass, name, 0);
    objc_registerClassPair(cls);
    return cls;
}

static _TtC6Window14PlatformWindow *DPMakeBrowserWindow(BOOL incognito, BOOL visible) {
    _TtC6Window14PlatformWindow *win = [[_TtC6Window14PlatformWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 800, 600)
                                                                                     styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                                                                                       backing:NSBackingStoreBuffered defer:NO];
    win.fakeCornerRadius = 16;
    win.fakeVisible = visible;
    DPFakeBrowser *browser = [DPFakeBrowser new];
    browser.context = [DPFakeContext new];
    browser.context.id = [DPFakeContextID new];
    browser.context.id.incognito = incognito;
    DPSet(win, "browser", browser);
    return win;
}

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

int main(void) {
    @autoreleasepool {
        unsetenv("DIATWEAKS_DOMAIN");
        [NSApplication sharedApplication];
        gFakeDefaults = [DPFakeDefaults new];
        DPHookClass(NSUserDefaults.class, @selector(initWithSuiteName:), (IMP)DPDefaults_initWithSuite);
        DPHookClass(NSApp.class, @selector(windows), (IMP)DPApp_windows);
        DPHookClass(NSApp.class, @selector(orderedWindows), (IMP)DPApp_orderedWindows);
        // Registered before the first lookup, as in Dia: a class that isn't there is only looked for again when a library loads.
        Class ntpPageClass = DPRegisterClass(DPDiaNewTabPage, NSView.class);
        Class peek160Cls = DPRegisterClass(DPDiaPeekHostView160, NSView.class);
        Class peek159Cls = DPRegisterClass(DPDiaPeekHostView, NSView.class);

        Class tileCls = objc_getClass(DPDiaWindowBackgroundTile);
        IMP layerShadow = class_getMethodImplementation(CALayer.class, @selector(setShadowPath:));
        DPWindowCorners.install();
        CHECK(class_getMethodImplementation(CALayer.class, @selector(setShadowPath:)) == layerShadow,
              "WindowCorners leaves every CALayer unhooked while it is off");
        DPWindowMaterial.install();
        DPPrivateWindowTheme.install();
        DPHideTrafficLights.install();
        DPWindowControlsInSidebar.install();
        DPHideSidebarButton.install();
        DPDragWindowFromPage.install();
        DPCompactCommandBar.install();
        DPInstallFrozenLists();

        _TtC6Window14PlatformWindow *win = DPMakeBrowserWindow(NO, YES);
        gFakeWindows = @[ win ];
        _TtC10TabSidebar17SidebarHeaderView *header = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 560, 220, 40)];
        NSView *cornerItem = [[NSView alloc] initWithFrame:NSMakeRect(4, 12, 28, 28)];
        cornerItem.wantsLayer = YES;
        cornerItem.layer.cornerRadius = 12;
        [header addSubview:cornerItem];
        [win.contentView addSubview:header];

        _TtC6Window28FloatingSidebarContainerView *floating = [[_TtC6Window28FloatingSidebarContainerView alloc] initWithFrame:NSMakeRect(0, 0, 220, 600)];
        floating.wantsLayer = YES;
        floating.layer.cornerRadius = 12;
        [win.contentView addSubview:floating];

        [gFakeDefaults setDouble:0 forKey:@"windowCornerRadius"];

        DPWindowCorners.on = YES;
        DPWindowCorners.apply(&DPWindowCorners);
        CHECK(class_getMethodImplementation(CALayer.class, @selector(setShadowPath:)) != layerShadow, "WindowCorners hooks CALayer once it is on");
        CHECK(cornerItem.layer.cornerRadius == 0, "WindowCorners sets corner item radius to 0 when radius=0");
        CHECK(floating.layer.cornerRadius == 0, "WindowCorners sets floating sidebar radius to 0 when radius=0");

        DPWindowCorners.on = NO;
        DPWindowCorners.apply(&DPWindowCorners);
        CHECK(cornerItem.layer.cornerRadius == 12, "WindowCorners restores corner item from 0 back to Dia's 12 pt");
        CHECK(floating.layer.cornerRadius == 12, "WindowCorners restores floating sidebar from 0 back to Dia's 12 pt");
        [gFakeDefaults removeObjectForKey:@"windowCornerRadius"];

        // #773: a 0 pt window on AppKit's default-radius sentinel still squares the page's corner items, and new windows follow.
        for (int clamps = 0; clamps < 2; clamps++) {
            DPDefaultSentinelWindow *sentinel = [[DPDefaultSentinelWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 800, 600)
                                                                                           styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                                                                                             backing:NSBackingStoreBuffered defer:NO];
            sentinel.fakeVisible = YES;
            sentinel.fakeCornerRadius = 0;
            sentinel.clampsSubOneToZero = clamps;
            NSView *(^addCornerViews)(NSWindow *, NSView **) = ^NSView *(NSWindow *host, NSView **floatingOut) {
                _TtC10TabSidebar17SidebarHeaderView *bar = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 560, 220, 40)];
                NSView *item = [[NSView alloc] initWithFrame:NSMakeRect(4, 12, 28, 28)];
                item.wantsLayer = YES;
                item.layer.cornerRadius = 12;
                [bar addSubview:item];
                [host.contentView addSubview:bar];
                NSView *side = [[_TtC6Window28FloatingSidebarContainerView alloc] initWithFrame:NSMakeRect(0, 0, 220, 600)];
                side.wantsLayer = YES;
                side.layer.cornerRadius = 12;
                [host.contentView addSubview:side];
                *floatingOut = side;
                return item;
            };
            NSView *sentinelFloating = nil, *sentinelItem = addCornerViews(sentinel, &sentinelFloating);
            gFakeWindows = @[ sentinel ];
            [gFakeDefaults setDouble:0 forKey:@"windowCornerRadius"];
            DPWindowCorners.on = YES;
            DPWindowCorners.apply(&DPWindowCorners);
            CHECK(sentinel.fakeCornerRadius == (clamps ? 0 : 1), "#773: WindowCorners asks AppKit for its smallest radius");
            CHECK(DPWindowCornerGrowth(sentinel) == -16, clamps ? "#773: a 0 pt window AppKit reports at 0 shrinks the page by AppKit's 16 pt default"
                                                               : "#773: a 0 pt window that started on AppKit's 0 sentinel shrinks the page by 16");
            CHECK(sentinelItem.layer.cornerRadius == 0 && sentinelFloating.layer.cornerRadius == 0, "#773: a 0 pt sentinel window squares corner items and the floating sidebar");
            CHECK(DPWindowCorners.verify(&DPWindowCorners) == nil, "#773: a 0 pt sentinel window passes verify");
            gEdgeRelayoutCalls = 0;
            [sentinel becomeKeyWindow];
            CHECK(gEdgeRelayoutCalls == 0 && DPWindowCornerGrowth(sentinel) == -16, "#773: a rounded sentinel window becoming key does nothing more");

            _TtC6Window14PlatformWindow *opened = DPMakeBrowserWindow(clamps, YES);
            NSView *openedFloating = nil, *openedItem = addCornerViews(opened, &openedFloating);
            gFakeWindows = @[ sentinel, opened ];
            CHECK(openedItem.layer.cornerRadius == 12 && openedFloating.layer.cornerRadius == 12, "#773: a new window starts with Dia's 12 pt corner items");
            gEdgeRelayoutCalls = 0;
            [opened becomeKeyWindow];
            CHECK(opened.fakeCornerRadius == 1 && DPWindowCornerGrowth(opened) == -16, clamps ? "#773: a new Incognito window becoming key is squared"
                                                                                              : "#773: a new window becoming key is squared");
            CHECK(openedItem.layer.cornerRadius == 0 && openedFloating.layer.cornerRadius == 0, "#773: a new window becoming key squares its corner items and floating sidebar");
            CHECK(gEdgeRelayoutCalls == 1, "#773: a new window becoming key lays the pages out again once");
            [opened becomeKeyWindow];
            CHECK(gEdgeRelayoutCalls == 1, "#773: becoming key again with nothing to change doesn't lay the pages out again");
            CHECK(DPWindowCorners.verify(&DPWindowCorners) == nil, "#773: both windows pass verify");

            DPDefaultSentinelWindow *bgWin = [[DPDefaultSentinelWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 800, 600)
                                                                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskFullSizeContentView
                                                                                          backing:NSBackingStoreBuffered defer:NO];
            bgWin.fakeVisible = YES;
            bgWin.fakeCornerRadius = 16;
            bgWin.clampsSubOneToZero = clamps;
            NSView *bgPage = [[NSView alloc] initWithFrame:NSMakeRect(220, 0, 580, 600)];
            [bgWin.contentView addSubview:bgPage];
            NSView *bgFloating = nil, *bgItem = addCornerViews(bgWin, &bgFloating);
            gFakeWindows = @[ sentinel, opened, bgWin ];
            gEdgeRelayoutCalls = 0;
            [bgWin orderWindow:NSWindowAbove relativeTo:0];
            CHECK(DPWindowCorners.verify(&DPWindowCorners) == nil, "#773: a window Dia shows without making it key passes verify");
            CHECK(bgItem.layer.cornerRadius == 0 && bgFloating.layer.cornerRadius == 0 && DPWindowCornerGrowth(bgWin) == -16,
                  "#773: a window Dia shows without making it key squares its corner items");
            CHECK(gEdgeRelayoutCalls == 1, "#773: showing a window lays the pages out once");
            [bgWin becomeKeyWindow];
            CHECK(gEdgeRelayoutCalls == 1, "#773: that window becoming key later doesn't lay the pages out again");
            [bgWin orderOut:nil];
            gFakeWindows = @[ sentinel, opened ];

            DPWindowCorners.on = NO;
            DPWindowCorners.apply(&DPWindowCorners);
            CHECK(sentinel.fakeCornerRadius == 0 && opened.fakeCornerRadius == 16, "#773: off hands AppKit back each window's own radius");
            CHECK(sentinelItem.layer.cornerRadius == 12 && sentinelFloating.layer.cornerRadius == 12 && openedItem.layer.cornerRadius == 12 && openedFloating.layer.cornerRadius == 12,
                  "#773: off restores Dia's 12 pt corner items and floating sidebars");
            CHECK(DPWindowCorners.verify(&DPWindowCorners) == nil, "#773: off passes verify");
            [gFakeDefaults removeObjectForKey:@"windowCornerRadius"];
            for (NSView *view in [sentinel.contentView.subviews arrayByAddingObjectsFromArray:opened.contentView.subviews]) [view removeFromSuperview];
            for (NSView *view in bgWin.contentView.subviews.copy) [view removeFromSuperview];
        }
        gFakeWindows = @[ win ];

        DPRadiuslessWindow *radiusless = [[DPRadiuslessWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 400, 300)
                                                                               styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
        radiusless.fakeVisible = YES;
        radiusless.fakeCornerRadius = 10;
        gFakeWindows = @[ radiusless ];
        DPWindowCorners.on = YES;
        DPWindowCorners.apply(&DPWindowCorners);
        [radiusless becomeKeyWindow];
        CHECK(radiusless.setterCalls == 0 && DPWindowCornerGrowth(radiusless) == 0 && DPWindowCorners.verify(&DPWindowCorners) == nil,
              "WindowCorners leaves a window without _setCornerRadius: alone");
        DPWindowCorners.on = NO;
        DPWindowCorners.apply(&DPWindowCorners);
        gFakeWindows = @[ win ];

        _TtC6Window20ContentContainerView *container = [[_TtC6Window20ContentContainerView alloc] initWithFrame:NSMakeRect(0, 0, 600, 500)];
        _TtC13NavigationBar17NavigationBarView *nav = [[_TtC13NavigationBar17NavigationBarView alloc] initWithFrame:NSMakeRect(0, 460, 600, 40)];
        [container addSubview:nav];
        [win.contentView addSubview:container];
        gRoundCornerControlsCalls = 0;
        DPWindowCorners.on = NO;
        DPEdgeToEdge.on = NO;
        [nav layout];
        CHECK(gRoundCornerControlsCalls == 0, "NavigationBar_layout skips DPRoundCornerControls when WindowCorners and EdgeToEdge are off");

        int (^layoutReads)(NSView *) = ^int(NSView *view) {
            gSubviewReads = 0;
            [view layout];
            return gSubviewReads;
        };
        DPSpyFloatingSidebar *idleFloat = [[DPSpyFloatingSidebar alloc] initWithFrame:NSMakeRect(0, 0, 200, 500)];
        DPSpyThemeFrame *idleFrame = [[DPSpyThemeFrame alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
        int floatReads = layoutReads(idleFloat), frameReads = layoutReads(idleFrame);
        _TtC6Window14PlatformWindow *leakWin = DPMakeBrowserWindow(NO, NO);
        gFakeWindows = @[ leakWin ];
        DPWindowMaterial.on = YES;
        __weak NSView *weakTint;
        @autoreleasepool {
            DPSpyFloatingSidebar *doomed = [[DPSpyFloatingSidebar alloc] initWithFrame:NSMakeRect(0, 0, 200, 500)];
            NSView *doomedContent = [[NSView alloc] initWithFrame:doomed.bounds];
            NSView *tint = [[_TtC15WindowTreatment31WindowBackgroundOverlayTintView alloc] initWithFrame:doomed.bounds];
            NSView *wash = [[_TtC5ARCUI19BackgroundColorView alloc] initWithFrame:doomed.bounds];
            weakTint = tint;
            [tint addSubview:wash];
            [doomedContent addSubview:tint];
            [doomed addSubview:doomedContent];
            [leakWin.contentView addSubview:doomed];
            DPWindowMaterial.apply(&DPWindowMaterial);
            CHECK(wash.hidden, "WindowMaterial applies to the tint it later loses");
            [doomed removeFromSuperview];
        }
        CHECK(!weakTint, "Dia's replaced tint view is gone while WindowMaterial is still on");
        DPWindowMaterial.on = NO;
        DPWindowMaterial.apply(&DPWindowMaterial);
        CHECK(layoutReads(idleFloat) == floatReads && layoutReads(idleFrame) == frameReads,
              "layouts skip scanning for tints once WindowMaterial is off, even after Dia dropped an applied tint");
        gFakeWindows = @[ win ];

        _TtC6Window14PlatformWindow *matWin = DPMakeBrowserWindow(NO, NO);
        matWin.backgroundColor = nil;
        _TtC6Window28FloatingSidebarContainerView *minFloat = [[_TtC6Window28FloatingSidebarContainerView alloc] initWithFrame:NSMakeRect(0, 0, 200, 500)];
        NSView *floatContent = [[NSView alloc] initWithFrame:minFloat.bounds];
        NSVisualEffectView *floatEffect = [[NSVisualEffectView alloc] initWithFrame:minFloat.bounds];
        floatEffect.material = NSVisualEffectMaterialUnderWindowBackground;
        _TtC15WindowTreatment31WindowBackgroundOverlayTintView *floatTint = [[_TtC15WindowTreatment31WindowBackgroundOverlayTintView alloc] initWithFrame:minFloat.bounds];
        _TtC5ARCUI19BackgroundColorView *floatWash = [[_TtC5ARCUI19BackgroundColorView alloc] initWithFrame:minFloat.bounds];
        [floatTint addSubview:floatWash];
        [floatContent addSubview:floatEffect];
        [floatContent addSubview:floatTint];
        [minFloat addSubview:floatContent];
        [matWin.contentView addSubview:minFloat];

        _TtC6Window24PlatformWindowThemeFrame *detachedFrame = [[_TtC6Window24PlatformWindowThemeFrame alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
        NSView *dfContent = [[NSView alloc] initWithFrame:detachedFrame.bounds];
        _TtC15WindowTreatment31WindowBackgroundOverlayTintView *dfTint = [[_TtC15WindowTreatment31WindowBackgroundOverlayTintView alloc] initWithFrame:detachedFrame.bounds];
        [dfContent addSubview:dfTint];
        [detachedFrame addSubview:dfContent];

        gFakeWindows = @[ matWin ];
        DPWindowMaterial.on = YES;
        [detachedFrame layout];
        DPWindowMaterial.apply(&DPWindowMaterial);
        CHECK(floatWash.hidden && floatEffect.material == NSVisualEffectMaterialSidebar,
              "WindowMaterial applies to floating sidebar even in minimized window");

        NSVisualEffectView *otherEffect = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 50, 50)];
        otherEffect.hidden = YES;
        otherEffect.hidden = NO;
        CHECK(!otherEffect.hidden, "untouched NSVisualEffectView setHidden: works normally");

        DPWindowMaterial.on = NO;
        DPWindowMaterial.apply(&DPWindowMaterial);
        CHECK(!floatWash.hidden && floatEffect.material == NSVisualEffectMaterialUnderWindowBackground,
              "WindowMaterial turning off restores minimized floating sidebar wash and material");
        BOOL washHeld = YES;
        for (int i = 0; i < 50; i++) {
            DPWindowMaterial.on = YES;
            DPWindowMaterial.apply(&DPWindowMaterial);
            floatWash.hidden = i % 2;
            washHeld = washHeld && floatWash.hidden;
            DPWindowMaterial.on = NO;
            DPWindowMaterial.apply(&DPWindowMaterial);
            washHeld = washHeld && floatWash.hidden == (i % 2);
        }
        floatWash.hidden = NO;
        CHECK(washHeld && !floatWash.hidden, "WindowMaterial keeps the wash hidden and hands back Dia's own choice across repeated toggles");

        _TtC6Window28FloatingSidebarContainerView *kvoFloat = [[_TtC6Window28FloatingSidebarContainerView alloc] initWithFrame:NSMakeRect(0, 0, 220, 600)];
        kvoFloat.wantsLayer = YES;
        kvoFloat.layer.cornerRadius = 12;
        [win.contentView addSubview:kvoFloat];
        gFakeWindows = @[ win ];
        [gFakeDefaults setDouble:20 forKey:@"windowCornerRadius"];
        DPWindowCorners.on = YES;
        [kvoFloat layout];
        CHECK(kvoFloat.layer.cornerRadius > 12, "WindowCorners rounds floating sidebar on layout");
        // Swap layer while enabled, then toggle off while a KVO async block is queued.
        CALayer *oldLayer = kvoFloat.layer;
        CALayer *newLayer = [CALayer layer];
        newLayer.frame = kvoFloat.bounds;
        newLayer.cornerRadius = 12;
        kvoFloat.layer = newLayer;
        [kvoFloat layout];
        oldLayer.cornerRadius = 5;
        newLayer.cornerRadius = 8; // Queues async DPRoundFloatingSidebar.
        DPWindowCorners.on = NO;
        DPWindowCorners.apply(&DPWindowCorners);
        DPDrainMainQueue(0.05);
        CHECK(newLayer.cornerRadius == 8 || newLayer.cornerRadius == 12, "WindowCorners KVO async drain after off-toggle does not crash or re-apply");
        [kvoFloat removeFromSuperview];
        [gFakeDefaults removeObjectForKey:@"windowCornerRadius"];

        Class glassCls = NSClassFromString(@"NSGlassEffectView");
        if (!glassCls) {
            glassCls = objc_allocateClassPair(NSView.class, "NSGlassEffectView", 0);
            objc_registerClassPair(glassCls);
        }
        gMaterialChoice = @"glass.17";
        gFakeWindows = @[ matWin ];
        DPWindowMaterial.on = YES;
        DPWindowMaterial.apply(&DPWindowMaterial);
        NSView *firstGlass = nil;
        for (NSView *sub in floatContent.subviews) if ([sub isKindOfClass:glassCls]) firstGlass = sub;
        CHECK(firstGlass != nil, "WindowMaterial inserts glass view cleanly");
        DPWindowMaterial.apply(&DPWindowMaterial);
        NSView *secondGlass = nil;
        for (NSView *sub in floatContent.subviews) if ([sub isKindOfClass:glassCls]) secondGlass = sub;
        CHECK(firstGlass == secondGlass, "WindowMaterial does not destroy/recreate glass view in a loop across layouts");
        DPWindowMaterial.on = NO;
        DPWindowMaterial.apply(&DPWindowMaterial);
        NSView *afterOff = nil;
        for (NSView *sub in floatContent.subviews) if ([sub isKindOfClass:glassCls]) afterOff = sub;
        CHECK(afterOff == nil, "WindowMaterial removes glass view cleanly when turned off");
        gMaterialChoice = @"material.7";

        _TtC6Window14PlatformWindow *normalWin = DPMakeBrowserWindow(NO, YES);
        _TtC6Window14PlatformWindow *privWin = DPMakeBrowserWindow(YES, YES);
        gFakeWindows = @[ normalWin, privWin ];

        NSArray *normalColors = @[ (id)NSColor.systemGreenColor.CGColor, (id)NSColor.systemTealColor.CGColor ];
        NSArray *privColors = @[ (id)NSColor.systemBlueColor.CGColor, (id)NSColor.systemIndigoColor.CGColor ];

        _TtC15WindowTreatment31WindowBackgroundOverlayTintView *normTint = [[_TtC15WindowTreatment31WindowBackgroundOverlayTintView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        _TtC5ARCUI12GradientView *normGrad = [[_TtC5ARCUI12GradientView alloc] initWithFrame:normTint.bounds];
        normGrad.wantsLayer = YES;
        CAGradientLayer *normLayer = [CAGradientLayer layer];
        normLayer.colors = normalColors;
        [normGrad.layer addSublayer:normLayer];
        [normTint addSubview:normGrad];
        [normalWin.contentView addSubview:normTint];

        _TtC15WindowTreatment31WindowBackgroundOverlayTintView *privTint1 = [[_TtC15WindowTreatment31WindowBackgroundOverlayTintView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        _TtC5ARCUI12GradientView *privGrad1 = [[_TtC5ARCUI12GradientView alloc] initWithFrame:privTint1.bounds];
        privGrad1.wantsLayer = YES;
        CAGradientLayer *privLayer1 = [CAGradientLayer layer];
        privLayer1.colors = privColors;
        [privGrad1.layer addSublayer:privLayer1];
        [privTint1 addSubview:privGrad1];

        _TtC15WindowTreatment31WindowBackgroundOverlayTintView *privTint2 = [[_TtC15WindowTreatment31WindowBackgroundOverlayTintView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        _TtC5ARCUI12GradientView *privGrad2 = [[_TtC5ARCUI12GradientView alloc] initWithFrame:privTint2.bounds];
        privGrad2.wantsLayer = YES;
        CAGradientLayer *privLayer2 = [CAGradientLayer layer];
        privLayer2.colors = privColors;
        [privGrad2.layer addSublayer:privLayer2];
        [privTint2 addSubview:privGrad2];

        _TtC15WindowTreatment31WindowBackgroundOverlayTintView *nilTint = [[_TtC15WindowTreatment31WindowBackgroundOverlayTintView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        _TtC5ARCUI12GradientView *nilGrad = [[_TtC5ARCUI12GradientView alloc] initWithFrame:nilTint.bounds];
        nilGrad.wantsLayer = YES;
        CAGradientLayer *nilLayer = [CAGradientLayer layer];
        nilLayer.colors = nil;
        [nilGrad.layer addSublayer:nilLayer];
        [nilTint addSubview:nilGrad];

        [privWin.contentView addSubview:privTint1];
        [privWin.contentView addSubview:privTint2];
        [privWin.contentView addSubview:nilTint];

        DPPrivateWindowTheme.on = YES;
        DPPrivateWindowTheme.apply(&DPPrivateWindowTheme);
        CHECK([privLayer1.colors isEqual:normalColors] && [privLayer2.colors isEqual:normalColors],
              "PrivateWindowTheme themes both main and floating sidebar gradients");
        DPPrivateWindowTheme.on = NO;
        DPPrivateWindowTheme.apply(&DPPrivateWindowTheme);
        CHECK([privLayer1.colors isEqual:privColors] && [privLayer2.colors isEqual:privColors] && nilLayer.colors == nil,
              "PrivateWindowTheme turning off restores both gradients and restores nil colors as nil");

        _TtC6Window14PlatformWindow *workWin = DPMakeBrowserWindow(NO, YES);
        NSArray *workColors = @[ (id)NSColor.systemOrangeColor.CGColor, (id)NSColor.systemRedColor.CGColor ];
        _TtC15WindowTreatment31WindowBackgroundOverlayTintView *workTint = [[_TtC15WindowTreatment31WindowBackgroundOverlayTintView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        _TtC5ARCUI12GradientView *workGrad = [[_TtC5ARCUI12GradientView alloc] initWithFrame:workTint.bounds];
        workGrad.wantsLayer = YES;
        CAGradientLayer *workLayer = [CAGradientLayer layer];
        workLayer.colors = workColors;
        [workGrad.layer addSublayer:workLayer];
        [workTint addSubview:workGrad];
        [workWin.contentView addSubview:workTint];
        ((DPFakeBrowser *)DPGet(workWin, "browser")).context.userVisibleName = @"Work";
        ((DPFakeBrowser *)DPGet(normalWin, "browser")).context.userVisibleName = @"Home";
        ((DPFakeBrowser *)DPGet(privWin, "browser")).context.userVisibleName = @"Home";
        gFakeWindows = @[ workWin, normalWin, privWin ];
        DPPrivateWindowTheme.on = YES;
        DPPrivateWindowTheme.apply(&DPPrivateWindowTheme);
        CHECK([privLayer1.colors isEqual:normalColors] && DPPrivateWindowTheme.verify(&DPPrivateWindowTheme) == nil,
              "PrivateWindowTheme gives a private window its own profile's colors, not the frontmost window's");
        ((DPFakeBrowser *)DPGet(privWin, "browser")).context.userVisibleName = @"Elsewhere";
        DPPrivateWindowTheme.apply(&DPPrivateWindowTheme);
        CHECK([privLayer1.colors isEqual:workColors] && DPPrivateWindowTheme.verify(&DPPrivateWindowTheme) == nil,
              "PrivateWindowTheme falls back to the frontmost window when no window shares the profile");
        DPPrivateWindowTheme.on = NO;
        DPPrivateWindowTheme.apply(&DPPrivateWindowTheme);
        CHECK([privLayer1.colors isEqual:privColors], "PrivateWindowTheme off restores Dia's private colors after following a profile");
        gFakeWindows = @[ normalWin, privWin ];

        DPPrivateWindowTheme.on = YES;
        DPPrivateWindowTheme.apply(&DPPrivateWindowTheme);
        privLayer1.colors = privColors;
        [privGrad1 updateLayer];
        CHECK([privLayer1.colors isEqual:privColors], "a gradient repaint doesn't theme layers inside AppKit's display pass");
        DPDrainMainQueue(0.05);
        CHECK([privLayer1.colors isEqual:normalColors], "and the next run loop turn themes it");
        privLayer1.colors = privColors;
        [normGrad updateLayer];
        CHECK([privLayer1.colors isEqual:privColors], "a normal window's repaint leaves other windows' layers alone");
        DPDrainMainQueue(0.05);
        CHECK([privLayer1.colors isEqual:normalColors], "and themes them on the next turn");
        DPPrivateWindowTheme.on = NO;
        DPPrivateWindowTheme.apply(&DPPrivateWindowTheme);

        _TtC10TabSidebar17SidebarHeaderView *tlHeader = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 220, 40)];
        NSStackView *tlStack = [[NSStackView alloc] initWithFrame:NSMakeRect(16, 4, 200, 32)];
        _TtC5ARCUI21WindowStandardButtons *lights = [[_TtC5ARCUI21WindowStandardButtons alloc] initWithFrame:NSMakeRect(0, 0, 52, 16)];
        [tlStack addArrangedSubview:lights];
        [tlHeader addSubview:tlStack];
        [win.contentView addSubview:tlHeader];
        gFakeWindows = @[ win ];

        DPHideTrafficLights.on = YES;
        [tlHeader layout];
        CHECK([tlStack visibilityPriorityForView:lights] == NSStackViewVisibilityPriorityNotVisible && NSMinX(tlStack.frame) == 6,
              "HideTrafficLights hides lights and shifts stack to 6 pt");

        DPHideTrafficLights.on = NO;
        [tlHeader layout];
        CHECK([tlStack visibilityPriorityForView:lights] == NSStackViewVisibilityPriorityMustHold && NSMinX(tlStack.frame) == 16,
              "HideTrafficLights turning off restores priority and frame");
        CHECK(DPHideTrafficLights.verify(&DPHideTrafficLights) == nil, "HideTrafficLights verify confirms no stale state left");

        [tlStack setVisibilityPriority:NSStackViewVisibilityPriorityNotVisible forView:lights];
        [tlHeader layout];
        CHECK([tlStack visibilityPriorityForView:lights] == NSStackViewVisibilityPriorityNotVisible,
              "HideTrafficLights off does not override Dia's own fullscreen visibility priority");

        DPHideTrafficLights.on = YES;
        [tlStack removeView:lights];
        [tlHeader layout];
        DPHideTrafficLights.on = NO;
        [tlHeader layout];

        _TtC10TabSidebar17SidebarHeaderView *countHeader = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 220, 40)];
        DPCountingStack *countStack = [[DPCountingStack alloc] initWithFrame:NSMakeRect(16, 4, 200, 32)];
        _TtC5ARCUI21WindowStandardButtons *countLights = [[_TtC5ARCUI21WindowStandardButtons alloc] initWithFrame:NSMakeRect(0, 0, 52, 16)];
        [countStack addArrangedSubview:countLights];
        [countHeader addSubview:countStack];
        [win.contentView addSubview:countHeader];
        DPHideTrafficLights.on = YES;
        [countHeader layout];
        for (int i = 0; i < 100; i++) [countHeader layout];
        CHECK(countStack.priorityCalls == 1, "101 sidebar header layouts write the visibility priority once");
        DPHideTrafficLights.on = NO;
        [countHeader layout];
        [countHeader layout];
        CHECK(countStack.priorityCalls == 2, "turning it off writes the other priority once");

        _TtC6Window20ContentContainerView *page = [[_TtC6Window20ContentContainerView alloc] initWithFrame:NSMakeRect(190, 6, 404, 588)];
        [win.contentView addSubview:page];
        NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 190, 600)];
        DPIvarSidebarHeader *sideHeader = [[DPIvarSidebarHeader alloc] initWithFrame:NSMakeRect(0, 550, 190, 50)];
        NSStackView *sideStack = [[NSStackView alloc] initWithFrame:NSMakeRect(18, 9, 166, 34)];
        sideStack.detachesHiddenViews = NO;
        _TtC5ARCUI21WindowStandardButtons *sideLights = [[_TtC5ARCUI21WindowStandardButtons alloc] initWithFrame:NSMakeRect(0, 0, 60, 34)];
        [sideStack addArrangedSubview:sideLights];
        [sideHeader addSubview:sideStack];
        [root addSubview:sideHeader];
        [win.contentView addSubview:root];
        sideHeader->shouldDisplayWindowControls = YES;
        sideHeader->isLeadingControlsHidden = YES;
        sideLights.hidden = YES;

        _TtC10TabSidebar17SidebarCornerView *corner = [[_TtC10TabSidebar17SidebarCornerView alloc] initWithFrame:NSMakeRect(0, 550, 128, 50)];
        DPIvarSidebarHeader *cornerHeader = [[DPIvarSidebarHeader alloc] initWithFrame:corner.bounds];
        DPCountingStack *cornerStack = [[DPCountingStack alloc] initWithFrame:NSMakeRect(18, 9, 104, 34)];
        cornerStack.detachesHiddenViews = NO;
        cornerStack.spacing = 2;
        cornerStack.alignment = NSLayoutAttributeCenterY;
        _TtC5ARCUI21WindowStandardButtons *cornerLights = [[_TtC5ARCUI21WindowStandardButtons alloc] initWithFrame:NSMakeRect(0, 0, 60, 34)];
        NSButton *toggle = [NSButton buttonWithTitle:@"" target:nil action:nil];
        toggle.bordered = NO;
        [cornerStack addArrangedSubview:cornerLights];
        [cornerStack addArrangedSubview:toggle];
        [cornerStack setCustomSpacing:10 afterView:cornerLights];
        [cornerLights.widthAnchor constraintEqualToConstant:60].active = YES;
        [toggle.widthAnchor constraintEqualToConstant:34].active = YES;
        [cornerHeader addSubview:cornerStack];
        [corner addSubview:cornerHeader];
        [win.contentView addSubview:corner];
        cornerHeader->shouldDisplayWindowControls = YES;
        [cornerStack layoutSubtreeIfNeeded];
        NSRect toggleFrame = toggle.frame, lightsFrame = cornerLights.frame;
        NSRect open = page.frame, closed = NSMakeRect(6, 6, 588, 588);

        _TtC13NavigationBar27NavigationBarViewController *bar = [_TtC13NavigationBar27NavigationBarViewController new];
        _TtC13NavigationBar17NavigationBarView *barView = [[_TtC13NavigationBar17NavigationBarView alloc] initWithFrame:NSMakeRect(0, 546, 588, 42)];
        bar.view = barView;
        bar.content = [[NSView alloc] initWithFrame:barView.bounds];
        [barView addSubview:bar.content];
        bar.back = [NSView new], bar.forward = [NSView new], bar.reload = [NSView new], bar.chat = [NSView new];
        bar.titleView = [_TtC13NavigationBar16AssistantBarView new];
        for (NSView *item in @[ bar.back, bar.forward, bar.reload, bar.titleView, bar.chat ]) [bar.content addSubview:item];
        NSView *hiddenItem = [[NSView alloc] initWithFrame:NSZeroRect];  // Like Dia's hidden Share button.
        hiddenItem.hidden = YES;
        [bar.content addSubview:hiddenItem];
        [page addSubview:barView];
        CGFloat (^inWindow)(NSView *) = ^CGFloat(NSView *view) { return NSMinX([view convertRect:view.bounds toView:nil]); };
        void (^layBar)(void) = ^{
            bar.leading = NSMinX(corner.frame) + 18 + 60 + 10 + 34 + 5 - inWindow(bar.content);
            [bar viewWillLayout];
        };

        [cornerHeader layout];
        [sideHeader layout];
        CHECK(!cornerLights.hidden && sideLights.hidden && cornerStack.priorityCalls == 0, "WindowControlsInSidebar off leaves both headers as Dia set them");
        CHECK(DPWindowControlsInSidebar.verify(&DPWindowControlsInSidebar) == nil, "WindowControlsInSidebar verify passes while off and untouched");

        DPWindowControlsInSidebar.on = YES;
        DPWindowControlsInSidebar.apply(&DPWindowControlsInSidebar);
        CHECK(cornerHeader.needsLayout && sideHeader.needsLayout, "WindowControlsInSidebar apply relays out every sidebar header");
        [cornerHeader layout];
        [sideHeader layout];
        layBar();
        NSRect openBack = bar.back.frame;
        CHECK(!cornerLights.hidden && sideLights.hidden && !cornerStack.detachesHiddenViews && NSEqualRects(cornerLights.frame, lightsFrame),
              "WindowControlsInSidebar leaves the open sidebar's lights where Dia draws them");
        CHECK(DPWindowControlsInSidebar.verify(&DPWindowControlsInSidebar) == nil, "WindowControlsInSidebar verify passes with the sidebar open");

        cornerHeader.needsLayout = NO;
        page.frame = closed;
        root.hidden = YES;
        CHECK(cornerHeader.needsLayout, "closing the sidebar lays the corner header out again");
        [cornerHeader layout];
        [sideHeader layout];
        [cornerStack layoutSubtreeIfNeeded];
        CHECK(cornerLights.hidden && cornerStack.detachesHiddenViews,
              "WindowControlsInSidebar takes the corner lights out of the row with the sidebar closed");
        CHECK(fabs(NSMinX(toggle.frame) - NSMinX(lightsFrame)) < 0.5, "the corner toggle closes up to where the lights started");
        layBar();
        CGFloat diaBack = bar.leading;
        CHECK(fabs(NSMinX(bar.back.frame) - (diaBack - 70)) < 0.5 && fabs(NSMinX(bar.forward.frame) - (diaBack + 35 - 70)) < 0.5 &&
                  fabs(NSMinX(bar.reload.frame) - (diaBack + 70 - 70)) < 0.5,
              ([NSString stringWithFormat:@"Back, Forward and Reload close up by the lights' share of the corner (Back %.1f, Dia %.1f)", NSMinX(bar.back.frame), diaBack].UTF8String));
        CHECK(fabs(inWindow(bar.back) - (inWindow(toggle) + 34 + 5)) < 0.5, "Back keeps Dia's gap after the toggle");
        CHECK(fabs(NSMinX(bar.titleView.frame) - (diaBack + 105 - 70)) < 0.5 && fabs(NSMaxX(bar.titleView.frame) - (NSWidth(bar.content.bounds) - 82)) < 0.5 &&
                  fabs(NSMinX(bar.chat.frame) - (NSWidth(bar.content.bounds) - 78)) < 0.5 && NSEqualRects(hiddenItem.frame, NSZeroRect),
              "the title widens into the space and everything after it stays where Dia put it");
        NSRect shiftedBack = bar.back.frame, shiftedTitle = bar.titleView.frame;
        for (int i = 0; i < 5; i++) layBar();
        bar.skipsUnchanged = YES;
        for (int i = 0; i < 5; i++) layBar();
        bar.skipsUnchanged = NO;
        CHECK(NSEqualRects(bar.back.frame, shiftedBack) && NSEqualRects(bar.titleView.frame, shiftedTitle), "ten more toolbar passes never add up, set or not");
        CHECK(DPWindowControlsInSidebar.verify(&DPWindowControlsInSidebar) == nil, "WindowControlsInSidebar verify passes with the sidebar closed");
        cornerLights.hidden = NO;
        CHECK(cornerLights.hidden, "Dia showing the corner lights again is refused while the sidebar is closed");
        cornerLights.hidden = YES;
        cornerLights.hidden = NO;

        _TtC6Window28FloatingSidebarContainerView *reveal = [[_TtC6Window28FloatingSidebarContainerView alloc] initWithFrame:NSMakeRect(0, 0, 190, 600)];
        [win.contentView addSubview:reveal];
        [reveal addSubview:sideHeader];
        sideHeader.needsLayout = NO;
        [reveal layout];
        CHECK(sideHeader.needsLayout, "the floating sidebar lays its header out again");
        [sideHeader layout];
        CHECK(!sideLights.hidden, "WindowControlsInSidebar shows the lights in the floating sidebar");
        sideLights.hidden = YES;
        CHECK(!sideLights.hidden, "Dia hiding the floating sidebar's lights is refused while on");
        layBar();
        CHECK(fabs(NSMinX(bar.back.frame) - bar.leading) < 0.5, "the toolbar is Dia's while the sidebar floats");
        CHECK(DPWindowControlsInSidebar.verify(&DPWindowControlsInSidebar) == nil, "WindowControlsInSidebar verify passes with the sidebar floating");

        [root addSubview:sideHeader];
        [reveal removeFromSuperview];
        root.hidden = NO;
        page.frame = open;
        CHECK(cornerHeader.needsLayout && sideHeader.needsLayout, "opening the sidebar lays both headers out again");
        [cornerHeader layout];
        [sideHeader layout];
        [cornerStack layoutSubtreeIfNeeded];
        layBar();
        CHECK(!cornerLights.hidden && sideLights.hidden && cornerLights.superview == cornerStack && !cornerStack.detachesHiddenViews &&
                  NSEqualRects(toggle.frame, toggleFrame),
              "opening the sidebar puts the corner back as Dia had it and hands back what Dia last asked for");
        CHECK(NSEqualRects(bar.back.frame, openBack), "opening the sidebar gives the toolbar back to Dia");
        CHECK(DPWindowControlsInSidebar.verify(&DPWindowControlsInSidebar) == nil, "WindowControlsInSidebar verify passes after the sidebar reopens");

        DPWindowControlsInSidebar.on = NO;
        [cornerHeader layout];
        page.frame = closed;
        [cornerHeader layout];
        [cornerStack layoutSubtreeIfNeeded];
        layBar();
        CHECK(NSEqualRects(toggle.frame, toggleFrame) && fabs(NSMinX(bar.back.frame) - bar.leading) < 0.5, "with both off the closed toolbar is Dia's");
        DPHideTrafficLights.on = YES;
        [cornerHeader layout];
        [cornerStack layoutSubtreeIfNeeded];
        layBar();
        CHECK([cornerStack visibilityPriorityForView:cornerLights] == NSStackViewVisibilityPriorityNotVisible && fabs(inWindow(toggle) - inWindow(cornerStack)) < 0.5,
              "Hide Window Controls takes the lights out and the toggle closes up");
        CHECK(fabs(NSMinX(bar.back.frame) - (bar.leading - 70)) < 0.5, "Hide Window Controls closes the toolbar up by the same share");
        CHECK(DPHideTrafficLights.verify(&DPHideTrafficLights) == nil, "Hide Window Controls verify passes with the sidebar closed");
        DPHideTrafficLights.on = NO;
        [cornerHeader layout];
        [cornerStack layoutSubtreeIfNeeded];
        layBar();
        CHECK([cornerStack visibilityPriorityForView:cornerLights] == NSStackViewVisibilityPriorityMustHold && cornerLights.superview == cornerStack &&
                  [cornerStack.subviews indexOfObject:cornerLights] < [cornerStack.subviews indexOfObject:toggle] && NSEqualRects(toggle.frame, toggleFrame),
              "Hide Window Controls off puts the lights back first in the row, unsquashed");
        CHECK(fabs(NSMinX(bar.back.frame) - bar.leading) < 0.5, "and gives the toolbar back to Dia");
        CHECK(DPHideTrafficLights.verify(&DPHideTrafficLights) == nil, "Hide Window Controls verify passes after turning off");

        DPWindowControlsInSidebar.on = YES;
        [cornerHeader layout];
        DPHideTrafficLights.on = YES;
        [cornerHeader layout];
        if (cornerHeader.needsLayout) [cornerHeader layout];  // The pass Window Controls in Sidebar asks for as it lets go.
        CHECK(!cornerLights.hidden && [cornerStack visibilityPriorityForView:cornerLights] == NSStackViewVisibilityPriorityNotVisible,
              "Hide Window Controls on makes WindowControlsInSidebar leave the corner lights to it");
        CHECK(DPWindowControlsInSidebar.verify(&DPWindowControlsInSidebar) == nil, "WindowControlsInSidebar verify passes while Hide Window Controls is on");
        DPHideTrafficLights.on = NO;
        [cornerHeader layout];
        [cornerHeader layout];
        if (cornerHeader.needsLayout) [cornerHeader layout];
        CHECK(cornerLights.hidden && cornerStack.detachesHiddenViews,
              "Hide Window Controls off makes WindowControlsInSidebar active again");

        gTabsAtTop = YES;
        [cornerHeader layout];
        layBar();
        CHECK(!cornerLights.hidden && fabs(NSMinX(bar.back.frame) - bar.leading) < 0.5, "tabs at the top make WindowControlsInSidebar give the corner and toolbar back");
        gTabsAtTop = NO;
        [cornerHeader layout];

        DPWindowControlsInSidebar.on = NO;
        DPWindowControlsInSidebar.apply(&DPWindowControlsInSidebar);
        [cornerHeader layout];
        [sideHeader layout];
        [cornerStack layoutSubtreeIfNeeded];
        layBar();
        CHECK(!cornerLights.hidden && !cornerStack.detachesHiddenViews && NSEqualRects(toggle.frame, toggleFrame) && fabs(NSMinX(bar.back.frame) - bar.leading) < 0.5,
              "WindowControlsInSidebar off with the sidebar closed puts the corner and the toolbar back");
        CHECK(DPWindowControlsInSidebar.verify(&DPWindowControlsInSidebar) == nil, "WindowControlsInSidebar verify finds no state left after off");

        toggle.accessibilityLabel = @"Toggle sidebar";
        CGFloat diaTitleW = NSWidth(bar.content.bounds) - 82 - (bar.leading + 105);
        DPHideSidebarButton.on = YES;
        DPHideSidebarButton.apply(&DPHideSidebarButton);
        [cornerHeader layout];
        [cornerStack layoutSubtreeIfNeeded];
        layBar();
        CHECK([cornerStack visibilityPriorityForView:toggle] == NSStackViewVisibilityPriorityNotVisible && !cornerLights.hidden,
              "Hide Sidebar Button drops the toggle while leaving the lights in the row");
        CHECK(fabs(NSMinX(bar.back.frame) - (bar.leading - 44)) < 0.5 &&
                  fabs(NSWidth(bar.titleView.frame) - (diaTitleW + 44)) < 0.5 &&
                  fabs(NSMaxX(bar.titleView.frame) - (NSWidth(bar.content.bounds) - 82)) < 0.5,
              "Hide Sidebar Button moves Back left by the toggle's width plus its spacing and widens the title by the same");
        CHECK(DPVerifyCornerGap() == nil, "CornerGap verifies with Hide Sidebar Button on");

        DPWindowControlsInSidebar.on = YES;
        DPWindowControlsInSidebar.apply(&DPWindowControlsInSidebar);
        [cornerHeader layout];
        [cornerStack layoutSubtreeIfNeeded];
        layBar();
        CHECK(fabs(NSMinX(bar.back.frame) - (bar.leading - 104)) < 0.5 &&
                  fabs(NSWidth(bar.titleView.frame) - (diaTitleW + 104)) < 0.5 &&
                  fabs(NSMaxX(bar.titleView.frame) - (NSWidth(bar.content.bounds) - 82)) < 0.5,
              "with WCIS also on, CornerGap moves Back left and widens the title by the whole row");
        CHECK(DPWindowControlsInSidebar.verify(&DPWindowControlsInSidebar) == nil,
              "WindowControlsInSidebar verifies with Hide Sidebar Button also on");

        DPHideSidebarButton.on = NO;
        DPWindowControlsInSidebar.on = NO;
        DPHideSidebarButton.apply(&DPHideSidebarButton);
        DPWindowControlsInSidebar.apply(&DPWindowControlsInSidebar);
        [cornerHeader layout];
        [cornerStack layoutSubtreeIfNeeded];
        layBar();
        CHECK(![cornerStack.detachedViews containsObject:toggle] && [cornerStack visibilityPriorityForView:toggle] == NSStackViewVisibilityPriorityMustHold &&
                  !cornerLights.hidden && fabs(NSMinX(bar.back.frame) - bar.leading) < 0.5 &&
                  fabs(NSWidth(bar.titleView.frame) - diaTitleW) < 0.5,
              "turning both off puts the toggle and lights back and restores Dia's toolbar frames");
        CHECK(DPVerifyCornerGap() == nil, "CornerGap verifies after turning both off");

        cornerStack.detachesHiddenViews = YES;
        DPWindowControlsInSidebar.on = YES;
        [cornerHeader layout];
        CHECK(cornerLights.hidden && cornerStack.detachesHiddenViews, "WindowControlsInSidebar hides the lights in a row that already drops them");
        DPWindowControlsInSidebar.on = NO;
        [cornerHeader layout];
        CHECK(!cornerLights.hidden && cornerStack.detachesHiddenViews, "and leaves that row as Dia set it");
        CHECK(DPWindowControlsInSidebar.verify(&DPWindowControlsInSidebar) == nil, "WindowControlsInSidebar leaves nothing behind");
        [corner removeFromSuperview];
        [root removeFromSuperview];
        [page removeFromSuperview];

        _TtCC7TabList11TabListView14CollectionView *col = [[_TtCC7TabList11TabListView14CollectionView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
        _TtC7TabList27TabListCollectionViewLayout *layout = [_TtC7TabList27TabListCollectionViewLayout new];
        col.collectionViewLayout = layout;
        [win.contentView addSubview:col];
        gHiding = YES;
        [layout prepareLayout];
        CHECK(DPParkedHeight(layout) == 30 && layout.collectionViewContentSize.height == 30,
              "parked layout subtracts hidden row height while hiding");
        gHiding = NO;
        CHECK(DPParkedHeight(layout) == 0 && layout.collectionViewContentSize.height == 60,
              "parked layout immediately stops subtracting height and clears stale rows when hiding turns off");
        NSCollectionViewLayoutAttributes *row1 = [layout layoutAttributesForItemAtIndexPath:[NSIndexPath indexPathForItem:1 inSection:0]];
        CHECK(NSMinY(row1.frame) == 30 && !row1.hidden, "row attributes are untouched immediately when hiding turns off");

        [gFakeDefaults setBool:NO forKey:@"commandBarChatLocked"];
        _TtC15BoostCommandBar8RootView *barRoot = [[_TtC15BoostCommandBar8RootView alloc] initWithFrame:NSMakeRect(0, 0, 600, 120)];
        _TtC15BoostCommandBar18InputContainerView *inputView = [[_TtC15BoostCommandBar18InputContainerView alloc] initWithFrame:NSMakeRect(0, 0, 600, 40)];
        _TtC15BoostCommandBar11ToolbarView *tbView = [[_TtC15BoostCommandBar11ToolbarView alloc] initWithFrame:NSMakeRect(0, 80, 600, 40)];
        _TtC15BoostCommandBar13ToolbarButton *btnLocked = [_TtC15BoostCommandBar13ToolbarButton new];
        _TtC15BoostCommandBar13ToolbarButton *btnOther = [_TtC15BoostCommandBar13ToolbarButton new];
        _TtC15BoostCommandBar13ToolbarButton *btnGo = [_TtC15BoostCommandBar13ToolbarButton new];
        NSStackView *tbStack = [NSStackView stackViewWithViews:@[ btnLocked, btnOther, btnGo ]];
        [tbView addSubview:tbStack];
        [barRoot addSubview:inputView];
        [barRoot addSubview:tbView];
        [win.contentView addSubview:barRoot];

        DPCompactCommandBar.on = NO;
        btnLocked.accessibilityLabel = @"Add files only available when you have chat usage";
        CHECK(![gFakeDefaults boolForKey:@"commandBarChatLocked"], "CompactCommandBar off does not write commandBarChatLocked defaults");

        DPCompactCommandBar.on = YES;
        btnLocked.accessibilityLabel = @"Add files only available when you have chat usage";
        CHECK([gFakeDefaults boolForKey:@"commandBarChatLocked"], "CompactCommandBar caches locked state when locked button labeled");
        btnOther.accessibilityLabel = @"Voice";
        CHECK([gFakeDefaults boolForKey:@"commandBarChatLocked"], "second unlocked button does not clobber toolbar's chat-locked cache");

        inputView.needsLayout = NO;
        DPCompactCommandBar.on = NO;
        DPCompactCommandBar.apply(&DPCompactCommandBar);
        CHECK(inputView.needsLayout, "DPApplyCompactCommandBar triggers InputContainerView relayout to widen text back");

        _TtC20AssistantPanelUIBase22AssistantPanelRootView *panel = [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 600, 120)];
        _TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView *pop =
            [[_TtCC14DynamicPopover28DynamicPopoverViewControllerP33_AB0357A1429F4D6D7F128058B713C93F8RootView alloc] initWithFrame:NSMakeRect(0, 0, 600, 120)];
        [pop addSubview:barRoot];
        DPCompactCommandBar.on = YES;
        DPCompactWithChat.on = YES;
        gHiddenSuggestionsHeight = 20;
        DPTurnOffAI.on = YES;
        [panel setFrameSize:NSMakeSize(600, 120)];
        DPTurnOffAI.on = NO;
        DPCompactCommandBar.on = NO;
        DPCompactWithChat.on = NO;
        [panel setFrameSize:NSMakeSize(600, 120)];
        CHECK(NSHeight(panel.frame) == 120 && DPTrim(panel) == 0, "AssistantPanel restores full height and clears trim when off");

        // The New Tab bar as Dia builds it: the suggestions view reports its own trimmed height, and the bar gives up
        // exactly the rows the command bar hid, so nothing is subtracted twice and no stale frame is read.
        _TtC15BoostCommandBar8RootView *ntpBar = [[_TtC15BoostCommandBar8RootView alloc] initWithFrame:NSMakeRect(0, 0, 652, 160)];
        _TtC15BoostCommandBar18InputContainerView *ntpInput = [[_TtC15BoostCommandBar18InputContainerView alloc] initWithFrame:NSMakeRect(0, 19, 652, 23)];
        _TtC15BoostCommandBar15SuggestionsView *ntpSug = [[_TtC15BoostCommandBar15SuggestionsView alloc] initWithFrame:NSMakeRect(0, 60, 652, 40)];
        ntpSug.intrinsicHeight = 40;
        _TtC15BoostCommandBar11ToolbarView *ntpToolbar = [[_TtC15BoostCommandBar11ToolbarView alloc] initWithFrame:NSMakeRect(0, 100, 652, 60)];
        _TtC15BoostCommandBar13ToolbarButton *ntpLocked = [_TtC15BoostCommandBar13ToolbarButton new];
        ntpLocked.accessibilityLabel = @"Add files only available when you have chat usage";
        _TtC15BoostCommandBar13ToolbarButton *ntpGo = [_TtC15BoostCommandBar13ToolbarButton new];
        ntpGo.frame = NSMakeRect(200, 0, 40, 40);
        NSStackView *ntpStack = [NSStackView stackViewWithViews:@[ ntpLocked, ntpGo ]];
        ntpStack.frame = NSMakeRect(0, 0, 652, 60);
        [ntpToolbar addSubview:ntpStack];
        [ntpBar addSubview:ntpInput];
        [ntpBar addSubview:ntpSug];
        [ntpBar addSubview:ntpToolbar];
        _TtC20AssistantPanelUIBase22AssistantPanelRootView *ntpPanel = [[_TtC20AssistantPanelUIBase22AssistantPanelRootView alloc] initWithFrame:NSMakeRect(0, 0, 652, 160)];
        NSView *ntpWrap = [[NSView alloc] initWithFrame:ntpPanel.bounds];
        [ntpWrap addSubview:ntpBar];
        [ntpPanel addSubview:ntpWrap];
        NSView *ntpPage = [[ntpPageClass alloc] initWithFrame:NSMakeRect(0, 0, 1000, 800)];
        NSView *ntpInner = [[NSView alloc] initWithFrame:ntpPage.bounds];
        [ntpInner addSubview:ntpPanel];
        [ntpPage addSubview:ntpInner];
        [win.contentView addSubview:ntpPage];

        DPCompactCommandBar.on = YES;
        DPCompactWithChat.on = YES;
        DPHideSetupSuggestions.on = YES;
        gHiddenSuggestionsHeight = 40;
        CHECK(fabs(DPCompactSize(ntpPanel, NSMakeSize(652, 160)).height - 61) < 0.01,
              "DPCompactSize collapses the empty gap and the hidden setup row on the New Tab bar to 61pt");
        ntpSug.frame = NSMakeRect(0, 60, 652, 80);
        ntpSug.intrinsicHeight = 80;
        CHECK(fabs(DPCompactSize(ntpPanel, NSMakeSize(652, 200)).height - 119) < 0.01,
              "DPCompactSize keeps the visible suggestion height when 1 setup row is collapsed and 1 real row shows");

        // Dia asks for the new size before the suggestions have shrunk: the old 120pt frame must not be read as hidden rows.
        DPHideSetupSuggestions.on = NO;
        gHiddenSuggestionsHeight = 0;
        ntpSug.frame = NSMakeRect(0, 60, 652, 120);
        ntpSug.intrinsicHeight = 40;
        CHECK(fabs(DPCompactSize(ntpPanel, NSMakeSize(652, 160)).height - 119) < 0.01,
              "DPCompactSize measures the visible rows Dia reports, not the taller frame it has not laid out yet");
        DPCompactCommandBar.on = NO;
        DPCompactWithChat.on = NO;
        ntpSug.frame = NSMakeRect(0, 60, 652, 40);
        ntpSug.intrinsicHeight = 40;

        // Hide Chat in Command Bar alone, with Compact Command Bar off: the chat row goes whole, Go with it, and the input keeps the line.
        DPHideCommandBarChat.on = YES;
        CHECK(DPCompactToolbar(ntpBar) == ntpToolbar, "Hide Chat in Command Bar compacts the New Tab bar with Compact Command Bar off");
        CHECK(DPInlineGo(ntpToolbar) == nil, "no Go is left beside the input while the chat row is hidden");
        CHECK(fabs(DPCompactSize(ntpPanel, NSMakeSize(652, 160)).height - 119) < 0.01,
              "Hide Chat in Command Bar trims the New Tab bar by the chat row alone");
        [ntpBar layout];
        CHECK(ntpGo.alphaValue == 0 && ntpLocked.alphaValue == 0, "Hide Chat in Command Bar hides every button in the row, Go included");
        CHECK(DPVerifyCommandBarLayout() == nil, "the bar verifies with its chat row hidden");
        DPHideCommandBarChat.on = NO;
        CHECK(DPCompactToolbar(ntpBar) == nil, "turning Hide Chat in Command Bar off puts the bar back");
        [ntpBar layout];
        CHECK(ntpGo.alphaValue == 1 && ntpLocked.alphaValue == 1, "turning Hide Chat in Command Bar off shows the chat row again");

        // Compact Command Bar off, Hide Setup Suggestions on: the page is trimmed by the setup rows alone, the bar says so,
        // and turning the tweak off puts the panel and the toolbar back even though the bar itself never changed size.
        DPHideSetupSuggestions.on = YES;
        gHiddenSuggestionsHeight = 40;
        [ntpPanel setFrameSize:NSMakeSize(652, 160)];
        CHECK(fabs(NSHeight(ntpPanel.frame) - 120) < 0.01, "Hide Setup Suggestions alone trims the New Tab panel to 120pt");
        ntpToolbar.frame = NSMakeRect(0, 100, 652, 60);
        [ntpBar layout];
        CHECK(fabs(NSMinY(ntpToolbar.frame) - 60) < 0.01, "the toolbar sits on the suggestions while the setup rows are hidden");
        CHECK(DPCompactCommandBar.verify(&DPCompactCommandBar) == nil,
              "Compact Command Bar verifies while it is off and another tweak trimmed the page");
        DPHideSetupSuggestions.on = NO;
        gHiddenSuggestionsHeight = 0;
        [ntpBar layout];
        CHECK(fabs(NSHeight(ntpPanel.frame) - 160) < 0.01, "turning Hide Setup Suggestions off restores the New Tab panel to 160pt");
        CHECK(fabs(NSMinY(ntpToolbar.frame) - 100) < 0.01, "and puts the toolbar back above the suggestions");
        CHECK(NSWidth(ntpBar.frame) == 652 && NSHeight(ntpBar.frame) == 160,
              "the command bar itself never changed size, so AppKit had nothing to lay out again");

        DPDragWindowFromPage.on = YES;
        [NSCursor.arrowCursor set];
        NSPanel *popoverWin = [[NSPanel alloc] initWithContentRect:NSMakeRect(-30000, -30000, 300, 300)
                                                         styleMask:NSWindowStyleMaskBorderless
                                                           backing:NSBackingStoreBuffered defer:NO];
        WebContentsHostView *popWeb = [[WebContentsHostView alloc] initWithFrame:popoverWin.contentView.bounds];
        [popoverWin.contentView addSubview:popWeb];
        NSEvent *popDown = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(100, 280) modifierFlags:0
                                             timestamp:1 windowNumber:popoverWin.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
        CHECK(DPDragMouse(popDown) == popDown && DPPressed == nil, "DragWindowFromPage ignores borderless popover windows");

        _TtC6Window14PlatformWindow *dragWin = DPMakeBrowserWindow(NO, YES);
        _TtC6Window14PlatformWindow *otherWin = DPMakeBrowserWindow(NO, YES);
        WebContentsHostView *dragWeb = [[WebContentsHostView alloc] initWithFrame:dragWin.contentView.bounds];
        [dragWin.contentView addSubview:dragWeb];
        NSEvent *winDown = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(100, 580) modifierFlags:0
                                             timestamp:2 windowNumber:dragWin.windowNumber context:nil eventNumber:2 clickCount:1 pressure:1];
        CHECK(DPDragMouse(winDown) == nil && DPPressed == winDown, "DragWindowFromPage captures drag start near top of titled browser page");

        NSEvent *crossDrag = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(120, 580) modifierFlags:0
                                               timestamp:3 windowNumber:otherWin.windowNumber context:nil eventNumber:3 clickCount:1 pressure:1];
        gWindowDragCalls = 0;
        CHECK(DPDragMouse(crossDrag) == crossDrag && DPPressed == nil && gWindowDragCalls == 0,
              "DragWindowFromPage ignores cross-window drag and clears DPPressed");

        CHECK(DPDragMouse(winDown) == nil && DPPressed == winDown, "captures drag start again");
        DPDragWindowFromPage.on = NO;
        DPDragWindowFromPage.apply(&DPDragWindowFromPage);
        CHECK(DPPressed == nil, "turning DragWindowFromPage off clears pending DPPressed event");

        DPDragWindowFromPage.on = YES;
        DPDragWindowFromPage.apply(&DPDragWindowFromPage);
        CHECK(DPDragMouse(winDown) == nil && DPPressed == winDown, "captures drag start for real drag");
        NSEvent *sameDrag = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(120, 580) modifierFlags:0
                                              timestamp:4 windowNumber:dragWin.windowNumber context:nil eventNumber:4 clickCount:1 pressure:1];
        CHECK(DPDragMouse(sameDrag) == nil && DPPressed == nil && gWindowDragCalls == 1,
              "same-window drag beyond slop starts performWindowDragWithEvent:");

        NSView *peek160 = [[peek160Cls alloc] initWithFrame:NSMakeRect(200, 100, 500, 400)];
        NSView *peek160Wrap = [[NSView alloc] initWithFrame:peek160.bounds];
        WebContentsHostView *peek160Web = [[WebContentsHostView alloc] initWithFrame:peek160Wrap.bounds];
        [peek160Wrap addSubview:peek160Web];
        [peek160 addSubview:peek160Wrap];
        [dragWin.contentView addSubview:peek160];
        NSEvent *peekDown = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(300, 480) modifierFlags:0
                                              timestamp:5 windowNumber:dragWin.windowNumber context:nil eventNumber:5 clickCount:1 pressure:1];
        NSEvent *peekDrag = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(320, 480) modifierFlags:0
                                              timestamp:6 windowNumber:dragWin.windowNumber context:nil eventNumber:6 clickCount:1 pressure:1];
        gWindowDragCalls = 0;
        CHECK(DPDragMouse(peekDown) == peekDown && DPPressed == nil && DPDragMouse(peekDrag) == peekDrag && gWindowDragCalls == 0,
              "DragWindowFromPage ignores Dia 1.60+ PeekHostView pages");

        CHECK(DPDragMouse(winDown) == nil && DPPressed == winDown, "regular tab page outside PeekHostView still captures drag start");
        CHECK(DPDragMouse(sameDrag) == nil && DPPressed == nil && gWindowDragCalls == 1,
              "regular tab page outside PeekHostView still starts performWindowDragWithEvent:");
        [peek160 removeFromSuperview];

        NSView *peek159 = [[peek159Cls alloc] initWithFrame:NSMakeRect(200, 100, 500, 400)];
        NSView *peek159Wrap = [[NSView alloc] initWithFrame:peek159.bounds];
        WebContentsHostView *peek159Web = [[WebContentsHostView alloc] initWithFrame:peek159Wrap.bounds];
        [peek159Wrap addSubview:peek159Web];
        [peek159 addSubview:peek159Wrap];
        [dragWin.contentView addSubview:peek159];
        gWindowDragCalls = 0;
        CHECK(DPDragMouse(peekDown) == peekDown && DPPressed == nil && DPDragMouse(peekDrag) == peekDrag && gWindowDragCalls == 0,
              "DragWindowFromPage ignores Dia 1.59 WorkspacePeekHostView pages");

        CHECK(DPDragMouse(winDown) == nil && DPPressed == winDown, "regular tab page outside WorkspacePeekHostView still captures drag start");
        CHECK(DPDragMouse(sameDrag) == nil && DPPressed == nil && gWindowDragCalls == 1,
              "regular tab page outside WorkspacePeekHostView still starts performWindowDragWithEvent:");
        [peek159 removeFromSuperview];

        CHECK(DPDragWindowFromPage.verify(&DPDragWindowFromPage) == nil, "DragWindowFromPage verify passes while on and synced");
        DPDragWindowFromPage.on = NO;
        CHECK(DPDragWindowFromPage.verify(&DPDragWindowFromPage) != nil, "DragWindowFromPage verify fails if monitor stays running while off");
        DPDragWindowFromPage.apply(&DPDragWindowFromPage);
        CHECK(DPDragWindowFromPage.verify(&DPDragWindowFromPage) == nil, "DragWindowFromPage verify passes while off and synced");
        DPDragWindowFromPage.on = YES;
        CHECK(DPDragWindowFromPage.verify(&DPDragWindowFromPage) != nil, "DragWindowFromPage verify fails if monitor isn't running while on");
        DPDragWindowFromPage.on = NO;
        DPDragWindowFromPage.apply(&DPDragWindowFromPage);
        // #621: a toolbar hit test runs on every mouse move; it must not rescan every button's accessibility label.
        [gFakeDefaults setBool:NO forKey:@"commandBarChatLocked"];
        DPCompactWithChat.on = NO;
        DPCompactCommandBar.on = YES;
        _TtC15BoostCommandBar8RootView *hitRoot = [[_TtC15BoostCommandBar8RootView alloc] initWithFrame:NSMakeRect(0, 0, 600, 120)];
        NSView *hitMid = [[NSView alloc] initWithFrame:hitRoot.bounds];
        _TtC15BoostCommandBar11ToolbarView *hitToolbar = [[_TtC15BoostCommandBar11ToolbarView alloc] initWithFrame:NSMakeRect(0, 80, 600, 40)];
        _TtC15BoostCommandBar13ToolbarButton *hitA = [[_TtC15BoostCommandBar13ToolbarButton alloc] initWithFrame:NSMakeRect(0, 0, 40, 40)];
        _TtC15BoostCommandBar13ToolbarButton *hitB = [[_TtC15BoostCommandBar13ToolbarButton alloc] initWithFrame:NSMakeRect(48, 0, 40, 40)];
        NSStackView *hitStack = [NSStackView stackViewWithViews:@[ hitA, hitB ]];
        hitStack.frame = NSMakeRect(0, 0, 600, 40);
        [hitToolbar addSubview:hitStack];
        [hitMid addSubview:hitToolbar];
        [hitRoot addSubview:hitMid];
        [pop addSubview:hitRoot];
        hitA.accessibilityLabel = @"Add files";
        hitB.accessibilityLabel = @"Dictation";
        gLabelReads = 0;
        for (int i = 0; i < 500; i++) [hitToolbar hitTest:NSMakePoint(20, 100)];
        CHECK(gLabelReads == 2, "500 mouse-move hit tests read the buttons' labels once, not once per move");
        [hitA setAccessibilityLabel:@"Add files only available when you have chat usage"];
        CHECK([gFakeDefaults boolForKey:@"commandBarChatLocked"] && DPCompactToolbar(hitRoot) == hitToolbar,
              "a new label still tells the toolbar the chat is locked");
        CHECK([hitToolbar hitTest:NSMakePoint(60, 100)] != nil, "Go still takes clicks while the bar is only compact");
        DPHideCommandBarChat.on = YES;
        CHECK([hitToolbar hitTest:NSMakePoint(60, 100)] == nil && [hitToolbar hitTest:NSMakePoint(20, 100)] == nil,
              "the hidden chat row takes no clicks, Go's included");
        DPHideCommandBarChat.on = NO;
        hitA.accessibilityLabel = @"Add files";
        [gFakeDefaults setBool:NO forKey:@"commandBarChatLocked"];
        [hitRoot removeFromSuperview];

        // #622: the background tile repaints on every resize frame; a pass with nothing new must not touch the effects.
        _TtC6Window14PlatformWindow *tileWin = DPMakeBrowserWindow(NO, NO);
        gFakeWindows = @[ tileWin ];
        DPWindowMaterial.on = YES;
        gMaterialChoice = @"material.7";
        NSView *tileHost = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        DPCountingEffect *tileEffect = [[DPCountingEffect alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        _TtC15WindowTreatment31WindowBackgroundOverlayTintView *tileTint =
            [[_TtC15WindowTreatment31WindowBackgroundOverlayTintView alloc] initWithFrame:tileHost.bounds];
        _TtC5ARCUI19BackgroundColorView *tileWash = [[_TtC5ARCUI19BackgroundColorView alloc] initWithFrame:tileTint.bounds];
        NSView *tile = [[tileCls alloc] initWithFrame:tileTint.bounds];
        [tileTint addSubview:tileWash];
        [tileTint addSubview:tile];
        [tileHost addSubview:tileTint];
        [tileWin.contentView addSubview:tileEffect];
        [tileWin.contentView addSubview:tileHost];
        [tile updateLayer];
        DPDrainMainQueue(0.05);
        CHECK(tileWash.hidden && tileEffect.material == NSVisualEffectMaterialSidebar,
              "WindowMaterial applies to the tint a background tile finds, even before the theme frame lays out");
        gMaterialReads = 0;
        for (int i = 0; i < 100; i++) [tile updateLayer];
        DPDrainMainQueue(0.05);
        CHECK(gMaterialReads == 0, "100 tile repaints with nothing new never re-read the sidebar's effects");
        gMaterialChoice = @"material.9";
        [tile updateLayer];
        DPDrainMainQueue(0.05);
        CHECK(gMaterialReads > 0 && tileEffect.material == 9, "a new choice is applied");
        gMaterialChoice = @"material.7";
        DPWindowMaterial.on = NO;
        [tile updateLayer];
        DPDrainMainQueue(0.05);
        [tileWin close];
        (void)gIsPrivate;

        if (failures) return 1;
        puts("PASS: WindowCorners, WindowMaterial, PrivateWindowTheme, HideTrafficLights, WindowControlsInSidebar, HideTabParked, CompactCommandBar, DragWindowFromPage checks");
    }
    return 0;
}
