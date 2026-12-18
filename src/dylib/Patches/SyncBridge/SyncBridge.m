#import "SyncBridge.h"
#import "Patches/CommandBar/Tabs.h"
#import "SafeMode/SafeMode.h"
#import <fcntl.h>
#import <sys/file.h>
#import <unistd.h>

extern DPPatch DPSyncBridge;
extern BOOL DPBridgeWindowIsRegular(id window, NSWindow *native);
extern void DPBridgeBookmarkTree(NSDictionary *params, DPBridgeReply reply, DPBridgeActionReply done);
extern void DPBridgeInstallBookmarkContextLookup(void);

_Atomic(uint64_t) DPBridgeGeneration;
typedef NS_ENUM(NSUInteger, DPBridgeServicePhase) { DPBridgeBeforeLaunch, DPBridgeOff, DPBridgeServing };
static DPBridgeServicePhase DPBridgeService;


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

BOOL DPBridgeIsServing(void) { return DPBridgeService == DPBridgeServing; }

static NSInteger DPBridgeProfileMatch(id profile, NSDictionary *ids, NSString *requestedID, NSString *requestedName) {
    NSString *name = DPBridgeText(profile, @selector(name));
    NSString *identifier = DPBridgeProfileID(profile, ids);
    BOOL sameName = requestedName.length && [name isEqualToString:requestedName];
    if (requestedID.length && [identifier isEqualToString:requestedID]) return sameName ? 3 : 2;
    return sameName && (!requestedID.length || [identifier isEqualToString:name]) ? 1 : 0;
}

static NSSet<NSString *> *DPBridgeTabIDs(id profile) {
    NSMutableSet *ids = [NSMutableSet new];
    for (id tab in DPAppleScriptTabs(profile)) {
        NSString *identifier = DPBridgeText(tab, @selector(tabId));
        if (identifier) [ids addObject:identifier];
    }
    return ids;
}

static id DPBridgeOpenedTab(id profile, NSSet<NSString *> *existing, NSString *address) {
    id opened = nil;
    for (id tab in DPAppleScriptTabs(profile)) {
        NSString *identifier = DPBridgeText(tab, @selector(tabId));
        if (!identifier || [existing containsObject:identifier]) continue;
        if ([DPBridgeText(tab, @selector(URL)) isEqualToString:address]) return tab;
        opened = opened ?: tab;
    }
    return opened;
}

// A DiaAppleScriptProfile is a snapshot: its appleScriptTabs never gains the tab opened after it was read, so each
// check evaluates the profile's object specifier again to get a current one.
static id DPBridgeCurrentProfile(NSScriptObjectSpecifier *specifier, NSString *name) {
    id profile = specifier.objectsByEvaluatingSpecifier;
    return [DPBridgeText(profile, @selector(name)) isEqualToString:name] ? profile : nil;
}

static void DPBridgeFindOpenedTab(NSScriptObjectSpecifier *specifier, NSString *name, NSSet<NSString *> *existing,
                                  NSString *address, BOOL focus, uint64_t startGen, NSTimeInterval deadline,
                                  DPBridgeCommandDone done) {
    if (!DPBridgeIsServing() || DPBridgeGeneration != startGen) return done(DPBridgeFailed, @"Sync Bridge stopped before Dia confirmed the tab");
    id tab = DPBridgeOpenedTab(DPBridgeCurrentProfile(specifier, name), existing, address);
    if (tab) {
        if (focus) DPFocusTab(tab);
        return done(DPBridgeExecuted, nil);
    }
    if (NSProcessInfo.processInfo.systemUptime >= deadline) return done(DPBridgeFailed, @"Dia could not open the tab");
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        DPBridgeFindOpenedTab(specifier, name, existing, address, focus, startGen, deadline, done);
    });
}

