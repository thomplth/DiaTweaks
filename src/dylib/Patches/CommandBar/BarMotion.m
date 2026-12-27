#import "BarMotion.h"
#import <QuartzCore/QuartzCore.h>

static const CFTimeInterval DPOpenFade = 0.12, DPOpenGrow = 0.2, DPCloseFade = 0.12;

@interface DPFadingPicture : NSView
@end

@implementation DPFadingPicture
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

static BOOL DPMoves(NSView *view) {
    return view.layer && view.window && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

// AppKit anchors a view's layer at its corner, so a plain scale would pull the view toward that corner.
static CATransform3D DPScaledAbout(CALayer *layer, CGPoint center, CGFloat scale) {
    CGPoint held = [layer convertPoint:center toLayer:layer.superlayer];
    CGFloat x = held.x - layer.position.x, y = held.y - layer.position.y;
    return CATransform3DConcat(CATransform3DMakeScale(scale, scale, 1), CATransform3DMakeTranslation(x * (1 - scale), y * (1 - scale), 0));
}

static CGPoint DPMiddle(CALayer *layer) { return CGPointMake(CGRectGetMidX(layer.bounds), CGRectGetMidY(layer.bounds)); }

static CABasicAnimation *DPChange(NSString *key, id from, id to, CFTimeInterval duration) {
    CABasicAnimation *change = [CABasicAnimation animationWithKeyPath:key];
    change.fromValue = from;
    change.toValue = to;
    change.duration = duration;
    change.fillMode = kCAFillModeBackwards;  // A frame can be drawn just before the change begins, and would show its end.
    change.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    return change;
}

// Starts from how much of the layer already shows, so a bar opened again while it fades doesn't blink.
static void DPGrowIn(CALayer *layer, CGFloat scale, float shown, CFTimeInterval fade, CFTimeInterval grow) {
    CATransform3D start = DPScaledAbout(layer, DPMiddle(layer), scale + (1 - scale) * shown);
    CABasicAnimation *growing = DPChange(@"transform", @(start), @(CATransform3DIdentity), grow);
    growing.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.2:0.8:0.2:1];
    [layer addAnimation:growing forKey:@"dp.grow"];
    [layer addAnimation:DPChange(@"opacity", @(shown), @1, fade) forKey:@"dp.fade"];
}

static float DPShown(CALayer *layer) {
    CALayer *onScreen = layer.presentationLayer;
    return onScreen ? onScreen.opacity : layer.opacity;
}

static void DPFadeOut(CALayer *layer, float shown, CFTimeInterval duration, void (^done)(void)) {
    [CATransaction begin];
    CATransaction.disableActions = YES;
    CATransaction.completionBlock = done;
    layer.opacity = 0;
    [layer addAnimation:DPChange(@"opacity", @(shown), @0, duration) forKey:@"dp.fade"];
    [CATransaction commit];
}

static NSView *DPPictureOf(NSView *view) {
    NSBitmapImageRep *drawn = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    if (!drawn) return nil;
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:drawn];
    NSView *picture = [[DPFadingPicture alloc] initWithFrame:view.frame];
    picture.wantsLayer = YES;
    picture.layer.contents = (__bridge id)drawn.CGImage;
    picture.shadow = view.shadow;
    return picture;
}

#pragma mark Opening and closing

static char DPFadingKey;

static NSArray<NSView *> *DPBackdrops(DPCommandBarOverlay *overlay) {
    NSMutableArray<NSView *> *backdrops = [NSMutableArray new];
    if (overlay.shade) [backdrops addObject:overlay.shade];
    if (overlay.windowBlur) [backdrops addObject:overlay.windowBlur];
    return backdrops;
}

static float DPTakeOverFading(NSView *content) {
    NSArray<NSView *> *fading = DPGet(content, &DPFadingKey);
    DPSet(content, &DPFadingKey, nil);
    float shown = fading ? DPShown(fading.firstObject.layer) : 0;
    [fading makeObjectsPerformSelector:@selector(removeFromSuperview)];
    return shown;
}

void DPBarAppear(DPCommandBarOverlay *overlay) {
    NSView *panel = overlay.panel;
    float shown = DPTakeOverFading(overlay.superview);
    overlay.wantsLayer = panel.wantsLayer = YES;  // Dia is still mounting the bar, and AppKit makes its layers only when it first draws.
    if (!panel || !DPMoves(panel)) return;
    DPGrowIn(panel.layer, 0.97, shown, DPOpenFade, DPOpenGrow);
    for (NSView *backdrop in DPBackdrops(overlay)) [backdrop.layer addAnimation:DPChange(@"opacity", @(shown), @1, DPOpenGrow) forKey:@"dp.fade"];
}

