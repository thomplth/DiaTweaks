#import "StdPatch/StdPatch.h"

extern DPPatch DPSidebarNavigation;

#define DPDiaChevronControl "_TtGC13NavigationBar22InteractiveIconControlCS_15ChevronIconView_"
#define DPDiaSidebarProfile "_TtC10TabSidebar29SidebarProfileIndicatorButton"
#define DPDiaReloadControl "_TtGC13NavigationBar22InteractiveIconControlCS_14ReloadIconView_"

static const CGFloat DPSlotSize = 30, DPSlotGap = 4, DPRowHeight = 34;
static char DPSlotKey, DPHomeKey, DPDiaFrameKey, DPShiftKey, DPHostedKey, DPNavKey, DPSyncingKey;
static NSHashTable<NSView *> *DPNavHeaders, *DPNavToolbars;

static void DPTrackNavView(NSHashTable<NSView *> * __strong *table, NSView *view) {
    if (!view) return;
    if (!*table) *table = [NSHashTable weakObjectsHashTable];
    [*table addObject:view];
}

// Dia's own toolbar buttons move here, so their menus, long press, hover and enabled state stay Dia's.
@interface DPSidebarNavView : NSView
@property(weak) NSView *bar;
@property(weak) NSView *profile;
@property(weak) NSView *collapsedToggle;
@property NSStackViewVisibilityPriority togglePriority;
@end

@implementation DPSidebarNavView
- (BOOL)isFlipped { return YES; }
- (NSSize)intrinsicContentSize { return NSMakeSize(2 * DPSlotSize + DPSlotGap, DPRowHeight); }
@end

@interface DPHome : NSObject
@property(weak) NSView *view;
@property NSUInteger index;
@end

@implementation DPHome
@end

// objc_getClass can't find a generic Swift class's specializations, so match them by name.
static BOOL DPIsGeneric(NSView *view, const char *name) {
    for (Class cls = object_getClass(view); cls; cls = class_getSuperclass(cls))
        if (!strcmp(class_getName(cls), name)) return YES;
    return NO;
}

static NSRect DPSlotFrame(NSUInteger slot) {
    return NSMakeRect(slot * (DPSlotSize + DPSlotGap), (DPRowHeight - DPSlotSize) / 2, DPSlotSize, DPSlotSize);
}

static NSRect DPDiaFrame(NSView *view) {
    NSValue *dia = DPGet(view, &DPDiaFrameKey);
    return dia ? dia.rectValue : view.frame;
}

static NSRect DPShifted(NSView *view, NSRect frame) {
    CGFloat shift = [DPGet(view.superview, &DPShiftKey) doubleValue];
    if (!shift) return frame;
    frame.origin.x -= shift;
    if (DPIsKind(view, DPDiaAddressField)) frame.size.width += shift;
    return frame;
}

static void DPChevron_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    NSNumber *slot = DPGet(self, &DPSlotKey);
    DPSet(self, &DPDiaFrameKey, [NSValue valueWithRect:frame]);
    if (slot && [self.superview isKindOfClass:DPSidebarNavView.class]) frame = DPSlotFrame(slot.unsignedIntegerValue);
    DPCallOriginal(DPChevron_setFrame, self, frame);
}

static void DPShifting_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    DPSet(self, &DPDiaFrameKey, [NSValue valueWithRect:frame]);
    DPCallOriginal(DPShifting_setFrame, self, DPShifted(self, frame));
}

// Dia makes its generic toolbar control classes only once a toolbar is built, so they're hooked as they turn up.
static void DPHookFrames(NSView *view, IMP replacement) {
    static NSHashTable *hooked;
    if (!hooked) hooked = [NSHashTable weakObjectsHashTable];
    if ([hooked containsObject:view.class]) return;
    [hooked addObject:view.class];
    DPHookClass(view.class, @selector(setFrame:), replacement);
}

static NSArray<NSView *> *DPToolbarControls(NSView *bar) {
    NSArray<NSView *> *hosted = DPGet(bar, &DPHostedKey);
    if (hosted) return hosted;
    NSView *back = DPFindView(bar, ^BOOL(NSView *view) { return DPIsGeneric(view, DPDiaChevronControl); });
    NSMutableArray<NSView *> *controls = [NSMutableArray array];
    for (NSView *view in back.superview.subviews)
        if (DPIsGeneric(view, DPDiaChevronControl)) [controls addObject:view];
    return controls.count == 2 ? controls : nil;
}

