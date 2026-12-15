#import "Patches/Peek/Peek.h"

static BOOL DPTabSelected(NSView *tab) { return DPStateSelected(DPTabState(tab)); }

static NSView *DPPeekOriginTab(NSWindow *window, id source) { return DPTabShowing(window, DPPageID(source), NO); }

static BOOL DPPeekOwnerParked(id<DPPeekBadgeOwner> owner) {
    return [owner respondsToSelector:@selector(parked)] && owner.parked;
}

static NSString *DPPeekStateContentKey(NSView *tab) {
    NSString *state = [DPTabState(tab) description];
    NSRange mark = [state rangeOfString:@"contentIDs: ["];
    if (mark.location == NSNotFound || state.length < NSMaxRange(mark) + 36) return nil;
    NSString *key = [state substringWithRange:NSMakeRange(NSMaxRange(mark), 36)];
    return [key containsString:@"-"] ? key : nil;
}

NSString *DPPeekTabContentKey(NSView *tab) {
    return DPPeekStateContentKey(tab) ?: DPCoalescedPageIDs(tab).firstObject;
}

static NSView *DPPeekTabWithContent(NSWindow *window, NSString *key) {
    return DPFindTabIn(window, ^BOOL(NSView *tab) { return DPTabShowsPage(tab, key); });
}

static BOOL DPTabIsTop(NSView *tab) {
    for (NSView *view = tab; view; view = view.superview)
        if ([NSStringFromClass(view.class) containsString:@"TabStrip"]) return YES;
    return NO;
}

@interface DPPeekTabBadge : NSView
@property (nonatomic, weak) id<DPPeekBadgeOwner> owner;
@property (nonatomic, strong) NSTextField *eyes;
@property (nonatomic, copy) NSString *contentKey;
@property (nonatomic) BOOL pinned;
@property (nonatomic, strong) NSTrackingArea *tabTracking;
@property (nonatomic, weak) NSView *trackedTab;
@end

@implementation DPPeekTabBadge
- (NSView *)hitTest:(NSPoint)point { return nil; }

- (void)clearTracking {
    if (self.tabTracking) [self.trackedTab removeTrackingArea:self.tabTracking];
    self.tabTracking = nil;
    self.trackedTab = nil;
}

- (void)viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    [self clearTracking];
    self.hidden = NO;
    if (!self.superview || self.pinned) return;
    self.tabTracking = [[NSTrackingArea alloc] initWithRect:self.superview.bounds
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect owner:self userInfo:nil];
    [self.superview addTrackingArea:self.tabTracking];
    self.trackedTab = self.superview;
}

- (void)dealloc { [self clearTracking]; }
- (void)mouseEntered:(NSEvent *)event { if (!self.pinned) self.hidden = YES; }
- (void)mouseExited:(NSEvent *)event { self.hidden = NO; }
@end

static void DPPeekPlaceBadge(DPPeekTabBadge *badge, NSView *tab) {
    if (!badge || !tab) return;
    BOOL pinned = DPIsKind(tab, DPDiaPinnedTab), top = DPTabIsTop(tab);
    badge.pinned = pinned;
    badge.eyes.font = [NSFont systemFontOfSize:pinned ? 11 : 12];
    [badge.eyes sizeToFit];
    CGFloat w = NSWidth(badge.eyes.frame), h = NSHeight(badge.eyes.frame);
    NSRect frame;
    NSAutoresizingMaskOptions resize;
    if (pinned) {
        frame = NSMakeRect(top ? NSMidX(tab.bounds) - w / 2 : NSMaxX(tab.bounds) - w - 2, tab.isFlipped ? 2 : NSMaxY(tab.bounds) - h - 2, w, h);
        resize = (top ? NSViewMinXMargin | NSViewMaxXMargin : NSViewMinXMargin) | (tab.isFlipped ? NSViewMaxYMargin : NSViewMinYMargin);
    } else {
        frame = NSMakeRect(NSMaxX(tab.bounds) - w - 6, NSMidY(tab.bounds) - h / 2, w, h);
        resize = NSViewMinXMargin | NSViewMinYMargin | NSViewMaxYMargin;
    }
    badge.frame = frame;
    badge.autoresizingMask = resize;
    badge.eyes.frame = NSOffsetRect(badge.bounds, 0, !pinned && top ? 2 : 0);
    badge.hidden = NO;
    if (badge.superview != tab) [tab addSubview:badge];
}

