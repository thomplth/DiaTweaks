#import "Patches/PeekAnimation/PeekAnimation.h"

typedef NS_ENUM(NSInteger, DPPeekRole) { DPPeekRoleNone, DPPeekRoleTransition, DPPeekRoleCard, DPPeekRoleContainer };
enum { DPPeekKeyTransform, DPPeekKeyPosition, DPPeekKeyBounds, DPPeekKeyShadowPath, DPPeekKeyShadowRadius, DPPeekKeyShadowOffset,
       DPPeekKeyCornerRadius, DPPeekKeyShadowOpacity, DPPeekKeys };

static const struct { NSString *const key, *const hold; } DPPeekKnown[DPPeekKeys] = {
    {@"transform", @"dpPeektransform"},         {@"position", @"dpPeekposition"},         {@"bounds", @"dpPeekbounds"},
    {@"shadowPath", @"dpPeekshadowPath"},       {@"shadowRadius", @"dpPeekshadowRadius"}, {@"shadowOffset", @"dpPeekshadowOffset"},
    {@"cornerRadius", @"dpPeekcornerRadius"},   {@"shadowOpacity", @"dpPeekshadowOpacity"}};

static CABasicAnimation *DPPeekHold(NSString *keyPath, id value, DPPeekState *state) {
    CABasicAnimation *hold = [CABasicAnimation animationWithKeyPath:keyPath];
    hold.fromValue = hold.toValue = value;
    hold.duration = state.duration;
    hold.fillMode = kCAFillModeBoth;
    hold.removedOnCompletion = state.opening;
    hold.preferredFrameRateRange = DPPeekFrameRate;
    return hold;
}

static NSRect DPPeekDragged;
static __weak NSWindow *DPPeekDraggedWindow;
static CFTimeInterval DPPeekDraggedAt;

void DPPeekNoteDraggedLink(NSWindow *window, NSRect screenLink) {
    DPPeekDragged = screenLink;
    DPPeekDraggedWindow = window;
    DPPeekDraggedAt = CACurrentMediaTime();
}

// Only the next Peek to open in the window the link was dropped from, and only soon after, grows out of the dragged link.
static NSRect DPPeekTakeDragged(NSWindow *window) {
    if (!window || window != DPPeekDraggedWindow) return NSZeroRect;
    DPPeekDraggedWindow = nil;
    return CACurrentMediaTime() - DPPeekDraggedAt < 2 ? DPPeekDragged : NSZeroRect;
}

static BOOL DPPeekUsable(NSRect rect) { return NSWidth(rect) >= 1 && NSHeight(rect) >= 1 && isfinite(NSMinX(rect)) && isfinite(NSMinY(rect)); }

// A link with no size, or none at all, still gets a card that grows from somewhere sensible.
NSRect DPPeekLink(NSView *host, DPPeekHostInfo *info) {
    NSRect link = [host convertRect:info->sourceRect fromView:nil], card = info->expandedFrame;
    // Dia aims its Peek at the pointer, which for a dropped link is over the drop card, so the link the drag began on wins.
    NSRect dragged = DPPeekStateOf(host, NO).draggedLink;
    if (DPPeekUsable(dragged) && host.window) return [host convertRect:[host.window convertRectFromScreen:dragged] fromView:nil];
    if (DPPeekUsable(link)) return link;
    CGFloat width = MIN(80, NSWidth(card)), height = MIN(20, NSHeight(card));
    return NSMakeRect(NSMidX(card) - width / 2, NSMidY(card) - height / 2, width, height);
}

void DPPeekAway(DPPeekState *state, CGFloat away[3]) {
    CFTimeInterval elapsed = CACurrentMediaTime() - state.startedAt;
    for (int r = 0; r < 3; r++) {
        CGFloat remaining = DPPeekRemaining(elapsed, state->rowResponses[r]);
        away[r] = MAX(0, MIN(1, state.opening ? state->startAway[r] * remaining : 1 - (1 - state->startAway[r]) * remaining));
    }
}