static void DPReshift(NSView *content) {
    for (NSView *view in content.subviews)
        if (DPIsGeneric(view, DPDiaReloadControl) || DPIsKind(view, DPDiaAddressField)) view.frame = DPDiaFrame(view);
}

static void DPReturnControls(NSView *bar) {
    NSArray<NSView *> *controls = DPGet(bar, &DPHostedKey);
    if (!controls) return;
    DPSet(bar, &DPHostedKey, nil);
    NSView *content = nil;
    for (NSView *control in controls) {
        DPHome *home = DPGet(control, &DPHomeKey);
        DPSet(control, &DPSlotKey, nil);
        DPSet(control, &DPHomeKey, nil);
        if (!home.view) {
            [control removeFromSuperview];
            continue;
        }
        content = home.view;
        NSMutableArray<NSView *> *subviews = content.subviews.mutableCopy;
        [subviews removeObject:control];
        [subviews insertObject:control atIndex:MIN(home.index, subviews.count)];
        content.subviews = subviews;
        control.frame = DPDiaFrame(control);
    }
    if (!content) return;
    DPSet(content, &DPShiftKey, nil);
    DPReshift(content);
}

static void DPHostControls(NSView *bar, DPSidebarNavView *nav) {
    NSArray<NSView *> *controls = DPToolbarControls(bar);
    if (!controls || DPGet(bar, &DPHostedKey)) return;
    NSView *content = controls[0].superview;
    NSRect back = DPDiaFrame(controls[0]), forward = DPDiaFrame(controls[1]);
    for (NSView *view in content.subviews)
        if (DPIsGeneric(view, DPDiaReloadControl) || DPIsKind(view, DPDiaAddressField)) {
            if (!DPGet(view, &DPDiaFrameKey)) DPSet(view, &DPDiaFrameKey, [NSValue valueWithRect:view.frame]);
            DPHookFrames(view, (IMP)DPShifting_setFrame);
        }
    for (NSUInteger slot = 0; slot < controls.count; slot++) {
        NSView *control = controls[slot];
        DPHookFrames(control, (IMP)DPChevron_setFrame);
        DPHome *home = [DPHome new];
        home.view = control.superview;
        home.index = [control.superview.subviews indexOfObject:control];
        DPSet(control, &DPHomeKey, home);
        DPSet(control, &DPDiaFrameKey, [NSValue valueWithRect:control.frame]);
        DPSet(control, &DPSlotKey, @(slot));
    }
    for (NSView *control in controls) {
        [nav addSubview:control];
        control.frame = DPDiaFrame(control);
    }
    DPSet(bar, &DPHostedKey, controls);
    nav.bar = bar;
    DPSet(content, &DPShiftKey, @(NSMaxX(forward) - NSMinX(back) + NSMinX(forward) - NSMaxX(back)));
    DPReshift(content);
}

static BOOL DPIsVisibleSidebarHeader(NSView *view) {
    if (!DPIsKind(view, DPDiaSidebarHeader) || view.isHiddenOrHasHiddenAncestor) return NO;
    for (NSView *parent = view.superview; parent; parent = parent.superview)
        if (DPIsKind(parent, DPDiaSidebarContainerRoot) || DPIsKind(parent, DPDiaSidebarRoot)) return YES;
    return NO;
}

static NSStackView *DPHeaderRow(NSWindow *window) {
    NSView *header = nil;
    for (NSView *candidate in DPNavHeaders)
        if (candidate.window == window && DPIsVisibleSidebarHeader(candidate)) { header = candidate; break; }
    if (!header) {
        header = DPFindView(window.contentView, ^BOOL(NSView *view) { return DPIsVisibleSidebarHeader(view); });
        if (header) DPTrackNavView(&DPNavHeaders, header);
    }
    return (NSStackView *)DPFindView(header, ^BOOL(NSView *view) { return [view isKindOfClass:NSStackView.class]; });
}

static DPSidebarNavView *DPNavIn(NSWindow *window) { return DPGet(window, &DPNavKey); }

static char DPProfileFrameKey, DPProfileClipKey;

static void DPRestoreProfile(NSView *profile) {
    NSRect stock = [DPDiaValue(profile, &DPProfileFrameKey, @(profile.frame)) rectValue];
    DPSet(profile, &DPProfileFrameKey, nil);
    if (!NSEqualRects(profile.frame, stock)) profile.frame = stock;
    if (DPGet(profile, &DPProfileClipKey)) {
        profile.clipsToBounds = NO;
        DPSet(profile, &DPProfileClipKey, nil);
    }
}