static DPPeekTabBadge *DPPeekMakeBadge(id<DPPeekBadgeOwner> owner) {
    DPPeekTabBadge *badge = [DPPeekTabBadge new];
    badge.owner = owner;
    NSTextField *eyes = [NSTextField labelWithString:@"👀"];
    eyes.alignment = NSTextAlignmentCenter;
    eyes.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    badge.eyes = eyes;
    [badge addSubview:eyes];
    owner.tabBadge = badge;
    return badge;
}

static void DPPeekPlaceNewBadge(DPPeekTabBadge *badge, NSView *tab) {
    if (!tab) return;
    badge.contentKey = DPPeekTabContentKey(tab);
    DPPeekPlaceBadge(badge, tab);
}

void DPPeekShowTabBadge(id<DPPeekBadgeOwner> owner, id source) {
    DPPeekTabBadge *badge = DPPeekMakeBadge(owner);
    DPPeekPlaceNewBadge(badge, DPPeekOriginTab(owner.window ?: owner.originWindow, source));
}

void DPPeekShowTabBadgeOnTab(id<DPPeekBadgeOwner> owner, NSView *tab) {
    DPPeekTabBadge *badge = DPPeekMakeBadge(owner);
    NSWindow *window = owner.window ?: owner.originWindow;
    if (!tab && window) tab = DPFindTabIn(window, ^BOOL(NSView *candidate) { return DPTabSelected(candidate); });
    DPPeekPlaceNewBadge(badge, tab);
}

// Dia can rebuild or move a row while the pointer is on it, and then mouseExited never comes to bring the 👀 back.
static void DPPeekUnstickBadge(DPPeekTabBadge *badge) {
    NSView *tab = badge.superview;
    if (!badge.hidden || !tab) return;
    id hovered = DPSwiftValue(DPTabState(tab), @"isHovered") ?: DPSwiftValue(tab, @"isHovered");
    if (tab.isHiddenOrHasHiddenAncestor || ([hovered respondsToSelector:@selector(boolValue)] && ![hovered boolValue])) badge.hidden = NO;
}

void DPPeekRefreshTabBadge(id<DPPeekBadgeOwner> peek) {
    DPPeekTabBadge *badge = (DPPeekTabBadge *)peek.tabBadge;
    if (!badge || peek.closing) return;
    NSWindow *window = peek.window ?: peek.originWindow;
    if (!window) return;
    if (badge.contentKey) {
        NSView *current = badge.superview;
        if (current.window == window && DPTabShowsPage(current, badge.contentKey)) return DPPeekUnstickBadge(badge);
        NSView *tab = DPPeekTabWithContent(window, badge.contentKey);
        if (tab) DPPeekPlaceBadge(badge, tab);
        else [badge removeFromSuperview];
        return;
    }
    if (badge.superview.window == window) return DPPeekUnstickBadge(badge);
    // The selected tab belongs to whatever is in front, which a parked Peek isn't.
    if (peek.hidden || DPPeekOwnerParked(peek)) return;
    NSView *tab = DPPeekOriginTab(window, peek.source);
    if (!tab) return;
    badge.contentKey = DPPeekTabContentKey(tab);
    DPPeekPlaceBadge(badge, tab);
}

BOOL DPPeekTabBadgeSelected(id<DPPeekBadgeOwner> peek, BOOL *known) {
    DPPeekTabBadge *badge = (DPPeekTabBadge *)peek.tabBadge;
    NSWindow *window = peek.window ?: peek.originWindow;
    NSView *tab = nil;
    if (badge.contentKey) tab = DPPeekTabWithContent(window, badge.contentKey);
    else if (badge.superview.window == window) tab = badge.superview;
    BOOL readable = tab && DPTabState(tab) != nil;
    if (known) *known = readable;
    return readable && DPTabSelected(tab);
}

void DPPeekHideTabBadge(id<DPPeekBadgeOwner> peek) {
    DPPeekTabBadge *badge = (DPPeekTabBadge *)peek.tabBadge;
    [badge clearTracking];
    [badge removeFromSuperview];
    peek.tabBadge = nil;
}
