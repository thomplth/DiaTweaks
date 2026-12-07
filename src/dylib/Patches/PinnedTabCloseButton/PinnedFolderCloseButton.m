#import "Patches/PinnedTabCloseButton/PinnedTabs.h"

static char DPFolderButtonKey, DPHeaderHoverKey;
static BOOL DPCapturingMenu;
static NSMenu *DPCapturedMenu;

@interface DPFolderCloseTarget : NSObject
@end

// ARCUI.HoverableButton's init(frame:) traps, so draw its hover highlight here.
@interface DPFolderCloseButton : NSButton
@end

@implementation DPFolderCloseButton
- (void)updateTrackingAreas {
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                       options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInActiveApp | NSTrackingInVisibleRect
                                                         owner:self userInfo:nil]];
    [super updateTrackingAreas];
}
- (void)showHover:(BOOL)hovered {
    self.wantsLayer = YES;
    self.layer.cornerRadius = 6;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.backgroundColor = hovered ? [NSColor.labelColor colorWithAlphaComponent:0.08].CGColor : nil;
}
- (void)mouseEntered:(NSEvent *)event { [self showHover:YES]; }
- (void)mouseExited:(NSEvent *)event { [self showHover:NO]; }
- (void)viewDidHide { [self showHover:NO]; }
@end

static NSView *DPFolderHeader(NSView *cell) {
    void **slot = DPIvar(cell, "$__lazy_storage_$_headerContentView");
    id header = slot && *slot ? (__bridge id)*slot : nil;
    return [header isKindOfClass:NSView.class] ? header : nil;
}

static id DPGroupState(NSView *cell) {
    return DPSwiftValue(DPSwiftValue(DPSwiftValue(cell, @"viewModel"), @"stateSubject"), @"currentValue");
}

// Dia gives every unpinned group a trailing delete button and pinned folders none.
static BOOL DPIsPinnedFolder(NSView *cell) {
    id state = DPGroupState(cell);
    id trailing = DPSwiftValue(state, @"trailingButtons");
    return [trailing isKindOfClass:NSArray.class] && ![trailing count]
        && [[DPSwiftValue(state, @"displayContext") description] containsString:@"list"]
        && ![DPSwiftValue(state, @"isRenaming") boolValue];
}

static BOOL DPPointerOn(NSView *view) {
    NSWindow *window = view.window;
    if (!window || view.isHiddenOrHasHiddenAncestor) return NO;
    return NSPointInRect([view convertPoint:window.mouseLocationOutsideOfEventStream fromView:nil], view.bounds);
}

static NSColor *DPFolderTint(NSView *cell) {
    void **slot = DPIvar(cell, "$__lazy_storage_$_chevronIconView");
    id chevron = slot && *slot ? (__bridge id)*slot : nil;
    return [chevron isKindOfClass:NSImageView.class] ? [chevron contentTintColor] : nil;
}

static void DPSyncFolderButton(NSView *cell);

@interface DPHeaderHover : NSObject
@property(weak) NSView *cell;
@end

@implementation DPHeaderHover
- (void)mouseEntered:(NSEvent *)event { if (self.cell) DPSyncFolderButton(self.cell); }
- (void)mouseExited:(NSEvent *)event { if (self.cell) DPSyncFolderButton(self.cell); }
@end

// The cell's own tracking misses the pointer leaving the header for a tab inside the folder, leaving the button up.
static void DPTrackHeader(NSView *cell, NSView *header) {
    DPHeaderHover *hover = DPGet(header, &DPHeaderHoverKey);
    if (hover) return (void)(hover.cell = cell);
    hover = [DPHeaderHover new];
    hover.cell = cell;
    DPSet(header, &DPHeaderHoverKey, hover);
    NSTrackingAreaOptions options = NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect;
    [header addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:options owner:hover userInfo:nil]];
}

