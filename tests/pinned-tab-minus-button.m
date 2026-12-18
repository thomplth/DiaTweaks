#define DPFindViews DPRealFindViews
#import "StdPatch/Views.m"
#undef DPFindViews
#import "StdPatch/Hook.m"

static NSArray<NSView *> *visibleContents;

NSArray<NSView *> *DPFindViews(const char *name) {
    if (strcmp(name, DPDiaTabContentView) == 0) return visibleContents ?: @[];
    return @[];
}

DPPatch DPPinnedTabCloseButton = { .key = @"pinnedTabCloseButton" };

#import "Patches/PinnedTabCloseButton/PinnedTabMinusButton.m"

@interface _TtC5ARCUI15HoverableButton : NSButton
@end
@implementation _TtC5ARCUI15HoverableButton
@end

@interface _TtC5TabUI33TabWebContentAttributesController : NSObject {
@public
    BOOL isPinned;
    id active;
}
@end
@implementation _TtC5TabUI33TabWebContentAttributesController
@end

@interface DPTestTabController : NSObject {
@public
    uint8_t requestedCloseButtonStyle;
}
@end
@implementation DPTestTabController
@end

@interface DPTestContentController : NSObject {
@public
    id attributesController;
}
@end
@implementation DPTestContentController
@end

@interface DPTestCoalescedController : NSObject {
@public
    NSDictionary *paneControllers;
    uint8_t closeButtonStyle;
    BOOL closeKeepingTabButtonDeletesTab;
}
@end
@implementation DPTestCoalescedController
- (id)safeSwiftValueForKey:(NSString *)key {
    return [key isEqualToString:@"paneControllers"] ? paneControllers : nil;
}
@end

@interface _TtC5TabUI7TabView : NSView {
@public
    id controller;
    NSArray *contentViews;
}
@end
@implementation _TtC5TabUI7TabView
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([@[ @"viewModel", @"stateSubject", @"currentValue" ] containsObject:key]) return self;
    if ([key isEqualToString:@"selectionStyle"]) return @"selected";
    return [key isEqualToString:@"contentViews"] ? contentViews : nil;
}
@end

@interface _TtC5TabUI14TabContentView : NSView {
@public
    id contentController;
    NSButton *$__lazy_storage_$_closeButton;
    uint8_t clickedStyle;
    int clickCalls;
}
- (void)closeButtonClicked;
@end
@implementation _TtC5TabUI14TabContentView
- (void)closeButtonClicked {
    clickCalls++;
    _TtC5TabUI7TabView *tab = (_TtC5TabUI7TabView *)DPEnclosingTab(self);
    DPTestTabController *ctrl = tab ? tab->controller : nil;
    clickedStyle = ctrl ? ctrl->requestedCloseButtonStyle : 255;
}
@end

id DPViewModelDelegate(NSView *view) {
    if ([view isKindOfClass:_TtC5TabUI7TabView.class]) return ((_TtC5TabUI7TabView *)view)->controller;
    if ([view isKindOfClass:_TtC5TabUI14TabContentView.class]) return ((_TtC5TabUI14TabContentView *)view)->contentController;
    return nil;
}

NSView *DPEnclosingTab(NSView *view) {
    while (view && !DPIsKind(view, DPDiaTabView)) view = view.superview;
    return view;
}

void DPRelayoutTabContents(void) {
    for (NSView *content in DPFindViews(DPDiaTabContentView)) content.needsLayout = YES;
}

BOOL DPIsSinglePaneContent(NSView *tab, NSView *content) {
    id ctrl = DPViewModelDelegate(content);
    if (DPIvar(ctrl, "paneControllers")) {
        id panes = DPSwiftValue(ctrl, @"paneControllers");
        return [panes isKindOfClass:NSDictionary.class] && [panes count] == 1;
    }
    return [DPSwiftValue(tab, @"contentViews") count] == 1;
}

id DPAttributes(NSView *content) {
    id ctrl = DPViewModelDelegate(content);
    if (DPIvar(ctrl, "paneControllers")) {
        NSDictionary *panes = DPSwiftValue(ctrl, @"paneControllers");
        ctrl = panes.count == 1 ? panes.allValues.firstObject : nil;
    }
    return [ctrl isKindOfClass:DPTestContentController.class] ? ((DPTestContentController *)ctrl)->attributesController : nil;
}

BOOL DPIsOpenPinned(NSView *content) {
    _TtC5TabUI33TabWebContentAttributesController *attrs = DPAttributes(content);
    return attrs && attrs->isPinned && attrs->active != nil;
}

static BOOL DPKeeping;

BOOL DPClickWithCloseStyle(NSView *content, uint8_t closeStyle, void (^click)(void)) {
    if (DPKeeping) return click(), YES;
    DPTestTabController *ctrl = DPViewModelDelegate(DPEnclosingTab(content));
    if (!ctrl) return NO;
    uint8_t dia = ctrl->requestedCloseButtonStyle;
    ctrl->requestedCloseButtonStyle = closeStyle;
    DPKeeping = YES;
    click();
    DPKeeping = NO;
    ctrl->requestedCloseButtonStyle = dia;
    return YES;
}

