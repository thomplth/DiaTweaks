#define DPFindViews DPRealFindViews
#import "StdPatch/Views.m"
#undef DPFindViews
#import "StdPatch/Hook.m"

static NSArray<NSView *> *visibleTabs;
static NSArray<NSView *> *visibleContents;
static NSArray<NSView *> *visibleTiles;
static NSString *activeTabID;

NSArray<NSView *> *DPFindViews(const char *name) {
    if (strcmp(name, DPDiaTabView) == 0) return visibleTabs ?: @[];
    if (strcmp(name, DPDiaTabContentView) == 0) return visibleContents ?: @[];
    if (strcmp(name, DPDiaPinnedTab) == 0) return visibleTiles ?: @[];
    return @[];
}

#import "Patches/PinnedSplitClose/PinnedSplitClose.m"

// Dia 1.58 and 1.59 keep the flag as isInFavoritesOrPinnedContainer, 1.60 as isPinned.
@interface _TtC5TabUI33TabWebContentAttributesController : NSObject
@end
@implementation _TtC5TabUI33TabWebContentAttributesController
@end

@interface DPAttributes159 : _TtC5TabUI33TabWebContentAttributesController {
@public
    BOOL isInFavoritesOrPinnedContainer;
}
@end
@implementation DPAttributes159
@end

@interface DPAttributes160 : _TtC5TabUI33TabWebContentAttributesController {
@public
    BOOL isPinned;
}
@end
@implementation DPAttributes160
@end

@interface DPAttributesUnknown : _TtC5TabUI33TabWebContentAttributesController
@end
@implementation DPAttributesUnknown
@end

// A Swift String is two words, a count with flags and an object pointer, never the 16 UUID bytes it spells.
static uint64_t gStringObject[2];
static void DPSwiftStringGuts(uint64_t *guts) {
    guts[0] = 0xf000000000000024ULL;
    guts[1] = (uint64_t)(uintptr_t)gStringObject;
}

@interface _TtC5TabUI20TabContentController : NSObject {
@public
    uint64_t tabID[2];
}
@property (nonatomic, copy) NSString *tabIDText;
@end
@implementation _TtC5TabUI20TabContentController
- (instancetype)init {
    if ((self = [super init])) DPSwiftStringGuts(tabID);
    return self;
}
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"tabID"] ? self.tabIDText : nil; }
@end

@interface _TtC5TabUI21TabDockItemController : NSObject {
@public
    uint64_t itemID[2];
    void *contentControllers;
}
@property (nonatomic, copy) NSString *itemText;
@property (nonatomic, strong) id contentControllersValue;
@end
@implementation _TtC5TabUI21TabDockItemController
- (instancetype)init {
    if ((self = [super init])) DPSwiftStringGuts(itemID);
    return self;
}
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"itemID"]) return self.itemText;
    if ([key isEqualToString:@"contentControllers"]) return self.contentControllersValue;
    return nil;
}
@end

// Dia 1.62's one controller per pane, and the one that holds them.
@interface DPPaneController162 : NSObject {
@public
    id attributesController;
}
@end
@implementation DPPaneController162
@end

@interface _TtC5TabUI29CoalescedTabContentController : NSObject {
@public
    NSDictionary *paneControllers;
}
@property (nonatomic, copy) NSString *tabIDText;
@end
@implementation _TtC5TabUI29CoalescedTabContentController
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"paneControllers"]) return paneControllers;
    return [key isEqualToString:@"tabID"] ? self.tabIDText : nil;
}
@end

// The view model stands in for the state subject and its current value too.
@interface DPTestViewModel : NSObject
@property (nonatomic, copy) NSString *tabIDText;
@property (nonatomic, copy) NSString *selectionStyle;
@end
@implementation DPTestViewModel
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"stateSubject"] || [key isEqualToString:@"currentValue"]) return self;
    if ([key isEqualToString:@"selectionStyle"]) return self.selectionStyle;
    if ([key isEqualToString:@"tabID"]) return self.tabIDText;
    return nil;
}
@end

static int closeClicks;

@interface DPTestMenuView : NSView {
@public
    BOOL noClose;
    int closes;
    NSString *closeTitle;
    NSString *closeKey;
    NSEventModifierFlags closeMask;
}
@property (nonatomic, strong) DPTestViewModel *viewModel;
@end
@implementation DPTestMenuView
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"viewModel"] ? self.viewModel : nil; }
- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSMenu *menu = [NSMenu new];
    menu.autoenablesItems = NO;
    if (!noClose) {
        NSMenuItem *close = [NSMenuItem new];
        close.title = closeTitle ?: @"Close";
        close.keyEquivalent = closeKey ?: @"";
        if (closeKey) close.keyEquivalentModifierMask = closeMask;
        close.target = self;
        close.action = @selector(dpClose:);
        [menu addItem:close];
    }
    NSMenuItem *unpin = [NSMenuItem new];
    unpin.title = @"Unpin";
    unpin.target = self;
    unpin.action = @selector(dpClose:);
    [menu addItem:unpin];
    return menu;
}
- (void)dpClose:(id)sender {
    closeClicks++;
    closes++;
}
@end

