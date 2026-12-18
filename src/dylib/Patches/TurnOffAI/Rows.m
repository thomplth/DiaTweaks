#import "TurnOffAI.h"
#import "Patches/HideSetupSuggestions/HideSetupSuggestions.h"

#define DPDiaShortcutsPane     "_TtC11Preferences45KeyboardShortcutsPreferencePaneViewController"
#define DPDiaPreferencesTable  "_TtC11Preferences20PreferencesTableView"
#define DPDiaSuggestionCell    "_TtC15BoostCommandBar23SuggestionTableViewCell"
#define DPDiaIconContainer     "_TtC15BoostCommandBar17IconContainerView"

static char DPAIRowsKey, DPPickKey, DPAIPendingKey, DPAIRowMemoKey;
static CFTimeInterval gArrowAt;
static BOOL gFinding;
static NSHashTable<NSTableView *> *DPAITables;
static NSMapTable<NSView *, NSImageView *> *DPSuggestionIcons;

static BOOL DPFoldsRows(NSTableView *table) {
    id owner = table.delegate;
    return DPIsKind(owner, DPDiaCommandBarSuggestions) || DPIsKind(owner, DPDiaSettingsSidebar) || DPIsKind(owner, DPDiaShortcutsPane)
        || DPIsKind(owner, DPDiaPreferencesTable);
}

// Turn Off AI folds its rows everywhere; Hide Chat in Command Bar folds the command bar's chat rows alone.
static BOOL DPFoldsChat(void) { return DPTurnOffAI.on || DPHideCommandBarChat.on; }

static BOOL DPFoldsNow(NSTableView *table) {
    return DPTurnOffAI.on || (DPHideCommandBarChat.on && DPIsKind(table.delegate, DPDiaCommandBarSuggestions));
}

// The long lists make a row view only as it scrolls in, so their AI rows are hidden as the views appear instead of making every one now.
static BOOL DPFillsLazily(NSTableView *table) {
    return DPIsKind(table.delegate, DPDiaShortcutsPane) || DPIsKind(table.delegate, DPDiaPreferencesTable);
}

static id DPFirstOfClass(NSView *root, Class cls) {
    return DPFindView(root, ^BOOL(NSView *view) { return [view isKindOfClass:cls]; });
}

static NSView *DPFirstOfKind(NSView *root, const char *className) {
    return DPFindView(root, ^BOOL(NSView *view) { return DPIsKind(view, className); });
}

static NSImageView *DPIconIn(NSView *root) {
    return DPFirstOfClass(DPFirstOfKind(root, DPDiaIconContainer), NSImageView.class);
}

static BOOL DPIsAIRowView(NSTableView *table, NSView *row) {
    BOOL suggestions = DPIsKind(table.delegate, DPDiaCommandBarSuggestions);
    if (suggestions) {
        NSImageView *icon = [DPSuggestionIcons objectForKey:row];
        if (icon && [icon isDescendantOf:row]) return [icon.accessibilityLabel isEqual:@"chat"];
        icon = DPIconIn(row);
        if (icon) {
            if (!DPSuggestionIcons) DPSuggestionIcons = [NSMapTable weakToWeakObjectsMapTable];
            [DPSuggestionIcons setObject:icon forKey:row];
            return [icon.accessibilityLabel isEqual:@"chat"];
        }
    } else {
        NSNumber *memo = DPGet(row, &DPAIRowMemoKey);
        if (memo) return memo.boolValue;
    }
    BOOL sidebar = !suggestions && DPIsKind(table.delegate, DPDiaSettingsSidebar);
    BOOL matched = DPFindView(row, ^BOOL(NSView *view) {
        if ([view isKindOfClass:NSImageView.class]) return [view.accessibilityLabel isEqual:@"chat"];
        // Suggestion text can start with "Chat with" too: only the icon says it's chat.
        if (suggestions) return NO;
        NSString *text = [view isKindOfClass:NSTextField.class] ? [(NSTextField *)view stringValue] : view.accessibilityLabel;
        if (sidebar) return [text isEqual:@"Apps"] || [text isEqual:@"Skills"];
        return DPIsAITitle(text);
    }) != nil;
    if (!suggestions) DPSet(row, &DPAIRowMemoKey, @(matched));
    return matched;
}

