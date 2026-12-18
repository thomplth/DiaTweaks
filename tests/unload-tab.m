#import "StdPatch/StdPatch.h"
#import "Patches/UnloadTab/Pages.h"
#import "Patches/UnloadTab/Recent.h"
#import "Patches/PinnedTabCloseButton/PinnedTabs.h"
#import "Patches/CommandBar/Tabs.h"
#import <objc/message.h>
#import "Patches/PinnedTabCloseButton/PinnedTabMinusButton.m"
#import "watchdog.h"
#import "peek-classes.h"

DPPatch DPPinnedTabCloseButton;

void *swift_unknownObjectWeakLoadStrong(void *ref) {
    return ref && *(__unsafe_unretained id *)ref ? (__bridge_retained void *)*(__unsafe_unretained id *)ref : NULL;
}
void DPOnLaunch(void (^block)(void)) { block(); }

@interface DPTestMenuAction : NSObject
@property (nonatomic, copy) void (^block)(void);
@end
@implementation DPTestMenuAction
- (void)invoke:(id)sender { if (self.block) self.block(); }
@end

NSMenuItem *DPMenuItem(NSString *title, void (^action)(void)) {
    DPTestMenuAction *target = [DPTestMenuAction new];
    target.block = action;
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title ?: @"" action:@selector(invoke:) keyEquivalent:@""];
    item.target = target;
    objc_setAssociatedObject(item, @selector(invoke:), target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return item;
}

static void Trigger(NSMenuItem *item) {
    if (item.target && item.action) ((void (*)(id, SEL, id))objc_msgSend)(item.target, item.action, item);
}

// The main queue is FIFO, so once the sentinel runs, every block queued before it has run too.
static void DrainMainQueue(void) {
    __block BOOL drained = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ drained = YES; });
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:30];
    while (!drained && limit.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}

// Pages.m waits before discarding a page it just hid, so run the loop past that wait too.
static void WaitPastHideUnload(void) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:0.4];
    while (until.timeIntervalSinceNow > 0) [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
    DrainMainQueue();
}

static int failures;
static void Check(BOOL ok, NSString *msg) {
    if (ok) return;
    failures++;
    printf("FAIL: %s\n", msg.UTF8String);
}

@interface DPTestWindow : NSWindow
@property (nonatomic) BOOL mockVisible;
@end
@implementation DPTestWindow
- (BOOL)isVisible { return self.mockVisible; }
@end

@interface _TtC11ContentPane15ContentPaneView : NSView
@property (nonatomic, copy) NSString *contentPaneID;
@end
@implementation _TtC11ContentPane15ContentPaneView
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"contentPaneID"] ? self.contentPaneID : nil; }
@end

@interface ArcWebContents : NSObject
@property (nonatomic, strong) NSView *nativeView;
@property (nonatomic, copy) NSURL *url;
@property (nonatomic) NSInteger visibilityValue;
@property (nonatomic) NSInteger discardCount;
@property (nonatomic) BOOL isLoading;
@property (nonatomic, copy) void (^onDiscard)(ArcWebContents *page);
@end
@implementation ArcWebContents
- (NSInteger)visibility { return self.visibilityValue; }
- (void)setVisibility:(NSInteger)visibility { self.visibilityValue = visibility; }
- (void)discard {
    self.discardCount++;
    if (self.onDiscard) self.onDiscard(self);
}
@end

@interface _TtC3ADK18WebContentChromium : NSObject
- (void)webContents:(id)contents finalizeDiscardRequest:(BOOL)discarded;
- (void)webContents:(id)contents didCloseWithSessionID:(id)sessionID;
@end
@implementation _TtC3ADK18WebContentChromium
- (void)webContents:(id)contents finalizeDiscardRequest:(BOOL)discarded {}
- (void)webContents:(id)contents didCloseWithSessionID:(id)sessionID {}
@end

@interface DPTestScriptTab : NSObject
@property (nonatomic, copy) NSString *tabId;
@property (nonatomic, copy) NSString *URL;
@property (nonatomic, copy) void (^onFocus)(DPTestScriptTab *tab);
@end
@implementation DPTestScriptTab
- (void)focus:(id)arg { if (self.onFocus) self.onFocus(self); }
@end

@interface DPTestScriptProfile : NSObject
@property (nonatomic, copy) NSArray *appleScriptTabs;
@end
@implementation DPTestScriptProfile
@end

@interface DPTestScriptWindow : NSObject
@property (nonatomic, copy) NSString *windowId;
@property (nonatomic, copy) NSArray *appleScriptTabs;
@property (nonatomic, copy) NSArray *appleScriptProfiles;
@property (nonatomic, strong) DPTestScriptTab *activeTab;
@end
@implementation DPTestScriptWindow
@end

@interface DPTestAppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, copy) NSArray *appleScriptWindows;
@end
@implementation DPTestAppDelegate
@end

@interface DPTestSubject : NSObject
@property (nonatomic, strong) id currentValue;
@end
@implementation DPTestSubject
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"currentValue"] ? self.currentValue : nil; }
@end

@interface DPTestTabState : NSObject
@property (nonatomic, copy) NSString *selectionStyle;
@property (nonatomic, copy) NSString *icon;
@property (nonatomic, copy) NSString *contentIDs;
@end
@implementation DPTestTabState
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"selectionStyle"]) return self.selectionStyle;
    if ([key isEqualToString:@"icon"]) return self.icon;
    if ([key isEqualToString:@"contentIDs"]) return self.contentIDs;
    return nil;
}
@end

@interface _TtC5TabUI33TabWebContentAttributesController : NSObject
@end
@implementation _TtC5TabUI33TabWebContentAttributesController
@end

// Dia 1.58 and 1.59 keep the flag as isInFavoritesOrPinnedContainer and the page as activeURL.
@interface DPAttributes159 : _TtC5TabUI33TabWebContentAttributesController {
@public
    BOOL isInFavoritesOrPinnedContainer;
    void *activeURL;
}
@end
@implementation DPAttributes159
@end

// Dia 1.60 renamed the flag to isPinned and replaced activeURL with active, an optional struct whose bytes aren't zero when it is nil.
@interface DPAttributes160 : _TtC5TabUI33TabWebContentAttributesController {
@public
    BOOL isPinned;
    uint64_t active[6];
}
@property (nonatomic, strong) id activeValue;
@end
@implementation DPAttributes160
- (instancetype)init {
    if ((self = [super init])) memset(active, 0xA5, sizeof active);
    return self;
}
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"active"] ? self.activeValue : nil; }
@end

@interface DPActive160 : NSObject
@property (nonatomic, copy) NSURL *url;
@end
@implementation DPActive160
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"url"] ? self.url : nil; }
@end

@interface DPBareContentController : NSObject
@property (nonatomic, copy) NSString *tabID;
@property (nonatomic, copy) NSString *contentID;
@end
@implementation DPBareContentController
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"tabID"]) return self.tabID;
    if ([key isEqualToString:@"contentID"]) return self.contentID;
    return nil;
}
@end

// A flag but no way to tell if a page is open, as after another rename.
@interface DPAttributes160Renamed : _TtC5TabUI33TabWebContentAttributesController {
@public
    BOOL isPinned;
}
@end
@implementation DPAttributes160Renamed
@end

@interface DPAttributesUnknown : _TtC5TabUI33TabWebContentAttributesController
@end
@implementation DPAttributesUnknown
@end

@interface _TtC5TabUI20TabContentController : NSObject {
@public
    id attributesController;
}
@property (nonatomic, copy) NSString *tabID;
@property (nonatomic, copy) NSString *contentID;
@property (nonatomic, copy) NSURL *webContentURL;
@end
@implementation _TtC5TabUI20TabContentController
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"tabID"]) return self.tabID;
    if ([key isEqualToString:@"contentID"]) return self.contentID;
    if ([key isEqualToString:@"webContentURL"]) return self.webContentURL;
    return nil;
}
@end

// Dia 1.62 draws a tab's panes in one coalesced view whose controller holds a wrapper per pane in paneControllers.
@interface DPTestCoalescedController : NSObject {
@public
    id paneControllers;
}
@property (nonatomic, copy) NSString *tabID;
@end
@implementation DPTestCoalescedController
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"paneControllers"]) return paneControllers;
    if ([key isEqualToString:@"tabID"]) return self.tabID;
    return nil;
}
@end

@interface DPTestPaneEntry : NSObject {
@public
    id controller;
}
@end
@implementation DPTestPaneEntry
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"controller"] ? controller : nil; }
@end

@interface DPTestTabController : NSObject {
@public
    uint8_t requestedCloseButtonStyle;
}
@property (nonatomic, strong) id coalescedContentController;
@end
@implementation DPTestTabController
- (id)safeSwiftValueForKey:(NSString *)key {
    return [key isEqualToString:@"coalescedContentController"] ? self.coalescedContentController : nil;
}
@end

@interface DPTestCoalescedContent : NSObject {
@public
    BOOL closeKeepingTabButtonDeletesTab;
}
@property (nonatomic, copy) NSDictionary *paneControllers;
@end
@implementation DPTestCoalescedContent
@synthesize paneControllers = paneControllers;
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"paneControllers"] ? self.paneControllers : nil; }
@end

@interface DPTestPaneController : NSObject
@property (nonatomic, strong) id controller;
@end
@implementation DPTestPaneController
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"controller"] ? self.controller : nil; }
@end

@interface DPTestViewModel : NSObject {
@public
    __unsafe_unretained id delegate;
}
@property (nonatomic, strong) DPTestSubject *stateSubject;
@property (nonatomic, copy) NSString *tabID;
@end
@implementation DPTestViewModel
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"stateSubject"]) return self.stateSubject;
    if ([key isEqualToString:@"delegate"]) return delegate;
    if ([key isEqualToString:@"tabID"]) return self.tabID;
    return nil;
}
@end

@interface _TtC5TabUI14TabContentView : NSView {
@public
    id viewModel;
    NSButton *$__lazy_storage_$_closeButton;
}
@property (nonatomic, strong) _TtC5TabUI20TabContentController *retainedController;
@property (nonatomic, strong) DPTestCoalescedController *retainedCoalesced;
@property (nonatomic) NSInteger closeClicks;
@property (nonatomic) uint8_t styleAtClose;
@property (nonatomic) BOOL deletedTabAtClose;
@end
@implementation _TtC5TabUI14TabContentView
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"viewModel"] ? viewModel : nil; }
- (void)closeButtonClicked {
    self.closeClicks++;
    NSView *tab = self.superview;
    id ctrl = tab ? DPViewModelDelegate(tab) : nil;
    uint8_t *style = DPIvar(ctrl, "requestedCloseButtonStyle");
    self.styleAtClose = style ? *style : 0;
    BOOL *deletes = DPIvar(DPViewModelDelegate(self), "closeKeepingTabButtonDeletesTab");
    self.deletedTabAtClose = deletes && *deletes;
}
@end

@interface _TtC5TabUI7TabView : NSView {
@public
    id viewModel;
}
@property (nonatomic, copy) NSDictionary *contentViews;
@property (nonatomic, strong) NSView *coalescedContentView;
@property (nonatomic, strong) DPTestTabController *retainedController;
@property (nonatomic, copy) NSArray<NSString *> *baseMenuTitles;
@end
@implementation _TtC5TabUI7TabView
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"viewModel"]) return viewModel;
    if ([key isEqualToString:@"contentViews"]) return self.contentViews;
    if ([key isEqualToString:@"coalescedContentView"]) return self.coalescedContentView;
    return nil;
}
- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSMenu *menu = [NSMenu new];
    for (NSString *title in (self.baseMenuTitles ?: @[@"Reload", @"Duplicate", @"Close"]))
        [menu addItemWithTitle:title action:nil keyEquivalent:@""];
    return menu;
}
@end

@interface DPTestUnbridgedDict : NSObject
@property (nonatomic, copy) NSString *rawDescription;
@end
@implementation DPTestUnbridgedDict
- (NSString *)description { return self.rawDescription ?: @"[:]"; }
@end

@interface _TtC5TabUI21TabDockItemController : NSObject
@property (nonatomic, copy) NSString *itemID;
@property (nonatomic, strong) id contentControllers;
@property (nonatomic, strong) id coalescedContentController;
@end
@implementation _TtC5TabUI21TabDockItemController
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"itemID"]) return self.itemID;
    if ([key isEqualToString:@"contentControllers"]) return self.contentControllers;
    if ([key isEqualToString:@"coalescedContentController"]) return self.coalescedContentController;
    return nil;
}
@end

@interface _TtC5TabUI15TabDockItemView : NSView {
@public
    id viewModel;
}
@property (nonatomic, strong) _TtC5TabUI21TabDockItemController *retainedController;
@property (nonatomic, copy) NSArray<NSString *> *baseMenuTitles;
@end
@implementation _TtC5TabUI15TabDockItemView
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"viewModel"] ? viewModel : nil; }
- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSMenu *menu = [NSMenu new];
    for (NSString *title in (self.baseMenuTitles ?: @[@"Reload", @"Unpin", @"Delete"]))
        [menu addItemWithTitle:title action:nil keyEquivalent:@""];
    return menu;
}
@end

@interface DPPeekCard : NSView
@end
@implementation DPPeekCard
@end

@interface DPTestPeekHostView : NSView
@end
@implementation DPTestPeekHostView
@end

