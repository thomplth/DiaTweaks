#import "Patches/Peek/Peek.h"
#import "Patches/PeekAnimation/PeekAnimation.h"
#import "Patches/PeekChat/PeekChat.h"
#import <Carbon/Carbon.h>
#import <objc/runtime.h>
#import "peek-classes.h"

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

static int gChatMenuTriggers, gChatButtonClicks;

@interface _TtC11Attachments18AttachmentCellView : NSView {
@public
    id viewModel;
    NSImageView *$__lazy_storage_$_iconView;
    NSTextField *$__lazy_storage_$_titleView;
    NSTextField *$__lazy_storage_$_subtitleView;
}
@end
@implementation _TtC11Attachments18AttachmentCellView
- (void)prepareForReuse {}
@end

@interface ArcWebContents : NSObject <DPPeekPage>
@property (nonatomic, copy) NSString *tag, *title, *selectedText, *inputEvent, *contentsMimeType, *rootFrameAccessibilityTreeId;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, strong) id favicon, pdfController;
@property (nonatomic, strong) NSView *nativeView;
@property (nonatomic, weak) id topBandDelegate;
@property (nonatomic) BOOL isLoading;
@property (nonatomic) int closes;
- (void)executeJavascript:(NSString *)script reason:(NSString *)reason completion:(void (^)(NSString *result, BOOL ok))completion;
- (void)executeJavascript:(NSString *)script completion:(void (^)(NSString *result, BOOL ok))completion;
- (void)captureViewport:(void (^)(NSString *tag))completion;
- (void)captureFullPage:(void (^)(NSString *tag))completion;
- (void)captureRegion:(CGRect)region completion:(void (^)(NSString *tag, CGRect rect))completion;
- (id)accessibilityTreeForTreeId:(NSString *)treeId;
@end

@implementation ArcWebContents
- (NSView *)createPaneHostView { return [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)]; }
- (void)setTopBandColorDelegate:(id)delegate { self.topBandDelegate = delegate; }
- (void)attachToPaneHostView:(NSView *)host {}
- (void)detachFromPaneHostView:(NSView *)host {}
- (void)close { self.closes++; }
- (id)navigationController { return self; }
- (id)load:(NSURL *)url initiatorOrigin:(NSURL *)origin { self.url = url; return nil; }
- (void)executeJavascript:(NSString *)script reason:(NSString *)reason completion:(void (^)(NSString *, BOOL))completion {
    if (completion) completion([NSString stringWithFormat:@"%@:%@:%@", self.tag, reason ?: @"", script ?: @""], YES);
}
- (void)executeJavascript:(NSString *)script completion:(void (^)(NSString *, BOOL))completion {
    if (completion) completion([NSString stringWithFormat:@"%@:%@", self.tag, script ?: @""], YES);
}
- (void)captureViewport:(void (^)(NSString *))completion { if (completion) completion(self.tag); }
- (void)captureFullPage:(void (^)(NSString *))completion { if (completion) completion(self.tag); }
- (void)captureRegion:(CGRect)region completion:(void (^)(NSString *, CGRect))completion { if (completion) completion(self.tag, region); }
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"identifier"] ? self.identifier : nil; }
- (id)accessibilityTreeForTreeId:(NSString *)treeId { return [NSString stringWithFormat:@"%@:%@", self.tag, treeId]; }
@end

static ArcWebContents *gExtractProbe;
static NSString *gProbeTitle, *gProbeURL;
static id gProbeFavicon;

@interface ArcBrowserContextPageContentExtraction : NSObject
- (void)getExtractedContentForWebContents:(ArcWebContents *)webContents completion:(void (^)(NSDictionary *content))completion;
@end

@implementation ArcBrowserContextPageContentExtraction
- (void)getExtractedContentForWebContents:(ArcWebContents *)webContents completion:(void (^)(NSDictionary *))completion {
    if (gExtractProbe) {
        gProbeTitle = gExtractProbe.title;
        gProbeURL = gExtractProbe.url.absoluteString;
        gProbeFavicon = gExtractProbe.favicon;
    }
    NSDictionary *content = @{@"tag": webContents.tag ?: @"", @"url": webContents.url.absoluteString ?: @""};
    if (completion) completion(content);
}
@end

@interface ArcBrowserContext : NSObject
- (id)createWebContents:(id)config;
@end
@implementation ArcBrowserContext
- (id)createWebContents:(id)config {
    ArcWebContents *page = [ArcWebContents new];
    page.tag = @"warm";
    page.identifier = NSUUID.UUID.UUIDString;
    return page;
}
@end

@interface ArcWebContentsConfiguration : NSObject
@end
@implementation ArcWebContentsConfiguration
@end

@interface ArcBrowser : ArcBrowserContext
@end
@implementation ArcBrowser
@end

@interface _TtC3ADK18WebContentChromium : NSObject
@property (nonatomic) NSInteger creations;
@property (nonatomic, weak) id lastSource, lastPage;
- (void)webContents:(id)webContents didCreateNewWebContent:(id)newWebContent targetURL:(NSURL *)url disposition:(NSInteger)disposition;
- (void)webContents:(id)page finalizeDiscardRequest:(BOOL)discarded;
@end
@implementation _TtC3ADK18WebContentChromium
- (void)webContents:(id)webContents didCreateNewWebContent:(id)newWebContent targetURL:(NSURL *)url disposition:(NSInteger)disposition {
    self.creations++;
    self.lastSource = webContents;
    self.lastPage = newWebContent;
}
- (void)webContents:(id)page finalizeDiscardRequest:(BOOL)discarded {}
@end

@interface _TtC13NavigationBar26NavigationBarCapsuleButton : NSButton
@end
@implementation _TtC13NavigationBar26NavigationBarCapsuleButton
@end

@interface DPMenuTarget : NSObject
@end
@implementation DPMenuTarget
- (void)toggleChat:(id)sender { gChatMenuTriggers++; }
- (void)didClickAskButton:(id)sender { gChatButtonClicks++; }
@end

@interface DPKVOCounter : NSObject
@property (nonatomic) int selectedHits, inputHits;
@property (nonatomic, copy) NSString *lastSeenSelected;
@end
@implementation DPKVOCounter
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if ([keyPath isEqualToString:@"selectedText"]) {
        self.selectedHits++;
        self.lastSeenSelected = [(ArcWebContents *)object selectedText];
    } else if ([keyPath isEqualToString:@"inputEvent"]) {
        self.inputHits++;
    }
}
@end

@interface DPTitleReader : NSObject
@property (nonatomic) int titleHits, urlHits, faviconHits;
@end
@implementation DPTitleReader
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if ([keyPath isEqualToString:@"title"]) self.titleHits++;
    else if ([keyPath isEqualToString:@"url"]) self.urlHits++;
    else if ([keyPath isEqualToString:@"favicon"]) self.faviconHits++;
}
@end

@interface DPTestPeekHostView : NSView {
@public
#ifdef DP_TEST_DIA_161
    NSView *$__lazy_storage_$_transitionView, *$__lazy_storage_$_cardView, *$__lazy_storage_$_contentContainerView, *$__lazy_storage_$_transitionSourceImageView,
        *contentView;
    NSRect expandedFrame, sourceRectInWindow;
    CGFloat sourceCornerRadius, dismissalProgress;
    NSInteger animationGeneration;
    BOOL isExpanded, isAnimating;
#else
    NSView *transitionView, *cardView, *contentContainerView, *transitionSourceImageView, *contentView;
    NSRect expandedFrame, sourceRectInWindow;
    CGFloat sourceCornerRadius, dismissalProgress;
    NSInteger animationGeneration;
    BOOL expanded, isAnimating;
#endif
}
@end

static int gLayouts;

@implementation DPTestPeekHostView
- (void)layout { gLayouts++; [super layout]; }
- (void)cancelOperation:(id)sender {}
@end

@interface DPTestPeekViewController : NSViewController {
  @public
    BOOL hasPresented, isDismissing;
}
@end
@implementation DPTestPeekViewController
@end

@interface _TtC11ContentPane15ContentPaneView : NSView
@end
@implementation _TtC11ContentPane15ContentPaneView
@end

@interface _TtC5ARCUI24SplitViewContentPaneView : NSView
@end
@implementation _TtC5ARCUI24SplitViewContentPaneView
@end

@interface DPPaneTarget : NSObject
@property (nonatomic) int clicks;
@end
@implementation DPPaneTarget
- (void)didClickAskButton:(id)sender { self.clicks++; }
@end

static int gOffMainWrites;

// Counts the chip text Peek writes from anywhere but the main thread, where AppKit forbids it.
@interface DPChipField : NSTextField
@end
@implementation DPChipField
- (void)setStringValue:(NSString *)value {
    if (!NSThread.isMainThread) __atomic_fetch_add(&gOffMainWrites, 1, __ATOMIC_RELAXED);
    [super setStringValue:value];
}
@end

