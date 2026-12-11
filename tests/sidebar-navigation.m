#import "StdPatch/Views.m"
#import "StdPatch/Hook.m"
#import "runloop.h"

#import "Patches/SidebarNavigation/SidebarNavigation.m"

@interface _TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView : NSView
@end
@implementation _TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView
@end

@interface _TtC10TabSidebar17SidebarHeaderView : NSView
@end
@implementation _TtC10TabSidebar17SidebarHeaderView
@end

@interface _TtC10TabSidebar29SidebarProfileIndicatorButton : NSView
@end
@implementation _TtC10TabSidebar29SidebarProfileIndicatorButton
@end

@interface _TtC10TabSurface19DownloadsButtonView : NSView
@end
@implementation _TtC10TabSurface19DownloadsButtonView
@end

@interface _TtC13NavigationBar17NavigationBarView : NSView
@end
@implementation _TtC13NavigationBar17NavigationBarView
@end

@interface _TtC5ARCUI16HoverableControl : NSControl
@end
@implementation _TtC5ARCUI16HoverableControl
@end

@interface _TtGC13NavigationBar22InteractiveIconControlCS_15ChevronIconView_ : _TtC5ARCUI16HoverableControl
@end
@implementation _TtGC13NavigationBar22InteractiveIconControlCS_15ChevronIconView_
@end

@interface _TtGC13NavigationBar22InteractiveIconControlCS_14ReloadIconView_ : _TtC5ARCUI16HoverableControl
@end
@implementation _TtGC13NavigationBar22InteractiveIconControlCS_14ReloadIconView_
@end

@interface _TtC13NavigationBar16AssistantBarView : NSView
@end
@implementation _TtC13NavigationBar16AssistantBarView
@end

@interface DPFakeBar : NSObject
@property NSView *pane, *bar, *content, *toggle, *back, *forward, *reload, *address;
@end
@implementation DPFakeBar
- (void)layOut {
    self.toggle.frame = NSMakeRect(0, 0, 0, 0);
    self.back.frame = NSMakeRect(6, 6, 30, 30);
    self.forward.frame = NSMakeRect(41, 6, 30, 30);
    self.reload.frame = NSMakeRect(76, 6, 30, 30);
    self.address.frame = NSMakeRect(111, 6, 1478, 30);
}
@end

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

static DPFakeBar *NewBar(NSWindow *window) {
    DPFakeBar *fake = [DPFakeBar new];
    fake.pane = [[NSView alloc] initWithFrame:NSMakeRect(246, 0, 1690, 900)];
    fake.bar = [[_TtC13NavigationBar17NavigationBarView alloc] initWithFrame:NSMakeRect(0, 0, 1690, 42)];
    fake.content = [[NSView alloc] initWithFrame:fake.bar.bounds];
    fake.toggle = [[_TtC5ARCUI16HoverableControl alloc] initWithFrame:NSZeroRect];
    fake.toggle.hidden = YES;
    fake.back = [[_TtGC13NavigationBar22InteractiveIconControlCS_15ChevronIconView_ alloc] initWithFrame:NSZeroRect];
    fake.forward = [[_TtGC13NavigationBar22InteractiveIconControlCS_15ChevronIconView_ alloc] initWithFrame:NSZeroRect];
    fake.reload = [[_TtGC13NavigationBar22InteractiveIconControlCS_14ReloadIconView_ alloc] initWithFrame:NSZeroRect];
    fake.address = [[_TtC13NavigationBar16AssistantBarView alloc] initWithFrame:NSZeroRect];
    for (NSView *view in @[ fake.toggle, fake.back, fake.forward, fake.reload, fake.address ]) [fake.content addSubview:view];
    [fake.bar addSubview:fake.content];
    [fake.pane addSubview:fake.bar];
    [window.contentView addSubview:fake.pane];
    [fake layOut];
    return fake;
}

static NSArray<NSView *> *Hosted(NSStackView *row) {
    for (NSView *view in row.subviews)
        if ([view isKindOfClass:DPSidebarNavView.class]) return view.subviews;
    return nil;
}

static BOOL HostsBar(NSStackView *row, DPFakeBar *fake) {
    NSArray *hosted = Hosted(row);
    return hosted.count == 2 && hosted[0] == fake.back && hosted[1] == fake.forward;
}

static BOOL AtHome(DPFakeBar *fake) {
    NSArray *subviews = fake.content.subviews;
    return [subviews isEqualToArray:@[ fake.toggle, fake.back, fake.forward, fake.reload, fake.address ]]
        && NSEqualRects(fake.back.frame, NSMakeRect(6, 6, 30, 30)) && NSEqualRects(fake.forward.frame, NSMakeRect(41, 6, 30, 30))
        && NSEqualRects(fake.reload.frame, NSMakeRect(76, 6, 30, 30)) && NSEqualRects(fake.address.frame, NSMakeRect(111, 6, 1478, 30));
}

