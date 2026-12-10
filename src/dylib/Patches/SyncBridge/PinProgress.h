#import <Foundation/Foundation.h>

typedef NS_ENUM(NSUInteger, DPBridgePinPhase) {
    DPBridgePinEditing,
    DPBridgePinAwaitingPinnedClose,
    DPBridgePinClosingAfterUnpin,
};

@interface DPBridgePinProgress : NSObject
@property (nonatomic) DPBridgePinPhase phase;
@property (nonatomic, copy) NSString *originalFolder;
@property (nonatomic, copy, readonly) NSString *requestedLiftFrom;
- (void)observeParent:(NSString *)parent;
- (void)requestLiftFrom:(NSString *)parent;
- (NSString *)describeFailure:(NSString *)error currentParent:(NSString *)parent confirmedPin:(NSNumber *)pin hasParentMap:(BOOL)hasParentMap;
@end
