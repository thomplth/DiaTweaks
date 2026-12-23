#import "StdPatch/Hide.h"
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <objc/message.h>
#import <os/log.h>
#import <pthread.h>
#import <stdatomic.h>

// Swift registers "Module.Class" as "_TtC<len>Module<len>Class", so a dotted lookup name never equals the class's own name.
static BOOL DPSameClassName(const char *actual, const char *name) {
    if (!strcmp(actual, name)) return YES;
    if (strncmp(actual, "_TtC", 4)) return NO;
    actual += 4;
    for (int part = 0; part < 2; part++) {
        if (*actual < '1' || *actual > '9') return NO;
        size_t length = 0;
        while (*actual >= '0' && *actual <= '9' && length <= 256) length = length * 10 + (size_t)(*actual++ - '0');
        if (length > 256) return NO;
        for (; length; length--, actual++, name++)
            if (!*actual || *actual != *name) return NO;
        if (part == 0 ? *name++ != '.' : *name) return NO;
    }
    return !*actual;
}

// A class that isn't there is remembered too: looking a missing Swift name up walks Swift's metadata, slow enough to
// stall layout when a rule names a class only another Dia version has. A library loaded later can bring the class,
// so every image load makes the remembered misses check again.
typedef struct {
    const char *name;
    _Atomic(uint32_t) images;
} DPMissingClass;

static _Atomic(uint32_t) DPImagesLoaded;

static void DPImageLoaded(const struct mach_header *header, intptr_t slide) {
    atomic_fetch_add_explicit(&DPImagesLoaded, 1, memory_order_relaxed);
}

static Class DPLookUpClass(const char *name, uint32_t hash) {
    enum { DPMissingSlots = 512 };
    static _Atomic(DPMissingClass *) missing[DPMissingSlots];
    static dispatch_once_t once;
    dispatch_once(&once, ^{ _dyld_register_func_for_add_image(DPImageLoaded); });
    uint32_t images = atomic_load_explicit(&DPImagesLoaded, memory_order_relaxed);
    _Atomic(DPMissingClass *) *slot = NULL;
    DPMissingClass *entry = NULL;
    for (uint32_t probe = 0; probe < DPMissingSlots; probe++) {
        _Atomic(DPMissingClass *) *candidate = &missing[(hash + probe) % DPMissingSlots];
        DPMissingClass *found = atomic_load_explicit(candidate, memory_order_acquire);
        if (found && strcmp(found->name, name)) continue;
        slot = candidate;
        entry = found;
        break;
    }
    if (entry && atomic_load_explicit(&entry->images, memory_order_relaxed) == images) return Nil;
    Class cls = objc_getClass(name);
    if (cls) return cls;
    if (entry) {
        atomic_store_explicit(&entry->images, images, memory_order_relaxed);
    } else if (slot) {
        DPMissingClass *made = malloc(sizeof *made);
        made->name = strdup(name);
        atomic_init(&made->images, images);
        DPMissingClass *empty = NULL;
        if (!atomic_compare_exchange_strong_explicit(slot, &empty, made, memory_order_release, memory_order_relaxed)) {
            free((void *)made->name);
            free(made);
        }
    }
    return Nil;
}

// Hot hooks look Dia's classes up by name on every call; the slot is only a hint, checked against the class's own name.
// Missing dotted Swift names fall into libswiftCore's full binary metadata scan on every objc_getClass call, so cache
// misses in Dia (invalidated whenever dyld loads another image).
Class DPClassNamed(const char *name) {
    if (!name) return Nil;
    static _Atomic(void *) cache[256];
    uint32_t hash = 2166136261u;
    for (const unsigned char *p = (const unsigned char *)name; *p; p++) hash = (hash ^ *p) * 16777619u;
    _Atomic(void *) *slot = &cache[hash & 255];
    Class cls = (__bridge Class)atomic_load_explicit(slot, memory_order_relaxed);
    if (cls && DPSameClassName(class_getName(cls), name)) return cls;
    cls = DPLookUpClass(name, hash);
    if (cls) atomic_store_explicit(slot, (__bridge void *)cls, memory_order_relaxed);
    return cls;
}

