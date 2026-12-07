// Hide Setup Suggestions against a real NSTableView, the way Dia drives its command bar.
//
// The patch collapses a setup row from tableView:heightOfRow:. It used to ask the table for the row's view from there with
// viewAtColumn:row:makeIfNecessary:, and AppKit throws NSTableViewException ("a rowView was requested from inside of the
// -heightOfRow delegate method. That is not supported!") for that on current macOS, even for a row it already has and even
// when the row is in range, which aborted Dia (#634). Older macOS only logs it, so the tables below also count row-view
// requests made while a height is being asked, which fails the same way on every macOS. The same AppKit also throws for a
// height of 0 ("The value must be > 0"), so a collapsed row is checked to be a sliver, not zero.
#import "StdPatch/StdPatch.h"
#import "runloop.h"
#import "watchdog.h"

DPPatch *const *DPPatches;
NSUInteger DPPatchCount;
BOOL DPTesting = YES;

#import "Patches/HideSetupSuggestions/HideSetupSuggestions.m"

static NSInteger gInHeight, gRequestsInHeight, gThrown;
static NSString *gFirstThrown;

@interface _TtC15BoostCommandBar19SuggestionTitleView : NSView
@end
@implementation _TtC15BoostCommandBar19SuggestionTitleView
@end

@interface _TtC15BoostCommandBar23SuggestionTableViewCell : NSTableCellView
@end
@implementation _TtC15BoostCommandBar23SuggestionTableViewCell
@end

// Counts the row views asked for while a height is being asked: the call that throws.
static void DPCountRequest(void) {
    if (gInHeight) gRequestsInHeight++;
}

@interface DPPlainTable : NSTableView
@end
@implementation DPPlainTable
- (NSView *)viewAtColumn:(NSInteger)column row:(NSInteger)row makeIfNecessary:(BOOL)make {
    DPCountRequest();
    return [super viewAtColumn:column row:row makeIfNecessary:make];
}
- (NSTableRowView *)rowViewAtRow:(NSInteger)row makeIfNecessary:(BOOL)make {
    DPCountRequest();
    return [super rowViewAtRow:row makeIfNecessary:make];
}
@end

// Dia's own table class. The patch also hooks its reloadData; DPPlainTable above is not hooked, and must work all the same.
@interface _TtCC15BoostCommandBar15SuggestionsViewP33_086B7AAC03146EB344074D77152861FE9TableView : DPPlainTable
@end
@implementation _TtCC15BoostCommandBar15SuggestionsViewP33_086B7AAC03146EB344074D77152861FE9TableView
@end

@interface _TtC15BoostCommandBar15SuggestionsView : NSView <NSTableViewDataSource, NSTableViewDelegate>
@property(nonatomic, copy) NSArray<NSString *> *titles;
@property(nonatomic, copy) NSArray<NSString *> *subtitles;
@property(nonatomic, copy) NSString *hiddenByDia;  // A title whose cell Dia hides itself.
@end
@implementation _TtC15BoostCommandBar15SuggestionsView
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return (NSInteger)self.titles.count; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSTableCellView *cell = [table makeViewWithIdentifier:@"suggestion" owner:nil];
    _TtC15BoostCommandBar19SuggestionTitleView *title;
    NSTextField *label, *subtitle;
    if (cell) {
        title = (_TtC15BoostCommandBar19SuggestionTitleView *)DPFindView(cell, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaSuggestionTitle); });
        label = (NSTextField *)DPFindView(title, ^BOOL(NSView *view) { return [view isKindOfClass:NSTextField.class]; });
        subtitle = (NSTextField *)DPFindView(cell, ^BOOL(NSView *view) {
            return [view isKindOfClass:NSTextField.class] && (!title || ![view isDescendantOf:title]);
        });
    } else {
        cell = [[_TtC15BoostCommandBar23SuggestionTableViewCell alloc] initWithFrame:NSMakeRect(0, 0, 400, 28)];
        cell.identifier = @"suggestion";
        title = [[_TtC15BoostCommandBar19SuggestionTitleView alloc] initWithFrame:NSMakeRect(0, 0, 200, 20)];
        label = [NSTextField labelWithString:@""];
        [title addSubview:label];
        subtitle = [NSTextField labelWithString:@""];
        subtitle.frame = NSMakeRect(200, 0, 200, 20);
        [cell addSubview:title];
        [cell addSubview:subtitle];
    }
    label.stringValue = self.titles[row];
    subtitle.stringValue = row >= 0 && row < (NSInteger)self.subtitles.count ? self.subtitles[row] : @"";
    cell.needsLayout = YES;
    cell.hidden = [self.titles[row] isEqual:self.hiddenByDia];
    return cell;
}
- (CGFloat)tableView:(NSTableView *)table heightOfRow:(NSInteger)row { return 28; }
- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row { return YES; }
@end

