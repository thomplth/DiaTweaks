#import "StdPatch/StdPatch.h"
#import "Patches/LittleDia/LittleDia.h"
#import "Patches/HideToolbar/HideToolbar.h"
#import "Patches/CompactTabRows/CompactTabRows.h"
#import "Patches/PullRequestRepo/PullRequestRepo.h"
#import <Carbon/Carbon.h>
#import <objc/message.h>
#import "watchdog.h"
#import "runloop.h"

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

DPPatch DPLittleDia = { .on = YES }, DPHideToolbar = { .on = NO },
        DPRevealToolbarOnHover = { .on = YES }, DPShowLoadingProgress = { .on = NO }, DPLittleDiaFollowRules = { .on = NO };
BOOL DPLittleDiaReady(void) { return YES; }
NSNotificationName const DPPatchesDidChangeNotification = @"DPPatchesDidChange";

static NSMutableArray<NSEvent *(^)(NSEvent *)> *gMouseMonitors;
static NSMutableArray<NSEvent *(^)(NSEvent *)> *gKeyMonitors;
static id DPApp_addMonitor(id self, SEL _cmd, NSEventMask mask, NSEvent *(^handler)(NSEvent *)) {
    id copy = [handler copy];
    if (mask & NSEventMaskLeftMouseDown) [gMouseMonitors addObject:copy];
    if (mask & NSEventMaskKeyDown) [gKeyMonitors addObject:copy];
    return copy;
}
static void DPApp_removeMonitor(id self, SEL _cmd, id monitor) {
    [gMouseMonitors removeObject:monitor];
    [gKeyMonitors removeObject:monitor];
}

NSView *DPBookmarksUnder(NSView *pane, NSView *bar) { return nil; }
void DPApplyToolbar(NSView *pane) {}

static NSWindow *gLittleMarker;
BOOL DPIsLittleDiaWindow(NSWindow *window) { return window && window == gLittleMarker; }

NSString *DPChoice(DPPatch *patch) { return patch->defaultChoice; }
NSString *DPText(id value) { return [value isKindOfClass:NSString.class] ? value : nil; }

void *swift_unknownObjectWeakLoadStrong(void *ref) {
    return ref && *(__unsafe_unretained id *)ref ? (__bridge_retained void *)*(__unsafe_unretained id *)ref : NULL;
}

static NSMutableDictionary<NSString *, NSURL *> *gScriptTabURLs;
NSURL *DPScriptTabURL(NSWindow *window, NSString *tabID) {
    return window && tabID ? gScriptTabURLs[tabID] : nil;
}

BOOL DPShortcutMatches(NSEvent *event, DPPatch *patch) {
    NSDictionary *shortcut = patch && patch->defaultShortcut ? patch->defaultShortcut() : nil;
    NSEventModifierFlags mask = NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift | NSEventModifierFlagCommand;
    return shortcut && (event.modifierFlags & mask) == [shortcut[@"modifiers"] unsignedIntegerValue]
        && event.keyCode == [shortcut[@"keyCode"] unsignedShortValue];
}

@interface _TtC11ContentPane15ContentPaneView : NSView
@end
@implementation _TtC11ContentPane15ContentPaneView
@end

@interface _TtC13NavigationBar17NavigationBarView : NSView
@end
@implementation _TtC13NavigationBar17NavigationBarView
@end

@interface _TtC7TabList11TabListView : NSView
@end
@implementation _TtC7TabList11TabListView
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info { return NSDragOperationMove; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info { return NSDragOperationMove; }
- (void)draggingExited:(id<NSDraggingInfo>)info {}
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)info { return YES; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)info { return YES; }
- (void)handleBackgroundDoubleClick:(id)click {}
@end

@interface _TtCC7TabList11TabListView14CollectionView : NSCollectionView
@end
@implementation _TtCC7TabList11TabListView14CollectionView
@end

@interface _TtC7TabList27TabListCollectionViewLayout : NSCollectionViewFlowLayout {
@public
    double contentHeight;
}
@end
@implementation _TtC7TabList27TabListCollectionViewLayout
@end

@interface _TtC5TabUI14TabContentView : NSView {
@public
    id viewModel;
}
@end
@implementation _TtC5TabUI14TabContentView
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"viewModel"] ? viewModel : nil; }
@end

@interface _TtC5TabUI33TabWebContentAttributesController : NSObject
@property (nonatomic, strong) id active;
@end
@implementation _TtC5TabUI33TabWebContentAttributesController
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"active"] ? self.active : nil; }
@end

@interface DPPinActiveState : NSObject
@property (nonatomic, strong) NSURL *url;
@end
@implementation DPPinActiveState
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"url"] ? self.url : nil; }
@end

@interface DPPinController159 : NSObject {
@public
    NSURL *webContentURL;
    NSString *tabID;
}
@end
@implementation DPPinController159
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"webContentURL"]) return webContentURL;
    if ([key isEqualToString:@"tabID"]) return tabID;
    return nil;
}
@end

@interface DPPinController160 : NSObject {
@public
    id attributesController;
    NSString *tabID;
}
@end
@implementation DPPinController160
- (id)safeSwiftValueForKey:(NSString *)key {
    return [key isEqualToString:@"tabID"] ? tabID : nil;
}
@end

