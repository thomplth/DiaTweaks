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

static NSMutableDictionary<NSString *, NSNumber *> *DPBridgeProfileLoadsSince;

BOOL DPBridgeBeginProfileLoad(NSString *profileID, NSTimeInterval now) {
    if (!DPBridgeProfileLoadsSince) DPBridgeProfileLoadsSince = [NSMutableDictionary new];
    NSNumber *since = DPBridgeProfileLoadsSince[profileID];
    if (since && now - since.doubleValue < DPBridgeProfileLoadLasts) return NO;
    DPBridgeProfileLoadsSince[profileID] = @(now);
    return YES;
}

void DPBridgeEndProfileLoad(NSString *profileID) { [DPBridgeProfileLoadsSince removeObjectForKey:profileID]; }