static void DPRestoreToggle(NSStackView *row, DPSidebarNavView *nav) {
    NSView *toggle = nav.collapsedToggle;
    if (toggle && [row.views containsObject:toggle] && [row visibilityPriorityForView:toggle] == NSStackViewVisibilityPriorityNotVisible)
        [row setVisibilityPriority:nav.togglePriority forView:toggle];
    nav.collapsedToggle = nil;
}

static void DPUpdateToggleSlot(NSStackView *row, DPSidebarNavView *nav) {
    NSView *toggle = nil;
    for (NSView *view in row.views)
        if (view.hidden && DPHasLabel(view, @"Toggle sidebar")) { toggle = view; break; }
    if (toggle == nav.collapsedToggle) return;
    DPRestoreToggle(row, nav);
    if (!toggle) return;
    nav.togglePriority = [row visibilityPriorityForView:toggle];
    nav.collapsedToggle = toggle;
    [row setVisibilityPriority:NSStackViewVisibilityPriorityNotVisible forView:toggle];
}

typedef struct {
    CGFloat leading, trailing;
    __unsafe_unretained NSView *profile;
} DPHeaderSpace;

static void DPMeasureHeader(NSView *view, NSView *header, DPHeaderSpace *space) {
    if (view.hidden || [view isKindOfClass:DPSidebarNavView.class]) return;
    if (DPIsKind(view, DPDiaSidebarProfile)) {
        space->profile = view;
        return;
    }
    BOOL lights = DPIsKind(view, DPDiaTrafficLights);
    BOOL downloads = DPIsKind(view, DPDiaDownloadsButton);
    BOOL button = DPIsKind(view, DPDiaTabSurfaceButton);
    BOOL toggle = DPHasLabel(view, @"Toggle sidebar");
    if (lights || downloads || button || toggle) {
        NSRect frame = [view convertRect:view.bounds toView:header];
        if (NSIsEmptyRect(frame)) return;
        if (lights || toggle || (button && !downloads && NSMidX(frame) < NSMidX(header.bounds)))
            space->leading = MAX(space->leading, NSMaxX(frame) + DPSlotGap);
        else
            space->trailing = MIN(space->trailing, NSMinX(frame) - DPSlotGap);
        return;
    }
    for (NSView *child in view.subviews) DPMeasureHeader(child, header, space);
}

static DPHeaderSpace DPAvailableHeaderSpace(NSStackView *row) {
    NSView *header = row.superview;
    DPHeaderSpace space = { NSMinX(row.frame), NSMaxX(row.frame), nil };
    DPMeasureHeader(header, header, &space);
    return space;
}

static BOOL DPHasRoomForNavigation(DPHeaderSpace space) {
    NSRect stock = [DPDiaValue(space.profile, &DPProfileFrameKey, @(space.profile.frame)) rectValue];
    CGFloat profileWidth = space.profile ? MIN(24, NSWidth(stock)) + DPSlotGap : 0;
    return space.trailing - space.leading >= 2 * DPSlotSize + DPSlotGap + profileWidth;
}

static void DPLayoutHeader(NSStackView *row, DPSidebarNavView *nav, DPHeaderSpace space) {
    DPUpdateToggleSlot(row, nav);
    NSView *header = row.superview;
    CGFloat rightEdge = [header convertPoint:NSMakePoint(space.trailing, 0) toView:row].x;
    NSRect frame = NSMakeRect(rightEdge - nav.intrinsicContentSize.width, NSMidY(row.bounds) - DPRowHeight / 2,
                              nav.intrinsicContentSize.width, DPRowHeight);
    if (!NSEqualRects(nav.frame, frame)) nav.frame = frame;
    NSView *profile = space.profile;
    if (profile != nav.profile) DPRestoreProfile(nav.profile);
    nav.profile = profile;
    if (!profile) return;
    NSView *wrapper = profile.superview;
    NSRect stock = [DPDiaValue(profile, &DPProfileFrameKey, @(profile.frame)) rectValue];
    NSRect target = stock;
    CGFloat left = [header convertPoint:NSMakePoint(space.leading, 0) toView:wrapper].x;
    CGFloat right = [row convertPoint:NSMakePoint(NSMinX(frame) - DPSlotGap, 0) toView:wrapper].x;
    target.origin.x = MAX(NSMinX(wrapper.bounds), left);
    target.size.width = MAX(0, MIN(NSWidth(stock), right - NSMinX(target)));
    if (NSWidth(target) < NSWidth(stock) && !profile.clipsToBounds) {
        DPSet(profile, &DPProfileClipKey, @NO);
        profile.clipsToBounds = YES;
    } else if (NSWidth(target) >= NSWidth(stock) && DPGet(profile, &DPProfileClipKey)) {
        profile.clipsToBounds = NO;
        DPSet(profile, &DPProfileClipKey, nil);
    }
    if (!NSEqualRects(stock, target)) DPOverride(profile, &DPProfileFrameKey, @(stock), @(target));
    else if (DPGet(profile, &DPProfileFrameKey)) DPSet(profile, &DPProfileFrameKey, nil);
    if (!NSEqualRects(profile.frame, target)) profile.frame = target;
}