// Closing takes the bar's own views apart at once, so a picture of it is what fades.
void DPBarLeave(DPCommandBarOverlay *overlay) {
    NSView *panel = overlay.panel, *content = overlay.superview, *blur = overlay.windowBlur;
    if (!content || panel.superview != overlay || overlay.isHiddenOrHasHiddenAncestor || !overlay.alphaValue || !DPMoves(panel)) return;
    NSView *picture = DPPictureOf(panel);
    if (!picture) return;
    DPTakeOverFading(content);
    NSArray<NSView *> *fading = [@[ picture ] arrayByAddingObjectsFromArray:DPBackdrops(overlay)];
    NSMutableArray<NSNumber *> *shown = [NSMutableArray arrayWithObject:@(DPShown(panel.layer))];
    for (NSView *backdrop in DPBackdrops(overlay)) [shown addObject:@(DPShown(backdrop.layer))];
    overlay.shade = overlay.windowBlur = nil;
    if (blur) {
        blur.frame = [content convertRect:blur.frame fromView:overlay];
        [content addSubview:blur positioned:NSWindowAbove relativeTo:overlay];
    }
    picture.frame = [content convertRect:panel.frame fromView:overlay];
    [content addSubview:picture positioned:NSWindowAbove relativeTo:blur ?: overlay];
    DPSet(content, &DPFadingKey, fading);
    __weak NSView *weakContent = content;
    [fading enumerateObjectsUsingBlock:^(NSView *view, NSUInteger i, BOOL *stop) {
        DPFadeOut(view.layer, shown[i].floatValue, DPCloseFade, ^{
            [view removeFromSuperview];
            if (DPGet(weakContent, &DPFadingKey) == fading) DPSet(weakContent, &DPFadingKey, nil);
        });
    }];
}

#pragma mark Entering and leaving a site

// Arc's own arc_commandBarBounce: a spring toward 95% cut off after 0.1 s and played back, so the bar dips by about 1%.
void DPBounce(NSView *view) {
    if (!DPMoves(view)) return;
    CASpringAnimation *bounce = [CASpringAnimation animationWithKeyPath:@"transform"];
    bounce.fromValue = @(CATransform3DIdentity);
    bounce.toValue = @(DPScaledAbout(view.layer, DPMiddle(view.layer), 0.95));
    bounce.stiffness = 80.57;
    bounce.damping = 16.16;
    bounce.duration = 0.1;
    bounce.autoreverses = YES;
    [view.layer addAnimation:bounce forKey:@"dp.bounce"];
}

void DPPopIn(NSView *view) {
    if (DPMoves(view)) DPGrowIn(view.layer, 0.8, 0, 0.1, 0.2);
}

void DPFadeAway(NSView *view) {
    NSView *picture = DPMoves(view) ? DPPictureOf(view) : nil;
    if (picture) [view.superview addSubview:picture positioned:NSWindowAbove relativeTo:view];
    [view removeFromSuperview];
    if (picture) DPFadeOut(picture.layer, 1, DPCloseFade, ^{ [picture removeFromSuperview]; });
}

void DPFlash(CALayer *layer, NSString *key, NSColor *from) {
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
    [layer addAnimation:DPChange(key, (__bridge id)from.CGColor, [layer valueForKeyPath:key], 0.4) forKey:[@"dp.flash." stringByAppendingString:key]];
}

void DPPlaceGlow(CALayer *glow, NSView *card) {
    [CATransaction begin];
    CATransaction.disableActions = YES;
    glow.frame = [card.layer convertRect:card.layer.bounds toLayer:glow.superlayer];
    [CATransaction commit];
}

// It goes below the bar's container rather than in it, whose own shadow would otherwise outline the glow in black.
CALayer *DPGlowBehind(NSView *card, NSColor *color) {
    CALayer *container = card.superview.layer;
    if (!container.superlayer || !DPMoves(card)) return nil;
    CALayer *glow = [CALayer layer];
    glow.backgroundColor = glow.shadowColor = color.CGColor;
    glow.cornerRadius = card.layer.cornerRadius;
    glow.cornerCurve = card.layer.cornerCurve;
    glow.shadowOffset = CGSizeZero;
    glow.shadowOpacity = 1;
    [container.superlayer insertSublayer:glow below:container];
    DPPlaceGlow(glow, card);
    [glow addAnimation:DPChange(@"shadowRadius", @8, @90, 1.2) forKey:@"dp.spread"];
    DPFadeOut(glow, 1, 1.2, ^{ [glow removeFromSuperlayer]; });
    return glow;
}
