#import "Patches/SyncBridge/SyncBridge.h"

static BOOL serving = YES;
static NSMutableArray<DPBridgeReply> *samples;
static useconds_t sampleCost;
BOOL DPBridgeIsServing(void) { return serving; }
void DPBridgeSnapshot(DPBridgeReply reply) {
    [samples addObject:reply];
    if (!sampleCost) return;
    usleep(sampleCost);
    reply(@{@"windows": @[]});
}
void DPBridgeSendChanged(void) {}

int main(void) {
    @autoreleasepool {
        samples = [NSMutableArray new];
        NSDictionary *old = @{@"windows": @[@"old"]}, *fresh = @{@"windows": @[@"fresh"]};
        __block NSDictionary *answer;
        DPBridgeTakeSnapshot(^(NSDictionary *snapshot) { answer = snapshot; });
        DPBridgeMarkChanged();
        DPBridgeReply first = samples[0];
        first(old);
        NSCAssert(samples.count == 2 && !answer, @"a change during collection starts a fresh sample without answering with stale windows");
        first(old);
        NSCAssert(!answer, @"an earlier sample can never answer after a fresh sample has started");
        samples[1](fresh);
        NSCAssert([answer isEqual:fresh], @"the waiting request receives the fresh sample");

        answer = nil;
        DPBridgeTakeSnapshot(^(NSDictionary *snapshot) { answer = snapshot; });
        serving = NO;
        DPBridgeStopSnapshots();
        samples[2](fresh);
        NSCAssert(!answer, @"shutting the bridge down drops replies from a sample still in flight");

        serving = YES;
        sampleCost = 100000;
        [samples removeAllObjects];
        DPBridgeObserve(1);
        NSDate *end = [NSDate dateWithTimeIntervalSinceNow:4.5];
        while (end.timeIntervalSinceNow > 0) {
            DPBridgeNoteWindowUpdate();
            [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        DPBridgeStopSnapshots();
        NSCAssert(samples.count >= 2 && samples.count <= 3,
                  @"while windows keep updating, a 100 ms snapshot repeats only every 2 s (got %lu in 4.5 s)", (unsigned long)samples.count);
        puts("all sync bridge snapshot checks passed");
    }
    return 0;
}
