#import "Settings.h"
#include <mach/vm_map.h>

extern const uintptr_t objc_debug_isa_class_mask;

static char DPSettingsKey, DPShownSettingsKey, DPSearchItemKey;

// Dia's cell lookup traps past its own rows, so it never sees our indexes.
typedef NS_ENUM(NSInteger, DPSidebarRow) { DPDiaRow = -1, DPDividerRow, DPHomeRow, DPPatchesRow, DPOurRowCount };

static DPSidebarRow DPOurRow(NSTableView *table, NSInteger row) {
    NSInteger ours = row - (table.numberOfRows - DPOurRowCount);
    return row >= 0 && ours >= 0 ? ours : DPDiaRow;
}

static BOOL DPIsRegisteredClass(const void *candidate) {
    if (!candidate) return NO;
    static CFMutableSetRef known;
    if (known && CFSetContainsValue(known, candidate)) return YES;
    if (known) CFRelease(known);
    known = CFSetCreateMutable(NULL, 0, NULL);
    unsigned int count = 0;
    Class *classes = objc_copyClassList(&count);
    for (unsigned int i = 0; i < count; i++) CFSetAddValue(known, (__bridge const void *)classes[i]);
    free(classes);
    return CFSetContainsValue(known, candidate);
}

// The pane's toolbar items live in a raw Swift ivar: retaining an unmapped word or struct pointer would crash before @try.
static NSArray *DPDiaPaneItems(id delegate) {
    void **slot = DPIvar(delegate, "paneToolbarItems");
    uintptr_t ptr = slot ? (uintptr_t)*slot : 0;
    if (ptr < 0x100000000ULL || (ptr & 0xC000000000000007ULL)) return nil;
    uintptr_t isa = 0;
    vm_size_t read = 0;
    if (vm_read_overwrite(mach_task_self(), (vm_address_t)ptr, sizeof isa, (vm_address_t)&isa, &read) != KERN_SUCCESS || read != sizeof isa)
        return nil;
    const void *rawCls = (const void *)(isa & objc_debug_isa_class_mask);
    if (!DPIsRegisteredClass(rawCls)) return nil;
    const char *name = class_getName((__bridge Class)rawCls);
    if (!name || !strstr(name, "Array")) return nil;
    @try {
        id raw = (__bridge id)(void *)ptr;
        return [raw isKindOfClass:NSArray.class] ? raw : nil;
    } @catch (NSException *exception) {
        return nil;
    }
}

static void DPRemoveDiaPaneItems(NSToolbar *toolbar) {
    NSArray *raw = DPDiaPaneItems(toolbar.delegate);
    if (!raw) return;
    NSMutableSet *identifiers = [NSMutableSet set];
    for (id item in raw) {
        id identifier = DPValueForKey(item, @"itemIdentifier");
        if ([identifier isKindOfClass:NSString.class]) [identifiers addObject:identifier];
    }
    for (NSInteger i = toolbar.items.count - 1; i >= 0; i--)
        if ([identifiers containsObject:toolbar.items[i].itemIdentifier]) [toolbar removeItemAtIndex:i];
}

@interface DPWindowSnapshot : NSObject
@property (nonatomic) NSWindowStyleMask mask;
@property (nonatomic) NSWindowCollectionBehavior behavior;
@property (nonatomic) NSSize minSize, maxSize;
@property (nonatomic) CGFloat height;
@property (nonatomic) BOOL zoomEnabled;
@end

@implementation DPWindowSnapshot
+ (instancetype)of:(NSWindow *)window {
    DPWindowSnapshot *snapshot = [self new];
    snapshot.mask = window.styleMask;
    snapshot.behavior = window.collectionBehavior;
    snapshot.minSize = window.contentMinSize;
    snapshot.maxSize = window.contentMaxSize;
    snapshot.height = window.frame.size.height;
    snapshot.zoomEnabled = [window standardWindowButton:NSWindowZoomButton].enabled;
    return snapshot;
}