static void DPRemoveNav(NSWindow *window) {
    DPSidebarNavView *nav = DPNavIn(window);
    if (!nav) return;
    DPSet(window, &DPNavKey, nil);
    DPRestoreProfile(nav.profile);
    DPRestoreToggle((NSStackView *)nav.superview, nav);
    if (nav.bar) DPReturnControls(nav.bar);
    for (NSView *orphan in nav.subviews.copy) [orphan removeFromSuperview];
    [nav removeFromSuperview];
}

static NSView *DPFocusedBar(NSWindow *window, NSView *current) {
    NSMutableArray<NSView *> *bars = [NSMutableArray array];
    for (NSView *candidate in DPNavToolbars)
        if (candidate.window == window && !candidate.isHiddenOrHasHiddenAncestor) [bars addObject:candidate];
    if (!bars.count) {
        DPFindView(window.contentView, ^BOOL(NSView *view) {
            if (DPIsKind(view, DPDiaToolbar) && !view.isHiddenOrHasHiddenAncestor) {
                [bars addObject:view];
                DPTrackNavView(&DPNavToolbars, view);
            }
            return NO;
        });
    }
    NSResponder *typing = window.firstResponder;
    for (NSView *bar in bars)
        if ([typing isKindOfClass:NSView.class] && bar.superview && [(NSView *)typing isDescendantOf:bar.superview]) return bar;
    return [bars containsObject:current] ? current : bars.firstObject;
}

void DPSyncSidebarNavigation(NSWindow *window) {
    if (!window || [DPGet(window, &DPSyncingKey) boolValue]) return;
    DPSet(window, &DPSyncingKey, @YES);
    DPSidebarNavView *nav = DPNavIn(window);
    NSStackView *row = DPSidebarNavigation.on ? DPHeaderRow(window) : nil;
    NSView *bar = row ? DPFocusedBar(window, nav.bar) : nil;
    DPHeaderSpace space = bar ? DPAvailableHeaderSpace(row) : (DPHeaderSpace){0};
    BOOL host = bar && DPHasRoomForNavigation(space) && DPToolbarControls(bar);
    if (nav && (!host || nav.bar != bar || nav.superview != row)) DPRemoveNav(window);
    if (host && !DPNavIn(window)) {
        nav = [[DPSidebarNavView alloc] initWithFrame:NSMakeRect(0, 0, 2 * DPSlotSize + DPSlotGap, DPRowHeight)];
        [row addSubview:nav positioned:NSWindowAbove relativeTo:nil];
        DPSet(window, &DPNavKey, nav);
        DPHostControls(bar, nav);
    }
    if (host) DPLayoutHeader(row, DPNavIn(window), space);
    DPSet(window, &DPSyncingKey, nil);
}

// Keyed by number: a toolbar leaves its window while the window deallocates, when it can't be referenced, even weakly.
static void DPScheduleSync(NSWindow *window) {
    static NSMutableIndexSet *pending;
    if (!pending) pending = [NSMutableIndexSet indexSet];
    NSInteger number = window.windowNumber;
    if (number <= 0 || [pending containsIndex:(NSUInteger)number]) return;
    [pending addIndex:(NSUInteger)number];
    dispatch_async(dispatch_get_main_queue(), ^{
        [pending removeIndex:(NSUInteger)number];
        DPSyncSidebarNavigation([NSApp windowWithWindowNumber:number]);
    });
}

static void DPToolbar_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPToolbar_layout, self);
    DPTrackNavView(&DPNavToolbars, self);
    if (DPSidebarNavigation.on || DPGet(self, &DPHostedKey)) DPScheduleSync(self.window);
}

