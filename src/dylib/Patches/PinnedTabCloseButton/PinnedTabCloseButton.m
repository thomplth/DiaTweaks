#import "Patches/PinnedTabCloseButton/PinnedTabs.h"
#import <mach/mach.h>
#import <malloc/malloc.h>

enum { DPDisplayNever = 0, DPDisplayIfSpace = 1 };

static NSHashTable *DPCleared;
static char DPDisplayModeKey;
static char DPOffsetsKey;

struct DPSwiftFieldRecord { uint32_t flags; int32_t mangledType; int32_t fieldName; };
struct DPSwiftFieldDescriptor { int32_t mangledType, superclass; uint16_t kind, recordSize; uint32_t numFields; };
struct DPSwiftStructDescriptor { uint32_t flags; int32_t parent, name, accessFn, fields; uint32_t numFields, fieldOffsetVectorOffset; };

static BOOL DPSafeRead(uintptr_t address, void *out, size_t size) {
    vm_size_t readSize = 0;
    return address > 0x100000000ULL
        && vm_read_overwrite(mach_task_self(), (vm_address_t)address, (vm_size_t)size, (vm_address_t)out, &readSize) == KERN_SUCCESS
        && readSize == size;
}

static ptrdiff_t DPSwiftFieldOffset(const void *metadata, const char *target) {
    if (!metadata || !target) return -1;
    size_t targetLen = strlen(target);
    char nameBuf[64];
    if (targetLen >= sizeof(nameBuf)) return -1;
    uintptr_t metaAddr = (uintptr_t)metadata, descAddr = 0;
    if (!DPSafeRead(metaAddr + sizeof(uintptr_t), &descAddr, sizeof(descAddr))) return -1;
    struct DPSwiftStructDescriptor desc;
    if (!DPSafeRead(descAddr, &desc, sizeof(desc))) return -1;
    if (!desc.fields || !desc.fieldOffsetVectorOffset || !desc.numFields) return -1;
    uintptr_t fdAddr = descAddr + offsetof(struct DPSwiftStructDescriptor, fields) + (uintptr_t)(intptr_t)desc.fields;
    struct DPSwiftFieldDescriptor fd;
    if (!DPSafeRead(fdAddr, &fd, sizeof(fd)) || fd.recordSize < sizeof(struct DPSwiftFieldRecord)) return -1;
    uint32_t limit = MIN(fd.numFields, MIN(desc.numFields, 512U));
    for (uint32_t i = 0; i < limit; i++) {
        uintptr_t recAddr = fdAddr + sizeof(fd) + (size_t)i * fd.recordSize;
        struct DPSwiftFieldRecord rec;
        if (!DPSafeRead(recAddr, &rec, sizeof(rec))) return -1;
        if (!rec.fieldName) continue;
        uintptr_t nameAddr = recAddr + offsetof(struct DPSwiftFieldRecord, fieldName) + (uintptr_t)(intptr_t)rec.fieldName;
        if (!DPSafeRead(nameAddr, nameBuf, targetLen + 1)) continue;
        if (memcmp(nameBuf, target, targetLen + 1) == 0) {
            uint32_t offset = 0;
            uintptr_t offAddr = metaAddr + (uintptr_t)desc.fieldOffsetVectorOffset * sizeof(uintptr_t) + (uintptr_t)i * sizeof(uint32_t);
            return DPSafeRead(offAddr, &offset, sizeof(offset)) ? (ptrdiff_t)offset : -1;
        }
    }
    return -1;
}

static id DPContentStateSubject(NSView *content) {
    id vm = DPSwiftValue(content, @"viewModel");
    id subject = DPSwiftValue(vm, @"stateSubject");
    if (!subject) {
        void **vmSlot = DPIvar(content, "viewModel");
        id rawVM = vmSlot && *vmSlot ? (__bridge id)*vmSlot : nil;
        void **subSlot = rawVM ? DPIvar(rawVM, "stateSubject") : NULL;
        if (subSlot && *subSlot) subject = (__bridge id)*subSlot;
    }
    return subject;
}

