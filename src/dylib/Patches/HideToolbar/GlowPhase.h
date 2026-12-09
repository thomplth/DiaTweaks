#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

typedef NS_ENUM(NSUInteger, DPGlowPhase) { DPGlowIdle, DPGlowLoading, DPGlowFinishing, DPGlowFading };

static inline NSTimer *DPFadeLoadingGlow(NSView *view, NSTimeInterval duration, void (^finished)(NSView *)) {
    __weak NSView *weakView = view;
    CFTimeInterval start = CACurrentMediaTime();
    NSTimer *fade = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *timer) {
        NSView *glow = weakView;
        if (!glow) return [timer invalidate];
        CGFloat fraction = MIN(1, (CACurrentMediaTime() - start) / duration);
        glow.alphaValue = 1 - fraction;
        if (fraction == 1) {
            [timer invalidate];
            finished(glow);
        }
    }];
    [NSRunLoop.mainRunLoop addTimer:fade forMode:NSRunLoopCommonModes];
    return fade;
}
