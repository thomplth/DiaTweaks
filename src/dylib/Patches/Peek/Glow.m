#import "Patches/Peek/Peek.h"
#import "Patches/HideToolbar/HideToolbar.h"
#import "Patches/HideToolbar/GlowPhase.h"

static const NSTimeInterval DPGlowCycle = 2;
static const NSTimeInterval DPGlowFinish = 0.3, DPGlowHold = 0.1, DPGlowFade = 0.15, DPGlowIdleInterval = 0.25;
static const CGFloat DPGlowEase = 0.15;

@interface DPPeekGlow : NSView
@property (nonatomic, weak) id page;
@property (nonatomic, strong) CAMetalLayer *shader;
@property (nonatomic, strong) CALayer *line;
@property (nonatomic, strong) NSTimer *frames, *fade;
@property (nonatomic) CGFloat fraction, shown, finishFrom;
@property (nonatomic) CFTimeInterval finishStart;
@property (nonatomic) DPGlowPhase phase;
@end

@implementation DPPeekGlow
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (BOOL)wantsUpdateLayer { return YES; }

- (instancetype)initWithPage:(id)page {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    self.page = page;
    self.wantsLayer = YES;
    self.alphaValue = 0;
    self.shader = DPProgressShaderLayer();
    if (self.shader) {
        CAGradientLayer *fade = [CAGradientLayer layer];
        fade.colors = @[(id)NSColor.blackColor.CGColor, (id)NSColor.clearColor.CGColor];
        fade.startPoint = CGPointMake(0.5, 0.35);
        fade.endPoint = CGPointMake(0.5, 1);
        self.shader.mask = fade;
        [self.layer addSublayer:self.shader];
    } else {
        self.line = [CALayer layer];
        [self.layer addSublayer:self.line];
    }
    return self;
}

- (void)dealloc { [_frames invalidate]; [_fade invalidate]; }

- (void)updateLayer {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        DPWithoutAnimation(^{ self.line.backgroundColor = NSColor.controlAccentColor.CGColor; });
    }];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    self.needsLayout = YES;
}

- (void)layout {
    [super layout];
    DPWithoutAnimation(^{
        self.shader.frame = self.bounds;
        self.shader.mask.frame = self.shader.bounds;
        self.shader.contentsScale = self.window.backingScaleFactor ?: 2;
        self.shader.drawableSize = CGSizeMake(NSWidth(self.bounds) * self.shader.contentsScale, NSHeight(self.bounds) * self.shader.contentsScale);
        [self placeLine];
    });
    if (self.shader) [self draw];
}

- (NSView *)pane {
    for (NSView *view = self.superview; view; view = view.superview)
        if ([view isKindOfClass:DPPeekCard.class]) return ((DPPeekCard *)view).pane;
    return nil;
}

- (void)placeLine { self.line.frame = NSMakeRect(0, 0, round(NSWidth(self.bounds) * self.shown), 2); }

- (void)draw {
    if (!self.shader) return DPWithoutAnimation(^{ [self placeLine]; });
    simd_float3 primary, secondary;
    DPProgressColors(self.pane, @"dia", &primary, &secondary);
    DPDrawProgressShader(self.shader, self.shown, fmod(CACurrentMediaTime(), DPGlowCycle) / DPGlowCycle, primary, secondary);
}

// Pages don't report loading here, so an idle glow looks four times a second and draws at 60 Hz only while it shows.
- (void)watch {
    BOOL wanted = self.window && !self.isHiddenOrHasHiddenAncestor;
    NSTimeInterval interval = self.phase == DPGlowIdle ? DPGlowIdleInterval : 1.0 / 60;
    if (wanted && self.frames.valid && self.frames.timeInterval == interval) return;
    [self.frames invalidate];
    self.frames = nil;
    if (!wanted) return;
    __weak DPPeekGlow *weak = self;
    self.frames = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
        if (weak) [weak step]; else [timer invalidate];
    }];
    if (interval == DPGlowIdleInterval) self.frames.tolerance = 0.05;
    [NSRunLoop.mainRunLoop addTimer:self.frames forMode:NSRunLoopCommonModes];
}

- (void)step {
    if (self.isHiddenOrHasHiddenAncestor || self.window.isMiniaturized) return;
    NSObject *page = self.page;
    BOOL loading = [DPValueForKey(page, @"isLoading") boolValue];
    if (loading && self.phase != DPGlowLoading) {
        [self.fade invalidate];
        self.fade = nil;
        self.phase = DPGlowLoading;
        self.shown = self.fraction = 0;
        self.alphaValue = 1;
    } else if (!loading && self.phase == DPGlowLoading) {
        self.phase = DPGlowFinishing;
        self.fraction = 1;
        self.finishFrom = self.shown;
        self.finishStart = CACurrentMediaTime();
    }
    [self watch];
    if (self.phase == DPGlowLoading) {
        self.fraction = MAX(self.fraction, MAX(0.1, [DPValueForKey(page, @"loadProgress") doubleValue]));
        self.shown += (self.fraction - self.shown) * DPGlowEase;
    } else if (self.phase == DPGlowFinishing) {
        CFTimeInterval since = CACurrentMediaTime() - self.finishStart;
        CGFloat t = MIN(1, since / DPGlowFinish), eased = 1 - (1 - t) * (1 - t);
        self.shown = self.finishFrom + (1 - self.finishFrom) * eased;
        if (since >= DPGlowFinish + DPGlowHold) {
            self.phase = DPGlowFading;
            self.fade = DPFadeLoadingGlow(self, DPGlowFade, ^(NSView *view) {
                DPPeekGlow *glow = (DPPeekGlow *)view;
                glow.fade = nil;
                glow.phase = DPGlowIdle;
                glow.fraction = glow.shown = 0;
                [glow watch];
            });
        }
    } else return;
    [self draw];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self watch];
    if (self.window) [self step];
}

- (void)viewDidHide {
    [super viewDidHide];
    [self watch];
}

- (void)viewDidUnhide {
    [super viewDidUnhide];
    [self watch];
    if (self.window) [self step];
}
@end

NSView *DPPeekGlowFor(id page) { return [[DPPeekGlow alloc] initWithPage:page]; }
