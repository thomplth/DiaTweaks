#define DPFindViews DPRealFindViews
#import "StdPatch/Views.m"
#undef DPFindViews
#import "StdPatch/Hook.m"

static NSArray<NSView *> *visibleTabs;
static NSArray<NSView *> *visibleContents;

NSArray<NSView *> *DPFindViews(const char *name) {
    if (strcmp(name, DPDiaTabView) == 0) return visibleTabs ?: @[];
    if (strcmp(name, DPDiaTabContentView) == 0) return visibleContents ?: @[];
    return @[];
}

#import "Patches/PinnedTabCloseButton/PinnedTabCloseButton.m"
#import "Patches/PinnedTabCloseButton/CloseStyle.m"

void DPInstallFolderButtons(void) {}
void DPSyncFolderButtons(void) {}
NSString *DPVerifyFolderButtons(BOOL on) { return nil; }

@interface _TtC5TabUI33TabWebContentAttributesController : NSObject
@end
@implementation _TtC5TabUI33TabWebContentAttributesController
@end

// Dia 1.58 and 1.59 keep the flag as isInFavoritesOrPinnedContainer, 1.60 as isPinned.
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

@interface _TtC5TabUI7TabView : NSView {
@public
    id controller;
    int layoutCalls;
}
@end
@implementation _TtC5TabUI7TabView
- (void)layout {
    [super layout];
    layoutCalls++;
}
@end

@interface DPFakeStateSubject : NSObject {
@public
    BOOL isTabHovered;
    BOOL isTabSelected;
    uint8_t closeButtonDisplayMode;
}
@end
@implementation DPFakeStateSubject
@end

@interface DPFakeContentViewModel : NSObject {
@public
    id stateSubject;
}
@end
@implementation DPFakeContentViewModel
@end

@interface _TtC5TabUI14TabContentView : NSView {
@public
    id attributes;
    id viewModel;
}
@end
@implementation _TtC5TabUI14TabContentView
@end

@interface _TtC5ARCUI16ViewHoverTracker : NSObject {
@public
    __weak NSView *view;
    int enterCalls;
    int exitCalls;
}
- (void)mouseEntered:(NSEvent *)event;
- (void)mouseExited:(NSEvent *)event;
@end
@implementation _TtC5ARCUI16ViewHoverTracker
- (void)mouseEntered:(NSEvent *)event { enterCalls++; }
- (void)mouseExited:(NSEvent *)event { exitCalls++; }
@end

@interface DPController158 : NSObject {
@public
    BOOL suppressesCloseButton;
    uint8_t requestedCloseButtonStyle;
}
@end
@implementation DPController158
@end

@interface DPController159 : NSObject {
@public
    uint8_t requestedCloseButtonStyle;
}
@end
@implementation DPController159
@end

@interface DPControllerUnknown : NSObject
@end
@implementation DPControllerUnknown
@end

id DPViewModelDelegate(NSView *view) {
    return [view isKindOfClass:_TtC5TabUI7TabView.class] ? ((_TtC5TabUI7TabView *)view)->controller : nil;
}

NSView *DPEnclosingTab(NSView *view) {
    while (view && !DPIsKind(view, DPDiaTabView)) view = view.superview;
    return view;
}

void DPRelayoutTabContents(void) {
    for (NSView *content in DPFindViews(DPDiaTabContentView)) content.needsLayout = YES;
}

id DPAttributes(NSView *content) {
    return [content isKindOfClass:_TtC5TabUI14TabContentView.class] ? ((_TtC5TabUI14TabContentView *)content)->attributes : nil;
}

static _TtC5TabUI7TabView *NewTabWith(id controller, id attrs, _TtC5TabUI14TabContentView **outContent) {
    _TtC5TabUI7TabView *tab = [[_TtC5TabUI7TabView alloc] initWithFrame:NSMakeRect(0, 0, 200, 32)];
    tab->controller = controller;
    _TtC5TabUI14TabContentView *content = [[_TtC5TabUI14TabContentView alloc] initWithFrame:tab.bounds];
    content->attributes = attrs;
    [tab addSubview:content];
    [tab layoutSubtreeIfNeeded];
    tab->layoutCalls = 0;
    if (outContent) *outContent = content;
    return tab;
}