@interface DPPinControllerBroken : NSObject {
@public
    NSString *tabID;
}
@end
@implementation DPPinControllerBroken
- (id)safeSwiftValueForKey:(NSString *)key {
    return [key isEqualToString:@"tabID"] ? tabID : nil;
}
@end

// Dia 1.62 draws a tab's panes in one coalesced view whose controller holds a wrapper per pane in paneControllers.
@interface DPPinCoalescedController : NSObject {
@public
    id paneControllers;
    NSString *tabID;
}
@end
@implementation DPPinCoalescedController
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"paneControllers"]) return paneControllers;
    if ([key isEqualToString:@"tabID"]) return tabID;
    return nil;
}
@end

@interface DPPinPaneEntry : NSObject {
@public
    id controller;
}
@end
@implementation DPPinPaneEntry
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"controller"] ? controller : nil; }
@end

@interface DPPinContentViewModel : NSObject {
@public
    id delegate;
}
@end
@implementation DPPinContentViewModel
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"delegate"] ? delegate : nil; }
@end

@interface DPPinTabState : NSObject
@property (nonatomic, copy) NSString *selectionStyle;
@property (nonatomic, copy) NSArray<NSString *> *contentIDs;
@end
@implementation DPPinTabState
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"selectionStyle"]) return self.selectionStyle;
    if ([key isEqualToString:@"contentIDs"]) return self.contentIDs;
    return nil;
}
@end

@interface DPPinStateSubject : NSObject
@property (nonatomic, strong) DPPinTabState *currentValue;
@end
@implementation DPPinStateSubject
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"currentValue"] ? self.currentValue : nil; }
@end

@interface DPPinTabViewModel : NSObject
@property (nonatomic, strong) DPPinStateSubject *stateSubject;
@property (nonatomic, copy) NSString *tabID;
@end
@implementation DPPinTabViewModel
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"stateSubject"]) return self.stateSubject;
    if ([key isEqualToString:@"tabID"]) return self.tabID;
    return nil;
}
@end

@interface _TtC5TabUI7TabView : NSView
@property (nonatomic, strong) NSDictionary *contentViews;
@property (nonatomic, strong) NSView *coalescedContentView;
@property (nonatomic, strong) DPPinTabViewModel *viewModel;
@property (nonatomic) BOOL pinned;
@property (nonatomic) BOOL omitPinItems;
@property (nonatomic) NSInteger folderDepth;
@property (nonatomic) BOOL menu161;     // Dia 1.61 lists "Pin" (to the dock) before "Pin as Tab"
@property (nonatomic) BOOL cannotPin;   // 1.61 disables the pin items on a new tab page
@property (nonatomic) NSInteger dockCalls;
@property (nonatomic) NSInteger pinCalls;
@property (nonatomic) NSInteger replaceCalls;
@end
@implementation _TtC5TabUI7TabView
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"contentViews"]) return self.contentViews;
    if ([key isEqualToString:@"coalescedContentView"]) return self.coalescedContentView;
    if ([key isEqualToString:@"viewModel"]) return self.viewModel;
    return nil;
}
- (void)dpTestPin:(id)sender {
    self.pinCalls++;
    self.pinned = YES;
}
- (void)dpTestDockPin:(id)sender {
    self.dockCalls++;
}
- (void)dpTestUnpin:(id)sender {
    self.pinned = NO;
}
- (void)dpTestReplaceURL:(id)sender {
    self.replaceCalls++;
}
- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    menu.autoenablesItems = NO;
    if (self.omitPinItems) return menu;
    if (self.pinned && self.folderDepth) {
        NSMenuItem *edit = [[NSMenuItem alloc] initWithTitle:@"Edit Pinned Page" action:nil keyEquivalent:@""];
        edit.submenu = [[NSMenu alloc] initWithTitle:@""];
        NSMenuItem *replace = [edit.submenu addItemWithTitle:@"Replace Pinned URL with Current" action:@selector(dpTestReplaceURL:) keyEquivalent:@""];
        replace.target = self;
        [menu addItem:edit];
    } else if (self.pinned) {
        NSMenuItem *unpin = [[NSMenuItem alloc] initWithTitle:@"Unpin" action:@selector(dpTestUnpin:) keyEquivalent:@""];
        unpin.target = self;
        [menu addItem:unpin];
        NSMenuItem *replace = [[NSMenuItem alloc] initWithTitle:@"Replace Pinned URL with Current" action:@selector(dpTestReplaceURL:) keyEquivalent:@""];
        replace.target = self;
        [menu addItem:replace];
    } else {
        if (self.menu161) {
            NSMenuItem *dock = [[NSMenuItem alloc] initWithTitle:@"Pin" action:@selector(dpTestDockPin:) keyEquivalent:@""];
            dock.target = self;
            dock.enabled = !self.cannotPin;
            [menu addItem:dock];
        }
        NSMenuItem *pin = [[NSMenuItem alloc] initWithTitle:@"Pin as Tab" action:@selector(dpTestPin:) keyEquivalent:@""];
        pin.target = self;
        pin.enabled = !self.cannotPin;
        [menu addItem:pin];
    }
    return menu;
}
@end

@interface _TtC5TabUI16TabGroupCellView : NSView
@end
@implementation _TtC5TabUI16TabGroupCellView
@end