@interface _TtC18ExtensionSidePanel23WebContentContainerView : NSView
@end
@implementation _TtC18ExtensionSidePanel23WebContentContainerView
@end

@interface _TtC14AssistantPanel18AssistantPanelView : NSView
@end
@implementation _TtC14AssistantPanel18AssistantPanelView
@end

@interface DPEphemeralScriptWindow : NSObject
@property (nonatomic, copy) NSString *windowId;
@property (nonatomic, copy) NSArray<NSString *> *tabIDs;
@property (nonatomic, copy) NSString *activeTabID;
@property (nonatomic, copy) void (^onFocusTabID)(NSString *tabID);
@end
@implementation DPEphemeralScriptWindow
- (NSArray *)appleScriptTabs {
    NSMutableArray *list = [NSMutableArray array];
    for (NSString *tid in self.tabIDs) {
        DPTestScriptTab *t = [DPTestScriptTab new];
        t.tabId = tid;
        t.URL = [NSString stringWithFormat:@"https://%@.test/", tid];
        __weak DPEphemeralScriptWindow *weakSelf = self;
        t.onFocus = ^(DPTestScriptTab *focused) {
            DPEphemeralScriptWindow *s = weakSelf;
            if (s && s.onFocusTabID) s.onFocusTabID(focused.tabId);
        };
        [list addObject:t];
    }
    return list;
}
- (id)activeTab {
    if (!self.activeTabID) return nil;
    DPTestScriptTab *t = [DPTestScriptTab new];
    t.tabId = self.activeTabID;
    t.URL = [NSString stringWithFormat:@"https://%@.test/", self.activeTabID];
    return t;
}
@end

@interface DPTestGroupController : NSObject
@property (nonatomic, strong) id tabControllers;
@end
@implementation DPTestGroupController
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"tabControllers"] ? self.tabControllers : nil; }
@end

@interface _TtC5TabUI12TabGroupView : NSView {
@public
    id viewModel;
}
@property (nonatomic, strong) DPTestGroupController *retainedController;
@end
@implementation _TtC5TabUI12TabGroupView
@end

@interface _TtC5TabUI16TabGroupCellView : _TtC5TabUI12TabGroupView
@end
@implementation _TtC5TabUI16TabGroupCellView
@end

static NSMenu *DPLastPopped;
static BOOL DPStubPopUp(NSMenu *self, SEL _cmd, NSMenuItem *item, NSPoint location, NSView *view) {
    DPLastPopped = self;
    return NO;
}

static _TtC5TabUI12TabGroupView *MakeGroup(DPTestWindow *win, Class kind, NSArray<NSString *> *tabIDs) {
    DPTestGroupController *ctrl = [DPTestGroupController new];
    NSMutableDictionary *tabs = [NSMutableDictionary dictionary];
    for (NSString *tabID in tabIDs) tabs[tabID] = @"TabAttributesController";
    ctrl.tabControllers = tabs;
    DPTestViewModel *vm = [DPTestViewModel new];
    vm->delegate = ctrl;
    _TtC5TabUI12TabGroupView *group = [[kind alloc] initWithFrame:NSMakeRect(0, 0, 200, 38)];
    group->viewModel = vm;
    group.retainedController = ctrl;
    [win.contentView addSubview:group];
    return group;
}

// Dia builds the group menu in rightMouseDown: and pops it up at once.
static NSMenu *PopGroupMenu(NSView *group, NSMenu *menu) {
    if (!menu) {
        menu = [NSMenu new];
        for (NSString *title in @[@"Rename…", @"Separate Tabs", @"Move to Bookmark Bar", @"Close"]) [menu addItemWithTitle:title action:nil keyEquivalent:@""];
    }
    DPLastPopped = nil;
    [menu popUpMenuPositioningItem:nil atLocation:NSZeroPoint inView:group];
    return DPLastPopped;
}

static NSUInteger GroupItems(NSMenu *menu) {
    NSUInteger n = 0;
    for (NSMenuItem *item in menu.itemArray) n += [item.title isEqualToString:@"Unload Tabs in Group"];
    return n;
}

static DPTestWindow *MakeWindow(NSString *windowId) {
    DPTestWindow *win = [[DPTestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 800, 600)
                                                        styleMask:NSWindowStyleMaskTitled
                                                          backing:NSBackingStoreBuffered
                                                            defer:YES];
    win.identifier = windowId;
    win.releasedWhenClosed = NO;
    win.mockVisible = YES;
    return win;
}

static _TtC5TabUI7TabView *MakeTabViewWith(DPTestWindow *win, _TtC5TabUI33TabWebContentAttributesController *attrs, NSString *tabID,
                                           NSString *contentID, NSURL *url, NSString *selectionStyle,
                                           _TtC5TabUI14TabContentView **outPane) {
    _TtC5TabUI20TabContentController *ctrl = [_TtC5TabUI20TabContentController new];
    ctrl->attributesController = attrs;
    ctrl.tabID = tabID;
    ctrl.contentID = contentID;
    ctrl.webContentURL = url;

    DPTestViewModel *cvm = [DPTestViewModel new];
    cvm->delegate = ctrl;

    _TtC5TabUI14TabContentView *pane = [[_TtC5TabUI14TabContentView alloc] initWithFrame:NSMakeRect(0, 0, 180, 32)];
    pane->viewModel = cvm;
    pane.retainedController = ctrl;

    DPTestTabController *tabCtrl = [DPTestTabController new];
    tabCtrl->requestedCloseButtonStyle = 0;

    DPTestTabState *state = [DPTestTabState new];
    state.selectionStyle = selectionStyle;
    DPTestSubject *subject = [DPTestSubject new];
    subject.currentValue = state;

    DPTestViewModel *tvm = [DPTestViewModel new];
    tvm->delegate = tabCtrl;
    tvm.stateSubject = subject;
    tvm.tabID = tabID;

    _TtC5TabUI7TabView *tab = [[_TtC5TabUI7TabView alloc] initWithFrame:NSMakeRect(0, 0, 200, 36)];
    tab->viewModel = tvm;
    tab.retainedController = tabCtrl;
    tab.contentViews = @{ (contentID ?: @"pane") : pane };
    [tab addSubview:pane];
    [win.contentView addSubview:tab];
    if (outPane) *outPane = pane;
    return tab;
}

static _TtC5TabUI7TabView *MakeTabView(DPTestWindow *win, NSString *tabID, NSString *contentID, NSString *urlStr,
                                       BOOL isPinned, BOOL isOpenPinned, NSString *selectionStyle,
                                       _TtC5TabUI14TabContentView **outPane) {
    NSURL *url = urlStr ? [NSURL URLWithString:urlStr] : nil;
    DPAttributes159 *attrs = [DPAttributes159 new];
    attrs->isInFavoritesOrPinnedContainer = isPinned;
    attrs->activeURL = isOpenPinned ? (__bridge void *)url : NULL;
    return MakeTabViewWith(win, attrs, tabID, contentID, url, selectionStyle, outPane);
}

static _TtC5TabUI7TabView *MakeTabView160(DPTestWindow *win, NSString *tabID, NSString *contentID, NSString *urlStr,
                                          BOOL isPinned, BOOL isOpen, NSString *selectionStyle,
                                          _TtC5TabUI14TabContentView **outPane) {
    DPAttributes160 *attrs = [DPAttributes160 new];
    attrs->isPinned = isPinned;
    attrs.activeValue = isOpen ? [NSObject new] : nil;
    return MakeTabViewWith(win, attrs, tabID, contentID, urlStr ? [NSURL URLWithString:urlStr] : nil, selectionStyle, outPane);
}

static _TtC5TabUI15TabDockItemView *MakeDockItem(DPTestWindow *win, NSString *itemID, id contentControllers,
                                                 NSString *selectionStyle, NSString *icon) {
    _TtC5TabUI21TabDockItemController *ctrl = [_TtC5TabUI21TabDockItemController new];
    ctrl.itemID = itemID;
    ctrl.contentControllers = contentControllers;

    DPTestTabState *state = [DPTestTabState new];
    state.selectionStyle = selectionStyle;
    state.icon = icon;
    DPTestSubject *subject = [DPTestSubject new];
    subject.currentValue = state;

    DPTestViewModel *vm = [DPTestViewModel new];
    vm->delegate = ctrl;
    vm.stateSubject = subject;

    _TtC5TabUI15TabDockItemView *dock = [[_TtC5TabUI15TabDockItemView alloc] initWithFrame:NSMakeRect(0, 0, 40, 40)];
    dock->viewModel = vm;
    dock.retainedController = ctrl;
    [win.contentView addSubview:dock];
    return dock;
}

// A Dia 1.62 coalesced controller holding one pane per ID, each a TabContentController that reads its URL from attributesController.active.url.
static DPTestCoalescedController *MakeCoalescedController(NSString *tabID, NSArray<NSString *> *paneIDs, NSArray<NSString *> *urls, BOOL pinned) {
    NSMutableDictionary *panes = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < paneIDs.count; i++) {
        DPActive160 *active = [DPActive160 new];
        active.url = [NSURL URLWithString:urls[i]];
        DPAttributes160 *attrs = [DPAttributes160 new];
        attrs->isPinned = pinned;
        attrs.activeValue = active;
        _TtC5TabUI20TabContentController *inner = [_TtC5TabUI20TabContentController new];
        inner->attributesController = attrs;
        inner.tabID = tabID;
        inner.contentID = paneIDs[i];
        DPTestPaneEntry *entry = [DPTestPaneEntry new];
        entry->controller = inner;
        panes[paneIDs[i]] = entry;
    }
    DPTestCoalescedController *coalesced = [DPTestCoalescedController new];
    coalesced.tabID = tabID;
    coalesced->paneControllers = panes;
    return coalesced;
}

// Dia 1.62: contentViews is empty and the tab holds one coalesced view for every pane.
static _TtC5TabUI7TabView *MakeCoalescedTabView(DPTestWindow *win, NSString *tabID, NSArray<NSString *> *paneIDs, NSArray<NSString *> *urls,
                                                BOOL pinned, NSString *selectionStyle, _TtC5TabUI14TabContentView **outPane) {
    DPTestCoalescedController *coalesced = MakeCoalescedController(tabID, paneIDs, urls, pinned);
    DPTestViewModel *cvm = [DPTestViewModel new];
    cvm->delegate = coalesced;
    _TtC5TabUI14TabContentView *pane = [[_TtC5TabUI14TabContentView alloc] initWithFrame:NSMakeRect(0, 0, 180, 32)];
    pane->viewModel = cvm;
    pane.retainedCoalesced = coalesced;

    DPTestTabController *tabCtrl = [DPTestTabController new];
    DPTestTabState *state = [DPTestTabState new];
    state.selectionStyle = selectionStyle;
    DPTestSubject *subject = [DPTestSubject new];
    subject.currentValue = state;
    DPTestViewModel *tvm = [DPTestViewModel new];
    tvm->delegate = tabCtrl;
    tvm.stateSubject = subject;
    tvm.tabID = tabID;

    _TtC5TabUI7TabView *tab = [[_TtC5TabUI7TabView alloc] initWithFrame:NSMakeRect(0, 0, 200, 36)];
    tab->viewModel = tvm;
    tab.retainedController = tabCtrl;
    tab.contentViews = @{};
    tab.coalescedContentView = pane;
    [tab addSubview:pane];
    [win.contentView addSubview:tab];
    if (outPane) *outPane = pane;
    return tab;
}

static ArcWebContents *MakePage(DPTestWindow *win, NSString *paneID, NSString *urlStr, NSInteger visibility,
                                _TtC11ContentPane15ContentPaneView **outContentPane) {
    ArcWebContents *page = [ArcWebContents new];
    page.url = [NSURL URLWithString:urlStr];
    NSView *nv = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
    page.nativeView = nv;
    if (win && paneID) {
        _TtC11ContentPane15ContentPaneView *cp = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
        cp.contentPaneID = paneID;
        [cp addSubview:nv];
        [win.contentView addSubview:cp];
        if (outContentPane) *outContentPane = cp;
    }
    [page setVisibility:visibility];
    return page;
}

static void TestPageStateSurvivesReloadAndMove(void) {
    DPTestWindow *window = MakeWindow(@"WINDOW-RELOAD");
    NSString *oldID = @"F0000000-0000-0000-0000-000000000001";
    NSString *newID = @"F0000000-0000-0000-0000-000000000002";
    _TtC11ContentPane15ContentPaneView *pane;
    ArcWebContents *page = MakePage(window, oldID, @"https://reloaded.test/", 0, &pane);
    pane.contentPaneID = newID;
    DPRecordVisiblePanePages();
    Check(DPPageForPane(window, oldID) == nil && DPPageForPane(window, newID) == page, @"moving a page removes its obsolete pane mapping");

    _TtC3ADK18WebContentChromium *chromium = [_TtC3ADK18WebContentChromium new];
    [chromium webContents:page finalizeDiscardRequest:YES];
    page.isLoading = YES;
    page.isLoading = NO;
    Check(!DPPageIsDiscarded(page), @"a background reload makes its hidden page unloadable again");
    [window close];
}

static DPTestScriptTab *MakeScriptTab(NSString *tabID, NSString *url) {
    DPTestScriptTab *st = [DPTestScriptTab new];
    st.tabId = tabID;
    st.URL = url;
    return st;
}

