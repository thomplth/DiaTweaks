#import "Patches/PeekAnimation/PeekAnimation.h"
#import "runloop.h"
#import "watchdog.h"
#import "peek-classes.h"
#import <objc/message.h>

static int failures;

#define CHECK(cond, ...) do { if (!(cond)) { printf("FAIL: %s\n", [NSString stringWithFormat:@__VA_ARGS__].UTF8String); failures++; } } while (0)

NSArray<DPPeekCard *> *DPPeekAllCards(NSWindow *window) { return @[]; }
CATransform3D DPPeekScaled(NSView *view, CGFloat scale) { return CATransform3DMakeScale(scale, scale, 1); }
@implementation DPPeekCard
- (NSRect)cardFrame { return self.bounds; }
- (void)close:(DPPeekExit)exit {}
- (void)handOverTo:(NSView *)destination attach:(void (^)(void))attach {}
@end

// AppKit sets a flipped view's layer back to unflipped once it has no flipped children, and the warp reads which it is.
@interface DPTestFlippedLayer : CALayer
@end
@implementation DPTestFlippedLayer
- (BOOL)isGeometryFlipped { return YES; }
- (void)setGeometryFlipped:(BOOL)flipped {}
@end

@interface DPTestFlipped : NSView
@end
@implementation DPTestFlipped
- (BOOL)isFlipped { return YES; }
- (CALayer *)makeBackingLayer { return [DPTestFlippedLayer layer]; }
@end

@interface DPTestPeekHostView : NSView {
  @public
#ifdef DP_TEST_DIA_161
    NSView *$__lazy_storage_$_transitionView, *$__lazy_storage_$_cardView, *$__lazy_storage_$_contentContainerView, *$__lazy_storage_$_transitionSourceImageView,
        *contentView;
    NSRect expandedFrame, sourceRectInWindow;
    CGFloat sourceCornerRadius, dismissalProgress;
    NSInteger animationGeneration;
    BOOL isExpanded, isAnimating;
#else
    NSView *transitionView, *cardView, *contentContainerView, *transitionSourceImageView, *contentView;
    NSRect expandedFrame, sourceRectInWindow;
    CGFloat sourceCornerRadius, dismissalProgress;
    NSInteger animationGeneration;
    BOOL expanded, isAnimating;
#endif
}
@end

static int gLayouts, gUpdates;

@implementation DPTestPeekHostView
- (BOOL)isFlipped { return YES; }
- (void)layout { gLayouts++; [super layout]; }
- (void)updateLayer { gUpdates++; }
@end

@interface DPTestPeekViewController : NSViewController {
  @public
    BOOL hasPresented, isDismissing;
}
@end
@implementation DPTestPeekViewController
- (void)removeFromParentViewController { [super removeFromParentViewController]; }
@end

typedef DPTestPeekHostView Host;
typedef DPTestPeekViewController Controller;

// Dia's scripting as the Peek tweaks read it: the application delegate lists windows by their identifier, each with the tab in front.
@interface DPScriptTabMock : NSObject
@property (nonatomic, copy) NSString *tabId;
@end
@implementation DPScriptTabMock
@end

@interface DPScriptWindowMock : NSObject
@property (nonatomic, copy) NSString *windowId;
@property (nonatomic, strong) DPScriptTabMock *activeTab;
@end
@implementation DPScriptWindowMock
@end

@interface DPScriptAppMock : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSArray *appleScriptWindows;
@end
@implementation DPScriptAppMock
@end

static DPScriptAppMock *gScriptApp;

static DPScriptWindowMock *Script(NSWindow *window, NSString *activeTab) {
    window.identifier = [NSString stringWithFormat:@"peek-window-%p", window];
    DPScriptWindowMock *script = [DPScriptWindowMock new];
    script.windowId = window.identifier;
    script.activeTab = [DPScriptTabMock new];
    script.activeTab.tabId = activeTab;
    gScriptApp = [DPScriptAppMock new];
    gScriptApp.appleScriptWindows = @[ [DPScriptWindowMock new], script ];
    NSApp.delegate = gScriptApp;
    return script;
}

static void NoScripting(void) {
    NSApp.delegate = nil;
    gScriptApp = nil;
}

static const CGFloat kWidth = 800, kHeight = 560, kPad = DPPeekShadowRoom;
static NSRect gLink;  // The link rectangle in host coordinates, for the host being driven.
static BOOL gSeedFromPresentation;  // Dia seeds a close from the layer as it looks, so one cutting an open short starts from our held layer.
static BOOL gClearFirst;  // and it clears the layers' animations before it adds its own.
static int gMeshAdds;

static NSString *Key(NSString *role, NSString *key) { return [NSString stringWithFormat:@"%@.%@", role, key]; }

static CALayer *Layer(Host *host, NSString *role) {
    NSView *view = [role isEqual:@"T"] ? DPTestHostTransition(host) : [role isEqual:@"C"] ? DPTestHostCard(host)
                 : [role isEqual:@"X"] ? DPTestHostContainer(host) : DPTestHostSource(host);
    return view.layer;
}

static NSValue *PointValue(CGFloat x, CGFloat y) { return [NSValue valueWithPoint:NSMakePoint(x, y)]; }
static NSValue *RectValue(CGFloat x, CGFloat y, CGFloat w, CGFloat h) { return [NSValue valueWithRect:NSMakeRect(x, y, w, h)]; }
static id Path(CGFloat w, CGFloat h) { return CFBridgingRelease(CGPathCreateWithRect(CGRectMake(0, 0, w, h), NULL)); }

// What Dia sets and animates for one state, keyed role.keyPath, like the live dump of Dia 1.59.0 (91596).
static NSDictionary<NSString *, id> *DiaValues(Host *host, BOOL expanded) {
    NSRect frame = host->expandedFrame;
    CGFloat w = NSWidth(frame), h = expanded ? NSHeight(frame) : NSWidth(frame) * NSHeight(gLink) / NSWidth(gLink), s = NSWidth(gLink) / w;
    CATransform3D collapsed = CATransform3DIdentity;
    collapsed.m11 = collapsed.m22 = s;
    collapsed.m41 = NSMidX(gLink) - NSMidX(frame);
    collapsed.m42 = NSMidY(gLink) - (NSMinY(frame) + h / 2);
    CGFloat radius = expanded ? 12 : 12 / s;
    return @{
        Key(@"T", @"transform") : [NSValue valueWithCATransform3D:expanded ? CATransform3DIdentity : collapsed],
        Key(@"C", @"shadowPath") : Path(w, h),
        Key(@"C", @"shadowOpacity") : @(expanded ? 0.25 : 0),
        Key(@"C", @"shadowRadius") : @22,
        Key(@"C", @"shadowOffset") : [NSValue valueWithSize:NSMakeSize(0, 14)],
        Key(@"C", @"cornerRadius") : @(radius),
        Key(@"X", @"cornerRadius") : @(radius),
        Key(@"T", @"position") : PointValue(NSMidX(frame), NSMinY(frame) + h / 2),
        Key(@"T", @"bounds") : RectValue(0, 0, w, h),
        Key(@"C", @"position") : PointValue(w / 2, h / 2),
        Key(@"C", @"bounds") : RectValue(0, 0, w, h),
        Key(@"X", @"position") : PointValue(w / 2, h / 2),
        Key(@"X", @"bounds") : RectValue(0, 0, w, h),
        Key(@"S", @"position") : PointValue(w / 2, NSHeight(frame) / 2),
        Key(@"S", @"bounds") : RectValue(0, 0, w, NSHeight(frame)),
        Key(@"S", @"opacity") : @(expanded ? 0 : 1),
    };
}

static NSArray<NSString *> *DiaOrder(void) {
    return @[ @"T.transform", @"C.shadowPath", @"C.shadowOpacity", @"C.shadowRadius", @"C.shadowOffset", @"C.cornerRadius", @"X.cornerRadius",
              @"T.position", @"T.bounds", @"C.position", @"C.bounds", @"X.position", @"X.bounds", @"S.position", @"S.bounds", @"S.opacity" ];
}

static void DiaSetModel(Host *host, BOOL expanded) {
    NSDictionary *values = DiaValues(host, expanded);
    for (NSString *role in @[ @"T", @"C", @"X", @"S" ]) Layer(host, role).anchorPoint = CGPointMake(0.5, 0.5);  // AppKit puts it back on every layout.
    for (NSString *name in DiaOrder()) {
        NSArray<NSString *> *parts = [name componentsSeparatedByString:@"."];
        [Layer(host, parts[0]) setValue:values[name] forKeyPath:parts[1]];
    }
}

// Dia's setExpanded: the model changes first, then each spring runs from the old value to the new one, in one transaction whose completion ends the animation.
static void DiaSetExpanded(Host *host, BOOL expanded, BOOL reduceMotion, void (^completion)(void)) {
    if (DPTestHostExpanded(host) == expanded) return;
    NSMutableDictionary *from = [DiaValues(host, !expanded) mutableCopy];
    NSDictionary *to = DiaValues(host, expanded);
    CALayer *shown = Layer(host, @"T").presentationLayer;
    if (gSeedFromPresentation && shown) {
        from[@"T.position"] = [NSValue valueWithPoint:shown.position];
        from[@"T.bounds"] = [NSValue valueWithRect:shown.bounds];
    }
    if (gClearFirst)
        for (NSString *role in @[ @"T", @"C", @"X", @"S" ]) [Layer(host, role) removeAllAnimations];
    [CATransaction begin];
    DPTestHostExpanded(host) = expanded;
    if (reduceMotion) {
        DiaSetModel(host, expanded);
        [CATransaction commit];
        [host layoutSubtreeIfNeeded];
        host.needsLayout = YES;
        [host layoutSubtreeIfNeeded];
        if (completion) completion();
        return;
    }
    host->isAnimating = YES;
    NSInteger generation = ++host->animationGeneration;
    [CATransaction setCompletionBlock:^{
        if (host->animationGeneration != generation) return;  // Dia ignores the end of an animation another has since replaced.
        host->isAnimating = NO;
        if (completion) completion();
    }];
    DiaSetModel(host, expanded);
    for (NSString *name in DiaOrder()) {
        NSArray<NSString *> *parts = [name componentsSeparatedByString:@"."];
        BOOL fade = [name isEqual:@"S.opacity"];
        CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:parts[1]];
        spring.mass = 1;
        spring.stiffness = fade ? 2630.798 : expanded ? 657.7 : 779.821;
        spring.damping = fade ? 97.453 : expanded ? 44.367 : 49.986;
        spring.fromValue = from[name];
        spring.toValue = to[name];
        spring.duration = spring.settlingDuration;
        spring.fillMode = fade ? kCAFillModeBoth : kCAFillModeRemoved;
        [Layer(host, parts[0]) addAnimation:spring forKey:parts[1]];
    }
    [CATransaction commit];
}

static Host *MakeHost(NSWindow *window, NSRect sourceInWindow, BOOL collapse) {
    Host *host = [[Host alloc] initWithFrame:NSMakeRect(0, 40, 1000, 600)];
    host.wantsLayer = YES;
    host->expandedFrame = NSMakeRect(100, 0, kWidth, kHeight);
    host->sourceRectInWindow = sourceInWindow;
    host->sourceCornerRadius = 9;
    DPTestHostTransition(host) = [[DPTestFlipped alloc] initWithFrame:host->expandedFrame];
    DPTestHostCard(host) = [[DPTestFlipped alloc] initWithFrame:NSMakeRect(0, 0, kWidth, kHeight)];
    DPTestHostContainer(host) = [[DPTestFlipped alloc] initWithFrame:NSMakeRect(0, 0, kWidth, kHeight)];
    DPTestHostSource(host) = [[DPTestFlipped alloc] initWithFrame:NSMakeRect(0, 0, kWidth, kHeight)];
    host->contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kWidth, kHeight)];
    NSArray<NSView *> *chain = @[ DPTestHostTransition(host), DPTestHostCard(host), DPTestHostContainer(host) ];
    NSView *parent = host;
    for (NSView *view in chain) {
        view.wantsLayer = YES;
        [parent addSubview:view];
        parent = view;
    }
    for (NSView *view in @[ DPTestHostSource(host), host->contentView ]) {
        view.wantsLayer = YES;
        [DPTestHostContainer(host) addSubview:view];
    }
    [window.contentView addSubview:host];
    for (NSString *role in @[ @"T", @"C", @"X", @"S" ]) Layer(host, role).anchorPoint = CGPointMake(0.5, 0.5);
    gLink = [host convertRect:sourceInWindow fromView:nil];
    if (collapse) DiaSetModel(host, NO);
    return host;
}