static _TtC5TabUI7TabView *NewTab(id controller, BOOL pinned, _TtC5TabUI14TabContentView **outContent, DPAttributes159 **outAttrs) {
    DPAttributes159 *attrs = [DPAttributes159 new];
    attrs->isInFavoritesOrPinnedContainer = pinned;
    if (outAttrs) *outAttrs = attrs;
    return NewTabWith(controller, attrs, outContent);
}

static _TtC5TabUI7TabView *NewTab160(id controller, BOOL pinned, _TtC5TabUI14TabContentView **outContent, DPAttributes160 **outAttrs) {
    DPAttributes160 *attrs = [DPAttributes160 new];
    attrs->isPinned = pinned;
    if (outAttrs) *outAttrs = attrs;
    return NewTabWith(controller, attrs, outContent);
}

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

struct DPFakeSwiftMeta {
    char names[64];
    struct DPSwiftStructDescriptor desc;
    struct DPSwiftFieldDescriptor fd;
    struct DPSwiftFieldRecord recs[3];
    uintptr_t metaWords[4];
};

static const void *InitFakeSwiftMeta(struct DPFakeSwiftMeta *m, uint32_t hovOff, uint32_t selOff, uint32_t modeOff) {
    memset(m, 0, sizeof(*m));
    memcpy(m->names, "isTabHovered\0isTabSelected\0closeButtonDisplayMode\0", 50);
    m->desc.fields = (int32_t)((intptr_t)&m->fd - (intptr_t)&m->desc.fields);
    m->desc.numFields = 3;
    m->desc.fieldOffsetVectorOffset = 2;
    m->fd.recordSize = sizeof(struct DPSwiftFieldRecord);
    m->fd.numFields = 3;
    const size_t nameStarts[3] = {0, 13, 27};
    for (int i = 0; i < 3; i++)
        m->recs[i].fieldName = (int32_t)((intptr_t)(m->names + nameStarts[i]) - (intptr_t)&m->recs[i].fieldName);
    m->metaWords[0] = 0x200;
    m->metaWords[1] = (uintptr_t)&m->desc;
    uint32_t *offs = (uint32_t *)&m->metaWords[2];
    offs[0] = hovOff;
    offs[1] = selOff;
    offs[2] = modeOff;
    return m->metaWords;
}