static void Settle(void) { DPDrainMainQueue(0); }

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        DPInstallSidebarNavigation();
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 1936, 900) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;

        NSView *header = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 246, 44)];
        NSStackView *row = [[NSStackView alloc] initWithFrame:NSMakeRect(6, 4, 234, 34)];
        NSView *wrapper = [[NSView alloc] initWithFrame:row.bounds];
        wrapper.autoresizingMask = NSViewWidthSizable;
        NSView *profile = [[_TtC10TabSidebar29SidebarProfileIndicatorButton alloc] initWithFrame:NSMakeRect(36, 0, 104, 34)];
        [wrapper addSubview:profile];
        [row addArrangedSubview:wrapper];
        NSView *downloads = [[_TtC10TabSurface19DownloadsButtonView alloc] initWithFrame:NSMakeRect(200, 0, 34, 34)];
        [row addSubview:downloads];
        [header addSubview:row];
        NSView *sidebar = [[_TtC10TabSidebarP33_1737451677CA9CA733FCF78BBDD9DE8A24SidebarContainerRootView alloc] initWithFrame:header.frame];
        [window.contentView addSubview:sidebar];
        [sidebar addSubview:header];
        NSView *corner = [[_TtC10TabSidebar17SidebarHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 58, 50)];
        [corner addSubview:[[NSStackView alloc] initWithFrame:NSMakeRect(6, 4, 46, 34)]];
        [window.contentView addSubview:corner];
        [corner layout];
        CHECK(DPHeaderRow(window) == row, "the sidebar owns the history buttons even when the window corner registers its header first");

        DPFakeBar *first = NewBar(window);
        DPSidebarNavigation.on = YES;
        DPSyncSidebarNavigation(window);
        CHECK(HostsBar(row, first), "the page's back and forward buttons move into the sidebar header");
        NSView *navigation = first.back.superview;
        CHECK(NSMinX([profile convertRect:profile.bounds toView:header]) == 6, "the profile starts at the pinned tabs' leading inset");
        CHECK(NSMaxX(navigation.frame) == NSMinX(downloads.frame) - 4, "forward ends just before a visible downloads button outside the arranged views");
        CHECK(NSMaxX([profile convertRect:profile.bounds toView:row]) <= NSMinX(navigation.frame),
              "the profile and the history controls have separate click targets");
        downloads.hidden = YES;
        DPSyncSidebarNavigation(window);
        CHECK(NSMaxX(navigation.frame) == NSMaxX(row.bounds), "hiding downloads moves forward to the right edge");
        [downloads removeFromSuperview];
        row.frame = NSMakeRect(6, 4, 180, 34);
        DPSyncSidebarNavigation(window);
        CHECK(NSMaxX(navigation.frame) == 180, "the arrows follow a sidebar resize without a downloads button");
        NSView *downloadHost = [[NSView alloc] initWithFrame:NSMakeRect(146, 0, 34, 34)];
        [row addSubview:downloadHost];
        [downloadHost addSubview:downloads];
        downloads.frame = downloadHost.bounds;
        downloads.hidden = NO;
        DPSyncSidebarNavigation(window);
        CHECK(NSMaxX(navigation.frame) == 142, "downloads appearing inside a container moves the arrows left");
        CHECK(NSMaxX([profile convertRect:profile.bounds toView:row]) <= NSMinX(navigation.frame) - 4,
              "a long profile fits beside the arrows in a narrow sidebar");
        [downloadHost removeFromSuperview];
        row.frame = NSMakeRect(6, 4, 234, 34);
        DPSyncSidebarNavigation(window);
        CHECK(NSWidth(profile.frame) == 104, "widening the sidebar gives the profile its original width back");
        CHECK(NSEqualRects(first.back.frame, NSMakeRect(0, 2, 30, 30)) && NSEqualRects(first.forward.frame, NSMakeRect(34, 2, 30, 30)),
              "back sits left of forward, centred in the header row");
        CHECK(NSEqualRects(first.reload.frame, NSMakeRect(6, 6, 30, 30)) && NSEqualRects(first.address.frame, NSMakeRect(41, 6, 1548, 30)),
              "the toolbar closes the gap they leave: reload moves into back's place and the address field widens");

        row.spacing = 2;
        row.detachesHiddenViews = NO;
        NSButton *toggle = [NSButton new];
        toggle.accessibilityLabel = @"Toggle sidebar";
        [toggle.widthAnchor constraintEqualToConstant:34].active = YES;
        [row insertArrangedSubview:toggle atIndex:0];
        NSStackViewVisibilityPriority priority = [row visibilityPriorityForView:toggle];
        toggle.hidden = YES;
        DPSyncSidebarNavigation(window);
        [header layoutSubtreeIfNeeded];
        CHECK(NSMinX([profile convertRect:profile.bounds toView:header]) == 6 && !toggle.superview,
              "AppKit lays the profile at the pinned tabs' inset after the hidden sidebar toggle releases its slot");
        CHECK(NSContainsRect(wrapper.bounds, profile.frame), "the left-aligned profile stays inside its clickable wrapper");
        toggle.hidden = NO;
        DPSyncSidebarNavigation(window);
        [header layoutSubtreeIfNeeded];
        DPSyncSidebarNavigation(window);
        CHECK([row visibilityPriorityForView:toggle] == priority && toggle.superview == row,
              "showing the sidebar toggle restores its original visibility priority");
        CHECK(NSMinX([profile convertRect:profile.bounds toView:row]) >= NSMaxX(toggle.frame),
              "a visible sidebar toggle keeps its click target ahead of the profile");
        [toggle removeFromSuperview];
        [header layoutSubtreeIfNeeded];

        row.frame = NSMakeRect(6, 4, 50, 34);
        DPSyncSidebarNavigation(window);
        CHECK(!Hosted(row) && AtHome(first), "a header too narrow for both arrows keeps them in the toolbar");
        CHECK(DPVerifySidebarNavigation(&DPSidebarNavigation) == nil, "a narrow header with arrows in the toolbar passes verification");
        row.frame = NSMakeRect(6, 4, 234, 34);
        DPSyncSidebarNavigation(window);

        [first layOut];
        CHECK(NSEqualRects(first.back.frame, NSMakeRect(0, 2, 30, 30)) && NSEqualRects(first.forward.frame, NSMakeRect(34, 2, 30, 30)),
              "Dia laying out its toolbar again leaves the buttons in the sidebar");
        CHECK(NSEqualRects(first.reload.frame, NSMakeRect(6, 6, 30, 30)) && NSEqualRects(first.address.frame, NSMakeRect(41, 6, 1548, 30)),
              "Dia laying out its toolbar again keeps the gap closed");
        CHECK(DPVerifySidebarNavigation(&DPSidebarNavigation) == nil, "verify passes while the sidebar shows the buttons");

        DPSyncSidebarNavigation(window);
        CHECK(HostsBar(row, first) && Hosted(row).count == 2, "syncing again changes nothing");

        DPFakeBar *second = NewBar(window);
        first.pane.hidden = YES;
        DPSyncSidebarNavigation(window);
        CHECK(HostsBar(row, second), "switching to another tab's page brings that page's buttons");
        CHECK(AtHome(first), "the previous page gets its own buttons back where Dia put them");

        first.pane.hidden = NO;
        NSTextView *typing = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 100, 100, 20)];
        [first.pane addSubview:typing];
        [window makeFirstResponder:typing];
        DPSyncSidebarNavigation(window);
        CHECK(HostsBar(row, first) && AtHome(second), "in a split, the buttons follow the pane you're in");
        [window makeFirstResponder:nil];
        DPSyncSidebarNavigation(window);
        CHECK(HostsBar(row, first), "with no pane focused, the buttons stay with the pane that had them");
        [typing removeFromSuperview];
        [second.pane removeFromSuperview];

        sidebar.hidden = YES;
        Settle();
        CHECK(!Hosted(row) && row.arrangedSubviews.count == 1 && AtHome(first), "hiding the sidebar gives the toolbar its buttons back");
        sidebar.hidden = NO;
        Settle();
        CHECK(HostsBar(row, first), "showing the sidebar again moves them back");

        [first.pane removeFromSuperview];
        DPSyncSidebarNavigation(window);
        CHECK(!Hosted(row) && AtHome(first), "a page that leaves the window takes its buttons with it");
        [window.contentView addSubview:first.pane];
        DPSyncSidebarNavigation(window);

        DPSidebarNavigation.on = NO;
        CHECK([DPVerifySidebarNavigation(&DPSidebarNavigation) isEqualToString:@"the sidebar keeps the back and forward buttons"],
              "verify catches buttons left in the sidebar after turning the tweak off");
        DPApplySidebarNavigation(&DPSidebarNavigation);
        CHECK(!Hosted(row) && row.arrangedSubviews.count == 1 && AtHome(first), "turning the tweak off puts everything back");
        CHECK(NSEqualRects(profile.frame, NSMakeRect(36, 0, 104, 34)), "turning navigation off restores Dia’s profile button frame");
        CHECK(DPVerifySidebarNavigation(&DPSidebarNavigation) == nil, "verify passes once everything is back");
        DPSidebarNavigation.on = YES;
        CHECK([DPVerifySidebarNavigation(&DPSidebarNavigation) isEqualToString:@"back and forward aren't in the sidebar"],
              "verify catches a sidebar without the buttons while the tweak is on");
        DPApplySidebarNavigation(&DPSidebarNavigation);
        Settle();
        CHECK(HostsBar(row, first), "turning the tweak on moves them in");

        [window close];
        if (failures) {
            printf("%d sidebar-navigation test(s) failed\n", failures);
            return 1;
        }
        printf("all sidebar-navigation tests passed\n");
    }
    return 0;
}