@interface _TtC5TabUIP33_903BE4B7F5DFD8B21A7A465D1A9EF8E412TabShapeView : NSView
@end
@implementation _TtC5TabUIP33_903BE4B7F5DFD8B21A7A465D1A9EF8E412TabShapeView
@end

@interface _TtC5ARCUI24FeatheredTruncatingLabel : NSTextField
@end
@implementation _TtC5ARCUI24FeatheredTruncatingLabel
@end

@interface ArcDraggingWindow : NSWindow
@end
@implementation ArcDraggingWindow
- (BOOL)isVisible { return YES; }
@end

@interface DPFakeDrag : NSObject
@property NSPoint draggingLocation;
@end
@implementation DPFakeDrag
@end

@interface DPVisibleTestWindow : NSWindow
@property BOOL fakeVisible, fakeMiniaturized;
@end
@implementation DPVisibleTestWindow
- (BOOL)isVisible { return self.fakeVisible; }
- (BOOL)isMiniaturized { return self.fakeMiniaturized; }
- (void)orderOut:(id)sender { self.fakeVisible = NO; }
- (void)orderFront:(id)sender { self.fakeVisible = YES; }
- (void)orderWindow:(NSWindowOrderingMode)place relativeTo:(NSInteger)otherWin { self.fakeVisible = (place != NSWindowOut); }
@end

static NSArray<NSWindow *> *gTestWindows;
static NSArray<NSWindow *> *DPApp_windows(NSApplication *self, SEL _cmd) { return gTestWindows ?: @[]; }
static NSArray<NSWindow *> *DPApp_orderedWindows(NSApplication *self, SEL _cmd) { return gTestWindows ?: @[]; }

#import "Patches/LittleDia/Over.m"
#import "Patches/LittleDia/Stack.m"
#import "Patches/PinnedTabCloseButton/PinnedTabs.m"
#import "Patches/PinnedTabCloseButton/CloseStyle.m"
#import "Patches/PinTabShortcut/PinTabShortcut.m"

extern DPPatch DPCompactTabRows, DPCollapsePinned, DPPullRequestRepo;
void DPInstallPRRows(void);

static void TestLittleDiaOverAndStackRestore(void) {
    NSUInteger monitorsBefore = gMouseMonitors.count;
    DPLittleDia.on = NO;
    DPHideToolbar.on = NO;
    DPInstallLittleDiaOver();
    CHECK(gMouseMonitors.count == monitorsBefore, "DPInstallLittleDiaOver installs no click monitor when Little Dia is off");
    DPLittleDia.on = YES;
    DPSyncLittleDiaOver();
    CHECK(gMouseMonitors.count == monitorsBefore + 1, "DPSyncLittleDiaOver installs click monitor when Little Dia turns on");
    DPInstallLittleDiaStack();

    DPVisibleTestWindow *mainWin = [[DPVisibleTestWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 800, 600)
                                                                          styleMask:NSWindowStyleMaskBorderless
                                                                            backing:NSBackingStoreBuffered defer:NO];
    mainWin.releasedWhenClosed = NO;
    mainWin.fakeVisible = YES;
    mainWin.alphaValue = 1.0;

    _TtC11ContentPane15ContentPaneView *pane = [[_TtC11ContentPane15ContentPaneView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600)];
    _TtC13NavigationBar17NavigationBarView *bar = [[_TtC13NavigationBar17NavigationBarView alloc] initWithFrame:NSMakeRect(0, 560, 800, 40)];
    [pane addSubview:bar];
    [mainWin.contentView addSubview:pane];

    DPVisibleTestWindow *little = [[DPVisibleTestWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 500)
                                                                         styleMask:NSWindowStyleMaskBorderless
                                                                           backing:NSBackingStoreBuffered defer:NO];
    little.releasedWhenClosed = NO;
    little.fakeVisible = YES;
    gLittleMarker = little;
    gTestWindows = @[ little, mainWin ];

    DPPutLittleDiaOver(little, mainWin);
    CHECK(DPLittleDiaIsOver(mainWin), "DPLittleDiaIsOver is YES while Little Dia is over main window");
    DPLittleDia.on = NO;
    CHECK(!DPLittleDiaIsOver(mainWin), "DPLittleDiaIsOver immediately returns NO when Little Dia is off/paused");
    DPUncoverAllLittleDia();
    // The fade's target, not its progress: AppKit advances it with the display, which may be asleep on a test machine.
    CHECK(fabs(bar.animator.alphaValue - 1.0) < 0.01, "DPUncoverAllLittleDia restores main window toolbar alpha to 1 on off/pause");

    DPLittleDia.on = YES;
    DPPutLittleDiaOver(little, mainWin);
    DPPumpUntil(^BOOL { return bar.animator.alphaValue < 0.05; });
    CHECK(bar.animator.alphaValue < 0.05, "toolbar faded to 0 under Little Dia");
    little.fakeMiniaturized = YES;
    CHECK(!DPLittleDiaIsOver(mainWin), "miniaturized Little Dia is not considered over main window");
    [NSNotificationCenter.defaultCenter postNotificationName:NSWindowWillMiniaturizeNotification object:little];
    DPPumpUntil(^BOOL { return fabs(bar.animator.alphaValue - 1.0) < 0.01; });
    CHECK(fabs(bar.animator.alphaValue - 1.0) < 0.01, "miniaturizing Little Dia restores covered window toolbar alpha to 1");
    little.fakeMiniaturized = NO;

    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationWillUnhideNotification object:NSApp];
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidUnhideNotification object:NSApp];
    CHECK(mainWin.alphaValue < 0.01, "unhide veils main window while Little Dia is on");
    DPLinkArrived();
    CHECK(!mainWin.visible && DPPutAwayWindows().count == 1, "DPLinkArrived puts away veiled main window");
    DPLittleDia.on = NO;
    DPSyncLittleDiaOver();
    CHECK(gMouseMonitors.count == monitorsBefore, "DPSyncLittleDiaOver removes click monitor when Little Dia turns off");
    DPRestoreLittleDiaStack();
    CHECK(mainWin.visible && fabs(mainWin.alphaValue - 1.0) < 0.01 && DPPutAwayWindows().count == 0,
          "DPRestoreLittleDiaStack unveils and brings back put-away windows on off/pause");
    CHECK(!DPPutAwayIfHidden(), "DPPutAwayIfHidden does nothing while Little Dia is off/paused");

    gLittleMarker = nil;
    gTestWindows = nil;
    [little close];
    [mainWin close];
}

