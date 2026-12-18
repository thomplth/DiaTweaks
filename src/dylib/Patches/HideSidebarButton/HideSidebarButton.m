#import "StdPatch/Hide.h"
#import "Patches/WindowControlsInSidebar/CornerGap.h"

extern DPPatch DPHideSidebarButton;
static char DPButtonKey, DPRetriesKey;
// Retries past this mean the header has no toggle (Peek's, Little Dia's), so its layouts stop looking for one.
static const NSUInteger DPMaxRetries = 8;

static BOOL DPIsSidebarButton(NSView *view) { return DPHasLabel(view, @"Toggle sidebar"); }

// A hidden view keeps its slot in a stack, so the header's buttons would sit apart where the toggle was: let the stack drop it.
// Dropped, it isn't a subview, so the header keeps it.
static void DPSidebarHeader_layout(NSView *self, SEL _cmd) {
    NSArray *held = DPGet(self, &DPButtonKey);
    if (!DPHideSidebarButton.on && !held) return DPCallOriginal(DPSidebarHeader_layout, self);
    // Dia can rebuild the header's stack, which leaves the remembered toggle behind: look for the new one.
    NSStackView *heldStack = held.lastObject;
    if (held && (heldStack.superview == nil || ![heldStack isDescendantOf:self]
                 || !([heldStack.views containsObject:held.firstObject] || [heldStack.detachedViews containsObject:held.firstObject]))) {
        DPSet(self, &DPButtonKey, held = nil);
        DPSet(self, &DPRetriesKey, nil);
    }
    if (!held && DPHideSidebarButton.on && [DPGet(self, &DPRetriesKey) unsignedIntegerValue] < DPMaxRetries) {
        NSView *button = DPFindView(self, ^BOOL(NSView *view) { return DPIsSidebarButton(view); });
        if ([button.superview isKindOfClass:NSStackView.class]) DPSet(self, &DPButtonKey, held = @[ button, button.superview ]);
        // At launch Dia can lay the header out before the toggle has its label, and nothing lays it out again.
        NSUInteger retries = [DPGet(self, &DPRetriesKey) unsignedIntegerValue];
        if (held) {
            if (retries) DPSet(self, &DPRetriesKey, nil);
        } else if (self.window && retries < DPMaxRetries) {
            DPSet(self, &DPRetriesKey, @(retries + 1));
            __weak NSView *header = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), dispatch_get_main_queue(), ^{ header.needsLayout = YES; });
        }
    }
    NSStackView *stack = held.lastObject;
    // A dropped view is listed in detachedViews, not always in views.
    if (stack && ([stack.views containsObject:held.firstObject] || [stack.detachedViews containsObject:held.firstObject])) {
        // Writing a priority the stack already has re-invalidates its layout, so only write a new one.
        NSStackViewVisibilityPriority priority = DPHideSidebarButton.on ? NSStackViewVisibilityPriorityNotVisible : NSStackViewVisibilityPriorityMustHold;
        if ([stack visibilityPriorityForView:held.firstObject] != priority) {
            [stack setVisibilityPriority:priority forView:held.firstObject];
            DPRelayoutCorner(self);
        }
    }
    if (!DPHideSidebarButton.on) DPSet(self, &DPButtonKey, nil);
    DPCallOriginal(DPSidebarHeader_layout, self);
}

// Hides apply once per change, not each frame, so the headers drop or take back the toggle then.
static void DPApplyHideSidebarButton(DPPatch *patch) {
    DPApplyHides(patch);
    for (NSView *header in DPFindViews(DPDiaSidebarHeader)) {
        DPSet(header, &DPRetriesKey, nil);
        header.needsLayout = YES;
    }
    DPRelayoutToolbars();
}

static void DPInstallHideSidebarButton(void) {
    DPHook(DPDiaSidebarHeader, @selector(layout), (IMP)DPSidebarHeader_layout);
    DPInstallCornerGap();
}

DP_PATCH(DPHideSidebarButton) {
    .key = @"hideSidebarButton",
    .order = 50,
    .title = @"Hide Sidebar Button",
    .detail = @"Hide the sidebar toggle at the top left of the toolbar.",
    .symbol = @"rectangle.lefthalf.filled",
    .tint = @"systemIndigoColor",
    .section = @"Toolbar",
    .classes = DPClasses(DPDiaToolbar),
    .disabledBy = @"hideToolbar",
    .hides = DPIsSidebarButton,
    .install = DPInstallHideSidebarButton,
    .apply = DPApplyHideSidebarButton,
};
