#import "Patches/PeekDragLinks/PeekDragLinks.h"
#import "Patches/PeekAnimation/PeekAnimation.h"
#import <objc/message.h>

static const CGSize DPZoneCard = {120, 84};
static const CGFloat DPZoneGap = 24, DPZoneReach = 20, DPZoneRoom = 90;

@interface DPPeekZone : NSView <NSDraggingDestination>
@property (nonatomic, strong) CALayer *card, *tint, *icon;
@property (nonatomic, strong) CAShapeLayer *dash;
@property (nonatomic, strong) CATextLayer *label;
@property (nonatomic, strong) NSImage *idleIcon, *hoverIcon;
@property (nonatomic, strong) NSColor *idle, *accent, *line;
@property (nonatomic) NSPoint link;
@property (nonatomic, weak) id source;
@property (nonatomic) BOOL hovered;
@end

typedef NS_ENUM(NSUInteger, DPDragZonePhase) { DPDragZoneShown, DPDragZoneFading };

@interface DPDragZoneSession : NSObject
@property (nonatomic) DPDragZonePhase phase;
@property (nonatomic) NSPanel *panel;
@property (nonatomic) NSTimer *releaseTimer;
@end

@implementation DPDragZoneSession
@end

static DPDragZoneSession *DPCurrentZone;
static BOOL DPZoneNative;
// Each page's delegate, kept from the link's status text the way Peek keeps the hovered one, since a page can't be asked for it.
static NSMapTable *DPZoneDelegates;
NSTimeInterval DPPeekDragZoneFade = 0.35;

static NSImage *DPZoneIcon(NSColor *color) {
    NSImageSymbolConfiguration *config = [[NSImageSymbolConfiguration configurationWithPointSize:16 weight:NSFontWeightSemibold]
        configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[ color ]]];
    return [[NSImage imageWithSystemSymbolName:@"eye.fill" accessibilityDescription:nil] imageWithSymbolConfiguration:config];
}

static void DPZoneSpring(CALayer *layer, NSString *keyPath, id to, CFTimeInterval response, CGFloat damping) {
    CASpringAnimation *spring = DPPeekSpring(keyPath, response, damping);
    spring.fromValue = [(layer.presentationLayer ?: layer) valueForKeyPath:keyPath];
    spring.toValue = to;
    DPWithoutAnimation(^{
        [layer setValue:to forKeyPath:keyPath];
        [layer addAnimation:spring forKey:keyPath];
    });
}

static NSWindow *DPZoneWindowOf(id page) {
    id native = [page respondsToSelector:@selector(nativeView)] ? ((id (*)(id, SEL))objc_msgSend)(page, @selector(nativeView)) : nil;
    return [native isKindOfClass:NSView.class] ? ((NSView *)native).window : nil;
}

// Dia's Shift-click ends in this same call, with Peek's disposition and a new page, so Dia opens its own Peek over the source tab.
static void DPPeekOpenNative(id source, NSURL *url, NSPoint link) {
    SEL adopt = @selector(webContents:didCreateNewWebContent:targetURL:disposition:);
    id delegate = source ? [DPZoneDelegates objectForKey:source] : nil;
    NSWindow *window = DPZoneWindowOf(source);
    if (!window || !url || ![delegate respondsToSelector:adopt]) return;
    id page = DPPeekMakeNativePage(window, source, url);
    if (!page) return;
    DPPeekNoteDraggedLink(window, NSMakeRect(link.x - 40, link.y - 10, 80, 20));
    ((void (*)(id, SEL, id, id, NSURL *, NSInteger))objc_msgSend)(delegate, adopt, source, page, url, (NSInteger)DPPeekDisposition);
}

@implementation DPPeekZone

