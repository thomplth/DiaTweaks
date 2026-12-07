#import "HideSetupSuggestions.h"

// AppKit rejects a row height of 0 or less from tableView:heightOfRow: on current macOS, so a collapsed row keeps a sliver
// far below a pixel, which no one sees and the table still lays out.
static const CGFloat DPCollapsedRowHeight = 0.001;

// Set while reading a row's real height back through the delegate, which lands in the heightOfRow: hook below again.
static BOOL gReadingOriginalRowHeight;

static char DPHiddenRowsKey, DPRowCountKey, DPNotingKey, DPHidByUsKey, DPDiaHiddenKey;

static NSSet<NSString *> *DPOnboardingTitles(void) {
    static NSSet<NSString *> *titles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        titles = [NSSet setWithArray:@[ @"Upgrade Chat", @"Import from another browser", @"Import passwords", @"Sign in to Google Calendar" ]];
    });
    return titles;
}

static NSSet<NSString *> *DPOnboardingSubtitles(void) {
    static NSSet<NSString *> *subtitles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        subtitles = [NSSet setWithArray:@[
            @"— Connect your tools to get more from Chat",
            @"— Connect your tools to get a morning brief of everything you missed",
            @"— Connect Slack to get a morning brief of everything you missed",
            @"— Unlock meeting reminders",
            @"— Stay logged in to your sites",
            @"— Bring over your passwords, history and more",
        ]];
    });
    return subtitles;
}

static NSString *DPTitleIn(NSView *cell) {
    NSView *title = DPFindView(cell, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaSuggestionTitle); });
    NSTextField *label = (NSTextField *)DPFindView(title, ^BOOL(NSView *view) {
        return [view isKindOfClass:NSTextField.class] && ((NSTextField *)view).stringValue.length > 0;
    });
    return [label.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static BOOL DPIsSetupSuggestion(NSView *cell) {
    if (!DPIsKind(cell, DPDiaSuggestionCell)) return NO;
    NSString *title = DPTitleIn(cell);
    if (title.length > 0 && [DPOnboardingTitles() containsObject:title]) return YES;
    NSView *titleBox = DPFindView(cell, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaSuggestionTitle); });
    return DPFindView(cell, ^BOOL(NSView *view) {
        if (![view isKindOfClass:NSTextField.class] || (titleBox && [view isDescendantOf:titleBox])) return NO;
        NSString *sub = [((NSTextField *)view).stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        return sub.length > 0 && [DPOnboardingSubtitles() containsObject:sub];
    }) != nil;
}

// Collapsed rows, so a row Dia reuses for a real suggestion is never left at zero height.
static NSMutableIndexSet *DPHiddenRows(NSTableView *table) {
    NSMutableIndexSet *rows = DPGet(table, &DPHiddenRowsKey);
    if (rows && [DPGet(table, &DPRowCountKey) integerValue] == table.numberOfRows) return rows;
    rows = [NSMutableIndexSet indexSet];
    DPSet(table, &DPHiddenRowsKey, rows);
    DPSet(table, &DPRowCountKey, @(table.numberOfRows));
    return rows;
}

static void DPForgetHiddenRows(NSTableView *table) {
    DPSet(table, &DPHiddenRowsKey, nil);
    DPSet(table, &DPRowCountKey, nil);
}

static void DPMarkCommandBarNeedsLayout(NSView *view) {
    for (NSView *up = view.superview; up; up = up.superview) {
        if (DPIsKind(up, DPDiaCommandBar)) {
            up.needsLayout = YES;
            break;
        }
        if (DPIsKind(up, DPDiaAssistantPanel) || DPIsKind(up, DPDiaPopover)) break;
    }
}

static void DPNoteRows(NSTableView *table) {
    if ([DPGet(table, &DPNotingKey) boolValue]) return;
    DPSet(table, &DPNotingKey, @YES);
    dispatch_async(dispatch_get_main_queue(), ^{
        DPSet(table, &DPNotingKey, nil);
        NSInteger count = table.numberOfRows;
        if (count > 0) [table noteHeightOfRowsWithIndexesChanged:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)count)]];
        DPMarkCommandBarNeedsLayout(table);
    });
}

// What Dia has in `row` right now: its suggestion cell, any other view it holds there, or nil while the row has none.
// Asking the table for a row view (viewAtColumn:row:makeIfNecessary:, rowViewAtRow:makeIfNecessary:) from inside
// tableView:heightOfRow: throws, even for a row it already has, so this reads the row views the table holds instead.
static NSView *DPViewInRow(NSTableView *table, NSInteger row) {
    for (NSView *rowView in table.subviews) {
        if ([table rowForView:rowView] != row) continue;
        return DPFindView(rowView, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaSuggestionCell); }) ?: rowView;
    }
    return nil;
}

