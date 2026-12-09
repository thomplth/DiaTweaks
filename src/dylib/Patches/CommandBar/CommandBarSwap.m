#import "Patches/CommandBar/CommandBarOverlay.h"

static char DPHandingOverKey;

DPCommandBarOverlay *DPTakeHandOver(NSWindow *window) {
    DPCommandBarOverlay *old = DPGet(window, &DPHandingOverKey);
    if (!old) return nil;
    DPSet(window, &DPHandingOverKey, nil);
    if (old.phase != DPOverlayHandingOver || old.host != window) return nil;
    old.phase = DPOverlayLive;
    return old;
}

void DPFinishHandOver(NSWindow *window) {
    DPCommandBarOverlay *old = DPTakeHandOver(window);
    if (old) DPCancelCommandBar(old);
}

void DPHandOver(DPCommandBarOverlay *overlay) {
    NSWindow *window = overlay.host;
    if (!window || overlay.phase != DPOverlayLive) return;
    DPFinishHandOver(window);
    overlay.phase = DPOverlayHandingOver;
    DPStopWatching(overlay);
    if (DPGet(window, &DPOverlayKey) == overlay) DPSet(window, &DPOverlayKey, nil);
    DPSet(window, &DPHandingOverKey, overlay);
    __weak NSWindow *weak = window;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (DPGet(weak, &DPHandingOverKey) == overlay) DPFinishHandOver(weak);
    });
}

static char DPCatchUpKey;

typedef NS_ENUM(NSInteger, DPBar) { DPNoBar, DPNewTabBar, DPAddressBar };

@interface DPCatchUp : NSObject
@property (nonatomic) DPBar want;
@property (nonatomic) NSEvent *additionalPress;
@end

@implementation DPCatchUp
@end

static DPBar DPBarIn(NSWindow *window) {
    DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
    return !overlay ? DPNoBar : overlay.openedTab ? DPNewTabBar : DPAddressBar;
}

NSEvent *DPHandToDia(NSWindow *window, NSEvent *event, BOOL newTab) {
    DPCatchUp *waiting = [DPCatchUp new];
    waiting.want = newTab ? DPNewTabBar : DPAddressBar;
    DPSet(window, &DPCatchUpKey, waiting);
    __weak NSWindow *weak = window;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 800 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (DPGet(weak, &DPCatchUpKey) == waiting) DPDiaCaughtUp(weak);
    });
    return event;
}

BOOL DPWaitForDia(NSWindow *window, NSEvent *event, BOOL newTab) {
    DPCatchUp *waiting = DPGet(window, &DPCatchUpKey);
    if (!waiting) return NO;
    DPBar bar = newTab ? DPNewTabBar : DPAddressBar;
    waiting.want = waiting.want == bar ? DPNoBar : bar;
    waiting.additionalPress = event;
    return YES;
}

void DPClearCatchUp(NSWindow *window) { DPSet(window, &DPCatchUpKey, nil); }

void DPDiaCaughtUp(NSWindow *window) {
    DPCatchUp *waiting = DPGet(window, &DPCatchUpKey);
    if (!waiting) return;
    DPBar want = waiting.want, have = DPBarIn(window);
    NSEvent *press = waiting.additionalPress;
    DPClearCatchUp(window);
    // Replay only if another press arrived while waiting, so a bar Dia never shows cannot loop.
    if (!DPCommandBar.on || !press || want == have) return;
    if (want == DPNoBar) return DPCancelCommandBar(DPGet(window, &DPOverlayKey));
    if (!window.isKeyWindow) return;
    [NSApp postEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:press.modifierFlags timestamp:NSProcessInfo.processInfo.systemUptime
                                  windowNumber:window.windowNumber context:nil characters:press.characters charactersIgnoringModifiers:press.charactersIgnoringModifiers
                                     isARepeat:NO keyCode:press.keyCode] atStart:NO];
}