- (instancetype)initWithFrame:(NSRect)frame appearance:(NSAppearance *)appearance {
    self = [super initWithFrame:frame];
    self.appearance = appearance;
    self.layer = [CALayer layer];
    self.wantsLayer = YES;
    [self registerForDraggedTypes:@[ NSPasteboardTypeURL ]];
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self.idle = NSColor.secondaryLabelColor;
        self.line = NSColor.separatorColor;
        self.accent = [NSColor colorWithSRGBRed:0 green:0.542 blue:0.789 alpha:1];
        CGRect bounds = {CGPointZero, DPZoneCard};
        self.card = [CALayer layer];
        self.card.bounds = bounds;
        self.card.position = CGPointMake(NSMidX(self.bounds), NSMidY(self.bounds));
        self.card.cornerRadius = 20;
        self.card.cornerCurve = kCACornerCurveContinuous;
        self.card.backgroundColor = NSColor.controlBackgroundColor.CGColor;
        self.card.borderWidth = 0.5;
        self.card.borderColor = self.line.CGColor;
        self.card.shadowOpacity = 0.3;
        self.card.shadowRadius = 16;
        self.card.shadowOffset = CGSizeMake(0, -2);
        self.tint = [CALayer layer];
        self.tint.frame = bounds;
        self.tint.cornerRadius = 20;
        self.tint.cornerCurve = kCACornerCurveContinuous;
        self.tint.backgroundColor = self.accent.CGColor;
        self.tint.opacity = 0;
        self.dash = [CAShapeLayer layer];
        self.dash.frame = bounds;
        self.dash.path = CFAutorelease(CGPathCreateWithRoundedRect(CGRectInset(bounds, 10, 10), 10, 10, NULL));
        self.dash.fillColor = nil;
        self.dash.strokeColor = self.line.CGColor;
        self.dash.lineWidth = 2;
        self.dash.lineDashPattern = @[ @6, @6 ];
        self.idleIcon = DPZoneIcon(self.idle);
        self.hoverIcon = DPZoneIcon(self.accent);
        self.icon = [CALayer layer];
        self.icon.frame = CGRectMake((DPZoneCard.width - 24) / 2, 42, 24, 18);
        self.icon.contentsGravity = kCAGravityResizeAspect;
        self.icon.contents = self.idleIcon;
        self.label = [CATextLayer layer];
        self.label.frame = CGRectMake(0, 21, DPZoneCard.width, 17);
        self.label.string = @"Peek";
        self.label.font = (__bridge CFTypeRef)[NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
        self.label.fontSize = 14;
        self.label.alignmentMode = kCAAlignmentCenter;
        self.label.foregroundColor = self.idle.CGColor;
        self.label.contentsScale = self.icon.contentsScale = 2;
    }];
    for (CALayer *layer in @[ self.tint, self.dash, self.icon, self.label ]) [self.card addSublayer:layer];
    [self.layer addSublayer:self.card];
    return self;
}

- (CGPoint)rest { return CGPointMake(NSMidX(self.bounds), NSMidY(self.bounds)); }

- (void)appear:(BOOL)shown {
    if (shown) {
        DPWithoutAnimation(^{
            self.card.opacity = 0;
            [self.card setValue:@0.65 forKeyPath:@"transform.scale"];
        });
    }
    DPZoneSpring(self.card, @"transform.scale", shown ? @1 : @0.65, 0.21, 0.66);
    DPZoneSpring(self.card, @"opacity", shown ? @1 : @0, shown ? 0.21 : 0.15, shown ? 0.66 : 1);
}

- (void)pull:(CGPoint)offset {
    CGPoint from = self.card.position, to = CGPointMake(self.rest.x + offset.x, self.rest.y + offset.y);
    if (hypot(to.x - from.x, to.y - from.y) < 0.25) return;
    CASpringAnimation *spring = DPPeekSpring(@"position", 0.21, 0.66);
    spring.additive = YES;
    spring.fromValue = [NSValue valueWithPoint:NSMakePoint(from.x - to.x, from.y - to.y)];
    spring.toValue = [NSValue valueWithPoint:NSZeroPoint];
    DPWithoutAnimation(^{
        self.card.position = to;
        [self.card addAnimation:spring forKey:nil];
    });
}