static CGFloat Probe_heightOfRow(NSView *self, SEL _cmd, NSTableView *table, NSInteger row) {
    gInHeight++;
    @try {
        return DPCallOriginal(Probe_heightOfRow, self, table, row);
    } @finally {
        gInHeight--;
    }
}

@interface DPTestWindow : NSWindow
@property(nonatomic) BOOL closed;
@end
@implementation DPTestWindow
- (BOOL)isVisible { return !self.closed; }
- (void)close {
    self.closed = YES;
    [super close];
}
@end

static int failures;

static void check(const char *what, BOOL ok) {
    if (!ok) printf("FAIL: %s\n", what), failures++;
}

static void noteException(NSException *exception) {
    gThrown++;
    if (!gFirstThrown) gFirstThrown = [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason];
    gInHeight = 0;
}

// Runs the layout, display and queued blocks that follow a change, as the main run loop does. An exception that escapes a
// queued block aborts the process, as it did Dia, so that fails the test by crashing it; the synchronous calls are caught.
static void settle(NSWindow *window) {
    for (int pass = 0; pass < 3; pass++) {
        @try {
            [window layoutIfNeeded];
            [window displayIfNeeded];
        } @catch (NSException *exception) {
            noteException(exception);
        }
        DPDrainMainQueue(0);
    }
}

// What Dia and AppKit do on their own: ask for every row's height again, here before any layout has run.
static void remeasure(NSTableView *table) {
    @try {
        [table noteHeightOfRowsWithIndexesChanged:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, (NSUInteger)table.numberOfRows)]];
    } @catch (NSException *exception) {
        noteException(exception);
    }
}

static Class DiaTable(void) { return _TtCC15BoostCommandBar15SuggestionsViewP33_086B7AAC03146EB344074D77152861FE9TableView.class; }

typedef struct {
    NSWindow *window;
    _TtC15BoostCommandBar15SuggestionsView *suggestions;
    NSTableView *table;
} DPBar;

static DPBar makeBar(Class tableClass, NSArray<NSString *> *titles) {
    DPBar bar;
    bar.window = [[DPTestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 420, 320) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    bar.window.releasedWhenClosed = NO;
    bar.suggestions = [[_TtC15BoostCommandBar15SuggestionsView alloc] initWithFrame:NSMakeRect(0, 0, 420, 320)];
    bar.suggestions.titles = titles;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:bar.suggestions.bounds];
    bar.table = [[tableClass alloc] initWithFrame:scroll.bounds];
    bar.table.headerView = nil;
    [bar.table addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"suggestion"]];
    bar.table.dataSource = bar.suggestions;
    bar.table.delegate = bar.suggestions;
    scroll.documentView = bar.table;
    [bar.suggestions addSubview:scroll];
    [bar.window.contentView addSubview:bar.suggestions];
    [bar.table reloadData];
    settle(bar.window);
    return bar;
}

static CGFloat heightOf(NSTableView *table, NSInteger row) { return [table rectOfRow:row].size.height; }