@interface DPTestWindow : NSWindow
@end
@implementation DPTestWindow
- (BOOL)isVisible { return YES; }
@end

static NSWindow *MakeWindow(void) {
    NSWindow *window = [[DPTestWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 1000, 640) styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    return window;
}

static NSArray<NSString *> *OurKeys(CALayer *layer) {
    NSMutableArray *keys = [NSMutableArray new];
    for (NSString *key in layer.animationKeys)
        if ([key hasPrefix:@"dpPeek"]) [keys addObject:key];
    return keys;
}

static NSUInteger OurCount(Host *host) {
    NSUInteger count = 0;
    for (NSString *role in @[ @"T", @"C", @"X", @"S" ]) count += OurKeys(Layer(host, role)).count;
    return count + OurKeys(DPPeekDimFor(host, NO).layer).count;
}

static NSUInteger DiaCount(Host *host) {
    NSUInteger count = 0;
    for (NSString *name in DiaOrder()) {
        NSArray<NSString *> *parts = [name componentsSeparatedByString:@"."];
        if ([[Layer(host, parts[0]) animationForKey:parts[1]] isKindOfClass:CASpringAnimation.class]) count++;
    }
    return count;
}

static CAKeyframeAnimation *Keyframes(CALayer *layer, NSString *key) {
    CAAnimation *animation = [layer animationForKey:key];
    return [animation isKindOfClass:CAKeyframeAnimation.class] ? (CAKeyframeAnimation *)animation : nil;
}

static CABasicAnimation *Basic(CALayer *layer, NSString *key) {
    CAAnimation *animation = [layer animationForKey:key];
    return [animation isKindOfClass:CABasicAnimation.class] ? (CABasicAnimation *)animation : nil;
}

static void Settle(void) { DPDrainMainQueue(0.05); }

// Pumps the run loop in 2ms slices until the animation is exactly where a mid-flight check needs it, so a runner that stalls neither overshoots the window nor cuts it short.
static BOOL PumpMidFlight(NSTimeInterval limit, BOOL (^ready)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:limit];
    while (!ready() && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
    return ready();
}

static CGFloat Alpha(CGColorRef color) { return color ? CGColorGetAlpha(color) : -1; }

static void SetDefault(NSString *key, id value) {
    if (value) [DPSettingsDefaults() setObject:value forKey:key];
    else [DPSettingsDefaults() removeObjectForKey:key];
}

static double WarpTime(Host *host) { return Keyframes(Layer(host, @"C"), @"dpPeekcornerRadius").duration; }

// Where Dia's open and close lands, as the three open states: the open springs are removed on completion, the close springs are not.
static void OpenAndSettle(Host *host) {
    __block BOOL done = NO;
    DiaSetExpanded(host, YES, NO, ^{ done = YES; });
    CHECK(DPPumpUntil(^BOOL { return done; }), "Dia's open completion fires");
    Settle();
}

static void TestInterrupted(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    NSRect padded = NSMakeRect(-kPad, -kPad, kWidth + 2 * kPad, kHeight + 2 * kPad);
    for (int clears = 0; clears < 2; clears++) {
        Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
        DiaSetExpanded(host, YES, NO, nil);
        PumpMidFlight(2, ^BOOL {
            CALayer *p = DPPeekDimFor(host, NO).layer.presentationLayer;
            return p && p.opacity > 0.08;
        });
        CHECK(host->isAnimating && Basic(Layer(host, @"T"), @"dpPeekbounds"), "the open is still running");
        gSeedFromPresentation = YES;
        gClearFirst = clears;
        __block BOOL closed = NO;
        DiaSetExpanded(host, NO, NO, ^{ closed = YES; });
        gSeedFromPresentation = gClearFirst = NO;
        CHECK(NSEqualRects([Basic(Layer(host, @"T"), @"dpPeekbounds").fromValue rectValue], padded),
              "a close that cuts an open short pads the card once, whether or not Dia cleared our holds first, got %@",
              NSStringFromRect([Basic(Layer(host, @"T"), @"dpPeekbounds").fromValue rectValue]));
        CHECK(NSEqualPoints([Basic(Layer(host, @"T"), @"dpPeekposition").fromValue pointValue], NSMakePoint(NSMidX(host->expandedFrame), NSMidY(host->expandedFrame))),
              "and keeps its position");
        CHECK(DPPumpUntil(^BOOL { return closed; }), "the close completes");
        [host removeFromSuperview];
    }
    [window close];
}

static void TestUnseen(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), NO);
    DPTestHostExpanded(host) = YES;
    DiaSetModel(host, YES);
    DiaSetExpanded(host, NO, NO, nil);
    CAKeyframeAnimation *radius = Keyframes(Layer(host, @"C"), @"dpPeekcornerRadius"), *shadow = Keyframes(Layer(host, @"C"), @"dpPeekshadowOpacity");
    CHECK(fabs([radius.values.firstObject doubleValue] - 12) < 1e-9 && fabs([shadow.values.firstObject doubleValue] - 0.25) < 1e-9,
          "a Peek the tweak never saw open still closes from Dia's own resting corners and shadow");
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "and completes");
    [window close];
}

static void TestOff(void) {
    DPPeekAnimation.on = NO;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    NSUInteger subviews = host.subviews.count;
    __block BOOL opened = NO;
    DiaSetExpanded(host, YES, NO, ^{ opened = YES; });
    CHECK(DiaCount(host) == 16 && OurCount(host) == 0, "with the tweak off Dia's 16 springs stay and none of ours appear, got %lu and %lu", (unsigned long)DiaCount(host), (unsigned long)OurCount(host));
    CHECK(DPPumpUntil(^BOOL { return opened; }) && host->isAnimating == NO, "Dia's open completes on its own springs");
    [host layout];
    host.needsDisplay = YES;
    [host updateLayer];
    CHECK(host.subviews.count == subviews && !DPPeekDimFor(host, NO), "with the tweak off no backdrop is added");
    __block BOOL closed = NO;
    DiaSetExpanded(host, NO, NO, ^{ closed = YES; });
    CHECK(DiaCount(host) == 16 && OurCount(host) == 0, "a close leaves Dia's springs alone too");
    CHECK(DPPumpUntil(^BOOL { return closed; }), "Dia's close completes on its own springs");
    CALayer *above = host.layer.superlayer;
    NSUInteger layers = above.sublayers.count;
    [host setHidden:YES];
    [host removeFromSuperview];
    CHECK(above.sublayers.count == layers - 1 && host.window == nil, "removing the host with the tweak off adds no layer");
    CHECK(DPPeekAnimation.verify(&DPPeekAnimation) == nil, "verify has nothing to report when the tweak is off");
    [window close];
}

static void TestOpen(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    CALayer *normal = [CALayer layer];
    [normal addAnimation:[CABasicAnimation animationWithKeyPath:@"opacity"] forKey:@"opacity"];
    CHECK(normal.animationKeys.count == 1, "layers outside Peek keep their animations");
    CFTimeInterval start = CACurrentMediaTime();
    __block CFTimeInterval finished = 0;
    DiaSetExpanded(host, YES, NO, ^{ finished = CACurrentMediaTime(); });
    CHECK(DiaCount(host) == 3, "Dia's springs are replaced but the link snapshot's three, %lu left", (unsigned long)DiaCount(host));
    CALayer *transition = Layer(host, @"T"), *card = Layer(host, @"C"), *container = Layer(host, @"X"), *source = Layer(host, @"S");
    CAKeyframeAnimation *mesh = Keyframes(transition, @"dpPeekmeshTransform");
    CHECK(mesh && mesh.values.count >= 29 && mesh.values.count <= 49 && mesh.removedOnCompletion && mesh.fillMode == kCAFillModeBoth, "opening runs a mesh that removes itself");
    CHECK(mesh && mesh.values.count == mesh.keyTimes.count && mesh.preferredFrameRateRange.maximum == 120, "the mesh asks for 120 Hz");
    CHECK(!Keyframes(transition, @"dpPeekopacity"), "opening doesn't fade the card");
    CABasicAnimation *bounds = Basic(transition, @"dpPeekbounds"), *position = Basic(transition, @"dpPeekposition");
    CHECK(bounds && NSEqualRects([bounds.toValue rectValue], NSMakeRect(-kPad, -kPad, kWidth + 2 * kPad, kHeight + 2 * kPad)),
          "the card layer is padded by 48 for its shadow, got %@", NSStringFromRect([bounds.toValue rectValue]));
    NSPoint centre = NSMakePoint(NSMidX(host->expandedFrame), NSMidY(host->expandedFrame));
    CHECK(position && NSEqualPoints([position.toValue pointValue], centre), "a centre-anchored layer keeps its position, got %@", NSStringFromPoint([position.toValue pointValue]));
    CHECK(bounds.duration == mesh.duration && bounds.removedOnCompletion && bounds.fillMode == kCAFillModeBoth, "the padding is held as long as the mesh");
    CAKeyframeAnimation *radius = Keyframes(card, @"dpPeekcornerRadius");
    CHECK(radius && Keyframes(container, @"dpPeekcornerRadius") && fabs([radius.values.lastObject doubleValue] - 12) < 0.01, "both layers settle on Dia's 12 point corners");
    CHECK(fabs([radius.values.firstObject doubleValue] * NSHeight(gLink) / kHeight - 9) < 0.01, "corners start at the link's 9 points, scaled up to the card");
    CAKeyframeAnimation *shadow = Keyframes(card, @"dpPeekshadowOpacity");
    CHECK(shadow && [shadow.values.firstObject doubleValue] == 0 && fabs([shadow.values.lastObject doubleValue] - 0.25) < 1e-3, "the shadow grows from 0 to Dia's 0.25");
    CHECK(OurKeys(source).count == 0 && [[source animationForKey:@"opacity"] isKindOfClass:CASpringAnimation.class],
          "the link snapshot is left to Dia's own cross-fade and carries nothing of ours");
    CHECK(Basic(card, @"dpPeekbounds") && Basic(container, @"dpPeekposition"), "every layer Dia animated is held");
    DPPeekDimView *dim = DPPeekDimFor(host, NO);
    CHECK(dim && host.subviews.firstObject == dim && [host.subviews indexOfObject:dim] < [host.subviews indexOfObject:DPTestHostTransition(host)],
          "the backdrop sits at the bottom of the host, behind the card");
    CHECK([dim hitTest:NSMakePoint(10, 10)] == nil && [host hitTest:NSMakePoint(50, 100)] == host, "the backdrop passes clicks to the host");
    CHECK(fabs(Alpha(dim.layer.backgroundColor) - 0.45) < 1e-6 && NSEqualRects(dim.frame, host.bounds), "the backdrop is 45%% dark and covers the host");
    CASpringAnimation *fade = (CASpringAnimation *)[dim.layer animationForKey:@"dpPeekopacity"];
    CHECK([fade isKindOfClass:CASpringAnimation.class] && [fade.fromValue doubleValue] == 0 && [fade.toValue doubleValue] == 1 && fade.removedOnCompletion,
          "the backdrop fades in");
    CHECK(dim.alphaValue == 1, "and its resting alpha is already 1");
    CHECK(DPPeekAnimation.verify(&DPPeekAnimation) == nil, "an open Peek verifies");
    CHECK(DPPumpUntil(^BOOL { return finished > 0; }), "Dia's completion block fires");
    CFTimeInterval took = finished - start;
    CHECK(took >= mesh.duration * 0.85 && took < mesh.duration + 0.5, "it fires when the warp ends, %.3f s for a %.3f s warp", took, mesh.duration);
    Settle();
    CHECK(OurCount(host) == 0 && host->isAnimating == NO, "nothing of ours stays on an open card, %lu left", (unsigned long)OurCount(host));
    CHECK(dim.alphaValue == 1 && DPPeekDimFor(host, NO) == dim, "the backdrop stays");
    [window close];
}

// Where Core Animation puts a layer that sat on base once the transform is applied about its anchor.
static NSRect Moved(CATransform3D transform, CGPoint anchor, NSRect base) {
    CALayer *probe = [CALayer layer];
    probe.bounds = CGRectMake(0, 0, NSWidth(base), NSHeight(base));
    probe.anchorPoint = anchor;
    probe.position = CGPointMake(NSMinX(base) + anchor.x * NSWidth(base), NSMinY(base) + anchor.y * NSHeight(base));
    probe.transform = transform;
    return probe.frame;
}

static BOOL Near(NSRect a, NSRect b) {
    return fabs(NSMinX(a) - NSMinX(b)) < 1 && fabs(NSMinY(a) - NSMinY(b)) < 1 && fabs(NSWidth(a) - NSWidth(b)) < 1 && fabs(NSHeight(a) - NSHeight(b)) < 1;
}