- (void)setHovered:(BOOL)hovered {
    if (hovered == _hovered) return;
    _hovered = hovered;
    DPZoneSpring(self.card, @"transform.scale", hovered ? @1.15 : @1, 0.2, 0.9);
    DPZoneSpring(self.tint, @"opacity", hovered ? @0.12 : @0, 0.2, 0.9);
    [CATransaction begin];
    [CATransaction setAnimationDuration:0.15];
    self.dash.strokeColor = (hovered ? self.accent : self.line).CGColor;
    self.label.foregroundColor = (hovered ? self.accent : self.idle).CGColor;
    self.icon.contents = hovered ? self.hoverIcon : self.idleIcon;
    [CATransaction commit];
}

- (NSDragOperation)track:(id<NSDraggingInfo>)info {
    NSPoint p = [self convertPoint:info.draggingLocation fromView:nil];
    CGPoint rest = self.rest;
    CGFloat dx = p.x - rest.x, dy = p.y - rest.y, d = hypot(dx, dy);
    NSRect reach = NSInsetRect(NSMakeRect(rest.x - DPZoneCard.width / 2, rest.y - DPZoneCard.height / 2, DPZoneCard.width, DPZoneCard.height), -DPZoneReach, -DPZoneReach);
    BOOL over = NSPointInRect(p, reach);
    CGFloat pull = over ? 0.8 / (1 + d / (1.05 * DPZoneCard.width)) : 0;
    [self pull:CGPointMake(dx * pull, dy * pull)];
    self.hovered = over;
    NSDragOperation mask = info.draggingSourceOperationMask;
    return !over ? NSDragOperationNone : mask & NSDragOperationGeneric ?: mask & NSDragOperationCopy ?: mask & NSDragOperationLink;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info { return [self track:info]; }
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info { return [self track:info]; }

- (void)draggingExited:(id<NSDraggingInfo>)info {
    [self pull:CGPointZero];
    self.hovered = NO;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
    NSURL *url = [NSURL URLFromPasteboard:info.draggingPasteboard];
    if (!self.hovered || !url) return NO;
    NSPoint link = self.link;
    __weak id weakSource = self.source;
    dispatch_async(dispatch_get_main_queue(), ^{
        DPPeekOpenNative(weakSource, url, link);
    });
    return YES;
}

@end

void DPPeekHideDragZone(void) {
    DPDragZoneSession *session = DPCurrentZone;
    if (!session || session.phase != DPDragZoneShown) return;
    session.phase = DPDragZoneFading;
    [session.releaseTimer invalidate];
    session.releaseTimer = nil;
    NSPanel *panel = session.panel;
    [(DPPeekZone *)panel.contentView appear:NO];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(DPPeekDragZoneFade * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (DPCurrentZone != session) return;
        DPCurrentZone = nil;
        [panel.parentWindow removeChildWindow:panel];
        [panel orderOut:nil];
    });
}

// A drag begun while the last zone is still fading out takes that panel over instead of stacking a second one.
static NSPanel *DPZoneReusable(NSWindow *window) {
    NSPanel *panel = DPCurrentZone.panel;
    DPCurrentZone = nil;
    if (panel && panel.parentWindow == window) return panel;
    [panel.parentWindow removeChildWindow:panel];
    [panel orderOut:nil];
    return nil;
}