static NSTableCellView *cellAt(NSTableView *table, NSInteger row) {
    NSTableRowView *rowView = [table rowViewAtRow:row makeIfNecessary:NO];
    return (NSTableCellView *)DPFindView(rowView, ^BOOL(NSView *view) { return [view isKindOfClass:NSTableCellView.class]; });
}

static BOOL allReal(NSTableView *table, NSArray<NSString *> *titles) {
    for (NSInteger row = 0; row < (NSInteger)titles.count; row++) {
        NSTableCellView *cell = cellAt(table, row);
        if (!cell || cell.hidden || heightOf(table, row) != 28) return NO;
        if (![table.delegate tableView:table shouldSelectRow:row]) return NO;
    }
    return YES;
}

static void setTweak(BOOL on) {
    DPHideSetupSuggestions.on = on;
    DPHideSetupSuggestions.apply(&DPHideSetupSuggestions);
}

static NSArray<NSString *> *kMixed(void) {
    return @[ @"Upgrade Chat", @"Some Page", @"Import from another browser", @"Another Page", @"Sign in to Google Calendar", @"Import passwords", @"Third Page" ];
}

static BOOL isSetupRow(NSArray<NSString *> *titles, NSInteger row) { return [DPOnboardingTitles() containsObject:titles[row]]; }

static void checkCollapsed(const char *when, NSTableView *table, NSArray<NSString *> *titles) {
    char what[160];
    for (NSInteger row = 0; row < (NSInteger)titles.count; row++) {
        NSTableCellView *cell = cellAt(table, row);
        BOOL setup = isSetupRow(titles, row);
        snprintf(what, sizeof what, "%s: “%s” %s", when, titles[row].UTF8String, setup ? "collapses, hides and can't be picked" : "keeps its height, shows and can be picked");
        BOOL picked = [table.delegate tableView:table shouldSelectRow:row];
        check(what, cell && cell.hidden == setup && (setup ? heightOf(table, row) > 0 && heightOf(table, row) < 1 : heightOf(table, row) == 28) && picked == !setup);
        if (!setup) continue;
        // The command bar still takes the row's real height off the page, so it must read as collapsed and still be 28pt.
        snprintf(what, sizeof what, "%s: “%s” reads as collapsed", when, titles[row].UTF8String);
        check(what, DPIsCollapsedSetupRow(table, row));
        snprintf(what, sizeof what, "%s: collapsed “%s” still measures 28pt", when, titles[row].UTF8String);
        check(what, DPUncollapsedSuggestionRowHeight(table, row) == 28);
    }
    check("measuring a collapsed row asks the table for no row view", gRequestsInHeight == 0);
}

static void checkQuiet(const char *when) {
    char what[160];
    snprintf(what, sizeof what, "%s: no exception reached the run loop%s%s", when, gFirstThrown ? " — " : "", gFirstThrown.UTF8String ?: "");
    check(what, gThrown == 0);
    snprintf(what, sizeof what, "%s: no row view was asked for from inside heightOfRow (%ld)", when, (long)gRequestsInHeight);
    check(what, gRequestsInHeight == 0);
    gThrown = gRequestsInHeight = 0;
    gFirstThrown = nil;
}

