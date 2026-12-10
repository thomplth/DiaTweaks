#import "SyncBridge.h"

typedef NS_ENUM(NSInteger, DPBridgeCommandPhase) {
    DPBridgeCommandRunning,
    DPBridgeCommandInterrupted,
    DPBridgeCommandExecuted,
    DPBridgeCommandFailed,
};

@interface DPBridgeCommandRecord : NSObject
@property (nonatomic, readonly) DPBridgeCommandPhase phase;
@property (nonatomic, readonly, copy) NSString *error;
@property (nonatomic, readonly) NSTimeInterval at;
@property (nonatomic, readonly) NSMutableArray<DPBridgeActionReply> *replies;
@end

@implementation DPBridgeCommandRecord
- (instancetype)initWithPhase:(DPBridgeCommandPhase)phase error:(NSString *)error at:(NSTimeInterval)at {
    if (!(self = [super init])) return nil;
    _phase = phase;
    _error = phase == DPBridgeCommandFailed ? [error copy] : nil;
    _at = at;
    _replies = phase == DPBridgeCommandRunning ? [NSMutableArray new] : nil;
    return self;
}

+ (instancetype)running { return [[self alloc] initWithPhase:DPBridgeCommandRunning error:nil at:NSDate.date.timeIntervalSince1970]; }

+ (instancetype)finished:(DPBridgeOutcome)outcome error:(NSString *)error {
    return [[self alloc] initWithPhase:outcome == DPBridgeExecuted ? DPBridgeCommandExecuted : DPBridgeCommandFailed error:error
                                    at:NSDate.date.timeIntervalSince1970];
}

+ (instancetype)fromJSON:(id)entry {
    if (![entry isKindOfClass:NSDictionary.class] || ![entry[@"timestamp"] isKindOfClass:NSNumber.class]) return nil;
    NSTimeInterval at = [entry[@"timestamp"] doubleValue];
    id status = entry[@"status"];
    if ([status isEqual:@"executed"]) return [[self alloc] initWithPhase:DPBridgeCommandExecuted error:nil at:at];
    if ([status isEqual:@"in_progress"]) return [[self alloc] initWithPhase:DPBridgeCommandInterrupted error:nil at:at];
    if ([status isEqual:@"failed"] && [entry[@"error"] isKindOfClass:NSString.class])
        return [[self alloc] initWithPhase:DPBridgeCommandFailed error:entry[@"error"] at:at];
    return nil;
}

- (NSString *)status {
    return @[ @"in_progress", @"in_progress", @"executed", @"failed" ][self.phase];
}

- (NSDictionary *)json {
    NSMutableDictionary *json = [@{@"status": self.status, @"timestamp": @(self.at)} mutableCopy];
    json[@"error"] = self.error;
    return json;
}
@end

static NSMutableDictionary<NSString *, DPBridgeCommandRecord *> *DPBridgeCommands;

static NSString *DPBridgeCommandResultsPath(void) { return DPAppSupport(@"DiaPatches/command-outcomes.json"); }

static BOOL DPBridgeSaveCommandResults(void) {
    NSMutableDictionary *json = [NSMutableDictionary new];
    for (NSString *commandID in DPBridgeCommands) json[commandID] = DPBridgeCommands[commandID].json;
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:json options:0 error:&error];
    if (data && [data writeToFile:DPBridgeCommandResultsPath() options:NSDataWritingAtomic error:&error]) return YES;
    NSLog(@"DiaPatches: could not save bridge command outcomes: %@", error.localizedDescription);
    return NO;
}

static BOOL DPBridgePruneCommandResults(void) {
    NSTimeInterval cutoff = NSDate.date.timeIntervalSince1970 - 900;
    NSUInteger count = DPBridgeCommands.count;
    for (NSString *commandID in DPBridgeCommands.allKeys) {
        DPBridgeCommandRecord *record = DPBridgeCommands[commandID];
        if (record.phase != DPBridgeCommandRunning && record.at < cutoff) [DPBridgeCommands removeObjectForKey:commandID];
    }
    return count != DPBridgeCommands.count;
}

