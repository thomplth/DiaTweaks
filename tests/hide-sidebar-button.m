#import <AppKit/AppKit.h>
#import "StdPatch/StdPatch.h"
#import "StdPatch/Hide.h"

extern DPPatch DPHideSidebarButton;
DPPatch DPWindowControlsInSidebar = { .on = NO };
DPPatch DPHideTrafficLights = { .on = NO };
DPPatch DPEdgeToEdge = { .on = NO }, DPWindowCorners = { .on = NO };
BOOL DPTabsAtTop(NSWindow *window) { return NO; }

BOOL DPTesting = YES;
static int gApplyHidesCalls;
void DPApplyHides(DPPatch *patch) { gApplyHidesCalls++; }
NSString *DPVerifyHides(DPPatch *patch) { return nil; }

@interface _TtC10TabSidebar17SidebarHeaderView : NSView
@end
@implementation _TtC10TabSidebar17SidebarHeaderView
@end
@interface _TtC5ARCUI21WindowStandardButtons : NSView
@end
@implementation _TtC5ARCUI21WindowStandardButtons
@end

// Dia's toolbar places its items in layout from where it thinks the corner header ends, as here from a fixed leading edge.
@interface _TtC13NavigationBar17NavigationBarView : NSView
@property NSView *row, *back, *reload, *trailing;
@property NSView *field;
@property CGFloat diaLeading;
@end
@interface _TtC13NavigationBar16AssistantBarView : NSView
@end
@implementation _TtC13NavigationBar16AssistantBarView
@end
@implementation _TtC13NavigationBar17NavigationBarView
- (void)layout {
    CGFloat x = self.diaLeading;
    self.back.frame = NSMakeRect(x, 6, 30, 30);
    self.reload.frame = NSMakeRect(x + 35, 6, 30, 30);
    self.field.frame = NSMakeRect(x + 70, 6, NSWidth(self.bounds) - 40 - (x + 70), 30);
    self.trailing.frame = NSMakeRect(NSWidth(self.bounds) - 36, 6, 30, 30);
}
@end

@interface DPVisibleWindow : NSWindow
@end
@implementation DPVisibleWindow
- (BOOL)isVisible { return YES; }
@end

static NSArray<NSWindow *> *gWindows;
static NSArray<NSWindow *> *DPApp_windows(NSApplication *self, SEL _cmd) { return gWindows; }

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

static void Set(BOOL on, NSView *header) {
    DPHideSidebarButton.on = on;
    DPHideSidebarButton.apply(&DPHideSidebarButton);
    [header layout];
    [header layoutSubtreeIfNeeded];  // Where a stack detaches or takes back a view, as Dia's layout pass does.
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        DPHookClass(NSApplication.class, @selector(windows), (IMP)DPApp_windows);
        DPHideSidebarButton.install();

        NSWindow *window = [[DPVisibleWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 600) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        gWindows = @[ window ];
        NSView *content = window.contentView;

        // The corner header: window buttons, the sidebar toggle, then another button.
        _TtC10TabSidebar17SidebarHeaderView *header = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 550, 128, 50)];
        NSStackView *stack = [[NSStackView alloc] initWithFrame:NSMakeRect(14, 8, 104, 34)];
        stack.spacing = 2;
        _TtC5ARCUI21WindowStandardButtons *lights = [[_TtC5ARCUI21WindowStandardButtons alloc] initWithFrame:NSMakeRect(0, 0, 60, 34)];
        NSButton *toggle = [NSButton buttonWithTitle:@"" target:nil action:nil];
        toggle.accessibilityLabel = @"Toggle sidebar";
        NSButton *profile = [NSButton buttonWithTitle:@"P" target:nil action:nil];
        [stack addArrangedSubview:lights];
        [stack addArrangedSubview:toggle];
        [stack addArrangedSubview:profile];
        [stack setCustomSpacing:10 afterView:lights];
        [header addSubview:stack];
        [content addSubview:header];
        [stack layoutSubtreeIfNeeded];

        Set(YES, header);
        CHECK(gApplyHidesCalls == 1, "turning it on still applies the hide");
        CHECK([stack.detachedViews containsObject:toggle] && [stack visibilityPriorityForView:toggle] == NSStackViewVisibilityPriorityNotVisible,
              "the header's stack drops the hidden toggle, so its buttons close up");

        // Dia rebuilds the header's stack with a new toggle: the new one is dropped too.
        NSStackView *rebuilt = [[NSStackView alloc] initWithFrame:stack.frame];
        rebuilt.spacing = 2;
        NSButton *newToggle = [NSButton buttonWithTitle:@"" target:nil action:nil];
        newToggle.accessibilityLabel = @"Toggle sidebar";
        [stack removeFromSuperview];
        [rebuilt addArrangedSubview:lights];
        [rebuilt addArrangedSubview:newToggle];
        [rebuilt setCustomSpacing:10 afterView:lights];
        [header addSubview:rebuilt];
        header.needsLayout = YES;
        [header layout];
        [header layoutSubtreeIfNeeded];
        CHECK([rebuilt.detachedViews containsObject:newToggle], "a rebuilt header stack drops its new toggle as well");
        [rebuilt removeFromSuperview];
        [stack insertArrangedSubview:lights atIndex:0];
        [stack setCustomSpacing:10 afterView:lights];
        [header addSubview:stack];
        header.needsLayout = YES;
        [header layout];
        [header layoutSubtreeIfNeeded];

        Set(NO, header);
        CHECK(![stack.detachedViews containsObject:toggle] && [stack visibilityPriorityForView:toggle] == NSStackViewVisibilityPriorityMustHold,
              "turning it off puts the toggle back in the stack");

        // At launch Dia can lay the header out before the toggle gets its label; the retry lays it out again and drops it.
        _TtC10TabSidebar17SidebarHeaderView *lateHeader = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 500, 128, 50)];
        NSStackView *lateStack = [[NSStackView alloc] initWithFrame:NSMakeRect(14, 8, 104, 34)];
        NSButton *lateToggle = [NSButton buttonWithTitle:@"" target:nil action:nil];
        [lateStack addArrangedSubview:lateToggle];
        [lateHeader addSubview:lateStack];
        [content addSubview:lateHeader];
        Set(YES, lateHeader);
        CHECK(![lateStack.detachedViews containsObject:lateToggle], "before the toggle gets its label, it stays in the stack");
        lateToggle.accessibilityLabel = @"Toggle sidebar";
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.35]];
        [lateHeader layoutSubtreeIfNeeded];
        CHECK([lateStack.detachedViews containsObject:lateToggle], "the retry drops the toggle once labeled");
        Set(NO, lateHeader);

        if (failures) return 1;
        puts("hide-sidebar-button: all checks passed");
    }
    return 0;
}
