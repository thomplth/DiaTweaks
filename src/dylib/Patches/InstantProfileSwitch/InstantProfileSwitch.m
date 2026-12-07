#import "StdPatch/CodeCache.h"
#import <mach/mach.h>
#import <mach/mach_vm.h>
#import <libkern/OSCacheControl.h>

extern DPPatch DPInstantProfileSwitch;
extern DPPatch DPProfileShortcuts;

static CFTimeInterval DPInstantUntil;

// TabSidebar schedules a post-switch cleanup that calls finishSettling then pruneUnusedPages (immediately after ret).
// Nopping that single BL keeps visited profile sidebars warm in PagingViewportView.loadedPages so switching back
// doesn't destroy and rebuild NSCollectionView + Combine subscriptions from scratch; deleted profiles still unload
// through the separate pageIDs diff path.
static const uint32_t DPPruneCall = 0x94000008;  // bl +0x20
static const uint32_t DPPruneNop  = 0xD503201F;  // nop
static const NSUInteger DPPruneCallIndex = 5;
static const NSUInteger DPPruneWindowWords = 14;
static uint32_t *DPPruneSite;

static BOOL DPMatchesPruneAt(const uint32_t *code) {
    return code[0] == 0x52802028                          // mov w8, #0x101
        && (code[1] & 0xFFFFFC1F) == 0x6A08001F           // tst wN, w8
        && code[2] == 0x54000081                          // b.ne +0x10
        && (code[3] & 0xFFE0FFFF) == 0xAA0003F4           // mov x20, xM
        && (code[4] & 0xFC000000) == 0x94000000           // bl finishSettling
        && (code[5] == DPPruneCall || code[5] == DPPruneNop)
        && code[12] == 0xD65F03C0;                        // ret
}

static uint32_t *DPFindPruneSite(void) {
    const struct mach_header_64 *header = DPMainExecutableHeader();
    if (!header) return NULL;
    unsigned long size = 0;
    const uint32_t *text = (const uint32_t *)getsectiondata(header, "__TEXT", "__text", &size);
    if (!text) return NULL;
    NSUInteger words = size / 4;
    if (words < DPPruneWindowWords) return NULL;
    NSString *uuid = DPMainExecutableUUID(header);
    NSArray<NSNumber *> *cached = DPCachedCodeOffsets(@"instantProfileSwitchPrune", uuid);
    if (cached.count == 1) {
        NSUInteger off = cached[0].unsignedIntegerValue;
        if (off + DPPruneWindowWords <= words && DPMatchesPruneAt(text + off))
            return (uint32_t *)(text + off + DPPruneCallIndex);
    }
    NSUInteger limit = words - DPPruneWindowWords + 1, matches = 0;
    uint32_t *found = NULL;
    for (NSUInteger i = 0; i < limit; i++) {
        if (text[i] == 0x52802028 && DPMatchesPruneAt(text + i)) {
            matches++;
            found = (uint32_t *)(text + i + DPPruneCallIndex);
        }
    }
    if (matches != 1) return NULL;
    DPSaveCodeOffsets(@"instantProfileSwitchPrune", uuid, @[@((NSUInteger)(found - text) - DPPruneCallIndex)]);
    return found;
}

static void DPApplyKeepWarmPages(BOOL keep) {
    if (!DPPruneSite) return;
    uint32_t want = keep ? DPPruneNop : DPPruneCall;
    uint32_t expected = keep ? DPPruneCall : DPPruneNop;
    if (*DPPruneSite == want || *DPPruneSite != expected) return;
    mach_vm_address_t mask = (mach_vm_address_t)vm_page_size - 1;
    mach_vm_address_t start = (mach_vm_address_t)DPPruneSite & ~mask;
    mach_vm_size_t len = (((mach_vm_address_t)(DPPruneSite + 1) + mask) & ~mask) - start;
    if (mach_vm_protect(mach_task_self(), start, len, FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) != KERN_SUCCESS) return;
    *DPPruneSite = want;
    sys_icache_invalidate(DPPruneSite, sizeof *DPPruneSite);
    if (mach_vm_protect(mach_task_self(), start, len, FALSE, VM_PROT_READ | VM_PROT_EXECUTE) != KERN_SUCCESS) {
        *DPPruneSite = expected;
        sys_icache_invalidate(DPPruneSite, sizeof *DPPruneSite);
    }
}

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
    if (patch->on && !DPPruneSite) DPPruneSite = DPFindPruneSite();
    DPApplyKeepWarmPages(patch->on);
}

static void DPInstallInstantProfileSwitch(void) {
    DPHookClass(NSWorkspace.class, @selector(accessibilityDisplayShouldReduceMotion), (IMP)DPWorkspace_reduceMotion);
    DPHookClass(NSApplication.class, @selector(sendEvent:), (IMP)DPInstant_sendEvent);
    if (DPInstantProfileSwitch.on) {
        DPPruneSite = DPFindPruneSite();
        DPApplyKeepWarmPages(YES);
    }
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