NSView *DPFindView(NSView *root, BOOL (^match)(NSView *)) {
    if (!root || match(root)) return root;
    for (NSView *sub in root.subviews) {
        NSView *found = DPFindView(sub, match);
        if (found) return found;
    }
    return nil;
}

static void DPCollectViews(NSView *view, Class cls, NSMutableArray<NSView *> *views) {
    if ([view isKindOfClass:cls]) [views addObject:view];
    for (NSView *sub in view.subviews) DPCollectViews(sub, cls, views);
}

static NSArray<NSView *> *DPViewsOfClass(const char *className, BOOL hiddenToo) {
    Class cls = className ? DPClassNamed(className) : Nil;
    if (!cls) return @[];
    NSMutableArray<NSView *> *views = [NSMutableArray new];
    for (NSWindow *window in NSApp.windows)
        if (hiddenToo || window.isVisible) DPCollectViews(window.contentView, cls, views);
    return views;
}

NSArray<NSView *> *DPFindViews(const char *className) { return DPViewsOfClass(className, NO); }

NSArray<NSView *> *DPFindAllViews(const char *className) { return DPViewsOfClass(className, YES); }

NSString *DPTabLayout(void) {
    for (NSWindow *window in NSApp.windows)
        if (window.isVisible && DPFindView(window.contentView, ^BOOL(NSView *v) {
                return DPIsKind(v, DPDiaSidebarHeader) || DPIsKind(v, DPDiaSidebarFooter);
            }))
            return @"vertical";
    return @"horizontal";
}

NSView *DPSubview(NSView *parent, const char *className) {
    Class cls = parent && className ? DPClassNamed(className) : Nil;
    if (!cls) return nil;
    for (NSView *sub in parent.subviews) if ([sub isKindOfClass:cls]) return sub;
    return nil;
}

BOOL DPIsKind(id object, const char *className) {
    if (!object || !className) return NO;
    Class cls = DPClassNamed(className);
    return cls && [object isKindOfClass:cls];
}

BOOL DPIsFloatingChat(NSView *popover) {
    Class cls = popover ? DPClassNamed(DPDiaChatHeader) : Nil;
    return cls && DPFindView(popover, ^BOOL(NSView *view) { return [view isKindOfClass:cls]; }) != nil;
}

// Dia 1.58.1+ replaces the Ask button's tooltip with an intro popover, dropping its accessibility label.
BOOL DPIsChatButton(NSView *view) {
    if (DPHasLabel(view, @"Chat with this tab")) return YES;
    if (!DPIsKind(view, DPDiaCapsuleButton)) return NO;
    return ([view isKindOfClass:NSControl.class] && ((NSControl *)view).action == @selector(didClickAskButton:))
        || [view.toolTip isEqualToString:@"Chat with this tab"]
        || DPFindView(view, ^BOOL(NSView *sub) { return DPHasLabel(sub, @"chat fill"); }) != nil;
}

static __unsafe_unretained NSView *DPLabelView;
static NSString *DPLabel;
static BOOL DPLabelRead;

void DPShareLabel(NSView *view) {
    DPLabelView = pthread_main_np() ? view : nil;
    DPLabel = nil;
    DPLabelRead = NO;
}

NSString *DPSharedLabel(NSView *view) {
    if (!view || view != DPLabelView || !pthread_main_np()) return view.accessibilityLabel;
    if (!DPLabelRead) {
        DPLabel = view.accessibilityLabel;
        DPLabelRead = YES;
    }
    return DPLabel;
}

BOOL DPHasLabel(NSView *view, NSString *accessibilityLabel) {
    return [DPSharedLabel(view) isEqualToString:accessibilityLabel];
}

void DPRelayoutViews(NSHashTable<NSView *> *views) {
    for (NSView *view in views.allObjects) {
        view.needsLayout = YES;
        [view layoutSubtreeIfNeeded];
    }
}

