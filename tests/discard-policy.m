#import "Patches/DiscardInactiveTabs/DiscardInactiveTabs.h"
#include <stdio.h>

static int failures;

static void expect(BOOL ok, NSString *name) {
    if (!ok) failures++;
    printf("%s %s\n", ok ? "ok  " : "FAIL", name.UTF8String);
}

static DPTabFacts idleTab(NSTimeInterval hiddenFor) { return (DPTabFacts){ .hiddenFor = hiddenFor, .tabPage = YES, .hasURL = YES }; }

int main(void) {
    @autoreleasepool {
        const NSTimeInterval limit = 2 * 3600, hour = 3600;
        expect(DPDiscardKeepReason(idleTab(3 * hour), limit) == nil, @"an idle tab past the limit is discarded");
        expect(DPDiscardKeepReason(idleTab(hour), limit) != nil, @"a tab hidden for less than the limit is kept");

        DPTabFacts edited = idleTab(3 * hour);
        edited.formEdits = YES;
        expect([DPDiscardKeepReason(edited, limit) containsString:@"typed"], @"a tab typed on is kept and says so");
        edited.hiddenFor = 25 * hour;
        expect(DPDiscardKeepReason(edited, limit) == nil, @"a tab typed on is discarded once hidden for a day");

        DPTabFacts loading = idleTab(25 * hour);
        loading.loading = YES;
        expect(DPDiscardKeepReason(loading, limit) == nil, @"a tab stuck loading is discarded once hidden for a day");

        DPTabFacts dirty = idleTab(48 * hour);
        dirty.dirtyTextField = YES;
        expect(DPDiscardKeepReason(dirty, limit) != nil, @"unsent text keeps a tab however long it is hidden");

        DPTabFacts kept = idleTab(48 * hour);
        kept.keptSite = YES;
        expect(DPDiscardKeepReason(kept, limit) != nil, @"a keep-alive site is never discarded");

        DPTabFacts helper = idleTab(48 * hour);
        helper.tabPage = NO;
        expect(DPDiscardKeepReason(helper, limit) != nil, @"a page that isn't a tab's is never discarded");

        DPTabFacts shown = idleTab(48 * hour);
        shown.visible = YES;
        expect(DPDiscardKeepReason(shown, limit) != nil, @"a tab on screen is never discarded");

        expect(DPDiscardCeilingFor(24 * hour) == 48 * hour, @"with a one-day limit, typed-on tabs wait two days");
        printf("discard-policy: %d failures\n", failures);
    }
    return failures != 0;
}