// The card without a mesh: the same frames, as one scale and shift of the whole card.
static CAKeyframeAnimation *DPPeekZoom(CAKeyframeAnimation *timing, NSRect card, NSRect link, CGPoint anchor, DPPeekState *state) {
    NSMutableArray *frames = [NSMutableArray arrayWithCapacity:timing.keyTimes.count];
    for (NSNumber *time in timing.keyTimes) {
        CGFloat remaining = DPPeekRemaining(time.doubleValue * state.duration, state->rowResponses[1]), start = state->startAway[1];
        CGFloat away = state.opening ? start * remaining : 1 - (1 - start) * remaining;
        NSRect rect = NSMakeRect(NSMinX(card) + (NSMinX(link) - NSMinX(card)) * away, NSMinY(card) + (NSMinY(link) - NSMinY(card)) * away,
                                 NSWidth(card) + (NSWidth(link) - NSWidth(card)) * away, NSHeight(card) + (NSHeight(link) - NSHeight(card)) * away);
        CATransform3D zoom = CATransform3DIdentity;
        zoom.m11 = NSWidth(rect) / NSWidth(card);
        zoom.m22 = NSHeight(rect) / NSHeight(card);
        zoom.m41 = NSMinX(rect) - NSMinX(card) - (1 - zoom.m11) * anchor.x * NSWidth(card);
        zoom.m42 = NSMinY(rect) - NSMinY(card) - (1 - zoom.m22) * anchor.y * NSHeight(card);
        [frames addObject:[NSValue valueWithCATransform3D:zoom]];
    }
    CAKeyframeAnimation *animation = [timing copy];
    animation.keyPath = @"transform";
    animation.values = frames;
    return animation;
}

static void DPPeekAddWarp(NSView *host, DPPeekHostInfo *info, DPPeekState *state) {
    CALayer *transition = info->transition.layer;
    NSRect card = info->expandedFrame;
    BOOL genie = DPNativePeekGenie();
    CGFloat rest = state.opening ? 1 : 0, room = genie ? DPPeekShadowRoom : 0;
    DPPeekGenieSpec spec = {
        .card = card, .outer = NSInsetRect(card, -room, -room), .link = DPPeekLink(host, info), .area = host.bounds,
        .response = DPNativePeekResponse(), .radius = state.radius, .linkRadius = MAX(0, info->cornerRadius), .shadow = state.shadow,
        .genie = genie, .opening = state.opening, .flipped = !transition.geometryFlipped, .fadesShadow = YES, .skipMesh = !genie,
        .hasAwayFrom = state->startAway[0] != rest || state->startAway[1] != rest || state->startAway[2] != rest,
        .awayFrom = {state->startAway[0], state->startAway[1], state->startAway[2]}};
    NSDictionary<NSString *, CAKeyframeAnimation *> *warp = DPPeekGenieAnimations(spec);
    state.duration = warp[@"cornerRadius"].duration;
    state.startedAt = CACurrentMediaTime();
    state.cardFrame = card;
    state.areaFrame = spec.area;
    state.warp = state.opening ? DPPeekWarpOpening : DPPeekWarpClosing;
    DPPeekGenieRows(spec, state->rowResponses);
    if (genie) [transition addAnimation:warp[@"meshTransform"] forKey:@"dpPeekmeshTransform"];
    else [transition addAnimation:DPPeekZoom(warp[@"cornerRadius"], card, spec.link, transition.anchorPoint, state) forKey:@"dpPeektransform"];
    if (!state.opening) [transition addAnimation:warp[@"opacity"] forKey:@"dpPeekopacity"];
    [info->card.layer addAnimation:warp[@"cornerRadius"] forKey:@"dpPeekcornerRadius"];
    [info->container.layer addAnimation:warp[@"cornerRadius"] forKey:@"dpPeekcornerRadius"];
    [info->card.layer addAnimation:warp[@"shadowOpacity"] forKey:@"dpPeekshadowOpacity"];
}

static void DPPeekAddDim(NSView *host, DPPeekState *state, CGFloat shown) {
    DPPeekDimView *dim = DPPeekDimFor(host, state.opening);
    if (!dim) return;
    CASpringAnimation *fade = DPPeekDim(state.opening, DPNativePeekResponse());
    fade.fromValue = @(shown);
    DPWithoutAnimation(^{ dim.alphaValue = state.opening; });
    [dim.layer addAnimation:fade forKey:@"dpPeekopacity"];
}