static NSButton *DPMakeFolderButton(void) {
    static DPFolderCloseTarget *target;
    if (!target) target = [DPFolderCloseTarget new];
    NSButton *button = [[DPFolderCloseButton alloc] initWithFrame:NSMakeRect(0, 0, 22, 22)];
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular];
    button.image = [[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Delete"] imageWithSymbolConfiguration:config];
    button.bordered = NO;
    button.imagePosition = NSImageOnly;
    button.alphaValue = 0.8;
    button.target = target;
    button.action = @selector(deleteFolder:);
    return button;
}

static void DPSyncFolderButton(NSView *cell) {
    NSView *header = DPFolderHeader(cell);
    NSButton *button = DPGet(cell, &DPFolderButtonKey);
    if (!DPPinnedTabCloseButton.on || !header) {
        if (button && !button.hidden) button.hidden = YES;
        return;
    }
    DPTrackHeader(cell, header);
    BOOL show = DPPointerOn(header) && DPIsPinnedFolder(cell);
    if (show) {
        if (!button) DPSet(cell, &DPFolderButtonKey, button = DPMakeFolderButton());
        if (button.superview != header) [header addSubview:button];
        NSSize size = header.bounds.size;
        NSRect frame = NSMakeRect(size.width - 28, round((size.height - 22) / 2), 22, 22);
        if (!NSEqualRects(button.frame, frame)) button.frame = frame;
        button.contentTintColor = DPFolderTint(cell) ?: NSColor.secondaryLabelColor;
    }
    if (button && button.hidden == show) button.hidden = !show;
}

// Dia builds a folder's context menu only on a right click, then shows it at once.
static NSMenu *DPFolderMenu(NSView *cell) {
    NSView *header = DPFolderHeader(cell) ?: cell;
    NSPoint point = [header convertPoint:NSMakePoint(NSMidX(header.bounds), NSMidY(header.bounds)) toView:nil];
    NSEvent *click = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:point modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                    windowNumber:cell.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    DPCapturedMenu = nil;
    DPCapturingMenu = YES;
    [cell rightMouseDown:click];
    DPCapturingMenu = NO;
    NSMenu *menu = DPCapturedMenu;
    DPCapturedMenu = nil;
    return menu;
}

static BOOL DPDeleteFolder(NSView *cell) {
    NSMenu *menu = DPFolderMenu(cell);
    NSMenuItem *item = [menu itemWithTitle:@"Delete"];
    if (!item || item.hidden || !item.enabled || ![menu itemWithTitle:@"Unpin"]) return NO;
    [menu performActionForItemAtIndex:[menu indexOfItem:item]];
    return YES;
}

@implementation DPFolderCloseTarget
- (void)deleteFolder:(NSButton *)sender {
    NSView *cell = sender.superview;
    while (cell && !DPIsKind(cell, DPDiaTabGroupCell)) cell = cell.superview;
    if (cell && DPPinnedTabCloseButton.on) DPDeleteFolder(cell);
}
@end

static void DPMenu_popUpContextMenu(id self, SEL _cmd, NSMenu *menu, NSEvent *event, NSView *view) {
    if (DPCapturingMenu) {
        DPCapturedMenu = menu;
        return;
    }
    DPCallOriginal(DPMenu_popUpContextMenu, self, menu, event, view);
}

static BOOL DPMenu_popUpPositioning(NSMenu *self, SEL _cmd, NSMenuItem *item, NSPoint location, NSView *view) {
    if (DPCapturingMenu) {
        DPCapturedMenu = self;
        return NO;
    }
    return DPCallOriginal(DPMenu_popUpPositioning, self, item, location, view);
}

static void DPGroupCell_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPGroupCell_layout, self);
    DPSyncFolderButton(self);
}

static void DPGroupCell_mouseEntered(NSView *self, SEL _cmd, NSEvent *event) {
    DPCallOriginal(DPGroupCell_mouseEntered, self, event);
    DPSyncFolderButton(self);
}

static void DPGroupCell_mouseMoved(NSView *self, SEL _cmd, NSEvent *event) {
    DPCallOriginal(DPGroupCell_mouseMoved, self, event);
    DPSyncFolderButton(self);
}

static void DPGroupCell_mouseExited(NSView *self, SEL _cmd, NSEvent *event) {
    DPCallOriginal(DPGroupCell_mouseExited, self, event);
    DPSyncFolderButton(self);
}

void DPSyncFolderButtons(void) {
    for (NSView *cell in DPFindViews(DPDiaTabGroupCell)) DPSyncFolderButton(cell);
}

NSString *DPVerifyFolderButtons(BOOL on) {
    for (NSView *cell in DPFindViews(DPDiaTabGroupCell)) {
        NSButton *button = DPGet(cell, &DPFolderButtonKey);
        BOOL shown = button && !button.hidden;
        NSView *header = DPFolderHeader(cell);
        if (on && !shown && header && DPIsPinnedFolder(cell) && DPPointerOn(header)) return @"hovered pinned folder has no close button";
        if (!on && shown) return @"pinned folder keeps its close button";
    }
    return nil;
}

void DPInstallFolderButtons(void) {
    DPHookClass(object_getClass(NSMenu.class), @selector(popUpContextMenu:withEvent:forView:), (IMP)DPMenu_popUpContextMenu);
    DPHookClass(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), (IMP)DPMenu_popUpPositioning);
    DPHook(DPDiaTabGroupCell, @selector(layout), (IMP)DPGroupCell_layout);
    DPHook(DPDiaTabGroupCell, @selector(mouseEntered:), (IMP)DPGroupCell_mouseEntered);
    DPHook(DPDiaTabGroupCell, @selector(mouseMoved:), (IMP)DPGroupCell_mouseMoved);
    DPHook(DPDiaTabGroupCell, @selector(mouseExited:), (IMP)DPGroupCell_mouseExited);
}
