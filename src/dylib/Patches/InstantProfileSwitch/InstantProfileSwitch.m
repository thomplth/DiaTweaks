#import "StdPatch/StdPatch.h"

extern DPPatch DPInstantProfileSwitch;
extern DPPatch DPProfileShortcuts;

static CFTimeInterval DPInstantUntil;

static BOOL DPIsDigit(NSString *text) {
    return text.length == 1 && [text characterAtIndex:0] >= '1' && [text characterAtIndex:0] <= '9';
}

static BOOL DPIsProfileDigitItem(NSMenuItem *item, NSString *digit, NSEventModifierFlags mods) {
    return !item.separatorItem && [item.keyEquivalent isEqualToString:digit] && item.keyEquivalentModifierMask == mods
        && ![item.title hasPrefix:@"Go to Sidebar Item"];
}

// AZERTY requires ⇧ for digits; Arabic/Thai fall back to event.characters.
static NSString *DPDigitForModifiers(NSEvent *event, NSEventModifierFlags expected) {
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagShift);
    BOOL shifted = mods == (expected | NSEventModifierFlagShift) && !(event.modifierFlags & NSEventModifierFlagNumericPad);
    if (mods != expected && !shifted) return nil;
    NSString *typed = event.charactersIgnoringModifiers;
    if (!shifted && !DPIsDigit(typed)) typed = event.characters;
    return DPIsDigit(typed) ? typed : nil;
}

static NSMenuItem *DPFindProfileInMenu(NSMenu *menu, NSString *digit, NSEventModifierFlags mods) {
    for (NSMenuItem *item in menu.itemArray) {
        if (DPIsProfileDigitItem(item, digit, mods)) return item;
        if (item.submenu && item.submenu != NSApp.servicesMenu) {
            NSMenuItem *found = DPFindProfileInMenu(item.submenu, digit, mods);
            if (found) return found;
        }
    }
    return nil;
}

static NSMenu *DPWindowMenu(void) {
    NSMenu *windowMenu = NSApp.windowsMenu;
    if (windowMenu) return windowMenu;
    return [NSApp.mainMenu itemWithTitle:@"Window"].submenu;
}

static NSMenuItem *DPProfileItemForDigit(NSString *digit, NSEventModifierFlags mods) {
    NSMenu *windowMenu = DPWindowMenu();
    NSMenuItem *item = windowMenu ? DPFindProfileInMenu(windowMenu, digit, mods) : nil;
    if (!item && windowMenu) {
        [windowMenu update];
        item = DPFindProfileInMenu(windowMenu, digit, mods);
    }
    if (!item && NSApp.mainMenu) item = DPFindProfileInMenu(NSApp.mainMenu, digit, mods);
    return item;
}

static BOOL DPWorkspace_reduceMotion(NSWorkspace *self, SEL _cmd) {
    if (DPInstantProfileSwitch.on && DPInstantUntil > 0 && CACurrentMediaTime() < DPInstantUntil) return YES;
    return DPCallOriginal(DPWorkspace_reduceMotion, self);
}

static void DPInstant_sendEvent(NSApplication *self, SEL _cmd, NSEvent *event) {
    if (DPInstantProfileSwitch.on && event.type == NSEventTypeLeftMouseDown && DPInstantUntil > 0) DPInstantUntil = 0;
    if (!DPInstantProfileSwitch.on || event.type != NSEventTypeKeyDown || DPShortcutRecording() || NSApp.modalWindow)
        return DPCallOriginal(DPInstant_sendEvent, self, event);
    NSEventModifierFlags expected = DPProfileShortcuts.on ? NSEventModifierFlagCommand : NSEventModifierFlagControl;
    NSString *digit = DPDigitForModifiers(event, expected);
    if (!digit) return DPCallOriginal(DPInstant_sendEvent, self, event);
    NSMenuItem *item = DPProfileItemForDigit(digit, expected);
    if (!item) return DPCallOriginal(DPInstant_sendEvent, self, event);
    if (event.isARepeat) return;
    // Update only the profile submenu so AppKit doesn't populate Services/Tabs or flash/throttle the menu bar.
    NSMenu *submenu = item.menu;
    [submenu update];
    item = DPFindProfileInMenu(submenu, digit, expected);
    if (!item.enabled || item.hiddenOrHasHiddenAncestor || !item.action)
        return DPCallOriginal(DPInstant_sendEvent, self, event);
    DPInstantUntil = CACurrentMediaTime() + 1.0;
    if (![self sendAction:item.action to:item.target from:item]) {
        DPInstantUntil = 0;
        DPCallOriginal(DPInstant_sendEvent, self, event);
    }
}

static void DPApplyInstantProfileSwitch(DPPatch *patch) {
    if (!patch->on) DPInstantUntil = 0;
}

static void DPInstallInstantProfileSwitch(void) {
    DPHookClass(NSWorkspace.class, @selector(accessibilityDisplayShouldReduceMotion), (IMP)DPWorkspace_reduceMotion);
    DPHookClass(NSApplication.class, @selector(sendEvent:), (IMP)DPInstant_sendEvent);
}

static NSString *DPVerifyInstantProfileSwitch(DPPatch *patch) {
    if (!DPIsHooked(NSWorkspace.class, @selector(accessibilityDisplayShouldReduceMotion), (IMP)DPWorkspace_reduceMotion))
        return @"NSWorkspace reduce-motion hook is missing";
    if (!DPIsHooked(NSApplication.class, @selector(sendEvent:), (IMP)DPInstant_sendEvent))
        return @"NSApplication sendEvent hook is missing";
    return nil;
}

DP_PATCH(DPInstantProfileSwitch) {
    .key = @"instantProfileSwitch",
    .order = 86,
    .installLate = YES,
    .title = @"Switch Profiles Instantly",
    .detail = @"Switch profiles with ⌃1–9 (or ⌘1–9 with Switch Profiles with ⌘1–9) without the sidebar slide animation or menu bar highlight delay, matching Next/Previous Profile.",
    .symbol = @"bolt.fill",
    .tint = @"systemRedColor",
    .section = @"Profiles",
    .page = @"https://github.com/thomplth/DiaTweaks/blob/main/docs/tweaks/Switch-profiles-instantly.md",
    .install = DPInstallInstantProfileSwitch,
    .apply = DPApplyInstantProfileSwitch,
    .verify = DPVerifyInstantProfileSwitch,
};