static void TestASecondUnloadGetsItsOwnDeadline(void) {
    ArcWebContents *page = MakePage(nil, nil, @"https://rerequest.test/", 2, nil);
    DPTestScriptTab *next = MakeScriptTab(@"next", @"https://next.test/");
    DPUnloadPage(page, next);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.5]];
    DPUnloadPage(page, next);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.7]];
    [page setVisibility:0];
    WaitPastHideUnload();
    Check(page.discardCount == 1, @"the first unload deadline cannot cancel a newer request for the same page");
}

static void TestRegularAndSidebarPinnedTabs(_TtC3ADK18WebContentChromium *chromium) {
    DPTestWindow *win = MakeWindow(@"WIN-1");
    NSString *regTabID = @"11111111-1111-1111-1111-111111111111";
    NSString *regPaneID = @"11111111-1111-1111-1111-111111111112";
    NSString *pinHomeTabID = @"22222222-2222-2222-2222-222222222221";
    NSString *pinHomePaneID = @"22222222-2222-2222-2222-222222222222";
    NSString *pinNavTabID = @"33333333-3333-3333-3333-333333333331";
    NSString *pinNavPaneID = @"33333333-3333-3333-3333-333333333332";
    NSString *pinClosedTabID = @"44444444-4444-4444-4444-444444444441";
    NSString *pinClosedPaneID = @"44444444-4444-4444-4444-444444444442";
    NSString *pinFallbackTabID = @"55555555-5555-5555-5555-555555555551";
    NSString *pinFallbackPaneID = @"55555555-5555-5555-5555-555555555552";

    _TtC5TabUI14TabContentView *pinHomePane = nil, *pinNavPane = nil, *pinFallbackPane = nil;
    _TtC5TabUI7TabView *regTab = MakeTabView(win, regTabID, regPaneID, @"https://reg.test/", NO, NO, @"primary", nil);
    _TtC5TabUI7TabView *pinHomeTab = MakeTabView(win, pinHomeTabID, pinHomePaneID, @"https://pinhome.test/", YES, YES, @"none", &pinHomePane);
    _TtC5TabUI7TabView *pinNavTab = MakeTabView(win, pinNavTabID, pinNavPaneID, @"https://pinnav.test/subpage", YES, YES, @"none", &pinNavPane);
    _TtC5TabUI7TabView *pinClosedTab = MakeTabView(win, pinClosedTabID, pinClosedPaneID, @"https://reg.test/", YES, NO, @"none", nil);
    _TtC5TabUI7TabView *pinFallbackTab = MakeTabView(win, pinFallbackTabID, pinFallbackPaneID, @"https://fallback.test/", YES, YES, @"none", &pinFallbackPane);

    DPTestScriptTab *stReg = MakeScriptTab(regTabID, @"https://reg.test/");
    DPTestScriptTab *stPinHome = MakeScriptTab(pinHomeTabID, @"https://pinhome.test/");
    // Saved URL in AppleScript stays at home URL even after pinNav navigated away!
    DPTestScriptTab *stPinNav = MakeScriptTab(pinNavTabID, @"https://pinnav.test/");
    DPTestScriptTab *stPinClosed = MakeScriptTab(pinClosedTabID, @"https://reg.test/");
    DPTestScriptTab *stPinFallback = MakeScriptTab(pinFallbackTabID, @"https://fallback.test/");

    DPTestScriptWindow *sw = [DPTestScriptWindow new];
    sw.windowId = @"WIN-1";
    sw.appleScriptTabs = @[stReg, stPinHome, stPinNav, stPinClosed, stPinFallback];
    sw.activeTab = stReg;

    DPTestAppDelegate *appDel = [DPTestAppDelegate new];
    appDel.appleScriptWindows = @[sw];
    NSApp.delegate = appDel;

    ArcWebContents *regPage = MakePage(win, regPaneID, @"https://reg.test/", 2, nil);
    ArcWebContents *pinHomePage = MakePage(win, pinHomePaneID, @"https://pinhome.test/", 0, nil);
    ArcWebContents *pinNavPage = MakePage(win, pinNavPaneID, @"https://pinnav.test/subpage", 0, nil);

    NSMenu *closedMenu = DPTabContextMenu(pinClosedTab);
    Check([closedMenu itemWithTitle:@"Unload Tab"] == nil, @"sidebar closed pinned tab never offers Unload Tab even when sharing URL");

    NSMenu *homeMenu = DPTabContextMenu(pinHomeTab);
    NSMenuItem *homeItem = [homeMenu itemWithTitle:@"Unload Tab"];
    Check(homeItem != nil && homeItem.enabled, @"sidebar pinned tab at home URL offers enabled Unload Tab");
    Check([homeMenu indexOfItem:homeItem] == [homeMenu indexOfItemWithTitle:@"Close"] - 1, @"Unload Tab inserted right before Close");
    pinHomePage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    Trigger(homeItem);
    Check(pinHomePage.discardCount == 1, @"sidebar pinned tab at home URL unloads via discard");
    Check(pinHomePane.closeClicks == 0, @"sidebar pinned tab discard does not call closeButtonClicked");
    Check(!DPTakeOwnClose(), @"discarding pinned tab does not arm own-close");
    Check([DPTabContextMenu(pinHomeTab) itemWithTitle:@"Unload Tab"] == nil, @"discarded sidebar pinned tab hides Unload Tab without falling through to close");
    [pinHomePage setVisibility:2];
    [pinHomePage setVisibility:0];
    Check([DPTabContextMenu(pinHomeTab) itemWithTitle:@"Unload Tab"] != nil, @"reopened sidebar pinned tab restores Unload Tab");

    NSMenu *navMenu = DPTabContextMenu(pinNavTab);
    NSMenuItem *navItem = [navMenu itemWithTitle:@"Unload Tab"];
    Check(navItem != nil && navItem.enabled, @"navigated sidebar pinned tab offers Unload Tab via contentPaneID");
    pinNavPage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:NO]; };
    Trigger(navItem);
    Check(pinNavPage.discardCount == 1, @"navigated sidebar pinned tab calls discard");
    Check([DPTabContextMenu(pinNavTab) itemWithTitle:@"Unload Tab"] != nil, @"declined discard keeps Unload Tab in menu");
    pinNavPage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    Trigger([DPTabContextMenu(pinNavTab) itemWithTitle:@"Unload Tab"]);
    Check([DPTabContextMenu(pinNavTab) itemWithTitle:@"Unload Tab"] == nil, @"finalized discard hides Unload Tab on navigated pinned tab");

    NSMenuItem *fbItem = [DPTabContextMenu(pinFallbackTab) itemWithTitle:@"Unload Tab"];
    Check(fbItem != nil && fbItem.enabled, @"untracked open pinned tab falls back to keep-pinned close");
    Trigger(fbItem);
    Check(pinFallbackPane.closeClicks == 1 && pinFallbackPane.styleAtClose == 1, @"fallback uses DPCloseKeepingTabStyle (1)");
    Check(DPTakeOwnClose(), @"fallback marks own-close so UndoCloseTab ignores it");

    __block BOOL focusedBefore = NO;
    stPinHome.onFocus = ^(DPTestScriptTab *t) {
        focusedBefore = YES;
        sw.activeTab = t;
        [regPage setVisibility:0];
    };
    regPage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    NSMenuItem *regItem = [DPTabContextMenu(regTab) itemWithTitle:@"Unload Tab"];
    Check(regItem != nil && regItem.enabled, @"front regular tab offers enabled Unload Tab when other tabs exist");
    Trigger(regItem);
    DrainMainQueue();
    Check(focusedBefore && regPage.discardCount == 0, @"front tab isn't discarded the moment it's hidden");
    WaitPastHideUnload();
    Check(focusedBefore, @"front tab focuses another tab before discarding");
    Check(regPage.discardCount == 1, @"front tab discards after visibility leaves visible");

    regTab.contentViews = @{ @"a" : [[NSView alloc] init], @"b" : [[NSView alloc] init] };
    Check([DPTabContextMenu(regTab) itemWithTitle:@"Unload Tab"] == nil, @"split TabView never offers Unload Tab");

    NSString *rowTabID = @"66666666-6666-6666-6666-666666666661";
    NSString *rowPaneID = @"66666666-6666-6666-6666-666666666662";
    DPTestTabState *rowState = [DPTestTabState new];
    rowState.contentIDs = [NSString stringWithFormat:@"[%@]", rowPaneID];
    DPTestSubject *rowSubject = [DPTestSubject new];
    rowSubject.currentValue = rowState;
    DPTestViewModel *rowVM = [DPTestViewModel new];
    rowVM.stateSubject = rowSubject;
    rowVM.tabID = rowTabID;
    _TtC5TabUI7TabView *rowTab = [[_TtC5TabUI7TabView alloc] initWithFrame:NSMakeRect(0, 0, 200, 36)];
    rowTab->viewModel = rowVM;
    [win.contentView addSubview:rowTab];
    ArcWebContents *rowPage = MakePage(win, rowPaneID, @"https://rowfallback.test/", 0, nil);
    NSMenuItem *rowItem = [DPTabContextMenu(rowTab) itemWithTitle:@"Unload Tab"];
    Check(rowItem != nil && rowItem.enabled, @"TabView without contentViews resolves page via contentIDs");
    Trigger(rowItem);
    Check(rowPage.discardCount == 1, @"TabView contentIDs fallback discards page");

    [chromium webContents:rowPage didCloseWithSessionID:@4];
    [chromium webContents:regPage didCloseWithSessionID:@1];
    [chromium webContents:pinHomePage didCloseWithSessionID:@2];
    [chromium webContents:pinNavPage didCloseWithSessionID:@3];
    NSApp.delegate = nil;
    win.mockVisible = NO;
    [win close];
}

@interface _TtC5Popup19PlatformPopupWindow : NSWindow
@end
@implementation _TtC5Popup19PlatformPopupWindow
@end

