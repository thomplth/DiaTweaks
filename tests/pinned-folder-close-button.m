#define DPFindViews DPRealFindViews
#import "StdPatch/Views.m"
#undef DPFindViews
#import "StdPatch/Hook.m"
#import "StdPatch/MenuCapture.m"

static NSArray<NSView *> *visibleCells;

NSArray<NSView *> *DPFindViews(const char *name) {
    return strcmp(name, DPDiaTabGroupCell) == 0 ? visibleCells ?: @[] : @[];
}

DPPatch DPPinnedTabCloseButton;

#import "Patches/PinnedTabCloseButton/PinnedFolderCloseButton.m"

@interface DPFakeGroupState : NSObject
@property NSArray *trailingButtons;
@property NSString *displayContext;
@property BOOL isRenaming;
@end
@implementation DPFakeGroupState
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"trailingButtons"]) return self.trailingButtons;
    if ([key isEqualToString:@"displayContext"]) return self.displayContext;
    if ([key isEqualToString:@"isRenaming"]) return @(self.isRenaming);
    return nil;
}
@end

@interface DPFakeGroupModel : NSObject
@property DPFakeGroupState *state;
@end
@implementation DPFakeGroupModel
- (id)safeSwiftValueForKey:(NSString *)key {
    if ([key isEqualToString:@"stateSubject"]) return self;
    if ([key isEqualToString:@"currentValue"]) return self.state;
    return nil;
}
@end

@interface DPMenuRecorder : NSObject
@property NSMutableArray<NSString *> *ran;
@end
@implementation DPMenuRecorder
- (void)run:(NSMenuItem *)item { [self.ran addObject:item.title]; }
@end

@interface _TtC5TabUI16TabGroupCellView : NSView {
@public
    NSView *$__lazy_storage_$_headerContentView;
    NSImageView *$__lazy_storage_$_chevronIconView;
}
@property DPFakeGroupModel *model;
@property NSMenu *contextMenu;
@property int rightClicks;
@property BOOL throwsOnRightClick;
@end
@implementation _TtC5TabUI16TabGroupCellView
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqualToString:@"viewModel"] ? self.model : nil; }
- (void)layout { [super layout]; }
- (void)mouseEntered:(NSEvent *)event {}
- (void)mouseMoved:(NSEvent *)event {}
- (void)mouseExited:(NSEvent *)event {}
- (void)rightMouseDown:(NSEvent *)event {
    self.rightClicks++;
    if (self.throwsOnRightClick) [NSException raise:NSInternalInconsistencyException format:@"Dia threw building the menu"];
    [NSMenu popUpContextMenu:self.contextMenu withEvent:event forView:self];
}
@end

@interface DPPointerWindow : NSWindow
@property NSPoint pointer;
@end
@implementation DPPointerWindow
- (NSPoint)mouseLocationOutsideOfEventStream { return self.pointer; }
@end

static int failures;
#define CHECK(cond, msg) do { if (!(cond)) { printf("FAIL: %s\n", msg); failures++; } } while (0)

static DPMenuRecorder *recorder;
static int shownMenus;

static NSMenu *MenuWith(NSArray<NSString *> *titles) {
    NSMenu *menu = [NSMenu new];
    for (NSString *title in titles) {
        NSMenuItem *item = [menu addItemWithTitle:title action:@selector(run:) keyEquivalent:@""];
        item.target = recorder;
    }
    return menu;
}

static _TtC5TabUI16TabGroupCellView *NewGroup(DPPointerWindow *window, NSRect frame, NSArray *trailing, NSArray<NSString *> *menuTitles) {
    _TtC5TabUI16TabGroupCellView *cell = [[_TtC5TabUI16TabGroupCellView alloc] initWithFrame:frame];
    DPFakeGroupState *state = [DPFakeGroupState new];
    state.trailingButtons = trailing;
    state.displayContext = @"tabSurface(TabUI.TabGroupDisplayContext.TabSurfaceContext.list)";
    cell.model = [DPFakeGroupModel new];
    cell.model.state = state;
    cell->$__lazy_storage_$_headerContentView = [[NSView alloc] initWithFrame:NSMakeRect(6, 0, 234, 38)];
    [cell addSubview:cell->$__lazy_storage_$_headerContentView];
    cell->$__lazy_storage_$_chevronIconView = [NSImageView new];
    cell->$__lazy_storage_$_chevronIconView.contentTintColor = NSColor.systemPinkColor;
    cell.contextMenu = MenuWith(menuTitles);
    [window.contentView addSubview:cell];
    return cell;
}

static NSEvent *Move(void) {
    return [NSEvent mouseEventWithType:NSEventTypeMouseMoved location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil eventNumber:0 clickCount:0 pressure:0];
}

static NSButton *FolderButton(NSView *cell) { return DPGet(cell, &DPFolderButtonKey); }
static BOOL ShowsButton(NSView *cell) { return FolderButton(cell) && !FolderButton(cell).hidden; }

