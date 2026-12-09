#import "SyncBridge.h"
#import "Patches/CommandBar/Tabs.h"
#import "SafeMode/SafeMode.h"
#import <objc/message.h>
#import <fcntl.h>
#import <sys/file.h>
#import <unistd.h>

extern DPPatch DPSyncBridge;
extern BOOL DPBridgeWindowIsRegular(id window, NSWindow *native);
extern void DPBridgeBookmarkTree(NSDictionary *params, DPBridgeReply reply, DPBridgeActionReply done);
extern void DPBridgeInstallBookmarkContextLookup(void);

_Atomic(uint64_t) DPBridgeGeneration;

static BOOL DPBridgeLaunched, DPBridgeServing;
static dispatch_source_t DPBridgeObserver;
static BOOL DPBridgeCreatingWindow;
static NSMutableArray<void (^)(NSDictionary *)> *DPBridgeSnapshotReplies;
static NSArray *DPBridgePreviousWindows;
static BOOL DPBridgeChanged, DPBridgeWindowUpdated, DPBridgeSnapshotStale;
static NSTimeInterval DPBridgeNextEvent, DPBridgeLastSample, DPBridgeSampleCost;

static const double DPBridgeActiveShare = 0.05, DPBridgeIdleShare = 0.025;
static const NSTimeInterval DPBridgeIdleInterval = 2;

static BOOL DPBridgeSampleDue(NSTimeInterval now) {
    if (!DPBridgePreviousWindows) return YES;
    NSTimeInterval since = now - DPBridgeLastSample;
    if (DPBridgeChanged || DPBridgeWindowUpdated) return since >= DPBridgeSampleCost / DPBridgeActiveShare;
    return since >= MAX(DPBridgeIdleInterval, DPBridgeSampleCost / DPBridgeIdleShare);
}

__attribute__((constructor)) static void DPBridgeLockBookmarkStartup(void) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"company.thebrowser.dia"] || DPIsChildProcess()) return;
    NSString *directory = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/DiaPatches"];
    [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [directory stringByAppendingPathComponent:@"bookmarks-write.lock"];
    int fd = open(path.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) {
        NSLog(@"DiaPatches: could not open the bookmark startup lock");
        return;
    }
    int locked;
    do { locked = flock(fd, LOCK_EX); } while (locked < 0 && errno == EINTR);
    if (locked < 0) {
        close(fd);
        NSLog(@"DiaPatches: could not acquire the bookmark startup lock");
        return;
    }
    __block id observer = [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidFinishLaunchingNotification
        object:nil queue:nil usingBlock:^(NSNotification *note) {
            close(fd);
            [NSNotificationCenter.defaultCenter removeObserver:observer];
            observer = nil;
        }];
}

void DPBridgeMarkChanged(void) {
    if (!DPBridgeServing) return;
    DPBridgeSnapshotStale = YES;
    DPBridgePreviousWindows = nil;
    DPBridgeChanged = NO;
    DPBridgeSendChanged();
}