static void CheckPlainZoom(Host *host, BOOL opening, double plain) {
    CALayer *transition = Layer(host, @"T");
    CAKeyframeAnimation *zoom = Keyframes(transition, @"dpPeektransform");
    NSRect card = host->expandedFrame, rest = card, link = gLink;
    CGPoint anchor = transition.anchorPoint;
    CHECK(!Keyframes(transition, @"dpPeekmeshTransform") && zoom && !Basic(transition, @"dpPeektransform"), "with the genie off there's no mesh, only a transform");
    CHECK(zoom && fabs(zoom.duration - plain) < 1e-9 && zoom.removedOnCompletion == opening && zoom.fillMode == kCAFillModeBoth &&
              zoom.preferredFrameRateRange.maximum == 120 && zoom.values.count == zoom.keyTimes.count, "it takes as long as the plain warp and asks for 120 Hz");
    NSRect first = Moved([zoom.values.firstObject CATransform3DValue], anchor, card), last = Moved([zoom.values.lastObject CATransform3DValue], anchor, card);
    CHECK(Near(first, opening ? link : rest) && Near(last, opening ? rest : link), "the card goes %s, got %@ to %@", opening ? "from the link to its place" : "from its place into the link",
          NSStringFromRect(first), NSStringFromRect(last));
    NSRect centre = Moved([zoom.values[zoom.values.count / 2] CATransform3DValue], anchor, card);
    CHECK(NSWidth(centre) > NSWidth(link) && NSWidth(centre) < NSWidth(card) && NSHeight(centre) > NSHeight(link) && NSHeight(centre) < NSHeight(card), "and passes through sizes in between");
    CHECK(NSEqualRects([Basic(transition, @"dpPeekbounds").toValue rectValue], NSMakeRect(0, 0, kWidth, kHeight)), "the card isn't padded for a shadow when nothing warps it, got %@",
          NSStringFromRect([Basic(transition, @"dpPeekbounds").toValue rectValue]));
    CHECK(Keyframes(Layer(host, @"C"), @"dpPeekcornerRadius") && Keyframes(Layer(host, @"C"), @"dpPeekshadowOpacity") && (Keyframes(transition, @"dpPeekopacity") != nil) == !opening,
          "its corners and shadow still follow along, and a close still fades");
    if (!opening) return;
    transition.transform = [zoom.values.firstObject CATransform3DValue];
    CHECK(Near(NSRectFromCGRect(transition.frame), link), "the layer itself lands on the link, not just the arithmetic, %@", NSStringFromRect(NSRectFromCGRect(transition.frame)));
    transition.transform = CATransform3DIdentity;
}

static void TestOptions(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 40, 300, 40), YES);  // Near the bottom, so the pull is strong.
    OpenAndSettle(host);
    DiaSetExpanded(host, NO, NO, nil);
    double pulled = WarpTime(host);
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "close completes");
    double plain = DPPeekSpring(@"meshTransform", 0.24 / 0.9, 1).settlingDuration;
    CHECK(fabs(pulled - plain) > 0.005, "the genie pulls rows at different speeds, %.4f vs %.4f", pulled, plain);

    SetDefault(@"nativePeekGenie", @NO);
    DiaSetExpanded(host, YES, NO, nil);
    CHECK(fabs(WarpTime(host) - plain) < 1e-9, "with the genie off every row takes the same time");
    CheckPlainZoom(host, YES, plain);
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "open completes");
    DiaSetExpanded(host, NO, NO, nil);
    CheckPlainZoom(host, NO, plain);
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "plain close completes");
    DiaSetExpanded(host, YES, NO, nil);
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "and reopens");

    SetDefault(@"nativePeekSpeed", @0.45);
    DiaSetExpanded(host, NO, NO, nil);
    double slow = WarpTime(host);
    CHECK(fabs(slow / plain - 2) < 0.01, "half the speed takes twice as long, %.4f vs %.4f", slow, plain);
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "slow close completes");
    SetDefault(@"nativePeekSpeed", @3);
    DiaSetExpanded(host, YES, NO, nil);
    CHECK(WarpTime(host) < plain * 0.75, "three times the speed is quicker");
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "fast open completes");
    SetDefault(@"nativePeekSpeed", nil);
    SetDefault(@"nativePeekGenie", nil);

    DPPeekDimView *dim = DPPeekDimFor(host, NO);
    CHECK(fabs(Alpha(dim.layer.backgroundColor) - 0.45) < 1e-6, "darkness starts at 45%%");
    SetDefault(@"nativePeekDarkness", @0.8);
    DPPeekRetintAll();
    CHECK(fabs(Alpha(dim.layer.backgroundColor) - 0.8) < 1e-6, "moving the slider darkens the open Peek at once");
    SetDefault(@"nativePeekDarkness", @0);
    DPPeekRetintAll();
    CHECK(Alpha(dim.layer.backgroundColor) == 0, "zero darkness is clear");
    SetDefault(@"nativePeekDarkness", nil);

    NSArray<NSView *> *rows = DPPeekAnimationSettingsRows();
    CHECK(rows.count == 3 && [rows[0].identifier isEqual:DPLeadingOption], "the settings have a leading Genie switch and two sliders, got %lu", (unsigned long)rows.count);
    NSSlider *darkness = nil;
    for (NSView *view in rows[1].subviews) {
        if ([view isKindOfClass:NSStackView.class])
            for (NSView *inner in view.subviews) if ([inner isKindOfClass:NSSlider.class]) darkness = (NSSlider *)inner;
        if ([view isKindOfClass:NSSlider.class]) darkness = (NSSlider *)view;
    }
    CHECK(darkness && darkness.minValue == 0 && darkness.maxValue == 100 && darkness.doubleValue == 45, "the darkness slider reads 45%%");
    darkness.doubleValue = 70;
    [darkness sendAction:darkness.action to:darkness.target];
    CHECK(fabs(Alpha(dim.layer.backgroundColor) - 0.7) < 1e-6 && fabs(DPNativePeekDarkness() - 0.7) < 1e-9, "the slider saves 0.7 and darkens an open Peek");
    SetDefault(@"nativePeekDarkness", nil);
    [window close];
}

static void TestClose(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    OpenAndSettle(host);
    Settle();
    CALayer *transition = Layer(host, @"T"), *card = Layer(host, @"C"), *container = Layer(host, @"X"), *source = Layer(host, @"S");
    DPPeekDimView *dim = DPPeekDimFor(host, NO);
    CFTimeInterval start = CACurrentMediaTime();
    __block CFTimeInterval finished = 0;
    DiaSetExpanded(host, NO, NO, ^{ finished = CACurrentMediaTime(); });
    CHECK(DiaCount(host) == 3, "Dia's closing springs are replaced but the link snapshot's three, %lu left", (unsigned long)DiaCount(host));
    CAKeyframeAnimation *mesh = Keyframes(transition, @"dpPeekmeshTransform"), *fadeOut = Keyframes(transition, @"dpPeekopacity");
    CHECK(mesh && !mesh.removedOnCompletion && mesh.fillMode == kCAFillModeBoth, "closing holds the collapsed end");
    CHECK(fadeOut && !fadeOut.removedOnCompletion && [fadeOut.values.firstObject doubleValue] == 1 && [fadeOut.values.lastObject doubleValue] < 0.01, "and fades the card out");
    CABasicAnimation *transform = Basic(transition, @"dpPeektransform");
    CHECK(transform && CATransform3DIsIdentity([transform.fromValue CATransform3DValue]) && !transform.removedOnCompletion,
          "the card is held at Dia's expanded transform while the mesh shrinks it");
    NSRect padded = NSMakeRect(-kPad, -kPad, kWidth + 2 * kPad, kHeight + 2 * kPad);
    CHECK(NSEqualRects([Basic(transition, @"dpPeekbounds").fromValue rectValue], padded), "the held bounds are the expanded ones plus the shadow room, not the collapsed height");
    CHECK(NSEqualRects([Basic(card, @"dpPeekbounds").fromValue rectValue], NSMakeRect(0, 0, kWidth, kHeight)) &&
              NSEqualRects([Basic(container, @"dpPeekbounds").fromValue rectValue], NSMakeRect(0, 0, kWidth, kHeight)),
          "the card and its page are held at full height");
    CHECK(NSEqualPoints([Basic(card, @"dpPeekposition").fromValue pointValue], NSMakePoint(kWidth / 2, kHeight / 2)), "and at full position");
    CHECK(Basic(card, @"dpPeekshadowPath") && Basic(card, @"dpPeekshadowRadius") && Basic(card, @"dpPeekshadowOffset"), "and keep their shadow shape");
    CHECK(OurKeys(source).count == 0 && [[source animationForKey:@"opacity"] isKindOfClass:CASpringAnimation.class], "the link snapshot cross-fades on Dia's own spring while closing");
    CAKeyframeAnimation *radius = Keyframes(card, @"dpPeekcornerRadius"), *shadow = Keyframes(card, @"dpPeekshadowOpacity");
    CHECK(radius && fabs([radius.values.firstObject doubleValue] - 12) < 1e-9, "corners start at Dia's 12 even though its model was already collapsed, got %@", radius.values.firstObject);
    CHECK(shadow && fabs([shadow.values.firstObject doubleValue] - 0.25) < 1e-9 && fabs([shadow.values.lastObject doubleValue]) < 1e-3, "the shadow goes from 0.25 to 0");
    CASpringAnimation *undim = (CASpringAnimation *)[dim.layer animationForKey:@"dpPeekopacity"];
    CHECK([undim isKindOfClass:CASpringAnimation.class] && [undim.fromValue doubleValue] == 1 && [undim.toValue doubleValue] == 0 && !undim.removedOnCompletion,
          "the backdrop fades out from where it was and holds");
    CHECK(dim.alphaValue == 0, "its resting alpha is already 0");
    CHECK(DPPumpUntil(^BOOL { return finished > 0; }), "Dia's close completion fires");
    CFTimeInterval took = finished - start;
    CHECK(took >= mesh.duration * 0.85 && took < mesh.duration + 0.5, "it fires when the warp ends, %.3f s for a %.3f s warp", took, mesh.duration);
    Settle();
    CHECK(Keyframes(transition, @"dpPeekmeshTransform") && Basic(transition, @"dpPeekbounds"), "the collapsed end is still held once Dia's completion has run");
    CHECK(DPTestHostExpanded(host) == NO && host->isAnimating == NO, "Dia's state ends closed");

    DiaSetExpanded(host, YES, NO, nil);
    CHECK(!Keyframes(transition, @"dpPeekopacity"), "reopening the same host drops the old fade");
    CAKeyframeAnimation *again = Keyframes(transition, @"dpPeekmeshTransform");
    CHECK(again && again.removedOnCompletion && Basic(transition, @"dpPeekbounds").removedOnCompletion, "and the old mesh and holds");
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "the reopen completes");
    Settle();
    CHECK(OurCount(host) == 0 && dim.alphaValue == 1 && DPPeekDimFor(host, NO) == dim, "a reused host ends clean with its backdrop back");
    [window close];
}

static void TestTug(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    OpenAndSettle(host);
    Settle();
    DPPeekDimView *dim = DPPeekDimFor(host, NO);
    host->dismissalProgress = 0.4;
    host.needsLayout = YES;
    [host layoutSubtreeIfNeeded];
    CHECK(fabs(dim.alphaValue - 0.6) < 1e-9 && dim.layer.animationKeys.count == 0, "a tug lightens the backdrop without animating it, alpha %.3f", dim.alphaValue);
    host->dismissalProgress = 1.3;
    [host updateLayer];
    CHECK(dim.alphaValue == 0, "past full progress it is clear");
    host->dismissalProgress = -0.2;
    [host layout];
    CHECK(dim.alphaValue == 1, "a negative progress can't brighten it");
    host->dismissalProgress = 0.9;
    [host layout];
    DiaSetExpanded(host, NO, NO, nil);
    CASpringAnimation *undim = (CASpringAnimation *)[dim.layer animationForKey:@"dpPeekopacity"];
    CHECK([undim.fromValue doubleValue] == 1 || fabs([undim.fromValue doubleValue] - 0.1) < 0.05, "the close fades from what the tug left, %@", undim.fromValue);
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "the dismissal completes");
    DPPeekAnimation.on = NO;
    host->dismissalProgress = 0;
    [window close];
}

typedef NS_ENUM(NSInteger, Landing) { LandsBefore, LandsAfter, LandsLate, LandsNever };