@interface _TtC5TabUI14TabContentView : NSView {
@public
    id attributes;
    id controller;
    NSImageView *$__lazy_storage_$_standardIconView;
    NSImageView *$__lazy_storage_$_iconView;
    NSImageView *$__lazy_storage_$_iconContainerView;
    int layoutCalls;
}
@end
@implementation _TtC5TabUI14TabContentView
- (void)layout {
    [super layout];
    layoutCalls++;
}
@end

@interface _TtC5TabUI13TabController : NSObject {
@public
    uint64_t tabID[2];
}
@property (nonatomic, copy) NSString *tabIDText;
@end
@implementation _TtC5TabUI13TabController
- (instancetype)init {
    if ((self = [super init])) DPSwiftStringGuts(tabID);
    return self;
}
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"tabID"] ? self.tabIDText : nil; }
@end

@interface _TtC5TabUI7TabView : DPTestMenuView {
@public
    id controller;
}
@end
@implementation _TtC5TabUI7TabView
@end

@interface _TtC5TabUI15TabDockItemView : DPTestMenuView {
@public
    id controller;
}
@end
@implementation _TtC5TabUI15TabDockItemView
@end

@interface _TtC15TabPresentation12PeekHostView : NSView
@end
@implementation _TtC15TabPresentation12PeekHostView
@end

@interface _TtC15TabPresentation21WorkspacePeekHostView : NSView
@end
@implementation _TtC15TabPresentation21WorkspacePeekHostView
@end

@interface _TtC6Window24PlatformWindowController : NSWindowController {
@public
    int originalCalls;
}
- (void)closeFocusedContent:(id)sender;
@end
@implementation _TtC6Window24PlatformWindowController
- (void)closeFocusedContent:(id)sender { originalCalls++; }
@end

id DPViewModelDelegate(NSView *view) {
    if ([view isKindOfClass:_TtC5TabUI7TabView.class]) return ((_TtC5TabUI7TabView *)view)->controller;
    if ([view isKindOfClass:_TtC5TabUI15TabDockItemView.class]) return ((_TtC5TabUI15TabDockItemView *)view)->controller;
    if ([view isKindOfClass:_TtC5TabUI14TabContentView.class]) return ((_TtC5TabUI14TabContentView *)view)->controller;
    return nil;
}

NSView *DPEnclosingTab(NSView *view) {
    while (view && !DPIsKind(view, DPDiaTabView)) view = view.superview;
    return view;
}

id DPAttributes(NSView *content) {
    return [content isKindOfClass:_TtC5TabUI14TabContentView.class] ? ((_TtC5TabUI14TabContentView *)content)->attributes : nil;
}

void DPRelayoutTabContents(void) {
    for (NSView *content in visibleContents) content.needsLayout = YES;
}

NSString *DPActiveTabID(NSWindow *window) { return activeTabID; }

static NSString *DPUUIDText(uint8_t seed) {
    return [NSString stringWithFormat:@"%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X",
            seed, seed + 1, seed + 2, seed + 3, seed + 4, seed + 5, seed + 6, seed + 7,
            seed + 8, seed + 9, seed + 10, seed + 11, seed + 12, seed + 13, seed + 14, seed + 15];
}

static NSString *DPTileText(NSString *kind, NSString *uuid) {
    return [NSString stringWithFormat:@"TabModels.TabItem.ID.%@(%@)", kind, uuid];
}

static _TtC5TabUI14TabContentView *NewPaneWith(_TtC5TabUI7TabView *tab, id attributes, NSString *tabIDText) {
    _TtC5TabUI20TabContentController *controller = [_TtC5TabUI20TabContentController new];
    controller.tabIDText = tabIDText;
    _TtC5TabUI14TabContentView *pane = [[_TtC5TabUI14TabContentView alloc] initWithFrame:NSMakeRect(0, 0, 200, 16)];
    pane->attributes = attributes;
    pane->controller = controller;
    [tab addSubview:pane];
    return pane;
}

static _TtC5TabUI14TabContentView *NewPane(_TtC5TabUI7TabView *tab, BOOL pinned, uint8_t seed) {
    DPAttributes159 *attributes = [DPAttributes159 new];
    attributes->isInFavoritesOrPinnedContainer = pinned;
    return NewPaneWith(tab, attributes, DPUUIDText(seed));
}

static _TtC5TabUI14TabContentView *NewPane160(_TtC5TabUI7TabView *tab, BOOL pinned, uint8_t seed) {
    DPAttributes160 *attributes = [DPAttributes160 new];
    attributes->isPinned = pinned;
    return NewPaneWith(tab, attributes, DPUUIDText(seed));
}

static _TtC5TabUI7TabView *NewRowText(NSString *tabIDText) {
    _TtC5TabUI7TabView *tab = [[_TtC5TabUI7TabView alloc] initWithFrame:NSMakeRect(0, 0, 200, 32)];
    _TtC5TabUI13TabController *controller = [_TtC5TabUI13TabController new];
    controller.tabIDText = tabIDText;
    tab->controller = controller;
    tab.viewModel = [DPTestViewModel new];
    return tab;
}

static _TtC5TabUI7TabView *NewRow(uint8_t seed) { return NewRowText(DPUUIDText(seed)); }

static void *DPFakeStorage(long count) {
    long *storage = calloc(4, sizeof(long));
    storage[2] = count;
    return storage;
}