static BOOL DPCloseStatePointers(NSView *content, BOOL **hovered, BOOL **selected, uint8_t **mode) {
    __attribute__((objc_precise_lifetime)) id subject = DPContentStateSubject(content);
    if (!subject) return NO;
    BOOL *h = DPIvar(subject, "isTabHovered"), *s = DPIvar(subject, "isTabSelected");
    uint8_t *m = DPIvar(subject, "closeButtonDisplayMode");
    if (h && s && m) { *hovered = h; *selected = s; *mode = m; return YES; }
    uint8_t *cur = DPIvar(subject, "currentValue");
    if (!cur) return NO;
    Class subjectCls = object_getClass(subject);
    if (!subjectCls) return NO;
    NSArray<NSNumber *> *offsets = DPGet((id)subjectCls, &DPOffsetsKey);
    ptrdiff_t hovOff = -1, selOff = -1, modeOff = -1;
    if (offsets) {
        hovOff = [offsets[0] integerValue];
        selOff = [offsets[1] integerValue];
        modeOff = [offsets[2] integerValue];
    } else {
        uintptr_t clsAddr = (uintptr_t)(__bridge const void *)subjectCls;
        size_t allocSize = malloc_size((__bridge const void *)subjectCls);
        size_t wordLimit = allocSize ? MIN((size_t)28, MAX((size_t)8, allocSize / sizeof(uintptr_t))) : 28;
        for (size_t i = 8; i < wordLimit; i++) {
            uintptr_t w = 0;
            if (!DPSafeRead(clsAddr + i * sizeof(uintptr_t), &w, sizeof(w))) break;
            if (w <= 0x100000000ULL || (w & 7) != 0) continue;
            uint64_t kind = 0;
            if (!DPSafeRead(w, &kind, sizeof(kind)) || kind != 0x200) continue;
            const void *meta = (const void *)w;
            ptrdiff_t mo = DPSwiftFieldOffset(meta, "closeButtonDisplayMode");
            if (mo < 0) continue;
            ptrdiff_t ho = DPSwiftFieldOffset(meta, "isTabHovered");
            ptrdiff_t so = DPSwiftFieldOffset(meta, "isTabSelected");
            if (ho < 0 || so < 0) continue;
            hovOff = ho;
            selOff = so;
            modeOff = mo;
            break;
        }
        DPSet((id)subjectCls, &DPOffsetsKey, @[@(hovOff), @(selOff), @(modeOff)]);
    }
    if (hovOff < 0 || selOff < 0 || modeOff < 0) return NO;
    uintptr_t subAddr = (uintptr_t)(__bridge const void *)subject, curAddr = (uintptr_t)cur;
    size_t instSize = class_getInstanceSize(subjectCls);
    if (curAddr < subAddr || curAddr - subAddr >= instSize) return NO;
    size_t curBase = (size_t)(curAddr - subAddr);
    size_t maxOff = (size_t)MAX(hovOff, MAX(selOff, modeOff));
    if (maxOff >= instSize || curBase + maxOff >= instSize) return NO;
    *hovered = (BOOL *)(cur + hovOff);
    *selected = (BOOL *)(cur + selOff);
    *mode = cur + modeOff;
    return YES;
}

static void DPSyncContentCloseDisplay(NSView *content) {
    BOOL *hovered = NULL, *selected = NULL;
    uint8_t *mode = NULL;
    if (!DPCloseStatePointers(content, &hovered, &selected, &mode)) return;
    BOOL overridden = [DPGet(content, &DPDisplayModeKey) boolValue];
    if (!overridden && (!DPPinnedTabCloseButton.on || !*hovered || *selected)) return;
    NSView *tab = DPEnclosingTab(content);
    __attribute__((objc_precise_lifetime)) id controller = tab ? DPViewModelDelegate(tab) : nil;
    if (!controller || DPIvar(controller, "suppressesCloseButton")) return;
    __attribute__((objc_precise_lifetime)) id attributes = DPAttributes(content);
    BOOL *pinned = DPPinnedIvar(attributes);
    BOOL wantHoverClose = DPPinnedTabCloseButton.on && pinned && *pinned && *hovered && !*selected;
    if (wantHoverClose) {
        if (*mode == DPDisplayNever) {
            *mode = DPDisplayIfSpace;
            DPSet(content, &DPDisplayModeKey, @YES);
        }
    } else if (overridden) {
        if (*mode == DPDisplayIfSpace) *mode = DPDisplayNever;
        DPSet(content, &DPDisplayModeKey, nil);
    }
}

