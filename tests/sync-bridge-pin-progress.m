#import "Patches/SyncBridge/PinProgress.h"

int main(void) {
    @autoreleasepool {
        DPBridgePinProgress *progress = [DPBridgePinProgress new];
        progress.phase = DPBridgePinAwaitingPinnedClose;
        progress.originalFolder = @"folder";
        [progress requestLiftFrom:@"folder"];
        [progress observeParent:nil];
        NSString *error = @"Dia could not close the tab";
        NSString *unknown = [progress describeFailure:error currentParent:nil confirmedPin:nil hasParentMap:YES];
        NSCAssert([unknown isEqual:@"Tab was moved out of its folder before close failed — still open"],
                  @"a tab moved out of a folder is only reported as unpinned when its pin state was confirmed");
        NSString *pinned = [progress describeFailure:error currentParent:nil confirmedPin:@YES hasParentMap:YES];
        NSCAssert([pinned hasSuffix:@"still open as pinned"], @"a failed close reports that a tab lifted out of its folder is still pinned");
        progress.phase = DPBridgePinClosingAfterUnpin;
        NSString *unpinned = [progress describeFailure:error currentParent:nil confirmedPin:nil hasParentMap:NO];
        NSCAssert([unpinned hasSuffix:@"still open as unpinned"], @"a failed close retains the verified unpin after the sidebar model goes away");
        puts("all sync bridge pin progress checks passed");
    }
    return 0;
}