static void TestDockAndTopTabPinnedTabs(_TtC3ADK18WebContentChromium *chromium) {
    DPTestWindow *win = MakeWindow(@"WIN-DOCK");
    NSString *dockColdTabID = @"A1111111-1111-1111-1111-111111111111";
    NSString *dockColdPaneID = @"A1111111-1111-1111-1111-111111111112";
    NSString *dockHomeTabID = @"A2222222-2222-2222-2222-222222222221";
    NSString *dockHomePaneID = @"A2222222-2222-2222-2222-222222222222";
    NSString *dockNavTabID = @"A3333333-3333-3333-3333-333333333331";
    NSString *dockNavPaneID = @"A3333333-3333-3333-3333-333333333332";
    NSString *dockFrontTabID = @"A4444444-4444-4444-4444-444444444441";
    NSString *dockFrontPaneID = @"A4444444-4444-4444-4444-444444444442";
    NSString *dockGroupID = @"A5555555-5555-5555-5555-555555555551";

    _TtC5TabUI15TabDockItemView *coldDock = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", dockColdTabID],
                                                         @{ dockColdPaneID : @"ContentController" }, nil, @"favicon");
    _TtC5TabUI15TabDockItemView *homeDock = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", dockHomeTabID],
                                                         @{ dockHomePaneID : @"ContentController" }, nil, @"favicon");
    DPTestUnbridgedDict *unbridged = [DPTestUnbridgedDict new];
    unbridged.rawDescription = [NSString stringWithFormat:@"[ContentPaneID(%@): TabUI.ContentController]", dockNavPaneID];
    _TtC5TabUI15TabDockItemView *navDock = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", dockNavTabID],
                                                        unbridged, nil, @"favicon");
    _TtC5TabUI15TabDockItemView *frontDock = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", dockFrontTabID],
                                                          @{ dockFrontPaneID : @"ContentController" }, nil, @"favicon");
    _TtC5TabUI15TabDockItemView *groupDock = MakeDockItem(win, [NSString stringWithFormat:@"group(%@)", dockGroupID],
                                                          @{}, nil, @"folder");
    DPTestUnbridgedDict *splitControllers = [DPTestUnbridgedDict new];
    splitControllers.rawDescription = @"[11111111-2222-3333-4444-555555555555: C1, 66666666-7777-8888-9999-AAAAAAAAAAAA: C2]";
    _TtC5TabUI15TabDockItemView *splitDock = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", dockHomeTabID],
                                                          splitControllers, nil, @"split(count: 2)");

    DPTestScriptTab *stCold = MakeScriptTab(dockColdTabID, @"https://cold.test/");
    DPTestScriptTab *stHome = MakeScriptTab(dockHomeTabID, @"https://dockhome.test/");
    DPTestScriptTab *stNav = MakeScriptTab(dockNavTabID, @"https://docknav.test/");
    DPTestScriptTab *stFront = MakeScriptTab(dockFrontTabID, @"https://dockfront.test/");

    DPTestScriptWindow *sw = [DPTestScriptWindow new];
    sw.windowId = @"WIN-DOCK";
    sw.appleScriptTabs = @[stCold, stHome, stNav, stFront];
    sw.activeTab = stFront;

    DPTestAppDelegate *appDel = [DPTestAppDelegate new];
    appDel.appleScriptWindows = @[sw];
    NSApp.delegate = appDel;

    ArcWebContents *homePage = MakePage(nil, nil, @"https://dockhome.test/", 0, nil);
    // Navigated page attached to navPaneID; appleScriptTab still says https://docknav.test/ while page is at https://cold.test/!
    // This ALSO tests shared-URL safety: coldDock's saved URL is https://cold.test/, so coldDock must NOT steal navPage!
    ArcWebContents *navPage = MakePage(win, dockNavPaneID, @"https://cold.test/", 0, nil);
    ArcWebContents *frontPage = MakePage(win, dockFrontPaneID, @"https://dockfront.test/", 2, nil);

    Check([DPTabContextMenu(coldDock) itemWithTitle:@"Unload Tab"] == nil, @"cold dock tile never steals another pane's navigated page");

    Check([DPTabContextMenu(groupDock) itemWithTitle:@"Unload Tab"] == nil, @"group dock tile skipped");
    Check([DPTabContextMenu(splitDock) itemWithTitle:@"Unload Tab"] == nil, @"split dock tile skipped");

    NSMenu *homeMenu = DPTabContextMenu(homeDock);
    NSMenuItem *homeItem = [homeMenu itemWithTitle:@"Unload Tab"];
    Check(homeItem != nil && homeItem.enabled, @"background dock tile offers enabled Unload Tab via URL fallback");
    Check([homeMenu indexOfItem:homeItem] == [homeMenu indexOfItemWithTitle:@"Delete"] - 1, @"Unload Tab inserted before Delete on pinned tile");
    homePage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    Trigger(homeItem);
    Check(homePage.discardCount == 1, @"background dock tile discards via ArcWebContents.discard");
    Check([DPTabContextMenu(homeDock) itemWithTitle:@"Unload Tab"] == nil, @"discarded dock tile hides Unload Tab");
    [homePage setVisibility:2];
    [homePage setVisibility:0];
    Check([DPTabContextMenu(homeDock) itemWithTitle:@"Unload Tab"] != nil, @"reopened dock tile restores Unload Tab");

    NSMenuItem *navItem = [DPTabContextMenu(navDock) itemWithTitle:@"Unload Tab"];
    Check(navItem != nil && navItem.enabled, @"navigated dock tile with unbridged contentControllers offers Unload Tab");
    navPage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    Trigger(navItem);
    Check(navPage.discardCount == 1, @"navigated dock tile discards its own page");
    Check([DPTabContextMenu(navDock) itemWithTitle:@"Unload Tab"] == nil, @"discarded navigated dock tile hides Unload Tab");

    __block BOOL switchedAway = NO;
    stNav.onFocus = ^(DPTestScriptTab *t) {
        switchedAway = YES;
        sw.activeTab = t;
        [frontPage setVisibility:0];
    };
    stHome.onFocus = stNav.onFocus;
    stCold.onFocus = stNav.onFocus;
    frontPage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    NSMenuItem *frontItem = [DPTabContextMenu(frontDock) itemWithTitle:@"Unload Tab"];
    Check(frontItem != nil && frontItem.enabled, @"front dock tile offers enabled Unload Tab even when selectionStyle is nil");
    Trigger(frontItem);
    WaitPastHideUnload();
    Check(switchedAway && frontPage.discardCount == 1, @"front dock tile switches to before and discards on hide");

    [frontPage setVisibility:2];
    sw.appleScriptTabs = @[stFront];
    sw.activeTab = stFront;
    NSMenuItem *onlyItem = [DPTabContextMenu(frontDock) itemWithTitle:@"Unload Tab"];
    Check(onlyItem != nil && !onlyItem.enabled, @"front dock tile disables Unload Tab when it is the only tab");

    NSString *err = DPUnloadTab.verify(&DPUnloadTab);
    Check(err == nil, [NSString stringWithFormat:@"DPVerifyUnloadTab passes with dock tiles (got: %@)", err]);

    ArcWebContents *peekPage = [ArcWebContents new];
    peekPage.url = [NSURL URLWithString:@"https://cold.test/"];
    DPPeekCard *peekCard = [[DPPeekCard alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
    NSView *peekNV = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 400)];
    [peekCard addSubview:peekNV];
    [win.contentView addSubview:peekCard];
    peekPage.nativeView = peekNV;
    [peekPage setVisibility:2];
    Check([DPTabContextMenu(coldDock) itemWithTitle:@"Unload Tab"] == nil, @"cold tab never steals a Peek card's page sharing its URL");

    _TtC5Popup19PlatformPopupWindow *popupWin = [[_TtC5Popup19PlatformPopupWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                                                                                   styleMask:NSWindowStyleMaskBorderless
                                                                                                     backing:NSBackingStoreBuffered defer:YES];
    popupWin.releasedWhenClosed = NO;
    ArcWebContents *littlePage = [ArcWebContents new];
    littlePage.url = [NSURL URLWithString:@"https://cold.test/"];
    NSView *littleNV = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    [popupWin.contentView addSubview:littleNV];
    littlePage.nativeView = littleNV;
    [littlePage setVisibility:2];
    Check([DPTabContextMenu(coldDock) itemWithTitle:@"Unload Tab"] == nil, @"cold tab never steals a Little Dia popup page sharing its URL");

    [chromium webContents:peekPage didCloseWithSessionID:@13];
    [chromium webContents:littlePage didCloseWithSessionID:@14];
    [peekCard removeFromSuperview];
    [popupWin close];

    [chromium webContents:homePage didCloseWithSessionID:@10];
    [chromium webContents:navPage didCloseWithSessionID:@11];
    [chromium webContents:frontPage didCloseWithSessionID:@12];
    NSApp.delegate = nil;
    win.mockVisible = NO;
    [win close];
}

static void Coalesce162(_TtC5TabUI7TabView *tab, NSDictionary<NSString *, _TtC5TabUI14TabContentView *> *panes) {
    DPTestCoalescedContent *coalesced = [DPTestCoalescedContent new];
    NSMutableDictionary *controllers = [NSMutableDictionary new];
    for (NSString *paneID in panes) {
        DPTestPaneController *paneController = [DPTestPaneController new];
        paneController.controller = panes[paneID].retainedController;
        controllers[paneID] = paneController;
    }
    coalesced.paneControllers = controllers;
    coalesced->closeKeepingTabButtonDeletesTab = YES;
    tab.retainedController.coalescedContentController = coalesced;
    for (_TtC5TabUI14TabContentView *pane in panes.allValues) ((DPTestViewModel *)pane->viewModel)->delegate = coalesced;
    tab.contentViews = @{};
}

static void TestDia162CoalescedRows(void) {
    DPTestWindow *win = MakeWindow(@"WIN-162");
    NSString *openPaneID = @"81111111-1111-1111-1111-111111111112", *otherPaneID = @"82222222-2222-2222-2222-222222222222";
    _TtC5TabUI14TabContentView *openPane = nil, *otherPane = nil;
    _TtC5TabUI7TabView *openTab = MakeTabView160(win, @"81111111-1111-1111-1111-111111111111", openPaneID,
                                                 @"https://open162.test/", YES, YES, @"primary", &openPane);
    MakeTabView160(win, @"82222222-2222-2222-2222-222222222221", otherPaneID, @"https://other162.test/", YES, YES, @"none", &otherPane);
    Coalesce162(openTab, @{ openPaneID : openPane });

    Check(DPIsOpenPinned(openPane), @"a Dia 1.62 pinned row with a page open reads as open through its coalesced content");
    DPPinnedTabCloseButton.on = YES;
    DPPinnedTabMinusButton.on = YES;
    Check(DPMinusController(openPane) != nil, @"the Dia 1.62 open pinned row you're on gets the minus button");
    NSImage *dia = [NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close"];
    openPane->$__lazy_storage_$_closeButton = [NSButton new];
    openPane->$__lazy_storage_$_closeButton.image = dia;
    [win.contentView layoutSubtreeIfNeeded];
    NSString *err = DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton);
    Check([err isEqualToString:@"open pinned tab has no minus button"],
          [NSString stringWithFormat:@"a Dia 1.62 open pinned row you're on wants the minus button (got: %@)", err]);
    DPMinus = DPMinus ?: [NSImage imageWithSystemSymbolName:@"minus" accessibilityDescription:@"Close"];
    openPane->$__lazy_storage_$_closeButton.image = DPMinus;
    err = DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton);
    Check(err == nil, [NSString stringWithFormat:@"the minus button verifies on a Dia 1.62 open pinned row (got: %@)", err]);
    DPClickKeepingTab(openPane, ^{ [openPane closeButtonClicked]; });
    Check(openPane.closeClicks == 1 && openPane.styleAtClose == 1 && !openPane.deletedTabAtClose,
          @"the minus on a Dia 1.62 pinned row closes its page and keeps the tab");
    DPTestCoalescedContent *coalesced = openTab.retainedController.coalescedContentController;
    Check(coalesced->closeKeepingTabButtonDeletesTab, @"Dia's own delete-on-close setting comes back after the minus click");

    Coalesce162(openTab, @{ openPaneID : openPane, otherPaneID : otherPane });
    Check(DPMinusController(openPane) == nil, @"a Dia 1.62 pinned row showing a split gets no minus button");
    DPPinnedTabMinusButton.on = NO;
    DPPinnedTabCloseButton.on = NO;
    win.mockVisible = NO;
    [win close];
}