static void PointAt(DPPointerWindow *window, NSView *cell, CGFloat y) {
    window.pointer = [cell convertPoint:NSMakePoint(100, y) toView:nil];
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        recorder = [DPMenuRecorder new];
        recorder.ran = [NSMutableArray new];
        method_setImplementation(class_getClassMethod(NSMenu.class, @selector(popUpContextMenu:withEvent:forView:)),
                                 imp_implementationWithBlock(^(id menus, NSMenu *menu, NSEvent *event, NSView *view) { shownMenus++; }));
        DPInstallFolderButtons();
        DPPinnedTabCloseButton.on = YES;

        DPPointerWindow *window = [[DPPointerWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 600) styleMask:NSWindowStyleMaskTitled
                                                                       backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed = NO;
        NSArray *pinnedMenu = @[ @"Rename…", @"Unpin", @"Separate Tabs", @"Delete" ];
        _TtC5TabUI16TabGroupCellView *folder = NewGroup(window, NSMakeRect(0, 0, 246, 200), @[], pinnedMenu);
        _TtC5TabUI16TabGroupCellView *group = NewGroup(window, NSMakeRect(0, 300, 246, 200), @[ @"delete" ], @[ @"Rename…", @"Pin", @"Close" ]);
        visibleCells = @[ folder, group ];

        PointAt(window, folder, 400);
        [folder layout];
        CHECK(!ShowsButton(folder), "a pinned folder shows no close button until you point at its header");

        PointAt(window, folder, 19);
        [folder mouseEntered:Move()];
        CHECK(ShowsButton(folder), "pointing at a pinned folder's header shows a close button");
        CHECK(FolderButton(folder).superview == folder->$__lazy_storage_$_headerContentView, "the close button sits in the folder's header");
        CHECK(NSEqualRects(FolderButton(folder).frame, NSMakeRect(206, 8, 22, 22)), "the close button sits where Dia puts a group's close button");
        CHECK([FolderButton(folder).contentTintColor isEqual:NSColor.systemPinkColor], "the close button takes the folder's colour");
        CHECK(DPVerifyFolderButtons(YES) == nil, "verify passes while the hovered folder shows its close button");

        PointAt(window, folder, 60);
        [folder mouseMoved:Move()];
        CHECK(!ShowsButton(folder), "pointing at a tab inside the folder hides the close button");
        PointAt(window, folder, 19);
        [folder mouseMoved:Move()];
        CHECK(ShowsButton(folder), "pointing back at the header shows the close button again");
        PointAt(window, folder, 400);
        [folder mouseExited:Move()];
        CHECK(!ShowsButton(folder), "leaving the folder hides the close button");

        PointAt(window, folder, 19);
        [folder mouseEntered:Move()];
        PointAt(window, folder, 60);
        DPHeaderHover *hover = DPGet(folder->$__lazy_storage_$_headerContentView, &DPHeaderHoverKey);
        [hover mouseExited:Move()];
        CHECK(!ShowsButton(folder), "leaving the header for a tab inside the folder hides the close button");

        PointAt(window, group, 19);
        [group mouseEntered:Move()];
        CHECK(!ShowsButton(group), "an unpinned group keeps only Dia's own close button");

        PointAt(window, folder, 19);
        folder.model.state.isRenaming = YES;
        [folder layout];
        CHECK(!ShowsButton(folder), "a folder being renamed shows no close button");
        folder.model.state.isRenaming = NO;
        [folder layout];

        DPPinnedTabCloseButton.on = NO;
        CHECK([DPVerifyFolderButtons(NO) isEqualToString:@"pinned folder keeps its close button"], "verify catches a close button left after turning the tweak off");
        DPSyncFolderButtons();
        CHECK(!ShowsButton(folder), "turning the tweak off removes the folder's close button");
        CHECK(DPVerifyFolderButtons(NO) == nil, "verify passes once the tweak is off and the button gone");
        CHECK([DPVerifyFolderButtons(YES) isEqualToString:@"hovered pinned folder has no close button"], "verify catches a hovered folder without a close button");
        DPPinnedTabCloseButton.on = YES;
        DPSyncFolderButtons();

        [FolderButton(folder) performClick:nil];
        CHECK([recorder.ran isEqualToArray:@[ @"Delete" ]], "clicking the close button runs the folder's Delete");
        CHECK(folder.rightClicks == 1, "the folder's menu is built once, without being shown");

        [recorder.ran removeAllObjects];
        folder.contextMenu = MenuWith(@[ @"Rename…", @"Pin", @"Close" ]);
        CHECK(!DPDeleteFolder(folder) && !recorder.ran.count, "a group whose menu offers no Unpin and Delete is never deleted");
        folder.contextMenu = MenuWith(pinnedMenu);
        [folder.contextMenu itemWithTitle:@"Delete"].hidden = YES;
        CHECK(!DPDeleteFolder(folder) && !recorder.ran.count, "a hidden Delete item is never run");

        folder.contextMenu = MenuWith(pinnedMenu);
        folder.throwsOnRightClick = YES;
        @try {
            DPDeleteFolder(folder);
        } @catch (NSException *exception) {
        }
        folder.throwsOnRightClick = NO;
        int shownBefore = shownMenus;
        [folder rightMouseDown:Move()];
        CHECK(shownMenus == shownBefore + 1, "a context menu still shows after Dia throws while the folder's menu is being captured");

        DPPinnedTabCloseButton.on = NO;
        folder.contextMenu = MenuWith(pinnedMenu);
        [FolderButton(folder) performClick:nil];
        CHECK(!recorder.ran.count, "a leftover close button does nothing once the tweak is off");

        if (failures) {
            printf("%d pinned-folder-close-button test(s) failed\n", failures);
            return 1;
        }
        printf("all pinned-folder-close-button tests passed\n");
    }
    return 0;
}