static void DPCloseContent_layout(NSView *self, SEL _cmd) {
    DPSyncContentCloseDisplay(self);
    DPCallOriginal(DPCloseContent_layout, self);
}

static void DPAllowClose(NSView *tab) {
    __attribute__((objc_precise_lifetime)) id controller = DPViewModelDelegate(tab);
    BOOL *suppress = DPIvar(controller, "suppressesCloseButton");
    if (!suppress || !*suppress) return;
    *suppress = NO;
    [DPCleared addObject:controller];
}

static void DPSyncHoverTracker(id tracker) {
    __autoreleasing id *slot = (__autoreleasing id *)DPIvar(tracker, "view");
    NSView *tab = slot ? DPEnclosingTab(objc_loadWeak(slot)) : nil;
    if (!tab) return;
    Class cls = objc_getClass(DPDiaTabContentView);
    if (!cls) return;
    DPFindView(tab, ^BOOL(NSView *content) {
        if ([content isKindOfClass:cls] && (DPPinnedTabCloseButton.on || DPGet(content, &DPDisplayModeKey))) {
            BOOL *h = NULL, *s = NULL;
            uint8_t *m = NULL;
            BOOL hadKey = [DPGet(content, &DPDisplayModeKey) boolValue];
            uint8_t before = DPCloseStatePointers(content, &h, &s, &m) ? *m : 255;
            DPSyncContentCloseDisplay(content);
            BOOL hasKey = [DPGet(content, &DPDisplayModeKey) boolValue];
            if ((m && *m != before) || hadKey != hasKey) content.needsLayout = YES;
        }
        return NO;
    });
}

static void DPTracker_mouseEntered(id self, SEL _cmd, NSEvent *event) {
    if (DPPinnedTabCloseButton.on) {
        __autoreleasing id *view = (__autoreleasing id *)DPIvar(self, "view");
        if (view) DPAllowClose(DPEnclosingTab(objc_loadWeak(view)));
    }
    DPCallOriginal(DPTracker_mouseEntered, self, event);
    if (DPPinnedTabCloseButton.on) DPSyncHoverTracker(self);
}

static void DPTracker_mouseExited(id self, SEL _cmd, NSEvent *event) {
    DPCallOriginal(DPTracker_mouseExited, self, event);
    DPSyncHoverTracker(self);
}

static void DPTab_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPTab_layout, self);
    if (DPPinnedTabCloseButton.on) DPAllowClose(self);
}

static void DPCollectViewsIn(NSView *view, Class cls, NSMutableArray<NSView *> *out, NSHashTable *seen) {
    if ([view isKindOfClass:cls] && ![seen containsObject:view]) {
        [seen addObject:view];
        [out addObject:view];
    }
    for (NSView *sub in view.subviews) DPCollectViewsIn(sub, cls, out, seen);
}

static NSArray<NSView *> *DPAllWindowViews(const char *className) {
    NSMutableArray<NSView *> *out = [DPFindViews(className) mutableCopy];
    Class cls = objc_getClass(className);
    if (!cls) return out;
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    for (NSView *v in out) [seen addObject:v];
    for (NSWindow *window in NSApp.windows) DPCollectViewsIn(window.contentView, cls, out, seen);
    return out;
}