static _TtC5TabUI15TabDockItemView *NewTileText(NSString *itemText, long panes) {
    _TtC5TabUI21TabDockItemController *controller = [_TtC5TabUI21TabDockItemController new];
    controller.itemText = itemText;
    controller->contentControllers = DPFakeStorage(panes);
    _TtC5TabUI15TabDockItemView *tile = [[_TtC5TabUI15TabDockItemView alloc] initWithFrame:NSMakeRect(0, 0, 32, 32)];
    tile->controller = controller;
    tile.viewModel = [DPTestViewModel new];
    return tile;
}

static _TtC5TabUI15TabDockItemView *NewTile(uint8_t seed, long panes) {
    return NewTileText(DPTileText(@"tab", DPUUIDText(seed)), panes);
}

// Swift hands the controllers over as a Dictionary, bridged to NSDictionary, rather than as raw storage.
static _TtC5TabUI15TabDockItemView *NewDictTile(NSString *itemText, NSUInteger panes) {
    _TtC5TabUI15TabDockItemView *tile = NewTileText(itemText, 0);
    NSMutableDictionary *controllers = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < panes; i++) controllers[DPUUIDText((uint8_t)(0x60 + i))] = [NSObject new];
    ((_TtC5TabUI21TabDockItemController *)tile->controller).contentControllersValue = controllers;
    return tile;
}

static NSWindow *gKeyWindow;
static NSWindow *DPApp_keyWindow(NSApplication *self, SEL _cmd) { return gKeyWindow; }

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

// 1 when ⌘W unloaded a split, 0 when it went to Dia, -1 when neither or both happened.
static int Press(_TtC6Window24PlatformWindowController *controller) {
    int clicks = closeClicks, calls = controller->originalCalls;
    [controller closeFocusedContent:nil];
    if (closeClicks == clicks + 1 && controller->originalCalls == calls) return 1;
    return closeClicks == clicks && controller->originalCalls == calls + 1 ? 0 : -1;
}

static void Show(NSWindow *window, NSArray<NSView *> *tabs, NSArray<NSView *> *contents, NSArray<NSView *> *tiles) {
    for (NSView *view in [tabs arrayByAddingObjectsFromArray:tiles])
        if (!view.superview) [window.contentView addSubview:view];
    visibleTabs = tabs;
    visibleContents = contents;
    visibleTiles = tiles;
    for (NSView *view in [tabs arrayByAddingObjectsFromArray:tiles]) [view layoutSubtreeIfNeeded];
}

static void Clear(NSArray<NSView *> *tabs, NSArray<NSView *> *tiles) {
    for (NSView *view in [tabs arrayByAddingObjectsFromArray:tiles]) [view removeFromSuperview];
    visibleTabs = @[];
    visibleContents = @[];
    visibleTiles = @[];
}

static NSString *Verify(BOOL on) {
    DPPinnedSplitClose.on = on;
    NSString *err = DPVerifyPinnedSplitClose(&DPPinnedSplitClose);
    DPPinnedSplitClose.on = YES;
    return err;
}

static void TestDia160(NSWindow *window, _TtC6Window24PlatformWindowController *controller) {
    _TtC5TabUI7TabView *pinned = NewRow(0x21), *loose = NewRow(0x24);
    _TtC5TabUI14TabContentView *p1 = NewPane160(pinned, YES, 0x22), *p2 = NewPane160(pinned, YES, 0x23);
    _TtC5TabUI14TabContentView *q1 = NewPane160(loose, NO, 0x25), *q2 = NewPane160(loose, NO, 0x26);
    NSImageView *icon = [NSImageView new], *looseIcon = [NSImageView new];
    p1->$__lazy_storage_$_standardIconView = icon;
    q1->$__lazy_storage_$_standardIconView = looseIcon;
    NSImage *favicon = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) { return YES; }];
    looseIcon.image = favicon;
    Show(window, @[ pinned, loose ], @[ p1, p2, q1, q2 ], @[]);

    activeTabID = DPUUIDText(0x23);
    CHECK(Press(controller) == 1 && pinned->closes == 1, "1.60 pinned split unloads in place");
    activeTabID = DPUUIDText(0x25);
    CHECK(Press(controller) == 0 && loose->closes == 0, "1.60 unpinned split keeps ⌘W");

    [p1 layout];
    [q1 layout];
    CHECK(icon.image != nil, "1.60 pinned split pane gets a split icon");
    CHECK(looseIcon.image == favicon, "1.60 unpinned split pane keeps its favicon");
    [pinned layoutSubtreeIfNeeded];
    CHECK(!p1.needsLayout && !p2.needsLayout, "1.60 panes settled layout");
    CHECK(Verify(YES) == nil, "1.60 verifies while on");

    DPPinnedSplitClose.on = NO;
    DPApplyPinnedSplitClose(&DPPinnedSplitClose);
    CHECK(icon.image == nil && looseIcon.image == favicon, "1.60 turning off clears only the split icon");
    [pinned layoutSubtreeIfNeeded];
    CHECK(Verify(NO) == nil, "1.60 verifies while off");
    DPPinnedSplitClose.on = YES;
    Clear(@[ pinned, loose ], @[]);
}

static DPPaneController162 *NewPaneController162(BOOL pinned) {
    DPPaneController162 *pane = [DPPaneController162 new];
    DPAttributes160 *attributes = [DPAttributes160 new];
    attributes->isPinned = pinned;
    pane->attributesController = attributes;
    return pane;
}