static void LandAfterTurns(NSView *content, NSView *destination, int turns) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (turns > 1) LandAfterTurns(content, destination, turns - 1);
        else [destination addSubview:content];
    });
}

// Dia hides the host, ends the expansion, hides it again and takes it away, with the page moving into its tab before that, just after it, four turns later or never.
static void Teardown(Host *host, NSView *destination, Landing landing) {
    [host setHidden:YES];
    DPTestHostExpanded(host) = NO;
    host->isAnimating = NO;
    [host setHidden:YES];
    [host layout];
    NSView *content = host->contentView;
    host->contentView = nil;
    [content removeFromSuperview];
    if (landing == LandsBefore) [destination addSubview:content];
    [host removeFromSuperview];
    if (landing == LandsAfter) [destination addSubview:content];
    if (landing == LandsLate) LandAfterTurns(content, destination, 4);
}

static NSUInteger GhostCount(NSView *view) {
    if ([view isKindOfClass:[Host class]]) return 0;
    NSUInteger count = [view isKindOfClass:DPPeekDimView.class];
    for (NSView *sub in view.subviews) count += GhostCount(sub);
    return count;
}

static DPPeekDimView *FindGhost(NSView *view) {
    if ([view isKindOfClass:[Host class]]) return nil;
    if ([view isKindOfClass:DPPeekDimView.class]) return (DPPeekDimView *)view;
    for (NSView *sub in view.subviews) {
        DPPeekDimView *found = FindGhost(sub);
        if (found) return found;
    }
    return nil;
}

static void CheckGrow(NSView *content, NSRect card, const char *what) {
    CASpringAnimation *grow = (CASpringAnimation *)[content.layer animationForKey:@"dpPeekGrow"];
    CHECK([grow isKindOfClass:CASpringAnimation.class] && grow.removedOnCompletion && CATransform3DIsIdentity([grow.toValue CATransform3DValue]) &&
              grow.preferredFrameRateRange.maximum == 120, "%s: the page springs from the card to its tab", what);
    if (![grow isKindOfClass:CASpringAnimation.class]) return;
    NSRect start = Moved([grow.fromValue CATransform3DValue], content.layer.anchorPoint, content.frame);
    CHECK(fabs(NSMinX(start) - NSMinX(card)) < 1e-6 && fabs(NSMinY(start) - NSMinY(card)) < 1e-6 && fabs(NSWidth(start) - NSWidth(card)) < 1e-6 &&
              fabs(NSHeight(start) - NSHeight(card)) < 1e-6, "%s: the page starts exactly on the card, %@ not %@", what, NSStringFromRect(start), NSStringFromRect(card));
}

static void TestExpand(Landing landing) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    NSView *root = window.contentView;
    NSView *destination = [[NSView alloc] initWithFrame:NSMakeRect(40, 30, 900, 560)];
    destination.wantsLayer = YES;
    [root addSubview:destination];
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *controller = [Controller new];
    controller.view = host;
    controller->hasPresented = YES;
    OpenAndSettle(host);
    Settle();
    DPPeekDimView *dim = DPPeekDimFor(host, NO);
    NSRect card = [destination convertRect:[host convertRect:host->expandedFrame toView:nil] fromView:nil];
    NSRect area = NSIntersectionRect([destination convertRect:[host convertRect:host.bounds toView:nil] fromView:nil], destination.bounds);
    NSUInteger roots = root.subviews.count, inside = destination.subviews.count;
    NSView *content = host->contentView;
    Teardown(host, destination, landing);
    DPPeekDimView *ghost = FindGhost(root);
    CHECK(ghost && GhostCount(root) == 1, "the backdrop of an expanded Peek carries on as one view of its own");
    CHECK([ghost hitTest:NSMakePoint(50, 50)] == nil && ghost.alphaValue == 0 && fabs(Alpha(ghost.layer.backgroundColor) - 0.45) < 1e-6,
          "a click-through copy of the dim colour, resting clear");
    CASpringAnimation *fade = (CASpringAnimation *)[ghost.layer animationForKey:@"dpPeekopacity"];
    CHECK([fade isKindOfClass:CASpringAnimation.class] && fade.removedOnCompletion && fade.fillMode == kCAFillModeBackwards && [fade.toValue doubleValue] == 0 && [fade.fromValue doubleValue] == 1,
          "that fades out from where the dim was instead of snapping off, and leaves nothing behind once it has");
    CHECK(host.superview == nil && dim.superview == host, "the host is gone and its own backdrop went with it");
    if (landing == LandsBefore) {
        CHECK(ghost.superview == destination && [destination.subviews indexOfObject:ghost] < [destination.subviews indexOfObject:content] && NSEqualRects(ghost.frame, area),
              "the page was already in its tab, so the backdrop goes under it over the area the host had, got %@", NSStringFromRect(ghost.frame));
        CheckGrow(content, card, "page already in its tab");
    } else {
        CHECK(content.layer.animationKeys.count == 0, "the page isn't animated before it has a tab");
        // Anything that has AppKit lay the window out again must leave the backdrop in front of the window's views, not sorted behind them.
        [root setNeedsLayout:YES];
        [root layoutSubtreeIfNeeded];
        [window displayIfNeeded];
        CHECK(ghost.superview == root && root.subviews.lastObject == ghost && [root.layer.sublayers indexOfObject:ghost.layer] == root.layer.sublayers.count - 1 &&
                  [root.layer.sublayers indexOfObject:ghost.layer] > 0 && [ghost.layer animationForKey:@"dpPeekopacity"],
              "AppKit laying the window out again keeps the backdrop in front, index %lu of %lu", (unsigned long)[root.layer.sublayers indexOfObject:ghost.layer],
              (unsigned long)root.layer.sublayers.count);
        if (landing == LandsNever) {
            for (int turn = 0; turn < 8; turn++) DPDrainMainQueue(0);
            CHECK(![content.layer animationForKey:@"dpPeekGrow"] && ghost.superview == root, "a page that never gets a tab is never animated and the backdrop stays where it was");
        } else {
            CHECK(DPPumpUntil(^BOOL { return [content.layer animationForKey:@"dpPeekGrow"] != nil; }), "the page is found in its tab and springs, even four turns on");
            CheckGrow(content, card, landing == LandsAfter ? "page moved after the host" : "page moved four turns after the host");
            CASpringAnimation *again = (CASpringAnimation *)[ghost.layer animationForKey:@"dpPeekopacity"];
            CHECK(ghost.superview == destination && [destination.subviews indexOfObject:ghost] < [destination.subviews indexOfObject:content] && NSEqualRects(ghost.frame, area),
                  "and the backdrop moves under it, got %@ in %@", NSStringFromRect(ghost.frame), ghost.superview);
            CHECK(again && again != fade && [again.fromValue doubleValue] <= 1 && [again.fromValue doubleValue] >= 0 && [again.toValue doubleValue] == 0,
                  "carrying on from where it had faded to");
        }
    }
    CHECK(DPPumpUntil(^BOOL { return ghost.superview == nil && content.layer.animationKeys.count == 0; }), "both settle and leave nothing behind");
    CHECK(GhostCount(root) == 0 && root.subviews.count == roots - 1 && destination.subviews.count == inside + (landing == LandsNever ? 0 : 1),
          "no backdrop is left in the window, %lu and %lu views", (unsigned long)root.subviews.count, (unsigned long)destination.subviews.count);
    [window close];
}

static void TestNotExpand(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    NSView *root = window.contentView;
    NSView *destination = [[NSView alloc] initWithFrame:NSMakeRect(40, 30, 900, 560)];
    [root addSubview:destination];
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *controller = [Controller new];
    controller.view = host;
    OpenAndSettle(host);
    Settle();
    controller->isDismissing = YES;
    NSView *content = host->contentView;
    Teardown(host, destination, LandsBefore);
    CHECK(GhostCount(root) == 0 && content.layer.animationKeys.count == 0, "a dismissal adds neither a backdrop fade nor a page animation");

    Host *hidden = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *other = [Controller new];
    other.view = hidden;
    OpenAndSettle(hidden);
    Settle();
    [hidden setHidden:YES];
    DPPeekState *state = DPPeekStateOf(hidden, NO);
    state.hiddenAt -= 5;
    [hidden removeFromSuperview];
    CHECK(GhostCount(root) == 0, "a Peek hidden by a tab switch and closed later adds no backdrop fade");

    Host *bare = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    OpenAndSettle(bare);
    [bare removeFromSuperview];
    CHECK(GhostCount(root) == 1, "a host with no controller to ask is still handed off while it's showing");
    CHECK(DPPumpUntil(^BOOL { return GhostCount(root) == 0; }), "and its backdrop goes");

    Host *closed = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    OpenAndSettle(closed);
    DiaSetExpanded(closed, NO, NO, nil);
    CHECK(DPPumpUntil(^BOOL { return !closed->isAnimating; }), "a close completes");
    [closed setHidden:YES];
    [closed removeFromSuperview];
    CHECK(GhostCount(root) == 0, "a closed host with no controller has no backdrop left to fade");
    [window close];
}

static void TestBothRemovals(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    NSView *root = window.contentView;
    NSView *destination = [[NSView alloc] initWithFrame:NSMakeRect(40, 30, 900, 560)];
    destination.wantsLayer = YES;
    [root addSubview:destination];
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *controller = [Controller new];
    controller.view = host;
    OpenAndSettle(host);
    NSView *content = host->contentView;
    [host setHidden:YES];
    DPTestHostExpanded(host) = NO;
    host->contentView = nil;
    [content removeFromSuperview];
    [destination addSubview:content];
    [controller removeFromParentViewController];
    CHECK(GhostCount(root) == 1 && [content.layer animationForKey:@"dpPeekGrow"], "removing the controller first starts the handoff");
    CALayer *grow = [[content.layer animationForKey:@"dpPeekGrow"] copy] ? content.layer : nil;
    [host removeFromSuperview];
    CHECK(GhostCount(root) == 1, "and removing the view after it adds no second backdrop, got %lu", (unsigned long)GhostCount(root));
    CHECK(grow && content.layer.animationKeys.count == 1, "or a second page animation");
    CHECK(DPPumpUntil(^BOOL { return GhostCount(root) == 0; }), "the backdrop goes");

    Host *shown = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *shownController = [Controller new];
    shownController.view = shown;
    OpenAndSettle(shown);
    [shownController removeFromParentViewController];
    [shown removeFromSuperview];
    CHECK(GhostCount(root) == 1, "a Peek still showing is handed off once too, got %lu", (unsigned long)GhostCount(root));
    CHECK(DPPumpUntil(^BOOL { return GhostCount(root) == 0; }), "and its backdrop goes");
    [window close];
}

static void TestHiddenStamp(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    OpenAndSettle(host);
    DPPeekState *state = DPPeekStateOf(host, NO);
    CHECK(state.hiddenAt == 0, "a showing Peek has no hide time");
    [host setHidden:YES];
    CFTimeInterval first = state.hiddenAt;
    CHECK(first > 0, "hiding it stamps the time");
    DPDrainMainQueue(0.02);
    [host setHidden:YES];
    CHECK(state.hiddenAt == first, "hiding it again keeps the first time, as Dia hides it twice before removing it");
    [host setHidden:NO];
    CHECK(state.hiddenAt == 0, "showing it again clears the time");
    id handoff = DPPeekBeginHandoff(host);
    DPPeekSync(host);
    CHECK(handoff && DPPeekBeginHandoff(host) == nil, "laying out an expanded host does not restart a handoff that already began");
    DPPeekFinishHandoff(handoff);
    [window close];
}

static BOOL gReduceMotion;

static BOOL DPWorkspace_shouldReduceMotion(NSWorkspace *self, SEL _cmd) { return gReduceMotion; }

static void StubReduceMotion(BOOL on) { gReduceMotion = on; }

static void TestReduceMotionExpand(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    NSView *root = window.contentView;
    NSView *destination = [[NSView alloc] initWithFrame:NSMakeRect(40, 30, 900, 560)];
    destination.wantsLayer = YES;
    [root addSubview:destination];
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *controller = [Controller new];
    controller.view = host;
    OpenAndSettle(host);
    NSView *content = host->contentView;
    StubReduceMotion(YES);
    CHECK(NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion, "Reduce Motion is on for this test");
    Teardown(host, destination, LandsBefore);
    for (int turn = 0; turn < 6; turn++) DPDrainMainQueue(0);
    StubReduceMotion(NO);
    CHECK(!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion, "Reduce Motion is off again afterwards");
    CHECK(GhostCount(root) == 0 && content.layer.animationKeys.count == 0 && host.superview == nil,
          "with Reduce Motion expanding Peek fades nothing and grows nothing");
    [window close];
}

