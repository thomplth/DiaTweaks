#import "Patches/PeekAnimation/PeekAnimation.h"

@interface DPPeekHandoff : NSObject
@property (nonatomic, weak) NSView *host, *superview, *content;
@property (nonatomic, weak) NSWindow *window;
@property (nonatomic, strong) DPPeekDimView *ghost;
@property (nonatomic) NSRect card, area;
@property (nonatomic) CGFloat dimmed;
@property (nonatomic) BOOL seated;
@end

@implementation DPPeekHandoff
@end

static NSMapTable<NSWindow *, DPPeekDimView *> *DPPeekGhosts;

// A window has one backdrop of this kind at a time, so a second handoff, or a new Peek, picks up from the first instead of stacking on it.
CGFloat DPPeekTakeGhost(NSWindow *window) {
    DPPeekDimView *ghost = window ? [DPPeekGhosts objectForKey:window] : nil;
    if (!ghost) return 0;
    CGFloat shown = [ghost.layer animationForKey:@"dpPeekopacity"] ? (ghost.layer.presentationLayer ?: ghost.layer).opacity : ghost.alphaValue;
    ghost.fades++;
    [ghost removeFromSuperview];
    [DPPeekGhosts removeObjectForKey:window];
    return shown;
}

// Dia hides the host once, or twice, just before it takes it away, so only the first hide counts.
void DPPeekNoteHidden(NSView *host, BOOL hidden) {
    DPPeekState *state = DPPeekStateOf(host, NO);
    if (!state) return;
    if (!hidden && host.isHiddenOrHasHiddenAncestor) {
        state.handoff = DPPeekHandoffIdle;
        state.hiddenAt = 0;
    } else if (hidden && state.handoff == DPPeekHandoffIdle && host.window && !host.isHiddenOrHasHiddenAncestor) {
        state.handoff = DPPeekHandoffRecentlyHidden;
        state.hiddenAt = CACurrentMediaTime();
    }
}

// A page back inside any Peek host, not only the one being taken away, is a parked Peek returning rather than a page landing in a tab.
static BOOL DPPeekLanded(DPPeekHandoff *handoff) {
    NSView *content = handoff.content;
    if (!content.superview || content.window != handoff.window) return NO;
    for (NSView *up = content; up; up = up.superview)
        if (up == handoff.host || [up isKindOfClass:DPPeekHostClass]) return NO;
    return YES;
}

static void DPPeekFade(DPPeekDimView *ghost, CGFloat from) {
    NSInteger fade = ++ghost.fades;
    CASpringAnimation *spring = DPPeekDim(NO, DPNativePeekResponse());
    spring.fromValue = @(from);
    spring.removedOnCompletion = YES;
    spring.fillMode = kCAFillModeBackwards;
    void (^remove)(void) = ^{
        if (ghost.fades == fade) [ghost removeFromSuperview];
    };
    [CATransaction begin];
    [CATransaction setCompletionBlock:remove];
    [ghost.layer addAnimation:spring forKey:@"dpPeekopacity"];
    [CATransaction commit];
    // Core Animation drops a completion block now and then, and a backdrop that never leaves darkens the window for good.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((spring.duration + 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), remove);
}

// A bare layer beside the host gets sorted behind the window's views, so the backdrop is a view. It sits below the page once the page has a tab,
// so the page stays bright while what's around it lightens.
static void DPPeekSeat(DPPeekHandoff *handoff) {
    DPPeekDimView *ghost = handoff.ghost;
    NSView *content = handoff.content, *parent = content.superview;
    BOOL landed = DPPeekLanded(handoff);
    if (!ghost || [DPPeekGhosts objectForKey:handoff.window] != ghost || (landed && handoff.seated) || !(landed || handoff.superview)) return;
    CALayer *shown = ghost.layer.presentationLayer;
    CGFloat from = [ghost.layer animationForKey:@"dpPeekopacity"] && shown ? shown.opacity : handoff.dimmed;
    DPWithoutAnimation(^{
        if (landed) {
            [parent addSubview:ghost positioned:NSWindowBelow relativeTo:content];
            ghost.frame = NSIntersectionRect([parent convertRect:handoff.area fromView:nil], parent.bounds);
        } else {
            [handoff.superview addSubview:ghost positioned:NSWindowAbove relativeTo:handoff.host];
            ghost.frame = handoff.host.frame;
        }
        ghost.alphaValue = 0;
    });
    handoff.seated = landed;
    DPPeekFade(ghost, from);
}