static void DPShowZone(NSWindow *window, NSPoint pointer, id source) {
    if (!window) return;
    DPPeekHideDragZone();
    CGFloat above = pointer.y + DPZoneGap + DPZoneCard.height / 2, below = pointer.y - DPZoneGap - DPZoneCard.height / 2;
    CGFloat y = above + DPZoneCard.height / 2 < NSMaxY([window convertRectToScreen:window.contentLayoutRect]) ? above : below;
    NSSize size = NSMakeSize(DPZoneCard.width + 2 * DPZoneRoom, DPZoneCard.height + 2 * DPZoneRoom);
    NSRect frame = NSMakeRect(pointer.x - size.width / 2, y - size.height / 2, size.width, size.height);
    NSPanel *panel = DPZoneReusable(window);
    DPPeekZone *zone = (DPPeekZone *)panel.contentView;
    if (panel) {
        [panel setFrame:frame display:NO];
        [zone setHovered:NO];
        [zone pull:CGPointZero];
    } else {
        panel = [[NSPanel alloc] initWithContentRect:frame
                                           styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                             backing:NSBackingStoreBuffered
                                               defer:NO];
        panel.opaque = NO;
        panel.backgroundColor = NSColor.clearColor;
        panel.hasShadow = NO;
        panel.releasedWhenClosed = NO;
        panel.appearance = window.effectiveAppearance;
        zone = [[DPPeekZone alloc] initWithFrame:(NSRect){NSZeroPoint, size} appearance:window.effectiveAppearance];
        panel.contentView = zone;
        [window addChildWindow:panel ordered:NSWindowAbove];
    }
    zone.link = pointer;
    zone.source = source;
    [zone appear:YES];
    DPDragZoneSession *session = [DPDragZoneSession new];
    session.panel = panel;
    DPCurrentZone = session;
    __weak DPDragZoneSession *weakSession = session;
    // A drop elsewhere ends the session only after the drag image slides home, so hide on release.
    session.releaseTimer = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *timer) {
        if (DPCurrentZone != weakSession) return [timer invalidate];
        if (!(NSEvent.pressedMouseButtons & 1)) DPPeekHideDragZone();
    }];
    [NSRunLoop.mainRunLoop addTimer:session.releaseTimer forMode:NSRunLoopCommonModes];
}

static id DPZonePageOf(NSView *view) {
    for (id page in DPPeekKnownWebContents()) {
        id native = [page respondsToSelector:@selector(nativeView)] ? ((id (*)(id, SEL))objc_msgSend)(page, @selector(nativeView)) : nil;
        if ([native isKindOfClass:NSView.class] && ([view isDescendantOf:native] || [native isDescendantOf:view])) return page;
    }
    return nil;
}

// The card only shows when dropping on it opens something: the page and its delegate are known to ask Dia’s Peek.
static id DPZoneSourceFor(NSView *view) {
    if (!DPPeekDragLinks.on || !DPZoneNative) return nil;
    id page = DPZonePageOf(view);
    return page && [DPZoneDelegates objectForKey:page] ? page : nil;
}

static NSDraggingSession *DPPage_beginDrag(NSView *self, SEL _cmd, NSArray<NSDraggingItem *> *items, NSEvent *event, id source) {
    NSDraggingSession *session = DPCallOriginal(DPPage_beginDrag, self, items, event, source);
    id page = DPZoneSourceFor(self);
    NSURL *url = page ? [NSURL URLFromPasteboard:session.draggingPasteboard] : nil;
    if (!DPIsWebURL(url)) return session;
    DPShowZone(self.window, [self.window convertPointToScreen:event.locationInWindow], page);
    return session;
}

static void DPPage_dragEnded(NSView *self, SEL _cmd, NSDraggingSession *session, NSPoint point, NSDragOperation operation) {
    DPCallOriginal(DPPage_dragEnded, self, session, point, operation);
    DPPeekHideDragZone();
}

static void DPZoneRemember(id delegate, id webContents) {
    if (!delegate || !webContents) return;
    DPPeekTrackPage(webContents);
    if (!DPZoneDelegates) DPZoneDelegates = [NSMapTable weakToWeakObjectsMapTable];
    [DPZoneDelegates setObject:delegate forKey:webContents];
}

static void DPZone_status(id self, SEL _cmd, id webContents, NSString *text) {
    DPCallOriginal(DPZone_status, self, webContents, text);
    DPZoneRemember(self, webContents);
}

static NSInteger DPZone_decidePolicy(id self, SEL _cmd, id webContents, id action) {
    DPZoneRemember(self, webContents);
    return DPCallOriginal(DPZone_decidePolicy, self, webContents, action);
}