static void TestReduceMotion(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    DiaSetExpanded(host, YES, YES, nil);
    DPPeekDimView *dim = DPPeekDimFor(host, NO);
    CHECK(dim && dim.alphaValue == 1 && OurCount(host) == 0 && DiaCount(host) == 0, "reduce motion shows the backdrop at once with no animation");
    CHECK([host.subviews indexOfObject:dim] < [host.subviews indexOfObject:DPTestHostTransition(host)], "behind the card");
    DiaSetExpanded(host, NO, YES, nil);
    CHECK(OurCount(host) == 0, "and closes without any");
    [window close];
}

static void TestDegenerate(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    for (NSValue *rect in @[ [NSValue valueWithRect:NSZeroRect], RectValue(220, 380, 0, 40), RectValue(NAN, 4, 20, 20), RectValue(INFINITY, 4, 20, 20) ]) {
        Host *host = MakeHost(window, rect.rectValue, NO);
        gLink = NSMakeRect(NSMidX(host->expandedFrame) - 40, NSMidY(host->expandedFrame) - 10, 80, 20);
        DiaSetModel(host, NO);
        __block BOOL done = NO;
        DiaSetExpanded(host, YES, NO, ^{ done = YES; });
        CAKeyframeAnimation *mesh = Keyframes(Layer(host, @"T"), @"dpPeekmeshTransform");
        CHECK(mesh && mesh.values.count >= 29 && isfinite(mesh.duration) && mesh.duration > 0, "an empty or broken source rectangle still gets a mesh");
        CAKeyframeAnimation *radius = Keyframes(Layer(host, @"C"), @"dpPeekcornerRadius");
        for (NSNumber *value in radius.values) CHECK(isfinite(value.doubleValue) && value.doubleValue >= 0, "radius %.3f stays finite", value.doubleValue);
        CHECK(DPPumpUntil(^BOOL { return done; }), "Dia still completes");
        [host removeFromSuperview];
    }
    [window close];
}

// Dia's own Peek opened by dropping a dragged link has no link of Dia's to grow out of, so Genie grows out of where the drag began.
static void TestDraggedLink(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow(), *other = MakeWindow();
    NSRect inWindow = NSMakeRect(300, 200, 80, 20), onScreen = [window convertRectToScreen:inWindow];
    DPPeekHostInfo info;

    // Dia's collapsed model needs a link to shrink to, so the fake Dia uses the card's centre, as TestDegenerate does.
    Host *host = MakeHost(window, NSZeroRect, NO);
    gLink = NSMakeRect(NSMidX(host->expandedFrame) - 40, NSMidY(host->expandedFrame) - 10, 80, 20);
    DiaSetModel(host, NO);
    DPPeekNoteDraggedLink(window, onScreen);
    OpenAndSettle(host);
    NSRect expected = [host convertRect:inWindow fromView:nil];
    CHECK(DPPeekReadHost(host, &info) && NSEqualRects(DPPeekLink(host, &info), expected),
          "a Peek Dia opens with no link of its own grows out of the dragged link, got %@", NSStringFromRect(DPPeekLink(host, &info)));
    __block BOOL closed = NO;
    DiaSetExpanded(host, NO, NO, ^{ closed = YES; });
    CHECK(DPPeekReadHost(host, &info) && NSEqualRects(DPPeekLink(host, &info), expected), "and closes back into the dragged link");
    CHECK(DPPumpUntil(^BOOL { return closed; }), "the dragged Peek closes");
    Settle();
    OpenAndSettle(host);
    NSRect centre = NSMakeRect(NSMidX(host->expandedFrame) - 40, NSMidY(host->expandedFrame) - 10, 80, 20);
    CHECK(DPPeekReadHost(host, &info) && NSEqualRects(DPPeekLink(host, &info), centre), "the next Peek, not dragged, grows from the centre again");
    [host removeFromSuperview];

    // Dia aims a dropped link's Peek at the pointer, which is over the drop card.
    Host *aimed = MakeHost(window, NSMakeRect(220, 380, 80, 40), YES);
    DPPeekNoteDraggedLink(window, onScreen);
    OpenAndSettle(aimed);
    CHECK(DPPeekReadHost(aimed, &info) && NSEqualRects(DPPeekLink(aimed, &info), [aimed convertRect:inWindow fromView:nil]),
          "the dragged link wins over the pointer Dia aimed at");
    [aimed removeFromSuperview];
    Host *own = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    OpenAndSettle(own);
    CHECK(DPPeekReadHost(own, &info) && NSEqualRects(DPPeekLink(own, &info), gLink), "a Peek that wasn't dragged keeps Dia's own link");
    [own removeFromSuperview];

    Host *elsewhere = MakeHost(other, NSZeroRect, NO);
    gLink = NSMakeRect(NSMidX(elsewhere->expandedFrame) - 40, NSMidY(elsewhere->expandedFrame) - 10, 80, 20);
    DiaSetModel(elsewhere, NO);
    DPPeekNoteDraggedLink(window, onScreen);
    OpenAndSettle(elsewhere);
    NSRect otherCentre = NSMakeRect(NSMidX(elsewhere->expandedFrame) - 40, NSMidY(elsewhere->expandedFrame) - 10, 80, 20);
    CHECK(DPPeekReadHost(elsewhere, &info) && NSEqualRects(DPPeekLink(elsewhere, &info), otherCentre), "a Peek in another window ignores the dragged link");
    [elsewhere removeFromSuperview];
    [window close];
    [other close];
}

static void TestToggle(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    OpenAndSettle(host);
    Settle();
    CHECK(DPPeekDimFor(host, NO) != nil && DPPeekAnimation.verify(&DPPeekAnimation) == nil, "open and on");
    DiaSetExpanded(host, NO, NO, nil);
    DiaSetExpanded(host, YES, NO, nil);
    DPPeekAnimation.on = NO;
    DPPeekAnimation.apply(&DPPeekAnimation);
    CHECK(!DPPeekDimFor(host, NO) && OurCount(host) == 0, "turning off mid-open removes the backdrop and every animation of ours");
    CHECK(DPPeekAnimation.verify(&DPPeekAnimation) == nil, "and verifies clean");
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "Dia still completes");
    DPPeekDimView *stray = DPPeekDimFor(host, YES);
    CHECK(DPPeekAnimation.verify(&DPPeekAnimation) != nil, "a backdrop left after turning off is reported");
    [stray removeFromSuperview];
    [Layer(host, @"T") addAnimation:[CABasicAnimation animationWithKeyPath:@"opacity"] forKey:@"dpPeekopacity"];
    CHECK(DPPeekAnimation.verify(&DPPeekAnimation) != nil, "so is a leftover animation");
    [Layer(host, @"T") removeAnimationForKey:@"dpPeekopacity"];

    DPPeekAnimation.on = YES;
    DPPeekAnimation.apply(&DPPeekAnimation);
    DPPeekDimView *dim = DPPeekDimFor(host, NO);
    CHECK(dim && dim.alphaValue == 1 && [host.subviews indexOfObject:dim] < [host.subviews indexOfObject:DPTestHostTransition(host)], "turning on while Peek is open darkens it");
    CHECK(DPPeekAnimation.verify(&DPPeekAnimation) == nil, "and verifies");
    [dim removeFromSuperview];
    DPPeekDimView *above = [[DPPeekDimView alloc] initWithFrame:host.bounds];
    [host addSubview:above];
    CHECK(DPPeekAnimation.verify(&DPPeekAnimation) != nil, "a backdrop in front of the card is reported");
    [above removeFromSuperview];

    DPPeekAnimation.on = NO;
    DiaSetExpanded(host, NO, NO, nil);
    DiaSetExpanded(host, YES, NO, nil);
    CHECK(OurCount(host) == 0 && DiaCount(host) == 16, "once off, Dia animates as it always did");
    DPPeekAnimation.on = YES;
    [window close];
}

static void CountMeshAdds(CALayer *self, SEL _cmd, CAAnimation *animation, NSString *key) {
    if ([key isEqualToString:@"dpPeekmeshTransform"]) gMeshAdds++;
    DPCallOriginal(CountMeshAdds, self, animation, key);
}

static void TestUnknown(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    host->isAnimating = YES;
    DPTestHostExpanded(host) = YES;
    CALayer *layer = Layer(host, @"T");
    [layer addAnimation:[CABasicAnimation animationWithKeyPath:@"opacity"] forKey:@"opacity"];
    [Layer(host, @"C") addAnimation:[CABasicAnimation animationWithKeyPath:@"borderWidth"] forKey:@"borderWidth"];
    [host.layer addAnimation:[CABasicAnimation animationWithKeyPath:@"opacity"] forKey:@"opacity"];
    DPPeekDimView *dim = DPPeekDimFor(host, YES);
    [dim.layer addAnimation:[CABasicAnimation animationWithKeyPath:@"position"] forKey:@"position"];
    [Layer(host, @"S") addAnimation:[CABasicAnimation animationWithKeyPath:@"position"] forKey:@"position"];
    CHECK([layer animationForKey:@"opacity"] && [Layer(host, @"C") animationForKey:@"borderWidth"] && [host.layer animationForKey:@"opacity"] && OurCount(host) == 0,
          "an animation Dia adds that this tweak doesn't know passes through untouched");
    CHECK([dim.layer animationForKey:@"position"] && [Layer(host, @"S") animationForKey:@"position"], "so do the backdrop's and the link snapshot's");
    host->isAnimating = NO;
    [layer addAnimation:[CASpringAnimation animationWithKeyPath:@"position"] forKey:@"position"];
    CHECK([layer animationForKey:@"position"] && OurCount(host) == 0, "so does one added while Dia isn't animating");
    [window close];
}

typedef struct { CGFloat x, y, z; } MeshPoint;
typedef struct { CGPoint from; MeshPoint to; } MeshVertex;

static CGFloat MeshY(id mesh, NSUInteger vertex) {
    MeshVertex (*at)(id, SEL, NSUInteger) = (void *)objc_msgSend;
    return at(mesh, NSSelectorFromString(@"vertexAtIndex:"), vertex).to.y;
}

// The middle of the mesh as the animation shows it a fraction of the way through, between its two nearest samples.
static CGFloat MeshAt(CAKeyframeAnimation *mesh, double fraction, NSUInteger vertex) {
    NSUInteger last = mesh.keyTimes.count - 1, i = 0;
    while (i < last - 1 && [mesh.keyTimes[i + 1] doubleValue] <= fraction) i++;
    double a = [mesh.keyTimes[i] doubleValue], b = [mesh.keyTimes[i + 1] doubleValue], u = MAX(0, MIN(1, (fraction - a) / (b - a)));
    return MeshY(mesh.values[i], vertex) * (1 - u) + MeshY(mesh.values[i + 1], vertex) * u;
}

// How far apart two meshes put their top and bottom edges, the part that travels furthest.
static CGFloat MeshGap(id a, id b) { return MAX(fabs(MeshY(a, 1) - MeshY(b, 1)), fabs(MeshY(a, 7) - MeshY(b, 7))); }

static CGFloat MeshGapAt(CAKeyframeAnimation *mesh, double fraction, id other) {
    return MAX(fabs(MeshAt(mesh, fraction, 1) - MeshY(other, 1)), fabs(MeshAt(mesh, fraction, 7) - MeshY(other, 7)));
}