static void TestDia160Attributes(_TtC3ADK18WebContentChromium *chromium) {
    DPTestWindow *win = MakeWindow(@"WIN-160");
    NSString *regTabID = @"71111111-1111-1111-1111-111111111111";
    NSString *regPaneID = @"71111111-1111-1111-1111-111111111112";
    NSString *homeTabID = @"72222222-2222-2222-2222-222222222221";
    NSString *homePaneID = @"72222222-2222-2222-2222-222222222222";
    NSString *openTabID = @"73333333-3333-3333-3333-333333333331";
    NSString *openPaneID = @"73333333-3333-3333-3333-333333333332";
    NSString *closedTabID = @"74444444-4444-4444-4444-444444444441";
    NSString *closedPaneID = @"74444444-4444-4444-4444-444444444442";

    _TtC5TabUI14TabContentView *regPane = nil, *homePane = nil, *openPane = nil, *closedPane = nil;
    _TtC5TabUI7TabView *regTab = MakeTabView160(win, regTabID, regPaneID, @"https://reg160.test/", NO, YES, @"primary", &regPane);
    _TtC5TabUI7TabView *homeTab = MakeTabView160(win, homeTabID, homePaneID, @"https://home160.test/", YES, YES, @"none", &homePane);
    _TtC5TabUI7TabView *openTab = MakeTabView160(win, openTabID, openPaneID, @"https://open160.test/", YES, YES, @"none", &openPane);
    _TtC5TabUI7TabView *closedTab = MakeTabView160(win, closedTabID, closedPaneID, @"https://closed160.test/", YES, NO, @"none", &closedPane);
    DPAttributes160 *closedAttrs = (DPAttributes160 *)closedPane.retainedController->attributesController;
    Check(closedAttrs->active[0] != 0 && DPSwiftValue(closedAttrs, @"active") == nil, @"1.60 closed pane has bytes in active but no value");

    Check(DPIsOpenPinned(openPane) && DPIsOpenPinned(homePane), @"1.60 pinned panes with an active page are open");
    Check(!DPIsOpenPinned(closedPane), @"1.60 pinned pane without an active page is closed, whatever its bytes");
    Check(!DPIsOpenPinned(regPane), @"1.60 unpinned pane is never an open pinned one");
    DPAttributes160 *flipped = (DPAttributes160 *)openPane.retainedController->attributesController;
    flipped->isPinned = NO;
    Check(!DPIsOpenPinned(openPane), @"1.60 isPinned off makes a pane unpinned");
    flipped->isPinned = YES;

    DPTestScriptWindow *sw = [DPTestScriptWindow new];
    sw.windowId = @"WIN-160";
    DPTestScriptTab *stReg = MakeScriptTab(regTabID, @"https://reg160.test/");
    sw.appleScriptTabs = @[stReg, MakeScriptTab(homeTabID, @"https://home160.test/"), MakeScriptTab(openTabID, @"https://open160.test/"),
                           MakeScriptTab(closedTabID, @"https://closed160.test/")];
    sw.activeTab = stReg;
    DPTestAppDelegate *appDel = [DPTestAppDelegate new];
    appDel.appleScriptWindows = @[sw];
    NSApp.delegate = appDel;

    ArcWebContents *regPage = MakePage(win, regPaneID, @"https://reg160.test/", 2, nil);
    ArcWebContents *homePage = MakePage(win, homePaneID, @"https://home160.test/", 0, nil);
    ArcWebContents *closedPage = MakePage(nil, nil, @"https://closed160.test/", 0, nil);

    Check([DPTabContextMenu(closedTab) itemWithTitle:@"Unload Tab"] == nil, @"1.60 closed pinned tab never offers Unload Tab even with a page at its URL");

    NSMenuItem *homeItem = [DPTabContextMenu(homeTab) itemWithTitle:@"Unload Tab"];
    Check(homeItem != nil && homeItem.enabled, @"1.60 open pinned tab offers enabled Unload Tab");
    homePage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    Trigger(homeItem);
    Check(homePage.discardCount == 1 && homePane.closeClicks == 0, @"1.60 open pinned tab unloads via discard");
    Check([DPTabContextMenu(homeTab) itemWithTitle:@"Unload Tab"] == nil, @"1.60 discarded pinned tab hides Unload Tab");

    NSMenuItem *openItem = [DPTabContextMenu(openTab) itemWithTitle:@"Unload Tab"];
    Check(openItem != nil && openItem.enabled, @"1.60 untracked open pinned tab falls back to keep-pinned close");
    Trigger(openItem);
    Check(openPane.closeClicks == 1 && openPane.styleAtClose == 1 && DPTakeOwnClose(), @"1.60 fallback closes the page but keeps the tab pinned");

    Check([DPTabContextMenu(regTab) itemWithTitle:@"Unload Tab"] != nil, @"1.60 unpinned tab offers Unload Tab");
    NSString *err = DPUnloadTab.verify(&DPUnloadTab);
    Check(err == nil, [NSString stringWithFormat:@"1.60 verifies (got: %@)", err]);

    id openAttrs = openPane.retainedController->attributesController;
    for (id replacement in @[ [DPAttributes160Renamed new], [DPAttributesUnknown new] ]) {
        openPane.retainedController->attributesController = replacement;
        err = DPUnloadTab.verify(&DPUnloadTab);
        Check([err isEqualToString:@"can't tell which pinned tabs are unloaded"],
              [NSString stringWithFormat:@"%@ fails verify (got: %@)", NSStringFromClass([replacement class]), err]);
    }
    openPane.retainedController->attributesController = openAttrs;
    DPUnloadTab.on = NO;
    openPane.retainedController->attributesController = [DPAttributesUnknown new];
    Check(DPUnloadTab.verify(&DPUnloadTab) == nil, @"1.60 unknown attributes pass verify while off");
    openPane.retainedController->attributesController = openAttrs;
    DPUnloadTab.on = YES;

    // Minus button: the same attributes tell it which tabs have a page open.
    DPMinus = [NSImage imageWithSystemSymbolName:@"minus" accessibilityDescription:@"Close"];
    NSImage *dia = [NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close"];
    for (_TtC5TabUI14TabContentView *pane in @[ regPane, homePane, openPane, closedPane ]) {
        pane->$__lazy_storage_$_closeButton = [NSButton new];
        pane->$__lazy_storage_$_closeButton.image = dia;
    }
    [win.contentView layoutSubtreeIfNeeded];
    Check(!openPane.needsLayout && !closedPane.needsLayout, @"1.60 panes settled layout");

    DPPinnedTabCloseButton.on = NO;
    Check(DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton) == nil, @"1.60 minus button verifies while off");
    DPPinnedTabCloseButton.on = YES;
    DPPinnedTabMinusButton.on = YES;
    err = DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton);
    Check(err == nil, [NSString stringWithFormat:@"1.60 open pinned panes you aren't on keep Dia's button (got: %@)", err]);
    Check(DPMinusController(openPane) == nil && DPMinusController(homePane) == nil, @"1.60 open pinned panes you aren't on get no minus button");
    DPTestTabState *openState = DPTabState(openTab);
    openState.selectionStyle = @"primary";
    Check(DPMinusController(openPane) != nil && DPMinusController(closedPane) == nil, @"1.60 only the open pinned pane you're on gets the minus button");
    err = DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton);
    Check([err isEqualToString:@"open pinned tab has no minus button"], [NSString stringWithFormat:@"1.60 the open pinned pane you're on wants the minus button (got: %@)", err]);
    openPane->$__lazy_storage_$_closeButton.image = DPMinus;
    err = DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton);
    Check(err == nil, [NSString stringWithFormat:@"1.60 minus button verifies on the open pinned pane you're on (got: %@)", err]);

    NSImage *remove = [NSImage imageWithSystemSymbolName:@"minus" accessibilityDescription:@"remove"];
    for (_TtC5TabUI7TabView *tab in @[ homeTab, openTab, closedTab ]) ((DPTestTabController *)tab.retainedController)->requestedCloseButtonStyle = 1;
    Check(DPNeedsCloseIcon(homePane, remove), @"1.60 an open pinned tab you aren't on shows a close button");
    Check(DPNeedsCloseIcon(closedPane, remove), @"1.60 a closed pinned tab shows a close button");
    Check(!DPNeedsCloseIcon(openPane, remove), @"1.60 the open pinned tab you're on keeps the minus button, not a close button");
    for (_TtC5TabUI7TabView *tab in @[ homeTab, openTab, closedTab ]) ((DPTestTabController *)tab.retainedController)->requestedCloseButtonStyle = 0;
    homePane->$__lazy_storage_$_closeButton.image = DPMinus;
    closedPane->$__lazy_storage_$_closeButton.image = DPMinus;
    err = DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton);
    Check(err == nil, @"1.60 a closed pinned pane may keep a minus button until it lays out");
    DPPinnedTabMinusButton.on = NO;
    err = DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton);
    Check([err isEqualToString:@"tab keeps the minus button"], [NSString stringWithFormat:@"1.60 minus button must go when off (got: %@)", err]);
    DPPinnedTabMinusButton.on = YES;
    closedPane->$__lazy_storage_$_closeButton.image = dia;
    for (id replacement in @[ [DPAttributes160Renamed new], [DPAttributesUnknown new] ]) {
        openPane.retainedController->attributesController = replacement;
        err = DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton);
        Check([err isEqualToString:@"can't tell which tabs have a page open"],
              [NSString stringWithFormat:@"%@ fails minus button verify (got: %@)", NSStringFromClass([replacement class]), err]);
    }
    openPane.retainedController->attributesController = openAttrs;
    openState.selectionStyle = @"none";
    DPPinnedTabMinusButton.on = NO;
    DPPinnedTabCloseButton.on = NO;

    [chromium webContents:regPage didCloseWithSessionID:@40];
    [chromium webContents:homePage didCloseWithSessionID:@41];
    [chromium webContents:closedPage didCloseWithSessionID:@42];
    NSApp.delegate = nil;
    win.mockVisible = NO;
    [win close];
}

static void TestMultiWindowSyncedAndSharedURL(_TtC3ADK18WebContentChromium *chromium) {
    DPTestWindow *win1 = MakeWindow(@"WIN-S1");
    DPTestWindow *win2 = MakeWindow(@"WIN-S2");
    NSString *syncTabID = @"B1111111-1111-1111-1111-111111111111";
    NSString *syncPaneID = @"B1111111-1111-1111-1111-111111111112";
    NSString *otherTabID = @"B2222222-2222-2222-2222-222222222221";
    NSString *dup1TabID = @"B3333333-3333-3333-3333-333333333331";
    NSString *dup1PaneID = @"B3333333-3333-3333-3333-333333333332";
    NSString *dup2TabID = @"B4444444-4444-4444-4444-444444444441";
    NSString *dup2PaneID = @"B4444444-4444-4444-4444-444444444442";

    _TtC5TabUI15TabDockItemView *dock1 = MakeDockItem(win1, [NSString stringWithFormat:@"tab(%@)", syncTabID],
                                                      @{ syncPaneID : @"C" }, @"primary", @"favicon");
    _TtC5TabUI15TabDockItemView *dock2 = MakeDockItem(win2, [NSString stringWithFormat:@"tab(%@)", syncTabID],
                                                      @{ syncPaneID : @"C" }, nil, @"favicon");
    _TtC5TabUI15TabDockItemView *dup1 = MakeDockItem(win1, [NSString stringWithFormat:@"tab(%@)", dup1TabID],
                                                     @{ dup1PaneID : @"C" }, nil, @"favicon");
    _TtC5TabUI15TabDockItemView *dup2 = MakeDockItem(win1, [NSString stringWithFormat:@"tab(%@)", dup2TabID],
                                                     @{ dup2PaneID : @"C" }, nil, @"favicon");

    DPTestScriptTab *stSync1 = MakeScriptTab(syncTabID, @"https://synced.test/");
    DPTestScriptTab *stSync2 = MakeScriptTab(syncTabID, @"https://synced.test/");
    DPTestScriptTab *stOther = MakeScriptTab(otherTabID, @"https://other.test/");
    DPTestScriptTab *stDup1 = MakeScriptTab(dup1TabID, @"https://dup.test/");
    DPTestScriptTab *stDup2 = MakeScriptTab(dup2TabID, @"https://dup.test/");

    DPTestScriptProfile *p1 = [DPTestScriptProfile new];
    p1.appleScriptTabs = @[stSync1, stDup1, stDup2];
    DPTestScriptWindow *sw1 = [DPTestScriptWindow new];
    sw1.windowId = @"WIN-S1";
    sw1.appleScriptTabs = p1.appleScriptTabs;
    sw1.appleScriptProfiles = @[p1];
    sw1.activeTab = stSync1;

    DPTestScriptProfile *p2 = [DPTestScriptProfile new];
    p2.appleScriptTabs = @[stSync2, stOther];
    DPTestScriptWindow *sw2 = [DPTestScriptWindow new];
    sw2.windowId = @"WIN-S2";
    sw2.appleScriptTabs = p2.appleScriptTabs;
    sw2.appleScriptProfiles = @[p2];
    sw2.activeTab = stOther;

    DPTestAppDelegate *appDel = [DPTestAppDelegate new];
    appDel.appleScriptWindows = @[sw1, sw2];
    NSApp.delegate = appDel;

    ArcWebContents *bgSynced = MakePage(nil, nil, @"https://synced.test/", 0, nil);
    NSMenuItem *dedupItem = [DPTabContextMenu(dock2) itemWithTitle:@"Unload Tab"];
    Check(dedupItem != nil && dedupItem.enabled, @"synced pinned tab across 2 windows deduplicates tabID in DPPageByURL");
    [chromium webContents:bgSynced didCloseWithSessionID:@20];
    Check([DPTabContextMenu(dock2) itemWithTitle:@"Unload Tab"] == nil, @"didCloseWithSessionID clears closed page immediately");

    ArcWebContents *sharedPage = MakePage(win1, syncPaneID, @"https://synced.test/", 2, nil);
    NSMenuItem *inWin2Visible = [DPTabContextMenu(dock2) itemWithTitle:@"Unload Tab"];
    Check(inWin2Visible != nil && !inWin2Visible.enabled, @"synced page visible in win1 disables Unload Tab in win2");
    NSString *verifyErr = DPUnloadTab.verify(&DPUnloadTab);
    Check(verifyErr == nil, [NSString stringWithFormat:@"verify passes for synced pinned tab visible in other window (%@)", verifyErr]);
    [sharedPage setVisibility:0];
    NSMenuItem *inWin2Hidden = [DPTabContextMenu(dock2) itemWithTitle:@"Unload Tab"];
    Check(inWin2Hidden != nil && inWin2Hidden.enabled, @"synced page hidden in win1 enables Unload Tab in win2");

    ArcWebContents *pageWin2 = MakePage(win2, syncPaneID, @"https://synced.test/", 0, nil);
    Trigger([DPTabContextMenu(dock1) itemWithTitle:@"Unload Tab"]);
    Check(sharedPage.discardCount == 1 && pageWin2.discardCount == 0, @"per-window pages unload independently for win1");
    Trigger([DPTabContextMenu(dock2) itemWithTitle:@"Unload Tab"]);
    Check(pageWin2.discardCount == 1, @"per-window pages unload independently for win2");

    ArcWebContents *dupPage1 = MakePage(win1, dup1PaneID, @"https://dup.test/", 0, nil);
    ArcWebContents *dupPage2 = MakePage(win1, dup2PaneID, @"https://dup.test/", 0, nil);
    Trigger([DPTabContextMenu(dup1) itemWithTitle:@"Unload Tab"]);
    Check(dupPage1.discardCount == 1 && dupPage2.discardCount == 0, @"shared-URL tab 1 unloads only its own page");
    Trigger([DPTabContextMenu(dup2) itemWithTitle:@"Unload Tab"]);
    Check(dupPage2.discardCount == 1, @"shared-URL tab 2 unloads only its own page");

    [chromium webContents:sharedPage didCloseWithSessionID:@21];
    [chromium webContents:pageWin2 didCloseWithSessionID:@22];
    [chromium webContents:dupPage1 didCloseWithSessionID:@23];
    [chromium webContents:dupPage2 didCloseWithSessionID:@24];
    NSApp.delegate = nil;
    win1.mockVisible = NO;
    win2.mockVisible = NO;
    [win1 close];
    [win2 close];
}