static _TtC5TabUI14TabContentView *NewCombined(_TtC5TabUI7TabView *tab, NSString *tabIDText, NSArray *panes) {
    _TtC5TabUI14TabContentView *content = NewPaneWith(tab, nil, nil);
    _TtC5TabUI29CoalescedTabContentController *controller = [_TtC5TabUI29CoalescedTabContentController new];
    controller.tabIDText = tabIDText;
    NSMutableDictionary *held = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < panes.count; i++) held[@(i)] = panes[i];
    controller->paneControllers = held;
    content->controller = controller;
    return content;
}

static void TestDia162(NSWindow *window, _TtC6Window24PlatformWindowController *controller) {
    _TtC5TabUI7TabView *split = NewRow(0x21), *loose = NewRow(0x22), *single = NewRow(0x23);
    _TtC5TabUI14TabContentView *s = NewCombined(split, DPUUIDText(0x21), @[ NewPaneController162(YES), NewPaneController162(YES) ]);
    _TtC5TabUI14TabContentView *l = NewCombined(loose, DPUUIDText(0x22), @[ NewPaneController162(NO), NewPaneController162(NO) ]);
    _TtC5TabUI14TabContentView *o = NewCombined(single, DPUUIDText(0x23), @[ NewPaneController162(YES) ]);
    NSImageView *icon = [NSImageView new], *singleIcon = [NSImageView new];
    s->$__lazy_storage_$_standardIconView = icon;
    o->$__lazy_storage_$_standardIconView = singleIcon;
    Show(window, @[ split, loose, single ], @[ s, l, o ], @[]);

    activeTabID = DPUUIDText(0x21);
    CHECK(Press(controller) == 1 && split->closes == 1, "1.62 pinned split unloads in place");
    activeTabID = DPUUIDText(0x22);
    CHECK(Press(controller) == 0 && loose->closes == 0, "1.62 unpinned split keeps ⌘W");
    activeTabID = DPUUIDText(0x23);
    CHECK(Press(controller) == 0 && single->closes == 0, "1.62 pinned single tab keeps ⌘W");
    CHECK(icon.image == nil && singleIcon.image == nil, "1.62 keeps Dia's own split icons");
    CHECK(Verify(YES) == nil, "1.62 verifies while on");

    ((_TtC5TabUI29CoalescedTabContentController *)l->controller)->paneControllers = nil;
    CHECK([Verify(YES) isEqualToString:@"can't read a tab's panes"], "1.62 verify fails when a tab's panes can't be read");
    ((_TtC5TabUI29CoalescedTabContentController *)l->controller)->paneControllers = @{};
    CHECK(Verify(YES) == nil, "1.62 verifies with a blank tab that has no panes");
    ((_TtC5TabUI29CoalescedTabContentController *)l->controller)->paneControllers = @{ @0: [NSObject new] };
    CHECK([Verify(YES) isEqualToString:@"can't tell which tabs are pinned"], "1.62 verify fails when a pane's attributes are missing");
    ((_TtC5TabUI29CoalescedTabContentController *)l->controller)->paneControllers = @{ @0: NewPaneController162(NO) };

    DPPinnedSplitClose.on = NO;
    DPApplyPinnedSplitClose(&DPPinnedSplitClose);
    CHECK(Verify(NO) == nil, "1.62 verifies while off");
    DPPinnedSplitClose.on = YES;
    Clear(@[ split, loose, single ], @[]);
}

static void TestVerifyFailures(NSWindow *window) {
    _TtC5TabUI7TabView *unknown = NewRow(0x27);
    _TtC5TabUI14TabContentView *u1 = NewPaneWith(unknown, [DPAttributesUnknown new], DPUUIDText(0x28));
    _TtC5TabUI14TabContentView *u2 = NewPaneWith(unknown, [DPAttributesUnknown new], DPUUIDText(0x29));
    Show(window, @[ unknown ], @[ u1, u2 ], @[]);
    CHECK(!u1.needsLayout, "panes of unknown attributes settled layout");
    CHECK([Verify(YES) isEqualToString:@"can't tell which tabs are pinned"], "attributes with no pinned flag fail verify while on");
    CHECK([Verify(NO) isEqualToString:@"can't tell which tabs are pinned"], "attributes with no pinned flag fail verify while off");
    Clear(@[ unknown ], @[]);

    DPAttributes159 *pinned = [DPAttributes159 new];
    pinned->isInFavoritesOrPinnedContainer = YES;
    _TtC5TabUI7TabView *blind = NewRowText(nil);
    _TtC5TabUI14TabContentView *b1 = NewPaneWith(blind, pinned, nil), *b2 = NewPaneWith(blind, pinned, nil);
    Show(window, @[ blind ], @[ b1, b2 ], @[]);
    CHECK([Verify(YES) isEqualToString:@"can't read a pinned split's tab ID"], "a pinned split with no readable tab ID fails verify");
    CHECK(Verify(NO) == nil, "a pinned split with no readable tab ID passes while off");
    ((_TtC5TabUI20TabContentController *)b1->controller).tabIDText = DPUUIDText(0x2A);
    CHECK(Verify(YES) == nil, "a pane's tab ID stands in for the split's own");
    Clear(@[ blind ], @[]);

    DPAttributes159 *loose = [DPAttributes159 new];
    _TtC5TabUI7TabView *looseBlind = NewRowText(nil);
    _TtC5TabUI14TabContentView *l1 = NewPaneWith(looseBlind, loose, nil), *l2 = NewPaneWith(looseBlind, loose, nil);
    Show(window, @[ looseBlind ], @[ l1, l2 ], @[]);
    CHECK(Verify(YES) == nil, "an unpinned split's tab ID doesn't matter");
    Clear(@[ looseBlind ], @[]);

    _TtC5TabUI15TabDockItemView *blindTile = NewTileText(nil, 2);
    Show(window, @[], @[], @[ blindTile ]);
    CHECK([Verify(YES) isEqualToString:@"can't read a favorite split's tab ID"], "a favorite split with no readable item ID fails verify");
    CHECK(Verify(NO) == nil, "a favorite split with no readable item ID passes while off");
    Clear(@[], @[ blindTile ]);

    _TtC5TabUI15TabDockItemView *folder = NewTileText(DPTileText(@"group", DPUUIDText(0x2B)), 3);
    _TtC5TabUI15TabDockItemView *single = NewTileText(nil, 1);
    Show(window, @[], @[], @[ folder, single ]);
    CHECK(Verify(YES) == nil, "folders and single favorites need no readable item ID");
    Clear(@[], @[ folder, single ]);

    _TtC5TabUI15TabDockItemView *dictTile = NewDictTile(DPTileText(@"tab", DPUUIDText(0x2C)), 2);
    Show(window, @[], @[], @[ dictTile ]);
    CHECK(Verify(YES) == nil, "a favorite split with Dictionary controllers verifies");
    Clear(@[], @[ dictTile ]);
}

