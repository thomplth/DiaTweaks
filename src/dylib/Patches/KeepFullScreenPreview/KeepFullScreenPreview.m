#import "StdPatch/StdPatch.h"

@interface NSView (DPPrivate)
- (CGFloat)fullScreenTitlebarMaxHeight;
@end

extern DPPatch DPKeepFullScreenPreview;

static CGFloat DPFrame_fullScreenTitlebarMaxHeight(NSView *self, SEL _cmd) {
    CGFloat height = DPCallOriginal(DPFrame_fullScreenTitlebarMaxHeight, self);
    return DPKeepFullScreenPreview.on ? MAX(height, 1) : height;
}

static void DPInstallKeepFullScreenPreview(void) {
    DPHook(DPDiaWindowFrame, @selector(fullScreenTitlebarMaxHeight), (IMP)DPFrame_fullScreenTitlebarMaxHeight);
}

static NSString *DPVerifyKeepFullScreenPreview(DPPatch *patch) {
    Class cls = objc_getClass(DPDiaWindowFrame);
    if (cls && !DPIsHooked(cls, @selector(fullScreenTitlebarMaxHeight), (IMP)DPFrame_fullScreenTitlebarMaxHeight))
        return @"full screen titlebar height isn’t hooked";
    if (!patch->on) return nil;
    for (NSWindow *window in NSApp.windows) {
        NSView *frame = window.contentView.superview;
        if (!DPIsKind(window, DPDiaWindow) || !window.isVisible || !DPIsKind(frame, DPDiaWindowFrame)) continue;
        if ([frame respondsToSelector:@selector(fullScreenTitlebarMaxHeight)] && [frame fullScreenTitlebarMaxHeight] < 1)
            return @"full screen preview height is still zero";
    }
    return nil;
}

DP_PATCH(DPKeepFullScreenPreview) {
    .key = @"keepFullScreenPreview",
    .order = 98,
    .title = @"Keep Full Screen Preview",
    .detail = @"Keep Dia’s full screen preview visible in Mission Control. Leave and re-enter full screen after turning it on or off.",
    .symbol = @"rectangle.on.rectangle",
    .tint = @"systemBrownColor",
    .section = @"Window",
    .classes = DPClasses(DPDiaWindowFrame),
    .install = DPInstallKeepFullScreenPreview,
    .verify = DPVerifyKeepFullScreenPreview,
};