@interface DPNilField : NSTextField
@end
@implementation DPNilField
- (NSString *)stringValue { return nil; }
@end

typedef DPTestPeekHostView Host;

DPPatch DPPeek = { .on = NO }, DPPeekPinnedLinks = { .on = NO }, DPPeekAnimation = { .on = NO };

static ArcBrowser *gBrowser;
id DPBrowserOfWindow(NSWindow *window) { return gBrowser; }
double DPPeekDarkness(void) { return 0.45; }
double DPPeekResponse(void) { return 0.05; }
BOOL DPPeekGenie(void) { return NO; }
BOOL DPPeekShowsToolbar(void) { return NO; }
NSView *DPPeekControls(id target, SEL action) { return [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 28, 100)]; }
void DPPeekAddToolbar(DPPeekCard *peek) {}
CGFloat DPPeekToolbarInset(DPPeekCard *peek) { return 0; }
void DPPeekPlaceToolbar(DPPeekCard *peek) {}
void DPPeekNavigate(id page, DPPeekStep step) {}
void DPPeekEditToolbarAddress(DPPeekCard *peek) {}
BOOL DPPeekCopyURL(DPPeekCard *peek, NSEvent *event) { return NO; }
BOOL DPPeekZoomShortcut(DPPeekCard *peek, NSEvent *event) { return NO; }
BOOL DPPeekFindShortcut(DPPeekCard *peek, NSEvent *event, NSEventModifierFlags mods) { return NO; }
BOOL DPPeekHideFind(DPPeekCard *peek) { return NO; }
void DPPeekLayoutHints(NSView *controls, CGFloat availableRight) {}
void DPPeekResetControlHints(NSView *controls) {}
void DPPeekHideDragZone(void) {}
CATransform3D DPPeekScaled(NSView *view, CGFloat scale) { return CATransform3DIdentity; }
static NSString *gActiveTabID;
id DPScriptWindow(NSWindow *window) { return nil; }
NSString *DPTabID(id tab) { return nil; }
NSString *DPActiveTabIDIn(id scriptWindow) { return gActiveTabID; }
NSString *DPActiveTabID(NSWindow *window) { return gActiveTabID; }
static NSMutableArray<void (^)(void)> *gLaunchBlocks;
void DPOnLaunch(void (^block)(void)) {
    if (!gLaunchBlocks) gLaunchBlocks = [NSMutableArray array];
    [gLaunchBlocks addObject:[block copy]];
}
static void DPFinishLaunch(void) {
    NSArray<void (^)(void)> *blocks = [gLaunchBlocks copy];
    [gLaunchBlocks removeAllObjects];
    for (void (^block)(void) in blocks) block();
}

// Settings and the hover monitor live in files this harness doesn't compile.
// There are no tab rows here for a 👀 to land on.
double DPPeekSetting(NSString *key, double fallback) { return fallback; }
NSView *DPPeekSwitchRow(NSString *title, NSString *detail, NSString *key, double fallback, void (*changed)(void)) { return [NSView new]; }
void DPPeekSyncHoverMonitor(void) {}

double DPNativePeekDarkness(void) { return 0; }
void DPPeekRetarget(NSView *host, DPPeekHostInfo *info, DPPeekState *state) {}

BOOL DPEventIsKey(NSEvent *event, NSString *key) {
    return [event.charactersIgnoringModifiers.lowercaseString isEqualToString:key.lowercaseString];
}

BOOL DPPeekIsShortcut(NSEvent *event, NSMenuItem *item) {
    if (!item.keyEquivalent.length) return NO;
    NSEventModifierFlags mask = NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift;
    return [event.charactersIgnoringModifiers.lowercaseString isEqualToString:item.keyEquivalent.lowercaseString] &&
           (event.modifierFlags & mask) == (item.keyEquivalentModifierMask & mask);
}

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
#import "Patches/PeekAnimation/Host.m"
#import "Patches/PeekChat/PeekChat.m"
#import "Patches/PeekTabIndicator/PeekTabIndicator.m"
#import "Patches/PeekPreload/PeekPreload.m"

static NSEvent *MakeKeyEvent(NSWindow *window, NSString *chars, unsigned short code, NSEventModifierFlags mods) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:mods timestamp:0
                        windowNumber:window.windowNumber context:nil characters:chars charactersIgnoringModifiers:chars
                           isARepeat:NO keyCode:code];
}

static _TtC11Attachments18AttachmentCellView *MakeChip(NSWindow *window, NSString *title, NSString *subtitle, NSImage *icon) {
    _TtC11Attachments18AttachmentCellView *chip = [[_TtC11Attachments18AttachmentCellView alloc] initWithFrame:NSMakeRect(0, 0, 184, 54)];
    chip->$__lazy_storage_$_titleView = [[DPChipField alloc] initWithFrame:NSMakeRect(0, 0, 120, 16)];
    chip->$__lazy_storage_$_subtitleView = [[DPChipField alloc] initWithFrame:NSMakeRect(0, 0, 120, 14)];
    chip->$__lazy_storage_$_iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 16, 16)];
    for (NSView *part in @[ chip->$__lazy_storage_$_titleView, chip->$__lazy_storage_$_subtitleView, chip->$__lazy_storage_$_iconView ])
        [chip addSubview:part];
    chip->$__lazy_storage_$_titleView.stringValue = title;
    chip->$__lazy_storage_$_subtitleView.stringValue = subtitle;
    chip->$__lazy_storage_$_iconView.image = icon;
    [window.contentView addSubview:chip];
    return chip;
}

static BOOL ChipShows(_TtC11Attachments18AttachmentCellView *chip, NSString *title, NSString *subtitle, NSImage *icon) {
    return [chip->$__lazy_storage_$_titleView.stringValue isEqualToString:title] &&
           [chip->$__lazy_storage_$_subtitleView.stringValue isEqualToString:subtitle] &&
           (!icon || chip->$__lazy_storage_$_iconView.image == icon);
}

static char gHostControllerKey;

// Dia's views are only found in windows that are on screen.
@interface DPShownWindow : NSWindow
@end
@implementation DPShownWindow
- (BOOL)isVisible { return YES; }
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