static void TestMultiTweakDragOffsetNoLeak(void) {
    // Install hooks in real dylib order: CompactTabRows -> CollapsePinned -> PullRequestRepo.
    DPCompactTabRows.install();
    DPCollapsePinned.install();
    DPInstallPRRows();

    DPCompactTabRows.on = YES;
    DPCollapsePinned.on = YES;
    DPPullRequestRepo.on = YES;

    NSView *tabList = [[_TtC7TabList11TabListView alloc] initWithFrame:NSMakeRect(0, 0, 200, 400)];
    _TtCC7TabList11TabListView14CollectionView *col = [[_TtCC7TabList11TabListView14CollectionView alloc] initWithFrame:NSMakeRect(0, 0, 200, 400)];
    col.collectionViewLayout = [_TtC7TabList27TabListCollectionViewLayout new];
    [tabList addSubview:col];

    ArcDraggingWindow *dragWin = [[ArcDraggingWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 200, 100)
                                                                      styleMask:NSWindowStyleMaskBorderless
                                                                        backing:NSBackingStoreBuffered defer:NO];
    dragWin.releasedWhenClosed = NO;
    NSView *dragTab = [[NSView alloc] initWithFrame:NSMakeRect(10, 20, 100, 30)];
    [dragWin.contentView addSubview:dragTab];
    gTestWindows = @[ dragWin ];

    // Simulate PullRequestRepo proxying a drag point (sets DPDragHandedSet = YES) followed by a refused drop or exit.
    DPFakeDrag *raw = [DPFakeDrag new];
    raw.draggingLocation = NSMakePoint(50, 100);
    id<NSDraggingInfo> proxied = DPDraggingInfoAt((id<NSDraggingInfo>)raw, NSMakePoint(50, 140));

    [(id<NSDraggingDestination>)tabList prepareForDragOperation:proxied];
    DPPlaceDraggedTab();
    CHECK(fabs(NSMinY(dragTab.frame) - 20) < 0.01, "prepareForDragOperation clears proxied drag offset");

    proxied = DPDraggingInfoAt((id<NSDraggingInfo>)raw, NSMakePoint(50, 140));
    [(id<NSDraggingDestination>)tabList performDragOperation:proxied];
    DPPlaceDraggedTab();
    CHECK(fabs(NSMinY(dragTab.frame) - 20) < 0.01, "performDragOperation clears proxied drag offset");

    proxied = DPDraggingInfoAt((id<NSDraggingInfo>)raw, NSMakePoint(50, 140));
    [(id<NSDraggingDestination>)tabList draggingExited:proxied];
    DPPlaceDraggedTab();
    CHECK(fabs(NSMinY(dragTab.frame) - 20) < 0.01, "draggingExited clears proxied drag offset");

    gTestWindows = nil;
    [dragWin close];
}

static _TtC5TabUI14TabContentView *MakePinContent(id controller) {
    DPPinContentViewModel *vm = [DPPinContentViewModel new];
    vm->delegate = controller;
    _TtC5TabUI14TabContentView *content = [[_TtC5TabUI14TabContentView alloc] initWithFrame:NSMakeRect(0, 0, 100, 30)];
    content->viewModel = vm;
    return content;
}

static _TtC5TabUI7TabView *MakePinTab(NSString *tabID, NSArray<NSString *> *contentIDs, NSDictionary *contentViews) {
    DPPinTabState *state = [DPPinTabState new];
    state.selectionStyle = @"selected";
    state.contentIDs = contentIDs;
    DPPinStateSubject *subject = [DPPinStateSubject new];
    subject.currentValue = state;
    DPPinTabViewModel *vm = [DPPinTabViewModel new];
    vm.stateSubject = subject;
    vm.tabID = tabID;
    _TtC5TabUI7TabView *tab = [[_TtC5TabUI7TabView alloc] initWithFrame:NSMakeRect(0, 0, 200, 30)];
    tab.viewModel = vm;
    tab.contentViews = contentViews;
    return tab;
}

