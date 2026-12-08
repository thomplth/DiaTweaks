#import "SyncBridge.h"
#import <os/lock.h>

extern DPPatch DPSyncBridge;

_Atomic(uint64_t) DPBridgeGeneration;

static BOOL DPBridgeLaunched, DPBridgeServing;
static dispatch_source_t DPBridgeObserver;
static BOOL DPBridgeCreatingWindow;
static os_unfair_lock DPBridgeOpenTasksLock = OS_UNFAIR_LOCK_INIT;
static NSMutableSet<NSTask *> *DPBridgeOpenTasks;
static NSMutableArray<void (^)(NSDictionary *)> *DPBridgeSnapshotReplies;
static NSArray *DPBridgePreviousWindows;
static BOOL DPBridgeChanged, DPBridgeWindowUpdated, DPBridgeSnapshotStale;
static NSTimeInterval DPBridgeNextEvent, DPBridgeLastSample;

void DPBridgeMarkChanged(void) {
    if (!DPBridgeServing) return;
    DPBridgeSnapshotStale = YES;
    DPBridgePreviousWindows = nil;
    DPBridgeChanged = NO;
    DPBridgeSendChanged();
}

static void DPBridgeCollectSnapshot(void) {
    NSMutableArray *replies = DPBridgeSnapshotReplies;
    DPBridgeLastSample = NSProcessInfo.processInfo.systemUptime;
    DPBridgeWindowUpdated = NO;
    DPBridgeSnapshotStale = NO;
    DPBridgeSnapshot(^(NSDictionary *snapshot) {
        if (DPBridgeSnapshotReplies != replies) return;
        if (DPBridgeSnapshotStale) return DPBridgeCollectSnapshot();
        DPBridgeSnapshotReplies = nil;
        NSArray *windows = snapshot[@"windows"];
        if (DPBridgePreviousWindows && ![DPBridgePreviousWindows isEqualToArray:windows]) DPBridgeChanged = YES;
        DPBridgePreviousWindows = windows;
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (DPBridgeChanged && now >= DPBridgeNextEvent) {
            DPBridgeChanged = NO;
            DPBridgeNextEvent = now + 1;
            DPBridgeSendChanged();
        }
        for (void (^send)(NSDictionary *) in replies) send(snapshot);
    });
}

static void DPBridgeTakeSnapshot(void (^reply)(NSDictionary *)) {
    BOOL collecting = DPBridgeSnapshotReplies != nil;
    if (!collecting) DPBridgeSnapshotReplies = [NSMutableArray new];
    if (reply) [DPBridgeSnapshotReplies addObject:[reply copy]];
    if (!collecting) DPBridgeCollectSnapshot();
}

static void DPBridgeObserve(NSUInteger clients) {
    if ((!clients || !DPBridgeServing) && DPBridgeObserver) {
        dispatch_source_cancel(DPBridgeObserver);
        DPBridgeObserver = nil;
        DPBridgePreviousWindows = nil;
        DPBridgeChanged = NO;
    }
    if (!clients || !DPBridgeServing || DPBridgeObserver) return;
    DPBridgeObserver = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(DPBridgeObserver, DISPATCH_TIME_NOW, NSEC_PER_SEC, 100 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(DPBridgeObserver, ^{
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (!DPBridgePreviousWindows || DPBridgeChanged || DPBridgeWindowUpdated || now - DPBridgeLastSample >= 2) DPBridgeTakeSnapshot(nil);
    });
    dispatch_activate(DPBridgeObserver);
}

static NSInteger DPBridgeProfileMatch(id profile, NSDictionary *ids, NSString *requestedID, NSString *requestedName) {
    NSString *name = DPBridgeText(profile, @selector(name));
    NSString *identifier = DPBridgeProfileID(profile, ids);
    BOOL sameName = requestedName.length && [name isEqualToString:requestedName];
    if (requestedID.length && [identifier isEqualToString:requestedID]) return sameName ? 3 : 2;
    return sameName && (!requestedID.length || [identifier isEqualToString:name]) ? 1 : 0;
}

static void DPBridgeMakeTab(NSString *windowID, NSString *profileName, NSURL *url, BOOL focus,
                            uint64_t startGen, void (^done)(NSString *)) {
    NSString *source = [NSString stringWithFormat:
        @"on run argv\n"
         "set targetWindow to item 1 of argv\n"
         "set targetName to item 2 of argv\n"
         "set targetURL to item 3 of argv\n"
         "set shouldFocus to item 4 of argv is \"1\"\n"
         "with timeout of 5 seconds\n"
         "tell application id \"%@\"\n"
         "set matchingProfiles to {}\n"
         "repeat with candidate in profiles of window id targetWindow\n"
         "considering case\n"
         "if name of candidate is targetName then set end of matchingProfiles to contents of candidate\n"
         "end considering\n"
         "end repeat\n"
         "if (count of matchingProfiles) is not 1 then error \"Dia could not uniquely identify the destination profile\"\n"
         "set targetProfile to item 1 of matchingProfiles\n"
         "set newTab to make new tab at end of tabs of targetProfile with properties {URL:targetURL}\n"
         "if shouldFocus then focus newTab\n"
         "end tell\n"
         "end timeout\n"
         "return missing value\n"
         "end run", NSBundle.mainBundle.bundleIdentifier];

    // Dia answers its own Apple events on the main thread, so waiting here would time out.
    NSTask *task = [NSTask new];
    NSPipe *errors = [NSPipe pipe];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
    task.arguments = @[@"-e", source, @"--", windowID, profileName, url.absoluteString, focus ? @"1" : @"0"];
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = errors;
    task.terminationHandler = ^(NSTask *finished) {
        os_unfair_lock_lock(&DPBridgeOpenTasksLock);
        [DPBridgeOpenTasks removeObject:finished];
        os_unfair_lock_unlock(&DPBridgeOpenTasksLock);
        NSData *data = [errors.fileHandleForReading readDataToEndOfFile];
        NSString *detail = [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *message = finished.terminationStatus == 0 ? nil : detail.length ? detail : @"Dia could not open the tab";
        dispatch_async(dispatch_get_main_queue(), ^{ done(message); });
    };
    NSError *error = nil;
    os_unfair_lock_lock(&DPBridgeOpenTasksLock);
    BOOL enabled = DPBridgeGeneration == startGen;
    BOOL launched = enabled && [task launchAndReturnError:&error];
    if (launched) {
        if (!DPBridgeOpenTasks) DPBridgeOpenTasks = [NSMutableSet new];
        [DPBridgeOpenTasks addObject:task];
    }
    os_unfair_lock_unlock(&DPBridgeOpenTasksLock);
    if (!enabled) return done(@"Sync Bridge is disabled");
    if (!launched) return done(error.localizedDescription ?: @"Dia could not start AppleScript");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        os_unfair_lock_lock(&DPBridgeOpenTasksLock);
        if ([DPBridgeOpenTasks containsObject:task] && task.running) [task terminate];
        os_unfair_lock_unlock(&DPBridgeOpenTasksLock);
    });
}

