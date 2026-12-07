#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import "StdPatch/Hook.m"
#import "StdPatch/Views.m"

static BOOL DPTestRecording;
BOOL DPShortcutRecording(void) { return DPTestRecording; }
DPPatch DPProfileShortcuts;

#import "Patches/InstantProfileSwitch/InstantProfileSwitch.m"

static int passed, failed;
#define CHECK(cond, msg) do { \
    if (cond) { passed++; } \
    else { failed++; fprintf(stderr, "FAIL: %s (line %d)\n", msg, __LINE__); } \
} while (0)

@interface DPTestProfileTarget : NSObject
@property(copy) NSString *lastTitle;
@property NSUInteger calls;
- (void)switchProfile:(id)sender;
@end

@implementation DPTestProfileTarget
- (void)switchProfile:(id)sender {
    self.calls++;
    self.lastTitle = [sender title];
}
@end

@interface DPTestMenuDelegate : NSObject <NSMenuDelegate>
@property NSUInteger updates;
@end

@implementation DPTestMenuDelegate
- (void)menuNeedsUpdate:(NSMenu *)menu { self.updates++; }
@end

static NSUInteger gForwardedSendEvents;
static void DPTestRecord_sendEvent(NSApplication *self, SEL _cmd, NSEvent *event) {
    gForwardedSendEvents++;
}

static NSEvent *DPKeyEvent(NSString *ch, NSEventModifierFlags mods, BOOL repeat) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:mods
                           timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:0 context:nil
                          characters:ch charactersIgnoringModifiers:ch isARepeat:repeat keyCode:18];
}