static Class MakeCurrentValueSubjectClass(const char *name, const uintptr_t *extraWords, size_t extraCount) {
    Class cls = objc_allocateClassPair(NSObject.class, name, 23 * sizeof(uintptr_t));
    class_addIvar(cls, "currentValue", 64, 0, "[64C]");
    objc_registerClassPair(cls);
    uintptr_t *indexed = (uintptr_t *)object_getIndexedIvars((id)cls);
    for (size_t i = 0; i < extraCount && i + 3 < 23; i++) indexed[i + 3] = extraWords[i];
    return cls;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        DPInstallPinnedTabCloseButton();

        // Dia 1.58: TabController has suppressesCloseButton and requestedCloseButtonStyle.
        DPController158 *cPinned = [DPController158 new];
        cPinned->suppressesCloseButton = YES;
        cPinned->requestedCloseButtonStyle = 0;

        DPController158 *cUnpinnedLater = [DPController158 new];
        cUnpinnedLater->suppressesCloseButton = YES;
        cUnpinnedLater->requestedCloseButtonStyle = 0;

        DPController158 *cAlreadyAllowed = [DPController158 new];
        cAlreadyAllowed->suppressesCloseButton = NO;
        cAlreadyAllowed->requestedCloseButtonStyle = 1;

        _TtC5TabUI14TabContentView *contentPinned = nil, *contentUnpinned = nil, *contentAllowed = nil;
        DPAttributes159 *attrsUnpinned = nil;
        _TtC5TabUI7TabView *tPinned = NewTab(cPinned, YES, &contentPinned, NULL);
        _TtC5TabUI7TabView *tUnpinned = NewTab(cUnpinnedLater, YES, &contentUnpinned, &attrsUnpinned);
        _TtC5TabUI7TabView *tAllowed = NewTab(cAlreadyAllowed, YES, &contentAllowed, NULL);

        _TtC5ARCUI16ViewHoverTracker *tracker = [_TtC5ARCUI16ViewHoverTracker new];
        tracker->view = contentPinned;

        visibleTabs = @[tPinned, tUnpinned, tAllowed];
        visibleContents = @[contentPinned, contentUnpinned, contentAllowed];

        [tPinned layout];
        [tracker mouseEntered:nil];
        CHECK(tPinned->layoutCalls == 1 && tracker->enterCalls == 1, "original hooks run while off");
        CHECK(cPinned->suppressesCloseButton == YES && DPCleared.count == 0, "off tweak leaves suppressesCloseButton untouched");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.58 verifies while off");

        DPPinnedTabCloseButton.on = YES;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        [tPinned layoutSubtreeIfNeeded];
        [tUnpinned layoutSubtreeIfNeeded];
        [tAllowed layoutSubtreeIfNeeded];
        CHECK(!tPinned.needsLayout && !tUnpinned.needsLayout && !tAllowed.needsLayout, "1.58 tabs settled layout");
        CHECK(!cPinned->suppressesCloseButton && !cUnpinnedLater->suppressesCloseButton && !cAlreadyAllowed->suppressesCloseButton,
              "1.58 ON clears suppressesCloseButton on suppressed tabs");
        CHECK(DPCleared.count == 2 && [DPCleared containsObject:cPinned] && [DPCleared containsObject:cUnpinnedLater]
              && ![DPCleared containsObject:cAlreadyAllowed],
              "1.58 tracks only tabs this tweak changed");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.58 verifies while ON");

        cPinned->suppressesCloseButton = YES;
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) != nil, "1.58 verify catches suppressed pinned tab while ON");
        [tPinned layout];
        CHECK(!cPinned->suppressesCloseButton, "layout re-clears suppressesCloseButton while ON");
        cPinned->suppressesCloseButton = YES;
        [tracker mouseEntered:nil];
        CHECK(!cPinned->suppressesCloseButton, "mouseEntered re-clears suppressesCloseButton while ON");

        attrsUnpinned->isInFavoritesOrPinnedContainer = NO;
        DPPinnedTabCloseButton.on = NO;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        [tPinned layoutSubtreeIfNeeded];
        [tUnpinned layoutSubtreeIfNeeded];
        [tAllowed layoutSubtreeIfNeeded];
        CHECK(cPinned->suppressesCloseButton == YES, "1.58 OFF restores suppressesCloseButton on pinned tab");
        CHECK(cUnpinnedLater->suppressesCloseButton == NO, "1.58 OFF does not suppress tab unpinned while ON");
        CHECK(cAlreadyAllowed->suppressesCloseButton == NO, "1.58 OFF leaves pre-allowed tab unsuppressed");
        CHECK(DPCleared.count == 0, "1.58 OFF empties DPCleared");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.58 verifies after OFF");

        [tPinned layout];
        [tracker mouseEntered:nil];
        CHECK(cPinned->suppressesCloseButton == YES && DPCleared.count == 0, "hooks stay inert after turning OFF");

        // Dia 1.60: the pinned flag is isPinned, and an unpinned tab isn't given back its suppression.
        DPController158 *c160Pinned = [DPController158 new];
        c160Pinned->suppressesCloseButton = YES;
        DPController158 *c160Later = [DPController158 new];
        c160Later->suppressesCloseButton = YES;
        _TtC5TabUI14TabContentView *content160Pinned = nil, *content160Later = nil;
        DPAttributes160 *attrs160Later = nil;
        _TtC5TabUI7TabView *t160Pinned = NewTab160(c160Pinned, YES, &content160Pinned, NULL);
        _TtC5TabUI7TabView *t160Later = NewTab160(c160Later, YES, &content160Later, &attrs160Later);
        visibleTabs = @[t160Pinned, t160Later];
        visibleContents = @[content160Pinned, content160Later];

        DPPinnedTabCloseButton.on = YES;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        [t160Pinned layoutSubtreeIfNeeded];
        [t160Later layoutSubtreeIfNeeded];
        CHECK(!c160Pinned->suppressesCloseButton && !c160Later->suppressesCloseButton, "1.60 ON clears suppressesCloseButton on suppressed tabs");
        CHECK(DPCleared.count == 2, "1.60 tracks the tabs this tweak changed");
        attrs160Later->isPinned = NO;
        DPPinnedTabCloseButton.on = NO;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        CHECK(c160Pinned->suppressesCloseButton == YES, "1.60 OFF restores suppressesCloseButton on pinned tab");
        CHECK(c160Later->suppressesCloseButton == NO, "1.60 OFF does not suppress tab unpinned while ON");
        CHECK(DPCleared.count == 0, "1.60 OFF empties DPCleared");
        CHECK(!t160Pinned.needsLayout && DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.60 verifies after OFF");

        DPController159 *c160Style = [DPController159 new];
        c160Style->requestedCloseButtonStyle = 1;
        _TtC5TabUI14TabContentView *content160Style = nil;
        _TtC5TabUI7TabView *t160Style = NewTab160(c160Style, YES, &content160Style, NULL);
        visibleTabs = @[t160Style];
        visibleContents = @[content160Style];
        DPPinnedTabCloseButton.on = YES;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        [t160Style layoutSubtreeIfNeeded];
        CHECK(c160Style->requestedCloseButtonStyle == 1 && DPCleared.count == 0, "1.60 with requestedCloseButtonStyle safely no-ops");
        CHECK(!t160Style.needsLayout && DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.60 with requestedCloseButtonStyle verifies while ON");
        DPPinnedTabCloseButton.on = NO;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);

        // Dia 1.59: suppressesCloseButton removed, requestedCloseButtonStyle present.
        DPController159 *c159 = [DPController159 new];
        c159->requestedCloseButtonStyle = 1;
        _TtC5TabUI14TabContentView *content159 = nil;
        _TtC5TabUI7TabView *t159 = NewTab(c159, YES, &content159, NULL);
        _TtC5ARCUI16ViewHoverTracker *tracker159 = [_TtC5ARCUI16ViewHoverTracker new];
        tracker159->view = content159;

        visibleTabs = @[t159];
        visibleContents = @[content159];

        CHECK(!t159.needsLayout && DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.59 verifies while OFF");
        DPPinnedTabCloseButton.on = YES;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        [t159 layoutSubtreeIfNeeded];
        [t159 layout];
        [tracker159 mouseEntered:nil];
        CHECK(c159->requestedCloseButtonStyle == 1 && DPCleared.count == 0, "1.59 ON safely no-ops without mutating style");
        CHECK(!t159.needsLayout && DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.59 verifies while ON");

        DPPinnedTabCloseButton.on = NO;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        [t159 layoutSubtreeIfNeeded];
        CHECK(c159->requestedCloseButtonStyle == 1 && DPCleared.count == 0, "1.59 OFF safely no-ops");
        CHECK(!t159.needsLayout && DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.59 verifies after OFF");

        DPControllerUnknown *cUnknown = [DPControllerUnknown new];
        _TtC5TabUI14TabContentView *contentUnknown = nil;
        _TtC5TabUI7TabView *tUnknown = NewTab(cUnknown, YES, &contentUnknown, NULL);
        visibleTabs = @[tUnknown];
        visibleContents = @[contentUnknown];

        CHECK(!tUnknown.needsLayout && DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) != nil, "unknown controller fails verify while OFF");
        DPPinnedTabCloseButton.on = YES;
        CHECK(!tUnknown.needsLayout && DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) != nil, "unknown controller fails verify while ON");
        tUnknown.needsLayout = YES;
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "pending layout tab is skipped by verify");
        DPPinnedTabCloseButton.on = NO;

        visibleTabs = @[];
        visibleContents = @[];
        NSWindow *hidden = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 200, 100)
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        hidden.releasedWhenClosed = NO;
        DPController158 *cHidden = [DPController158 new];
        cHidden->suppressesCloseButton = YES;
        _TtC5TabUI14TabContentView *contentHidden = nil;
        _TtC5TabUI7TabView *tHidden = NewTab(cHidden, YES, &contentHidden, NULL);
        [hidden.contentView addSubview:tHidden];
        DPPinnedTabCloseButton.on = YES;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        CHECK(!cHidden->suppressesCloseButton, "hidden window tab clears suppressesCloseButton on apply ON");
        DPPinnedTabCloseButton.on = NO;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        CHECK(cHidden->suppressesCloseButton, "hidden window tab restores suppressesCloseButton on apply OFF");
        [hidden close];

        // Dia 1.59/1.60: TabContentViewModel.State.closeButtonDisplayMode controls close button visibility on hover.
        DPController159 *cHoverPinned = [DPController159 new];
        cHoverPinned->requestedCloseButtonStyle = 1;
        DPController159 *cHoverSelected = [DPController159 new];
        cHoverSelected->requestedCloseButtonStyle = 1;
        DPController159 *cHoverUnpinned = [DPController159 new];
        cHoverUnpinned->requestedCloseButtonStyle = 0;

        _TtC5TabUI14TabContentView *contentHoverPinned = nil, *contentHoverSelected = nil, *contentHoverUnpinned = nil;
        _TtC5TabUI7TabView *tHoverPinned = NewTab160(cHoverPinned, YES, &contentHoverPinned, NULL);
        _TtC5TabUI7TabView *tHoverSelected = NewTab160(cHoverSelected, YES, &contentHoverSelected, NULL);
        _TtC5TabUI7TabView *tHoverUnpinned = NewTab160(cHoverUnpinned, NO, &contentHoverUnpinned, NULL);

        DPFakeStateSubject *subPinned = [DPFakeStateSubject new];
        subPinned->isTabHovered = YES;
        subPinned->isTabSelected = NO;
        subPinned->closeButtonDisplayMode = 0;
        DPFakeContentViewModel *vmPinned = [DPFakeContentViewModel new];
        vmPinned->stateSubject = subPinned;
        contentHoverPinned->viewModel = vmPinned;

        DPFakeStateSubject *subSelected = [DPFakeStateSubject new];
        subSelected->isTabHovered = YES;
        subSelected->isTabSelected = YES;
        subSelected->closeButtonDisplayMode = 2;
        DPFakeContentViewModel *vmSelected = [DPFakeContentViewModel new];
        vmSelected->stateSubject = subSelected;
        contentHoverSelected->viewModel = vmSelected;

        DPFakeStateSubject *subUnpinned = [DPFakeStateSubject new];
        subUnpinned->isTabHovered = YES;
        subUnpinned->isTabSelected = NO;
        subUnpinned->closeButtonDisplayMode = 0;
        DPFakeContentViewModel *vmUnpinned = [DPFakeContentViewModel new];
        vmUnpinned->stateSubject = subUnpinned;
        contentHoverUnpinned->viewModel = vmUnpinned;

        visibleTabs = @[tHoverPinned, tHoverSelected, tHoverUnpinned];
        visibleContents = @[contentHoverPinned, contentHoverSelected, contentHoverUnpinned];

        // While OFF: layout leaves display modes untouched and verifies cleanly.
        [contentHoverPinned layout];
        [contentHoverSelected layout];
        [contentHoverUnpinned layout];
        CHECK(subPinned->closeButtonDisplayMode == 0, "1.60 hover OFF leaves unselected pinned closeButtonDisplayMode == 0");
        CHECK(subSelected->closeButtonDisplayMode == 2, "1.60 hover OFF leaves selected pinned closeButtonDisplayMode == 2");
        CHECK(subUnpinned->closeButtonDisplayMode == 0, "1.60 hover OFF leaves unpinned closeButtonDisplayMode == 0");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.60 hover verifies while OFF");

        // Turn ON + apply + layout: unselected hovered pinned tab flips to DPDisplayIfSpace (1); selected & unpinned stay untouched.
        DPPinnedTabCloseButton.on = YES;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        [contentHoverPinned layoutSubtreeIfNeeded];
        [contentHoverSelected layoutSubtreeIfNeeded];
        [contentHoverUnpinned layoutSubtreeIfNeeded];
        CHECK(!contentHoverPinned.needsLayout && !contentHoverSelected.needsLayout && !contentHoverUnpinned.needsLayout,
              "1.60 hover contents settled layout");
        CHECK(subPinned->closeButtonDisplayMode == DPDisplayIfSpace, "1.60 hover ON flips unselected hovered pinned tab to DPDisplayIfSpace");
        CHECK([DPGet(contentHoverPinned, &DPDisplayModeKey) boolValue], "1.60 hover ON records override key");
        CHECK(subSelected->closeButtonDisplayMode == 2, "1.60 hover ON leaves selected pinned tab at 2");
        CHECK(!DPGet(contentHoverSelected, &DPDisplayModeKey), "1.60 hover ON does not mark selected pinned tab");
        CHECK(subUnpinned->closeButtonDisplayMode == 0, "1.60 hover ON leaves unpinned tab untouched");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.60 hover verifies while ON");

        // If Dia resets closeButtonDisplayMode to 0 while still hovered & unselected: verify catches it before layout, layout restores 1.
        subPinned->closeButtonDisplayMode = 0;
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) != nil, "1.60 hover verify catches reset closeButtonDisplayMode == 0");
        [contentHoverPinned layout];
        CHECK(subPinned->closeButtonDisplayMode == DPDisplayIfSpace, "1.60 hover layout restores DPDisplayIfSpace");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.60 hover verifies after layout restore");

        // Unhover: stays 0, clears override key, verifies cleanly.
        subPinned->isTabHovered = NO;
        subPinned->closeButtonDisplayMode = 0;
        [contentHoverPinned layout];
        CHECK(subPinned->closeButtonDisplayMode == 0, "1.60 unhover leaves closeButtonDisplayMode == 0");
        CHECK(!DPGet(contentHoverPinned, &DPDisplayModeKey), "1.60 unhover clears override key");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.60 unhover verifies cleanly");

        // Hover entry/exit via ViewHoverTracker syncs display mode and marks layout even when Dia does not.
        _TtC5ARCUI16ViewHoverTracker *trackerHoverPinned = [_TtC5ARCUI16ViewHoverTracker new];
        trackerHoverPinned->view = tHoverPinned;
        CHECK(!contentHoverPinned.needsLayout && !subPinned->isTabHovered && subPinned->closeButtonDisplayMode == 0,
              "1.60 hover tracker test starts from unhovered settled state");

        subPinned->isTabHovered = YES;
        subPinned->closeButtonDisplayMode = 0;
        [trackerHoverPinned mouseEntered:nil];
        CHECK(trackerHoverPinned->enterCalls == 1, "1.60 hover mouseEntered runs original tracker");
        CHECK(subPinned->closeButtonDisplayMode == DPDisplayIfSpace,
              "1.60 hover mouseEntered immediately sets closeButtonDisplayMode == DPDisplayIfSpace");
        CHECK(contentHoverPinned.needsLayout == YES, "1.60 hover mouseEntered marks content needsLayout");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.60 hover mouseEntered verifies cleanly");
        [contentHoverPinned layoutSubtreeIfNeeded];
        CHECK(!contentHoverPinned.needsLayout && subPinned->closeButtonDisplayMode == DPDisplayIfSpace,
              "1.60 hover mouseEntered keeps DPDisplayIfSpace after layout");

        subPinned->isTabHovered = NO;
        subPinned->closeButtonDisplayMode = 0;
        [trackerHoverPinned mouseExited:nil];
        CHECK(trackerHoverPinned->exitCalls == 1, "1.60 hover mouseExited runs original tracker");
        CHECK(![DPGet(contentHoverPinned, &DPDisplayModeKey) boolValue],
              "1.60 hover mouseExited clears override key");
        CHECK(contentHoverPinned.needsLayout == YES, "1.60 hover mouseExited marks content needsLayout");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.60 hover mouseExited verifies cleanly");
        [contentHoverPinned layoutSubtreeIfNeeded];

        // Re-hover flips to 1; turning OFF + apply immediately restores 0 and verifies cleanly.
        subPinned->isTabHovered = YES;
        subPinned->closeButtonDisplayMode = 0;
        [contentHoverPinned layout];
        CHECK(subPinned->closeButtonDisplayMode == DPDisplayIfSpace, "1.60 re-hover flips to DPDisplayIfSpace");

        DPPinnedTabCloseButton.on = NO;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        CHECK(subPinned->closeButtonDisplayMode == 0, "1.60 OFF immediately restores closeButtonDisplayMode == 0");
        CHECK(!DPGet(contentHoverPinned, &DPDisplayModeKey), "1.60 OFF immediately clears override key");
        CHECK(subSelected->closeButtonDisplayMode == 2, "1.60 OFF leaves selected pinned tab at 2");
        CHECK(subUnpinned->closeButtonDisplayMode == 0, "1.60 OFF leaves unpinned tab at 0");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.60 OFF verifies immediately");
        [contentHoverPinned layoutSubtreeIfNeeded];
        [contentHoverSelected layoutSubtreeIfNeeded];
        [contentHoverUnpinned layoutSubtreeIfNeeded];
        CHECK(subPinned->closeButtonDisplayMode == 0 && subSelected->closeButtonDisplayMode == 2 && subUnpinned->closeButtonDisplayMode == 0,
              "1.60 OFF stays restored after layout");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.60 OFF verifies after layout");

        // Verify catches stale override key while OFF.
        DPSet(contentHoverPinned, &DPDisplayModeKey, @YES);
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) != nil, "1.60 OFF verify catches stale override key");
        DPSet(contentHoverPinned, &DPDisplayModeKey, nil);

        // Also check Dia 1.59 attributes (isInFavoritesOrPinnedContainer).
        DPController159 *cHover159 = [DPController159 new];
        cHover159->requestedCloseButtonStyle = 1;
        _TtC5TabUI14TabContentView *contentHover159 = nil;
        _TtC5TabUI7TabView *tHover159 = NewTab(cHover159, YES, &contentHover159, NULL);
        DPFakeStateSubject *sub159 = [DPFakeStateSubject new];
        sub159->isTabHovered = YES;
        sub159->isTabSelected = NO;
        sub159->closeButtonDisplayMode = 0;
        DPFakeContentViewModel *vm159 = [DPFakeContentViewModel new];
        vm159->stateSubject = sub159;
        contentHover159->viewModel = vm159;
        visibleTabs = @[tHover159];
        visibleContents = @[contentHover159];

        DPPinnedTabCloseButton.on = YES;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        [contentHover159 layoutSubtreeIfNeeded];
        CHECK(sub159->closeButtonDisplayMode == DPDisplayIfSpace, "1.59 hover ON flips unselected hovered pinned tab to DPDisplayIfSpace");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.59 hover verifies while ON");
        DPPinnedTabCloseButton.on = NO;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        CHECK(sub159->closeButtonDisplayMode == 0, "1.59 hover OFF immediately restores closeButtonDisplayMode == 0");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "1.59 hover verifies after OFF");

        // Unmapped high pointers and malformed Swift metadata in stateSubject class layout must never SIGSEGV or false-pass verify.
        static uintptr_t brokenMeta[4] = {0x200, 0xdeadbeef00000000ULL, 0, 0};
        uintptr_t badWords[] = {0xdeadbeef00000000ULL, 0x7fff000000000000ULL, (uintptr_t)brokenMeta};
        Class badSubjectCls = MakeCurrentValueSubjectClass("DPUnmappedStateSubject", badWords, 3);
        DPController159 *cBad = [DPController159 new];
        cBad->requestedCloseButtonStyle = 1;
        _TtC5TabUI14TabContentView *contentBad = nil;
        _TtC5TabUI7TabView *tBad = NewTab160(cBad, YES, &contentBad, NULL);
        id subBad = [badSubjectCls new];
        DPFakeContentViewModel *vmBad = [DPFakeContentViewModel new];
        vmBad->stateSubject = subBad;
        contentBad->viewModel = vmBad;
        _TtC5ARCUI16ViewHoverTracker *trackerBad = [_TtC5ARCUI16ViewHoverTracker new];
        trackerBad->view = tBad;
        visibleTabs = @[tBad];
        visibleContents = @[contentBad];

        [contentBad layout];
        [trackerBad mouseEntered:nil];
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        [tBad layoutSubtreeIfNeeded];
        CHECK([DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) isEqualToString:@"tab content has no close button display mode"],
              "unmapped metadata stateSubject fails verify while OFF");

        DPPinnedTabCloseButton.on = YES;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        [tBad layoutSubtreeIfNeeded];
        [contentBad layout];
        [trackerBad mouseEntered:nil];
        CHECK([DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) isEqualToString:@"tab content has no close button display mode"],
              "unmapped metadata stateSubject fails verify while ON");
        DPPinnedTabCloseButton.on = NO;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);

        // Out-of-bounds Swift field offsets must be rejected by instance-size check and fail verify cleanly.
        static struct DPFakeSwiftMeta oobMeta;
        uintptr_t oobWords[] = {(uintptr_t)InitFakeSwiftMeta(&oobMeta, 4, 5, 200)};
        Class oobSubjectCls = MakeCurrentValueSubjectClass("DPOverflowStateSubject", oobWords, 1);
        vmBad->stateSubject = [oobSubjectCls new];
        [tBad layoutSubtreeIfNeeded];
        [contentBad layout];
        CHECK([DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) isEqualToString:@"tab content has no close button display mode"],
              "out-of-bounds Swift field offset fails verify");

        // Per-class metadata cache still resolves valid Swift metadata after earlier classes failed.
        static struct DPFakeSwiftMeta validMeta;
        uintptr_t validWords[] = {0xdeadbeef00000000ULL, (uintptr_t)InitFakeSwiftMeta(&validMeta, 8, 9, 10)};
        Class validSubjectCls = MakeCurrentValueSubjectClass("DPValidSwiftStateSubject", validWords, 2);
        id subValid = [validSubjectCls new];
        uint8_t *validCur = DPIvar(subValid, "currentValue");
        validCur[8] = YES;
        validCur[9] = NO;
        validCur[10] = DPDisplayNever;
        vmBad->stateSubject = subValid;

        DPPinnedTabCloseButton.on = YES;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        [contentBad layoutSubtreeIfNeeded];
        CHECK(validCur[10] == DPDisplayIfSpace, "valid Swift metadata resolves currentValue offsets after failed class");
        CHECK(DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil, "valid Swift metadata stateSubject verifies while ON");
        DPPinnedTabCloseButton.on = NO;
        DPApplyPinnedTabCloseButton(&DPPinnedTabCloseButton);
        CHECK(validCur[10] == DPDisplayNever && DPVerifyPinnedTabCloseButton(&DPPinnedTabCloseButton) == nil,
              "valid Swift metadata stateSubject restores and verifies while OFF");

        DPController159 *cThrows = [DPController159 new];
        _TtC5TabUI14TabContentView *contentThrows = nil;
        (void)NewTab(cThrows, YES, &contentThrows, NULL);
        @try {
            DPClickKeepingTab(contentThrows, ^{ [NSException raise:NSInternalInconsistencyException format:@"Dia threw closing the page"]; });
        } @catch (NSException *exception) {
        }
        CHECK(cThrows->requestedCloseButtonStyle == 0, "a close click that throws puts Dia's close button style back");
        __block uint8_t styleDuringClick = 0;
        DPClickKeepingTab(contentThrows, ^{ styleDuringClick = cThrows->requestedCloseButtonStyle; });
        CHECK(styleDuringClick == 1 && cThrows->requestedCloseButtonStyle == 0, "the next close click after a throw still keeps the tab");
    }
    if (failures) return 1;
    puts("PASS: pinned-tab-close-button");
    return 0;
}