static void DPBridgeOpenWhenReady(NSString *name, NSString *identifier, NSURL *url, BOOL focus,
                                  uint64_t generation, NSTimeInterval deadline, void (^done)(NSString *)) {
    if (!DPBridgeServing || DPBridgeGeneration != generation) return done(@"Sync Bridge is disabled");
    NSDictionary *ids = DPBridgeProfileIDs(DPBridgeModel());
    NSString *windowID = nil, *profileName = nil;
    NSInteger best = 0;
    BOOL hasWindow = NO;
    BOOL hasProfiles = NO;
    for (id window in DPAppleScriptWindows()) {
        NSString *candidateWindowID = DPBridgeText(window, @selector(windowId));
        if (!candidateWindowID.length || DPBridgeIsPrivateWindow(window, DPBridgeWindow(candidateWindowID))) continue;
        hasWindow = YES;
        NSArray *profiles = DPBridgeProfiles(window);
        hasProfiles |= profiles.count > 0;
        NSCountedSet<NSString *> *names = [NSCountedSet new];
        for (id profile in profiles) {
            NSString *candidateName = DPBridgeText(profile, @selector(name));
            if (candidateName) [names addObject:candidateName];
        }
        for (id profile in profiles) {
            NSString *candidateName = DPBridgeText(profile, @selector(name));
            if (!candidateName || [names countForObject:candidateName] != 1) continue;
            NSInteger score = DPBridgeProfileMatch(profile, ids, identifier, name);
            if (score <= best) continue;
            windowID = candidateWindowID;
            profileName = candidateName;
            best = score;
        }
    }
    if (hasProfiles) DPBridgeCreatingWindow = NO;
    if (windowID) return DPBridgeMakeTab(windowID, profileName, url, focus, generation, done);
    if (hasProfiles) return done(@"Dia could not uniquely identify the destination profile");
    if (NSProcessInfo.processInfo.systemUptime >= deadline) {
        DPBridgeCreatingWindow = NO;
        return done(@"Dia did not open a new window");
    }
    if (!hasWindow && !DPBridgeCreatingWindow) {
        if (DPBridgeGeneration != generation) return done(@"Sync Bridge is disabled");
        DPBridgeCreatingWindow = YES;
        if (focus) [NSApp activateIgnoringOtherApps:YES];
        if (![NSApp sendAction:@selector(newWindow:) to:nil from:nil] &&
            ![NSApp sendAction:@selector(newDocument:) to:nil from:nil]) {
            DPBridgeCreatingWindow = NO;
            return done(@"Dia does not support opening a new window");
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        DPBridgeOpenWhenReady(name, identifier, url, focus, generation, deadline, done);
    });
}

