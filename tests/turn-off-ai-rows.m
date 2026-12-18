#import <AppKit/AppKit.h>
#import "Patches/TurnOffAI/TurnOffAI.h"
#import "Patches/HideSetupSuggestions/HideSetupSuggestions.h"

#define CHECK(condition, ...) do { if (!(condition)) { fprintf(stderr, "FAIL line %d: %s\n  ", __LINE__, #condition); fprintf(stderr, "" __VA_ARGS__); fputc('\n', stderr); exit(1); } } while (0)

DPPatch DPTurnOffAI = { .key = @"turnOffAI" };
DPPatch DPHideCommandBarChat = { .key = @"hideCommandBarChat" };
static BOOL gThrow;
static NSArray<NSString *> *gRows;
static NSArray<NSString *> *gLongRows;
static NSInteger gMade, gTitleChecks;

BOOL DPIsAITitle(NSString *title) {
    gTitleChecks++;
    return [title hasPrefix:@"AI "];
}

// The command bar's own suggestion views, so Turn Off AI, Hide Setup Suggestions and the height they share see what Dia shows.
@interface _TtC15BoostCommandBar17IconContainerView : NSView
@end
@implementation _TtC15BoostCommandBar17IconContainerView
@end

@interface _TtC15BoostCommandBar19SuggestionTitleView : NSView
@end
@implementation _TtC15BoostCommandBar19SuggestionTitleView
@end

@interface _TtC15BoostCommandBar23SuggestionTableViewCell : NSTableCellView
@end
@implementation _TtC15BoostCommandBar23SuggestionTableViewCell
@end

@interface _TtC15BoostCommandBar15SuggestionsView : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property(nonatomic) NSMutableArray<NSString *> *titles;
@property(nonatomic) NSMutableArray<NSView *> *cells;
@end
@implementation _TtC15BoostCommandBar15SuggestionsView
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return (NSInteger)self.titles.count; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row { return self.cells[row]; }
- (CGFloat)tableView:(NSTableView *)table heightOfRow:(NSInteger)row { return 40; }
- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row { return YES; }
@end

@interface ThrowingTable : NSTableView
@end
@implementation ThrowingTable
- (NSTableRowView *)rowViewAtRow:(NSInteger)row makeIfNecessary:(BOOL)make {
    if (gThrow) [NSException raise:NSInternalInconsistencyException format:@"row view asked for during an update"];
    return [super rowViewAtRow:row makeIfNecessary:make];
}
@end

@interface SidebarSource : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@end
@implementation SidebarSource
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return (NSInteger)gRows.count; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row { return [NSTextField labelWithString:gRows[row]]; }
@end

@interface LongSource : SidebarSource
@end
@implementation LongSource
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return (NSInteger)gLongRows.count; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    gMade++;
    return [NSTextField labelWithString:gLongRows[row]];
}
@end

static NSIndexSet *AIRows(void) {
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];
    [gRows enumerateObjectsUsingBlock:^(NSString *title, NSUInteger i, BOOL *stop) {
        if ([title isEqual:@"Apps"] || [title isEqual:@"Skills"]) [rows addIndex:i];
    }];
    return rows;
}