static void DPApplyPinnedTabCloseButton(DPPatch *patch) {
    DPRelayoutTabContents();
    DPSyncFolderButtons();
    if (patch->on) {
        for (NSView *tab in DPAllWindowViews(DPDiaTabView)) DPAllowClose(tab);
        return;
    }
    for (NSView *content in DPAllWindowViews(DPDiaTabContentView)) {
        if ([DPGet(content, &DPDisplayModeKey) boolValue]) {
            DPSyncContentCloseDisplay(content);
            content.needsLayout = YES;
        }
    }
    if (!DPCleared.count) return;
    NSMutableSet *unpinned = [NSMutableSet set];
    for (NSView *content in DPAllWindowViews(DPDiaTabContentView)) {
        __attribute__((objc_precise_lifetime)) id attributes = DPAttributes(content);
        BOOL *pinned = DPPinnedIvar(attributes);
        id controller = pinned && !*pinned ? DPViewModelDelegate(DPEnclosingTab(content)) : nil;
        if (controller) [unpinned addObject:controller];
    }
    for (id controller in DPCleared.allObjects) {
        BOOL *suppress = [unpinned containsObject:controller] ? NULL : DPIvar(controller, "suppressesCloseButton");
        if (suppress) *suppress = YES;
    }
    [DPCleared removeAllObjects];
}

static NSString *DPVerifyPinnedTabCloseButton(DPPatch *patch) {
    NSString *folderError = DPVerifyFolderButtons(patch->on);
    if (folderError) return folderError;
    for (NSView *tab in DPFindViews(DPDiaTabView)) {
        __attribute__((objc_precise_lifetime)) id controller = DPViewModelDelegate(tab);
        if (!controller || tab.needsLayout) continue;
        BOOL *suppress = DPIvar(controller, "suppressesCloseButton");
        if (suppress) {
            if (patch->on && *suppress) return @"pinned tab hides its close button";
        } else if (!DPIvar(controller, "requestedCloseButtonStyle")) {
            // Dia 1.59+ replaced suppressesCloseButton with TabContentViewModel.State.closeButtonDisplayMode.
            return @"tab has no close button setting";
        }
    }
    for (NSView *content in DPFindViews(DPDiaTabContentView)) {
        if (content.needsLayout) continue;
        NSView *tab = DPEnclosingTab(content);
        __attribute__((objc_precise_lifetime)) id controller = tab ? DPViewModelDelegate(tab) : nil;
        if (!controller || DPIvar(controller, "suppressesCloseButton")) continue;
        BOOL *hovered = NULL, *selected = NULL;
        uint8_t *mode = NULL;
        if (!DPCloseStatePointers(content, &hovered, &selected, &mode)) {
            if (DPContentStateSubject(content)) return @"tab content has no close button display mode";
            continue;
        }
        __attribute__((objc_precise_lifetime)) id attributes = DPAttributes(content);
        BOOL *pinned = DPPinnedIvar(attributes);
        if (patch->on && pinned && *pinned && *hovered && !*selected && *mode == DPDisplayNever)
            return @"hovered pinned tab hides its close button";
        if (!patch->on && [DPGet(content, &DPDisplayModeKey) boolValue])
            return @"pinned tab keeps its hover close button override";
    }
    return nil;
}

static void DPInstallPinnedTabCloseButton(void) {
    DPCleared = [NSHashTable weakObjectsHashTable];
    DPHook(DPDiaHoverTracker, @selector(mouseEntered:), (IMP)DPTracker_mouseEntered);
    DPHook(DPDiaHoverTracker, @selector(mouseExited:), (IMP)DPTracker_mouseExited);
    DPHook(DPDiaTabView, @selector(layout), (IMP)DPTab_layout);
    DPHook(DPDiaTabContentView, @selector(layout), (IMP)DPCloseContent_layout);
    DPInstallFolderButtons();
}

DP_PATCH(DPPinnedTabCloseButton) {
    .key = @"pinnedTabCloseButton",
    .order = 83,
    .section = @"Sidebar & Tab Bar",
    .group = @"pinnedTabs",
    .title = @"Close Button on Pinned Tabs",
    .detail = @"Show the close button when you point at a pinned tab outside a folder, as Dia does for tabs in a pinned folder, and on a pinned folder, where it deletes the folder as Close does for other groups.",
    .symbol = @"xmark.circle.fill",
    .tint = @"systemTealColor",
    .classes = DPClasses(DPDiaTabView, DPDiaTabContentView, DPDiaHoverTracker),
    .install = DPInstallPinnedTabCloseButton,
    .apply = DPApplyPinnedTabCloseButton,
    .verify = DPVerifyPinnedTabCloseButton,
};
