#import "SyncBridge.h"

// Longer than openInProfile's 3 s wait, so requests that overlap share one new window even when Dia never shows it.
static const NSTimeInterval DPBridgeWindowRequestLasts = 10;

static NSTimeInterval DPBridgeWindowRequestedAt = -1;

BOOL DPBridgeMayRequestWindow(NSTimeInterval now) {
    return DPBridgeWindowRequestedAt < 0 || now - DPBridgeWindowRequestedAt >= DPBridgeWindowRequestLasts;
}

void DPBridgeNoteWindowRequested(NSTimeInterval now) { DPBridgeWindowRequestedAt = now; }

void DPBridgeForgetWindowRequest(void) { DPBridgeWindowRequestedAt = -1; }

// Dia's loadBrowserContext:type:completion: has no documented timeout, so a load that never calls back is retried.
static const NSTimeInterval DPBridgeProfileLoadLasts = 30;

@interface DPBridgeProfileLoad : NSObject
@property (nonatomic, copy) NSString *profileID;
@property (nonatomic) NSTimeInterval startedAt;
@end

@implementation DPBridgeProfileLoad
@end

static NSMutableDictionary<NSString *, DPBridgeProfileLoad *> *DPBridgeProfileLoads;

DPBridgeProfileLoad *DPBridgeBeginProfileLoad(NSString *profileID, NSTimeInterval now) {
    if (!DPBridgeProfileLoads) DPBridgeProfileLoads = [NSMutableDictionary new];
    DPBridgeProfileLoad *load = DPBridgeProfileLoads[profileID];
    if (load && now - load.startedAt < DPBridgeProfileLoadLasts) return nil;
    load = [DPBridgeProfileLoad new];
    load.profileID = profileID;
    load.startedAt = now;
    DPBridgeProfileLoads[profileID] = load;
    return load;
}

void DPBridgeEndProfileLoad(DPBridgeProfileLoad *load) {
    if (DPBridgeProfileLoads[load.profileID] == load) [DPBridgeProfileLoads removeObjectForKey:load.profileID];
}