static const NSUInteger DPAdjustLimit = 8;

BOOL DPMayAdjust(NSView *view) {
    static NSMapTable<NSView *, NSNumber *> *counts;
    if (!counts) {
        counts = [NSMapTable weakToStrongObjectsMapTable];
        CFRunLoopObserverRef reset = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 0, ^(CFRunLoopObserverRef o, CFRunLoopActivity a) {
            [counts removeAllObjects];
        });
        CFRunLoopAddObserver(CFRunLoopGetMain(), reset, kCFRunLoopCommonModes);
    }
    NSUInteger n = [[counts objectForKey:view] unsignedIntegerValue] + 1;
    [counts setObject:@(n) forKey:view];
    if (n == DPAdjustLimit + 1) {
        os_log(OS_LOG_DEFAULT, "DiaPatches: letting Dia lay out %{public}s for the rest of this turn, which kept undoing a patch", object_getClassName(view));
        // A busy run loop never waits to reset the counts, so retry soon.
        __weak NSView *weak = view;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (weak) [counts removeObjectForKey:weak];
            for (NSView *up = weak; up; up = up.superview) up.needsLayout = YES;
        });
    }
    return n <= DPAdjustLimit;
}

void *DPIvar(id object, const char *name) {
    Ivar ivar = object && name ? class_getInstanceVariable(object_getClass(object), name) : NULL;
    return ivar ? (uint8_t *)(__bridge void *)object + ivar_getOffset(ivar) : NULL;
}

@interface NSObject (DPSwiftValue)
- (id)safeSwiftValueForKey:(NSString *)key;
@end

id DPSwiftValue(id object, NSString *key) {
    if (!object || !key || ![object respondsToSelector:@selector(safeSwiftValueForKey:)]) return nil;
    @try { return [object safeSwiftValueForKey:key]; } @catch (NSException *exception) { return nil; }
}

NSMenu *DPTabContextMenu(NSView *tab) {
    NSPoint point = [tab convertPoint:NSMakePoint(NSMidX(tab.bounds), NSMidY(tab.bounds)) toView:nil];
    NSEvent *click = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:point modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                    windowNumber:tab.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    return [tab menuForEvent:click];
}

id DPTabState(NSView *tab) {
    return DPSwiftValue(DPSwiftValue(DPSwiftValue(tab, @"viewModel"), @"stateSubject"), @"currentValue");
}

// selectionStyle is nil on an unselected pinned tab, "none" on other unselected tabs, above/below beside the selection.
BOOL DPStateSelected(id state) {
    NSString *style = [[DPSwiftValue(state, @"selectionStyle") description] lowercaseString];
    return style && ![style isEqualToString:@"nil"] && ![style containsString:@"none"] && ![style containsString:@"above"] && ![style containsString:@"below"];
}

// Tab views come before pinned tabs, so search each kind in one pass rather than collecting both into arrays.
static NSView *DPFirstTabIn(NSView *root, Class tabClass, BOOL (^match)(NSView *tab)) {
    if (!root || root.hidden) return nil;
    if ([root isKindOfClass:tabClass] && match(root)) return root;
    for (NSView *sub in root.subviews) {
        NSView *found = DPFirstTabIn(sub, tabClass, match);
        if (found) return found;
    }
    return nil;
}

NSView *DPFindTabIn(NSWindow *window, BOOL (^match)(NSView *tab)) {
    if (window && !window.isVisible) return nil;
    Class kinds[2] = {DPClassNamed(DPDiaTabView), DPClassNamed(DPDiaPinnedTab)};
    for (int k = 0; k < 2; k++) {
        Class kind = kinds[k];
        if (!kind) continue;
        if (window) {
            if (!window.contentView.hiddenOrHasHiddenAncestor) {
                NSView *found = DPFirstTabIn(window.contentView, kind, match);
                if (found) return found;
            }
            continue;
        }
        for (NSWindow *each in NSApp.windows) {
            if (!each.isVisible || each.contentView.hiddenOrHasHiddenAncestor) continue;
            NSView *found = DPFirstTabIn(each.contentView, kind, match);
            if (found) return found;
        }
    }
    return nil;
}