- (void)restore:(NSWindow *)window {
    NSRect frame = window.frame;
    window.styleMask = self.mask;
    window.collectionBehavior = self.behavior;
    window.contentMinSize = self.minSize;
    window.contentMaxSize = self.maxSize;
    [window standardWindowButton:NSWindowZoomButton].enabled = self.zoomEnabled;
    [window setFrame:NSMakeRect(frame.origin.x, NSMaxY(frame) - self.height, frame.size.width, self.height) display:YES];
}
@end

@interface DPSettings : NSObject
@property (nonatomic, weak) NSTableView *table;
@property (nonatomic, weak) NSClipView *watchedClip;
@property (nonatomic, weak) NSTextField *title;
@property (nonatomic, copy) NSString *originalTitle, *shownTitle;
@property (nonatomic, strong) DPPaneView *home, *patches;
@property (nonatomic, weak) DPPaneView *shown;
@property (nonatomic) DPWindowSnapshot *beforeResizing;
@property (nonatomic) NSNumber *backEnabledBeforeBorrowing;
@property (nonatomic) CGFloat dividerHeight;
@end

static CGFloat const DPDividerMinHeight = 17;

@implementation DPSettings

+ (DPSettings *)forTable:(NSTableView *)table {
    DPSettings *settings = DPGet(table, &DPSettingsKey);
    if (settings) return settings;
    settings = [DPSettings new];
    settings.table = table;
    settings.dividerHeight = DPDividerMinHeight;
    DPSet(table, &DPSettingsKey, settings);
    return settings;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (CGFloat)fittedDividerHeight {
    NSTableView *table = self.table;
    NSClipView *clip = table.enclosingScrollView.contentView;
    if (!clip || table.numberOfRows < DPOurRowCount) return DPDividerMinHeight;
    if (self.watchedClip != clip) {
        [NSNotificationCenter.defaultCenter removeObserver:self];
        self.watchedClip = clip;
        clip.postsFrameChangedNotifications = clip.postsBoundsChangedNotifications = YES;
        for (NSNotificationName name in @[NSViewFrameDidChangeNotification, NSViewBoundsDidChangeNotification])
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(fitDivider) name:name object:clip];
    }
    CGFloat others = 0;
    id<NSTableViewDelegate> delegate = table.delegate;
    for (NSInteger row = 0; row < table.numberOfRows; row++)
        if (DPOurRow(table, row) != DPDividerRow) others += [delegate tableView:table heightOfRow:row] + table.intercellSpacing.height;
    CGFloat spare = NSHeight(clip.bounds) - clip.contentInsets.top - clip.contentInsets.bottom - others - 12;
    return self.dividerHeight = MAX(DPDividerMinHeight, floor(spare));
}

- (void)fitDivider {
    NSInteger divider = self.table.numberOfRows - DPOurRowCount + DPDividerRow;
    if (divider < 0) return;
    CGFloat before = self.dividerHeight;
    if ([self fittedDividerHeight] == before) return;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0;
        [self.table noteHeightOfRowsWithIndexesChanged:[NSIndexSet indexSetWithIndex:divider]];
    }];
}

- (DPPaneView *)paneFor:(DPSidebarRow)row {
    if (row == DPHomeRow) return self.home ?: (self.home = [[DPPaneView alloc] initWithTitle:@"Home" content:[DPHomeView new]]);
    if (row == DPPatchesRow) return self.patches ?: (self.patches = [[DPPaneView alloc] initWithTitle:@"Patches" content:[DPOverviewView new]]);
    return nil;
}

- (BOOL)isPrepared:(DPSidebarRow)row {
    return (row == DPHomeRow ? self.home : self.patches).superview != nil;
}

- (void)preparePane:(DPPaneView *)pane {
    NSViewController *controller = self.table.window.contentViewController;
    NSView *detail = [controller isKindOfClass:NSSplitViewController.class] ? ((NSSplitViewController *)controller).splitViewItems.lastObject.viewController.view : nil;
    if (!detail || pane.superview == detail) return;
    pane.hidden = YES;
    pane.frame = detail.bounds;
    pane.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [detail addSubview:pane positioned:NSWindowAbove relativeTo:nil];
    [pane layoutSubtreeIfNeeded];
}