// Don't call -[DiaAppleScriptProfile newScriptingObjectOfClass:forValueForKey:withContentsValue:properties:] directly:
// since Dia 1.62 it only creates the tab by suspending NSScriptCommand.currentCommand, which Foundation sets only while
// dispatching an Apple event, and otherwise returns nil without opening anything ("Dia could not open the tab").
static NSAppleEventDescriptor *DPBridgeMakeTabEvent(NSScriptObjectSpecifier *specifier, NSString *address) {
    NSAppleEventDescriptor *container = specifier.descriptor;
    if (!container) return nil;
    NSAppleEventDescriptor *location = [NSAppleEventDescriptor recordDescriptor];
    [location setDescriptor:container forKeyword:keyAEObject];
    [location setDescriptor:[NSAppleEventDescriptor descriptorWithEnumCode:kAEEnd] forKeyword:keyAEPosition];
    NSAppleEventDescriptor *properties = [NSAppleEventDescriptor recordDescriptor];
    [properties setDescriptor:[NSAppleEventDescriptor descriptorWithString:address] forKeyword:'URL '];
    NSAppleEventDescriptor *event = [NSAppleEventDescriptor appleEventWithEventClass:kAECoreSuite eventID:kAECreateElement
        targetDescriptor:[NSAppleEventDescriptor descriptorWithProcessIdentifier:getpid()] returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    [event setParamDescriptor:[NSAppleEventDescriptor descriptorWithTypeCode:'DiaT'] forKeyword:keyAEObjectClass];
    [event setParamDescriptor:[location coerceToDescriptorType:typeInsertionLoc] forKeyword:keyAEInsertHere];
    [event setParamDescriptor:properties forKeyword:keyAEPropData];
    return event;
}

static void DPBridgeMakeTab(id profile, NSURL *url, BOOL focus, uint64_t startGen, DPBridgeCommandDone done) {
    NSString *address = url.absoluteString, *name = DPBridgeText(profile, @selector(name));
    NSScriptObjectSpecifier *specifier = [profile respondsToSelector:@selector(objectSpecifier)] ? [profile objectSpecifier] : nil;
    NSAppleEventDescriptor *event = DPBridgeMakeTabEvent(specifier, address);
    if (!event || !name) return done(DPBridgeFailed, @"Dia does not support opening a tab in this profile");
    if (!DPBridgeIsServing() || DPBridgeGeneration != startGen) return done(DPBridgeNotAttempted, @"Sync Bridge is disabled");
    NSSet<NSString *> *existing = DPBridgeTabIDs(profile);
    NSAppleEventDescriptor *reply = [NSAppleEventDescriptor appleEventWithEventClass:kCoreEventClass eventID:kAEAnswer
        targetDescriptor:nil returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    OSErr dispatched = [NSAppleEventManager.sharedAppleEventManager dispatchRawAppleEvent:event.aeDesc
        withRawReply:(AppleEvent *)reply.aeDesc handlerRefCon:0];
    if (dispatched != noErr) {
        NSLog(@"DiaPatches: Sync Bridge could not dispatch make new tab: %d", (int)dispatched);
        return done(DPBridgeFailed, @"Dia could not open the tab");
    }
    DPBridgeFindOpenedTab(specifier, name, existing, address, focus, startGen, NSProcessInfo.processInfo.systemUptime + 5, done);
}

static void DPBridgeOpenWhenReady(NSString *name, NSString *identifier, NSURL *url, BOOL focus,
                                  uint64_t generation, NSTimeInterval deadline, DPBridgeCommandDone done) {
    if (!DPBridgeIsServing() || DPBridgeGeneration != generation) return done(DPBridgeNotAttempted, @"Sync Bridge is disabled");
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
    if (hasProfiles) DPBridgeForgetWindowRequest();
    if (targetProfile) return DPBridgeMakeTab(targetProfile, url, focus, generation, done);
    if (hasProfiles) return done(DPBridgeFailed, @"Dia could not uniquely identify the destination profile");
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (now >= deadline) return done(DPBridgeFailed, @"Dia did not open a new window");
    if (!hasWindow && DPBridgeMayRequestWindow(now)) {
        DPBridgeNoteWindowRequested(now);
        if (focus) [NSApp activateIgnoringOtherApps:YES];
        if (![NSApp sendAction:@selector(newWindow:) to:nil from:nil]) {
            DPBridgeForgetWindowRequest();
            return done(DPBridgeFailed, @"Dia does not support opening a new window");
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        DPBridgeOpenWhenReady(name, identifier, url, focus, generation, deadline, done);
    });
}

static void DPBridgeOpen(NSDictionary<NSString *, NSString *> *params, uint64_t generation, DPBridgeCommandDone done) {
    NSString *name = params[@"profileName"], *identifier = params[@"profileId"], *focus = params[@"focus"];
    NSString *address = params[@"url"];
    NSURL *url = address.length ? [NSURL URLWithString:address] : nil;
    if (!url.scheme.length || [address rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound)
        return done(DPBridgeFailed, @"A valid URL is required");
    if (!name.length && !identifier.length) return done(DPBridgeFailed, @"A profileId or profileName is required");
    if (focus && ![focus isEqualToString:@"0"] && ![focus isEqualToString:@"1"]) return done(DPBridgeFailed, @"focus must be 0 or 1");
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
        if (!DPBridgeIsServing() || DPBridgeGeneration != generation) return done(@"Sync Bridge is disabled");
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
            return DPBridgeRunJournaledCommand(params[@"commandId"], NO, ^(DPBridgeCommandDone complete) {
                DPBridgeOpen(params, generation, ^(DPBridgeOutcome outcome, NSString *error) {
                    if (DPBridgeGeneration == generation) DPBridgeMarkChanged();
                    complete(outcome, error);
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
    DPBridgeService = DPBridgeOff;
    DPBridgeCancelControls();
    DPBridgeForgetWindowRequest();
    DPBridgeStopSnapshots();
    DPBridgeStopServing();
}

static void DPApplySyncBridge(DPPatch *patch) {
    if (DPBridgeService == DPBridgeBeforeLaunch) return;
    if (!patch->on) return DPBridgeShutDown();
    if (DPBridgeIsServing()) return;
    DPBridgeLoadCommandResults();
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/DiaPatches/sync.sock"];
    uint64_t generation = DPBridgeGeneration;
    BOOL listening = DPBridgeListen(path, ^(NSDictionary *request, DPBridgeReply reply) {
        DPBridgeHandle(request, reply, generation);
    }, ^(NSUInteger count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (DPBridgeGeneration == generation) DPBridgeObserve(count);
        });
    });
    DPBridgeService = listening ? DPBridgeServing : DPBridgeOff;
    if (!listening) NSLog(@"DiaPatches: could not listen on %@", path);
}

static void DPInstallSyncBridge(void) {
    DPBridgeInstallBookmarkContextLookup();
    DPBridgeInstallControls();
    DPOnLaunch(^{
        for (NSNotificationName name in @[NSWindowDidUpdateNotification, NSWindowDidBecomeKeyNotification, NSWindowWillCloseNotification]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
                if (DPIsKind(note.object, DPDiaWindow)) DPBridgeNoteWindowUpdate();
            }];
        }
        DPBridgeService = DPBridgeOff;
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