NSString *DPPageID(id page) {
    static NSString *const keys[] = {@"identifier", @"id", @"contentID", @"contentId", @"uuid"};
    for (size_t i = 0; i < sizeof keys / sizeof *keys; i++) {
        NSString *value = [DPSwiftValue(page, keys[i]) description];
        if (value.length >= 32 && [value containsString:@"-"]) return value;
    }
    return nil;
}

id DPWeakExistential(void *slot) {
    if (!slot) return nil;
    static void *(*loadStrong)(void *);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ loadStrong = (void *(*)(void *))dlsym(RTLD_DEFAULT, "swift_unknownObjectWeakLoadStrong"); });
    return loadStrong ? (__bridge_transfer id)loadStrong(slot) : *(__unsafe_unretained id *)slot;
}

NSArray<NSString *> *DPCoalescedPageIDs(NSView *tab) {
    void **viewModel = DPIvar(tab, "viewModel");
    id controller = viewModel && *viewModel ? DPWeakExistential(DPIvar((__bridge id)*viewModel, "delegate")) : nil;
    id panes = DPSwiftValue(DPSwiftValue(controller, @"coalescedContentController"), @"paneControllers");
    return [panes isKindOfClass:NSDictionary.class] ? DPUUIDsIn([[panes allKeys] description]) : @[];
}

BOOL DPTabShowsPage(NSView *tab, NSString *pageID) {
    if (!pageID.length) return NO;
    return [[DPTabState(tab) description] containsString:pageID] || [DPCoalescedPageIDs(tab) containsObject:pageID];
}

NSView *DPTabShowing(NSWindow *window, NSString *pageID, BOOL anyWindow) {
    __block NSView *selected = nil;
    NSView *exact = DPFindTabIn(anyWindow ? nil : window, ^BOOL(NSView *tab) {
        if (DPTabShowsPage(tab, pageID)) return YES;
        if (!selected && (!window || tab.window == window) && DPStateSelected(DPTabState(tab))) selected = tab;
        return NO;
    });
    return exact ?: selected;
}

// Superview walks ask on every level, and on Dia before 1.60 the 1.60 name is missing, which objc_getClass looks for slowly each time.
const char *DPPeekHostViewName(void) { return DPClassNamed(DPDiaPeekHostView160) ? DPDiaPeekHostView160 : DPDiaPeekHostView; }

const char *DPPeekViewControllerName(void) { return DPClassNamed(DPDiaPeekViewController160) ? DPDiaPeekViewController160 : DPDiaPeekViewController; }

static char DPPinnedRowKey;

// A page Peek shows has no row of its own, so the tab behind it would stand in for it.
static BOOL DPPageInPeek(id page) {
    if (![page respondsToSelector:@selector(nativeView)]) return NO;
    id native = ((id (*)(id, SEL))objc_msgSend)(page, @selector(nativeView));
    for (NSView *view = [native isKindOfClass:NSView.class] ? native : nil; view; view = view.superview)
        if (DPIsKind(view, DPPeekHostViewName()) || DPIsKind(view, "DPPeekCard")) return YES;
    return NO;
}

// Icon tiles' links already open new tabs; a pinned row's don't, and only its context menu says it is pinned.
// Several hooks ask about the same click and the menu is costly to build, so an answer holds for half a second.
BOOL DPPageInPinnedRow(NSWindow *window, id page) {
    if (DPPageInPeek(page)) return NO;
    NSArray *memo = page ? DPGet(page, &DPPinnedRowKey) : nil;
    CFTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (memo && [memo[2] nonretainedObjectValue] == window && now - [memo[1] doubleValue] < 0.5) return [memo[0] boolValue];
    NSView *tab = DPTabShowing(window, DPPageID(page), YES);
    NSMenuItem *unpin = tab && !DPIsKind(tab, DPDiaPinnedTab) ? [DPTabContextMenu(tab) itemWithTitle:@"Unpin"] : nil;
    BOOL pinned = unpin && !unpin.hidden && unpin.enabled;
    if (page) DPSet(page, &DPPinnedRowKey, @[ @(pinned), @(now), [NSValue valueWithNonretainedObject:window] ]);
    return pinned;
}