static void testCollapseAndRestore(Class tableClass, const char *name) {
    NSArray<NSString *> *titles = kMixed();
    DPBar bar = makeBar(tableClass, titles);
    char when[96];

    setTweak(NO);
    settle(bar.window);
    snprintf(when, sizeof when, "%s, tweak off", name);
    check("off: every row has its height, shows and can be picked", allReal(bar.table, titles));
    check("off: no row reads as collapsed and every row measures 28pt",
          !DPIsCollapsedSetupRow(bar.table, 0) && DPUncollapsedSuggestionRowHeight(bar.table, 0) == 28);
    checkQuiet(when);

    setTweak(YES);
    settle(bar.window);
    snprintf(when, sizeof when, "%s, tweak on", name);
    checkCollapsed(when, bar.table, titles);
    checkQuiet(when);

    // Dia hands the table's rows to different suggestions: the same count, so the table can't tell anything moved.
    NSArray<NSString *> *real = @[ @"Some Page", @"Another Page", @"Third Page", @"Fourth Page", @"Fifth Page", @"Sixth Page", @"Seventh Page" ];
    bar.suggestions.titles = real;
    [bar.table reloadData];
    remeasure(bar.table);
    snprintf(when, sizeof when, "%s, rows reused, asked again before any layout", name);
    checkQuiet(when);
    settle(bar.window);
    snprintf(when, sizeof when, "%s, rows reused for real suggestions", name);
    check("a reused row is never left collapsed, hidden or unpickable", allReal(bar.table, real));
    checkQuiet(when);

    // And back to setup rows: they collapse again from the same cells.
    bar.suggestions.titles = titles;
    [bar.table reloadData];
    settle(bar.window);
    snprintf(when, sizeof when, "%s, setup rows come back", name);
    checkCollapsed(when, bar.table, titles);
    checkQuiet(when);

    setTweak(NO);
    settle(bar.window);
    snprintf(when, sizeof when, "%s, tweak turned off", name);
    check("turning the tweak off gives every row its height, view and selection back", allReal(bar.table, titles));
    checkQuiet(when);

    setTweak(YES);
    settle(bar.window);
    snprintf(when, sizeof when, "%s, tweak turned on again", name);
    checkCollapsed(when, bar.table, titles);
    checkQuiet(when);
    setTweak(NO);
    [bar.window close];
}

static void testRowCountChanges(Class tableClass, const char *name) {
    NSArray<NSString *> *titles = kMixed();
    DPBar bar = makeBar(tableClass, titles);
    char when[96];
    setTweak(YES);
    settle(bar.window);
    checkCollapsed("before the rows change", bar.table, titles);
    checkQuiet("before the rows change");

    // The setup rows are in the patch's own bookkeeping. Rows that go away must not leave stale entries behind.
    NSArray<NSString *> *fewer = @[ @"Upgrade Chat", @"Some Page", @"Another Page" ];
    bar.suggestions.titles = fewer;
    [bar.table reloadData];
    settle(bar.window);
    snprintf(when, sizeof when, "%s, rows shrink with reloadData", name);
    checkCollapsed(when, bar.table, fewer);
    checkQuiet(when);

    bar.suggestions.titles = kMixed();
    [bar.table reloadData];
    settle(bar.window);
    NSMutableArray<NSString *> *shrinking = [kMixed() mutableCopy];
    [shrinking removeObjectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 4)]];
    bar.suggestions.titles = shrinking;
    [bar.table removeRowsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 4)] withAnimation:NSTableViewAnimationEffectNone];
    settle(bar.window);
    snprintf(when, sizeof when, "%s, rows removed in place", name);
    checkCollapsed(when, bar.table, shrinking);
    checkQuiet(when);

    // The setup row goes and a real one arrives: same count, but row 0 is now someone else's. Asked before any layout.
    bar.suggestions.titles = kMixed();
    [bar.table reloadData];
    settle(bar.window);
    NSMutableArray<NSString *> *swapped = [kMixed() mutableCopy];
    [swapped removeObjectAtIndex:0];
    [swapped addObject:@"Eighth Page"];
    bar.suggestions.titles = swapped;
    [bar.table beginUpdates];
    [bar.table removeRowsAtIndexes:[NSIndexSet indexSetWithIndex:0] withAnimation:NSTableViewAnimationEffectNone];
    [bar.table insertRowsAtIndexes:[NSIndexSet indexSetWithIndex:swapped.count - 1] withAnimation:NSTableViewAnimationEffectNone];
    [bar.table endUpdates];
    snprintf(when, sizeof when, "%s, a row replaced before layout", name);
    check("a row that now holds a real suggestion is pickable at once", [bar.suggestions tableView:bar.table shouldSelectRow:0]);
    checkQuiet(when);
    settle(bar.window);
    checkCollapsed(when, bar.table, swapped);
    checkQuiet(when);

    setTweak(NO);
    [bar.window close];
}