- (void)showPane:(DPPaneView *)pane {
    NSWindow *window = self.table.window;
    [self preparePane:pane];
    if (!pane.superview || pane == self.shown) return;
    [self closeShownPane];
    pane.hidden = NO;
    if ([pane.content respondsToSelector:@selector(refresh)]) [pane.content refresh];
    self.shown = pane;
    DPSet(window, &DPShownSettingsKey, self);
    __weak DPSettings *weakSelf = self;
    pane.titleChanged = ^(NSString *title, BOOL canGoBack) {
        if (title) weakSelf.title.stringValue = weakSelf.shownTitle = title;
        [weakSelf borrowBack:canGoBack];
    };
    [self allowResizing:YES];

    NSToolbar *toolbar = window.toolbar;
    DPRemoveDiaPaneItems(toolbar);
    if (pane.searchItem) {
        DPSet(toolbar, &DPSearchItemKey, pane.searchItem);
        [toolbar insertItemWithItemIdentifier:NSToolbarFlexibleSpaceItemIdentifier atIndex:toolbar.items.count];
        [toolbar insertItemWithItemIdentifier:DPSearchItemIdentifier atIndex:toolbar.items.count];
    }

    for (NSToolbarItem *item in toolbar.items)
        if ([item.itemIdentifier isEqualToString:@"PreferencesPaneTitle"]) {
            self.title = (NSTextField *)DPFindView(item.view, ^BOOL(NSView *v) { return [v isKindOfClass:NSTextField.class]; });
            break;
        }
    self.originalTitle = self.title.stringValue;
    if (pane.title) self.title.stringValue = self.shownTitle = pane.title;
}

- (void)hidePane {
    [self closeShownPane];
    [self allowResizing:NO];
}

- (void)closeShownPane {
    DPPaneView *pane = self.shown;
    if (!pane) return;
    pane.hidden = YES;
    NSToolbar *toolbar = self.table.window.toolbar;
    NSUInteger index = pane.searchItem ? [toolbar.items indexOfObject:pane.searchItem] : NSNotFound;
    if (index != NSNotFound) {
        [toolbar removeItemAtIndex:index];
        if (index > 0 && index - 1 < toolbar.items.count && [toolbar.items[index - 1].itemIdentifier isEqualToString:NSToolbarFlexibleSpaceItemIdentifier])
            [toolbar removeItemAtIndex:index - 1];
    }
    DPSet(toolbar, &DPSearchItemKey, nil);
    BOOL restoreTitle = self.originalTitle && [self.title.stringValue isEqualToString:self.shownTitle];
    pane.titleChanged = nil;
    [self borrowBack:NO];
    [pane reset];
    self.shown = nil;
    NSWindow *window = self.table.window;
    if (DPGet(window, &DPShownSettingsKey) == self) DPSet(window, &DPShownSettingsKey, nil);
    if (restoreTitle) self.title.stringValue = self.originalTitle;
    self.title = nil;
    self.originalTitle = nil;
    self.shownTitle = nil;
}

- (void)borrowBack:(BOOL)borrow {
    if (borrow == (self.backEnabledBeforeBorrowing != nil)) return;
    NSToolbarItem *back = [self backItem];
    if (borrow) {
        self.backEnabledBeforeBorrowing = @(back.enabled);
        back.enabled = YES;
        return;
    }
    back.enabled = self.backEnabledBeforeBorrowing.boolValue;
    self.backEnabledBeforeBorrowing = nil;
}

- (NSToolbarItem *)backItem {
    for (NSToolbarItem *item in self.table.window.toolbar.items)
        if ([item.itemIdentifier isEqualToString:@"PreferencesNavigateBack"]) return item;
    return nil;
}

- (void)allowResizing:(BOOL)allow {
    NSWindow *window = self.table.window;
    if (!window || allow == (self.beforeResizing != nil)) return;
    if (allow) {
        self.beforeResizing = [DPWindowSnapshot of:window];
        CGFloat width = window.contentLayoutRect.size.width;
        window.styleMask |= NSWindowStyleMaskResizable;
        window.collectionBehavior = (window.collectionBehavior & ~NSWindowCollectionBehaviorFullScreenPrimary) | NSWindowCollectionBehaviorFullScreenNone;
        [window standardWindowButton:NSWindowZoomButton].enabled = NO;
        window.contentMinSize = NSMakeSize(width, 400);
        window.contentMaxSize = NSMakeSize(width, CGFLOAT_MAX);
        return;
    }
    [self.beforeResizing restore:window];
    self.beforeResizing = nil;
}
@end