static void DPBridgeCollectSnapshot(void) {
    NSMutableArray *replies = DPBridgeSnapshotReplies;
    NSTimeInterval started = NSProcessInfo.processInfo.systemUptime;
    DPBridgeLastSample = started;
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
    DPBridgeSampleCost = NSProcessInfo.processInfo.systemUptime - started;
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
        if (DPBridgeSampleDue(NSProcessInfo.processInfo.systemUptime)) DPBridgeTakeSnapshot(nil);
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

static void DPBridgeMakeTab(id profile, NSURL *url, BOOL focus, uint64_t startGen, void (^done)(NSString *)) {
    Class tabClass = NSClassFromString(@"DiaAppleScriptTab");
    SEL make = @selector(newScriptingObjectOfClass:forValueForKey:withContentsValue:properties:);
    if (!tabClass || ![profile respondsToSelector:make]) return done(@"Dia does not support opening a tab in this profile");

    NSDictionary *properties = @{@"URL": url.absoluteString};
    id (*create)(id, SEL, Class, NSString *, id, NSDictionary *) = (void *)objc_msgSend;
    if (!DPBridgeServing || DPBridgeGeneration != startGen) return done(@"Sync Bridge is disabled");
    id tab = create(profile, make, tabClass, @"appleScriptTabs", nil, properties);
    if (!tab) return done(@"Dia could not open the tab");
    if (focus) DPFocusTab(tab);
    done(nil);
}

static void DPBridgeOpenWhenReady(NSString *name, NSString *identifier, NSURL *url, BOOL focus,
                                  uint64_t generation, NSTimeInterval deadline, void (^done)(NSString *)) {
    if (!DPBridgeServing || DPBridgeGeneration != generation) return done(@"Sync Bridge is disabled");
    NSDictionary *ids = DPBridgeProfileIDs(DPBridgeModel());
    id targetProfile = nil;
    NSInteger best = 0;
    BOOL hasWindow = NO;
    BOOL hasProfiles = NO;
    for (id window in DPAppleScriptWindows()) {
        NSString *candidateWindowID = DPBridgeText(window, @selector(windowId));
        if (!candidateWindowID.length || !DPBridgeWindowIsRegular(window, DPBridgeWindow(candidateWindowID))) continue;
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
            targetProfile = profile;
            best = score;
        }
    }
    if (hasProfiles) DPBridgeCreatingWindow = NO;
    if (targetProfile) return DPBridgeMakeTab(targetProfile, url, focus, generation, done);
    if (hasProfiles) return done(@"Dia could not uniquely identify the destination profile");
    if (NSProcessInfo.processInfo.systemUptime >= deadline) {
        DPBridgeCreatingWindow = NO;
        return done(@"Dia did not open a new window");
    }
    if (!hasWindow && !DPBridgeCreatingWindow) {
        if (DPBridgeGeneration != generation) return done(@"Sync Bridge is disabled");
        DPBridgeCreatingWindow = YES;
        if (focus) [NSApp activateIgnoringOtherApps:YES];
        if (![NSApp sendAction:@selector(newWindow:) to:nil from:nil]) {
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

extern void DPBridgeReadCommandStatus(NSString *commandID, DPBridgeReply reply);
extern void DPBridgeLoadCommandResults(void);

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
        if ([method isEqualToString:@"commandStatus"]) {
            NSString *commandID = params[@"commandId"];
            if (!commandID.length) return done(@"commandId is required");
            return DPBridgeReadCommandStatus(commandID, ^(NSDictionary *status) {
                reply(@{@"type": @"response", @"id": requestID, @"ok": @YES, @"commandStatus": status});
            });
        }
        if ([method isEqualToString:@"bookmarkTree"]) {
            return DPBridgeBookmarkTree(params, ^(NSDictionary *tree) {
                reply(@{@"type": @"response", @"id": requestID, @"ok": @YES, @"bookmarkTree": tree});
            }, done);
        }
        if ([method isEqualToString:@"addBookmark"]) {
            DPBridgeControl(method, params, ^(NSString *error) {
                if (error) return done(error);
                DPBridgeBookmarkTree(params, ^(NSDictionary *tree) {
                    reply(@{@"type": @"response", @"id": requestID, @"ok": @YES, @"bookmarkTree": tree});
                }, ^(NSString *readError) { done(nil); });
            });
            return;
        }
        if ([method isEqualToString:@"openInProfile"]) {
            return DPBridgeRunCommand(params[@"commandId"], ^(DPBridgeActionReply complete) {
                DPBridgeOpen(params, generation, ^(NSString *error) {
                    if (DPBridgeGeneration != generation) return complete(@"Sync Bridge is disabled");
                    DPBridgeMarkChanged();
                    complete(error);
                });
            }, done);
        }
        BOOL trusted = [request[DPBridgeTrustedKey] isEqual:@YES];
        if (DPBridgeSession(method, params, trusted, ^(NSDictionary *payload) {
            NSMutableDictionary *response = [@{@"type": @"response", @"id": requestID, @"ok": @YES} mutableCopy];
            [response addEntriesFromDictionary:payload];
            reply(response);
        }, done)) return;
        if (DPBridgeControl(method, params, done)) return;
        done(@"Unknown method");
    });
}

static void DPBridgeStopServing(void) {
    ++DPBridgeGeneration;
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
    DPBridgeLoadCommandResults();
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
    DPBridgeInstallBookmarkContextLookup();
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