static void TestOffPausedAndVerify(_TtC3ADK18WebContentChromium *chromium) {
    DPTestWindow *win = MakeWindow(@"WIN-OFF");
    NSString *tab1ID = @"C1111111-1111-1111-1111-111111111111";
    NSString *pane1ID = @"C1111111-1111-1111-1111-111111111112";
    NSString *tab2ID = @"C2222222-2222-2222-2222-222222222221";
    NSString *pane2ID = @"C2222222-2222-2222-2222-222222222222";

    _TtC5TabUI7TabView *tab1 = MakeTabView(win, tab1ID, pane1ID, @"https://off1.test/", NO, NO, @"primary", nil);
    _TtC5TabUI15TabDockItemView *dock2 = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", tab2ID],
                                                      @{ pane2ID : @"C" }, nil, @"favicon");

    DPTestScriptTab *st1 = MakeScriptTab(tab1ID, @"https://off1.test/");
    DPTestScriptTab *st2 = MakeScriptTab(tab2ID, @"https://off2.test/");
    DPTestScriptWindow *sw = [DPTestScriptWindow new];
    sw.windowId = @"WIN-OFF";
    sw.appleScriptTabs = @[st1, st2];
    sw.activeTab = st1;
    DPTestAppDelegate *appDel = [DPTestAppDelegate new];
    appDel.appleScriptWindows = @[sw];
    NSApp.delegate = appDel;

    ArcWebContents *page1 = MakePage(win, pane1ID, @"https://off1.test/", 2, nil);
    ArcWebContents *page2 = MakePage(win, pane2ID, @"https://off2.test/", 0, nil);

    st2.onFocus = ^(DPTestScriptTab *t) {
        DPUnloadTab.on = NO;
        [page1 setVisibility:0];
    };
    Trigger([DPTabContextMenu(tab1) itemWithTitle:@"Unload Tab"]);
    WaitPastHideUnload();
    Check(page1.discardCount == 0, @"turning tweak off prevents queued unload-on-hide from discarding");

    Check([DPTabContextMenu(tab1) itemWithTitle:@"Unload Tab"] == nil, @"off state adds no Unload Tab to TabView");
    Check([DPTabContextMenu(dock2) itemWithTitle:@"Unload Tab"] == nil, @"off state adds no Unload Tab to TabDockItemView");
    NSString *offErr = DPUnloadTab.verify(&DPUnloadTab);
    Check(offErr == nil, [NSString stringWithFormat:@"verify passes when off (%@)", offErr]);

    DPUnloadTab.on = YES;
    [dock2 removeFromSuperview];
    [page1 setVisibility:2];
    NSString *noPinnedErr = DPUnloadTab.verify(&DPUnloadTab);
    Check(noPinnedErr == nil, [NSString stringWithFormat:@"verify passes with 0 pinned tabs (%@)", noPinnedErr]);

    [chromium webContents:page1 didCloseWithSessionID:@30];
    [chromium webContents:page2 didCloseWithSessionID:@31];
    NSApp.delegate = nil;
    win.mockVisible = NO;
    [win close];
}

static void TestNonTabIsolationAndEdgeCases(_TtC3ADK18WebContentChromium *chromium) {
    DPTestWindow *win = MakeWindow(@"WIN-NONTAB");
    DPTestWindow *popupWin = MakeWindow(@"WIN-POPUP");
    NSString *coldTabID = @"D1111111-1111-1111-1111-111111111111";
    NSString *coldPaneID = @"D1111111-1111-1111-1111-111111111112";
    NSString *bgTabID = @"D2222222-2222-2222-2222-222222222221";
    NSString *bgPaneID = @"D2222222-2222-2222-2222-222222222222";
    NSString *frontTabID = @"D3333333-3333-3333-3333-333333333331";
    NSString *frontPaneID = @"D3333333-3333-3333-3333-333333333332";

    _TtC5TabUI15TabDockItemView *coldDock = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", coldTabID],
                                                         @{ coldPaneID : @"C" }, nil, @"favicon");
    _TtC5TabUI15TabDockItemView *bgDock = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", bgTabID],
                                                       @{ bgPaneID : @"C" }, nil, @"favicon");
    _TtC5TabUI7TabView *frontTab = MakeTabView(win, frontTabID, frontPaneID, @"https://front.test/", NO, NO, @"primary", nil);

    DPTestScriptTab *stCold = MakeScriptTab(coldTabID, @"https://shared-peek.test/");
    DPTestScriptTab *stBg = MakeScriptTab(bgTabID, @"https://shared-bg.test/");
    DPTestScriptTab *stFront = MakeScriptTab(frontTabID, @"https://front.test/");
    DPTestScriptWindow *sw = [DPTestScriptWindow new];
    sw.windowId = @"WIN-NONTAB";
    sw.appleScriptTabs = @[stCold, stBg, stFront];
    sw.activeTab = stFront;
    DPTestAppDelegate *appDel = [DPTestAppDelegate new];
    appDel.appleScriptWindows = @[sw];
    NSApp.delegate = appDel;

    _TtC11ContentPane15ContentPaneView *frontPane = nil;
    ArcWebContents *frontPage = MakePage(win, frontPaneID, @"https://front.test/", 2, &frontPane);
    DPPeekCard *peekCard = [[DPPeekCard alloc] initWithFrame:frontPane.bounds];
    [frontPane addSubview:peekCard];
    ArcWebContents *peekPage = [ArcWebContents new];
    peekPage.url = [NSURL URLWithString:@"https://shared-peek.test/"];
    peekPage.nativeView = [[NSView alloc] initWithFrame:peekCard.bounds];
    [peekCard addSubview:peekPage.nativeView];
    [peekPage setVisibility:2];
    Check(!DPPageIsTracked(peekPage), @"Peek card WebContents inside ContentPaneView is excluded from tracking");

    ArcWebContents *markedPeek = [ArcWebContents new];
    markedPeek.url = [NSURL URLWithString:@"https://shared-bg.test/"];
    objc_setAssociatedObject(markedPeek, NSSelectorFromString(@"dp_nonTabWebContents"), @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [markedPeek setVisibility:2];
    Check(!DPPageIsTracked(markedPeek), @"dp_nonTabWebContents marker excludes WebContents before mounting");

    ArcWebContents *popupPage = [ArcWebContents new];
    popupPage.url = [NSURL URLWithString:@"https://shared-peek.test/"];
    popupPage.nativeView = [[NSView alloc] initWithFrame:popupWin.contentView.bounds];
    [popupWin.contentView addSubview:popupPage.nativeView];
    [popupPage setVisibility:2];

    _TtC18ExtensionSidePanel23WebContentContainerView *extPanel = [[_TtC18ExtensionSidePanel23WebContentContainerView alloc] initWithFrame:NSMakeRect(0, 0, 300, 400)];
    [win.contentView addSubview:extPanel];
    ArcWebContents *extPage = [ArcWebContents new];
    extPage.url = [NSURL URLWithString:@"https://shared-bg.test/"];
    extPage.nativeView = [[NSView alloc] initWithFrame:extPanel.bounds];
    [extPanel addSubview:extPage.nativeView];
    [extPage setVisibility:2];

    _TtC14AssistantPanel18AssistantPanelView *chatPanel = [[_TtC14AssistantPanel18AssistantPanelView alloc] initWithFrame:NSMakeRect(0, 0, 300, 400)];
    [win.contentView addSubview:chatPanel];
    ArcWebContents *chatPage = [ArcWebContents new];
    chatPage.url = [NSURL URLWithString:@"https://shared-peek.test/"];
    chatPage.nativeView = [[NSView alloc] initWithFrame:chatPanel.bounds];
    [chatPanel addSubview:chatPage.nativeView];
    [chatPage setVisibility:2];

    // Dia's own Peek mounts a pane of its own inside its host, so the page sits under a ContentPaneView that is no tab's.
    DPTestPeekHostView *peekHost = [[DPTestPeekHostView alloc] initWithFrame:win.contentView.bounds];
    [win.contentView addSubview:peekHost];
    _TtC11ContentPane15ContentPaneView *peekPane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    peekPane.contentPaneID = @"D4444444-4444-4444-4444-444444444442";
    [peekHost addSubview:peekPane];
    ArcWebContents *nativePeek = [ArcWebContents new];
    nativePeek.url = [NSURL URLWithString:@"https://shared-peek.test/"];
    nativePeek.nativeView = [[NSView alloc] initWithFrame:peekPane.bounds];
    [peekPane addSubview:nativePeek.nativeView];
    [nativePeek setVisibility:2];
    Check(!DPPageIsTracked(nativePeek) && DPPageForPane(win, @"D4444444-4444-4444-4444-444444444442") == nil,
          @"a native Peek's page under its own ContentPaneView is excluded from tracking");
    [nativePeek setVisibility:0];
    DPRecordVisiblePanePages();
    Check(!DPPageIsTracked(nativePeek) && DPPageForPane(win, @"D4444444-4444-4444-4444-444444444442") == nil,
          @"and recording the visible panes doesn't take it back");

    Check([DPTabContextMenu(coldDock) itemWithTitle:@"Unload Tab"] == nil,
          @"cold pinned tab never matches Peek, popup, or Side Chat WebContents at same URL");

    ArcWebContents *realBgPage = MakePage(nil, nil, @"https://shared-bg.test/", 0, nil);
    NSMenuItem *bgItem = [DPTabContextMenu(bgDock) itemWithTitle:@"Unload Tab"];
    Check(bgItem != nil && bgItem.enabled, @"real background tab matches cleanly despite non-tab WebContents at same URL");
    Trigger(bgItem);
    Check(realBgPage.discardCount == 1 && markedPeek.discardCount == 0 && extPage.discardCount == 0 && peekPage.discardCount == 0 && popupPage.discardCount == 0
              && nativePeek.discardCount == 0,
          @"only real tab page is discarded; Peek, native Peek, ExtensionSidePanel, and popup pages remain untouched");

    __block BOOL raceSwitched = NO;
    stCold.onFocus = ^(DPTestScriptTab *t) {
        raceSwitched = YES;
        [frontPage setVisibility:0];
        [frontPage setVisibility:2];
    };
    stBg.onFocus = stCold.onFocus;
    NSMenuItem *raceItem = [DPTabContextMenu(frontTab) itemWithTitle:@"Unload Tab"];
    Trigger(raceItem);
    WaitPastHideUnload();
    Check(raceSwitched && frontPage.discardCount == 0, @"switching back to visible before async discard prevents unloading visible tab");

    [realBgPage setVisibility:2];
    [realBgPage setVisibility:0];
    NSMenuItem *staleDiscardItem = [DPTabContextMenu(bgDock) itemWithTitle:@"Unload Tab"];
    [chromium webContents:realBgPage finalizeDiscardRequest:YES];
    NSInteger beforeDiscard = realBgPage.discardCount;
    Trigger(staleDiscardItem);
    Check(realBgPage.discardCount == beforeDiscard, @"clicking stale menu item after finalizeDiscardRequest is a no-op");

    [realBgPage setVisibility:2];
    [realBgPage setVisibility:0];
    NSMenuItem *staleCloseItem = [DPTabContextMenu(bgDock) itemWithTitle:@"Unload Tab"];
    [chromium webContents:realBgPage didCloseWithSessionID:@99];
    Trigger(staleCloseItem);
    Check(realBgPage.discardCount == beforeDiscard, @"clicking stale menu item after didCloseWithSessionID is a no-op");

    sw.activeTab = MakeScriptTab(@"MISSING-ID", @"https://missing.test/");
    Check(DPTabBefore(win) == stCold, @"DPTabBefore falls back to first tab when active tab is not in appleScriptTabs");

    DPEphemeralScriptWindow *eph = [DPEphemeralScriptWindow new];
    eph.windowId = @"WIN-NONTAB";
    eph.tabIDs = @[ coldTabID, frontTabID ];
    eph.activeTabID = frontTabID;
    __block NSString *focusedEphID = nil;
    __weak DPEphemeralScriptWindow *weakEph = eph;
    eph.onFocusTabID = ^(NSString *tid) {
        focusedEphID = tid;
        weakEph.activeTabID = tid;
        [frontPage setVisibility:0];
    };
    appDel.appleScriptWindows = @[ eph ];
    NSMenuItem *ephItem = nil;
    @autoreleasepool {
        ephItem = [DPTabContextMenu(frontTab) itemWithTitle:@"Unload Tab"];
    }
    Check(ephItem != nil && ephItem.enabled, @"front tab with ephemeral AppleScript tabs offers enabled Unload Tab");
    Trigger(ephItem);
    WaitPastHideUnload();
    Check([focusedEphID isEqualToString:coldTabID] && frontPage.discardCount == 1,
          @"ephemeral AppleScript wrapper still focuses previous tab and discards front tab after autoreleasepool drain");

    [chromium webContents:frontPage didCloseWithSessionID:@40];
    [chromium webContents:peekPage didCloseWithSessionID:@41];
    [chromium webContents:markedPeek didCloseWithSessionID:@42];
    [chromium webContents:popupPage didCloseWithSessionID:@43];
    [chromium webContents:extPage didCloseWithSessionID:@44];
    [chromium webContents:chatPage didCloseWithSessionID:@45];
    NSApp.delegate = nil;
    win.mockVisible = NO;
    popupWin.mockVisible = NO;
    [win close];
    [popupWin close];
}

static void TestTabBeforeInHoldingProfile(void) {
    DPTestWindow *win = MakeWindow(@"WIN-PROFILES");
    DPTestScriptTab *a1 = MakeScriptTab(@"E1111111-1111-1111-1111-111111111111", @"https://a1.test/");
    DPTestScriptTab *a2 = MakeScriptTab(@"E1111111-1111-1111-1111-111111111112", @"https://a2.test/");
    DPTestScriptTab *b1 = MakeScriptTab(@"E2222222-2222-2222-2222-222222222221", @"https://b1.test/");
    DPTestScriptTab *b2 = MakeScriptTab(@"E2222222-2222-2222-2222-222222222222", @"https://b2.test/");
    DPTestScriptTab *b3 = MakeScriptTab(@"E2222222-2222-2222-2222-222222222223", @"https://b3.test/");
    DPTestScriptProfile *pa = [DPTestScriptProfile new], *pb = [DPTestScriptProfile new];
    pa.appleScriptTabs = @[a1, a2];
    pb.appleScriptTabs = @[b1, b2, b3];
    DPTestScriptWindow *sw = [DPTestScriptWindow new];
    sw.windowId = @"WIN-PROFILES";
    sw.appleScriptProfiles = @[pa, pb];
    sw.activeTab = b2;
    DPTestAppDelegate *appDel = [DPTestAppDelegate new];
    appDel.appleScriptWindows = @[sw];
    NSApp.delegate = appDel;

    Check(DPTabBefore(win) == b3, @"DPTabBefore finds the neighbor in the profile holding the front tab when the window lists none");
    sw.appleScriptTabs = pa.appleScriptTabs;
    Check(DPTabBefore(win) == b3, @"DPTabBefore ignores another profile's tabs listed on the window");
    sw.activeTab = b3;
    Check(DPTabBefore(win) == b2, @"DPTabBefore steps back inside the holding profile from its last tab");
    sw.activeTab = a1;
    Check(DPTabBefore(win) == a2, @"DPTabBefore follows the front tab to the other profile");

    NSApp.delegate = nil;
    win.mockVisible = NO;
    [win close];
}