static void TestReversal(void) {
    DPPeekAnimation.on = YES;
    SetDefault(@"nativePeekSpeed", @0.45);
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    CALayer *transition = Layer(host, @"T");
    gSeedFromPresentation = gClearFirst = YES;

    DiaSetExpanded(host, YES, NO, nil);
    DPPeekState *state = DPPeekStateOf(host, NO);
    DPPeekDimView *dim = DPPeekDimFor(host, NO);
    PumpMidFlight(2, ^BOOL {
        CALayer *p = dim.layer.presentationLayer;
        return p && p.opacity > 0.12 && CACurrentMediaTime() - state.startedAt >= 0.18;
    });
    CAKeyframeAnimation *opening = [Keyframes(transition, @"dpPeekmeshTransform") copy];
    CGFloat dimShown = dim.layer.presentationLayer.opacity;
    id rested = opening.values.lastObject, full = opening.values.firstObject;
    double cut = (CACurrentMediaTime() - state.startedAt) / state.duration;
    CHECK(host->isAnimating && cut > 0 && cut < 0.5 && dimShown > 0.05 && dimShown < 0.95, "the open is in flight, %.3f of the way and the backdrop at %.3f", cut, dimShown);
    DiaSetExpanded(host, NO, NO, nil);
    CAKeyframeAnimation *closing = Keyframes(transition, @"dpPeekmeshTransform");
    CGFloat gap = MeshGapAt(opening, cut, closing.values.firstObject);
    CHECK(closing && gap < 0.04, "closing an open halfway starts the mesh where the open had it, %.4f apart", gap);
    CHECK(MeshGap(closing.values.firstObject, rested) > 0.05 && MeshGap(closing.values.firstObject, full) > 0.05, "not at the card's place or inside the link");
    CHECK(state->startAway[1] > 0.05 && state->startAway[1] < 0.95 && !closing.removedOnCompletion, "every row carries on from its own place");
    CASpringAnimation *undim = (CASpringAnimation *)[dim.layer animationForKey:@"dpPeekopacity"];
    CHECK([undim.fromValue doubleValue] > 0.05 && fabs([undim.fromValue doubleValue] - dimShown) < 0.1, "the backdrop fades out from where it had got to, %@ for %.3f", undim.fromValue, dimShown);
    CHECK(!Keyframes(transition, @"dpPeekopacity") || [Keyframes(transition, @"dpPeekopacity").values.firstObject doubleValue] > 0.99, "and the card is still whole as it starts to fade");
    CHECK(![transition animationForKey:@"dpPeekreopenFade"], "nothing smooths the opacity of a card that never faded");

    PumpMidFlight(2, ^BOOL {
        CALayer *tp = transition.presentationLayer, *dp = dim.layer.presentationLayer;
        return tp && dp && tp.opacity < 0.85 && dp.opacity < 0.85;
    });
    dimShown = dim.layer.presentationLayer.opacity;
    CGFloat shown = transition.presentationLayer.opacity;
    CAKeyframeAnimation *leaving = [Keyframes(transition, @"dpPeekmeshTransform") copy];
    cut = (CACurrentMediaTime() - state.startedAt) / state.duration;
    CHECK(shown > 0.02 && shown < 0.98 && dimShown > 0.02 && dimShown < 0.98, "the close is in flight with the card at %.3f and the backdrop at %.3f", shown, dimShown);
    DiaSetExpanded(host, YES, NO, nil);
    CAKeyframeAnimation *again = Keyframes(transition, @"dpPeekmeshTransform");
    gap = MeshGapAt(leaving, cut, again.values.firstObject);
    CHECK(again && again.removedOnCompletion && gap < 0.04, "reopening a close halfway starts the mesh where the close had it, %.4f apart", gap);
    CHECK(MeshGap(again.values.firstObject, leaving.values.firstObject) > 0.05 && MeshGap(again.values.firstObject, leaving.values.lastObject) > 0.05, "not where the close began or ended");
    CASpringAnimation *redim = (CASpringAnimation *)[dim.layer animationForKey:@"dpPeekopacity"];
    CHECK([redim.fromValue doubleValue] > 0.02 && fabs([redim.fromValue doubleValue] - dimShown) < 0.1 && [redim.toValue doubleValue] == 1,
          "the backdrop fades back in from where it was and not from nothing, %@ for %.3f", redim.fromValue, dimShown);
    CASpringAnimation *fade = (CASpringAnimation *)[transition animationForKey:@"dpPeekreopenFade"];
    CHECK([fade isKindOfClass:CASpringAnimation.class] && fabs([fade.fromValue doubleValue] - shown) < 0.1 && [fade.toValue doubleValue] == 1 &&
              fade.fillMode == kCAFillModeBackwards && fade.removedOnCompletion && fade.preferredFrameRateRange.maximum == 120,
          "the card that had faded springs back to whole from %.3f, got %@", shown, fade.fromValue);
    CHECK(!Keyframes(transition, @"dpPeekopacity"), "and its old fade is gone");
    gSeedFromPresentation = gClearFirst = NO;
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating && OurCount(host) == 0; }), "it opens and leaves nothing behind");
    CHECK(![transition animationForKey:@"dpPeekreopenFade"] && dim.alphaValue == 1, "not even the smoothing");

    DiaSetExpanded(host, NO, NO, nil);
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "a settled close finishes");
    Settle();
    DiaSetExpanded(host, YES, NO, nil);
    CHECK(![transition animationForKey:@"dpPeekreopenFade"] && !Keyframes(transition, @"dpPeekopacity"), "and reopening one adds no smoothing");
    CHECK(MeshGap(Keyframes(transition, @"dpPeekmeshTransform").values.firstObject, full) < 1e-6, "but starts inside the link, %.6f apart", MeshGap(Keyframes(transition, @"dpPeekmeshTransform").values.firstObject, full));
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "and opens");
    SetDefault(@"nativePeekSpeed", nil);
    [window close];
}

static void TestMidOpenExpand(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    NSView *root = window.contentView;
    NSView *destination = [[NSView alloc] initWithFrame:NSMakeRect(40, 30, 900, 560)];
    destination.wantsLayer = YES;
    [root addSubview:destination];
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *controller = [Controller new];
    controller.view = host;
    controller->hasPresented = YES;
    DiaSetExpanded(host, YES, NO, nil);
    DPPeekState *state = DPPeekStateOf(host, NO);
    PumpMidFlight(2, ^BOOL { return CACurrentMediaTime() - state.startedAt >= 0.06 && Layer(host, @"T").presentationLayer != nil; });
    CHECK(host->isAnimating && state.active && CACurrentMediaTime() - state.startedAt < state.duration, "Peek is still opening");
    NSRect link = [destination convertRect:[host convertRect:gLink toView:nil] fromView:nil];
    NSRect card = [destination convertRect:[host convertRect:host->expandedFrame toView:nil] fromView:nil];
    NSView *content = host->contentView;
    Teardown(host, destination, LandsBefore);
    CASpringAnimation *grow = (CASpringAnimation *)[content.layer animationForKey:@"dpPeekGrow"];
    CHECK([grow isKindOfClass:CASpringAnimation.class], "the page springs into its tab");
    NSRect start = Moved([grow.fromValue CATransform3DValue], content.layer.anchorPoint, content.frame);
    CHECK(NSWidth(start) > NSWidth(link) + 5 && NSWidth(start) < NSWidth(card) - 5 && NSHeight(start) > NSHeight(link) + 5 && NSHeight(start) < NSHeight(card) - 5,
          "from partway between the link and the full card, not the full card: %@ between %@ and %@", NSStringFromRect(start), NSStringFromRect(link), NSStringFromRect(card));
    CATransform3D from = [grow.fromValue CATransform3DValue];
    CHECK(from.m11 < NSWidth(card) / NSWidth(content.frame) - 0.01 && from.m11 > NSWidth(link) / NSWidth(content.frame) &&
              from.m22 < NSHeight(card) / NSHeight(content.frame) - 0.01 && from.m22 > NSHeight(link) / NSHeight(content.frame),
          "so the page's scale is smaller than the card's, %.3f by %.3f against %.3f by %.3f", from.m11, from.m22, NSWidth(card) / NSWidth(content.frame), NSHeight(card) / NSHeight(content.frame));
    CHECK(DPPumpUntil(^BOOL { return GhostCount(root) == 0 && content.layer.animationKeys.count == 0; }), "and leaves nothing behind");
    [window close];
}

static void TestHiddenClosed(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    NSView *root = window.contentView;
    NSView *destination = [[NSView alloc] initWithFrame:NSMakeRect(40, 30, 900, 560)];
    [root addSubview:destination];
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *controller = [Controller new];
    controller.view = host;
    controller->hasPresented = YES;
    OpenAndSettle(host);
    DiaSetExpanded(host, NO, NO, nil);
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "a close completes");
    Settle();
    CALayer *transition = Layer(host, @"T");
    CHECK(Keyframes(transition, @"dpPeekmeshTransform") && OurCount(host) > 0, "the collapsed end is held until Dia hides the host");
    [host setHidden:YES];
    CHECK(OurCount(host) == 0 && !Keyframes(transition, @"dpPeekmeshTransform") && !DPPeekStateOf(host, NO).active, "hiding a closed host lets go of every animation of ours");
    [host setHidden:YES];
    NSView *content = host->contentView;
    controller->isDismissing = NO;
    host->contentView = nil;
    [content removeFromSuperview];
    [destination addSubview:content];
    [host removeFromSuperview];
    for (int turn = 0; turn < 6; turn++) DPDrainMainQueue(0);
    CHECK(GhostCount(root) == 0 && ![content.layer animationForKey:@"dpPeekGrow"], "taking away a closed host afterwards isn't mistaken for an expand, whatever the controller says");

    Host *open = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    OpenAndSettle(open);
    DiaSetExpanded(open, NO, NO, nil);
    CHECK(DPPumpUntil(^BOOL { return !open->isAnimating; }), "another closes");
    [open removeFromSuperview];
    CHECK(OurCount(open) == 0, "and removing it from the window lets go too");
    [window close];
}

static void TestRetarget(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    CALayer *transition = Layer(host, @"T"), *card = Layer(host, @"C"), *container = Layer(host, @"X");
    DiaSetExpanded(host, YES, NO, nil);
    DPPeekState *state = DPPeekStateOf(host, NO);
    PumpMidFlight(2, ^BOOL { return CACurrentMediaTime() - state.startedAt >= 0.06 && Layer(host, @"T").presentationLayer != nil; });
    CAKeyframeAnimation *before = Keyframes(transition, @"dpPeekmeshTransform");
    CAKeyframeAnimation *old = [before copy];
    double cut = (CACurrentMediaTime() - state.startedAt) / state.duration;
    host->expandedFrame = NSMakeRect(100, 0, 700, 500);
    for (NSString *role in @[ @"T", @"C", @"X", @"S" ]) Layer(host, role).anchorPoint = CGPointMake(0.5, 0.5);  // Dia keeps its layers anchored at the middle.
    [host layout];
    CAKeyframeAnimation *after = Keyframes(transition, @"dpPeekmeshTransform");
    CHECK(after && after != before && NSEqualRects(state.cardFrame, host->expandedFrame), "a card that changes size while it opens is warped again");
    CHECK(NSEqualRects([Basic(transition, @"dpPeekbounds").toValue rectValue], NSMakeRect(-kPad, -kPad, 700 + 2 * kPad, 500 + 2 * kPad)) &&
              NSEqualPoints([Basic(transition, @"dpPeekposition").toValue pointValue], NSMakePoint(450, 250)),
          "the held card follows, bounds %@", NSStringFromRect([Basic(transition, @"dpPeekbounds").toValue rectValue]));
    CHECK(NSEqualRects([Basic(card, @"dpPeekbounds").toValue rectValue], NSMakeRect(0, 0, 700, 500)) && NSEqualRects([Basic(container, @"dpPeekbounds").toValue rectValue], NSMakeRect(0, 0, 700, 500)) &&
              NSEqualPoints([Basic(card, @"dpPeekposition").toValue pointValue], NSMakePoint(350, 250)),
          "and so are the card and its page");
    CGPathRef path = (__bridge CGPathRef)Basic(card, @"dpPeekshadowPath").toValue;
    CHECK(path && fabs(CGRectGetWidth(CGPathGetBoundingBox(path)) - 700) < 1e-6 && fabs(CGRectGetHeight(CGPathGetBoundingBox(path)) - 500) < 1e-6, "with its shadow");
    CGFloat gap = MeshGapAt(old, cut, after.values.firstObject);
    CHECK(gap < 0.05 && MeshGap(after.values.firstObject, after.values.lastObject) > 0.05, "the new mesh picks up from where the old one was, %.4f apart", gap);
    NSUInteger keys = OurCount(host);
    [host layout];
    CHECK(Keyframes(transition, @"dpPeekmeshTransform") == after && OurCount(host) == keys, "laying out again with nothing changed leaves it alone");

    NSRect area = host.frame;
    host.frame = NSMakeRect(NSMinX(area), NSMinY(area), NSWidth(area) - 120, NSHeight(area));
    [host layout];
    CHECK(Keyframes(transition, @"dpPeekmeshTransform") != after && NSEqualRects(state.areaFrame, host.bounds), "so does the window changing size under it");
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating && OurCount(host) == 0; }), "it settles and leaves nothing behind");

    DiaSetExpanded(host, NO, NO, nil);
    PumpMidFlight(2, ^BOOL { return CACurrentMediaTime() - state.startedAt >= 0.06; });
    CAKeyframeAnimation *closing = Keyframes(transition, @"dpPeekmeshTransform");
    host->expandedFrame = NSMakeRect(100, 0, 760, 540);
    [host layout];
    CHECK(Keyframes(transition, @"dpPeekmeshTransform") != closing && Keyframes(transition, @"dpPeekopacity") && !Keyframes(transition, @"dpPeekmeshTransform").removedOnCompletion,
          "a close is warped again too, and still fades and holds");
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "and completes");
    [window close];
}