// The transition layer is held at the card's size, plus room for its shadow while the mesh warps it. Dia can seed a close from that
// held layer, so both come from the card rather than from Dia's values, which may already include the room.
static id DPPeekTransitionValue(int key, id value, CALayer *layer, NSRect card) {
    CGFloat room = DPNativePeekGenie() ? DPPeekShadowRoom : 0;
    CGPoint anchor = layer.anchorPoint;
    if (key == DPPeekKeyBounds) return [NSValue valueWithRect:NSMakeRect(-room, -room, NSWidth(card) + 2 * room, NSHeight(card) + 2 * room)];
    if (key != DPPeekKeyPosition) return value;
    return [NSValue valueWithPoint:NSMakePoint(NSMinX(card) + anchor.x * NSWidth(card) - room * (1 - 2 * anchor.x),
                                               NSMinY(card) + anchor.y * NSHeight(card) - room * (1 - 2 * anchor.y))];
}

// A resize or the sidebar sliding while the card moves: carry on from where it is toward the card's new place.
void DPPeekRetarget(NSView *host, DPPeekHostInfo *info, DPPeekState *state) {
    NSRect was = state.cardFrame, card = info->expandedFrame;
    CGFloat away[3];
    DPPeekAway(state, away);
    memcpy(state->startAway, away, sizeof away);
    DPPeekAddWarp(host, info, state);
    CGRect rect = CGRectMake(0, 0, NSWidth(card), NSHeight(card));
    NSValue *bounds = [NSValue valueWithRect:rect], *centre = [NSValue valueWithPoint:NSMakePoint(NSMidX(rect), NSMidY(rect))];
    for (NSView *view in @[ info->transition, info->card, info->container ]) {
        CALayer *layer = view.layer;
        for (int key = DPPeekKeyPosition; key <= DPPeekKeyBounds; key++) {
            if (![layer animationForKey:DPPeekKnown[key].hold]) continue;
            id value = key == DPPeekKeyBounds ? bounds : centre;
            if (view == info->transition) value = DPPeekTransitionValue(key, value, layer, card);
            [layer addAnimation:DPPeekHold(DPPeekKnown[key].key, value, state) forKey:DPPeekKnown[key].hold];
        }
    }
    CABasicAnimation *shadow = (CABasicAnimation *)[info->card.layer animationForKey:@"dpPeekshadowPath"];
    if (![shadow isKindOfClass:CABasicAnimation.class] || NSWidth(was) < 1 || NSHeight(was) < 1) return;
    CFTypeRef shown = (__bridge CFTypeRef)shadow.toValue;
    if (!shown || CFGetTypeID(shown) != CGPathGetTypeID()) return;
    CGAffineTransform scale = CGAffineTransformMakeScale(NSWidth(card) / NSWidth(was), NSHeight(card) / NSHeight(was));
    id path = CFBridgingRelease(CGPathCreateCopyByTransformingPath((CGPathRef)shown, &scale));
    [info->card.layer addAnimation:DPPeekHold(@"shadowPath", path, state) forKey:@"dpPeekshadowPath"];
}