BOOL DPClickKeepingTab(NSView *content, void (^click)(void)) {
    return DPClickWithCloseStyle(content, 1, click);
}

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        DPInstallPinnedTabMinusButton();

        NSImage *diaXmark = [NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Close"];
        NSImage *diaRemove = [NSImage imageWithSystemSymbolName:@"minus" accessibilityDescription:@"remove"];
        NSImage *otherIcon = [NSImage imageWithSystemSymbolName:@"speaker.wave.2" accessibilityDescription:@"Audio"];

        DPTestTabController *tabCtrl = [DPTestTabController new];
        tabCtrl->requestedCloseButtonStyle = 0;

        _TtC5TabUI33TabWebContentAttributesController *attrs = [_TtC5TabUI33TabWebContentAttributesController new];
        attrs->isPinned = YES;
        attrs->active = @YES;

        DPTestContentController *contentCtrl = [DPTestContentController new];
        contentCtrl->attributesController = attrs;

        _TtC5TabUI7TabView *tab = [[_TtC5TabUI7TabView alloc] initWithFrame:NSMakeRect(0, 0, 200, 32)];
        tab->controller = tabCtrl;

        _TtC5TabUI14TabContentView *content = [[_TtC5TabUI14TabContentView alloc] initWithFrame:tab.bounds];
        content->contentController = contentCtrl;
        _TtC5ARCUI15HoverableButton *closeButton = [[_TtC5ARCUI15HoverableButton alloc] initWithFrame:NSMakeRect(170, 6, 20, 20)];
        closeButton.image = diaXmark;
        content->$__lazy_storage_$_closeButton = closeButton;
        [content addSubview:closeButton];

        // Another HoverableButton in the same content view must never be rewritten.
        _TtC5ARCUI15HoverableButton *audioButton = [[_TtC5ARCUI15HoverableButton alloc] initWithFrame:NSMakeRect(140, 6, 20, 20)];
        audioButton.image = otherIcon;
        [content addSubview:audioButton];

        tab->contentViews = @[content];
        [tab addSubview:content];
        [tab layoutSubtreeIfNeeded];
        visibleContents = @[content];

        // While OFF: layout and setImage: leave Dia's icon untouched.
        CHECK(closeButton.image == diaXmark, "OFF leaves closeButton.image untouched");
        CHECK(DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton) == nil, "OFF verifies cleanly");

        // Turn ON: layout replaces X with minus.
        DPPinnedTabCloseButton.on = YES;
        DPPinnedTabMinusButton.on = YES;
        DPApplyPinnedTabMinusButton(&DPPinnedTabMinusButton);
        [content layoutSubtreeIfNeeded];
        CHECK(closeButton.image == DPMinus, "ON layout sets minus image on open pinned tab");
        CHECK(DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton) == nil, "ON verifies cleanly after layout");

        // Dia 1.62 Combine state sink calls setImage: directly without marking needsLayout.
        closeButton.image = diaXmark;
        CHECK(!content.needsLayout, "setImage: does not rely on layout");
        CHECK(closeButton.image == DPMinus, "setImage: keeps minus image on open pinned tab");
        CHECK(DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton) == nil, "ON verifies cleanly after Dia setImage:");

        // Clicking after Dia's setImage: still closes keeping the pinned tab (style 1).
        [content closeButtonClicked];
        CHECK(content->clickCalls == 1 && content->clickedStyle == 1 && tabCtrl->requestedCloseButtonStyle == 0,
              "click after setImage: keeps pinned tab and restores controller style");

        // Other HoverableButtons are untouched.
        audioButton.image = diaXmark;
        CHECK(audioButton.image == diaXmark, "non-close HoverableButton is untouched");

        // Closed pinned tab with Dia's remove icon switches to DPClose on setImage: without layout.
        attrs->active = nil;
        tabCtrl->requestedCloseButtonStyle = 1;
        closeButton.image = diaRemove;
        CHECK(closeButton.image == DPClose, "closed pinned tab switches to DPClose on setImage:");
        [content closeButtonClicked];
        CHECK(content->clickCalls == 2 && content->clickedStyle == 0 && tabCtrl->requestedCloseButtonStyle == 1,
              "click on closed pinned tab uses close style 0");

        // Turning OFF restores Dia's latest image and verifies cleanly.
        attrs->active = @YES;
        tabCtrl->requestedCloseButtonStyle = 0;
        closeButton.image = diaXmark;
        CHECK(closeButton.image == DPMinus, "re-opened pinned tab shows minus again");

        DPPinnedTabMinusButton.on = NO;
        DPApplyPinnedTabMinusButton(&DPPinnedTabMinusButton);
        [content layoutSubtreeIfNeeded];
        CHECK(closeButton.image == diaXmark, "OFF restores Dia's image");
        CHECK(DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton) == nil, "OFF verifies cleanly");

        // Dia 1.62: CoalescedTabContentController wraps per-pane TabContentControllers in paneControllers.
        DPTestCoalescedController *coalesced = [DPTestCoalescedController new];
        coalesced->paneControllers = @{ @"pane1": contentCtrl };
        coalesced->closeButtonStyle = 0;
        coalesced->closeKeepingTabButtonDeletesTab = YES;
        tab->contentViews = @[];
        content->contentController = coalesced;
        DPPinnedTabMinusButton.on = YES;
        DPApplyPinnedTabMinusButton(&DPPinnedTabMinusButton);
        [content layoutSubtreeIfNeeded];
        CHECK(closeButton.image == DPMinus, "1.62 coalesced single-pane open pinned tab shows minus");
        CHECK(DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton) == nil, "1.62 coalesced verifies cleanly while ON");

        // Multi-pane coalesced split tab does not get minus button.
        coalesced->paneControllers = @{ @"pane1": contentCtrl, @"pane2": contentCtrl };
        closeButton.image = diaXmark;
        [content layout];
        CHECK(closeButton.image == diaXmark, "1.62 coalesced split tab keeps Dia's image");
        CHECK(DPVerifyPinnedTabMinusButton(&DPPinnedTabMinusButton) == nil, "1.62 coalesced split verifies cleanly");
    }
    if (failures) return 1;
    puts("PASS: pinned-tab-minus-button");
    return 0;
}
