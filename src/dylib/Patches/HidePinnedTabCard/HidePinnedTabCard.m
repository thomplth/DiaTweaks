#import "StdPatch/StdPatch.h"

extern DPPatch DPHidePinnedTabCard;

typedef NS_ENUM(NSInteger, DPCardContent) { DPCardEmpty, DPCardOther, DPCardPinned };

// Dia 1.61 shows folder previews and other hover menus in the pinned tab card's window.
static DPCardContent DPContentOf(NSViewController *vc, NSInteger depth) {
    if (!vc || depth > 4) return DPCardEmpty;
    if (DPIsKind(vc, DPDiaTabPopoverVC)) return DPCardPinned;
    DPCardContent found = depth ? DPCardOther : DPCardEmpty;
    void **slot = DPIvar(vc, "contentViewController");
    id content = slot && *slot ? (__bridge id)*slot : nil;
    NSMutableArray *next = [NSMutableArray arrayWithArray:vc.childViewControllers];
    if ([content isKindOfClass:NSViewController.class] && ![next containsObject:content]) [next insertObject:content atIndex:0];
    for (NSViewController *child in next) {
        DPCardContent c = DPContentOf(child, depth + 1);
        if (c == DPCardPinned) return c;
        if (c == DPCardOther) found = c;
    }
    return found;
}

static DPCardContent DPCardContentOf(NSWindow *card) {
    return DPContentOf(card.contentViewController, 0);
}

static void DPCard_orderWindow(NSWindow *self, SEL _cmd, NSWindowOrderingMode place, NSInteger other) {
    DPCardContent content = DPHidePinnedTabCard.on && place != NSWindowOut ? DPCardContentOf(self) : DPCardOther;
    if (content == DPCardPinned) return;
    if (content == DPCardEmpty) {
        __weak NSWindow *weak = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSWindow *card = weak;
            if (card && DPHidePinnedTabCard.on && DPCardContentOf(card) == DPCardPinned) [card orderOut:nil];
        });
    }
    DPCallOriginal(DPCard_orderWindow, self, place, other);
}

static NSArray<NSWindow *> *DPOpenCards(void) {
    NSMutableArray<NSWindow *> *cards = [NSMutableArray new];
    for (NSWindow *window in NSApp.windows)
        if (window.visible && DPIsKind(window, DPDiaPinnedTabCard) && DPCardContentOf(window) == DPCardPinned) [cards addObject:window];
    return cards;
}

static void DPApplyHidePinnedTabCard(DPPatch *patch) {
    if (patch->on) for (NSWindow *card in DPOpenCards()) [card orderOut:nil];
}

static NSString *DPVerifyHidePinnedTabCard(DPPatch *patch) {
    return patch->on && DPOpenCards().count ? @"a pinned tab's card is showing" : nil;
}

static void DPInstallHidePinnedTabCard(void) {
    DPHook(DPDiaPinnedTabCard, @selector(orderWindow:relativeTo:), (IMP)DPCard_orderWindow);
}

DP_PATCH(DPHidePinnedTabCard) {
    .key = @"hidePinnedTabCard",
    .order = 83,
    .title = @"Hide Pinned Tab Card",
    .detail = @"Stop the card with a pinned tab’s title and buttons from showing when you point at the tab.",
    .symbol = @"pin.slash.fill pin.fill",
    .tint = @"systemTealColor",
    .section = @"Sidebar & Tab Bar",
    .group = @"pinnedTabs",
    .classes = DPClasses(DPDiaPinnedTabCard, DPDiaTabPopoverVC),
    .install = DPInstallHidePinnedTabCard,
    .apply = DPApplyHidePinnedTabCard,
    .verify = DPVerifyHidePinnedTabCard,
};