static void DPBridgeOpen(NSDictionary<NSString *, NSString *> *params, uint64_t generation, void (^done)(NSString *error)) {
    NSString *name = params[@"profileName"], *identifier = params[@"profileId"], *focus = params[@"focus"];
    NSString *address = params[@"url"];
    NSURL *url = address.length ? [NSURL URLWithString:address] : nil;
    if (!url.scheme.length || [address rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound)
        return done(@"A valid URL is required");
    if (!name.length && !identifier.length) return done(@"A profileId or profileName is required");
    if (focus && ![focus isEqualToString:@"0"] && ![focus isEqualToString:@"1"]) return done(@"focus must be 0 or 1");
    DPBridgeOpenWhenReady(name, identifier, url, ![focus isEqualToString:@"0"], generation,
                          NSProcessInfo.processInfo.systemUptime + 3, done);
}

static void DPBridgeHandle(NSDictionary *request, DPBridgeReply reply, uint64_t generation) {
    NSString *requestID = request[@"id"], *method = request[@"method"];
    NSDictionary *params = request[@"params"];
    void (^done)(NSString *) = ^(NSString *error) {
        if (error) reply(@{@"type": @"response", @"id": requestID, @"ok": @NO, @"error": error});
        else reply(@{@"type": @"response", @"id": requestID, @"ok": @YES});
    };
    if (![method isKindOfClass:NSString.class]) return done(@"A method is required");
    if (params == (id)NSNull.null) params = nil;
    if (params && ![params isKindOfClass:NSDictionary.class]) return done(@"params must contain string values");
    for (id value in params.allValues) if (![value isKindOfClass:NSString.class]) return done(@"params must contain string values");
    if ([method isEqualToString:@"ping"]) return done(nil);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!DPBridgeServing || DPBridgeGeneration != generation) return done(@"Sync Bridge is disabled");
        if ([method isEqualToString:@"snapshot"]) return DPBridgeTakeSnapshot(^(NSDictionary *snapshot) {
            reply(@{@"type": @"response", @"id": requestID, @"ok": @YES, @"snapshot": snapshot});
        });
        if ([method isEqualToString:@"openInProfile"]) {
            return DPBridgeRunCommand(params[@"commandId"], ^(DPBridgeActionReply complete) {
                DPBridgeOpen(params, generation, ^(NSString *error) {
                    if (DPBridgeGeneration != generation) return complete(@"Sync Bridge is disabled");
                    DPBridgeMarkChanged();
                    complete(error);
                });
            }, done);
        }
        if (DPBridgeControl(method, params, done)) return;
        done(@"Unknown method");
    });
}

static void DPBridgeStopServing(void) {
    os_unfair_lock_lock(&DPBridgeOpenTasksLock);
    ++DPBridgeGeneration;
    for (NSTask *task in DPBridgeOpenTasks) if (task.running) [task terminate];
    [DPBridgeOpenTasks removeAllObjects];
    os_unfair_lock_unlock(&DPBridgeOpenTasksLock);
    DPBridgeStop();
}

static void DPBridgeShutDown(void) {
    DPBridgeServing = NO;
    DPBridgeCancelControls();
    DPBridgeCreatingWindow = NO;
    DPBridgeObserve(0);
    DPBridgeSnapshotReplies = nil;
    DPBridgeStopServing();
}

static void DPApplySyncBridge(DPPatch *patch) {
    if (!DPBridgeLaunched) return;
    if (!patch->on) return DPBridgeShutDown();
    if (DPBridgeServing) return;
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/DiaPatches/sync.sock"];
    uint64_t generation = DPBridgeGeneration;
    DPBridgeServing = DPBridgeListen(path, ^(NSDictionary *request, DPBridgeReply reply) {
        DPBridgeHandle(request, reply, generation);
    }, ^(NSUInteger count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (DPBridgeGeneration == generation) DPBridgeObserve(count);
        });
    });
    if (!DPBridgeServing) NSLog(@"DiaPatches: could not listen on %@", path);
}

static void DPInstallSyncBridge(void) {
    DPBridgeInstallControls();
    DPOnLaunch(^{
        for (NSNotificationName name in @[NSWindowDidUpdateNotification, NSWindowDidBecomeKeyNotification, NSWindowWillCloseNotification]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                if (DPBridgeObserver && DPIsKind(note.object, DPDiaWindow)) DPBridgeWindowUpdated = YES;
            }];
        }
        DPBridgeLaunched = YES;
        DPApplySyncBridge(&DPSyncBridge);
    });
    DPOnQuit(^{
        if (NSThread.isMainThread) DPBridgeShutDown();
        else DPBridgeStopServing();
    });
}

DP_PATCH(DPSyncBridge) {
    .key = @"syncBridge",
    .defaultOn = YES,
    .order = 106,
    .title = @"Sync Bridge",
    .detail = @"Let DiaSearch read open tabs and groups across profiles and open, close, or focus tabs through a local socket.",
    .symbol = @"arrow.triangle.2.circlepath",
    .tint = @"systemPinkColor",
    .section = @"Tabs",
    .page = @"sync-bridge",
    .install = DPInstallSyncBridge,
    .apply = DPApplySyncBridge,
};