int main(void) {
    @autoreleasepool {
        setenv("DIAPATCH_CACHE_CLASS_MISSES", "1", 1);
        [NSApplication sharedApplication];

        // 1. DPClassNamed caches misses for nonexistent dotted Swift names without rescanning.
        CHECK(DPClassNamed("NSView") == NSView.class, "DPClassNamed resolves existing class");
        CHECK(DPClassNamed("PaneControls.NonExistentViewForPerfTest") == Nil, "DPClassNamed returns Nil for missing class");
        CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
        for (int i = 0; i < 50000; i++) {
            if (DPClassNamed("PaneControls.NonExistentViewForPerfTest") != Nil) failed++;
        }
        double missMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0;
        CHECK(missMs < 50.0, "50k missing dotted class lookups stay fast via negative cache");

        // Record original sendEvent calls below DPInstant_sendEvent.
        Method m = class_getInstanceMethod(NSApplication.class, @selector(sendEvent:));
        method_setImplementation(m, (IMP)DPTestRecord_sendEvent);

        DPInstallInstantProfileSwitch();
        CHECK(DPVerifyInstantProfileSwitch(&DPInstantProfileSwitch) == nil, "verify passes after install");

        DPTestProfileTarget *target = [DPTestProfileTarget new];
        DPTestMenuDelegate *tabsDelegate = [DPTestMenuDelegate new];
        DPTestMenuDelegate *profileDelegate = [DPTestMenuDelegate new];

        NSMenu *mainMenu = [[NSMenu alloc] initWithTitle:@"Main"];
        NSMenuItem *tabsTop = [[NSMenuItem alloc] initWithTitle:@"Tabs" action:nil keyEquivalent:@""];
        NSMenu *tabsMenu = [[NSMenu alloc] initWithTitle:@"Tabs"];
        tabsMenu.delegate = tabsDelegate;
        NSMenuItem *sidebar1 = [[NSMenuItem alloc] initWithTitle:@"Go to Sidebar Item 1" action:@selector(switchProfile:) keyEquivalent:@"1"];
        sidebar1.keyEquivalentModifierMask = NSEventModifierFlagCommand;
        sidebar1.target = target;
        [tabsMenu addItem:sidebar1];
        tabsTop.submenu = tabsMenu;
        [mainMenu addItem:tabsTop];

        NSMenuItem *winTop = [[NSMenuItem alloc] initWithTitle:@"Window" action:nil keyEquivalent:@""];
        NSMenu *winMenu = [[NSMenu alloc] initWithTitle:@"Window"];
        NSMenuItem *profParent = [[NSMenuItem alloc] initWithTitle:@"Develop" action:nil keyEquivalent:@""];
        NSMenu *profMenu = [[NSMenu alloc] initWithTitle:@"Develop"];
        profMenu.delegate = profileDelegate;
        profMenu.autoenablesItems = NO;

        NSMenuItem *p1 = [[NSMenuItem alloc] initWithTitle:@"Leisure" action:@selector(switchProfile:) keyEquivalent:@"1"];
        p1.keyEquivalentModifierMask = NSEventModifierFlagControl;
        p1.target = target;
        p1.enabled = YES;
        NSMenuItem *p2 = [[NSMenuItem alloc] initWithTitle:@"Develop" action:@selector(switchProfile:) keyEquivalent:@"2"];
        p2.keyEquivalentModifierMask = NSEventModifierFlagControl;
        p2.target = target;
        p2.enabled = YES;
        NSMenuItem *p3 = [[NSMenuItem alloc] initWithTitle:@"Disabled" action:@selector(switchProfile:) keyEquivalent:@"3"];
        p3.keyEquivalentModifierMask = NSEventModifierFlagControl;
        p3.target = target;
        p3.enabled = NO;

        [profMenu addItem:p1];
        [profMenu addItem:p2];
        [profMenu addItem:p3];
        profParent.submenu = profMenu;
        [winMenu addItem:profParent];
        winTop.submenu = winMenu;
        [mainMenu addItem:winTop];
        NSApp.mainMenu = mainMenu;
        NSApp.windowsMenu = winMenu;

        // 2. When off, Ctrl-1 forwards to original sendEvent and does not arm reduce-motion.
        DPInstantProfileSwitch.on = NO;
        gForwardedSendEvents = 0;
        [NSApp sendEvent:DPKeyEvent(@"1", NSEventModifierFlagControl, NO)];
        CHECK(gForwardedSendEvents == 1, "off: Ctrl-1 forwards to original sendEvent");
        CHECK(target.calls == 0, "off: direct action not invoked by tweak");

        // 3. When on, Ctrl-1 dispatches directly, skips Tabs menu, and arms reduce-motion.
        DPInstantProfileSwitch.on = YES;
        gForwardedSendEvents = 0;
        [NSApp sendEvent:DPKeyEvent(@"1", NSEventModifierFlagControl, NO)];
        CHECK(gForwardedSendEvents == 0, "on: Ctrl-1 swallowed instead of hitting NSMenu");
        CHECK(target.calls == 1 && [target.lastTitle isEqualToString:@"Leisure"], "on: Ctrl-1 invokes profile 1");
        CHECK(tabsDelegate.updates == 0, "on: Tabs menu is never populated");
        CHECK(NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion == YES, "on: reduce-motion armed during switch");

        // Key repeat is swallowed without re-firing.
        [NSApp sendEvent:DPKeyEvent(@"1", NSEventModifierFlagControl, YES)];
        CHECK(target.calls == 1 && gForwardedSendEvents == 0, "on: repeat Ctrl-1 swallowed without extra switch");

        // Mouse down clears armed reduce-motion.
        NSEvent *click = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSZeroPoint modifierFlags:0
                                           timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:0 context:nil
                                         eventNumber:0 clickCount:1 pressure:1];
        [NSApp sendEvent:click];
        CHECK(DPInstantUntil == 0, "mouse click clears armed reduce-motion window");

        // Disabled item and missing digit forward to original sendEvent.
        gForwardedSendEvents = 0;
        [NSApp sendEvent:DPKeyEvent(@"3", NSEventModifierFlagControl, NO)];
        CHECK(gForwardedSendEvents == 1 && target.calls == 1, "disabled profile item forwards");
        [NSApp sendEvent:DPKeyEvent(@"9", NSEventModifierFlagControl, NO)];
        CHECK(gForwardedSendEvents == 2 && target.calls == 1, "unmatched digit forwards");

        // 4. With ProfileShortcuts on, Cmd-1 dispatches directly and Ctrl-1 (sidebar) forwards.
        DPProfileShortcuts.on = YES;
        p1.keyEquivalentModifierMask = NSEventModifierFlagCommand;
        sidebar1.keyEquivalentModifierMask = NSEventModifierFlagControl;
        gForwardedSendEvents = 0;
        [NSApp sendEvent:DPKeyEvent(@"1", NSEventModifierFlagControl, NO)];
        CHECK(gForwardedSendEvents == 1 && target.calls == 1, "ProfileShortcuts on: Ctrl-1 forwards to sidebar item");
        [NSApp sendEvent:DPKeyEvent(@"1", NSEventModifierFlagCommand, NO)];
        CHECK(gForwardedSendEvents == 1 && target.calls == 2 && [target.lastTitle isEqualToString:@"Leisure"], "ProfileShortcuts on: Cmd-1 dispatches directly");
        CHECK(NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion == YES, "ProfileShortcuts on: reduce-motion armed");

        // Turning off clears armed reduce-motion.
        DPInstantProfileSwitch.on = NO;
        DPApplyInstantProfileSwitch(&DPInstantProfileSwitch);
        CHECK(DPInstantUntil == 0, "turning off clears reduce-motion window");

        printf("instant-profile-switch: %d passed, %d failed (50k negative lookups: %.2f ms)\n", passed, failed, missMs);
        return failed ? 1 : 0;
    }
}