static Host *MakeHost(NSWindow *window, ArcWebContents *page) {
    Host *host = [[Host alloc] initWithFrame:window.contentView.bounds];
    DPTestHostTransition(host) = [[NSView alloc] initWithFrame:host.bounds];
    DPTestHostCard(host) = [[NSView alloc] initWithFrame:host.bounds];
    DPTestHostContainer(host) = [[NSView alloc] initWithFrame:host.bounds];
    DPTestHostSource(host) = [[NSView alloc] initWithFrame:host.bounds];
    host->expandedFrame = NSMakeRect(40, 40, 700, 480);
    for (NSView *part in @[ DPTestHostTransition(host), DPTestHostCard(host), DPTestHostContainer(host), DPTestHostSource(host) ]) [host addSubview:part];
    DPTestPeekViewController *controller = [DPTestPeekViewController new];
    controller.view = host;
    host.nextResponder = controller;
    objc_setAssociatedObject(host, &gHostControllerKey, controller, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    page.nativeView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
    [DPTestHostContainer(host) addSubview:page.nativeView];
    [window.contentView addSubview:host];
    return host;
}

static ArcWebContents *MakePage(NSString *tag, NSString *title, NSString *domain, NSString *selection) {
    ArcWebContents *page = [ArcWebContents new];
    page.tag = tag;
    page.identifier = NSUUID.UUID.UUIDString;
    page.title = title;
    page.url = [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/page", domain]];
    page.selectedText = selection;
    page.contentsMimeType = @"text/html";
    page.pdfController = [NSString stringWithFormat:@"%@-pdf", tag];
    page.rootFrameAccessibilityTreeId = [NSString stringWithFormat:@"%@-root", tag];
    DPPeekTrackPage(page);  // Peek.m tracks every page Dia creates; the harness has to stand in for that.
    return page;
}

static NSWindow *MakeShownWindow(void) {
    NSWindow *window = [[DPShownWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 1200, 800)
                                                        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    return window;
}

// A tab's page in a pane of its own, as Dia lays one out.
static ArcWebContents *MakeTab(NSView *container, NSString *tag, NSString *domain, NSString *selection) {
    ArcWebContents *tab = MakePage(tag, [NSString stringWithFormat:@"Tab %@", tag], domain, selection);
    tab.nativeView = [[NSView alloc] initWithFrame:container.bounds];
    [container addSubview:tab.nativeView];
    return tab;
}

// Dia mounting a page into a Peek that is already open.
static void MountPage(Host *host, ArcWebContents *page) {
    page.nativeView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
    [DPTestHostContainer(host) addSubview:page.nativeView];
    [page attachToPaneHostView:DPTestHostContainer(host)];
}

static NSString *ExtractTag(ArcWebContents *page) {
    ArcBrowserContextPageContentExtraction *extractor = [ArcBrowserContextPageContentExtraction new];
    __block NSString *tag = nil;
    [extractor getExtractedContentForWebContents:page completion:^(NSDictionary *content) { tag = content[@"tag"]; }];
    return tag;
}

static int RunColdLaunchTest(void) {
    [NSApplication sharedApplication];
    CHECK(DPTestPeekNamesOnly(YES), "cold launch: only this Dia's Peek classes are registered");
    gBrowser = [ArcBrowser new];
    // Mirror DPLoadPatches() when peekChat was already enabled in NSUserDefaults and legacy peek is off.
    DPPeek.on = NO;
    DPPeekChat.on = YES;
    DPPeekInstallPages();
    DPPeekInstallChatContext();
    DPPeekChat.install();
    CHECK(DPPeekChat.verify(&DPPeekChat) == nil, "cold launch with peekChat on hooks ArcWebContents chat context at install without apply");
    DPFinishLaunch();
    CHECK(DPPeekChat.verify(&DPPeekChat) == nil, "cold launch with peekChat on still verifies clean after launch without apply");

    NSWindow *win = MakeShownWindow();
    _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:win.contentView.bounds];
    [win.contentView addSubview:pane];
    ArcWebContents *origin = MakeTab(pane, @"cold-origin", @"cold-origin.example", @"cold-origin-selection");
    ArcWebContents *peekPage = MakePage(@"cold-peek", @"Cold Peek", @"cold-peek.example", @"cold-peek-selection");
    gActiveTabID = origin.identifier;
    _TtC3ADK18WebContentChromium *webChromium = [_TtC3ADK18WebContentChromium new];
    [webChromium webContents:origin didCreateNewWebContent:peekPage targetURL:peekPage.url disposition:DPPeekDisposition];
    Host *host = MakeHost(win, peekPage);
    DPTestHostExpanded(host) = YES;
    [host layout];
    DrainMain();
    CHECK([ExtractTag(origin) isEqualToString:@"cold-peek"], "cold-launched peekChat routes page extraction without calling apply");
    CHECK([origin.selectedText isEqualToString:@"cold-peek-selection"], "cold-launched peekChat routes selectedText without calling apply");
    [host removeFromSuperview];
    [win close];
    return failures ? 1 : 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1 && strcmp(argv[1], "--cold-launch") == 0) return RunColdLaunchTest();
        [NSApplication sharedApplication];
        CHECK(DPTestPeekNamesOnly(YES), "only this Dia's Peek classes are registered");
        gBrowser = [ArcBrowser new];
        DPPeekInstallPages();
        DPPeekInstallChatContext();
        // Install in Dia's order: Preload Peek on Hover is installLate, so it goes after the other two.
        DPPeekChat.install();
        DPPeekTabIndicator.install();
        DPPeekPreload.install();
        CHECK(!DPPeekChat.unavailable && !DPPeekTabIndicator.unavailable && !DPPeekPreload.unavailable, "the fake Dia has everything the three tweaks read");
        Class delegateClass = objc_getClass(DPDiaWebContent), pageClass = objc_getClass(DPDiaWebContents);
        SEL created = @selector(webContents:didCreateNewWebContent:targetURL:disposition:);
        BOOL (^hooked)(void) = ^BOOL {
            return DPIsHooked(delegateClass, created, (IMP)DPWebContent_didCreate) && DPIsHooked(delegateClass, created, (IMP)DPPeekTabIndicatorCreate) &&
                   DPIsHooked(delegateClass, created, (IMP)DPPreload_didCreate) && DPIsHooked(pageClass, @selector(close), (IMP)DPWebContents_close) &&
                   DPIsHooked(pageClass, @selector(close), (IMP)DPPeekTabIndicatorPage_close) &&
                   DPIsHooked(delegateClass, @selector(webContents:finalizeDiscardRequest:), (IMP)DPPeekTabIndicatorDiscard);
        };
        CHECK(hooked(), "the three tweaks hook Dia's pages and delegate when they install, not when Dia has launched");
        CHECK(class_getMethodImplementation(delegateClass, created) == (IMP)DPPreload_didCreate,
              "Preload Peek on Hover is outermost on a new page, so it swaps its warm page in before the others look");
        CHECK(DPPeekPreload.verify(&DPPeekPreload) == nil, "Preload's verify passes before Dia has launched");
        DPFinishLaunch();
        CHECK(hooked() && class_getMethodImplementation(delegateClass, created) == (IMP)DPPreload_didCreate,
              "Dia launching hooks nothing twice and leaves Preload outermost");
        DPPeekChat.apply(&DPPeekChat);
        CHECK(DPPeekChat.verify(&DPPeekChat) == nil, "verify is clean while the tweak is off");
        CHECK(DPPeekTabIndicator.verify(&DPPeekTabIndicator) == nil && DPPeekPreload.verify(&DPPeekPreload) == nil, "the other two verify clean while they are off");

        DPMenuTarget *menuTarget = [DPMenuTarget new];
        NSMenu *mainMenu = [NSMenu new];
        NSMenuItem *appRoot = [[NSMenuItem alloc] initWithTitle:@"Dia" action:nil keyEquivalent:@""];
        appRoot.submenu = [[NSMenu alloc] initWithTitle:@"Dia"];
        [mainMenu addItem:appRoot];
        NSMenuItem *chatRoot = [[NSMenuItem alloc] initWithTitle:@"Chat" action:nil keyEquivalent:@""];
        NSMenu *chatMenu = [[NSMenu alloc] initWithTitle:@"Chat"];
        NSMenuItem *toggleChatItem = [[NSMenuItem alloc] initWithTitle:@"Chat…" action:@selector(toggleChat:) keyEquivalent:@"e"];
        toggleChatItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
        toggleChatItem.target = menuTarget;
        [chatMenu addItem:toggleChatItem];
        chatRoot.submenu = chatMenu;
        [mainMenu addItem:chatRoot];
        NSApp.mainMenu = mainMenu;

        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 1200, 800)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSView *pageContainer = [[NSView alloc] initWithFrame:window.contentView.bounds];
        [window.contentView addSubview:pageContainer];

        _TtC13NavigationBar26NavigationBarCapsuleButton *chatBtn =
            [[_TtC13NavigationBar26NavigationBarCapsuleButton alloc] initWithFrame:NSMakeRect(1100, 700, 60, 28)];
        chatBtn.title = @"Chat";
        chatBtn.target = menuTarget;
        chatBtn.action = @selector(didClickAskButton:);
        [pageContainer addSubview:chatBtn];

        ArcWebContents *origin = MakePage(@"origin", @"Origin Article", @"origin.example", @"origin-selection");
        origin.nativeView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 1000, 700)];
        [pageContainer addSubview:origin.nativeView];
        ArcWebContents *other = MakePage(@"other", @"Other Article", @"other.example", @"other-selection");
        other.nativeView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
        [pageContainer addSubview:other.nativeView];
        ArcWebContents *peekPage = MakePage(@"peek", @"Peek Article", @"peek.example", @"peek-selection");
        NSImage *peekIcon = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
        peekPage.favicon = peekIcon;
        gActiveTabID = origin.identifier;
        gExtractProbe = nil;

        _TtC3ADK18WebContentChromium *webChromium = [_TtC3ADK18WebContentChromium new];
        [webChromium webContents:origin didCreateNewWebContent:peekPage targetURL:peekPage.url disposition:DPPeekDisposition];
        CHECK(webChromium.creations == 1, "the web content hook calls through to Dia's own disposition handling");

        Host *host = MakeHost(window, peekPage);
        DPTestHostExpanded(host) = YES;

        ArcBrowserContextPageContentExtraction *extractor = [ArcBrowserContextPageContentExtraction new];
        __block NSDictionary *extracted = nil;
        void (^extractOrigin)(void) = ^{ [extractor getExtractedContentForWebContents:origin completion:^(NSDictionary *c) { extracted = c; }]; };

        NSImage *originIcon = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
        _TtC11Attachments18AttachmentCellView *chip = MakeChip(window, origin.title, @"origin.example", originIcon);
        _TtC11Attachments18AttachmentCellView *pdfChip = MakeChip(window, @"report.pdf", @"PDF Document", nil);
        _TtC11Attachments18AttachmentCellView *mentionChip = MakeChip(window, other.title, @"other.example", nil);
        [chip layout];
        [pdfChip layout];
        [mentionChip layout];

        DPKVOCounter *kvo = [DPKVOCounter new];
        DPTitleReader *reader = [DPTitleReader new];
        for (NSString *key in @[ @"selectedText", @"inputEvent" ]) [origin addObserver:kvo forKeyPath:key options:0 context:NULL];
        for (NSString *key in @[ @"title", @"url", @"favicon" ]) [origin addObserver:reader forKeyPath:key options:0 context:NULL];

        // Off: the tweak must not touch a single chip or route a single read.
        CHECK(!DPPeekChat.on, "AI Side Chat in Peek is off by default");
        extractOrigin();
        [host layout];
        CHECK(extracted != nil && [extracted[@"tag"] isEqualToString:@"origin"], "with the tweak off, extraction reads the origin tab");
        CHECK([origin.selectedText isEqualToString:@"origin-selection"], "with the tweak off, selectedText reads the origin tab");
        CHECK([chip->$__lazy_storage_$_titleView.stringValue isEqualToString:@"Origin Article"] &&
              [chip->$__lazy_storage_$_subtitleView.stringValue isEqualToString:@"origin.example"] &&
              chip->$__lazy_storage_$_iconView.image == originIcon, "with the tweak off, the composer chip stays on the origin tab");
        CHECK([pdfChip->$__lazy_storage_$_titleView.stringValue isEqualToString:@"report.pdf"], "with the tweak off, a PDF chip stays untouched");

        // Turning it on with Peek already open attaches straight away, without waiting for a layout.
        DPPeekChat.on = YES;
        DPPeekChat.apply(&DPPeekChat);
        CHECK(DPPeekChat.verify(&DPPeekChat) == nil, "verify is clean while the tweak is on");
        CHECK(ChipShows(chip, @"Peek Article", @"peek.example", peekIcon),
              "turning the tweak on with a native Peek already open swaps the composer chip to the Peek page");
        extractOrigin();
        CHECK([extracted[@"tag"] isEqualToString:@"peek"] && [extracted[@"url"] isEqualToString:@"https://peek.example/page"],
              "page extraction routes from the origin tab to the page open in Peek");
        CHECK([pdfChip->$__lazy_storage_$_titleView.stringValue isEqualToString:@"report.pdf"] &&
              [pdfChip->$__lazy_storage_$_subtitleView.stringValue isEqualToString:@"PDF Document"],
              "a PDF attachment chip is never mistaken for the current page");
        CHECK(ChipShows(mentionChip, @"Other Article", @"other.example", nil),
              "an @-mentioned tab chip keeps its own title and domain while Peek is open");

        __block NSString *jsReason = nil, *jsPlain = nil, *viewport = nil;
        [origin executeJavascript:@"outerHTML" reason:@"chat" completion:^(NSString *r, BOOL ok) { jsReason = r; }];
        [origin executeJavascript:@"title" completion:^(NSString *r, BOOL ok) { jsPlain = r; }];
        [origin captureViewport:^(NSString *tag) { viewport = tag; }];
        CHECK([jsReason isEqualToString:@"peek:chat:outerHTML"], "executeJavascript:reason:completion: runs in the Peek page");
        CHECK([jsPlain isEqualToString:@"peek:title"], "executeJavascript:completion: runs in the Peek page");
        CHECK([origin.selectedText isEqualToString:@"peek-selection"], "selectedText reads the Peek page");
        CHECK([viewport isEqualToString:@"peek"], "captureViewport captures the Peek page");
        CHECK([origin.contentsMimeType isEqualToString:@"text/html"] && [origin.pdfController isEqual:@"peek-pdf"] &&
              [origin.rootFrameAccessibilityTreeId isEqualToString:@"peek-root"],
              "mime type, PDF controller and accessibility root follow the Peek page");
        CHECK([[origin accessibilityTreeForTreeId:@"t1"] isEqualToString:@"peek:t1"], "the accessibility tree follows the Peek page");
        CHECK([origin.title isEqualToString:@"Origin Article"] && [origin.url.absoluteString isEqualToString:@"https://origin.example/page"],
              "reads outside extraction still see the origin tab's title and URL");

        gExtractProbe = origin;
        extractOrigin();
        gExtractProbe = nil;
        CHECK([gProbeTitle isEqualToString:@"Peek Article"] && [gProbeURL isEqualToString:@"https://peek.example/page"] &&
              gProbeFavicon == peekIcon, "the assistant's capture reads the Peek page title, URL and favicon off the origin tab");

        CHECK(kvo.selectedHits >= 1 && [kvo.lastSeenSelected isEqualToString:@"peek-selection"],
              "attaching Peek notifies the origin tab's selection so the chip and prompt context refresh");
        int titleHits = reader.titleHits, urlHits = reader.urlHits, iconHits = reader.faviconHits;
        peekPage.selectedText = @"highlighted-in-peek";
        peekPage.title = @"Peek Article Two";
        CHECK(kvo.selectedHits >= 2 && [kvo.lastSeenSelected isEqualToString:@"highlighted-in-peek"],
              "changing the selection inside Peek bumps the origin tab's KVO");
        CHECK(reader.titleHits > titleHits && reader.urlHits > urlHits && reader.faviconHits > iconHits,
              "navigating inside Peek re-notifies the origin tab's title, URL and favicon");
        [chip layout];
        CHECK([chip->$__lazy_storage_$_titleView.stringValue isEqualToString:@"Peek Article Two"],
              "a navigation inside Peek re-labels the composer chip");

        // A split-pane link knows its exact origin from the disposition-11 creation, not from the active tab.
        gActiveTabID = other.identifier;
        ArcWebContents *splitOrigin = MakePage(@"split", @"Split Article", @"split.example", @"split-selection");
        splitOrigin.nativeView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
        [pageContainer addSubview:splitOrigin.nativeView];
        ArcWebContents *splitPeek = MakePage(@"splitpeek", @"Split Peek", @"splitpeek.example", @"split-peek-selection");
        [webChromium webContents:splitOrigin didCreateNewWebContent:splitPeek targetURL:splitPeek.url disposition:DPPeekDisposition];
        [webChromium webContents:origin didCreateNewWebContent:other targetURL:other.url disposition:DPForegroundTab];
        Host *splitHost = MakeHost(window, splitPeek);
        DPTestHostExpanded(splitHost) = YES;
        [splitHost layout];
        extracted = nil;
        [extractor getExtractedContentForWebContents:splitOrigin completion:^(NSDictionary *c) { extracted = c; }];
        CHECK([extracted[@"tag"] isEqualToString:@"splitpeek"], "a split-pane Peek routes its own tab to its own page");
        CHECK([splitOrigin.selectedText isEqualToString:@"split-peek-selection"], "a split-pane Peek owns its own selection routing");
        extracted = nil;
        [extractor getExtractedContentForWebContents:origin completion:^(NSDictionary *c) { extracted = c; }];
        CHECK([extracted[@"tag"] isEqualToString:@"peek"], "the first Peek keeps routing its own tab while a second one is open");
        extracted = nil;
        [extractor getExtractedContentForWebContents:other completion:^(NSDictionary *c) { extracted = c; }];
        CHECK([extracted[@"tag"] isEqualToString:@"other"], "a tab with no Peek keeps its own page context");

        // Removing the host (the instant teardown) must detach everything and give the tab back its own context.
        [splitHost removeFromSuperview];
        extracted = nil;
        [extractor getExtractedContentForWebContents:splitOrigin completion:^(NSDictionary *c) { extracted = c; }];
        CHECK([extracted[@"tag"] isEqualToString:@"split"], "removing a Peek host restores its tab's page context");

        // ⌘E and the Chat menu reach the assistant even though Peek owns the keyboard.
        gChatMenuTriggers = gChatButtonClicks = 0;
        NSEvent *cmdE = MakeKeyEvent(window, @"e", kVK_ANSI_E, NSEventModifierFlagCommand);
        CHECK([host performKeyEquivalent:cmdE], "Cmd+E is handled inside Dia's Peek");
        CHECK(gChatMenuTriggers == 1, "Cmd+E presses the Chat menu item exactly once");
        toggleChatItem.hidden = YES;
        gChatMenuTriggers = 0;
        CHECK(![host performKeyEquivalent:cmdE], "a hidden Chat menu item is never bypassed from inside Peek");
        CHECK(gChatMenuTriggers == 0 && gChatButtonClicks == 0, "Turn Off AI's hidden item leaves the Chat button alone too");
        toggleChatItem.hidden = NO;
        toggleChatItem.keyEquivalent = @"";
        CHECK([host performKeyEquivalent:cmdE], "Cmd+E falls back to the visible Chat button when the menu has no binding");
        CHECK(gChatButtonClicks == 1, "the fallback presses the Chat button once");
        toggleChatItem.keyEquivalent = @"e";
        gChatButtonClicks = 0;
        DPPeekChat.on = NO;
        CHECK(![host performKeyEquivalent:cmdE] && gChatMenuTriggers == 0 && gChatButtonClicks == 0,
              "with the tweak off, Cmd+E is left to Dia");
        DPPeekChat.on = YES;
        DPPeekChat.apply(&DPPeekChat);

        // Hiding Peek restores the chip before Dia even finishes the close.
        host.hidden = YES;
        CHECK(ChipShows(chip, @"Origin Article", @"origin.example", originIcon), "hiding Peek restores the composer chip at once");
        extractOrigin();
        CHECK([extracted[@"tag"] isEqualToString:@"origin"], "hiding Peek stops routing to the Peek page");
        CHECK([origin.selectedText isEqualToString:@"origin-selection"], "hiding Peek restores the origin tab's selection");
        host.hidden = NO;
        CHECK(ChipShows(chip, @"Peek Article Two", @"peek.example", nil), "showing Peek again puts its page back in the composer chip");
        extractOrigin();
        CHECK([extracted[@"tag"] isEqualToString:@"peek"], "showing Peek again resumes routing");

        // Dia flips expanded back before the close springs: the chip must not wait for the host to disappear.
        DPTestHostExpanded(host) = NO;
        host->isAnimating = NO;
        [host layout];
        CHECK(ChipShows(chip, @"Origin Article", @"origin.example", nil), "Peek collapsing its host restores the composer chip");
        extractOrigin();
        CHECK([extracted[@"tag"] isEqualToString:@"origin"], "a collapsed Peek host stops routing before it is removed");
        host.hidden = YES;
        host.hidden = NO;
        CHECK(ChipShows(chip, @"Peek Article Two", @"peek.example", nil),
              "reopening the same Peek host reconnects Chat before Dia sets expanded");
        DPTestHostExpanded(host) = YES;
        [host layout];
        extractOrigin();
        CHECK(ChipShows(chip, @"Peek Article Two", @"peek.example", nil), "expanding the host again re-attaches the Peek page");


        // The origin tab closing quietly drops the bridge instead of notifying a dying page.
        int closeSel = kvo.selectedHits, closeIn = kvo.inputHits;
        [origin close];
        CHECK(kvo.selectedHits == closeSel && kvo.inputHits == closeIn, "a closing origin tab is detached without synthetic KVO");
        extracted = nil;
        [extractor getExtractedContentForWebContents:origin completion:^(NSDictionary *c) { extracted = c; }];
        CHECK([extracted[@"tag"] isEqualToString:@"origin"], "a closed origin tab no longer routes to its Peek page");

        // Turning the tweak off while Peek is open stops it dead and leaves no bridge behind.
        DPPeekChat.on = NO;
        DPPeekChat.apply(&DPPeekChat);
        CHECK(DPPeekChat.verify(&DPPeekChat) == nil, "verify is clean after the tweak is turned off with Peek open");
        extractOrigin();
        CHECK([extracted[@"tag"] isEqualToString:@"origin"], "turning the tweak off stops routing immediately");
        [chip layout];
        CHECK([chip->$__lazy_storage_$_titleView.stringValue isEqualToString:@"Origin Article"], "turning the tweak off restores the composer chip");
        CHECK([origin.selectedText isEqualToString:@"origin-selection"], "turning the tweak off restores the origin tab's selection");
        [host removeFromSuperview];
        [window close];

        for (NSString *key in @[ @"selectedText", @"inputEvent" ]) [origin removeObserver:kvo forKeyPath:key];
        for (NSString *key in @[ @"title", @"url", @"favicon" ]) [origin removeObserver:reader forKeyPath:key];

        // Dia 1.59 builds a fresh Peek host on the way back to a tab: it adds the host, lays it out while it is still empty, then
        // mounts the pane and the page without asking for another layout. Chat has to follow the page all the same.
        {
            DPPeekChat.on = YES;
            DPPeekChat.apply(&DPPeekChat);

            NSWindow *round = [[DPShownWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 1200, 800)
                                                              styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
            round.releasedWhenClosed = NO;
            _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:round.contentView.bounds];
            [round.contentView addSubview:pane];
            ArcWebContents *tabA = MakePage(@"round-a", @"Round A", @"round-a.example", @"round-a-selection");
            tabA.nativeView = [[NSView alloc] initWithFrame:pane.bounds];
            [pane addSubview:tabA.nativeView];
            ArcWebContents *tabB = MakePage(@"round-b", @"Round B", @"round-b.example", nil);
            tabB.nativeView = [[NSView alloc] initWithFrame:pane.bounds];
            ArcWebContents *roundPeek = MakePage(@"round-peek", @"Round Peek", @"round-peek.example", @"round-peek-selection");
            roundPeek.nativeView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
            gActiveTabID = tabA.identifier;
            [webChromium webContents:tabA didCreateNewWebContent:roundPeek targetURL:roundPeek.url disposition:DPPeekDisposition];

            ArcBrowserContextPageContentExtraction *roundExtractor = [ArcBrowserContextPageContentExtraction new];
            __block NSDictionary *roundContent = nil;
            __block NSString *roundJS = nil;
            void (^extractA)(void) = ^{ [roundExtractor getExtractedContentForWebContents:tabA completion:^(NSDictionary *c) { roundContent = c; }]; };
            void (^typeA)(void) = ^{ [tabA executeJavascript:@"title" completion:^(NSString *r, BOOL ok) { roundJS = r; }]; };

            Host *host1 = MakeHost(round, roundPeek);
            DPTestHostExpanded(host1) = YES;
            [host1 layout];
            DrainMain();
            DPNativePeekChatSession *opened = DPPeekChatSessionOf(host1);
            CHECK(opened.chatBridge != nil && opened.page == roundPeek && opened.source == tabA,
                  "opening a Peek on a tab attaches Chat to the page inside it");
            extractA();
            typeA();
            CHECK([roundContent[@"tag"] isEqualToString:@"round-peek"] && [roundJS isEqualToString:@"round-peek:title"],
                  "the tab that opened Peek reads and runs script in the Peek page");

            // Away, A -> B.
            [host1 removeFromSuperview];
            [host1 setHidden:YES];
            DPTestHostExpanded(host1) = NO;
            [host1 setHidden:YES];
            [roundPeek.nativeView removeFromSuperview];
            [tabA.nativeView removeFromSuperview];
            [pane addSubview:tabB.nativeView];
            gActiveTabID = tabB.identifier;
            DrainMain();
            CHECK(DPPeekChatSessionOf(host1).chatBridge == nil, "leaving the tab lets Chat go of the Peek page");
            extractA();
            typeA();
            CHECK([roundContent[@"tag"] isEqualToString:@"round-a"] && [roundJS isEqualToString:@"round-a:title"],
                  "with Chat let go, the tab reads and runs script in its own page again");

            // Back, B -> A: the new host is laid out empty and the pane arrives afterwards.
            [tabB.nativeView removeFromSuperview];
            [pane addSubview:tabA.nativeView];
            gActiveTabID = tabA.identifier;
            Host *host2 = [[Host alloc] initWithFrame:round.contentView.bounds];
            DPTestHostTransition(host2) = [[NSView alloc] initWithFrame:host2.bounds];
            DPTestHostCard(host2) = [[NSView alloc] initWithFrame:host2.bounds];
            DPTestHostContainer(host2) = [[NSView alloc] initWithFrame:host2.bounds];
            DPTestHostSource(host2) = [[NSView alloc] initWithFrame:host2.bounds];
            host2->expandedFrame = NSMakeRect(40, 40, 700, 480);
            DPTestHostExpanded(host2) = YES;
            for (NSView *part in @[ DPTestHostTransition(host2), DPTestHostCard(host2), DPTestHostContainer(host2), DPTestHostSource(host2) ])
                [host2 addSubview:part];
            [round.contentView addSubview:host2];
            [host2 layout];
            DrainMain();
            _TtC11ContentPane15ContentPaneView *peekPane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:DPTestHostContainer(host2).bounds];
            [DPTestHostContainer(host2) addSubview:peekPane];
            [peekPane addSubview:roundPeek.nativeView];
            DrainMain();
            DPNativePeekChatSession *rebuilt = DPPeekChatSessionOf(host2);
            CHECK(rebuilt.chatBridge != nil && rebuilt.page == roundPeek && rebuilt.source == tabA,
                  "coming back to the tab attaches Chat to the page a rebuilt host mounts after its empty layout");
            extractA();
            typeA();
            CHECK([roundContent[@"tag"] isEqualToString:@"round-peek"] && [roundJS isEqualToString:@"round-peek:title"],
                  "the rebuilt Peek takes the tab's reads and script to its page again");
            CHECK(DPPeekChat.verify(&DPPeekChat) == nil, "verify is clean after a tab round trip");

            DPPeekChat.on = NO;
            DPPeekChat.apply(&DPPeekChat);
            CHECK(DPPeekChatSessionOf(host2).chatBridge == nil, "turning Chat off lets go of the rebuilt host");
            [host2 removeFromSuperview];
            [round close];
        }

        // All three on together: Preload swaps its warm page into the Peek Dia just made, and the other two have to follow that page.
        {
            DPPeekChat.on = DPPeekTabIndicator.on = DPPeekPreload.on = YES;
            DPPeekChat.apply(&DPPeekChat);
            DPPeekTabIndicator.apply(&DPPeekTabIndicator);
            DPPeekPreload.apply(&DPPeekPreload);

            NSWindow *together = [[DPShownWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 1200, 800)
                                                             styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
            together.releasedWhenClosed = NO;
            _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:together.contentView.bounds];
            [together.contentView addSubview:pane];
            ArcWebContents *linkTab = MakePage(@"link-tab", @"Link Tab", @"link.example", @"link-selection");
            linkTab.nativeView = [[NSView alloc] initWithFrame:pane.bounds];
            [pane addSubview:linkTab.nativeView];
            gActiveTabID = linkTab.identifier;
            NSURL *url = [NSURL URLWithString:@"https://warm.example/page"];

            // Holding Shift over the link warmed a page for the window.
            DPPeekWarm(together, linkTab, url);
            ArcWebContents *warm = [DPPeekWarmSlots objectForKey:together].page;
            CHECK(DPPeekHasWarm() && warm && [warm.tag isEqualToString:@"warm"], "a Shift-hover warms a page for the window");

            // Dia then makes its own page for the Peek and hands it to the delegate.
            ArcWebContents *fresh = MakePage(@"fresh", @"Fresh", @"warm.example", nil);
            webChromium.lastPage = nil;
            [webChromium webContents:linkTab didCreateNewWebContent:fresh targetURL:url disposition:DPPeekDisposition];
            CHECK(webChromium.lastPage == warm && webChromium.lastSource == linkTab, "Dia is handed the warm page, not the one it made");
            CHECK(!DPPeekHasWarm() && fresh.closes == 1 && warm.closes == 0, "the page Dia made is discarded and the warm page is kept");
            CHECK([DPPeekChatOrigins objectForKey:warm] == linkTab && [DPPeekChatOrigins objectForKey:fresh] == nil,
                  "Chat pairs the warm page with the tab that opened it, not the page Dia made");

            Host *peekHost = MakeHost(together, warm);
            DPTestHostExpanded(peekHost) = YES;
            [peekHost layout];
            DrainMain();
            DPNativePeekChatSession *session = DPPeekChatSessionOf(peekHost);
            CHECK(session.page == warm && session.source == linkTab && session.chatBridge != nil, "Chat attaches the warm page to its tab once its host mounts");
            ArcBrowserContextPageContentExtraction *together_extractor = [ArcBrowserContextPageContentExtraction new];
            __block NSDictionary *content = nil;
            [together_extractor getExtractedContentForWebContents:linkTab completion:^(NSDictionary *c) { content = c; }];
            CHECK([content[@"tag"] isEqualToString:@"warm"], "the assistant reads the warm page from the tab that opened it");
            CHECK(DPPeekTabIndicatorCount() == 1 && DPPeekTabIndicatorEntryFor(warm) != nil && DPPeekTabIndicatorEntryFor(fresh) == nil,
                  "Parking keeps the warm page, not the one Dia made");
            CHECK(class_getMethodImplementation(delegateClass, created) == (IMP)DPPreload_didCreate, "Preload is still outermost after a full run");
            CHECK(DPPeekChat.verify(&DPPeekChat) == nil && DPPeekTabIndicator.verify(&DPPeekTabIndicator) == nil && DPPeekPreload.verify(&DPPeekPreload) == nil,
                  "all three verify clean together");

            // Leaving the tab as Dia 1.59 does: the page goes with the host and Parking keeps it, Chat lets go.
            ArcWebContents *frontTab = MakePage(@"front-tab", @"Front Tab", @"front.example", nil);
            frontTab.nativeView = [[NSView alloc] initWithFrame:pane.bounds];
            [pane addSubview:frontTab.nativeView];
            gActiveTabID = frontTab.identifier;
            [peekHost removeFromSuperview];
            [peekHost setHidden:YES];
            DPTestHostExpanded(peekHost) = NO;
            [peekHost setHidden:YES];
            DrainMain();
            CHECK(DPPeekTabIndicatorCount() == 1 && DPPeekTabIndicatorEntryFor(warm) != nil, "leaving the tab keeps the warm page parked with Chat and Preload on");
            content = nil;
            [together_extractor getExtractedContentForWebContents:linkTab completion:^(NSDictionary *c) { content = c; }];
            CHECK([content[@"tag"] isEqualToString:@"link-tab"], "Chat lets go of the tab it was following");

            [peekHost cancelOperation:nil];
            CHECK(DPPeekTabIndicatorCount() == 0, "Esc closes the parked page");
            DPPeekChat.on = DPPeekTabIndicator.on = DPPeekPreload.on = NO;
            DPPeekChat.apply(&DPPeekChat);
            DPPeekTabIndicator.apply(&DPPeekTabIndicator);
            DPPeekPreload.apply(&DPPeekPreload);
            [together close];
        }


        // Shift-click a link inside a Peek: Dia makes the next page for the chain, but the tab the user is on is still where it began.
        {
            DPPeekChat.on = YES;
            DPPeekChat.apply(&DPPeekChat);
            NSWindow *nested = MakeShownWindow();
            _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:nested.contentView.bounds];
            [nested.contentView addSubview:pane];
            ArcWebContents *tabA = MakeTab(pane, @"nest-a", @"nest-a.example", @"nest-a-selection");
            ArcWebContents *first = MakePage(@"nest-p1", @"Nest P1", @"nest-p1.example", @"nest-p1-selection");
            ArcWebContents *second = MakePage(@"nest-p2", @"Nest P2", @"nest-p2.example", @"nest-p2-selection");
            NSImage *secondIcon = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
            second.favicon = secondIcon;
            NSImage *tabIcon = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
            _TtC11Attachments18AttachmentCellView *nestChip = MakeChip(nested, tabA.title, @"nest-a.example", tabIcon);
            gActiveTabID = tabA.identifier;
            [webChromium webContents:tabA didCreateNewWebContent:first targetURL:first.url disposition:DPPeekDisposition];

            Host *nestHost = MakeHost(nested, first);
            DPTestHostExpanded(nestHost) = YES;
            [nestHost layout];
            DrainMain();
            DPNativePeekChatSession *session = DPPeekChatSessionOf(nestHost);
            CHECK(session.page == first && session.source == tabA && session.chatBridge != nil, "a Peek opened from a tab pairs its page with that tab");

            [webChromium webContents:first didCreateNewWebContent:second targetURL:second.url disposition:DPPeekDisposition];
            CHECK([DPPeekChatOrigins objectForKey:second] == tabA, "a page opened from inside a Peek is paired with the tab at the root of the chain");
            CHECK([DPPeekChatOrigins objectForKey:first] == tabA, "the first page in the chain stays paired with its tab");
            [first.nativeView removeFromSuperview];
            MountPage(nestHost, second);
            DrainMain();
            CHECK(session.page == second && session.source == tabA && session.chatBridge != nil,
                  "swapping the page in Peek keeps Chat paired with the tab that opened it, not with the Peek page it replaced");
            CHECK([ExtractTag(tabA) isEqualToString:@"nest-p2"], "the tab at the root of the chain reads the page now in Peek");
            CHECK([ExtractTag(first) isEqualToString:@"nest-p1"] && [first.selectedText isEqualToString:@"nest-p1-selection"],
                  "the page Peek replaced keeps reading itself instead of the new page");
            CHECK(DPPeekChatSessionFor(first) == nil && DPPeekChatSessionFor(tabA) == session, "chip matching follows the tab, not the page Peek replaced");
            CHECK(ChipShows(nestChip, @"Nest P2", @"nest-p2.example", secondIcon), "the composer chip shows the page now in Peek");

            // A chain that loops back on itself must end rather than spin.
            ArcWebContents *loopA = MakePage(@"loop-a", @"Loop A", @"loop.example", nil), *loopB = MakePage(@"loop-b", @"Loop B", @"loop.example", nil);
            [DPPeekChatOrigins setObject:loopB forKey:loopA];
            [DPPeekChatOrigins setObject:loopA forKey:loopB];
            id loopRoot = DPPeekChatRootOrigin(loopA);
            CHECK(loopRoot == loopA || loopRoot == loopB, "an origin chain that loops back on itself ends");
            [DPPeekChatOrigins removeObjectForKey:loopA];
            [DPPeekChatOrigins removeObjectForKey:loopB];

            [tabA close];
            CHECK(session.chatBridge == nil && session.source == nil, "closing the tab at the root of the chain detaches the page in Peek");
            CHECK([ExtractTag(second) isEqualToString:@"nest-p2"], "the page in Peek reads itself once its tab has closed");
            CHECK(ChipShows(nestChip, @"Tab nest-a", @"nest-a.example", tabIcon), "closing the root tab gives the composer chip back its own text");

            DPPeekChat.on = NO;
            DPPeekChat.apply(&DPPeekChat);
            [nestHost removeFromSuperview];
            [nested close];
        }

        // Dia can mount the next page into a Peek before it tears the first down, or swap the view with no attach at all.
        {
            DPPeekChat.on = YES;
            DPPeekChat.apply(&DPPeekChat);
            NSWindow *swap = MakeShownWindow();
            _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:swap.contentView.bounds];
            [swap.contentView addSubview:pane];
            ArcWebContents *tabA = MakeTab(pane, @"swap-a", @"swap-a.example", @"swap-a-selection");
            ArcWebContents *first = MakePage(@"swap-p1", @"Swap P1", @"swap-p1.example", @"swap-p1-selection");
            ArcWebContents *second = MakePage(@"swap-p2", @"Swap P2", @"swap-p2.example", @"swap-p2-selection");
            ArcWebContents *third = MakePage(@"swap-p3", @"Swap P3", @"swap-p3.example", @"swap-p3-selection");
            NSImage *tabIcon = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
            NSImage *secondIcon = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
            NSImage *thirdIcon = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
            second.favicon = secondIcon;
            third.favicon = thirdIcon;
            _TtC11Attachments18AttachmentCellView *swapChip = MakeChip(swap, tabA.title, @"swap-a.example", tabIcon);
            gActiveTabID = tabA.identifier;
            for (ArcWebContents *page in @[ first, second, third ])
                [webChromium webContents:tabA didCreateNewWebContent:page targetURL:page.url disposition:DPPeekDisposition];
            DPKVOCounter *tabKVO = [DPKVOCounter new];
            [tabA addObserver:tabKVO forKeyPath:@"selectedText" options:0 context:NULL];

            Host *swapHost = MakeHost(swap, first);
            DPTestHostExpanded(swapHost) = YES;
            [swapHost layout];
            DrainMain();
            DPNativePeekChatSession *session = DPPeekChatSessionOf(swapHost);
            CHECK(session.page == first && session.chatBridge != nil, "the first page in the Peek is bridged to its tab");
            int hits = tabKVO.selectedHits;
            first.selectedText = @"first-edit";
            CHECK(tabKVO.selectedHits > hits, "the first page's changes re-notify its tab while it is in Peek");

            MountPage(swapHost, second);
            CHECK(first.nativeView.superview != nil, "the first page is still mounted when the second arrives");
            CHECK(session.page == second && session.source == tabA && session.chatBridge != nil && session.bridgedPage == second,
                  "mounting a second page into the open Peek moves Chat to it");
            CHECK(ChipShows(swapChip, @"Swap P2", @"swap-p2.example", secondIcon), "the composer chip switches to the page that was mounted");
            CHECK([ExtractTag(tabA) isEqualToString:@"swap-p2"], "the tab reads the page that was mounted, not the one still being torn down");
            hits = tabKVO.selectedHits;
            first.selectedText = @"first-after-swap";
            CHECK(tabKVO.selectedHits == hits, "the page Peek swapped out no longer re-notifies the tab");
            second.selectedText = @"second-edit";
            CHECK(tabKVO.selectedHits > hits, "the page now in Peek re-notifies the tab");
            [first.nativeView removeFromSuperview];
            [swapHost layout];
            DrainMain();
            CHECK(session.page == second && session.bridgedPage == second && session.chatBridge != nil, "tearing the old page down leaves Chat on the new one");

            // No attach call at all: only the views change, and the next layout has to notice.
            [second.nativeView removeFromSuperview];
            third.nativeView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 300)];
            [DPTestHostContainer(swapHost) addSubview:third.nativeView];
            [swapHost layout];
            DrainMain();
            CHECK(session.page == third && session.source == tabA && session.bridgedPage == third && session.bridgedSource == tabA && session.chatBridge != nil,
                  "a page swapped in with no attach call is followed on the next layout");
            CHECK(ChipShows(swapChip, @"Swap P3", @"swap-p3.example", thirdIcon), "the composer chip follows a page swapped in with no attach call");
            hits = tabKVO.selectedHits;
            second.selectedText = @"second-after-swap";
            CHECK(tabKVO.selectedHits == hits, "a page swapped out with no attach call stops re-notifying the tab");
            third.selectedText = @"third-edit";
            CHECK(tabKVO.selectedHits > hits, "the page swapped in with no attach call re-notifies the tab");

            [tabA removeObserver:tabKVO forKeyPath:@"selectedText"];
            DPPeekChat.on = NO;
            DPPeekChat.apply(&DPPeekChat);
            [swapHost removeFromSuperview];
            [swap close];
        }

        // Dia closes pages from any thread, while the sessions and the chips they restore are AppKit state.
        {
            DPPeekChat.on = YES;
            DPPeekChat.apply(&DPPeekChat);
            NSWindow *away = MakeShownWindow();
            _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:away.contentView.bounds];
            [away.contentView addSubview:pane];
            ArcWebContents *tabA = MakeTab(pane, @"away-a", @"away-a.example", @"away-a-selection");
            ArcWebContents *peeked = MakePage(@"away-peek", @"Away Peek", @"away-peek.example", nil);
            NSImage *tabIcon = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
            _TtC11Attachments18AttachmentCellView *awayChip = MakeChip(away, tabA.title, @"away-a.example", tabIcon);
            gActiveTabID = tabA.identifier;
            [webChromium webContents:tabA didCreateNewWebContent:peeked targetURL:peeked.url disposition:DPPeekDisposition];
            Host *awayHost = MakeHost(away, peeked);
            DPTestHostExpanded(awayHost) = YES;
            [awayHost layout];
            DrainMain();
            DPNativePeekChatSession *session = DPPeekChatSessionOf(awayHost);
            CHECK(session.chatBridge != nil && ChipShows(awayChip, @"Away Peek", @"away-peek.example", nil), "the Peek is attached before its tab closes");

            __weak id weakBridge = nil;
            @autoreleasepool { weakBridge = session.chatBridge; }
            gOffMainWrites = 0;
            dispatch_semaphore_t closed = dispatch_semaphore_create(0);
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                [tabA close];
                dispatch_semaphore_signal(closed);
            });
            dispatch_semaphore_wait(closed, DISPATCH_TIME_FOREVER);
            CHECK(tabA.closes == 1, "Dia's own close still runs when the tab closes off the main thread");
            CHECK(gOffMainWrites == 0 && session.chatBridge != nil, "a tab closing off the main thread leaves the sessions and chips to the main queue");
            DrainMain();
            CHECK(session.chatBridge == nil && session.source == nil, "a tab closed off the main thread detaches its Peek on the main queue");
            CHECK(gOffMainWrites == 0 && ChipShows(awayChip, @"Tab away-a", @"away-a.example", tabIcon),
                  "the composer chip is restored on the main thread after an off-main close");
            CHECK(weakBridge == nil, "the detached bridge is released");
            CHECK([ExtractTag(tabA) isEqualToString:@"away-a"], "the closed tab no longer routes to its Peek page");

            // A tab that is already gone zeroes its weak source, and only the main queue pass can tell.
            NSWindow *goneWindow = MakeShownWindow();
            _TtC11ContentPane15ContentPaneView *gonePane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:goneWindow.contentView.bounds];
            [goneWindow.contentView addSubview:gonePane];
            ArcWebContents *gonePeek = MakePage(@"gone-peek", @"Gone Peek", @"gone-peek.example", nil);
            _TtC11Attachments18AttachmentCellView *goneChip = nil;
            Host *goneHost = nil;
            DPNativePeekChatSession *goneSession = nil;
            __weak ArcWebContents *weakGone = nil;
            @autoreleasepool {
                ArcWebContents *gone = MakeTab(gonePane, @"gone-a", @"gone-a.example", nil);
                weakGone = gone;
                goneChip = MakeChip(goneWindow, gone.title, @"gone-a.example", nil);
                gActiveTabID = gone.identifier;
                [webChromium webContents:gone didCreateNewWebContent:gonePeek targetURL:gonePeek.url disposition:DPPeekDisposition];
                goneHost = MakeHost(goneWindow, gonePeek);
                DPTestHostExpanded(goneHost) = YES;
                [goneHost layout];
                DrainMain();
                goneSession = DPPeekChatSessionOf(goneHost);
                CHECK(goneSession.chatBridge != nil && goneSession.source == gone, "a Peek is attached to a tab that is about to be released");
                dispatch_semaphore_t finished = dispatch_semaphore_create(0);
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    @autoreleasepool { [weakGone close]; }
                    dispatch_semaphore_signal(finished);
                });
                dispatch_semaphore_wait(finished, DISPATCH_TIME_FOREVER);
            }
            CHECK(weakGone == nil, "the closed tab is released before the main queue runs");
            DrainMain();
            CHECK(goneSession.chatBridge == nil && gOffMainWrites == 0, "a bridge whose tab has been released lets go on the main queue");
            CHECK(ChipShows(goneChip, @"Tab gone-a", @"gone-a.example", nil), "the chip of a released tab is restored");

            DPPeekChat.on = NO;
            DPPeekChat.apply(&DPPeekChat);
            [awayHost removeFromSuperview];
            [goneHost removeFromSuperview];
            [away close];
            [goneWindow close];
        }

        // Split View: Peek sits beside the panes, so ⌘E has to press the Chat button of the pane that opened it.
        {
            DPPeekChat.on = YES;
            DPPeekChat.apply(&DPPeekChat);
            NSWindow *split = MakeShownWindow();
            NSMutableArray<_TtC5ARCUI24SplitViewContentPaneView *> *splitPanes = [NSMutableArray array];
            NSMutableArray<DPPaneTarget *> *targets = [NSMutableArray array];
            NSMutableArray<_TtC13NavigationBar26NavigationBarCapsuleButton *> *buttons = [NSMutableArray array];
            NSMutableArray<ArcWebContents *> *tabs = [NSMutableArray array];
            for (int side = 0; side < 2; side++) {
                _TtC5ARCUI24SplitViewContentPaneView *splitPane = [[_TtC5ARCUI24SplitViewContentPaneView alloc]
                    initWithFrame:NSMakeRect(side * 600, 0, 600, 800)];
                [split.contentView addSubview:splitPane];
                _TtC11ContentPane15ContentPaneView *content = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:splitPane.bounds];
                [splitPane addSubview:content];
                DPPaneTarget *target = [DPPaneTarget new];
                _TtC13NavigationBar26NavigationBarCapsuleButton *button =
                    [[_TtC13NavigationBar26NavigationBarCapsuleButton alloc] initWithFrame:NSMakeRect(500, 760, 60, 28)];
                button.title = @"Chat";
                button.target = target;
                button.action = @selector(didClickAskButton:);
                [splitPane addSubview:button];
                [splitPanes addObject:splitPane];
                [targets addObject:target];
                [buttons addObject:button];
                [tabs addObject:MakeTab(content, side ? @"split-right" : @"split-left", side ? @"split-right.example" : @"split-left.example", nil)];
            }
            toggleChatItem.keyEquivalent = @"";
            NSEvent *cmdE = MakeKeyEvent(split, @"e", kVK_ANSI_E, NSEventModifierFlagCommand);

            ArcWebContents *rightPeek = MakePage(@"split-right-peek", @"Split Right Peek", @"split-right-peek.example", nil);
            gActiveTabID = tabs[1].identifier;
            [webChromium webContents:tabs[1] didCreateNewWebContent:rightPeek targetURL:rightPeek.url disposition:DPPeekDisposition];
            Host *rightHost = MakeHost(split, rightPeek);
            DPTestHostExpanded(rightHost) = YES;
            [rightHost layout];
            DrainMain();
            CHECK(DPPeekChatSessionOf(rightHost).source == tabs[1] && DPPeekChatSessionOf(rightHost).chatBridge != nil, "the right pane's Peek is paired with the right pane's tab");
            CHECK([rightHost performKeyEquivalent:cmdE], "⌘E is handled inside a Peek opened from the right pane of a split");
            CHECK(targets[1].clicks == 1 && targets[0].clicks == 0, "⌘E presses the Chat button of the pane that opened the Peek, not the first pane's");

            [rightHost removeFromSuperview];
            ArcWebContents *leftPeek = MakePage(@"split-left-peek", @"Split Left Peek", @"split-left-peek.example", nil);
            gActiveTabID = tabs[0].identifier;
            [webChromium webContents:tabs[0] didCreateNewWebContent:leftPeek targetURL:leftPeek.url disposition:DPPeekDisposition];
            Host *leftHost = MakeHost(split, leftPeek);
            DPTestHostExpanded(leftHost) = YES;
            [leftHost layout];
            DrainMain();
            CHECK([leftHost performKeyEquivalent:cmdE] && targets[0].clicks == 1 && targets[1].clicks == 1,
                  "⌘E presses the left pane's Chat button for a Peek opened from the left pane");

            buttons[0].hidden = YES;
            CHECK([leftHost performKeyEquivalent:cmdE] && targets[0].clicks == 1 && targets[1].clicks == 2,
                  "with the opening pane's Chat button hidden, ⌘E falls back to the one visible in the window");
            buttons[1].hidden = YES;
            CHECK(![leftHost performKeyEquivalent:cmdE] && targets[0].clicks == 1 && targets[1].clicks == 2, "with no Chat button visible, ⌘E is left to Dia");

            toggleChatItem.keyEquivalent = @"e";
            DPPeekChat.on = NO;
            DPPeekChat.apply(&DPPeekChat);
            [leftHost removeFromSuperview];
            [split close];
        }

        // Dia can detach the composer's chip while Peek is open (the Assistant sidebar closing); Peek closing must still give it its text back.
        {
            DPPeekChat.on = YES;
            DPPeekChat.apply(&DPPeekChat);
            NSWindow *sidebar = MakeShownWindow();
            _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:sidebar.contentView.bounds];
            [sidebar.contentView addSubview:pane];
            ArcWebContents *tabA = MakeTab(pane, @"sidebar-a", @"sidebar-a.example", nil);
            ArcWebContents *peeked = MakePage(@"sidebar-peek", @"Sidebar Peek", @"sidebar-peek.example", nil);
            NSImage *tabIcon = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
            NSImage *peekedIcon = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
            peeked.favicon = peekedIcon;
            _TtC11Attachments18AttachmentCellView *sidebarChip = MakeChip(sidebar, tabA.title, @"sidebar-a.example", tabIcon);
            gActiveTabID = tabA.identifier;
            [webChromium webContents:tabA didCreateNewWebContent:peeked targetURL:peeked.url disposition:DPPeekDisposition];
            Host *sidebarHost = MakeHost(sidebar, peeked);
            DPTestHostExpanded(sidebarHost) = YES;
            [sidebarHost layout];
            DrainMain();
            CHECK(ChipShows(sidebarChip, @"Sidebar Peek", @"sidebar-peek.example", peekedIcon), "the composer chip shows the Peek page");
            [sidebarChip removeFromSuperview];
            [sidebarHost removeFromSuperview];
            CHECK(sidebarChip.window == nil && ChipShows(sidebarChip, @"Tab sidebar-a", @"sidebar-a.example", tabIcon),
                  "a claimed chip detached from the window before Peek closed gets its own title, domain and icon back");

            [sidebar.contentView addSubview:sidebarChip];
            [sidebarChip layout];
            CHECK(ChipShows(sidebarChip, @"Tab sidebar-a", @"sidebar-a.example", tabIcon), "the chip stays Dia's once Peek is gone");

            DPNilField *bare = [DPNilField new];
            CHECK([DPPeekChipDiaText(bare, &DPPeekChipTitleKey) isEqualToString:@""], "a field with no string reads as empty text rather than nil");
            DPPeekChipSetText(bare, &DPPeekChipTitleKey, @"ours");
            CHECK([DPGet(bare, &DPPeekChipTitleKey) isEqual:(@[ @"", @"ours" ])], "a field with no string saves empty text as Dia's own");
            DPPeekChipSetText(bare, &DPPeekChipTitleKey, nil);
            CHECK(DPGet(bare, &DPPeekChipTitleKey) == nil, "a field with no string is let go cleanly");

            DPPeekChat.on = NO;
            DPPeekChat.apply(&DPPeekChat);
            [sidebar close];
        }

        if (argc == 1) {
            fflush(stdout);
            NSString *exe = NSBundle.mainBundle.executablePath ?: @(argv[0]);
            NSTask *task = [NSTask new];
            task.executableURL = [NSURL fileURLWithPath:exe];
            task.arguments = @[ @"--cold-launch" ];
            NSError *error = nil;
            CHECK([task launchAndReturnError:&error], "launch --cold-launch subprocess");
            if (!error) {
                [task waitUntilExit];
                CHECK(task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus == 0,
                      "cold launch regression test exits cleanly");
            }
        }

        if (failures) return 1;
        puts("PASS: native Peek chat routing, composer chip, KVO bridge, Cmd+E and lifecycle");
    }
    return 0;
}