void DPBridgeLoadCommandResults(void) {
    if (DPBridgeCommands) return;
    DPBridgeCommands = [NSMutableDictionary new];
    NSData *data = [NSData dataWithContentsOfFile:DPBridgeCommandResultsPath()];
    id stored = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![stored isKindOfClass:NSDictionary.class]) return;
    for (NSString *commandID in stored) {
        DPBridgeCommandRecord *record = [commandID isKindOfClass:NSString.class] && commandID.length ? [DPBridgeCommandRecord fromJSON:stored[commandID]] : nil;
        if (record) DPBridgeCommands[commandID] = record;
    }
    if (DPBridgePruneCommandResults()) DPBridgeSaveCommandResults();
}

void DPBridgeReadCommandStatus(NSString *commandID, DPBridgeReply reply) {
    DPBridgeLoadCommandResults();
    if (DPBridgePruneCommandResults()) DPBridgeSaveCommandResults();
    DPBridgeCommandRecord *record = DPBridgeCommands[commandID];
    NSMutableDictionary *status = [@{@"state": record ? record.status : @"unknown"} mutableCopy];
    status[@"error"] = record.error;
    if (record && record.phase <= DPBridgeCommandInterrupted) status[@"isRunning"] = @(record.phase == DPBridgeCommandRunning);
    reply(status);
}

static NSString *const DPBridgeRetryablePrefix = @"retryable: ";

static NSString *DPBridgeReplyError(DPBridgeOutcome outcome, NSString *error) {
    if (outcome != DPBridgeNotAttempted || [error hasPrefix:DPBridgeRetryablePrefix]) return error;
    return [DPBridgeRetryablePrefix stringByAppendingString:error ?: @"command was not attempted"];
}

DPBridgeOutcome DPBridgeOutcomeOf(NSString *error) {
    if (!error) return DPBridgeExecuted;
    return [error hasPrefix:DPBridgeRetryablePrefix] ? DPBridgeNotAttempted : DPBridgeFailed;
}

void DPBridgeRunJournaledCommand(NSString *commandID, BOOL canRetryInterrupted, void (^run)(DPBridgeCommandDone), DPBridgeActionReply reply) {
    if (!commandID.length) return run(^(DPBridgeOutcome outcome, NSString *error) { reply(DPBridgeReplyError(outcome, error)); });
    DPBridgeLoadCommandResults();
    if (DPBridgePruneCommandResults()) DPBridgeSaveCommandResults();
    DPBridgeCommandRecord *previous = DPBridgeCommands[commandID];
    if (previous) switch (previous.phase) {
        case DPBridgeCommandRunning:
            return [previous.replies addObject:[reply copy]];
        case DPBridgeCommandInterrupted:
            if (!canRetryInterrupted) return reply(@"retryable: command outcome pending");
            break;
        case DPBridgeCommandExecuted:
        case DPBridgeCommandFailed:
            return reply(previous.error);
    }
    DPBridgeCommandRecord *running = [DPBridgeCommandRecord running];
    DPBridgeCommands[commandID] = running;
    if (!DPBridgeSaveCommandResults()) {
        DPBridgeCommands[commandID] = previous;
        return reply(@"retryable: command journal unavailable");
    }
    [running.replies addObject:[reply copy]];
    run(^(DPBridgeOutcome outcome, NSString *error) {
        if (DPBridgeCommands[commandID] != running) return;
        DPBridgeCommands[commandID] = outcome == DPBridgeNotAttempted ? previous : [DPBridgeCommandRecord finished:outcome error:error];
        DPBridgePruneCommandResults();
        DPBridgeSaveCommandResults();
        NSString *replyError = DPBridgeReplyError(outcome, error);
        for (DPBridgeActionReply send in running.replies) send(replyError);
    });
}

void DPBridgeRunCommand(NSString *commandID, void (^run)(DPBridgeActionReply), DPBridgeActionReply reply) {
    DPBridgeRunJournaledCommand(commandID, NO, ^(DPBridgeCommandDone done) {
        run(^(NSString *error) { done(DPBridgeOutcomeOf(error), error); });
    }, reply);
}