static void DPZone_setUIDelegate(id self, SEL _cmd, id delegate) {
    DPCallOriginal(DPZone_setUIDelegate, self, delegate);
    Class expected = objc_getClass(DPDiaWebContent);
    if (expected && [delegate isKindOfClass:expected]) DPZoneRemember(delegate, self);
}

// Dia's delegate is a Swift class that may not exist yet at install, so this runs again at launch; hooking twice is a no-op.
static void DPZoneHookDelegate(void) {
    Class delegate = objc_getClass(DPDiaWebContent);
    if (!delegate) return;
    DPHook(DPDiaWebContent, @selector(webContents:didChangeStatusText:), (IMP)DPZone_status);
    if (class_getInstanceMethod(delegate, @selector(webContents:decidePolicyForNavigationAction:)))
        DPHook(DPDiaWebContent, @selector(webContents:decidePolicyForNavigationAction:), (IMP)DPZone_decidePolicy);
}

static void DPInstallPeekDragLinks(void) {
    DPZoneNative = objc_getClass("WebContentsViewCocoa") && objc_getClass(DPPeekHostViewName()) &&
                   objc_getClass(DPPeekViewControllerName()) && DPPeekKnowsHost();
    if (!DPZoneNative) {
        DPPeekDragLinks.unavailable = YES;
        DPPeekDragLinks.on = NO;
        return (void)NSLog(@"DiaPatches: Drag Links to Peek doesn't know this Dia's Peek, so it stays off");
    }
    DPNativePeekInstall();
    DPHook("WebContentsViewCocoa", @selector(beginDraggingSessionWithItems:event:source:), (IMP)DPPage_beginDrag);
    DPHook("WebContentsViewCocoa", @selector(draggingSession:endedAtPoint:operation:), (IMP)DPPage_dragEnded);
    Class page = objc_getClass(DPDiaWebContents);
    if (page && class_getInstanceMethod(page, @selector(setUIDelegate:)))
        DPHook(DPDiaWebContents, @selector(setUIDelegate:), (IMP)DPZone_setUIDelegate);
    DPZoneHookDelegate();
    DPOnLaunch(^{ DPZoneHookDelegate(); });
}

static void DPApplyPeekDragLinks(DPPatch *patch) {
    if (!patch->on) DPPeekHideDragZone();
}

static NSString *DPVerifyPeekDragLinks(DPPatch *patch) {
    Class view = objc_getClass("WebContentsViewCocoa");
    if (view && !DPIsHooked(view, @selector(beginDraggingSessionWithItems:event:source:), (IMP)DPPage_beginDrag))
        return @"link drags don't bring up the Peek card";
    if (view && !DPIsHooked(view, @selector(draggingSession:endedAtPoint:operation:), (IMP)DPPage_dragEnded))
        return @"the Peek card doesn't hide when a drag ends";
    Class delegate = objc_getClass(DPDiaWebContent);
    if (delegate && !DPIsHooked(delegate, @selector(webContents:didChangeStatusText:), (IMP)DPZone_status))
        return @"Drag Links to Peek doesn't see hovered links";
    if (!patch->on && DPCurrentZone && DPCurrentZone.phase == DPDragZoneShown) return @"the Peek card is still showing";
    return nil;
}

DP_PATCH(DPPeekDragLinks) {
    .key = @"peekDragLinks",
    .order = 110,
    .title = @"Drag Links to Peek",
    .detail = @"Drag a link and a small card appears above it. Drop the link on the card to open it in Peek, no Shift needed.",
    .symbol = @"hand.point.up.left.fill",
    .tint = @"systemMintColor",
    .section = @"Links",
    .classes = DPClasses("WebContentsViewCocoa", DPDiaPeekHostView, DPDiaPeekViewController),
    .install = DPInstallPeekDragLinks,
    .apply = DPApplyPeekDragLinks,
    .verify = DPVerifyPeekDragLinks,
    .hint = @"Works with Dia’s built-in Peek in Dia 1.59 Early Birds and later. Keep Shift-click Peek turned on in Dia → Settings → Tabs.",
};