BOOL DPIsWebURL(NSURL *url) {
    if (![url isKindOfClass:NSURL.class]) return NO;
    // A schemeless URL such as 127.0.0.1:8765/a has a nil scheme, and messaging nil answers NSOrderedSame.
    NSString *scheme = url.scheme, *host = url.host;
    if (!scheme.length || !host.length) return NO;
    return [scheme caseInsensitiveCompare:@"http"] == NSOrderedSame || [scheme caseInsensitiveCompare:@"https"] == NSOrderedSame;
}

@interface DPStayingAction : NSProxy
@property (nonatomic, strong) id action;
@end

@implementation DPStayingAction
- (NSInteger)navigationDisposition { return DPCurrentTab; }
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector { return [self.action methodSignatureForSelector:selector]; }
- (void)forwardInvocation:(NSInvocation *)invocation { [invocation invokeWithTarget:self.action]; }
- (BOOL)respondsToSelector:(SEL)selector { return selector == @selector(navigationDisposition) || [self.action respondsToSelector:selector]; }
- (BOOL)conformsToProtocol:(Protocol *)protocol { return [self.action conformsToProtocol:protocol]; }
- (BOOL)isKindOfClass:(Class)cls { return [self.action isKindOfClass:cls]; }
@end

id DPActionStayingInTab(id action) {
    DPStayingAction *staying = [DPStayingAction alloc];
    staying.action = action;
    return staying;
}

static inline BOOL DPIsUpperHex(unichar c) {
    return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'F');
}

static inline BOOL DPIsUUIDAt(const unichar *buf, NSUInteger i) {
    if (buf[i + 8] != '-' || buf[i + 13] != '-' || buf[i + 18] != '-' || buf[i + 23] != '-') return NO;
    for (NSUInteger k = 0; k < 36; k++) {
        if (k == 8 || k == 13 || k == 18 || k == 23) continue;
        if (!DPIsUpperHex(buf[i + k])) return NO;
    }
    return YES;
}

NSArray<NSString *> *DPUUIDsIn(NSString *text) {
    NSUInteger len = text.length;
    if (len < 36) return @[];
    unichar stackBuf[256];
    unichar *buf = len <= 256 ? stackBuf : malloc(len * sizeof(unichar));
    if (!buf) return @[];
    [text getCharacters:buf range:NSMakeRange(0, len)];
    NSMutableArray *found = nil;
    for (NSUInteger i = 0; i + 36 <= len; ) {
        if (DPIsUpperHex(buf[i]) && DPIsUUIDAt(buf, i)) {
            if (!found) found = [NSMutableArray arrayWithCapacity:2];
            [found addObject:[NSString stringWithCharacters:buf + i length:36]];
            i += 36;
        } else {
            i++;
        }
    }
    if (buf != stackBuf) free(buf);
    return found ?: @[];
}

NSWindowController *DPOpenTabSwitcher(void) {
    Class cls = DPClassNamed(DPDiaTabSwitcher);
    if (!cls) return nil;
    for (NSWindow *window in NSApp.windows)
        if (window.visible && [window.windowController isKindOfClass:cls]) return window.windowController;
    return nil;
}

id DPGet(id object, const void *key) {
    return objc_getAssociatedObject(object, key);
}

