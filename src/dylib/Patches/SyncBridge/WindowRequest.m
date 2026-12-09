#import "SyncBridge.h"

// Longer than openInProfile's 3 s wait, so requests that overlap share one new window even when Dia never shows it.
static const NSTimeInterval DPBridgeWindowRequestLasts = 10;

static NSTimeInterval DPBridgeWindowRequestedAt = -1;

BOOL DPBridgeMayRequestWindow(NSTimeInterval now) {
    return DPBridgeWindowRequestedAt < 0 || now - DPBridgeWindowRequestedAt >= DPBridgeWindowRequestLasts;
}

void DPBridgeNoteWindowRequested(NSTimeInterval now) { DPBridgeWindowRequestedAt = now; }

void DPBridgeForgetWindowRequest(void) { DPBridgeWindowRequestedAt = -1; }
