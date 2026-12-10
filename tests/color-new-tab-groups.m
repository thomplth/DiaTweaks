#import "Patches/ColorNewTabGroups/ColorNewTabGroups.m"

static NSUInteger passes;
NSArray *DPTrackedBrowsers(void) { passes++; return @[]; }
id DPGroupingDelegate(id browser) { return nil; }

int main(void) {
    @autoreleasepool {
        NSString *domain = [@"com.diapatches.color-groups." stringByAppendingString:NSUUID.UUID.UUIDString];
        DPDefaults = [[NSUserDefaults alloc] initWithSuiteName:domain];
        DPSchedulePass();
        DPSchedulePass();
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
        NSCAssert(passes == 1, @"two requests before the scheduled pass runs only read the groups once");

        DPRunPass();
        DPSchedulePass();
        DPSchedulePass();
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
        NSCAssert(passes == 3, @"requests during an active pass coalesce into one follow-up pass");
        [DPDefaults removePersistentDomainForName:domain];
        puts("all color-new-tab-groups checks passed");
    }
    return 0;
}