static void TestGrowFlipped(void) {
    DPPeekAnimation.on = YES;
    for (int contentFlipped = 0; contentFlipped < 2; contentFlipped++) {
        NSWindow *window = MakeWindow();
        NSView *root = window.contentView;
        NSView *destination = [[DPTestFlipped alloc] initWithFrame:NSMakeRect(40, 30, 900, 560)];
        destination.wantsLayer = YES;
        [root addSubview:destination];
        Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
        if (contentFlipped) {
            [host->contentView removeFromSuperview];
            host->contentView = [[DPTestFlipped alloc] initWithFrame:NSMakeRect(0, 0, kWidth, kHeight)];
            host->contentView.wantsLayer = YES;
            [DPTestHostContainer(host) addSubview:host->contentView];
        }
        Controller *controller = [Controller new];
        controller.view = host;
        controller->hasPresented = YES;
        OpenAndSettle(host);
        Settle();
        NSRect card = [destination convertRect:[host convertRect:host->expandedFrame toView:nil] fromView:nil];
        NSView *content = host->contentView;
        Teardown(host, destination, LandsBefore);
        CheckGrow(content, card, contentFlipped ? "a flipped page in a flipped tab" : "an unflipped page in a flipped tab");
        content.layer.transform = [[content.layer animationForKey:@"dpPeekGrow"] isKindOfClass:CASpringAnimation.class] ? [((CASpringAnimation *)[content.layer animationForKey:@"dpPeekGrow"]).fromValue CATransform3DValue] : CATransform3DIdentity;
        CHECK(fabs(NSMinX(content.layer.frame) - NSMinX(card)) < 1e-6 && fabs(NSMinY(content.layer.frame) - NSMinY(card)) < 1e-6 && fabs(NSHeight(content.layer.frame) - NSHeight(card)) < 1e-6,
              "and Core Animation puts the layer on the card, got %@", NSStringFromRect(NSRectFromCGRect(content.layer.frame)));
        content.layer.transform = CATransform3DIdentity;
        CHECK(DPPumpUntil(^BOOL { return GhostCount(root) == 0 && content.layer.animationKeys.count == 0; }), "and it settles");
        [window close];
    }
}

static void TestMounted(void) {
    DPPeekAnimation.on = YES;
    CHECK(DPPeekMountedCount == 0, "no Peek is mounted to start with, %ld", (long)DPPeekMountedCount);
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    CHECK(DPPeekMountedCount == 1, "a host in a window is mounted, %ld", (long)DPPeekMountedCount);
    CABasicAnimation *probe = [CABasicAnimation animationWithKeyPath:@"position"];
    host->isAnimating = YES;
    DPTestHostExpanded(host) = YES;
    [Layer(host, @"T") addAnimation:probe forKey:@"position"];
    CHECK(Basic(Layer(host, @"T"), @"dpPeekposition") && ![Layer(host, @"T") animationForKey:@"position"], "while one is, its animations are looked at");
    host->isAnimating = NO;
    DPTestHostExpanded(host) = NO;
    [host removeFromSuperview];
    CHECK(DPPeekMountedCount == 0, "taking it out of the window unmounts it, %ld", (long)DPPeekMountedCount);
    host->isAnimating = YES;
    DPTestHostExpanded(host) = YES;
    [Layer(host, @"T") addAnimation:probe forKey:@"position"];
    CHECK([Layer(host, @"T") animationForKey:@"position"] && OurCount(host) == 0, "with none mounted, no animation is looked at");
    host->isAnimating = NO;
    Host *second = MakeHost(window, NSMakeRect(220, 380, 300, 40), NO);
    Host *third = MakeHost(window, NSMakeRect(220, 380, 300, 40), NO);
    CHECK(DPPeekMountedCount == 2 && second.window && third.window, "mounting counts every host, %ld", (long)DPPeekMountedCount);
    window.contentView = [NSView new];
    CHECK(DPPeekMountedCount == 0 && second.window == nil, "and replacing the window's views unmounts them all, %ld", (long)DPPeekMountedCount);
    NSWindow *other = MakeWindow();
    Host *placed = MakeHost(other, NSMakeRect(220, 380, 300, 40), NO);
    DPPeekAnimation.apply(&DPPeekAnimation);
    CHECK(DPPeekMountedCount == 1 && placed.window == other, "applying counts the hosts already there, %ld", (long)DPPeekMountedCount);
    [placed removeFromSuperview];
    [window close];
    [other close];
}

static IMP gDropOriginal;
static IMP gDropStub;

// Core Animation sometimes never calls a completion block; with this on none is called at all.
static void DropCompletionBlocks(BOOL drop) {
    Method method = class_getClassMethod(CATransaction.class, @selector(setCompletionBlock:));
    if (drop && !gDropStub) {
        gDropOriginal = method_getImplementation(method);
        gDropStub = imp_implementationWithBlock(^(id self, void (^block)(void)) {});
        method_setImplementation(method, gDropStub);
    } else if (!drop && gDropStub) {
        method_setImplementation(method, gDropOriginal);
        imp_removeBlock(gDropStub);
        gDropStub = gDropOriginal = NULL;
    }
}

static void TestGhosts(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    NSView *root = window.contentView;
    NSView *destination = [[NSView alloc] initWithFrame:NSMakeRect(40, 30, 900, 560)];
    destination.wantsLayer = YES;
    [root addSubview:destination];
    Host *first = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES), *second = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *firstController = [Controller new], *secondController = [Controller new];
    firstController.view = first;
    secondController.view = second;
    firstController->hasPresented = secondController->hasPresented = YES;
    OpenAndSettle(first);
    OpenAndSettle(second);
    Teardown(first, destination, LandsLate);
    DPPeekDimView *ghost = FindGhost(root);
    CHECK(ghost && GhostCount(root) == 1, "an expand leaves one backdrop");
    Teardown(second, destination, LandsAfter);
    DPPeekDimView *other = FindGhost(root);
    CHECK(other && other != ghost && GhostCount(root) == 1 && ghost.superview == nil, "a second expand right after it takes over the first's backdrop instead of stacking on it, %lu", (unsigned long)GhostCount(root));
    for (int turn = 0; turn < 8; turn++) DPDrainMainQueue(0);
    CHECK(GhostCount(root) == 1 && ghost.superview == nil, "and the first expand finding its page afterwards doesn't bring that backdrop back, %lu", (unsigned long)GhostCount(root));
    CASpringAnimation *fade = (CASpringAnimation *)[other.layer animationForKey:@"dpPeekopacity"];
    CHECK(fade.removedOnCompletion && fade.fillMode == kCAFillModeBackwards && [fade.fromValue doubleValue] > 0.9, "which fades from as dark as the darkest of them");
    CHECK(DPPumpUntil(^BOOL { return GhostCount(root) == 0; }), "and goes");

    Host *third = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *thirdController = [Controller new];
    thirdController.view = third;
    thirdController->hasPresented = YES;
    OpenAndSettle(third);
    Settle();
    Teardown(third, destination, LandsAfter);
    DPPeekDimView *fading = FindGhost(root);
    PumpMidFlight(2, ^BOOL {
        CALayer *p = fading.layer.presentationLayer;
        return p && p.opacity > 0.05 && p.opacity < 0.92;
    });
    CGFloat level = fading.layer.presentationLayer.opacity;
    CHECK(fading && level > 0.02 && level < 0.98, "a backdrop is fading, %.3f", level);
    Host *next = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    DiaSetExpanded(next, YES, NO, nil);
    CASpringAnimation *dim = (CASpringAnimation *)[DPPeekDimFor(next, NO).layer animationForKey:@"dpPeekopacity"];
    CHECK(GhostCount(root) == 0 && fading.superview == nil, "a new Peek takes the fading backdrop out of the window");
    CHECK([dim.fromValue doubleValue] > 0.02 && fabs([dim.fromValue doubleValue] - level) < 0.15, "and darkens from where it was, %@ for %.3f", dim.fromValue, level);
    CHECK(DPPumpUntil(^BOOL { return !next->isAnimating; }), "it opens");

    Host *last = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *lastController = [Controller new];
    lastController.view = last;
    lastController->hasPresented = YES;
    OpenAndSettle(last);
    Settle();
    DropCompletionBlocks(YES);
    CFTimeInterval start = CACurrentMediaTime();
    Teardown(last, destination, LandsAfter);
    CHECK(GhostCount(root) == 1, "another expand leaves its backdrop");
    BOOL gone = DPPumpUntil(^BOOL { return GhostCount(root) == 0; });
    DropCompletionBlocks(NO);
    CHECK(gone && CACurrentMediaTime() - start < 2, "which still goes when Core Animation never says its fade is over, after %.2f s", CACurrentMediaTime() - start);
    [window close];
}

static void TestMemo(void) {
    NSRect card = NSMakeRect(100, 0, 800, 560);
    DPPeekGenieSpec spec = {.card = card, .outer = NSInsetRect(card, -kPad, -kPad), .link = NSMakeRect(220, 400, 300, 40), .area = NSMakeRect(0, 0, 1000, 600),
                            .response = 0.267, .radius = 12, .linkRadius = 9, .shadow = 0.25, .genie = YES, .opening = YES, .fadesShadow = YES};
    NSDictionary<NSString *, CAKeyframeAnimation *> *a = DPPeekGenieAnimations(spec), *b = DPPeekGenieAnimations(spec);
    CAKeyframeAnimation *meshA = a[@"meshTransform"], *meshB = b[@"meshTransform"];
    CHECK(meshA != meshB && meshA.values.count == meshB.values.count && meshA.values.count >= 29 && meshA.values.count <= 49 && meshA.values.count == meshA.keyTimes.count,
          "the same warp asked for twice comes as two animations of 29 to 49 samples, got %lu", (unsigned long)meshA.values.count);
    CHECK(meshA.values.firstObject == meshB.values.firstObject && meshA.values.lastObject == meshB.values.lastObject, "that share their samples");
    meshA.beginTime = 7;
    CHECK(meshB.beginTime == 0 && DPPeekGenieAnimations(spec)[@"meshTransform"].beginTime == 0, "so one being attached and started leaves the others alone");
    DPPeekGenieSpec closing = spec;
    closing.opening = NO;
    NSDictionary *c = DPPeekGenieAnimations(closing);
    CHECK(c[@"opacity"] && !a[@"opacity"] && [c[@"shadowOpacity"] values] != [a[@"shadowOpacity"] values], "another direction is another warp");
    DPPeekGenieSpec flat = spec;
    flat.skipMesh = YES;
    NSDictionary *d = DPPeekGenieAnimations(flat);
    CHECK(!d[@"meshTransform"] && d[@"cornerRadius"] && d[@"shadowOpacity"], "a warp with no mesh builds none");

    for (int opening = 0; opening < 2; opening++) {
        for (int resumed = 0; resumed < 2; resumed++) {
            DPPeekGenieSpec warp = spec;
            warp.opening = opening;
            warp.hasAwayFrom = resumed;
            warp.awayFrom[0] = warp.awayFrom[1] = warp.awayFrom[2] = 0.4;
            NSArray *shadows = DPPeekGenieAnimations(warp)[@"shadowOpacity"].values;
            double first = [shadows.firstObject doubleValue], last = [shadows.lastObject doubleValue], start = resumed ? 0.4 : opening ? 1 : 0;
            CHECK(fabs(first - 0.25 * (1 - start)) < 1e-9 && fabs(last - (opening ? 0.25 : 0)) < 0.001,
                  "%s from %s starts where it was told and ends where it should, %.4f to %.4f", opening ? "opening" : "closing", resumed ? "0.4" : "its end", first, last);
        }
    }
    CFTimeInterval rows[3];
    CHECK(DPPeekGenieRows(spec, rows) > rows[1] && rows[0] != rows[2], "the genie pulls its rows at different speeds");
}

static void TestUnseenOnce(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), NO);
    DPTestHostExpanded(host) = YES;
    DiaSetModel(host, YES);
    gMeshAdds = 0;
    DiaSetExpanded(host, NO, NO, nil);
    CHECK(gMeshAdds == 2, "a Peek the tweak never saw open is warped once, then corrected once, not three times, got %d", gMeshAdds);
    CAKeyframeAnimation *radius = Keyframes(Layer(host, @"C"), @"dpPeekcornerRadius"), *shadow = Keyframes(Layer(host, @"C"), @"dpPeekshadowOpacity");
    CHECK(fabs([radius.values.firstObject doubleValue] - 12) < 1e-9 && fabs([shadow.values.firstObject doubleValue] - 0.25) < 1e-9, "and the correction has Dia's corners and shadow");
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "it completes");
    [window close];
}

