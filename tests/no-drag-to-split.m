#import "StdPatch/StdPatch.h"

BOOL DPTesting = YES;
static BOOL gSavedOn;
BOOL DPSavedOn(DPPatch *patch) { return gSavedOn; }
void DPHandOffAndQuit(NSArray<NSString *> *arguments) {}

#import "Patches/NoDragToSplit/NoDragToSplit.m"

static NSString *const kSplitOff = @"drag-to-combine-tabs-into-split-enabled=false";

static NSString *overridesAfterLaunch(BOOL on, NSString *launchedWith) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setVolatileDomain:launchedWith ? @{ @"transientFeatureFlagOverrides" : launchedWith, @"other" : @"kept" } : @{ @"other" : @"kept" }
                        forName:NSArgumentDomain];
    DPNoDragToSplit.on = gSavedOn = on;
    DPNoDragToSplit.install();
    NSCAssert([[defaults stringForKey:@"other"] isEqual:@"kept"], @"other launch arguments survive");
    return [[NSUserDefaults new] stringForKey:@"transientFeatureFlagOverrides"];
}

static void expect(NSString *behaviour, NSString *actual, NSString *expected) {
    NSCAssert(actual == expected || [actual isEqual:expected], @"%@: expected %@, got %@", behaviour, expected, actual);
}

int main(void) {
    @autoreleasepool {
        expect(@"turned on, Dia launches with drag to split off", overridesAfterLaunch(YES, nil), kSplitOff);
        expect(@"turned off, Dia launches with its own flags", overridesAfterLaunch(NO, nil), nil);
        expect(@"turned on, it replaces another override because Dia reads only one", overridesAfterLaunch(YES, @"sync-enabled=false"), kSplitOff);
        expect(@"turned off, an override Dia was launched with is untouched", overridesAfterLaunch(NO, @"sync-enabled=false"), @"sync-enabled=false");
        puts("no drag to split: ok");
    }
}