void DPSet(id object, const void *key, id value) {
    objc_setAssociatedObject(object, key, value, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void DPOverride(id object, const void *key, id dia, id ours) {
    if (!object || !dia || !ours) return;
    NSArray *current = DPGet(object, key);
    if (current && [current[0] isEqual:dia] && [current[1] isEqual:ours]) return;
    DPSet(object, key, @[dia, ours]);
}

id DPDiaValue(id object, const void *key, id current) {
    NSArray *values = DPGet(object, key);
    return values && [values[1] isEqual:current] ? values[0] : current;
}

static char DPSidebarRowFrameKey;

NSRect DPCloseButtonRect(NSRect lights, NSSize close) {
    if (NSIsEmptyRect(lights) || close.width <= 0 || close.height <= 0) return NSZeroRect;
    return NSMakeRect(NSMinX(lights), NSMidY(lights) - close.height / 2, close.width, close.height);
}

NSRect DPCloseButtonInWindow(NSView *lights) {
    NSWindow *window = lights.window;
    NSView *close = [window standardWindowButton:NSWindowCloseButton];
    NSView *frameView = window.contentView.superview ?: window.contentView;
    if (!close || !frameView) return NSZeroRect;
    NSRect inWindow = [close isDescendantOf:lights]
        ? [close convertRect:close.bounds toView:nil]
        : DPCloseButtonRect([lights convertRect:lights.bounds toView:nil], close.frame.size);
    if (NSIsEmptyRect(inWindow)) return NSZeroRect;
    return NSMakeRect(NSMinX(inWindow), NSHeight(frameView.bounds) - NSMaxY(inWindow), NSWidth(inWindow), NSHeight(inWindow));
}

BOOL DPNearWindowCorner(NSRect close) {
    return !NSIsEmptyRect(close) && fabs(DPTopTabsButtonInset - NSMinX(close)) <= 6 && fabs(DPTopTabsButtonInset - NSMinY(close)) <= 6;
}

NSRect DPSidebarRowDiaFrameFor(NSView *row, NSRect current) {
    if (!row) return current;
    NSArray *values = DPGet(row, &DPSidebarRowFrameKey);
    if (!values) return current;
    NSRect dia = [values[0] rectValue], ours = [values[1] rectValue];
    if (NSEqualRects(ours, current)) return dia;
    // HideTrafficLights adjusts only origin.x and size.width on the same stack after inner hooks run.
    if (fabs(NSMinY(ours) - NSMinY(current)) < 0.01 && fabs(NSHeight(ours) - NSHeight(current)) < 0.01)
        return NSMakeRect(NSMinX(current), NSMinY(dia), NSWidth(current), NSHeight(dia));
    return current;
}

NSRect DPSidebarRowDiaFrame(NSView *row) {
    return row ? DPSidebarRowDiaFrameFor(row, row.frame) : NSZeroRect;
}

void DPAssignSidebarRowFrame(NSView *row, NSRect dia, NSRect target, BOOL applyFrame) {
    if (!row) return;
    if (!NSEqualRects(dia, target)) DPOverride(row, &DPSidebarRowFrameKey, @(dia), @(target));
    else if (DPGet(row, &DPSidebarRowFrameKey)) DPSet(row, &DPSidebarRowFrameKey, nil);
    if (applyFrame && !NSEqualRects(row.frame, target)) row.frame = target;
}

NSRect DPCorneredButtonsRow(NSView *row, NSView *lights, NSRect dia) {
    // Full screen too: Auto-Hide Tabs shows the buttons there in the corner header, a few points below the toolbar.
    if (!row || lights.superview != row || lights.hiddenOrHasHiddenAncestor || !row.window) return dia;
    NSRect old = row.frame, close = DPCloseButtonInWindow(lights);
    if (NSIsEmptyRect(close)) return dia;
    BOOL flipped = row.superview.isFlipped;
    close.origin.x += NSMinX(dia) - NSMinX(old);
    close.origin.y += flipped ? NSMinY(dia) - NSMinY(old) : NSMinY(old) - NSMinY(dia);
    if (!DPNearWindowCorner(close)) return dia;
    NSRect target = dia;
    target.origin.x += DPTopTabsButtonInset - NSMinX(close);
    target.origin.y += flipped ? (DPTopTabsButtonInset - NSMinY(close)) : -(DPTopTabsButtonInset - NSMinY(close));
    return target;
}