static void testTableGoesAway(void) {
    DPBar bar = makeBar(DiaTable(), kMixed());
    setTweak(YES);
    @try {
        [bar.window layoutIfNeeded];
        [bar.window displayIfNeeded];
        // Laying the setup cells out queues the re-measure for the next turn; the table leaves before that turn comes.
        [bar.table.enclosingScrollView removeFromSuperview];
        check("the table left its window", bar.table.window == nil);
        DPDrainMainQueue(0);
    } @catch (NSException *exception) {
        noteException(exception);
    }
    checkQuiet("the table leaves its window before the re-measure");

    DPBar bare = makeBar(DiaTable(), kMixed());
    @try {
        [bare.window layoutIfNeeded];
        [bare.window displayIfNeeded];
        for (NSTableColumn *column in [bare.table.tableColumns copy]) [bare.table removeTableColumn:column];
        check("the table has no columns", bare.table.numberOfColumns == 0);
        DPDrainMainQueue(0);
        [bare.table reloadData];
        DPDrainMainQueue(0);
    } @catch (NSException *exception) {
        noteException(exception);
    }
    checkQuiet("the table loses its columns before the re-measure");

    // The table is gone altogether once the queued re-measure runs.
    @autoreleasepool {
        DPBar gone = makeBar(DiaTable(), kMixed());
        @try {
            [gone.window layoutIfNeeded];
            [gone.window displayIfNeeded];
            [gone.suggestions removeFromSuperview];
            [gone.window close];
        } @catch (NSException *exception) {
            noteException(exception);
        }
    }
    DPDrainMainQueue(0);
    checkQuiet("the whole command bar is released before the re-measure");

    setTweak(NO);
    [bar.window close];
    [bare.window close];
}

// A row with no view (scrolled away) has nothing to read: it keeps the height the table was last told.
static void testScrolledAway(void) {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    for (NSInteger i = 0; i < 60; i++) [titles addObject:[NSString stringWithFormat:@"Page %ld", (long)i]];
    titles[40] = @"Upgrade Chat";
    titles[41] = @"Import passwords";
    DPBar bar = makeBar(DiaTable(), titles);
    setTweak(YES);
    settle(bar.window);
    check("a setup row far below the fold has no view yet", [bar.table rowViewAtRow:40 makeIfNecessary:NO] == nil);
    check("it keeps its height until Dia shows it", heightOf(bar.table, 40) == 28);

    [bar.table scrollRowToVisible:41];
    settle(bar.window);
    check("scrolled into view, the setup rows collapse", cellAt(bar.table, 40).hidden && heightOf(bar.table, 40) < 1 && heightOf(bar.table, 41) < 1);
    check("and cannot be picked", ![bar.suggestions tableView:bar.table shouldSelectRow:40] && ![bar.suggestions tableView:bar.table shouldSelectRow:41]);

    [bar.table scrollRowToVisible:0];
    settle(bar.window);
    remeasure(bar.table);
    settle(bar.window);
    check("scrolled away again, they stay collapsed", heightOf(bar.table, 40) < 1 && heightOf(bar.table, 41) < 1);
    check("and cannot be picked", ![bar.suggestions tableView:bar.table shouldSelectRow:40]);
    check("the rows around them keep their height", heightOf(bar.table, 39) == 28 && heightOf(bar.table, 42) == 28);
    checkQuiet("a collapsed row scrolled out of view");
    setTweak(NO);
    [bar.window close];
}

