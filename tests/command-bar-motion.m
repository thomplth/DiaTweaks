#import "Patches/CommandBar/BarMotion.m"
#import "runloop.h"
#import <objc/runtime.h>

@implementation DPCommandBarOverlay
- (NSView *)viewUnder:(NSPoint)point { return nil; }
- (BOOL)isFlipped { return YES; }
@end

static int failures;
static BOOL gReduceMotion;

static void check(const char *what, BOOL ok) {
    if (!ok) printf("FAIL: %s\n", what), failures++;
}

static BOOL DPFakeReduceMotion(id self, SEL _cmd) { return gReduceMotion; }

static NSView *DPLayered(NSRect frame) {
    NSView *view = [[NSView alloc] initWithFrame:frame];
    view.wantsLayer = YES;
    return view;
}

static DPCommandBarOverlay *DPOpenBar(NSWindow *window) {
    NSView *content = window.contentView;
    content.subviews = @[];
    DPCommandBarOverlay *overlay = [[DPCommandBarOverlay alloc] initWithFrame:content.bounds];
    overlay.wantsLayer = YES;
    NSView *panel = DPLayered(NSMakeRect(100, 150, 400, 60)), *blur = [[DPFadingPicture alloc] initWithFrame:content.bounds], *shade = [[DPFadingPicture alloc] initWithFrame:content.bounds];
    blur.wantsLayer = shade.wantsLayer = YES;
    [content addSubview:shade];
    [content addSubview:overlay];
    [overlay addSubview:blur];
    [overlay addSubview:panel];
    overlay.host = window;
    overlay.panel = panel;
    overlay.shade = shade;
    overlay.windowBlur = blur;
    [window displayIfNeeded];
    return overlay;
}

static void checkAppear(NSWindow *window) {
    DPCommandBarOverlay *overlay = DPOpenBar(window);
    DPBarAppear(overlay);
    check("an opening bar fades and grows", overlay.panel.layer.animationKeys.count == 2);
    check("its backdrop fades in with it", overlay.shade.layer.animationKeys.count == 1 && overlay.windowBlur.layer.animationKeys.count == 1);
    check("a blur over the whole window keeps its size", ![overlay.windowBlur.layer animationForKey:@"dp.grow"] && !overlay.layer.animationKeys.count);
    for (NSString *key in overlay.panel.layer.animationKeys)
        check("an opening bar can't show whole in a frame drawn before it starts to fade in", [[overlay.panel.layer animationForKey:key].fillMode isEqual:kCAFillModeBackwards]);
    check("an opening bar is already in place", overlay.alphaValue == 1 && CATransform3DIsIdentity(overlay.panel.layer.transform));
}

static void checkAppearWhileMounting(NSWindow *window) {
    NSView *content = window.contentView;
    content.subviews = @[];
    DPCommandBarOverlay *overlay = [[DPCommandBarOverlay alloc] initWithFrame:content.bounds];
    NSView *panel = [[NSView alloc] initWithFrame:NSMakeRect(100, 150, 400, 60)];
    overlay.panel = panel;
    [content addSubview:overlay];
    [overlay addSubview:panel];
    DPBarAppear(overlay);
    [window displayIfNeeded];
    CABasicAnimation *growing = (CABasicAnimation *)[panel.layer animationForKey:@"dp.grow"];
    CATransform3D start = [growing.fromValue CATransform3DValue];
    check("a bar opens smoothly before AppKit has built its layer", panel.layer.animationKeys.count == 2);
    check("it still grows from its own middle", fabs(start.m41 / (1 - start.m11) + panel.layer.position.x - 300) < 0.01 && fabs(start.m42 / (1 - start.m22) + panel.layer.position.y - 180) < 0.01);
}

static void checkLeave(NSWindow *window) {
    DPCommandBarOverlay *overlay = DPOpenBar(window);
    NSView *content = window.contentView, *shade = overlay.shade, *blur = overlay.windowBlur, *panel = overlay.panel;
    DPBarLeave(overlay);
    [overlay removeFromSuperview];
    check("a closing bar lets go of its backdrop at once", !overlay.shade && !overlay.windowBlur);
    check("a picture of the bar stays to fade out", content.subviews.count == 3 && NSEqualRects(content.subviews.lastObject.frame, NSMakeRect(100, 190, 400, 60)));
    check("the bar itself isn't part of it", panel.superview == overlay);
    check("clicks go through a bar that's fading out", [content hitTest:NSMakePoint(300, 220)] == content);
    check("what faded out is removed", DPPumpUntil(^BOOL { return content.subviews.count == 0; }) && !shade.superview && !blur.superview);
}

static void checkReopening(NSWindow *window) {
    DPCommandBarOverlay *overlay = DPOpenBar(window);
    NSView *content = window.contentView;
    DPBarLeave(overlay);
    overlay.hidden = YES;
    check("a closed bar is still fading out", content.subviews.count == 4);
    overlay.hidden = NO;
    DPBarAppear(overlay);
    check("a bar that opens again isn't covered by the one fading out", content.subviews.count == 1 && content.subviews.firstObject == overlay);
}