static void DPToolbar_viewWillMoveToWindow(NSView *self, SEL _cmd, NSWindow *window) {
    if (window) DPTrackNavView(&DPNavToolbars, self);
    if (DPGet(self, &DPHostedKey)) DPScheduleSync(self.window);
    DPCallOriginal(DPToolbar_viewWillMoveToWindow, self, window);
}

static void DPHeader_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPHeader_layout, self);
    DPTrackNavView(&DPNavHeaders, self);
    if (DPSidebarNavigation.on || DPNavIn(self.window)) DPScheduleSync(self.window);
}

// Collapsing or auto-hiding the sidebar hides the view around the header without laying it out.
static void DPHeaderVisibilityChanged(NSView *self) {
    DPTrackNavView(&DPNavHeaders, self);
    if (DPSidebarNavigation.on || DPNavIn(self.window)) DPScheduleSync(self.window);
}

static void DPHeader_viewDidHide(NSView *self, SEL _cmd) {
    DPCallOriginal(DPHeader_viewDidHide, self);
    DPHeaderVisibilityChanged(self);
}

static void DPHeader_viewDidUnhide(NSView *self, SEL _cmd) {
    DPCallOriginal(DPHeader_viewDidUnhide, self);
    DPHeaderVisibilityChanged(self);
}

static void DPApplySidebarNavigation(DPPatch *patch) {
    for (NSWindow *window in NSApp.windows) {
        if (!patch->on) DPRemoveNav(window);
        else DPScheduleSync(window);
    }
}

static NSString *DPVerifySidebarNavigation(DPPatch *patch) {
    for (NSWindow *window in NSApp.windows) {
        DPSidebarNavView *nav = DPNavIn(window);
        if (!patch->on) {
            if (nav) return @"the sidebar keeps the back and forward buttons";
            continue;
        }
        NSStackView *row = DPHeaderRow(window);
        NSView *bar = row ? DPFocusedBar(window, nav.bar) : nil;
        if (!bar || !DPToolbarControls(bar)) continue;
        DPHeaderSpace space = DPAvailableHeaderSpace(row);
        if (!DPHasRoomForNavigation(space)) {
            if (nav) return @"the sidebar is too narrow for the history buttons";
            continue;
        }
        if (nav.subviews.count != 2) return @"back and forward aren't in the sidebar";
        NSRect arrows = [nav convertRect:nav.bounds toView:row.superview];
        if (fabs(NSMaxX(arrows) - space.trailing) > 0.5) return @"the history buttons aren't at the trailing edge";
        if (space.profile) {
            NSRect profile = [space.profile convertRect:space.profile.bounds toView:row.superview];
            if (fabs(NSMinX(profile) - space.leading) > 0.5 || NSMaxX(profile) + DPSlotGap > NSMinX(arrows) + 0.5)
                return @"the profile isn't in the space left of the history buttons";
        }
    }
    return nil;
}

static void DPInstallSidebarNavigation(void) {
    DPHook(DPDiaToolbar, @selector(layout), (IMP)DPToolbar_layout);
    DPHook(DPDiaToolbar, @selector(viewWillMoveToWindow:), (IMP)DPToolbar_viewWillMoveToWindow);
    DPHook(DPDiaSidebarHeader, @selector(layout), (IMP)DPHeader_layout);
    DPHook(DPDiaSidebarHeader, @selector(viewDidHide), (IMP)DPHeader_viewDidHide);
    DPHook(DPDiaSidebarHeader, @selector(viewDidUnhide), (IMP)DPHeader_viewDidUnhide);
}

DP_PATCH(DPSidebarNavigation) {
    .key = @"sidebarNavigation",
    .order = 77,
    .title = @"Back and Forward in the Sidebar",
    .detail = @"Move the back and forward buttons from the toolbar to the top of the sidebar, beside the downloads button, as in Arc. They keep Dia’s history menu on a long press or right click. While the sidebar is hidden they go back to the toolbar.",
    .symbol = @"chevron.left.chevron.right",
    .tint = @"systemTealColor",
    .section = @"Sidebar & Tab Bar",
    .page = @"https://github.com/thomplth/DiaTweaks/blob/main/docs/tweaks/Back-and-forward-in-the-sidebar.md",
    .classes = DPClasses(DPDiaToolbar, DPDiaSidebarHeader),
    .install = DPInstallSidebarNavigation,
    .apply = DPApplySidebarNavigation,
    .verify = DPVerifySidebarNavigation,
};