// A cell Dia hid itself is Dia's to show: the tweak puts back what it changed and nothing more.
static void testDiaHiddenCell(void) {
    DPBar bar = makeBar(DiaTable(), kMixed());
    bar.suggestions.hiddenByDia = @"Import passwords";
    [bar.table reloadData];
    settle(bar.window);
    setTweak(YES);
    settle(bar.window);
    check("a setup cell Dia hid stays hidden with the tweak on", cellAt(bar.table, 5).hidden && heightOf(bar.table, 5) < 1);
    setTweak(NO);
    settle(bar.window);
    check("a setup cell Dia hid is not revealed by turning the tweak off", cellAt(bar.table, 5).hidden);
    check("the other setup cells are", !cellAt(bar.table, 0).hidden && heightOf(bar.table, 0) == 28);
    bar.suggestions.hiddenByDia = nil;
    [bar.table reloadData];
    settle(bar.window);
    check("a reused cell takes Dia's new state, not ours", allReal(bar.table, kMixed()));
    checkQuiet("a cell Dia hid itself");
    [bar.window close];
}

static BOOL patchHasClass(const DPPatch *patch, const char *name) {
    for (const char *const *cls = patch->classes; cls && *cls; cls++)
        if (strcmp(*cls, name) == 0) return YES;
    return NO;
}

static void testMetadataAndCLIA(void) {
    check("classes lists command bar suggestions, cell and title without P33 table class",
          patchHasClass(&DPHideSetupSuggestions, DPDiaCommandBarSuggestions)
          && patchHasClass(&DPHideSetupSuggestions, DPDiaSuggestionCell)
          && patchHasClass(&DPHideSetupSuggestions, DPDiaSuggestionTitle)
          && !patchHasClass(&DPHideSetupSuggestions, DPDiaSuggestionsTable));

    NSArray<NSString *> *titles = @[
        @"Slack",
        @"GitHub",
        @"Chat",
        @"Morning Brief",
        @"Calendar",
        @"Logins",
        @"Browser Data",
        @"— Connect your tools to get more from Chat",
    ];
    NSArray<NSString *> *subtitles = @[
        @"— Connect Slack to get a morning brief of everything you missed",
        @"— Switch to Tab",
        @"— Connect your tools to get more from Chat",
        @"— Connect your tools to get a morning brief of everything you missed",
        @"— Unlock meeting reminders",
        @"— Stay logged in to your sites",
        @"— Bring over your passwords, history and more",
        @"— Switch to Tab",
    ];
    DPBar bar = makeBar(DPPlainTable.class, titles);
    bar.suggestions.subtitles = subtitles;
    [bar.table reloadData];
    settle(bar.window);

    setTweak(NO);
    settle(bar.window);
    check("CLIA off: every row shows at 28pt", allReal(bar.table, titles));
    check("CLIA off: verify passes", DPHideSetupSuggestions.verify(&DPHideSetupSuggestions) == nil);
    checkQuiet("CLIA rows, tweak off");

    setTweak(YES);
    settle(bar.window);
    for (NSInteger row = 0; row < (NSInteger)titles.count; row++) {
        BOOL setup = [DPOnboardingSubtitles() containsObject:subtitles[row]];
        NSTableCellView *cell = cellAt(bar.table, row);
        BOOL picked = [bar.table.delegate tableView:bar.table shouldSelectRow:row];
        char what[160];
        snprintf(what, sizeof what, "CLIA on: row %ld (%s) %s", (long)row, titles[row].UTF8String,
                 setup ? "collapses, hides and can't be picked" : "keeps its height, shows and can be picked");
        check(what, cell && cell.hidden == setup && (setup ? heightOf(bar.table, row) > 0 && heightOf(bar.table, row) < 1 : heightOf(bar.table, row) == 28) && picked == !setup);
        if (!setup) continue;
        snprintf(what, sizeof what, "CLIA on: row %ld reads as collapsed and still measures 28pt", (long)row);
        check(what, DPIsCollapsedSetupRow(bar.table, row) && DPUncollapsedSuggestionRowHeight(bar.table, row) == 28);
    }
    check("CLIA on: verify passes", DPHideSetupSuggestions.verify(&DPHideSetupSuggestions) == nil);
    cellAt(bar.table, 0).hidden = NO;
    check("CLIA on: verify catches a visible setup suggestion", DPHideSetupSuggestions.verify(&DPHideSetupSuggestions) != nil);
    cellAt(bar.table, 0).hidden = YES;
    check("CLIA on: verify passes again once hidden", DPHideSetupSuggestions.verify(&DPHideSetupSuggestions) == nil);
    checkQuiet("CLIA rows, tweak on");

    // Reuse rows for real tabs ("— Switch to Tab") with the same row count.
    NSMutableArray<NSString *> *realSubtitles = [NSMutableArray array];
    for (NSUInteger i = 0; i < titles.count; i++) [realSubtitles addObject:@"— Switch to Tab"];
    bar.suggestions.subtitles = realSubtitles;
    [bar.table reloadData];
    remeasure(bar.table);
    checkQuiet("CLIA rows reused before layout");
    settle(bar.window);
    check("CLIA rows reused for real rows restore height, visibility and selection", allReal(bar.table, titles));
    check("CLIA rows reused: verify passes", DPHideSetupSuggestions.verify(&DPHideSetupSuggestions) == nil);
    checkQuiet("CLIA rows reused for real suggestions");

    // Restore CLIA subtitles, verify collapse, then toggle off.
    bar.suggestions.subtitles = subtitles;
    [bar.table reloadData];
    settle(bar.window);
    check("CLIA rows collapse again when subtitles return",
          cellAt(bar.table, 0).hidden && heightOf(bar.table, 0) < 1 && DPUncollapsedSuggestionRowHeight(bar.table, 0) == 28
          && cellAt(bar.table, 2).hidden && heightOf(bar.table, 2) < 1 && DPUncollapsedSuggestionRowHeight(bar.table, 2) == 28);

    setTweak(NO);
    settle(bar.window);
    check("CLIA toggled off: every row restores height, visibility and selection", allReal(bar.table, titles));
    check("CLIA toggled off: verify passes", DPHideSetupSuggestions.verify(&DPHideSetupSuggestions) == nil);
    checkQuiet("CLIA rows, tweak turned off");
    [bar.window close];
}