// Expanding Peek into a tab or split takes the host away in one step, with no setExpanded(false), so the backdrop and card would snap off.
id DPPeekBeginHandoff(NSView *host) {
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return nil;
    DPPeekState *state = DPPeekStateOf(host, NO);
    DPPeekHostInfo info;
    NSWindow *window = host.window;
    if (!state || state.handedOff || !window || !host.superview || !DPPeekReadHost(host, &info)) return nil;
    BOOL leaving = info.expanded && !host.isHiddenOrHasHiddenAncestor, justHidden = state.opening && state.handoff == DPPeekHandoffRecentlyHidden && CACurrentMediaTime() - state.hiddenAt < 0.5;
    if (!(leaving || justHidden) || DPPeekDismissing(host)) {
        state.handoff = DPPeekHandoffIdle;
        state.hiddenAt = 0;
        return nil;
    }
    // Switching to another tab parks the Peek with its page still in the host, where an expand has already moved the page out.
    NSString *nowTab = state.tabID ? DPPeekWindowTabID(window) : nil;
    if (nowTab && ![nowTab isEqualToString:state.tabID] && state.content && [state.content isDescendantOf:host]) {
        state.handoff = DPPeekHandoffIdle;
        state.hiddenAt = 0;
        return nil;
    }
    state.handoff = DPPeekHandedOff;
    state.hiddenAt = 0;
    // The card's layer keeps its full size while the warp squeezes it, so how far the page has grown comes from the warp.
    NSRect visible = info.expandedFrame;
    if (state.flying && state.opening) {
        CGFloat away[3];
        DPPeekAway(state, away);
        NSRect link = DPPeekLink(host, &info);
        visible = NSMakeRect(NSMinX(visible) + (NSMinX(link) - NSMinX(visible)) * away[1], NSMinY(visible) + (NSMinY(link) - NSMinY(visible)) * away[1],
                             NSWidth(visible) + (NSWidth(link) - NSWidth(visible)) * away[1], NSHeight(visible) + (NSHeight(link) - NSHeight(visible)) * away[1]);
    }
    DPPeekHandoff *handoff = [DPPeekHandoff new];
    handoff.host = host;
    handoff.superview = host.superview;
    handoff.window = window;
    handoff.content = state.content;
    handoff.card = [host convertRect:visible toView:nil];
    handoff.area = [host convertRect:host.bounds toView:nil];
    DPPeekDimView *dim = DPPeekDimFor(host, NO);
    handoff.dimmed = MAX((dim.layer.presentationLayer ?: dim.layer).opacity, DPPeekTakeGhost(window));
    if (dim && handoff.dimmed > 0.01) {
        DPPeekDimView *ghost = [[DPPeekDimView alloc] initWithFrame:NSZeroRect];
        ghost.wantsLayer = YES;
        ghost.layer.backgroundColor = dim.layer.backgroundColor;
        handoff.ghost = ghost;
        if (!DPPeekGhosts) DPPeekGhosts = [NSMapTable weakToWeakObjectsMapTable];
        [DPPeekGhosts setObject:ghost forKey:window];
        DPPeekSeat(handoff);
    }
    return handoff;
}

static BOOL DPPeekGrow(DPPeekHandoff *handoff) {
    NSView *content = handoff.content, *parent = content.superview;
    if (!DPPeekLanded(handoff)) return NO;
    NSRect frame = content.frame, card = [parent convertRect:handoff.card fromView:nil];
    if (NSWidth(frame) < 1 || NSHeight(frame) < 1 || NSWidth(card) < 1 || NSHeight(card) < 1) return NO;
    CGFloat kx = NSWidth(card) / NSWidth(frame), ky = NSHeight(card) / NSHeight(frame);
    CGPoint anchor = content.layer.anchorPoint;
    CATransform3D from = CATransform3DIdentity;
    from.m11 = kx;
    from.m22 = ky;
    from.m41 = NSMinX(card) - NSMinX(frame) - (1 - kx) * anchor.x * NSWidth(frame);
    from.m42 = NSMinY(card) - NSMinY(frame) - (1 - ky) * anchor.y * NSHeight(frame);
    CASpringAnimation *grow = DPPeekSpring(@"transform", DPNativePeekResponse(), 1);
    grow.fromValue = [NSValue valueWithCATransform3D:from];
    grow.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    grow.preferredFrameRateRange = DPPeekFrameRate;
    [content.layer addAnimation:grow forKey:@"dpPeekGrow"];
    DPPeekSeat(handoff);
    return YES;
}

static void DPPeekSettle(DPPeekHandoff *handoff, int turns) {
    if (DPPeekGrow(handoff) || !turns) return;
    dispatch_async(dispatch_get_main_queue(), ^{ DPPeekSettle(handoff, turns - 1); });
}

// Dia moves the page into its tab around when it takes the host away, sometimes a few turns later, so look now and keep looking for a few more.
void DPPeekFinishHandoff(id handoff) { DPPeekSettle(handoff, 5); }