static void TestDictionaryTiles(NSWindow *window, _TtC6Window24PlatformWindowController *controller) {
    _TtC5TabUI15TabDockItemView *split = NewDictTile(DPTileText(@"tab", [DPUUIDText(0x40) lowercaseString]), 2);
    _TtC5TabUI15TabDockItemView *single = NewDictTile(DPTileText(@"tab", DPUUIDText(0x41)), 1);
    _TtC5TabUI15TabDockItemView *empty = NewDictTile(DPTileText(@"tab", DPUUIDText(0x42)), 0);
    _TtC5TabUI15TabDockItemView *folder = NewDictTile(DPTileText(@"group", DPUUIDText(0x43)), 3);
    Show(window, @[], @[], @[ split, single, empty, folder ]);
    activeTabID = DPUUIDText(0x40);
    CHECK(Press(controller) == 1 && split->closes == 1, "a favorite split tile with Dictionary controllers unloads, whatever the UUID's case");
    activeTabID = DPUUIDText(0x41);
    CHECK(Press(controller) == 0, "a single favorite tile with Dictionary controllers keeps ⌘W");
    activeTabID = DPUUIDText(0x42);
    CHECK(Press(controller) == 0, "a favorite tile with no controllers keeps ⌘W");
    activeTabID = DPUUIDText(0x43);
    CHECK(Press(controller) == 0, "a folder tile with Dictionary controllers keeps ⌘W");
    Clear(@[], @[ split, single, empty, folder ]);
}

static void TestSelectedSplit(NSWindow *window, _TtC6Window24PlatformWindowController *controller) {
    activeTabID = nil;
    _TtC5TabUI7TabView *rowA = NewRow(0x20), *rowB = NewRow(0x30), *single = NewRow(0x38);
    _TtC5TabUI14TabContentView *a1 = NewPane(rowA, YES, 0x21), *a2 = NewPane(rowA, YES, 0x22);
    _TtC5TabUI14TabContentView *b1 = NewPane160(rowB, YES, 0x31), *b2 = NewPane160(rowB, YES, 0x32);
    _TtC5TabUI14TabContentView *s1 = NewPane(single, NO, 0x39);

    Show(window, @[ rowA, single ], @[ a1, a2, s1 ], @[]);
    single.viewModel.selectionStyle = @"primary";
    CHECK(Press(controller) == 0 && rowA->closes == 0, "a selected unpinned tab keeps ⌘W beside one pinned split");
    single.viewModel.selectionStyle = @"none";
    CHECK(Press(controller) == 1 && rowA->closes == 1, "an unselected unpinned tab leaves the one pinned split to ⌘W");
    rowA->closes = 0;
    Clear(@[ rowA, single ], @[]);

    Show(window, @[ rowA, rowB, single ], @[ a1, a2, b1, b2, s1 ], @[]);
    CHECK(Press(controller) == 0, "two pinned splits keep ⌘W when none is selected");
    rowB.viewModel.selectionStyle = @"primary";
    CHECK(Press(controller) == 1 && rowB->closes == 1 && rowA->closes == 0, "the selected one of two pinned splits unloads");
    rowA.viewModel.selectionStyle = @"primary";
    CHECK(Press(controller) == 0, "two selected pinned splits keep ⌘W");
    rowA.viewModel.selectionStyle = @"above";
    CHECK(Press(controller) == 1 && rowB->closes == 2 && rowA->closes == 0, "above and below only sit beside the selection");
    rowB.viewModel.selectionStyle = nil;
    rowA.viewModel.selectionStyle = nil;
    Clear(@[ rowA, rowB, single ], @[]);

    _TtC5TabUI15TabDockItemView *tile = NewTile(0xB4, 2), *singleTile = NewTile(0xC4, 1);
    _TtC5TabUI15TabDockItemView *folder = NewTileText(DPTileText(@"group", DPUUIDText(0xD4)), 3);
    Show(window, @[ rowA ], @[ a1, a2 ], @[ tile, singleTile, folder ]);
    CHECK(Press(controller) == 0, "a pinned split and a favorite split keep ⌘W when none is selected");
    tile.viewModel.selectionStyle = @"primary";
    CHECK(Press(controller) == 1 && tile->closes == 1 && rowA->closes == 0, "a selected favorite split unloads beside a pinned one");
    tile.viewModel.selectionStyle = nil;
    singleTile.viewModel.selectionStyle = @"primary";
    CHECK(Press(controller) == 0, "a selected single favorite keeps ⌘W");
    singleTile.viewModel.selectionStyle = nil;
    folder.viewModel.selectionStyle = @"primary";
    CHECK(Press(controller) == 0, "a selected folder keeps ⌘W");
    Clear(@[ rowA ], @[ tile, singleTile, folder ]);

    _TtC5TabUI7TabView *viaModel = NewRowText(nil);
    _TtC5TabUI14TabContentView *v1 = NewPaneWith(viaModel, ((_TtC5TabUI14TabContentView *)a1)->attributes, nil);
    _TtC5TabUI14TabContentView *v2 = NewPaneWith(viaModel, ((_TtC5TabUI14TabContentView *)a2)->attributes, nil);
    viaModel.viewModel.tabIDText = DPUUIDText(0x50);
    Show(window, @[ viaModel, rowA ], @[ v1, v2, a1, a2 ], @[]);
    activeTabID = DPUUIDText(0x50);
    CHECK(Press(controller) == 1 && viaModel->closes == 1 && rowA->closes == 0, "the view model's tab ID finds the split");
    Clear(@[ viaModel, rowA ], @[]);
}