static BOOL DPArrowJustPressed(void) { return CACurrentMediaTime() - gArrowAt < 0.3; }

static NSString *DPTrimmed(NSString *text) { return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }

static NSView *DPBarOf(NSView *view) {
    while (view && !DPIsKind(view, DPDiaCommandBar)) view = view.superview;
    return view;
}

static NSView *DPTypedCell(NSTableView *table, NSString *typed) {
    NSIndexSet *hidden = DPGet(table, &DPAIRowsKey);
    for (NSInteger row = 0; row < table.numberOfRows; row++) {
        if ([hidden containsIndex:row]) continue;
        NSView *cell = DPFirstOfKind([table rowViewAtRow:row makeIfNecessary:YES], DPDiaSuggestionCell);
        if (DPFindView(cell, ^BOOL(NSView *view) {
                return [view isKindOfClass:NSTextField.class] && [DPTrimmed(((NSTextField *)view).stringValue) isEqual:typed];
            }))
            return cell;
    }
    return nil;
}

static NSString *DPTrailingName(NSView *cell, NSString *typed) {
    NSTextField *other = (NSTextField *)DPFindView(cell, ^BOOL(NSView *view) {
        NSString *text = [view isKindOfClass:NSTextField.class] ? DPTrimmed(((NSTextField *)view).stringValue) : nil;
        return text.length && ![text isEqual:typed];
    });
    NSString *label = DPTrimmed(other.stringValue);
    if (label.length < 2 || ![@"—–-" containsString:[label substringToIndex:1]]) return nil;
    return DPTrimmed([label substringFromIndex:1]);
}

static void DPShowTypedAction(NSTableView *table) {
    if (!DPFoldsNow(table) || !DPGet(table, &DPPickKey)) return;
    NSView *bar = DPBarOf(table);
    NSTextView *input = DPFirstOfClass(bar, NSTextView.class);
    NSString *typed = DPTrimmed(input.string);
    NSView *cell = typed.length ? DPTypedCell(table, typed) : nil;
    NSString *name = DPTrailingName(cell, typed);
    NSImageView *rowIcon = DPIconIn(cell), *fieldIcon = DPIconIn(DPFirstOfKind(bar, DPDiaCommandBarInput));
    NSView *button = DPFindView(bar, ^BOOL(NSView *view) {
        return DPIsKind(view, DPDiaCommandBarButton)
            && DPFindView(view, ^BOOL(NSView *sub) { return [sub isKindOfClass:NSImageView.class] && DPHasLabel(sub, @"Return"); });
    });
    NSTextField *label = DPFirstOfClass(button, NSTextField.class);
    if (name && label && ![label.stringValue isEqual:name]) label.stringValue = name;
    if (rowIcon.image && fieldIcon && fieldIcon.image != rowIcon.image) {
        fieldIcon.image = rowIcon.image;
        fieldIcon.accessibilityLabel = rowIcon.accessibilityLabel;
    }
}

static void DPPickedHiddenRow(NSTableView *table) {
    DPSet(table, &DPPickKey, @YES);
    dispatch_async(dispatch_get_main_queue(), ^{ DPShowTypedAction(table); });
}

// No typed row: swallow Return, since letting it through opens a chat that can't answer.
static BOOL DPOpenTypedRow(NSTextView *text) {
    NSTableView *table = (NSTableView *)DPFindView(DPBarOf(text), ^BOOL(NSView *view) {
        return [view isKindOfClass:NSTableView.class] && DPIsKind(((NSTableView *)view).delegate, DPDiaCommandBarSuggestions);
    });
    NSString *typed = DPTrimmed(text.string);
    if (!DPGet(table, &DPPickKey) || text.hasMarkedText || !typed.length) return NO;
    NSView *cell = DPTypedCell(table, typed);
    DPSet(table, &DPPickKey, nil);
    if (!cell) return YES;
    NSEvent *key = NSApp.currentEvent;
    NSPoint middle = [cell convertPoint:NSMakePoint(NSMidX(cell.bounds), NSMidY(cell.bounds)) toView:nil];
    NSEvent *click = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:middle
                                   modifierFlags:key.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask
                                       timestamp:key.timestamp windowNumber:cell.window.windowNumber context:nil
                                     eventNumber:0 clickCount:1 pressure:1];
    [cell mouseDown:click];
    return YES;
}