static void DrainTurns(int turns) {
    for (int turn = 0; turn < turns; turn++) DPDrainMainQueue(0);
}

// Leaving a tab with a Peek open parks it, page and all, and must not look like expanding it into a tab.
static void TestParking(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    NSView *root = window.contentView;
    DPScriptWindowMock *script = Script(window, @"tab-A");
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *controller = [Controller new];
    controller.view = host;
    controller->hasPresented = YES;
    OpenAndSettle(host);
    Settle();
    DPPeekState *state = DPPeekStateOf(host, NO);
    NSView *content = host->contentView;
    CHECK([state.tabID isEqualToString:@"tab-A"], "an open Peek knows which tab it is on, got %@", state.tabID);

    script.activeTab.tabId = @"tab-B";
    [controller removeFromParentViewController];
    [host removeFromSuperview];
    CHECK(GhostCount(root) == 0 && !state.handedOff && state.hiddenAt == 0, "leaving for another tab adds no backdrop over it and doesn't hand the Peek off");
    [host setHidden:YES];
    DPTestHostExpanded(host) = NO;
    host->isAnimating = NO;
    [host setHidden:YES];
    [host layout];
    DrainTurns(8);
    CHECK(GhostCount(root) == 0 && content.layer.animationKeys.count == 0, "parking leaves no backdrop and animates no page");

    // Back on the first tab, Dia builds a new host around the same page.
    script.activeTab.tabId = @"tab-A";
    Host *second = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    [content removeFromSuperview];
    [DPTestHostContainer(second) addSubview:content];
    second->contentView = content;
    OpenAndSettle(second);
    DrainTurns(8);
    CHECK(GhostCount(root) == 0 && ![content.layer animationForKey:@"dpPeekGrow"], "coming back grows nothing and adds no backdrop");
    CHECK([DPPeekStateOf(second, NO).tabID isEqualToString:@"tab-A"], "the new host knows its tab");

    // Closing it later for real still hands nothing off, but expanding it still does.
    NSView *destination = [[NSView alloc] initWithFrame:NSMakeRect(40, 30, 900, 560)];
    destination.wantsLayer = YES;
    [root addSubview:destination];
    script.activeTab.tabId = @"tab-C";
    Teardown(second, destination, LandsBefore);
    CHECK(FindGhost(root) && GhostCount(root) == 1 && [content.layer animationForKey:@"dpPeekGrow"],
          "expanding into a new tab, which Dia selects, still hands the Peek off");
    CHECK(DPPumpUntil(^BOOL { return GhostCount(root) == 0 && content.layer.animationKeys.count == 0; }), "and settles");
    NoScripting();
    [window close];
}

static void TestExpandKeepsTab(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    NSView *root = window.contentView;
    DPScriptWindowMock *script = Script(window, @"tab-A");
    NSView *destination = [[NSView alloc] initWithFrame:NSMakeRect(40, 30, 900, 560)];
    destination.wantsLayer = YES;
    [root addSubview:destination];
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *controller = [Controller new];
    controller.view = host;
    OpenAndSettle(host);
    Settle();
    NSView *content = host->contentView;
    CHECK([DPPeekStateOf(host, NO).tabID isEqualToString:@"tab-A"], "the Peek is on the first tab");
    // Expanding into a split view leaves the tab in front where it was, with the page already out of the host.
    CHECK([script.activeTab.tabId isEqualToString:@"tab-A"], "the tab doesn't change");
    Teardown(host, destination, LandsAfter);
    CHECK(GhostCount(root) == 1, "expanding without changing tab still hands the Peek off");
    CHECK(DPPumpUntil(^BOOL { return [content.layer animationForKey:@"dpPeekGrow"] != nil; }), "and grows the page in its place");
    CHECK(DPPumpUntil(^BOOL { return GhostCount(root) == 0 && content.layer.animationKeys.count == 0; }), "and settles");
    NoScripting();
    [window close];
}

// With nothing to say which tab is in front, a page that comes back inside another Peek is not a page that landed in a tab.
static void TestReturnIntoAnotherHost(void) {
    DPPeekAnimation.on = YES;
    NoScripting();
    NSWindow *window = MakeWindow();
    NSView *root = window.contentView;
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    Controller *controller = [Controller new];
    controller.view = host;
    OpenAndSettle(host);
    Settle();
    NSView *content = host->contentView;
    [host removeFromSuperview];
    CHECK(GhostCount(root) == 1, "without scripting a host leaving while showing is still handed off");
    Host *second = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    [content removeFromSuperview];
    [DPTestHostContainer(second) addSubview:content];
    second->contentView = content;
    DrainTurns(8);
    CHECK(![content.layer animationForKey:@"dpPeekGrow"], "a page back inside a Peek isn't grown as if it had landed in a tab");
    CHECK(DPPumpUntil(^BOOL { return GhostCount(root) == 0; }), "and the backdrop still goes");
    [second removeFromSuperview];
    [window close];
}

static void TestRetargetBadShadow(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    CALayer *card = Layer(host, @"C");
    DiaSetExpanded(host, YES, NO, nil);
    DPPeekState *state = DPPeekStateOf(host, NO);
    PumpMidFlight(2, ^BOOL { return CACurrentMediaTime() - state.startedAt >= 0.06; });
    CAKeyframeAnimation *mesh = Keyframes(Layer(host, @"T"), @"dpPeekmeshTransform");
    for (id toValue in @[ @42, @"not a path", [NSNull null], [NSValue valueWithRect:NSMakeRect(0, 0, 1, 1)] ]) {
        CABasicAnimation *held = [CABasicAnimation animationWithKeyPath:@"shadowPath"];
        held.toValue = toValue;
        held.duration = 1;
        [card addAnimation:held forKey:@"dpPeekshadowPath"];
        host->expandedFrame = NSMakeRect(100, 0, NSWidth(host->expandedFrame) == 700 ? 760 : 700, 500);
        [host layout];
        CHECK(Keyframes(Layer(host, @"T"), @"dpPeekmeshTransform") && NSEqualRects(state.cardFrame, host->expandedFrame) && Basic(card, @"dpPeekshadowPath").toValue == toValue,
              "a held shadow that isn't a path is left alone by a retarget, which still warps the card, for %@", [toValue class]);
    }
    CHECK(mesh != nil, "the card was warping to begin with");
    CHECK(DPPumpUntil(^BOOL { return !host->isAnimating; }), "the open completes");
    [window close];
}

// A pass that has settled has nothing left to absorb, so the next spring starts a new warp instead of joining it.
static void TestSettledPass(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    OpenAndSettle(host);
    DPPeekState *state = DPPeekStateOf(host, NO);
    CHECK(DPPumpUntil(^BOOL { return CACurrentMediaTime() - state.startedAt >= state.duration && OurCount(host) == 0; }), "the open pass has settled");
    CHECK(state.handled != 0 && state.opening, "and left its bits behind");
    CFTimeInterval before = state.startedAt;
    state.handled = 1;
    host->isAnimating = YES;
    CABasicAnimation *spring = [CABasicAnimation animationWithKeyPath:@"cornerRadius"];
    spring.fromValue = @0;
    spring.toValue = @12;
    spring.duration = 0.2;
    __block BOOL done = NO;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{ done = YES; }];
    [Layer(host, @"C") addAnimation:spring forKey:@"cornerRadius"];
    CHECK(state.startedAt > before && Keyframes(Layer(host, @"T"), @"dpPeekmeshTransform") != nil,
          "a spring that arrives after the last pass settled starts a new warp instead of being absorbed by it");
    [CATransaction commit];
    CHECK(DPPumpUntil(^BOOL { return done; }), "the new warp completes");
    host->isAnimating = NO;
    Settle();
    CHECK(OurCount(host) == 0, "and leaves nothing behind, %lu left", (unsigned long)OurCount(host));
    [window close];
}

// Dia 1.61 makes transitionSourceImageView lazy, so Peeks opened without a source snapshot leave it nil.
static void TestNilSource(void) {
    DPPeekAnimation.on = YES;
    NSWindow *window = MakeWindow();
    Host *host = MakeHost(window, NSMakeRect(220, 380, 300, 40), YES);
    [DPTestHostSource(host) removeFromSuperview];
    DPTestHostSource(host) = nil;

    DPPeekHostInfo info;
    CHECK(DPPeekReadHost(host, &info) && info.source == nil && info.transition == DPTestHostTransition(host) &&
              info.card == DPTestHostCard(host) && info.container == DPTestHostContainer(host),
          "DPPeekReadHost accepts a host whose lazy transitionSourceImageView is nil");

    DPTestHostExpanded(host) = YES;
    DPPeekSync(host);
    DPPeekDimView *dim = DPPeekDimFor(host, NO);
    CHECK(dim && dim.alphaValue == 1 && host.subviews.firstObject == dim, "DPPeekSync adds and darkens the backdrop with a nil source image view");
    CHECK(DPPeekAnimation.verify(&DPPeekAnimation) == nil, "verify passes with a nil source image view");

    DPPeekRestore(host);
    DPTestHostExpanded(host) = YES;
    host->isAnimating = YES;
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"transform"];
    spring.fromValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    spring.toValue = [NSValue valueWithCATransform3D:CATransform3DIdentity];
    CHECK(DPPeekIntercept(Layer(host, @"T"), spring, @"transform"), "DPPeekIntercept warps a host whose lazy transitionSourceImageView is nil");
    CHECK(Keyframes(Layer(host, @"T"), @"dpPeekmeshTransform") != nil && Basic(Layer(host, @"T"), @"dpPeektransform") != nil &&
              DPPeekDimFor(host, NO) != nil,
          "intercepting with a nil source image view installs the mesh, transform hold and backdrop");
    host->isAnimating = NO;
    DPPeekRestore(host);
    [window close];
}

int main(void) {
    @autoreleasepool {
        DPArmTestWatchdog(120);
        setenv("DIATWEAKS_DOMAIN", [NSString stringWithFormat:@"com.diapatches.peek-animation.%d", getpid()].UTF8String, 1);
        [NSApplication sharedApplication];
        CHECK(DPTestPeekNamesOnly(YES), "only this Dia's Peek classes are registered");
        DPPeekAnimation.install();
        DPHook("CALayer", @selector(addAnimation:forKey:), (IMP)CountMeshAdds);
        DPHookClass(NSWorkspace.class, @selector(accessibilityDisplayShouldReduceMotion), (IMP)DPWorkspace_shouldReduceMotion);
        CHECK(!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion, "Reduce Motion is off by default for this test");
        CHECK(!DPPeekAnimation.unavailable && DPPeekKnowsHost(), "the fake Dia has everything the tweak reads");
        DPRunTest(TestMounted);
        DPRunTest(TestOff);
        DPRunTest(TestInterrupted);
        DPRunTest(TestUnseen);
        DPRunTest(TestUnseenOnce);
        DPRunTest(TestMemo);
        DPRunTest(TestOpen);
        DPRunTest(TestNilSource);
        DPRunTest(TestOptions);
        DPRunTest(TestClose);
        DPRunTest(TestTug);
        DPRunTest(TestUnknown);
        DPStage("expand");
        for (Landing landing = LandsBefore; landing <= LandsNever; landing++) TestExpand(landing);
        DPRunTest(TestNotExpand);
        DPRunTest(TestBothRemovals);
        DPRunTest(TestReversal);
        DPRunTest(TestRetarget);
        DPRunTest(TestMidOpenExpand);
        DPRunTest(TestHiddenClosed);
        DPRunTest(TestGrowFlipped);
        DPRunTest(TestGhosts);
        DPRunTest(TestHiddenStamp);
        DPRunTest(TestReduceMotion);
        DPRunTest(TestReduceMotionExpand);
        DPRunTest(TestDegenerate);
        DPRunTest(TestDraggedLink);
        DPRunTest(TestToggle);
        DPRunTest(TestParking);
        DPRunTest(TestExpandKeepsTab);
        DPRunTest(TestReturnIntoAnotherHost);
        DPRunTest(TestRetargetBadShadow);
        DPRunTest(TestSettledPass);
        NoScripting();
        unsetenv("DIATWEAKS_DOMAIN");
        if (failures) return 1;
        puts("PASS: Peek animation off, open, close, tug, expand, Reduce Motion, options and toggling");
    }
    return 0;
}