@interface DPRemoveFromGroup : NSObject <NSMenuDelegate>
@property (nonatomic, weak) _TtC5TabUI7TabView *tab;
@property (nonatomic) NSInteger calls;
@property (nonatomic) BOOL stuck;
@property (nonatomic) BOOL open;
@end
@implementation DPRemoveFromGroup
- (void)menuDidClose:(NSMenu *)menu { self.open = NO; }
- (void)menuNeedsUpdate:(NSMenu *)menu {
    self.open = YES;
    [menu removeAllItems];
    [menu addItemWithTitle:@"Remove from Group" action:@selector(removeFromGroup:) keyEquivalent:@""].target = self.stuck ? nil : self;
}
- (void)removeFromGroup:(id)sender {
    self.calls++;
    self.tab.folderDepth--;
}
- (BOOL)validateMenuItem:(NSMenuItem *)item { return self.tab.folderDepth > 0; }
@end

static void TestPinTabShortcutUnpinsTabsInPinnedFolders(void) {
    DPPinTabShortcut.on = YES;
    DPInstallPinTabShortcut();
    NSEvent *(^keyMonitor)(NSEvent *) = gKeyMonitors.lastObject;
    DPVisibleTestWindow *win = [[DPVisibleTestWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                      styleMask:NSWindowStyleMaskBorderless
                                                                        backing:NSBackingStoreBuffered defer:NO];
    win.releasedWhenClosed = NO;
    win.fakeVisible = YES;
    gTestWindows = @[ win ];
    NSEvent *cmdD = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
                                    timestamp:1 windowNumber:win.windowNumber context:nil characters:@"d" charactersIgnoringModifiers:@"d"
                                    isARepeat:NO keyCode:2];

    DPRemoveFromGroup *remover = [DPRemoveFromGroup new];
    NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@""];
    NSMenu *tabsMenu = [[NSMenu alloc] initWithTitle:@"Tabs"];
    [mainMenu addItemWithTitle:@"Tabs" action:nil keyEquivalent:@""].submenu = tabsMenu;
    tabsMenu.delegate = remover;
    NSMenu *diaMenu = NSApp.mainMenu;
    NSApp.mainMenu = mainMenu;

    NSString *tabID = @"44444444-4444-4444-4444-444444444444";
    _TtC5TabUI7TabView *tab = MakePinTab(tabID, @[], @{});
    tab.pinned = YES;
    tab.folderDepth = 2;
    remover.tab = tab;
    [win.contentView addSubview:tab];

    CHECK(keyMonitor(cmdD) == nil, "Cmd+D on a tab in a pinned folder is handled");
    CHECK(DPPumpUntil(^BOOL { return !tab.pinned; }), "Cmd+D unpins a tab in a nested pinned folder");
    CHECK(remover.calls == 2 && tab.replaceCalls == 0, "Cmd+D takes the tab out of each folder before unpinning it");
    CHECK(!remover.open, "Cmd+D closes Dia's Tabs menu again after filling it");

    tab.pinned = YES;
    tab.folderDepth = 1;
    tab.omitPinItems = NO;
    remover.stuck = YES;
    CHECK(keyMonitor(cmdD) == cmdD && tab.pinned, "Cmd+D passes through when Dia offers no way out of the folder");
    remover.stuck = NO;
    NSInteger liftsBefore = remover.calls;
    NSEvent *heldD = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
                                     timestamp:2 windowNumber:win.windowNumber context:nil characters:@"d" charactersIgnoringModifiers:@"d"
                                     isARepeat:YES keyCode:2];
    CHECK(keyMonitor(heldD) == nil && remover.calls == liftsBefore && tab.pinned, "holding Cmd+D on a tab in a pinned folder neither repeats the unpin nor reaches Dia");

    tab.pinned = NO;
    tab.folderDepth = 0;
    [tab removeFromSuperview];
    NSApp.mainMenu = diaMenu;
    gTestWindows = nil;
    [win close];
}

static DPPinPaneEntry *MakePinPane(id controller) {
    DPPinPaneEntry *entry = [DPPinPaneEntry new];
    entry->controller = controller;
    return entry;
}

// Dia 1.62: contentViews stays empty and the one coalesced view's controller holds the panes.
static _TtC5TabUI7TabView *MakePinCoalescedTab(NSString *tabID, NSArray<NSString *> *contentIDs, NSString *coalescedTabID, id paneControllers) {
    DPPinCoalescedController *coalesced = [DPPinCoalescedController new];
    coalesced->paneControllers = paneControllers;
    coalesced->tabID = coalescedTabID;
    _TtC5TabUI14TabContentView *content = MakePinContent(coalesced);
    _TtC5TabUI7TabView *tab = MakePinTab(tabID, contentIDs, @{});
    tab.coalescedContentView = content;
    [tab addSubview:content];
    return tab;
}

