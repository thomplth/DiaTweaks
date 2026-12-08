#import "SyncBridge.h"
#import "Patches/CommandBar/Tabs.h"

extern DPPatch DPSyncBridge;

static BOOL DPBridgeLaunched, DPBridgeServing;
static dispatch_source_t DPBridgeObserver;
static dispatch_queue_t DPBridgeOpenQueue;
static NSMutableArray<void (^)(NSDictionary *)> *DPBridgeSnapshotReplies;
static NSArray *DPBridgePreviousWindows;
static BOOL DPBridgeChanged, DPBridgeWindowUpdated;
static NSTimeInterval DPBridgeNextEvent, DPBridgeLastSample;

static void DPBridgeTakeSnapshot(void (^reply)(NSDictionary *)) {
    BOOL collecting = DPBridgeSnapshotReplies != nil;
    if (!collecting) DPBridgeSnapshotReplies = [NSMutableArray new];
    if (reply) [DPBridgeSnapshotReplies addObject:[reply copy]];
    if (collecting) return;
    NSMutableArray *replies = DPBridgeSnapshotReplies;
    DPBridgeLastSample = NSProcessInfo.processInfo.systemUptime;
    DPBridgeWindowUpdated = NO;
    DPBridgeSnapshot(^(NSDictionary *snapshot) {
        if (DPBridgeSnapshotReplies != replies) return;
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

static NSString *DPBridgeQuoted(NSString *text) {
    return [[text stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"] stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
}

static NSInteger DPBridgeProfileMatch(id profile, NSDictionary *ids, NSString *requestedID, NSString *requestedName) {
    NSString *name = DPBridgeText(profile, @selector(name));
    NSString *identifier = DPBridgeProfileID(profile, ids);
    BOOL sameName = requestedName.length && [name isEqualToString:requestedName];
    if (requestedID.length && [identifier isEqualToString:requestedID]) return sameName ? 3 : 2;
    return sameName && (!requestedID.length || [identifier isEqualToString:name]) ? 1 : 0;
}

static void DPBridgeOpen(NSDictionary<NSString *, NSString *> *params, void (^done)(NSString *error)) {
    NSString *name = params[@"profileName"], *identifier = params[@"profileId"], *focus = params[@"focus"];
    NSString *address = params[@"url"];
    NSURL *url = address.length ? [NSURL URLWithString:address] : nil;
    if (!url.scheme.length || [address rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound)
        return done(@"A valid URL is required");
    if (!name.length && !identifier.length) return done(@"A profileId or profileName is required");
    if (focus && ![focus isEqualToString:@"0"] && ![focus isEqualToString:@"1"]) return done(@"focus must be 0 or 1");
    NSDictionary *ids = DPBridgeProfileIDs(DPBridgeModel());
    NSArray *windows = DPAppleScriptWindows();
    NSString *windowID = nil;
    NSUInteger index = 0;
    NSInteger best = 0;
    for (id window in windows) {
        NSString *candidateWindowID = DPBridgeText(window, @selector(windowId));
        if (!candidateWindowID.length) continue;
        NSArray *profiles = DPBridgeProfiles(window);
        for (NSUInteger i = 0; i < profiles.count; i++) {
            NSInteger score = DPBridgeProfileMatch(profiles[i], ids, identifier, name);
            if (score <= best) continue;
            windowID = candidateWindowID;
            index = i + 1;
            best = score;
        }
    }
    if (!index) return done(@"Dia profile not found in an open window");
    NSString *action = [focus isEqualToString:@"0"] ? @"" : @"focus ";
    NSString *source = [NSString stringWithFormat:@"with timeout of 5 seconds\n"
                        "tell application id \"%@\" to tell window id \"%@\" to %@"
                        "(make new tab at end of tabs of profile %lu with properties {URL:\"%@\"})\nend timeout",
                        NSBundle.mainBundle.bundleIdentifier, DPBridgeQuoted(windowID), action, (unsigned long)index, DPBridgeQuoted(url.absoluteString)];
    // DiaAppleScriptProfile requires an NSScriptCommand to create a tab. Waiting on the main thread stalls its reply.
    dispatch_async(DPBridgeOpenQueue, ^{
        NSDictionary *error = nil;
        NSAppleEventDescriptor *result = [[[NSAppleScript alloc] initWithSource:source] executeAndReturnError:&error];
        NSString *message = result && !error ? nil : error[NSAppleScriptErrorMessage] ?: @"Dia could not open the tab";
        dispatch_async(dispatch_get_main_queue(), ^{ done(message); });
    });
}

static NSString *DPBridgeActOnTab(NSDictionary<NSString *, NSString *> *params, BOOL focus) {
    NSString *windowID = params[@"windowId"], *tabID = params[@"tabId"];
    if (!windowID.length || !tabID.length) return @"windowId and tabId are required";
    for (id window in DPAppleScriptWindows()) {
        if (![DPBridgeText(window, @selector(windowId)) isEqualToString:windowID]) continue;
        id tab = DPScriptTabInAnyProfile(window, tabID) ?: DPScriptTabIn(window, tabID);
        if (!tab) return @"Dia tab not found";
        if (focus && [tab respondsToSelector:@selector(focus:)]) {
            [NSApp activateIgnoringOtherApps:YES];
            NSWindow *native = DPBridgeWindow(windowID);
            if (native.isMiniaturized) [native deminiaturize:nil];
            [native makeKeyAndOrderFront:nil];
            DPFocusTab(tab);
        } else if (!focus && [tab respondsToSelector:@selector(close:)]) {
            DPCloseTab(tab);
        } else return @"Dia does not support this tab action";
        return nil;
    }
    return @"Dia window not found";
}

static void DPBridgeHandle(NSDictionary *request, DPBridgeReply reply) {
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
        if (!DPBridgeServing) return done(@"Sync Bridge is disabled");
        if ([method isEqualToString:@"snapshot"]) return DPBridgeTakeSnapshot(^(NSDictionary *snapshot) {
            reply(@{@"type": @"response", @"id": requestID, @"ok": @YES, @"snapshot": snapshot});
        });
        if ([method isEqualToString:@"openInProfile"]) return DPBridgeOpen(params, done);
        if ([method isEqualToString:@"closeTab"]) return done(DPBridgeActOnTab(params, NO));
        if ([method isEqualToString:@"focusTab"]) return done(DPBridgeActOnTab(params, YES));
        done(@"Unknown method");
    });
}

static void DPBridgeShutDown(void) {
    DPBridgeServing = NO;
    DPBridgeObserve(0);
    DPBridgeSnapshotReplies = nil;
    DPBridgeStop();
}

static void DPApplySyncBridge(DPPatch *patch) {
    if (!DPBridgeLaunched) return;
    if (!patch->on) return DPBridgeShutDown();
    if (DPBridgeServing) return;
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/DiaPatches/sync.sock"];
    DPBridgeServing = DPBridgeListen(path, ^(NSDictionary *request, DPBridgeReply reply) {
        DPBridgeHandle(request, reply);
    }, ^(NSUInteger count) {
        dispatch_async(dispatch_get_main_queue(), ^{ DPBridgeObserve(count); });
    });
    if (!DPBridgeServing) NSLog(@"DiaPatches: could not listen on %@", path);
}

static void DPInstallSyncBridge(void) {
    DPBridgeOpenQueue = dispatch_queue_create("com.diapatches.sync-bridge.open",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    DPOnLaunch(^{
        for (NSNotificationName name in @[NSWindowDidUpdateNotification, NSWindowDidBecomeKeyNotification, NSWindowWillCloseNotification]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                if (DPBridgeObserver && DPIsKind(note.object, DPDiaWindow)) DPBridgeWindowUpdated = YES;
            }];
        }
        DPBridgeLaunched = YES;
        DPApplySyncBridge(&DPSyncBridge);
    });
    DPOnQuit(^{ DPBridgeStop(); });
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