static void TestTabGroups(_TtC3ADK18WebContentChromium *chromium) {
    DPTestWindow *win = MakeWindow(@"WIN-GROUP");
    NSString *xID = @"F0000000-0000-0000-0000-000000000001", *g1ID = @"F1111111-1111-1111-1111-111111111111";
    NSString *g2ID = @"F2222222-2222-2222-2222-222222222222", *g3ID = @"F3333333-3333-3333-3333-333333333333";
    NSString *g1PaneID = @"F1111111-1111-1111-1111-111111111112";
    DPTestScriptTab *stX = MakeScriptTab(xID, @"https://gx.test/"), *st1 = MakeScriptTab(g1ID, @"https://g1.test/");
    DPTestScriptTab *st2 = MakeScriptTab(g2ID, @"https://g2.test/"), *st3 = MakeScriptTab(g3ID, @"https://g3.test/");
    DPTestScriptWindow *sw = [DPTestScriptWindow new];
    sw.windowId = @"WIN-GROUP";
    sw.appleScriptTabs = @[st1, st2, st3, stX];
    sw.activeTab = stX;
    DPTestAppDelegate *appDel = [DPTestAppDelegate new];
    appDel.appleScriptWindows = @[sw];
    NSApp.delegate = appDel;

    // g1 is shown as a tab (found through its pane); g2 and g3 only by address, as in a collapsed group.
    MakeTabView(win, g1ID, g1PaneID, @"https://g1.test/", NO, NO, @"none", nil);
    ArcWebContents *xPage = MakePage(win, @"F0000000-0000-0000-0000-000000000002", @"https://gx.test/", 2, nil);
    ArcWebContents *p1 = MakePage(win, g1PaneID, @"https://g1.test/", 0, nil);
    ArcWebContents *p2 = MakePage(nil, nil, @"https://g2.test/", 0, nil);
    ArcWebContents *p3 = MakePage(nil, nil, @"https://g3.test/", 0, nil);
    for (ArcWebContents *page in @[xPage, p1, p2, p3]) page.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    _TtC5TabUI12TabGroupView *group = MakeGroup(win, NSClassFromString(@"_TtC5TabUI12TabGroupView"), @[g1ID, g2ID, g3ID]);
    _TtC5TabUI12TabGroupView *cell = MakeGroup(win, NSClassFromString(@"_TtC5TabUI16TabGroupCellView"), @[g1ID, g2ID, g3ID]);

    NSMenu *menu = PopGroupMenu(group, nil);
    NSMenuItem *item = [menu itemWithTitle:@"Unload Tabs in Group"];
    Check(item != nil && item.enabled, @"tab bar group with loaded tabs offers enabled Unload Tabs in Group");
    Check([menu indexOfItem:item] == [menu indexOfItemWithTitle:@"Close"] - 1, @"Unload Tabs in Group inserted right before Close");
    Check(item.image == nil, @"Unload Tabs in Group has no image, like the rest of Dia's group menu");
    PopGroupMenu(group, menu);
    Check(GroupItems(menu) == 1, @"reopening the group menu doesn't duplicate Unload Tabs in Group");
    Check([PopGroupMenu(cell, nil) itemWithTitle:@"Unload Tabs in Group"] != nil, @"sidebar group cell offers Unload Tabs in Group");
    NSString *onErr = DPUnloadTab.verify(&DPUnloadTab);
    Check(onErr == nil, [NSString stringWithFormat:@"verify passes with visible groups (%@)", onErr]);

    Trigger([menu itemWithTitle:@"Unload Tabs in Group"]);
    Check(p1.discardCount == 1 && p2.discardCount == 1 && p3.discardCount == 1, @"Unload Tabs in Group discards every loaded tab in the group");
    Check(xPage.discardCount == 0 && sw.activeTab == stX, @"Unload Tabs in Group leaves the front tab outside the group alone");
    PopGroupMenu(group, menu);
    Check(GroupItems(menu) == 0, @"group with every tab unloaded drops Unload Tabs in Group on reopen");

    for (ArcWebContents *page in @[p1, p2, p3]) {
        [page setVisibility:2];
        [page setVisibility:0];
    }
    DPUnloadTab.on = NO;
    Check(GroupItems(PopGroupMenu(group, nil)) == 0, @"off state adds no Unload Tabs in Group");
    DPUnloadTab.on = YES;

    __block BOOL focusedX = NO;
    stX.onFocus = ^(DPTestScriptTab *t) {
        focusedX = YES;
        sw.activeTab = t;
        [p3 setVisibility:0];
    };
    sw.activeTab = st3;
    [p3 setVisibility:2];
    item = [PopGroupMenu(group, nil) itemWithTitle:@"Unload Tabs in Group"];
    Check(item != nil && item.enabled, @"group holding the front tab offers Unload Tabs in Group");
    Trigger(item);
    WaitPastHideUnload();
    Check(focusedX && sw.activeTab == stX, @"front tab in the group gives way to the tab before it outside the group");
    Check(p1.discardCount == 2 && p2.discardCount == 2 && p3.discardCount == 2, @"every tab in the group unloads when the front tab can leave");

    for (ArcWebContents *page in @[p1, p2]) {
        [page setVisibility:2];
        [page setVisibility:0];
    }
    stX.onFocus = nil;
    DPForgetFrontTab(win);
    sw.appleScriptTabs = @[stX, st1, st2, st3];
    sw.activeTab = st3;
    [p3 setVisibility:2];
    Check(DPTabBefore(win) == st2, @"the tab before the front tab is in the group");
    Trigger([PopGroupMenu(group, nil) itemWithTitle:@"Unload Tabs in Group"]);
    WaitPastHideUnload();
    Check(sw.activeTab == st3 && p3.discardCount == 2, @"front tab stays loaded when the tab before it is in the group");
    Check(p1.discardCount == 3 && p2.discardCount == 3, @"the group's other tabs unload around the front tab");
    item = [PopGroupMenu(group, nil) itemWithTitle:@"Unload Tabs in Group"];
    Check(item != nil && !item.enabled, @"Unload Tabs in Group is disabled when only the front tab is loaded and can't leave");

    _TtC5TabUI12TabGroupView *emptied = MakeGroup(win, NSClassFromString(@"_TtC5TabUI12TabGroupView"), @[]);
    NSString *emptyErr = DPUnloadTab.verify(&DPUnloadTab);
    Check(emptyErr == nil, [NSString stringWithFormat:@"verify passes with a group whose tabs were all closed (%@)", emptyErr]);
    emptied.retainedController.tabControllers = nil;
    Check(DPUnloadTab.verify(&DPUnloadTab) != nil, @"verify fails when a group's tabs can't be read");
    [emptied removeFromSuperview];
    MakeGroup(win, NSClassFromString(@"_TtC5TabUI12TabGroupView"), @[@"F9999999-9999-9999-9999-999999999999"]);
    NSString *lostErr = DPUnloadTab.verify(&DPUnloadTab);
    Check([lostErr isEqualToString:@"can't tell which tabs are in a group"], [NSString stringWithFormat:@"verify fails when a group's tabs can't be found (%@)", lostErr]);
    DPUnloadTab.on = NO;
    Check(DPUnloadTab.verify(&DPUnloadTab) == nil, @"verify skips groups when off");
    DPUnloadTab.on = YES;

    for (ArcWebContents *page in @[xPage, p1, p2, p3]) [chromium webContents:page didCloseWithSessionID:@40];
    NSApp.delegate = nil;
    win.mockVisible = NO;
    [win close];
}

static void TestDia160URLFallbacksAndVerify(_TtC3ADK18WebContentChromium *chromium) {
    DPTestWindow *win = MakeWindow(@"WIN-160-URL");
    NSString *activeTabID = @"81111111-1111-1111-1111-111111111111";
    NSString *activePaneID = @"81111111-1111-1111-1111-111111111112";
    NSString *scriptTabID = @"82222222-2222-2222-2222-222222222221";
    NSString *scriptPaneID = @"82222222-2222-2222-2222-222222222222";
    NSString *dockTabID = @"83333333-3333-3333-3333-333333333331";
    NSString *dockPaneID = @"83333333-3333-3333-3333-333333333332";
    NSString *frontTabID = @"84444444-4444-4444-4444-444444444441";
    NSString *frontPaneID = @"84444444-4444-4444-4444-444444444442";

    _TtC5TabUI14TabContentView *activePane = nil, *scriptPane = nil, *frontPane = nil;
    _TtC5TabUI7TabView *activeTab = MakeTabView160(win, activeTabID, activePaneID, nil, NO, YES, @"none", &activePane);
    DPActive160 *activeObj = [DPActive160 new];
    activeObj.url = [NSURL URLWithString:@"https://mismatch160.test/"];
    ((DPAttributes160 *)activePane.retainedController->attributesController).activeValue = activeObj;

    _TtC5TabUI7TabView *scriptTab = MakeTabView160(win, scriptTabID, scriptPaneID, nil, NO, YES, @"none", &scriptPane);
    scriptPane.retainedController.tabID = nil;

    _TtC5TabUI20TabContentController *dockContent = [_TtC5TabUI20TabContentController new];
    dockContent.contentID = dockPaneID;
    _TtC5TabUI15TabDockItemView *dock160 = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", dockTabID],
                                                        @{ @"pane" : dockContent }, nil, @"favicon");

    DPTestScriptTab *stActive = MakeScriptTab(activeTabID, @"https://active160.test/");
    DPTestScriptTab *stScript = MakeScriptTab(scriptTabID, @"https://script160.test/");
    DPTestScriptTab *stDock = MakeScriptTab(dockTabID, @"https://dock160-home.test/");
    DPTestScriptTab *stFront = MakeScriptTab(frontTabID, @"https://front160.test/");
    DPTestScriptWindow *sw = [DPTestScriptWindow new];
    sw.windowId = @"WIN-160-URL";
    sw.appleScriptTabs = @[stActive, stScript, stDock, stFront];
    sw.activeTab = stFront;
    DPTestAppDelegate *appDel = [DPTestAppDelegate new];
    appDel.appleScriptWindows = @[sw];
    NSApp.delegate = appDel;

    ArcWebContents *activePage = MakePage(nil, nil, @"https://active160.test/", 0, nil);
    ArcWebContents *scriptPage = MakePage(nil, nil, @"https://script160.test/", 0, nil);
    ArcWebContents *dockPage = MakePage(win, dockPaneID, @"https://dock160-navigated.test/", 0, nil);

    Check([DPTabContextMenu(activeTab) itemWithTitle:@"Unload Tab"] == nil,
          @"1.60 single-pane prefers attributesController.active.url over AppleScript fallback");
    activeObj.url = [NSURL URLWithString:@"https://active160.test/"];
    NSMenuItem *activeItem = [DPTabContextMenu(activeTab) itemWithTitle:@"Unload Tab"];
    Check(activeItem != nil && activeItem.enabled,
          @"1.60 single-pane without webContentURL resolves via attributesController.active.url");
    activePage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    Trigger(activeItem);
    Check(activePage.discardCount == 1, @"1.60 attributesController.active.url match discards untracked-pane page");

    NSMenuItem *scriptItem = [DPTabContextMenu(scriptTab) itemWithTitle:@"Unload Tab"];
    Check(scriptItem != nil && scriptItem.enabled,
          @"1.60 single-pane without webContentURL or active.url resolves via DPScriptTabURL");
    scriptPage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    Trigger(scriptItem);
    Check(scriptPage.discardCount == 1, @"1.60 DPScriptTabURL fallback discards untracked-pane page");

    NSMenuItem *dockItem = [DPTabContextMenu(dock160) itemWithTitle:@"Unload Tab"];
    Check(dockItem != nil && dockItem.enabled,
          @"1.60 dock tile resolves contentID from contentControllers value without contentPaneID");
    dockPage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    Trigger(dockItem);
    Check(dockPage.discardCount == 1, @"1.60 dock tile resolved via contentID discards navigated page");

    _TtC5TabUI7TabView *frontTab = MakeTabView160(win, frontTabID, frontPaneID, nil, NO, YES, @"primary", &frontPane);
    NSString *err = DPUnloadTab.verify(&DPUnloadTab);
    Check([err isEqualToString:@"tab in front has no Unload Tab"],
          [NSString stringWithFormat:@"1.60 verify fails on front HTTP tab when webContentURL and page are nil (got: %@)", err]);

    DPActive160 *frontActive = [DPActive160 new];
    frontActive.url = [NSURL URLWithString:@"https://front160.test/"];
    ((DPAttributes160 *)frontPane.retainedController->attributesController).activeValue = frontActive;
    err = DPUnloadTab.verify(&DPUnloadTab);
    Check([err isEqualToString:@"tab in front has no Unload Tab"],
          [NSString stringWithFormat:@"1.60 verify fails on front HTTP tab with active.url when page is nil (got: %@)", err]);

    __attribute__((objc_precise_lifetime)) DPBareContentController *bare = [DPBareContentController new];
    bare.contentID = @"85555555-5555-5555-5555-555555555552";
    DPTestViewModel *frontPaneVM = frontPane->viewModel;
    frontPaneVM->delegate = bare;
    ((DPTestViewModel *)frontTab->viewModel).tabID = nil;
    err = DPUnloadTab.verify(&DPUnloadTab);
    Check([err isEqualToString:@"can't read tab URLs"],
          [NSString stringWithFormat:@"verify fails when content controller exposes no URL source (got: %@)", err]);
    frontPaneVM->delegate = frontPane.retainedController;

    [chromium webContents:activePage didCloseWithSessionID:@50];
    [chromium webContents:scriptPage didCloseWithSessionID:@51];
    [chromium webContents:dockPage didCloseWithSessionID:@52];
    NSApp.delegate = nil;
    win.mockVisible = NO;
    [win close];
}

