#import "PinProgress.h"

@interface DPBridgePinProgress ()
@property (nonatomic, copy) NSString *requestedLiftFrom;
@property (nonatomic) BOOL observedLift;
@end

@implementation DPBridgePinProgress

- (void)observeParent:(NSString *)parent {
    if (self.originalFolder && ![self.originalFolder isEqual:parent]) self.observedLift = YES;
}

- (void)requestLiftFrom:(NSString *)parent {
    if (!self.originalFolder) self.originalFolder = parent;
    self.requestedLiftFrom = parent;
}

- (NSString *)describeFailure:(NSString *)error currentParent:(NSString *)parent confirmedPin:(NSNumber *)pin hasParentMap:(BOOL)hasParentMap {
    BOOL lifted = hasParentMap ? self.originalFolder && ![self.originalFolder isEqual:parent] : self.observedLift;
    if (self.phase == DPBridgePinEditing)
        return lifted ? @"Tab was moved out of its folder before unpinning failed" : error;
    BOOL unpinned = pin ? !pin.boolValue : self.phase == DPBridgePinClosingAfterUnpin;
    if (unpinned) return lifted ? @"Tab was unpinned from its folder before close failed — still open as unpinned" :
        @"Tab was unpinned before close failed — still open";
    if (!lifted) return error;
    return pin.boolValue ? @"Tab was moved out of its folder before close failed — still open as pinned" :
        @"Tab was moved out of its folder before close failed — still open";
}
@end