// Whether `row` is one we collapsed. A row Dia has laid out answers for itself, so one it has since filled with a real
// suggestion is never left collapsed or unselectable, and one that survives rows being removed above it stays collapsed.
// A row with no view yet stays as the table was told, until Dia lays something out in it.
BOOL DPIsCollapsedSetupRow(NSTableView *table, NSInteger row) {
    if (!DPHideSetupSuggestions.on || !table || row < 0 || row >= table.numberOfRows) return NO;
    NSMutableIndexSet *rows = DPHiddenRows(table);
    NSView *cell = DPViewInRow(table, row);
    if (!cell) return [rows containsIndex:(NSUInteger)row];
    if ([DPGet(cell, &DPHidByUsKey) boolValue] && DPIsSetupSuggestion(cell)) return YES;
    if ([rows containsIndex:(NSUInteger)row]) {
        [rows removeIndex:(NSUInteger)row];
        DPNoteRows(table);
    }
    return NO;
}

// The height Dia would give a row if we hadn't collapsed it, which the command bar still has to take off the page.
CGFloat DPUncollapsedSuggestionRowHeight(NSTableView *table, NSInteger row) {
    if (!table || row < 0 || row >= table.numberOfRows) return 0;
    id<NSTableViewDelegate> delegate = table.delegate;
    if (![delegate respondsToSelector:@selector(tableView:heightOfRow:)]) return table.rowHeight;
    gReadingOriginalRowHeight = YES;
    @try {
        return [delegate tableView:table heightOfRow:row];
    } @finally {
        gReadingOriginalRowHeight = NO;
    }
}

static CGFloat DPSuggestions_heightOfRow(NSView *self, SEL _cmd, NSTableView *table, NSInteger row) {
    CGFloat height = DPCallOriginal(DPSuggestions_heightOfRow, self, table, row);
    if (!DPHideSetupSuggestions.on || gReadingOriginalRowHeight || !DPIsCollapsedSetupRow(table, row)) return height;
    return DPCollapsedRowHeight;
}

static BOOL DPSuggestions_shouldSelectRow(NSView *self, SEL _cmd, NSTableView *table, NSInteger row) {
    if (DPHideSetupSuggestions.on && DPIsCollapsedSetupRow(table, row)) return NO;
    return DPCallOriginal(DPSuggestions_shouldSelectRow, self, table, row);
}

static NSTableView *DPTableOf(NSView *cell) {
    for (NSView *up = cell.superview; up; up = up.superview)
        if ([up isKindOfClass:NSTableView.class]) return (NSTableView *)up;
    return nil;
}

static void DPRestoreHidden(NSView *cell) {
    if (![DPGet(cell, &DPHidByUsKey) boolValue]) return;
    BOOL diaHidden = [DPGet(cell, &DPDiaHiddenKey) boolValue];
    DPSet(cell, &DPHidByUsKey, nil);
    DPSet(cell, &DPDiaHiddenKey, nil);
    cell.hidden = diaHidden;
}

static void DPSuggestionCell_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPSuggestionCell_layout, self);
    BOOL hide = DPHideSetupSuggestions.on && DPIsSetupSuggestion(self);
    if (hide) {
        if (![DPGet(self, &DPHidByUsKey) boolValue]) {
            DPSet(self, &DPDiaHiddenKey, @(self.hidden));
            DPSet(self, &DPHidByUsKey, @YES);
        }
        if (!self.hidden) self.hidden = YES;
    } else DPRestoreHidden(self);
    if (!hide && !DPHideSetupSuggestions.on) return;
    NSTableView *table = DPTableOf(self);
    if (!table || (!hide && !DPGet(table, &DPHiddenRowsKey))) return;
    NSInteger row = [table rowForView:self];
    if (row < 0) return;
    NSMutableIndexSet *rows = DPHiddenRows(table);
    if (hide == [rows containsIndex:(NSUInteger)row]) return;
    if (hide) [rows addIndex:(NSUInteger)row];
    else [rows removeIndex:(NSUInteger)row];
    DPNoteRows(table);
}

// The row stays collapsed in our bookkeeping: AppKit reuses a cell that scrolled out of view, and that row is still one.
static void DPSuggestionCell_prepareForReuse(NSView *self, SEL _cmd) {
    DPRestoreHidden(self);
    DPCallOriginal(DPSuggestionCell_prepareForReuse, self);
}

static void DPSuggestionsTable_reloadData(NSTableView *self, SEL _cmd) {
    DPForgetHiddenRows(self);
    DPCallOriginal(DPSuggestionsTable_reloadData, self);
}

static void DPSuggestionsTable_reloadRows(NSTableView *self, SEL _cmd, NSIndexSet *rows, NSIndexSet *columns) {
    DPForgetHiddenRows(self);
    DPCallOriginal(DPSuggestionsTable_reloadRows, self, rows, columns);
}