static BOOL DPInput_command(NSView *self, SEL _cmd, NSTextView *text, SEL command) {
    if (!DPFoldsChat()) return DPCallOriginal(DPInput_command, self, text, command);
    if (command == @selector(moveUp:) || command == @selector(moveDown:)) gArrowAt = CACurrentMediaTime();
    else if (command == @selector(insertNewline:) && DPOpenTypedRow(text)) return YES;
    return DPCallOriginal(DPInput_command, self, text, command);
}

// Table shifts hiddenRowIndexes as rows change, so unhide those rather than cached indexes.
static void DPUnhideAIRows(NSTableView *table, BOOL ours) {
    if (ours && table.hiddenRowIndexes.count) [table unhideRowsAtIndexes:table.hiddenRowIndexes withAnimation:NSTableViewAnimationEffectNone];
}

// Asking a table for a row view during an update throws, and hidden rows have none: unhide, look, hide.
static void DPFindAIRows(NSTableView *table) {
    if (gFinding) return;
    gFinding = YES;
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    BOOL hidden = [DPGet(table, &DPAIRowsKey) count] > 0;
    BOOL lazily = DPFillsLazily(table);
    DPSet(table, &DPAIPendingKey, nil);
    @try {
        DPUnhideAIRows(table, hidden);
        hidden = NO;
        if (DPFoldsNow(table) && lazily) {
            [table enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *view, NSInteger row) {
                if (row >= 0 && DPIsAIRowView(table, view)) [rows addIndex:row];
            }];
        } else {
            for (NSInteger row = 0; DPFoldsNow(table) && row < table.numberOfRows; row++) {
                NSView *view = [table rowViewAtRow:row makeIfNecessary:YES];
                if (view && DPIsAIRowView(table, view)) [rows addIndex:row];
            }
        }
        hidden = rows.count > 0;
        if (hidden) [table hideRowsAtIndexes:rows withAnimation:NSTableViewAnimationEffectNone];
    } @catch (NSException *exception) {
        @try { DPUnhideAIRows(table, hidden); hidden = NO; } @catch (NSException *again) {}
        rows = hidden ? [table.hiddenRowIndexes mutableCopy] : [NSMutableIndexSet indexSet];
    } @finally {
        gFinding = NO;
    }
    BOOL changed = ![rows isEqualToIndexSet:DPGet(table, &DPAIRowsKey) ?: [NSIndexSet indexSet]];
    DPSet(table, &DPAIRowsKey, rows);
    if (!DPAITables) DPAITables = [NSHashTable weakObjectsHashTable];
    if (rows.count) [DPAITables addObject:table];
    else [DPAITables removeObject:table];
    if (!DPIsKind(table.delegate, DPDiaCommandBarSuggestions)) return;
    if (!DPFoldsNow(table)) DPSet(table, &DPPickKey, nil);
    else if (DPGet(table, &DPPickKey) || (!DPArrowJustPressed() && [rows containsIndex:table.selectedRow])) DPPickedHiddenRow(table);
    if (changed) DPBarOf(table).needsLayout = YES;
}

