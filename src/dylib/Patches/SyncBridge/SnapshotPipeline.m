#import "SyncBridge.h"

typedef NS_ENUM(NSUInteger, DPBridgeSamplePhase) { DPBridgeSampleCollecting, DPBridgeSampleInvalidated };

@interface DPBridgeSample : NSObject
@property (nonatomic) DPBridgeSamplePhase phase;
@property (nonatomic) NSMutableArray<DPBridgeReply> *replies;
@end

@implementation DPBridgeSample
@end

@interface DPBridgeObservation : NSObject
@property (nonatomic) dispatch_source_t timer;
@property (nonatomic) NSArray *windows;
@property (nonatomic) BOOL changed, windowUpdated;
@property (nonatomic) NSTimeInterval nextEvent, lastSample, sampleCost;
@end

@implementation DPBridgeObservation
- (void)dealloc { dispatch_source_cancel(_timer); }
@end

static DPBridgeSample *DPBridgeCurrentSample;

static const double DPBridgeActiveShare = 0.05, DPBridgeIdleShare = 0.025;
static const NSTimeInterval DPBridgeIdleInterval = 2;

static BOOL DPBridgeSampleDue(DPBridgeObservation *observing, NSTimeInterval now) {
    if (!observing.windows) return YES;
    NSTimeInterval since = now - observing.lastSample;
    if (observing.changed || observing.windowUpdated) return since >= observing.sampleCost / DPBridgeActiveShare;
    return since >= MAX(DPBridgeIdleInterval, observing.sampleCost / DPBridgeIdleShare);
}
static DPBridgeObservation *DPBridgeObservationSession;

void DPBridgeMarkChanged(void) {
    if (!DPBridgeIsServing()) return;
    DPBridgeCurrentSample.phase = DPBridgeSampleInvalidated;
    DPBridgeObservationSession.windows = nil;
    DPBridgeObservationSession.changed = NO;
    DPBridgeSendChanged();
}

static void DPBridgeCollectSnapshot(NSMutableArray<DPBridgeReply> *replies) {
    DPBridgeSample *sample = [DPBridgeSample new];
    sample.replies = replies;
    DPBridgeCurrentSample = sample;
    DPBridgeObservation *observing = DPBridgeObservationSession;
    NSTimeInterval started = NSProcessInfo.processInfo.systemUptime;
    observing.lastSample = started;
    observing.windowUpdated = NO;
    __weak DPBridgeObservation *samplingFor = observing;
    DPBridgeSnapshot(^(NSDictionary *snapshot) {
        if (DPBridgeCurrentSample != sample) return;
        if (sample.phase == DPBridgeSampleInvalidated) return DPBridgeCollectSnapshot(replies);
        DPBridgeCurrentSample = nil;
        DPBridgeObservation *observing = samplingFor;
        if (observing && observing == DPBridgeObservationSession) {
            NSArray *windows = snapshot[@"windows"];
            if (observing.windows && ![observing.windows isEqualToArray:windows]) observing.changed = YES;
            observing.windows = windows;
            NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
            if (observing.changed && now >= observing.nextEvent) {
                observing.changed = NO;
                observing.nextEvent = now + 1;
                DPBridgeSendChanged();
            }
        }
        for (DPBridgeReply send in replies) send(snapshot);
    });
    observing.sampleCost = NSProcessInfo.processInfo.systemUptime - started;
}

void DPBridgeTakeSnapshot(DPBridgeReply reply) {
    if (!DPBridgeIsServing()) return;
    DPBridgeSample *sample = DPBridgeCurrentSample;
    NSMutableArray<DPBridgeReply> *replies = sample ? sample.replies : [NSMutableArray new];
    if (reply) [replies addObject:[reply copy]];
    if (!sample) DPBridgeCollectSnapshot(replies);
}

void DPBridgeObserve(NSUInteger clients) {
    if (!clients || !DPBridgeIsServing()) {
        DPBridgeObservationSession = nil;
        return;
    }
    if (DPBridgeObservationSession) return;
    DPBridgeObservation *observing = [DPBridgeObservation new];
    observing.timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    DPBridgeObservationSession = observing;
    dispatch_source_set_timer(observing.timer, DISPATCH_TIME_NOW, NSEC_PER_SEC, 100 * NSEC_PER_MSEC);
    __weak DPBridgeObservation *weakObservation = observing;
    dispatch_source_set_event_handler(observing.timer, ^{
        DPBridgeObservation *current = weakObservation;
        if (!current || current != DPBridgeObservationSession) return;
        if (DPBridgeSampleDue(current, NSProcessInfo.processInfo.systemUptime)) DPBridgeTakeSnapshot(nil);
    });
    dispatch_activate(observing.timer);
}

void DPBridgeStopSnapshots(void) {
    DPBridgeCurrentSample = nil;
    DPBridgeObservationSession = nil;
}

void DPBridgeNoteWindowUpdate(void) { DPBridgeObservationSession.windowUpdated = YES; }