static NSTableView *MakeTable(Class cls, NSWindow *window, id source) {
    NSTableView *table = [[cls alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
    [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"title"]];
    table.dataSource = source;
    table.delegate = source;
    [window.contentView addSubview:table];
    return table;
}

static _TtC15BoostCommandBar23SuggestionTableViewCell *MakeSuggestion(NSString *title, BOOL chat) {
    _TtC15BoostCommandBar23SuggestionTableViewCell *cell = [[_TtC15BoostCommandBar23SuggestionTableViewCell alloc] initWithFrame:NSMakeRect(0, 0, 300, 40)];
    _TtC15BoostCommandBar19SuggestionTitleView *titleView = [[_TtC15BoostCommandBar19SuggestionTitleView alloc] initWithFrame:NSMakeRect(40, 0, 200, 20)];
    [titleView addSubview:[NSTextField labelWithString:title]];
    _TtC15BoostCommandBar17IconContainerView *iconBox = [[_TtC15BoostCommandBar17IconContainerView alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
    NSImageView *icon = [[NSImageView alloc] initWithFrame:iconBox.bounds];
    if (chat) icon.accessibilityLabel = @"chat";
    [iconBox addSubview:icon];
    [cell addSubview:titleView];
    [cell addSubview:iconBox];
    return cell;
}

// The window never shows, so nothing makes the table's row views on its own: ask for them, then lay their cells out.
static void LayoutSuggestionCells(NSTableView *table, NSView *root) {
    for (NSInteger row = 0; row < table.numberOfRows; row++) [table rowViewAtRow:row makeIfNecessary:YES];
    NSMutableArray<NSView *> *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count) {
        NSView *view = stack.lastObject;
        [stack removeLastObject];
        if ([view isKindOfClass:_TtC15BoostCommandBar23SuggestionTableViewCell.class]) [view layout];
        [stack addObjectsFromArray:view.subviews];
    }
}

static void Reload(NSTableView *table, BOOL *escaped) {
    @try { [table reloadData]; } @catch (NSException *exception) { if (escaped) *escaped = YES; }
}

// "Upgrade Chat" is both an AI row and a setup row: the height the bar gives up for it is counted once, at its real 40pt.
static void TestHiddenSuggestionsHeight(NSWindow *window) {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:root.bounds];
    [table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"title"]];
    _TtC15BoostCommandBar15SuggestionsView *source = [_TtC15BoostCommandBar15SuggestionsView new];
    source.titles = [@[ @"Upgrade Chat", @"Some Page" ] mutableCopy];
    source.cells = [@[ MakeSuggestion(@"Upgrade Chat", YES), MakeSuggestion(@"Some Page", NO) ] mutableCopy];
    table.dataSource = source;
    table.delegate = source;
    [root addSubview:table];
    [window.contentView addSubview:root];
    [table reloadData];
    [table layoutSubtreeIfNeeded];
    [window layoutIfNeeded];
    LayoutSuggestionCells(table, root);

    DPTurnOffAI.on = NO;
    DPHideSetupSuggestions.on = YES;
    [table reloadData];
    [table layoutSubtreeIfNeeded];
    [window layoutIfNeeded];
    LayoutSuggestionCells(table, root);
    CHECK(DPIsCollapsedSetupRow(table, 0), "Hide Setup Suggestions collapses the setup row on its own");
    CHECK(fabs(DPHiddenSuggestionsHeight(root) - 40) < 0.01,
          "Hide Setup Suggestions alone gives up the setup row's 40pt once: %f", DPHiddenSuggestionsHeight(root));

    DPHideSetupSuggestions.on = NO;
    DPTurnOffAI.on = YES;
    DPApplyAIRows();
    CHECK([table.hiddenRowIndexes containsIndex:0], "Turn Off AI hides the chat row on its own");
    CHECK(fabs(DPHiddenSuggestionsHeight(root) - 40) < 0.01,
          "Turn Off AI alone gives up the AI row's 40pt once: %f", DPHiddenSuggestionsHeight(root));

    DPTurnOffAI.on = NO;
    DPApplyAIRows();
    DPHideCommandBarChat.on = YES;
    DPApplyAIRows();
    CHECK([table.hiddenRowIndexes containsIndex:0], "Hide Chat in Command Bar hides the chat row on its own");
    CHECK(fabs(DPHiddenSuggestionsHeight(root) - 40) < 0.01,
          "Hide Chat in Command Bar alone gives up the chat row's 40pt once: %f", DPHiddenSuggestionsHeight(root));
    DPHideCommandBarChat.on = NO;
    DPApplyAIRows();
    CHECK(table.hiddenRowIndexes.count == 0, "turning Hide Chat in Command Bar off shows the chat row again");

    DPHideSetupSuggestions.on = YES;
    [root layoutSubtreeIfNeeded];
    [window layoutIfNeeded];
    LayoutSuggestionCells(table, root);
    DPTurnOffAI.on = YES;
    DPApplyAIRows();
    CHECK(DPIsCollapsedSetupRow(table, 0) && [table.hiddenRowIndexes containsIndex:0],
          "both tweaks give up the one row the setup row and the AI row share");
    CHECK([source tableView:table heightOfRow:0] < 0.01, "the row the setup tweak collapsed still reports its sliver");
    CHECK(fabs(DPHiddenSuggestionsHeight(root) - 40) < 0.01,
          "both tweaks count “Upgrade Chat” once at 40pt, not 0.001pt and not 80pt: %f", DPHiddenSuggestionsHeight(root));
    CHECK(fabs(DPHiddenSuggestionsHeight(root) - 0.001) > 0.01 && fabs(DPHiddenSuggestionsHeight(root) - 80) > 0.01,
          "the shared row is neither the collapsed sliver nor counted twice");

    DPTurnOffAI.on = NO;
    DPHideSetupSuggestions.on = NO;
    DPApplyAIRows();
    [root removeFromSuperview];
}

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    Class sidebar = objc_allocateClassPair(SidebarSource.class, "_TtC11Preferences15SidebarListView", 0);
    objc_registerClassPair(sidebar);
    // Registered before the first lookup, as in Dia: a class that isn't there is only looked for again when a library loads.
    Class pane = objc_allocateClassPair(LongSource.class, "_TtC11Preferences20PreferencesTableView", 0);
    objc_registerClassPair(pane);
    id source = [sidebar new];
    gRows = @[ @"General", @"Apps", @"Profiles", @"Skills", @"Advanced" ];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 400, 400) styleMask:NSWindowStyleMaskBorderless
                                                     backing:NSBackingStoreBuffered defer:NO];
    NSTableView *steady = MakeTable(NSTableView.class, window, source), *throwing = MakeTable(ThrowingTable.class, window, source);
    DPInstallAIRows();
    DPHideSetupSuggestions.install();

    DPTurnOffAI.on = YES;
    Reload(steady, NULL);
    CHECK([steady.hiddenRowIndexes isEqualToIndexSet:AIRows()], "on: the AI rows are hidden");

    BOOL escaped = NO;
    gThrow = YES;
    Reload(throwing, &escaped);
    gThrow = NO;
    CHECK(!throwing.hiddenRowIndexes.count, "a lookup that throws leaves every row shown");

    Reload(throwing, NULL);
    CHECK([throwing.hiddenRowIndexes isEqualToIndexSet:AIRows()], "the next update finds the AI rows again");

    gThrow = YES;
    Reload(throwing, NULL);
    gThrow = NO;
    CHECK(!throwing.hiddenRowIndexes.count, "a throw after hiding unhides what was hidden");

    Reload(throwing, NULL);
    gThrow = YES;
    Reload(throwing, NULL);
    gThrow = NO;
    DPTurnOffAI.on = NO;
    DPApplyAIRows();
    CHECK(!steady.hiddenRowIndexes.count, "off: rows in another table come back after a throw elsewhere");
    CHECK(!throwing.hiddenRowIndexes.count, "off: rows in the throwing table come back");

    Reload(steady, NULL);
    CHECK(!steady.hiddenRowIndexes.count, "off: an update hides nothing");

    DPTurnOffAI.on = YES;
    DPApplyAIRows();
    CHECK([steady.hiddenRowIndexes isEqualToIndexSet:AIRows()] && [throwing.hiddenRowIndexes isEqualToIndexSet:AIRows()], "on again: both tables hide their AI rows");
    CHECK(!escaped, "a row view that throws mid-update is contained, not thrown out of reloadData");
    id longSource = [pane new];
    NSMutableArray *longRows = [NSMutableArray array];
    for (int i = 0; i < 100; i++) [longRows addObject:i == 2 || i == 60 ? [NSString stringWithFormat:@"AI row %d", i] : [NSString stringWithFormat:@"Row %d", i]];
    gLongRows = longRows;
    NSWindow *tall = [[NSWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 400, 200) styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered defer:NO];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    NSTableView *list = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 400, 200)];
    [list addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"title"]];
    list.dataSource = longSource;
    list.delegate = longSource;
    scroll.documentView = list;
    [tall.contentView addSubview:scroll];
    void (^show)(void) = ^{
        list.needsLayout = YES;
        [tall.contentView layoutSubtreeIfNeeded];
    };

    DPTurnOffAI.on = YES;
    show();
    gMade = 0;
    for (int i = 0; i < 50; i++) {
        [list reloadData];
        show();
    }
    CHECK(gMade < 50 * 25, "a long list makes the rows on screen, not all 100, on each reload: made %ld", (long)gMade);
    CHECK([list.hiddenRowIndexes isEqualToIndexSet:[NSIndexSet indexSetWithIndex:2]], "a long list hides the AI row on screen once it is laid out");

    [list scrollRowToVisible:60];
    show();
    CHECK([list.hiddenRowIndexes containsIndex:2] && [list.hiddenRowIndexes containsIndex:60] && list.hiddenRowIndexes.count == 2,
          "an AI row that scrolls in is hidden before the next draw");

    [list reloadData];
    [list scrollRowToVisible:0];
    show();
    CHECK([list.hiddenRowIndexes isEqualToIndexSet:[NSIndexSet indexSetWithIndex:2]], "a long list that was reloaded hides the AI rows it shows");
    [list scrollRowToVisible:60];
    show();
    CHECK([list.hiddenRowIndexes containsIndex:60] && list.hiddenRowIndexes.count <= 2, "and the AI rows it scrolls to");

    DPTurnOffAI.on = NO;
    DPApplyAIRows();
    CHECK(!list.hiddenRowIndexes.count, "off: a long list shows every row again");
    [list scrollRowToVisible:60];
    show();
    CHECK(!list.hiddenRowIndexes.count, "off: rows that scroll in stay shown");

    DPTurnOffAI.on = YES;
    [list scrollRowToVisible:0];
    DPApplyAIRows();
    show();
    [list scrollRowToVisible:60];
    show();
    show();
    [list endUpdates];
    CHECK([list.hiddenRowIndexes containsIndex:2] && [list.hiddenRowIndexes containsIndex:60], "on again: both scrolled AI rows are hidden");
    gTitleChecks = 0;
    for (int i = 0; i < 20; i++) [list endUpdates];
    CHECK(gTitleChecks == 0, "DPIsAIRowView memoizes unchanged row views across repeated endUpdates: %ld checks", (long)gTitleChecks);
    CHECK([list.hiddenRowIndexes containsIndex:2] && [list.hiddenRowIndexes containsIndex:60], "off-screen hidden AI rows stay hidden across endUpdates");
    NSTableRowView *someRow = [list rowViewAtRow:58 makeIfNecessary:NO] ?: [list rowViewAtRow:59 makeIfNecessary:NO];
    CHECK(someRow != nil, "a visible non-AI row view exists near row 60");
    [someRow prepareForReuse];
    gTitleChecks = 0;
    [list endUpdates];
    CHECK(gTitleChecks > 0, "prepareForReuse invalidates the row view memo so recycled rows are re-evaluated");
    DPTurnOffAI.on = NO;
    DPApplyAIRows();
    CHECK(!list.hiddenRowIndexes.count, "off again: a long list shows every row");

    TestHiddenSuggestionsHeight(window);
    puts("PASS: Turn Off AI row lookup survives a throwing table, keeps its latch open, and shows every row when off");
}}