// "Upgrade Chat" is both an AI row and a setup row, so every hidden row is walked once, at the height Dia gives it uncollapsed.
CGFloat DPHiddenSuggestionsHeight(NSView *suggestions) {
    if (!DPFoldsChat() && !DPHideSetupSuggestions.on) return 0;
    NSTableView *table = DPFirstOfClass(suggestions, NSTableView.class);
    if (!table || table.numberOfRows <= 0) return 0;
    NSIndexSet *aiRows = DPFoldsChat() ? DPGet(table, &DPAIRowsKey) : nil;
    CGFloat height = 0;
    for (NSInteger row = 0; row < table.numberOfRows; row++) {
        BOOL ai = [aiRows containsIndex:(NSUInteger)row];
        BOOL setup = DPHideSetupSuggestions.on && DPIsCollapsedSetupRow(table, row);
        if (ai || setup) height += DPUncollapsedSuggestionRowHeight(table, row);
    }
    return height;
}

static void DPScanAvailableAIRows(NSTableView *table) {
    if (gFinding) return;
    gFinding = YES;
    NSMutableIndexSet *added = [NSMutableIndexSet indexSet];
    @try {
        [table enumerateAvailableRowViewsUsingBlock:^(NSTableRowView *view, NSInteger row) {
            if (row >= 0 && ![table.hiddenRowIndexes containsIndex:row] && DPIsAIRowView(table, view)) [added addIndex:row];
        }];
        if (added.count) [table hideRowsAtIndexes:added withAnimation:NSTableViewAnimationEffectNone];
    } @catch (NSException *exception) {} @finally {
        gFinding = NO;
    }
    NSIndexSet *rows = [table.hiddenRowIndexes copy] ?: [NSIndexSet indexSet];
    DPSet(table, &DPAIRowsKey, rows);
    if (!DPAITables) DPAITables = [NSHashTable weakObjectsHashTable];
    if (rows.count) [DPAITables addObject:table];
    else [DPAITables removeObject:table];
}

static void DPRefreshAIRows(NSTableView *table, BOOL full) {
    if (!(DPFoldsNow(table) || [DPGet(table, &DPAIRowsKey) count]) || !DPFoldsRows(table)) return;
    if (!full && DPFoldsNow(table) && DPFillsLazily(table)) DPScanAvailableAIRows(table);
    else DPFindAIRows(table);
}

static void DPTable_endUpdates(NSTableView *self, SEL _cmd) {
    DPCallOriginal(DPTable_endUpdates, self);
    DPRefreshAIRows(self, NO);
}

static void DPTable_reloadData(NSTableView *self, SEL _cmd) {
    DPCallOriginal(DPTable_reloadData, self);
    DPRefreshAIRows(self, YES);
}

static void DPRowView_prepareForReuse(NSTableRowView *self, SEL _cmd) {
    DPSet(self, &DPAIRowMemoKey, nil);
    DPCallOriginal(DPRowView_prepareForReuse, self);
}

static void DPCellView_prepareForReuse(NSTableCellView *self, SEL _cmd) {
    if (self.superview) DPSet(self.superview, &DPAIRowMemoKey, nil);
    DPCallOriginal(DPCellView_prepareForReuse, self);
}

static void DPRowView_didAddSubview(NSTableRowView *self, SEL _cmd, NSView *subview) {
    DPSet(self, &DPAIRowMemoKey, nil);
    DPCallOriginal(DPRowView_didAddSubview, self, subview);
}

// Hiding a row while the table is still making its views crashes AppKit, so a new AI row waits for the layout pass that follows, before anything is drawn.
static void DPTable_didAddSubview(NSTableView *self, SEL _cmd, NSView *subview) {
    DPCallOriginal(DPTable_didAddSubview, self, subview);
    if (!DPFoldsNow(self) || ![subview isKindOfClass:NSTableRowView.class] || !DPFillsLazily(self)) return;
    NSHashTable<NSView *> *pending = DPGet(self, &DPAIPendingKey);
    if (!pending) DPSet(self, &DPAIPendingKey, pending = [NSHashTable weakObjectsHashTable]);
    [pending addObject:subview];
    self.needsLayout = YES;
}

