#import "Patches/DeleteProfileMenu/DeleteProfileMenu.h"

static NSString *const DPDeleteTitle = @"Delete Profile…";

typedef NS_ENUM(NSUInteger, DPDeletePhase) {
    DPDeleteOpeningSettings, DPDeleteOpeningHiddenSettings, DPDeleteReadingRows, DPDeleteWaitingForSheet, DPDeleteWatchingSheet,
};

@interface DPDeleteFlow : NSObject
@property (nonatomic) DPDeletePhase phase;
@property (nonatomic, weak) NSWindow *host, *settings, *hiddenSettings;
@property (nonatomic, copy) NSString *name;
@property (nonatomic) NSUInteger index;
@property (nonatomic) NSMutableArray *observers;
@end

@implementation DPDeleteFlow
@end

static DPDeleteFlow *DPActiveDelete;

BOOL DPOpeningHiddenSettings(void) { return DPActiveDelete && DPActiveDelete.phase == DPDeleteOpeningHiddenSettings; }

static NSWindow *DPConfirmSheet(NSWindow *window) {
    for (NSWindow *sheet in window.sheets)
        if (DPIsKind(sheet.windowController, DPDiaDialogPanelWC)) return sheet;
    return nil;
}

BOOL DPDeletingProfile(void) { return DPActiveDelete != nil; }

static void DPObserve(DPDeleteFlow *flow, NSNotificationName name, id object, void (^block)(DPDeleteFlow *)) {
    __weak DPDeleteFlow *weak = flow;
    [flow.observers addObject:[NSNotificationCenter.defaultCenter addObserverForName:name object:object queue:nil usingBlock:^(NSNotification *note) {
        DPDeleteFlow *current = weak;
        if (current && current == DPActiveDelete) block(current);
    }]];
}

void DPFinishProfileDelete(BOOL closeSettings) {
    DPDeleteFlow *flow = DPActiveDelete;
    DPActiveDelete = nil;
    for (id observer in flow.observers) [NSNotificationCenter.defaultCenter removeObserver:observer];
    NSWindow *settings = flow.hiddenSettings;
    if (!settings || !DPSettingsHidden(settings)) return;
    // orderOut rather than close: Dia keeps this window's panes and toolbar, and closing it breaks them for the next open.
    if (closeSettings) [settings orderOut:nil];
    DPShowSettings(settings);
    if (!closeSettings) [settings makeKeyAndOrderFront:nil];  // Leave Settings open on Profiles, as Profile Settings would.
}

// The confirmation goes first, so its Cancel button never lands on a hidden sheet.
static void DPCancelConfirmSheet(NSWindow *host, NSWindow *sheet) {
    if (!sheet) return;
    NSView *cancel = DPFindView(sheet.contentView, ^BOOL(NSView *view) { return DPHasLabel(view, @"Cancel"); });
    if (cancel) [cancel accessibilityPerformPress];
    if (host && DPConfirmSheet(host) == sheet) [host endSheet:sheet returnCode:NSModalResponseCancel];
}

// Turning the option off: cancel a confirmation that's up, which ends the delete.
void DPEndProfileDelete(void) {
    NSWindow *host = DPActiveDelete.host;
    DPCancelConfirmSheet(host, DPConfirmSheet(host));
    DPFinishProfileDelete(YES);
}

static NSTableView *DPProfilesTable(NSWindow *settings) {
    return (NSTableView *)DPFindView(settings.contentView, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaProfilesTable); });
}

// Whether the settings row is this profile, read from the row's own label.
static BOOL DPRowIs(NSTableView *table, NSUInteger row, NSString *name) {
    NSView *cell = [table viewAtColumn:0 row:(NSInteger)row makeIfNecessary:NO]
        ?: [table viewAtColumn:0 row:(NSInteger)row makeIfNecessary:YES];
    return DPFindView(cell, ^BOOL(NSView *view) {
        return [view isKindOfClass:NSTextField.class] && [((NSTextField *)view).stringValue isEqual:name];
    }) != nil;
}

// Dia's own Delete Profile… from Settings › Profiles, which is the only path that deletes a profile properly.
static NSMenuItem *DPRowDeleteItem(NSWindow *window, NSWindow *settings, NSString *name, NSUInteger index) {
    NSTableView *table = DPProfilesTable(settings);
    if (!table) return nil;
    NSUInteger row = index;
    if (row >= (NSUInteger)table.numberOfRows || !DPRowIs(table, row, name)) {
        // Another row only while no other profile shares the name, or a delete could take the wrong profile.
        NSUInteger sameName = 0;
        for (id profile in DPProfilesOf(window)) if ([DPValueForKey(profile, @"name") isEqual:name]) sameName++;
        if (sameName != 1) return nil;
        row = NSNotFound;
        for (NSUInteger candidate = 0; candidate < (NSUInteger)table.numberOfRows; candidate++) {
            if (!DPRowIs(table, candidate, name)) continue;
            if (row != NSNotFound) return nil;
            row = candidate;
        }
        if (row == NSNotFound) return nil;
    }
    NSRect rect = [table rectOfRow:(NSInteger)row];
    NSPoint point = [table convertPoint:NSMakePoint(NSMidX(rect), NSMidY(rect)) toView:nil];
    NSEvent *click = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:point modifierFlags:0 timestamp:0
        windowNumber:settings.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    NSMenu *menu = [table menuForEvent:click];
    if ([menu.delegate respondsToSelector:@selector(menuNeedsUpdate:)]) [menu.delegate menuNeedsUpdate:menu];  // Dia fills it as it opens.
    NSMenuItem *item = [menu itemWithTitle:DPDeleteTitle];
    if (!item) return nil;
    [item.menu performActionForItemAtIndex:[item.menu indexOfItem:item]];
    // The menu never opened, so tell the table it closed, which clears its right-clicked row.
    if (menu) [NSNotificationCenter.defaultCenter postNotificationName:NSMenuDidEndTrackingNotification object:menu];
    return item;
}

