#import "Patches/SyncBridge/SyncBridge.h"

static NSString *DPTestHome;
NSString *DPAppSupport(NSString *path) { return [DPTestHome stringByAppendingPathComponent:[path substringFromIndex:@"DiaPatches/".length]]; }

static int failures;
static void expect(BOOL ok, NSString *what) {
    if (ok) return;
    failures++;
    printf("FAIL %s\n", what.UTF8String);
}

static NSDictionary *statusOf(NSString *commandID) {
    __block NSDictionary *status;
    DPBridgeReadCommandStatus(commandID, ^(NSDictionary *response) { status = response; });
    return status;
}

int main(void) {
    @autoreleasepool {
        DPTestHome = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:DPTestHome withIntermediateDirectories:YES attributes:nil error:nil];
        NSNumber *now = @(NSDate.date.timeIntervalSince1970);
        NSDictionary *saved = @{
            @"crashed": @{@"status": @"in_progress", @"timestamp": now},
            @"closed": @{@"status": @"executed", @"timestamp": now},
            @"refused": @{@"status": @"failed", @"error": @"Dia tab not found", @"timestamp": now},
        };
        [[NSJSONSerialization dataWithJSONObject:saved options:0 error:nil] writeToFile:DPAppSupport(@"DiaPatches/command-outcomes.json") atomically:YES];

        NSDictionary *crashed = statusOf(@"crashed");
        expect([crashed[@"state"] isEqual:@"in_progress"] && [crashed[@"isRunning"] isEqual:@NO],
               @"a command left in progress by a crash reads as in progress and not running after a reload");
        __block NSString *answer = @"unset";
        __block BOOL ran = NO;
        DPBridgeRunJournaledCommand(@"crashed", NO, ^(DPBridgeCommandDone done) { ran = YES; }, ^(NSString *error) { answer = error; });
        expect(!ran && [answer isEqual:@"retryable: command outcome pending"], @"a command interrupted by a crash isn't run again blindly");
        expect([statusOf(@"closed")[@"state"] isEqual:@"executed"] && statusOf(@"closed")[@"isRunning"] == nil, @"an executed command reads as executed");
        DPBridgeRunJournaledCommand(@"refused", NO, ^(DPBridgeCommandDone done) { ran = YES; }, ^(NSString *error) { answer = error; });
        expect(!ran && [answer isEqual:@"Dia tab not found"], @"a failed command answers its stored error without running again");

        __block DPBridgeCommandDone first;
        __block NSString *firstAnswer = @"unset", *waiterAnswer = @"unset";
        DPBridgeRunJournaledCommand(@"close-1", NO, ^(DPBridgeCommandDone done) { first = done; }, ^(NSString *error) { firstAnswer = error; });
        DPBridgeRunJournaledCommand(@"close-1", NO, ^(DPBridgeCommandDone done) { ran = YES; }, ^(NSString *error) { waiterAnswer = error; });
        expect(!ran && [statusOf(@"close-1")[@"isRunning"] isEqual:@YES], @"a second request for a running command waits for it instead of running");
        first(DPBridgeNotAttempted, @"Dia did not complete the action");
        NSString *retryableTimeout = @"retryable: Dia did not complete the action";
        expect([firstAnswer isEqual:retryableTimeout] && [waiterAnswer isEqual:retryableTimeout],
               @"an unattempted timeout sends the client a retryable error for every request");
        expect([statusOf(@"close-1")[@"state"] isEqual:@"unknown"], @"a command abandoned before it changed anything leaves no outcome behind");
        __block NSString *retryAnswer = @"unset";
        DPBridgeRunJournaledCommand(@"close-1", NO, ^(DPBridgeCommandDone done) {
            ran = YES;
            done(DPBridgeExecuted, nil);
        }, ^(NSString *error) { retryAnswer = error; });
        expect(ran && retryAnswer == nil && [statusOf(@"close-1")[@"state"] isEqual:@"executed"],
               @"a command abandoned before it changed anything runs when retried with the same commandId");

        DPBridgeRunJournaledCommand(nil, NO, ^(DPBridgeCommandDone done) {
            done(DPBridgeNotAttempted, @"Dia did not complete the action");
        }, ^(NSString *error) { answer = error; });
        expect([answer isEqual:retryableTimeout], @"an unattempted timeout sends a retryable error without a command ID too");

        ran = NO;
        DPBridgeRunJournaledCommand(@"close-2", NO, ^(DPBridgeCommandDone done) { done(DPBridgeFailed, @"Dia did not complete the action"); }, ^(NSString *error) {});
        DPBridgeRunJournaledCommand(@"close-2", NO, ^(DPBridgeCommandDone done) { ran = YES; }, ^(NSString *error) { answer = error; });
        expect(!ran && [answer isEqual:@"Dia did not complete the action"], @"a command that failed partway answers its failure instead of running twice");

        NSDictionary *onDisk = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:DPAppSupport(@"DiaPatches/command-outcomes.json")] options:0 error:nil];
        expect([onDisk[@"close-1"][@"status"] isEqual:@"executed"] && [onDisk[@"close-2"][@"status"] isEqual:@"failed"]
                   && [onDisk[@"close-2"][@"error"] isEqual:@"Dia did not complete the action"] && [onDisk[@"crashed"][@"status"] isEqual:@"in_progress"],
               @"the journal keeps its on-disk status strings");

        expect(DPBridgeMayRequestWindow(100), @"with no window requested, openInProfile may ask for one");
        DPBridgeNoteWindowRequested(100);
        expect(!DPBridgeMayRequestWindow(102.5), @"a second openInProfile shortly after waits for the window already requested");
        expect(!DPBridgeMayRequestWindow(103.1), @"the window request outlives the first openInProfile's own deadline");
        expect(DPBridgeMayRequestWindow(110), @"a window request that never produced a window expires");
        DPBridgeNoteWindowRequested(200);
        DPBridgeForgetWindowRequest();
        expect(DPBridgeMayRequestWindow(200.1), @"once a window appears, the next openInProfile may ask for another");

        DPBridgeProfileLoad *firstLoad = DPBridgeBeginProfileLoad(@"Profile 1", 500);
        expect(firstLoad && !DPBridgeBeginProfileLoad(@"Profile 1", 510), @"a profile already loading isn't asked to load again");
        expect(DPBridgeBeginProfileLoad(@"Profile 2", 510) != nil, @"another profile loads alongside it");
        DPBridgeProfileLoad *retryLoad = DPBridgeBeginProfileLoad(@"Profile 1", 531);
        expect(retryLoad != nil, @"a profile load that never called back is tried again");
        DPBridgeEndProfileLoad(firstLoad);
        expect(!DPBridgeBeginProfileLoad(@"Profile 1", 531.5), @"a late profile load callback leaves its replacement running");
        DPBridgeEndProfileLoad(retryLoad);
        expect(DPBridgeBeginProfileLoad(@"Profile 1", 532) != nil, @"a finished profile load lets the next one start");

        [NSFileManager.defaultManager removeItemAtPath:DPTestHome error:nil];
    }
    if (!failures) printf("all sync bridge journal checks passed\n");
    return failures ? 1 : 0;
}