static void DPTable_layout(NSTableView *self, SEL _cmd) {
    DPCallOriginal(DPTable_layout, self);
    NSHashTable<NSView *> *pending = DPGet(self, &DPAIPendingKey);
    if (!pending) return;
    DPSet(self, &DPAIPendingKey, nil);
    NSMutableIndexSet *added = [NSMutableIndexSet indexSet];
    for (NSView *view in pending.allObjects) {
        if (!DPFoldsNow(self)) break;
        NSInteger row = [self rowForView:view];
        if (row >= 0 && DPIsAIRowView(self, view)) [added addIndex:row];
    }
    if (!added.count) return;
    NSMutableIndexSet *rows = [DPGet(self, &DPAIRowsKey) mutableCopy] ?: [NSMutableIndexSet indexSet];
    [rows addIndexes:added];
    DPSet(self, &DPAIRowsKey, rows);
    if (!DPAITables) DPAITables = [NSHashTable weakObjectsHashTable];
    [DPAITables addObject:self];
    gFinding = YES;
    @try { [self hideRowsAtIndexes:added withAnimation:NSTableViewAnimationEffectNone]; } @catch (NSException *exception) {} @finally { gFinding = NO; }
}

// An arrow onto the chat row moves on; Dia's own pick of it must not, or the field fills with the next suggestion.
static void DPTable_selectRows(NSTableView *self, SEL _cmd, NSIndexSet *rows, BOOL extend) {
    if (!DPFoldsNow(self)) return DPCallOriginal(DPTable_selectRows, self, rows, extend);
    NSInteger from = self.selectedRow;
    DPCallOriginal(DPTable_selectRows, self, rows, extend);
    if (!DPIsKind(self.delegate, DPDiaCommandBarSuggestions)) return;
    BOOL hidden = rows.count == 1 && [DPGet(self, &DPAIRowsKey) containsIndex:rows.firstIndex];
    if (hidden && !DPArrowJustPressed()) return DPPickedHiddenRow(self);
    DPSet(self, &DPPickKey, nil);
    if (!hidden) return;
    NSUInteger row = rows.firstIndex;
    BOOL up = (from > (NSInteger)row && row > 0) || row + 1 >= (NSUInteger)self.numberOfRows;
    NSResponder *editor = self.window.firstResponder;
    dispatch_async(dispatch_get_main_queue(), ^{ [editor doCommandBySelector:up ? @selector(moveUp:) : @selector(moveDown:)]; });
}

void DPApplyAIRows(void) {
    NSHashTable<NSTableView *> *tables = [NSHashTable weakObjectsHashTable];
    for (NSWindow *window in NSApp.windows)
        DPFindView(window.contentView, ^BOOL(NSView *view) {
            if ([view isKindOfClass:NSTableView.class]) [tables addObject:(NSTableView *)view];
            return NO;
        });
    for (NSTableView *table in DPAITables.allObjects) [tables addObject:table];
    for (NSTableView *table in tables.allObjects)
        if (DPFoldsRows(table) || [DPGet(table, &DPAIRowsKey) count]) DPFindAIRows(table);
}

void DPInstallAIRows(void) {
    DPAITables = [NSHashTable weakObjectsHashTable];
    DPHookClass(NSTableRowView.class, @selector(prepareForReuse), (IMP)DPRowView_prepareForReuse);
    DPHookClass(NSTableRowView.class, @selector(didAddSubview:), (IMP)DPRowView_didAddSubview);
    DPHookClass(NSTableCellView.class, @selector(prepareForReuse), (IMP)DPCellView_prepareForReuse);
    DPHookClass(NSTableView.class, @selector(endUpdates), (IMP)DPTable_endUpdates);
    DPHookClass(NSTableView.class, @selector(reloadData), (IMP)DPTable_reloadData);
    DPHookClass(NSTableView.class, @selector(didAddSubview:), (IMP)DPTable_didAddSubview);
    DPHookClass(NSTableView.class, @selector(layout), (IMP)DPTable_layout);
    DPHookClass(NSTableView.class, @selector(selectRowIndexes:byExtendingSelection:), (IMP)DPTable_selectRows);
    DPHook(DPDiaCommandBarText, @selector(textView:doCommandBySelector:), (IMP)DPInput_command);
}
