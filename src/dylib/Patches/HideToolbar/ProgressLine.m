#import "HideToolbar.h"
#import "GlowPhase.h"

static const CGFloat DPGlowHeight = 24, DPLineHeight = 1;
static const NSTimeInterval DPLineFade = 0.3, DPCycle = 2;
static char DPLineKey;

@interface DPProgressLineView : NSView
@property (nonatomic, strong) CAMetalLayer *glow;
@property (nonatomic, strong) CALayer *fill;
@property (nonatomic, strong) NSTimer *frames, *fade;
@property (nonatomic) CGFloat fraction, shown;
@property (nonatomic) DPGlowPhase phase;
@end

@implementation DPProgressLineView

- (instancetype)init {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    self.wantsLayer = YES;
    self.glow = DPProgressShaderLayer();
    if (self.glow) {
        self.glow.transform = CATransform3DMakeScale(1, -1, 1);
        CAGradientLayer *fade = [CAGradientLayer layer];
        fade.colors = @[(id)NSColor.blackColor.CGColor, (id)NSColor.clearColor.CGColor];
        fade.startPoint = CGPointMake(0.5, 0.35);
        fade.endPoint = CGPointMake(0.5, 1);
        self.glow.mask = fade;
        [self.layer addSublayer:self.glow];
    } else {
        self.fill = [CALayer layer];
        [self.layer addSublayer:self.fill];
    }
    return self;
}

- (void)dealloc { [_frames invalidate]; [_fade invalidate]; }

- (BOOL)wantsUpdateLayer { return YES; }

- (void)updateLayer {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        DPWithoutAnimation(^{ self.fill.backgroundColor = [NSColor.controlAccentColor CGColor]; });
    }];
    [self draw];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    self.needsLayout = YES;
}

- (NSView *)hitTest:(NSPoint)point { return nil; }

- (CGFloat)height { return self.glow ? DPGlowHeight : DPLineHeight; }

- (NSRect)fillFrame { return NSMakeRect(0, 0, round(NSWidth(self.bounds) * self.fraction), DPLineHeight); }

- (void)layout {
    [super layout];
    DPWithoutAnimation(^{
        self.fill.frame = self.fillFrame;
        self.glow.frame = self.bounds;
        self.glow.mask.frame = self.glow.bounds;
        self.glow.contentsScale = self.window.backingScaleFactor ?: 2;
        self.glow.drawableSize = CGSizeMake(NSWidth(self.bounds) * self.glow.contentsScale, NSHeight(self.bounds) * self.glow.contentsScale);
    });
    [self draw];
}

- (void)draw {
    if (!self.glow) return;
    simd_float3 primary, secondary;
    DPProgressColors(self.superview, DPChoice(&DPShowLoadingProgress), &primary, &secondary);
    CGFloat cycle = fmod(CACurrentMediaTime(), DPCycle) / DPCycle;
    DPDrawProgressShader(self.glow, self.shown, cycle, primary, secondary);
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self.frames invalidate];
    self.frames = nil;
    if (!self.window || !self.glow) return;
    __weak DPProgressLineView *weakSelf = self;
    self.frames = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *timer) {
        DPProgressLineView *me = weakSelf;
        if (!me) return [timer invalidate];
        if (me.window.isMiniaturized || me.hiddenOrHasHiddenAncestor) return;
        me.shown += (me.fraction - me.shown) * 0.15;
        [me draw];
    }];
    [NSRunLoop.mainRunLoop addTimer:self.frames forMode:NSRunLoopCommonModes];
}

- (void)setFraction:(CGFloat)fraction {
    _fraction = fraction;
    if (fraction == 0) self.shown = 0;
    self.fill.frame = self.fillFrame;
}

- (void)placeIn:(NSView *)pane {
    CGFloat height = self.height;
    NSRect frame = NSMakeRect(0, pane.isFlipped ? 0 : NSHeight(pane.bounds) - height, NSWidth(pane.bounds), height);
    if (!NSEqualRects(self.frame, frame)) self.frame = frame;
    self.autoresizingMask = NSViewWidthSizable | (pane.isFlipped ? NSViewMaxYMargin : NSViewMinYMargin);
    if (self.superview != pane || pane.subviews.lastObject != self) [pane addSubview:self positioned:NSWindowAbove relativeTo:nil];
}
@end

static DPProgressLineView *DPLineIn(NSView *pane) {
    DPProgressLineView *line = DPGet(pane, &DPLineKey);
    return line.superview == pane ? line : nil;
}

void DPShowProgressLine(NSView *pane, CGFloat fraction) {
    DPProgressLineView *line = DPGet(pane, &DPLineKey);
    if (!line) DPSet(pane, &DPLineKey, line = [DPProgressLineView new]);
    if (line.phase != DPGlowLoading || !DPLineIn(pane)) {
        [line.fade invalidate];
        line.fade = nil;
        line.phase = DPGlowLoading;
        DPWithoutAnimation(^{ line.fraction = 0; });
        line.alphaValue = 1;
    }
    [line placeIn:pane];
    line.fraction = MAX(line.fraction, fraction);
}

void DPFinishProgressLine(NSView *pane) {
    DPProgressLineView *line = DPLineIn(pane);
    if (line.phase != DPGlowLoading) return;
    line.phase = DPGlowFading;
    line.fraction = 1;
    line.fade = DPFadeLoadingGlow(line, DPLineFade, ^(NSView *view) {
        DPProgressLineView *finished = (DPProgressLineView *)view;
        finished.fade = nil;
        finished.phase = DPGlowIdle;
        [finished removeFromSuperview];
    });
}

void DPRemoveProgressLine(NSView *pane) {
    DPProgressLineView *line = DPGet(pane, &DPLineKey);
    [line.fade invalidate];
    line.fade = nil;
    line.phase = DPGlowIdle;
    [line removeFromSuperview];
}

BOOL DPShowsProgressLine(NSView *pane) {
    for (NSView *view in pane.subviews)
        if ([view isKindOfClass:DPProgressLineView.class] && view.alphaValue > 0) return YES;
    return NO;
}