static NSView *DPDividerCell(NSTableView *table) {
    NSTableCellView *cell = [table makeViewWithIdentifier:@"DiaPatchesDivider" owner:nil];
    if (cell) return cell;
    cell = [NSTableCellView new];
    cell.identifier = @"DiaPatchesDivider";
    NSBox *line = [NSBox new];
    line.boxType = NSBoxSeparator;
    line.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:line];
    [NSLayoutConstraint activateConstraints:@[
        [line.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:8],
        [line.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-8],
        [line.bottomAnchor constraintEqualToAnchor:cell.bottomAnchor constant:-floor(DPDividerMinHeight / 2)],
    ]];
    return cell;
}

static NSTableCellView *DPPlainLinkCell(void) {
    NSTableCellView *cell = [NSTableCellView new];
    NSImageView *image = [NSImageView new];
    NSTextField *text = [NSTextField labelWithString:@""];
    text.lineBreakMode = NSLineBreakByTruncatingTail;
    for (NSView *view in @[ image, text ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [cell addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [image.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:8],
        [image.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [image.widthAnchor constraintEqualToConstant:16],
        [image.heightAnchor constraintEqualToConstant:16],
        [text.leadingAnchor constraintEqualToAnchor:image.trailingAnchor constant:6],
        [text.trailingAnchor constraintLessThanOrEqualToAnchor:cell.trailingAnchor constant:-8],
        [text.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
    cell.imageView = image;
    cell.textField = text;
    return cell;
}

static NSView *DPLinkCell(NSTableView *table, NSString *title, NSString *symbol) {
    NSString *identifier = [@"DiaPatchesCell." stringByAppendingString:title];
    NSTableCellView *cell = [table makeViewWithIdentifier:identifier owner:nil];
    if (cell) return cell;
    cell = [objc_getClass(DPDiaSettingsSidebarCell) new] ?: DPPlainLinkCell();
    cell.identifier = identifier;
    cell.textField.stringValue = title;
    cell.imageView.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:title];
    return cell;
}

static NSInteger DPSidebar_numberOfRows(id self, SEL _cmd, NSTableView *table) {
    return DPCallOriginal(DPSidebar_numberOfRows, self, table) + DPOurRowCount;
}

static NSView *DPSidebar_viewForRow(id self, SEL _cmd, NSTableView *table, NSTableColumn *column, NSInteger row) {
    DPSidebarRow ours = DPOurRow(table, row);
    if (ours == DPDiaRow) return DPCallOriginal(DPSidebar_viewForRow, self, table, column, row);
    DPSettings *settings = [DPSettings forTable:table];
    if (ours == DPDividerRow) return DPDividerCell(table);
    if (![settings isPrepared:ours]) dispatch_async(dispatch_get_main_queue(), ^{ [settings preparePane:[settings paneFor:ours]]; });
    return ours == DPHomeRow ? DPLinkCell(table, @"Home", @"house") : DPLinkCell(table, @"Patches", @"wand.and.stars");
}

static void DPSidebar_selectionDidChange(id self, SEL _cmd, NSNotification *notification) {
    NSTableView *table = notification.object;
    DPSettings *settings = [DPSettings forTable:table];
    DPPaneView *pane = [settings paneFor:DPOurRow(table, table.selectedRow)];
    if (pane) return [settings showPane:pane];
    [settings hidePane];
    DPCallOriginal(DPSidebar_selectionDidChange, self, notification);
}

// Dia 1.63 answers these itself and takes our rows for its group gaps; before that the answers are ours alone.
static BOOL DPDiaAnswers(id self, SEL sel, IMP ours) { return DPDiaIMP(object_getClass(self), sel) != ours; }

static BOOL DPSidebar_shouldSelectRow(id self, SEL _cmd, NSTableView *table, NSInteger row) {
    DPSidebarRow ours = DPOurRow(table, row);
    if (ours != DPDiaRow) return ours != DPDividerRow;
    if (!DPDiaAnswers(self, _cmd, (IMP)DPSidebar_shouldSelectRow)) return YES;
    return DPCallOriginal(DPSidebar_shouldSelectRow, self, table, row);
}

static CGFloat DPSidebar_heightOfRow(id self, SEL _cmd, NSTableView *table, NSInteger row) {
    DPSidebarRow ours = DPOurRow(table, row);
    if (ours == DPDividerRow) return [[DPSettings forTable:table] fittedDividerHeight];
    if (ours != DPDiaRow || !DPDiaAnswers(self, _cmd, (IMP)DPSidebar_heightOfRow)) return table.rowHeight;
    return DPCallOriginal(DPSidebar_heightOfRow, self, table, row);
}

static NSTableRowView *DPSidebar_rowViewForRow(id self, SEL _cmd, NSTableView *table, NSInteger row) {
    return DPOurRow(table, row) == DPDiaRow ? DPCallOriginal(DPSidebar_rowViewForRow, self, table, row) : nil;
}

static NSToolbarItem *DPSettings_toolbarItem(id self, SEL _cmd, NSToolbar *toolbar, NSToolbarItemIdentifier identifier, BOOL willInsert) {
    if ([identifier isEqualToString:DPSearchItemIdentifier]) return DPGet(toolbar, &DPSearchItemKey);
    return DPCallOriginal(DPSettings_toolbarItem, self, toolbar, identifier, willInsert);
}

static void DPSettings_handleBack(id self, SEL _cmd) {
    for (NSWindow *window in NSApp.windows) {
        if (window.toolbar.delegate != self && window.contentViewController != self) continue;
        DPSettings *settings = DPGet(window, &DPShownSettingsKey);
        if (settings.shown.showsPage) return [settings.shown goBack];
    }
    DPCallOriginal(DPSettings_handleBack, self);
}

static NSEvent *DPSettings_findKey(NSEvent *event) {
    DPSettings *settings = DPGet(event.window, &DPShownSettingsKey);
    DPPaneView *pane = settings.shown;
    NSSearchToolbarItem *item = pane.searchItem;
    if (!item || pane.hidden || event.window != pane.window || !event.window.isKeyWindow || DPShortcutRecording()) return event;
    NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask & ~(NSEventModifierFlagCapsLock | NSEventModifierFlagNumericPad);
    if (mods != NSEventModifierFlagCommand || !DPEventIsKey(event, @"f")) return event;
    [item beginSearchInteraction];
    [item.searchField selectText:nil];
    return nil;
}

static void DPAnswerForSidebar(SEL sel, IMP imp) {
    Class cls = objc_getClass(DPDiaSettingsSidebar);
    if (class_getInstanceMethod(cls, sel)) return DPHookClass(cls, sel, imp);
    class_addMethod(cls, sel, imp, protocol_getMethodDescription(@protocol(NSTableViewDelegate), sel, NO, YES).types);
}

void DPInstallSettings(void) {
    DPInstallPreviews();
    if (!objc_getClass(DPDiaSettingsSidebar)) return;
    DPHook(DPDiaSettingsController, @selector(handleBack), (IMP)DPSettings_handleBack);
    DPHook(DPDiaSettingsSidebar, @selector(numberOfRowsInTableView:), (IMP)DPSidebar_numberOfRows);
    DPHook(DPDiaSettingsSidebar, @selector(tableView:viewForTableColumn:row:), (IMP)DPSidebar_viewForRow);
    DPHook(DPDiaSettingsSidebar, @selector(tableViewSelectionDidChange:), (IMP)DPSidebar_selectionDidChange);
    DPAnswerForSidebar(@selector(tableView:shouldSelectRow:), (IMP)DPSidebar_shouldSelectRow);
    DPAnswerForSidebar(@selector(tableView:heightOfRow:), (IMP)DPSidebar_heightOfRow);
    if (class_getInstanceMethod(objc_getClass(DPDiaSettingsSidebar), @selector(tableView:rowViewForRow:)))
        DPHook(DPDiaSettingsSidebar, @selector(tableView:rowViewForRow:), (IMP)DPSidebar_rowViewForRow);
    DPHook(DPDiaSettingsController, @selector(toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar:), (IMP)DPSettings_toolbarItem);
    [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) { return DPSettings_findKey(event); }];
}