// Dia adds its springs one after another, so a new pass is whichever one flips open/closed or repeats a key.
static DPPeekState *DPPeekPass(NSView *host, DPPeekHostInfo *info, uint64_t bit) {
    DPPeekState *state = DPPeekStateOf(host, YES);
    // By time, since Dia clears a layer's animations before it adds the springs of the one that interrupts.
    BOOL flying = state.flying;
    if (flying && state.handled && state.opening == info->expanded && !(state.handled & bit)) {
        state.handled |= bit;
        return state;
    }
    CALayer *transition = info->transition.layer, *card = info->card.layer, *dim = DPPeekDimFor(host, NO).layer;
    CGFloat shown = (dim.presentationLayer ?: dim).opacity, away[3] = {}, opacity = 1, rest = info->expanded ? 1 : 0;
    BOOL reopening = flying && !state.opening && info->expanded;
    if (flying) DPPeekAway(state, away);
    if (reopening) opacity = (transition.presentationLayer ?: transition).opacity;
    if (info->expanded) shown = MAX(shown, DPPeekTakeGhost(host.window));
    DPPeekStripHost(host, info);
    state.handled = 0;
    state.warp = info->expanded ? DPPeekWarpOpen : DPPeekWarpClosed;
    if (info->expanded) {
        state.handoff = DPPeekHandoffIdle;
        state.hiddenAt = 0;
    }
    if (state.opening && !reopening) state.draggedLink = DPPeekTakeDragged(host.window);
    for (int r = 0; r < 3; r++) state->startAway[r] = flying ? away[r] : rest;
    if (state.opening || !state.geometryConfirmed) {
        CALayer *resting = state.opening ? card : card.presentationLayer ?: card;
        state.radius = resting.cornerRadius;
        state.shadow = resting.shadowOpacity;
        state.geometryConfirmed = state.opening;
    }
    DPPeekSync(host);
    DPPeekAddWarp(host, info, state);
    DPPeekAddDim(host, state, shown);
    if (reopening && opacity < 0.999) {
        CASpringAnimation *fade = DPPeekSpring(@"opacity", DPNativePeekResponse() * 0.5, 1);
        fade.fromValue = @(MAX(0.01, opacity));
        fade.toValue = @1;
        fade.fillMode = kCAFillModeBackwards;
        fade.preferredFrameRateRange = DPPeekFrameRate;
        [transition addAnimation:fade forKey:@"dpPeekreopenFade"];
    }
    state.handled |= bit;
    return state;
}

static int DPPeekKeyIndex(NSString *key) {
    for (int i = 0; i < DPPeekKeys; i++)
        if ([key isEqualToString:DPPeekKnown[i].key]) return i;
    return -1;
}

BOOL DPPeekIntercept(CALayer *layer, CAAnimation *animation, NSString *key) {
    if (![animation isKindOfClass:CABasicAnimation.class] || [key hasPrefix:@"dpPeek"]) return NO;
    NSView *view = [layer.delegate isKindOfClass:NSView.class] ? (NSView *)layer.delegate : nil;
    NSView *host = DPPeekHostAbove(view);
    DPPeekHostInfo info;
    if (!host || host == view || !DPPeekReadHost(host, &info) || !info.animating) return NO;
    DPPeekRole role = view == info.transition ? DPPeekRoleTransition : view == info.card ? DPPeekRoleCard : view == info.container ? DPPeekRoleContainer : DPPeekRoleNone;
    int slot = DPPeekKeyIndex(key);
    if (role == DPPeekRoleNone || slot < 0) return NO;
    CABasicAnimation *dia = (CABasicAnimation *)animation;
    DPPeekState *state = DPPeekPass(host, &info, 1ull << ((role - 1) * DPPeekKeys + slot));
    id expanded = (info.expanded ? dia.toValue : dia.fromValue) ?: [layer valueForKeyPath:key];
    BOOL radius = slot == DPPeekKeyCornerRadius;
    if (radius || slot == DPPeekKeyShadowOpacity) {
        // Dia's own value says what the card rests at, which a close can't read from the layer, already set to collapsed.
        // It sends both of them, so the warp is rebuilt once, when the second arrives.
        if (role == DPPeekRoleCard && !state.geometryConfirmed) {
            if (radius) state.radius = [expanded doubleValue];
            else state.shadow = [expanded doubleValue];
            uint64_t both = 1ull << (DPPeekKeys + DPPeekKeyCornerRadius) | 1ull << (DPPeekKeys + DPPeekKeyShadowOpacity);
            if ((state.handled & both) == both) {
                state.geometryConfirmed = YES;
                DPPeekAddWarp(host, &info, state);
            }
        }
        return YES;
    }
    if (role == DPPeekRoleTransition && slot == DPPeekKeyTransform && !DPNativePeekGenie()) return YES;
    if (role == DPPeekRoleTransition) expanded = DPPeekTransitionValue(slot, expanded, layer, info.expandedFrame);
    [layer addAnimation:DPPeekHold(key, expanded, state) forKey:DPPeekKnown[slot].hold];
    return YES;
}