// Dia 1.62 leaves contentViews and contentControllers empty and holds every pane in one coalesced view or controller.
static void TestDia162CoalescedPaneControllers(_TtC3ADK18WebContentChromium *chromium) {
    DPTestWindow *win = MakeWindow(@"WIN-162");
    NSString *oneTabID = @"91111111-1111-1111-1111-111111111111";
    NSString *onePaneID = @"91111111-1111-1111-1111-111111111112";
    NSString *pinnedTabID = @"92222222-2222-2222-2222-222222222221";
    NSString *pinnedPaneID = @"92222222-2222-2222-2222-222222222222";
    NSString *splitTabID = @"93333333-3333-3333-3333-333333333331";
    NSString *splitPaneA = @"93333333-3333-3333-3333-333333333332";
    NSString *splitPaneB = @"93333333-3333-3333-3333-333333333333";
    NSString *dockOneTabID = @"94444444-4444-4444-4444-444444444441";
    NSString *dockOnePaneID = @"94444444-4444-4444-4444-444444444442";
    NSString *dockSplitTabID = @"95555555-5555-5555-5555-555555555551";
    NSString *dockSplitPaneA = @"95555555-5555-5555-5555-555555555552";
    NSString *dockSplitPaneB = @"95555555-5555-5555-5555-555555555553";
    NSString *dockWrappedTabID = @"96666666-6666-6666-6666-666666666661";
    NSString *dockWrappedPaneID = @"96666666-6666-6666-6666-666666666662";
    NSString *frontTabID = @"97777777-7777-7777-7777-777777777771";

    _TtC5TabUI14TabContentView *onePane = nil, *pinnedPane = nil, *splitPane = nil;
    _TtC5TabUI7TabView *oneTab = MakeCoalescedTabView(win, oneTabID, @[ onePaneID ], @[ @"https://one162.test/" ], NO, @"none", &onePane);
    _TtC5TabUI7TabView *pinnedTab = MakeCoalescedTabView(win, pinnedTabID, @[ pinnedPaneID ], @[ @"https://pinned162.test/" ], YES, @"none", &pinnedPane);
    _TtC5TabUI7TabView *splitTab = MakeCoalescedTabView(win, splitTabID, @[ splitPaneA, splitPaneB ],
                                                        @[ @"https://splita162.test/", @"https://splitb162.test/" ], NO, @"none", &splitPane);
    Check([oneTab.contentViews count] == 0 && oneTab.coalescedContentView == onePane, @"1.62 mock tab has empty contentViews and a coalesced view");
    // Were the split read as one pane, its state's one content ID would lead to a page.
    DPTestSubject *splitSubject = ((DPTestViewModel *)splitTab->viewModel).stateSubject;
    ((DPTestTabState *)splitSubject.currentValue).contentIDs = [NSString stringWithFormat:@"[%@]", splitPaneA];

    // The tile holds its panes in a coalesced controller next to an empty contentControllers, or wraps that controller in contentControllers.
    _TtC5TabUI15TabDockItemView *dockOne = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", dockOneTabID], @{}, nil, @"favicon");
    dockOne.retainedController.coalescedContentController = MakeCoalescedController(dockOneTabID, @[ dockOnePaneID ], @[ @"https://dockone162.test/" ], YES);
    _TtC5TabUI15TabDockItemView *dockSplit = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", dockSplitTabID], @{}, nil, @"favicon");
    dockSplit.retainedController.coalescedContentController = MakeCoalescedController(dockSplitTabID, @[ dockSplitPaneA, dockSplitPaneB ],
                                                                                      @[ @"https://docksplita162.test/", @"https://docksplitb162.test/" ], YES);
    DPTestCoalescedController *wrapped = MakeCoalescedController(dockWrappedTabID, @[ dockWrappedPaneID ], @[ @"https://dockwrapped162.test/" ], YES);
    _TtC5TabUI15TabDockItemView *dockWrapped = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", dockWrappedTabID],
                                                            @{ @"coalesced" : wrapped }, nil, @"favicon");
    DPTestCoalescedController *wrappedSplit = MakeCoalescedController(dockSplitTabID, @[ dockSplitPaneA, dockSplitPaneB ],
                                                                      @[ @"https://docksplita162.test/", @"https://docksplitb162.test/" ], YES);
    _TtC5TabUI15TabDockItemView *dockWrappedSplit = MakeDockItem(win, [NSString stringWithFormat:@"tab(%@)", dockSplitTabID],
                                                                 @{ @"coalesced" : wrappedSplit }, nil, @"favicon");

    DPTestScriptTab *stOne = MakeScriptTab(oneTabID, @"https://one162.test/");
    DPTestScriptTab *stPinned = MakeScriptTab(pinnedTabID, @"https://pinned162.test/");
    DPTestScriptTab *stSplit = MakeScriptTab(splitTabID, @"https://splita162.test/");
    DPTestScriptTab *stDockOne = MakeScriptTab(dockOneTabID, @"https://dockone162.test/");
    DPTestScriptTab *stDockSplit = MakeScriptTab(dockSplitTabID, @"https://docksplita162.test/");
    DPTestScriptTab *stDockWrapped = MakeScriptTab(dockWrappedTabID, @"https://dockwrapped162.test/");
    DPTestScriptTab *stFront = MakeScriptTab(frontTabID, @"https://front162.test/");
    DPTestScriptWindow *sw = [DPTestScriptWindow new];
    sw.windowId = @"WIN-162";
    sw.appleScriptTabs = @[ stOne, stPinned, stSplit, stDockOne, stDockSplit, stDockWrapped, stFront ];
    sw.activeTab = stFront;
    DPTestAppDelegate *appDel = [DPTestAppDelegate new];
    appDel.appleScriptWindows = @[ sw ];
    NSApp.delegate = appDel;

    ArcWebContents *onePage = MakePage(win, onePaneID, @"https://one162.test/", 0, nil);
    ArcWebContents *splitPageA = MakePage(win, splitPaneA, @"https://splita162.test/", 0, nil);
    ArcWebContents *splitPageB = MakePage(win, splitPaneB, @"https://splitb162.test/", 0, nil);
    // The tiles' pages have navigated away from their saved URLs, so only a tile's pane ID leads to its page, and a split's saved URL still has one.
    ArcWebContents *dockOnePage = MakePage(win, dockOnePaneID, @"https://dockone-navigated162.test/", 0, nil);
    ArcWebContents *dockWrappedPage = MakePage(win, dockWrappedPaneID, @"https://dockwrapped-navigated162.test/", 0, nil);
    ArcWebContents *dockSplitPage = MakePage(win, dockSplitPaneA, @"https://docksplita162.test/", 0, nil);

    NSString *err = DPUnloadTab.verify(&DPUnloadTab);
    Check(err == nil, [NSString stringWithFormat:@"1.62 coalesced tabs verify (got: %@)", err]);

    NSMenu *oneMenu = DPTabContextMenu(oneTab);
    NSMenuItem *oneItem = [oneMenu itemWithTitle:@"Unload Tab"];
    Check(oneItem != nil && oneItem.enabled, @"1.62 single-pane tab offers enabled Unload Tab through paneControllers");
    Check(oneItem && [oneMenu indexOfItem:oneItem] == [oneMenu indexOfItemWithTitle:@"Close"] - 1, @"1.62 Unload Tab is inserted right before Close");
    onePage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    Trigger(oneItem);
    Check(onePage.discardCount == 1, @"1.62 single-pane tab unloads by discarding its page");
    Check([DPTabContextMenu(oneTab) itemWithTitle:@"Unload Tab"] == nil, @"1.62 discarded tab hides Unload Tab");
    err = DPUnloadTab.verify(&DPUnloadTab);
    Check(err == nil, [NSString stringWithFormat:@"1.62 verifies after the page is discarded (got: %@)", err]);

    NSMenuItem *pinnedItem = [DPTabContextMenu(pinnedTab) itemWithTitle:@"Unload Tab"];
    Check(pinnedItem != nil && pinnedItem.enabled, @"1.62 open pinned single-pane tab without a tracked page offers Unload Tab");
    Trigger(pinnedItem);
    Check(pinnedPane.closeClicks == 1 && pinnedPane.styleAtClose == 1 && DPTakeOwnClose(), @"1.62 pinned tab closes its page but keeps the tab pinned");

    Check([DPTabContextMenu(splitTab) itemWithTitle:@"Unload Tab"] == nil, @"1.62 split tab with two paneControllers never offers Unload Tab");
    Check(splitPageA.discardCount == 0 && splitPageB.discardCount == 0 && splitPane.closeClicks == 0, @"1.62 split tab's pages are left alone");

    NSMenuItem *dockOneItem = [DPTabContextMenu(dockOne) itemWithTitle:@"Unload Tab"];
    Check(dockOneItem != nil && dockOneItem.enabled, @"1.62 dock tile reads its pane from coalescedContentController");
    dockOnePage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    Trigger(dockOneItem);
    Check(dockOnePage.discardCount == 1, @"1.62 dock tile unloads the page of its one pane");
    Check([DPTabContextMenu(dockOne) itemWithTitle:@"Unload Tab"] == nil, @"1.62 discarded dock tile hides Unload Tab");
    Check([DPTabContextMenu(dockSplit) itemWithTitle:@"Unload Tab"] == nil, @"1.62 dock tile with two paneControllers never offers Unload Tab");

    NSMenuItem *dockWrappedItem = [DPTabContextMenu(dockWrapped) itemWithTitle:@"Unload Tab"];
    Check(dockWrappedItem != nil && dockWrappedItem.enabled, @"1.62 dock tile reads its pane from a coalesced controller inside contentControllers");
    dockWrappedPage.onDiscard = ^(ArcWebContents *p) { [chromium webContents:p finalizeDiscardRequest:YES]; };
    Trigger(dockWrappedItem);
    Check(dockWrappedPage.discardCount == 1, @"1.62 wrapped dock tile unloads the page of its one pane");
    Check([DPTabContextMenu(dockWrappedSplit) itemWithTitle:@"Unload Tab"] == nil, @"1.62 wrapped dock tile with two paneControllers never offers Unload Tab");
    err = DPUnloadTab.verify(&DPUnloadTab);
    Check(err == nil, [NSString stringWithFormat:@"1.62 verifies with dock tiles (got: %@)", err]);

    Check(dockSplitPage.discardCount == 0, @"1.62 split dock tiles' pages are left alone");
    for (ArcWebContents *page in @[ onePage, splitPageA, splitPageB, dockOnePage, dockWrappedPage, dockSplitPage ]) [chromium webContents:page didCloseWithSessionID:@60];
    NSApp.delegate = nil;
    win.mockVisible = NO;
    [win close];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        Check(DPTestPeekNamesOnly(NO), @"only this Dia's Peek host class is registered");
        DPArmTestWatchdog(120);
        class_replaceMethod(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), (IMP)DPStubPopUp, "B48@0:8@16{CGPoint=dd}24@40");
        DPUnloadTab.install();
        DPUnloadTab.on = YES;
        TestPageStateSurvivesReloadAndMove();
        TestASecondUnloadGetsItsOwnDeadline();
        _TtC3ADK18WebContentChromium *chromium = [_TtC3ADK18WebContentChromium new];

        DPStage("TestRegularAndSidebarPinnedTabs");
        TestRegularAndSidebarPinnedTabs(chromium);
        DPStage("TestDockAndTopTabPinnedTabs");
        TestDockAndTopTabPinnedTabs(chromium);
        DPStage("TestDia160Attributes");
        TestDia160Attributes(chromium);
        TestDia162CoalescedRows();
        DPStage("TestMultiWindowSyncedAndSharedURL");
        TestMultiWindowSyncedAndSharedURL(chromium);
        DPStage("TestOffPausedAndVerify");
        TestOffPausedAndVerify(chromium);
        DPStage("TestNonTabIsolationAndEdgeCases");
        TestNonTabIsolationAndEdgeCases(chromium);
        DPStage("TestTabBeforeInHoldingProfile");
        TestTabBeforeInHoldingProfile();
        DPStage("TestTabGroups");
        TestTabGroups(chromium);
        DPStage("TestDia160URLFallbacksAndVerify");
        TestDia160URLFallbacksAndVerify(chromium);
        DPStage("TestDia162CoalescedPaneControllers");
        TestDia162CoalescedPaneControllers(chromium);

        if (failures) {
            printf("%d unload-tab test(s) failed\n", failures);
            return 1;
        }
        printf("all unload-tab tests passed\n");
    }
    return 0;
}