// Never confirm for a profile the user didn't pick: the sheet has to name it, curly quotes or straight.
static BOOL DPSheetNames(NSWindow *sheet, NSString *name) {
    NSArray<NSString *> *quoted = @[ [NSString stringWithFormat:@"“%@”", name], [NSString stringWithFormat:@"\"%@\"", name] ];
    return DPFindView(sheet.contentView, ^BOOL(NSView *view) {
        NSString *text = [view isKindOfClass:NSTextView.class] ? ((NSTextView *)view).string
            : [view isKindOfClass:NSTextField.class] ? ((NSTextField *)view).stringValue : nil;
        for (NSString *form in quoted) if (text && [text containsString:form]) return YES;
        return NO;
    }) != nil;
}

static void DPWatchSheet(DPDeleteFlow *flow, int tries) {
    if (flow != DPActiveDelete || flow.phase != DPDeleteWaitingForSheet) return;
    NSWindow *window = flow.host;
    NSWindow *sheet = DPConfirmSheet(window);
    if (!sheet && window && tries > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            DPWatchSheet(flow, tries - 1);
        });
        return;
    }
    if (!sheet) return DPFinishProfileDelete(NO);
    if (!DPSheetNames(sheet, flow.name)) {
        DPCancelConfirmSheet(window, sheet);
        return DPFinishProfileDelete(YES);
    }
    flow.phase = DPDeleteWatchingSheet;
    DPObserve(flow, NSWindowDidEndSheetNotification, window, ^(DPDeleteFlow *current) {
        if (!DPConfirmSheet(current.host)) DPFinishProfileDelete(YES);
    });
}

static void DPWaitForTable(DPDeleteFlow *flow, int tries) {
    if (flow != DPActiveDelete || flow.phase != DPDeleteReadingRows) return;
    NSWindow *settings = flow.settings, *window = flow.host;
    if (!settings || !window) return DPFinishProfileDelete(NO);
    [settings layoutIfNeeded];
    NSTableView *table = DPProfilesTable(settings);
    [table layoutSubtreeIfNeeded];
    if ((!table || table.numberOfRows == 0) && tries > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            DPWaitForTable(flow, tries - 1);
        });
        return;
    }
    flow.phase = DPDeleteWaitingForSheet;
    if (!table || !DPRowDeleteItem(window, settings, flow.name, flow.index)) return DPFinishProfileDelete(NO);
    DPWatchSheet(flow, 60);
}

void DPDeleteProfile(NSWindow *window, NSString *name, NSUInteger index, NSMenuItem *settingsItem) {
    if (DPActiveDelete || DPConfirmSheet(window)) return;
    BOOL wasOpen = DPSettingsWindow(YES) != nil;
    DPDeleteFlow *flow = [DPDeleteFlow new];
    flow.phase = wasOpen ? DPDeleteOpeningSettings : DPDeleteOpeningHiddenSettings;
    flow.host = window;
    flow.name = name;
    flow.index = index;
    flow.observers = [NSMutableArray new];
    DPActiveDelete = flow;
    if (!wasOpen) {
        flow.hiddenSettings = DPSettingsWindow(NO);
        DPHideSettings(flow.hiddenSettings);
    }
    @try {
        [NSApp sendAction:settingsItem.action to:settingsItem.target from:settingsItem];
    } @catch (NSException *exception) {
        DPFinishProfileDelete(NO);
        @throw;
    }
    if (DPActiveDelete != flow) return;
    NSWindow *settings = DPSettingsWindow(NO);
    if (!settings) return DPFinishProfileDelete(NO);
    flow.phase = DPDeleteReadingRows;
    flow.settings = settings;
    if (!wasOpen) {
        DPHideSettings(settings);
        flow.hiddenSettings = settings;
        DPObserve(flow, NSWindowDidBecomeKeyNotification, settings, ^(DPDeleteFlow *current) {
            DPShowSettings(current.hiddenSettings);
            current.hiddenSettings = nil;
            if (current.phase == DPDeleteReadingRows) DPFinishProfileDelete(NO);
        });
    }
    DPObserve(flow, NSWindowWillCloseNotification, settings, ^(DPDeleteFlow *current) { DPFinishProfileDelete(YES); });
    DPObserve(flow, NSWindowWillCloseNotification, window, ^(DPDeleteFlow *current) { DPFinishProfileDelete(YES); });
    // Dia puts the confirmation on the key window, and fills Settings' list on the next pass.
    [window makeKeyAndOrderFront:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ DPWaitForTable(flow, 40); });
}