static void testCollapseOnDiaTable(void) { testCollapseAndRestore(DiaTable(), "Dia's table"); }
// Not Dia's table class, so the reloadData hook never runs: the rows the patch collapsed must be let go by what is in them.
static void testCollapseOnPlainTable(void) { testCollapseAndRestore(DPPlainTable.class, "a plain table"); }
static void testRowCountOnDiaTable(void) { testRowCountChanges(DiaTable(), "Dia's table"); }
static void testRowCountOnPlainTable(void) { testRowCountChanges(DPPlainTable.class, "a plain table"); }

int main(void) {
    @autoreleasepool {
        DPArmTestWatchdog(120);
        [NSApplication sharedApplication];
        DPPatch *patches[] = { &DPHideSetupSuggestions };
        DPPatches = patches;
        DPPatchCount = 1;

        DPHideSetupSuggestions.on = NO;
        DPHideSetupSuggestions.install();
        DPHook(DPDiaCommandBarSuggestions, @selector(tableView:heightOfRow:), (IMP)Probe_heightOfRow);

        DPRunTest(testCollapseOnDiaTable);
        DPRunTest(testCollapseOnPlainTable);
        DPRunTest(testRowCountOnDiaTable);
        DPRunTest(testRowCountOnPlainTable);
        DPRunTest(testTableGoesAway);
        DPRunTest(testScrolledAway);
        DPRunTest(testDiaHiddenCell);
        DPRunTest(testMetadataAndCLIA);

        if (failures) printf("%d failure(s)\n", failures);
        else printf("hide-setup-suggestions: all checks passed\n");
        return failures ? 1 : 0;
    }
}