static void checkClosingWhileOpening(NSWindow *window) {
    float shown = 0, from = 1;
    // A stalled runner can skip past the whole fade, so it gets several tries at catching one halfway.
    for (int tries = 0; tries < 20 && !(shown > 0.05 && shown < 0.9); tries++) {
        DPCommandBarOverlay *overlay = DPOpenBar(window);
        DPBarAppear(overlay);
        NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:0.5];
        do {
            [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
            shown = overlay.panel.layer.presentationLayer ? overlay.panel.layer.presentationLayer.opacity : 0;
        } while (shown <= 0.05 && limit.timeIntervalSinceNow > 0);
        DPBarLeave(overlay);
        CABasicAnimation *fade = (CABasicAnimation *)[window.contentView.subviews.lastObject.layer animationForKey:@"dp.fade"];
        from = [fade.fromValue floatValue];
    }
    check("a bar closed while it opens fades from where it was", shown > 0.05 && shown < 0.9 && from < 1 && from >= shown - 0.01);
}

static void checkHiddenBarLeaves(NSWindow *window) {
    DPCommandBarOverlay *overlay = DPOpenBar(window);
    overlay.hidden = YES;
    NSUInteger before = window.contentView.subviews.count;
    DPBarLeave(overlay);
    check("a bar made out of sight leaves without a trace", window.contentView.subviews.count == before);
}

static void checkReducedMotion(NSWindow *window) {
    gReduceMotion = YES;
    DPCommandBarOverlay *overlay = DPOpenBar(window);
    NSUInteger before = window.contentView.subviews.count;
    DPBarAppear(overlay);
    DPBarLeave(overlay);
    DPBounce(overlay.panel);
    DPPopIn(overlay.panel);
    check("with Reduce Motion nothing moves", !overlay.panel.layer.animationKeys.count && !overlay.shade.layer.animationKeys.count);
    check("with Reduce Motion no picture stays", window.contentView.subviews.count == before);
    check("with Reduce Motion nothing glows", !DPGlowBehind(overlay.panel, NSColor.redColor));
    NSView *panel = overlay.panel;
    DPFadeAway(panel);
    check("with Reduce Motion a view goes at once", !panel.superview && overlay.subviews.count == 1);
    gReduceMotion = NO;
}

static void checkGlow(NSWindow *window) {
    DPCommandBarOverlay *overlay = DPOpenBar(window);
    NSView *card = DPLayered(overlay.panel.bounds);
    [overlay.panel addSubview:card];
    [window displayIfNeeded];
    CALayer *glow = DPGlowBehind(card, NSColor.redColor);
    NSArray<CALayer *> *layers = overlay.layer.sublayers;
    check("a glow sits behind the bar", glow && [layers indexOfObject:glow] < [layers indexOfObject:overlay.panel.layer]);
    check("a glow is as large as the bar", CGRectEqualToRect(glow.frame, [overlay.panel.layer frame]));
    overlay.panel.frame = NSMakeRect(100, 150, 400, 200);
    card.frame = overlay.panel.bounds;
    DPPlaceGlow(glow, card);
    check("a glow follows a bar that grows", CGRectEqualToRect(glow.frame, [overlay.panel.layer frame]));
    check("a glow burns out", DPPumpUntil(^BOOL { return !glow.superlayer; }));
}

static void checkBounce(NSWindow *window) {
    DPCommandBarOverlay *overlay = DPOpenBar(window);
    DPBounce(overlay.panel);
    CASpringAnimation *bounce = (CASpringAnimation *)[overlay.panel.layer animationForKey:overlay.panel.layer.animationKeys.firstObject];
    check("a bounce goes in and comes back", bounce.autoreverses && fabs(bounce.duration - 0.1) < 0.001);
    CGPoint middle = CGPointMake(200, 30);
    CGPoint moved = CGPointApplyAffineTransform(middle, CATransform3DGetAffineTransform([bounce.toValue CATransform3DValue]));
    CGSize anchor = CGSizeMake(overlay.panel.layer.anchorPoint.x * 400, overlay.panel.layer.anchorPoint.y * 60);
    CGPoint fromAnchor = CGPointApplyAffineTransform(CGPointMake(middle.x - anchor.width, middle.y - anchor.height), CATransform3DGetAffineTransform([bounce.toValue CATransform3DValue]));
    check("a bounce keeps the middle where it is", fabs(fromAnchor.x + anchor.width - 200) < 0.01 && fabs(fromAnchor.y + anchor.height - 30) < 0.01 && moved.x != 0);
    NSView *leaving = DPLayered(NSMakeRect(20, 30, 10, 10));
    [overlay addSubview:leaving];
    DPFadeAway(leaving);
    NSView *picture = overlay.subviews.lastObject;
    check("only a picture of a view fades, so nothing in it can still be used", !leaving.superview && [picture isKindOfClass:DPFadingPicture.class] && NSEqualRects(picture.frame, NSMakeRect(20, 30, 10, 10)));
    check("the picture is removed when it's done", DPPumpUntil(^BOOL { return !picture.superview; }));
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        method_setImplementation(class_getInstanceMethod(NSWorkspace.class, @selector(accessibilityDisplayShouldReduceMotion)), (IMP)DPFakeReduceMotion);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-3000, -3000, 600, 400) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        window.contentView.wantsLayer = YES;
        [window orderBack:nil];
        checkAppear(window);
        checkAppearWhileMounting(window);
        checkLeave(window);
        checkReopening(window);
        checkClosingWhileOpening(window);
        checkHiddenBarLeaves(window);
        checkReducedMotion(window);
        checkGlow(window);
        checkBounce(window);
        puts(failures ? "command bar motion: failed" : "command bar motion: ok");
        return failures != 0;
    }
}