static void TestCloseItemAndOverlays(NSWindow *window, _TtC6Window24PlatformWindowController *controller) {
    _TtC5TabUI7TabView *row = NewRow(0x01);
    _TtC5TabUI14TabContentView *a = NewPane(row, YES, 0x10), *b = NewPane(row, YES, 0x30);
    Show(window, @[ row ], @[ a, b ], @[]);
    activeTabID = DPUUIDText(0x10);

    row->closeTitle = @"Закрыть";
    row->closeKey = @"w";
    row->closeMask = NSEventModifierFlagCommand;
    CHECK(Press(controller) == 1 && row->closes == 1, "a localized Close bound to ⌘W unloads the split");
    row->closeMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    CHECK(Press(controller) == 0, "an item bound to ⇧⌘W is not Close");
    row->closeKey = nil;
    CHECK(Press(controller) == 0, "a localized Close without a key keeps ⌘W");
    row->closeTitle = nil;
    CHECK(Press(controller) == 1 && row->closes == 2, "an English Close needs no key");

    for (Class host in @[ _TtC15TabPresentation12PeekHostView.class, _TtC15TabPresentation21WorkspacePeekHostView.class ]) {
        NSString *name = NSStringFromClass(host);
        NSView *peek = [[host alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        [window.contentView addSubview:peek];
        CHECK(Press(controller) == 0, [[name stringByAppendingString:@" keeps ⌘W"] UTF8String]);
        peek.hidden = YES;
        CHECK(Press(controller) == 1, [[name stringByAppendingString:@" hidden gives ⌘W back"] UTF8String]);
        peek.hidden = NO;
        NSView *wrapper = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        [peek removeFromSuperview];
        [wrapper addSubview:peek];
        [window.contentView addSubview:wrapper];
        CHECK(Press(controller) == 0, [[name stringByAppendingString:@" in a shown view keeps ⌘W"] UTF8String]);
        wrapper.hidden = YES;
        CHECK(Press(controller) == 1, [[name stringByAppendingString:@" under a hidden view gives ⌘W back"] UTF8String]);
        [wrapper removeFromSuperview];
    }
    Clear(@[ row ], @[]);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        // Registered before the first lookup, as in Dia: a class that isn't there is only looked for again when a library loads.
        Class card = objc_allocateClassPair(NSView.class, "DPPeekCard", 0);
        objc_registerClassPair(card);
        Class overlay = objc_allocateClassPair(NSView.class, "DPCommandBarOverlay", 0);
        objc_registerClassPair(overlay);
        DPInstallPinnedSplitClose();

        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        window.releasedWhenClosed = NO;
        _TtC6Window24PlatformWindowController *controller = [_TtC6Window24PlatformWindowController new];
        controller.window = window;

        _TtC5TabUI7TabView *pinnedSplit = NewRow(0x01);
        _TtC5TabUI14TabContentView *paneA = NewPane(pinnedSplit, YES, 0x10);
        _TtC5TabUI14TabContentView *paneB = NewPane(pinnedSplit, YES, 0x30);
        _TtC5TabUI7TabView *pinnedSingle = NewRow(0x02);
        _TtC5TabUI14TabContentView *paneC = NewPane(pinnedSingle, YES, 0x50);
        _TtC5TabUI7TabView *looseSplit = NewRow(0x03);
        _TtC5TabUI14TabContentView *paneD = NewPane(looseSplit, NO, 0x70);
        _TtC5TabUI14TabContentView *paneE = NewPane(looseSplit, NO, 0x90);
        [window.contentView addSubview:pinnedSplit];
        [window.contentView addSubview:pinnedSingle];
        [window.contentView addSubview:looseSplit];

        _TtC5TabUI15TabDockItemView *splitTile = NewTile(0xB0, 2);
        _TtC5TabUI15TabDockItemView *singleTile = NewTile(0xD0, 1);
        [window.contentView addSubview:splitTile];
        [window.contentView addSubview:singleTile];

        visibleTabs = @[ pinnedSplit, pinnedSingle, looseSplit ];
        visibleContents = @[ paneA, paneB, paneC, paneD, paneE ];
        visibleTiles = @[ splitTile, singleTile ];
        activeTabID = DPUUIDText(0x10);

        DPHookClass(NSApp.class, @selector(keyWindow), (IMP)DPApp_keyWindow);
        gKeyWindow = window;

        [controller closeFocusedContent:nil];
        CHECK(controller->originalCalls == 1 && closeClicks == 0, "off tweak leaves ⌘W alone");

        DPPinnedSplitClose.on = YES;
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 1 && controller->originalCalls == 1, "pinned split row unloads in place");

        activeTabID = DPUUIDText(0x50);
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 1 && controller->originalCalls == 2, "pinned single tab keeps ⌘W");

        activeTabID = DPUUIDText(0x70);
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 1 && controller->originalCalls == 3, "unpinned split keeps ⌘W");

        activeTabID = DPUUIDText(0xB0);
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 2 && controller->originalCalls == 3, "favorite split tile unloads in place");

        activeTabID = DPUUIDText(0xD0);
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 2 && controller->originalCalls == 4, "favorite single tile keeps ⌘W");

        _TtC5TabUI15TabDockItemView *groupTile = NewTileText(DPTileText(@"group", DPUUIDText(0xB0)), 3);
        [window.contentView addSubview:groupTile];
        visibleTiles = @[ groupTile ];
        activeTabID = DPUUIDText(0xB0);
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 2 && controller->originalCalls == 5, "a folder tile keeps ⌘W");
        [groupTile removeFromSuperview];
        visibleTiles = @[ splitTile, singleTile ];

        visibleTiles = @[];
        activeTabID = nil;
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 3 && controller->originalCalls == 5, "one pinned split unloads without an active tab");
        activeTabID = DPUUIDText(0x10);

        _TtC5TabUI7TabView *secondSplit = NewRow(0x04);
        _TtC5TabUI14TabContentView *paneH = NewPane(secondSplit, YES, 0xE0);
        _TtC5TabUI14TabContentView *paneI = NewPane(secondSplit, YES, 0xF0);
        [window.contentView addSubview:secondSplit];
        visibleTabs = @[ pinnedSplit, secondSplit, pinnedSingle, looseSplit ];
        visibleContents = @[ paneA, paneB, paneH, paneI, paneC, paneD, paneE ];
        activeTabID = nil;
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 3 && controller->originalCalls == 6, "two pinned splits keep ⌘W without an active tab");
        [secondSplit removeFromSuperview];
        visibleTabs = @[ pinnedSplit, pinnedSingle, looseSplit ];
        visibleContents = @[ paneA, paneB, paneC, paneD, paneE ];
        visibleTiles = @[ splitTile, singleTile ];

        activeTabID = DPUUIDText(0x01);
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 4 && controller->originalCalls == 6, "the split's own tab ID finds it");
        activeTabID = DPUUIDText(0x10);

        activeTabID = DPUUIDText(0x50);
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 4 && controller->originalCalls == 7, "a pinned split behind another tab keeps ⌘W");
        activeTabID = DPUUIDText(0x10);

        NSView *peek = [[card alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        [window.contentView addSubview:peek];
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 4 && controller->originalCalls == 8, "an open Peek card keeps ⌘W");
        [peek removeFromSuperview];

        NSWindow *sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                      styleMask:NSWindowStyleMaskTitled
                                                        backing:NSBackingStoreBuffered
                                                          defer:NO];
        sheet.releasedWhenClosed = NO;
        [window beginSheet:sheet completionHandler:nil];
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 4 && controller->originalCalls == 9, "an attached sheet keeps ⌘W");
        [window endSheet:sheet];
        [sheet close];

        NSView *bar = [[overlay alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
        [window.contentView addSubview:bar];
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 4 && controller->originalCalls == 10, "a Command Bar overlay keeps ⌘W");
        [bar removeFromSuperview];

        NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                                      styleMask:NSWindowStyleMaskTitled
                                                        backing:NSBackingStoreBuffered
                                                          defer:NO];
        other.releasedWhenClosed = NO;
        gKeyWindow = other;
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 4 && controller->originalCalls == 11, "a key window elsewhere keeps ⌘W");
        gKeyWindow = window;
        [other close];

        [pinnedSplit removeFromSuperview];
        _TtC5TabUI7TabView *bareSplit = NewRow(0x05);
        bareSplit->noClose = YES;
        _TtC5TabUI14TabContentView *paneF = NewPane(bareSplit, YES, 0x10);
        _TtC5TabUI14TabContentView *paneG = NewPane(bareSplit, YES, 0x30);
        [window.contentView addSubview:bareSplit];
        visibleTabs = @[ bareSplit, pinnedSingle, looseSplit ];
        visibleContents = @[ paneF, paneG, paneC, paneD, paneE ];
        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 4 && controller->originalCalls == 12, "a split with no Close item keeps ⌘W");
        [bareSplit removeFromSuperview];
        [window.contentView addSubview:pinnedSplit];
        visibleTabs = @[ pinnedSplit, pinnedSingle, looseSplit ];
        visibleContents = @[ paneA, paneB, paneC, paneD, paneE ];

        NSImageView *iconA = [NSImageView new];
        paneA->$__lazy_storage_$_standardIconView = iconA;
        NSImageView *iconD = [NSImageView new];
        paneD->$__lazy_storage_$_standardIconView = iconD;
        NSImage *favicon = [NSImage imageWithSize:NSMakeSize(16, 16) flipped:NO drawingHandler:^BOOL(NSRect rect) { return YES; }];
        iconD.image = favicon;
        [paneA layout];
        [paneB layout];
        [paneC layout];
        [paneD layout];
        CHECK(iconA.image != nil, "a pinned split pane gets a split icon");
        CHECK(iconD.image == favicon, "an unpinned split pane keeps its favicon");
        CHECK(DPVerifyPinnedSplitClose(&DPPinnedSplitClose) == nil, "verifies while on");

        iconA.hidden = YES;
        [paneA layout];
        CHECK(!iconA.hidden, "a hidden pinned split icon slot is shown");
        DPPinnedSplitClose.on = NO;
        DPApplyPinnedSplitClose(&DPPinnedSplitClose);
        CHECK(iconA.hidden, "turning off restores the hidden icon slot");
        DPPinnedSplitClose.on = YES;
        iconA.hidden = NO;
        [paneA layout];

        iconA.image = favicon;
        [paneA layout];
        CHECK(iconA.image == favicon, "Dia's own icon is left alone");

        iconA.image = nil;
        [paneA layout];
        CHECK(iconA.image != nil, "the split icon comes back on the next layout");
        DPPinnedSplitClose.on = NO;
        DPApplyPinnedSplitClose(&DPPinnedSplitClose);
        [paneA layout];
        [paneB layout];
        CHECK(iconA.image == nil, "turning off clears the split icon");
        CHECK(iconD.image == favicon, "turning off leaves a favicon alone");
        CHECK(DPVerifyPinnedSplitClose(&DPPinnedSplitClose) == nil, "verifies after off");

        [controller closeFocusedContent:nil];
        CHECK(closeClicks == 4 && controller->originalCalls == 13, "hooks stay inert after off");

        // Dia 1.58 keeps the icon in an icon container; 1.59 keeps it in an icon view.
        DPPinnedSplitClose.on = YES;
        NSImageView *containerIcon = [NSImageView new];
        NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 16, 16)];
        [container addSubview:containerIcon];
        paneB->$__lazy_storage_$_standardIconView = nil;
        paneB->$__lazy_storage_$_iconContainerView = (NSImageView *)container;
        [paneB layout];
        CHECK(containerIcon.image != nil, "1.58 icon container gets the split icon");
        DPPinnedSplitClose.on = NO;
        DPApplyPinnedSplitClose(&DPPinnedSplitClose);
        CHECK(containerIcon.image == nil, "1.58 icon container restores");
        NSImageView *directIcon = [NSImageView new];
        paneB->$__lazy_storage_$_iconContainerView = nil;
        paneB->$__lazy_storage_$_iconView = directIcon;
        DPPinnedSplitClose.on = YES;
        [paneB layout];
        CHECK(directIcon.image != nil, "1.59 icon view gets the split icon");
        DPPinnedSplitClose.on = NO;
        DPApplyPinnedSplitClose(&DPPinnedSplitClose);
        CHECK(directIcon.image == nil, "1.59 icon view restores");

        paneB->$__lazy_storage_$_iconView = nil;
        DPPinnedSplitClose.on = YES;
        [paneB layout];
        CHECK(DPVerifyPinnedSplitClose(&DPPinnedSplitClose) == nil, "a pane with no icon view verifies");

        NSArray<NSView *> *baselineTabs = visibleTabs, *baselineContents = visibleContents, *baselineTiles = visibleTiles;
        TestDia160(window, controller);
        TestDia162(window, controller);
        TestVerifyFailures(window);
        TestDictionaryTiles(window, controller);
        TestSelectedSplit(window, controller);
        TestCloseItemAndOverlays(window, controller);
        visibleTabs = baselineTabs;
        visibleContents = baselineContents;
        visibleTiles = baselineTiles;
        activeTabID = DPUUIDText(0x10);

        CHECK(objc_getClass(DPDiaWindowController) != Nil, "1.58/1.59 window controller");
        CHECK(objc_getClass(DPDiaTabView) != Nil && objc_getClass(DPDiaTabContentView) != Nil, "1.58/1.59 tab views");
        CHECK(objc_getClass(DPDiaPinnedTab) != Nil, "1.58/1.59 pinned tile");
        CHECK(DPIsHooked(objc_getClass(DPDiaWindowController), @selector(closeFocusedContent:), (IMP)DPWindowController_closeFocusedContent),
              "⌘W reaches the tweak");
        CHECK(DPIsHooked(objc_getClass(DPDiaTabContentView), @selector(layout), (IMP)DPContent_layout),
              "tab content layout reaches the tweak");

        [window close];
    }
    if (failures) return 1;
    puts("PASS: pinned-split-close");
    return 0;
}