static void DPTableView_reloadData(NSTableView *self, SEL _cmd) {
    if (DPIsKind(self.delegate, DPDiaCommandBarSuggestions)) DPForgetHiddenRows(self);
    DPCallOriginal(DPTableView_reloadData, self);
}

static void DPTableView_reloadRows(NSTableView *self, SEL _cmd, NSIndexSet *rows, NSIndexSet *columns) {
    if (DPIsKind(self.delegate, DPDiaCommandBarSuggestions)) DPForgetHiddenRows(self);
    DPCallOriginal(DPTableView_reloadRows, self, rows, columns);
}

static void DPInstallHideSetupSuggestions(void) {
    DPHook(DPDiaCommandBarSuggestions, @selector(tableView:heightOfRow:), (IMP)DPSuggestions_heightOfRow);
    DPHook(DPDiaCommandBarSuggestions, @selector(tableView:shouldSelectRow:), (IMP)DPSuggestions_shouldSelectRow);
    DPHook(DPDiaSuggestionCell, @selector(layout), (IMP)DPSuggestionCell_layout);
    DPHook(DPDiaSuggestionCell, @selector(prepareForReuse), (IMP)DPSuggestionCell_prepareForReuse);
    if (objc_getClass(DPDiaSuggestionsTable)) {
        DPHook(DPDiaSuggestionsTable, @selector(reloadData), (IMP)DPSuggestionsTable_reloadData);
        DPHook(DPDiaSuggestionsTable, @selector(reloadDataForRowIndexes:columnIndexes:), (IMP)DPSuggestionsTable_reloadRows);
    } else {
        DPHookClass(NSTableView.class, @selector(reloadData), (IMP)DPTableView_reloadData);
        DPHookClass(NSTableView.class, @selector(reloadDataForRowIndexes:columnIndexes:), (IMP)DPTableView_reloadRows);
    }
}

static void DPApplyHideSetupSuggestions(DPPatch *patch) {
    for (NSView *view in DPFindViews(DPDiaCommandBarSuggestions)) {
        NSTableView *table = (NSTableView *)DPFindView(view, ^BOOL(NSView *sub) { return [sub isKindOfClass:NSTableView.class]; });
        if (!table) continue;
        DPForgetHiddenRows(table);
        DPFindView(table, ^BOOL(NSView *sub) {
            if (!DPIsKind(sub, DPDiaSuggestionCell)) return NO;
            if (!patch->on) DPRestoreHidden(sub);
            else sub.needsLayout = YES;
            return NO;
        });
        if (table.numberOfRows > 0) [table noteHeightOfRowsWithIndexesChanged:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)table.numberOfRows)]];
        [table reloadData];
        DPMarkCommandBarNeedsLayout(view);
    }
}

static NSString *DPVerifyHideSetupSuggestions(DPPatch *patch) {
    if (!DPIsHooked(objc_getClass(DPDiaCommandBarSuggestions), @selector(tableView:heightOfRow:), (IMP)DPSuggestions_heightOfRow)
        || !DPIsHooked(objc_getClass(DPDiaSuggestionCell), @selector(layout), (IMP)DPSuggestionCell_layout))
        return @"command bar suggestions aren't hooked";
    for (NSView *view in DPFindViews(DPDiaCommandBarSuggestions)) {
        if (view.hiddenOrHasHiddenAncestor) continue;
        NSTableView *table = (NSTableView *)DPFindView(view, ^BOOL(NSView *sub) { return [sub isKindOfClass:NSTableView.class]; });
        if (!table) continue;
        for (NSView *rowView in table.subviews) {
            NSInteger row = [table rowForView:rowView];
            if (row < 0 || row >= table.numberOfRows) continue;
            NSView *cell = DPFindView(rowView, ^BOOL(NSView *sub) { return DPIsKind(sub, DPDiaSuggestionCell); });
            if (!cell || cell.needsLayout || !DPIsSetupSuggestion(cell)) continue;
            if (patch->on && (!cell.hidden || [table rectOfRow:row].size.height > 1)) return @"a setup suggestion is still showing";
            if (!patch->on && [DPGet(cell, &DPHidByUsKey) boolValue]) return @"a setup suggestion is still hidden";
        }
    }
    return nil;
}

DP_PATCH(DPHideSetupSuggestions) {
    .key = @"hideSetupSuggestions",
    .order = 91,
    .section = @"Command Bar",
    .title = @"Hide Setup Suggestions",
    .detail = @"Hide the setup rows in the command bar, like “Upgrade Chat” and “Import from another browser”. Searches, links and open tabs still show.",
    .symbol = @"text.badge.xmark",
    .tint = @"systemOrangeColor",
    .classes = DPClasses(DPDiaCommandBarSuggestions, DPDiaSuggestionCell, DPDiaSuggestionTitle),
    .install = DPInstallHideSetupSuggestions,
    .apply = DPApplyHideSetupSuggestions,
    .verify = DPVerifyHideSetupSuggestions,
};