static void TestPinTabShortcutURLResolutionAndVerify(void) {
    DPPinTabShortcut.on = YES;
    DPInstallPinTabShortcut();
    NSEvent *(^keyMonitor)(NSEvent *) = gKeyMonitors.lastObject;
    CHECK(keyMonitor != nil, "DPInstallPinTabShortcut registered keyDown monitor");

    DPVisibleTestWindow *win = [[DPVisibleTestWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400)
                                                                      styleMask:NSWindowStyleMaskBorderless
                                                                        backing:NSBackingStoreBuffered defer:NO];
    win.releasedWhenClosed = NO;
    win.fakeVisible = YES;
    gTestWindows = @[ win ];
    gScriptTabURLs = [NSMutableDictionary dictionary];

    NSString *tabID159 = @"11111111-1111-1111-1111-111111111111";
    NSString *tabID160 = @"22222222-2222-2222-2222-222222222222";
    NSString *tabIDScript = @"33333333-3333-3333-3333-333333333333";
    NSString *paneA = @"AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA";
    NSString *paneB = @"BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB";
    NSURL *url159 = [NSURL URLWithString:@"https://example.test/dia-159"];
    NSURL *url160 = [NSURL URLWithString:@"https://example.test/dia-160"];
    NSURL *urlScript = [NSURL URLWithString:@"https://example.test/script-fallback"];

    NSEvent *cmdD = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
                                    timestamp:1 windowNumber:win.windowNumber context:nil characters:@"d" charactersIgnoringModifiers:@"d"
                                    isARepeat:NO keyCode:2];
    CHECK(cmdD.window == win, "synthetic Cmd+D event targets test window");

    _TtC5TabUI7TabView *nilSelected = MakePinTab(@"44444444-4444-4444-4444-444444444444", @[ paneA ], @{});
    nilSelected.viewModel.stateSubject.currentValue.selectionStyle = @"nil";
    _TtC5TabUI7TabView *selected = MakePinTab(@"55555555-5555-5555-5555-555555555555", @[ paneA ], @{});
    [win.contentView addSubview:nilSelected];
    [win.contentView addSubview:selected];
    CHECK(DPSelectedTab(win) == selected, "Pin Tab Shortcut skips an unselected pinned tab whose selection style reads nil");
    [nilSelected removeFromSuperview];
    [selected removeFromSuperview];

    // 1. Dia 1.59 webContentURL works and passes verify.
    DPPinController159 *ctrl159 = [DPPinController159 new];
    ctrl159->webContentURL = url159;
    ctrl159->tabID = tabID159;
    _TtC5TabUI7TabView *tab159 = MakePinTab(tabID159, @[ paneA ], @{ paneA : MakePinContent(ctrl159) });
    [win.contentView addSubview:tab159];
    CHECK([DPTabURL(tab159) isEqual:url159], "Dia 1.59 webContentURL resolves DPTabURL");
    CHECK(DPVerifyPinTabShortcut(&DPPinTabShortcut) == nil, "DPVerifyPinTabShortcut passes for Dia 1.59 webContentURL tab");
    CHECK(keyMonitor(cmdD) == nil && tab159.pinCalls == 1 && tab159.replaceCalls == 1,
          "Cmd+D pins and replaces pinned URL on Dia 1.59 tab");
    [tab159 removeFromSuperview];

    // 2. Dia 1.60/1.61 attributesController.active.url resolves DPTabURL and triggers Replace Pinned URL on Cmd+D.
    DPPinActiveState *active160 = [DPPinActiveState new];
    active160.url = url160;
    _TtC5TabUI33TabWebContentAttributesController *attrs160 = [_TtC5TabUI33TabWebContentAttributesController new];
    attrs160.active = active160;
    DPPinController160 *ctrl160 = [DPPinController160 new];
    ctrl160->attributesController = attrs160;
    ctrl160->tabID = tabID160;
    _TtC5TabUI7TabView *tab160 = MakePinTab(tabID160, @[ paneA ], @{ paneA : MakePinContent(ctrl160) });
    [win.contentView addSubview:tab160];
    CHECK([DPTabURL(tab160) isEqual:url160], "Dia 1.60/1.61 attributesController.active.url resolves DPTabURL");
    CHECK(DPVerifyPinTabShortcut(&DPPinTabShortcut) == nil, "DPVerifyPinTabShortcut passes for Dia 1.60/1.61 attributesController tab");
    CHECK(keyMonitor(cmdD) == nil && tab160.pinCalls == 1 && tab160.replaceCalls == 1,
          "Cmd+D pins and replaces pinned URL via attributesController.active.url");
    [tab160 removeFromSuperview];

    // 3. DPScriptTabURL fallback resolves both single-pane without active URL and empty contentViews, and triggers Replace Pinned URL on Cmd+D.
    gScriptTabURLs[tabIDScript] = urlScript;
    _TtC5TabUI33TabWebContentAttributesController *attrsEmpty = [_TtC5TabUI33TabWebContentAttributesController new];
    DPPinController160 *ctrlScript = [DPPinController160 new];
    ctrlScript->attributesController = attrsEmpty;
    ctrlScript->tabID = tabIDScript;
    _TtC5TabUI7TabView *tabScript = MakePinTab(tabIDScript, @[ paneA ], @{ paneA : MakePinContent(ctrlScript) });
    [win.contentView addSubview:tabScript];
    CHECK([DPTabURL(tabScript) isEqual:urlScript], "DPScriptTabURL fallback resolves DPTabURL when active URL is nil");
    CHECK(keyMonitor(cmdD) == nil && tabScript.pinCalls == 1 && tabScript.replaceCalls == 1,
          "Cmd+D pins and replaces pinned URL via DPScriptTabURL fallback");
    [tabScript removeFromSuperview];

    _TtC5TabUI7TabView *tabNoContentViews = MakePinTab(tabIDScript, @[ paneA ], @{});
    [win.contentView addSubview:tabNoContentViews];
    CHECK([DPTabURL(tabNoContentViews) isEqual:urlScript], "empty contentViews resolves single-pane tab via DPScriptTabURL");
    CHECK(keyMonitor(cmdD) == nil && tabNoContentViews.pinCalls == 1 && tabNoContentViews.replaceCalls == 1,
          "Cmd+D pins and replaces pinned URL when contentViews is empty");
    [tabNoContentViews removeFromSuperview];

    // 4. Split tabs (contentViews.count == 2 or 2 contentIDs) return nil from DPTabURL.
    _TtC5TabUI7TabView *splitTab = MakePinTab(tabIDScript, @[ paneA, paneB ],
                                              @{ paneA : MakePinContent(ctrl160), paneB : MakePinContent(ctrl159) });
    [win.contentView addSubview:splitTab];
    CHECK(DPTabURL(splitTab) == nil, "split tab with contentViews.count == 2 returns nil from DPTabURL");
    [splitTab removeFromSuperview];

    _TtC5TabUI7TabView *splitEmpty = MakePinTab(tabIDScript, @[ paneA, paneB ], @{});
    [win.contentView addSubview:splitEmpty];
    CHECK(DPTabURL(splitEmpty) == nil, "split tab with empty contentViews and 2 contentIDs returns nil from DPTabURL");
    [splitEmpty removeFromSuperview];

    // 5. DPVerifyPinTabShortcut fails when controller lacks both webContentURL and attributesController (with no script URL).
    [gScriptTabURLs removeAllObjects];
    DPPinControllerBroken *ctrlBroken = [DPPinControllerBroken new];
    ctrlBroken->tabID = tabIDScript;
    _TtC5TabUI7TabView *brokenTab = MakePinTab(tabIDScript, @[ paneA ], @{ paneA : MakePinContent(ctrlBroken) });
    [win.contentView addSubview:brokenTab];
    NSString *verifyErr = DPVerifyPinTabShortcut(&DPPinTabShortcut);
    CHECK([verifyErr isEqualToString:@"can't read a tab's URL"],
          "DPVerifyPinTabShortcut fails when controller lacks webContentURL and attributesController and no script URL");
    [brokenTab removeFromSuperview];

    // 6. Dia 1.61's menu has "Pin" (to the dock) before "Pin as Tab": Cmd+D runs Pin as Tab only, then unpins.
    DPPinActiveState *active161 = [DPPinActiveState new];
    active161.url = url160;
    _TtC5TabUI33TabWebContentAttributesController *attrs161 = [_TtC5TabUI33TabWebContentAttributesController new];
    attrs161.active = active161;
    DPPinController160 *ctrl161 = [DPPinController160 new];
    ctrl161->attributesController = attrs161;
    ctrl161->tabID = tabID160;
    _TtC5TabUI7TabView *tab161 = MakePinTab(tabID160, @[ paneA ], @{ paneA : MakePinContent(ctrl161) });
    tab161.menu161 = YES;
    [win.contentView addSubview:tab161];
    CHECK(DPVerifyPinTabShortcut(&DPPinTabShortcut) == nil, "DPVerifyPinTabShortcut passes for Dia 1.61's Pin and Pin as Tab menu");
    CHECK(keyMonitor(cmdD) == nil && tab161.pinCalls == 1 && tab161.dockCalls == 0 && tab161.pinned,
          "Cmd+D runs Pin as Tab, not Dia 1.61's Pin to the dock");
    CHECK(keyMonitor(cmdD) == nil && !tab161.pinned && tab161.dockCalls == 0, "second Cmd+D unpins on Dia 1.61");

    // 7. A new tab page has both items disabled on 1.61; verify still finds them and Cmd+D does nothing.
    tab161.cannotPin = YES;
    CHECK(DPVerifyPinTabShortcut(&DPPinTabShortcut) == nil, "DPVerifyPinTabShortcut passes when Dia 1.61 disables the pin items");
    CHECK(keyMonitor(cmdD) == cmdD && !tab161.pinned && tab161.pinCalls == 1 && tab161.dockCalls == 0,
          "Cmd+D passes through when Dia 1.61 disables the pin items");
    [tab161 removeFromSuperview];

    // 8. Dia 1.62: contentViews is empty and one coalesced view holds the tab's panes.
    NSString *tabID162 = @"44444444-4444-4444-4444-444444444444";
    NSURL *url162 = [NSURL URLWithString:@"https://example.test/dia-162"];
    DPPinActiveState *active162 = [DPPinActiveState new];
    active162.url = url162;
    _TtC5TabUI33TabWebContentAttributesController *attrs162 = [_TtC5TabUI33TabWebContentAttributesController new];
    attrs162.active = active162;
    DPPinController160 *ctrl162 = [DPPinController160 new];
    ctrl162->attributesController = attrs162;
    ctrl162->tabID = tabID162;
    _TtC5TabUI7TabView *tab162 = MakePinCoalescedTab(tabID162, @[ paneA ], tabID162, @{ paneA : MakePinPane(ctrl162) });
    [win.contentView addSubview:tab162];
    CHECK([tab162.contentViews count] == 0 && tab162.coalescedContentView != nil, "Dia 1.62 mock tab has empty contentViews and a coalesced view");
    CHECK([DPTabURL(tab162) isEqual:url162], "Dia 1.62 single pane resolves DPTabURL through paneControllers");
    CHECK(DPVerifyPinTabShortcut(&DPPinTabShortcut) == nil, "DPVerifyPinTabShortcut passes for a Dia 1.62 single-pane tab");
    CHECK(keyMonitor(cmdD) == nil && tab162.pinCalls == 1 && tab162.replaceCalls == 1,
          "Cmd+D pins and replaces pinned URL on a Dia 1.62 single-pane tab");
    [tab162 removeFromSuperview];

    // The panes can also come as a list, and a pane's controller as the entry itself rather than a wrapper.
    _TtC5TabUI7TabView *tab162List = MakePinCoalescedTab(tabID162, @[ paneA ], tabID162, @[ ctrl162 ]);
    [win.contentView addSubview:tab162List];
    CHECK([DPTabURL(tab162List) isEqual:url162], "Dia 1.62 paneControllers as a list resolves DPTabURL");
    [tab162List removeFromSuperview];

    // With no URL on the pane, the coalesced controller's tab ID reaches the script URL, whatever the tab's own view model says.
    gScriptTabURLs[tabIDScript] = urlScript;
    DPPinController160 *ctrl162Script = [DPPinController160 new];
    ctrl162Script->attributesController = attrsEmpty;
    _TtC5TabUI7TabView *tab162Script = MakePinCoalescedTab(nil, @[ paneA ], tabIDScript, @{ paneA : MakePinPane(ctrl162Script) });
    [win.contentView addSubview:tab162Script];
    CHECK([DPTabURL(tab162Script) isEqual:urlScript], "Dia 1.62 coalesced controller's tab ID resolves DPTabURL via DPScriptTabURL");
    [tab162Script removeFromSuperview];

    // A split reads as no URL, even when the tab's state lists one content ID that would otherwise resolve through the script URL.
    DPPinController160 *ctrl162Other = [DPPinController160 new];
    ctrl162Other->attributesController = attrsEmpty;
    ctrl162Other->tabID = tabIDScript;
    _TtC5TabUI7TabView *split162 = MakePinCoalescedTab(tabIDScript, @[ paneA ], tabIDScript,
                                                       @{ paneA : MakePinPane(ctrl162), paneB : MakePinPane(ctrl162Other) });
    [win.contentView addSubview:split162];
    CHECK(DPTabURL(split162) == nil, "Dia 1.62 split with two paneControllers returns nil from DPTabURL");
    CHECK(DPVerifyPinTabShortcut(&DPPinTabShortcut) == nil, "DPVerifyPinTabShortcut passes for a Dia 1.62 split tab");
    CHECK(keyMonitor(cmdD) == nil && split162.pinCalls == 1 && split162.replaceCalls == 0,
          "Cmd+D pins a Dia 1.62 split tab without replacing a pinned URL");
    [split162 removeFromSuperview];

    _TtC5TabUI7TabView *empty162 = MakePinCoalescedTab(tabIDScript, @[ paneA ], tabIDScript, @{});
    [win.contentView addSubview:empty162];
    CHECK(DPTabURL(empty162) == nil, "Dia 1.62 tab with no paneControllers returns nil from DPTabURL");
    [empty162 removeFromSuperview];

    // Verify still fails when the one pane exposes no URL and the script has none.
    [gScriptTabURLs removeAllObjects];
    DPPinControllerBroken *ctrl162Broken = [DPPinControllerBroken new];
    ctrl162Broken->tabID = tabIDScript;
    _TtC5TabUI7TabView *broken162 = MakePinCoalescedTab(tabIDScript, @[ paneA ], tabIDScript, @{ paneA : MakePinPane(ctrl162Broken) });
    [win.contentView addSubview:broken162];
    verifyErr = DPVerifyPinTabShortcut(&DPPinTabShortcut);
    CHECK([verifyErr isEqualToString:@"can't read a tab's URL"],
          "DPVerifyPinTabShortcut fails when a Dia 1.62 pane lacks webContentURL and attributesController and no script URL");
    [broken162 removeFromSuperview];

    gScriptTabURLs = nil;
    gTestWindows = nil;
    [win close];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        gMouseMonitors = [NSMutableArray array];
        gKeyMonitors = [NSMutableArray array];
        Class eventMeta = object_getClass(NSEvent.class);
        DPHookClass(eventMeta, @selector(addLocalMonitorForEventsMatchingMask:handler:), (IMP)DPApp_addMonitor);
        DPHookClass(eventMeta, @selector(removeMonitor:), (IMP)DPApp_removeMonitor);
        DPHookClass(NSApp.class, @selector(windows), (IMP)DPApp_windows);
        DPHookClass(NSApp.class, @selector(orderedWindows), (IMP)DPApp_orderedWindows);

        DPArmTestWatchdog(120);
        DPRunTest(TestLittleDiaOverAndStackRestore);
        DPRunTest(TestMultiTweakDragOffsetNoLeak);
        DPRunTest(TestPinTabShortcutURLResolutionAndVerify);
        DPRunTest(TestPinTabShortcutUnpinsTabsInPinnedFolders);

        if (failures) {
            printf("%d historical regression test(s) failed\n", failures);
            return 1;
        }
        puts("PASS: all historical regression ASan+UBSan checks");
    }
    return 0;
}
