#import "SyncBridge.h"
#import "Patches/CommandBar/Tabs.h"
#import <objc/message.h>

typedef NS_ENUM(NSInteger, DPBridgeWindowPrivacy) {
    DPBridgeWindowUnknown, DPBridgeWindowPrivate, DPBridgeWindowRegular
};

extern BOOL DPBridgeNativeWindowIsPrivate(NSWindow *window);

id DPBridgeGet(id object, SEL selector) { return [object respondsToSelector:selector] ? DPMsg(object, selector) : nil; }
NSString *DPBridgeText(id object, SEL selector) { return DPText(DPBridgeGet(object, selector)); }

NSArray *DPBridgeProfiles(id window) {
    id profiles = DPBridgeGet(window, @selector(appleScriptProfiles));
    return [profiles isKindOfClass:NSArray.class] ? profiles : nil;
}

NSWindow *DPBridgeWindow(NSString *windowID) {
    for (NSWindow *window in NSApp.windows) if ([window.identifier isEqualToString:windowID]) return window;
    return nil;
}

static BOOL DPBridgeHasPrivateFlag(id object) {
    for (NSString *name in @[@"isOffTheRecord", @"isIncognito", @"incognito", @"isPrivate"]) {
        SEL selector = NSSelectorFromString(name);
        if (![object respondsToSelector:selector]) continue;
        id value = DPValueForKey(object, name);
        if ([value isKindOfClass:NSNumber.class] && [value boolValue]) return YES;
    }
    return NO;
}

BOOL DPBridgeIsPrivateBrowser(id browser) {
    id context = DPBridgeGet(browser, @selector(context));
    return DPBridgeHasPrivateFlag(browser) || DPBridgeHasPrivateFlag(context) || DPBridgeHasPrivateFlag(DPBridgeGet(context, @selector(id))) ||
        (context && DPBridgeIsPrivateContext(context));
}

BOOL DPBridgeBrowserIsRegular(id browser) {
    id context = DPBridgeGet(browser, @selector(context));
    id contextID = DPBridgeGet(context, @selector(id));
    return DPIsKind(context, DPDiaBrowserContext) && [contextID respondsToSelector:@selector(isIncognito)] &&
        [DPBridgeText(contextID, @selector(directoryBasename)) length] &&
        !DPMsgBool(contextID, @selector(isIncognito)) && !DPBridgeIsPrivateBrowser(browser);
}

BOOL DPBridgeBrowserMatchesProfile(id browser, NSString *profileID, NSString *profileName) {
    id context = DPBridgeGet(browser, @selector(context));
    NSString *directory = DPBridgeText(DPBridgeGet(context, @selector(id)), @selector(directoryBasename));
    NSString *name = DPBridgeText(context, @selector(userVisibleName));
    return [profileID isEqual:directory] || ([profileID isEqual:profileName] && [profileName isEqual:name]);
}

static DPBridgeWindowPrivacy DPBridgeClassifyWindow(id window, NSWindow *native) {
    if (DPBridgeHasPrivateFlag(window) || DPBridgeHasPrivateFlag(native) ||
        (native && DPBridgeNativeWindowIsPrivate(native))) return DPBridgeWindowPrivate;
    NSString *windowID = DPBridgeText(window, @selector(windowId));
    BOOL regular = NO;
    for (id browser in DPTrackedBrowsers()) {
        NSWindow *trackedWindow = DPBrowserWindow(browser);
        BOOL sameWindow = native && trackedWindow == native;
        BOOL sameID = windowID.length && [DPBridgeText(browser, @selector(windowIdentifier)) isEqualToString:windowID];
        if (!sameWindow && !sameID) continue;
        if (DPBridgeIsPrivateBrowser(browser)) return DPBridgeWindowPrivate;
        if (sameWindow || !trackedWindow) regular |= DPBridgeBrowserIsRegular(browser);
    }
    return native && regular ? DPBridgeWindowRegular : DPBridgeWindowUnknown;
}

BOOL DPBridgeWindowIsRegular(id window, NSWindow *native) {
    return DPBridgeClassifyWindow(window, native) == DPBridgeWindowRegular;
}

BOOL DPBridgeIsPrivateWindow(id window, NSWindow *native) {
    return DPBridgeClassifyWindow(window, native) == DPBridgeWindowPrivate;
}

static NSDictionary<NSString *, NSString *> *DPLocalProfileIDs(void) {
    static NSDate *loaded;
    static NSDictionary *ids;
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Dia/User Data/Local State"];
    NSDate *modified = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileModificationDate;
    if (!modified) return @{};
    if ([modified isEqual:loaded]) return ids;
    NSData *data = [NSData dataWithContentsOfFile:path];
    id state = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    id profiles = [state isKindOfClass:NSDictionary.class] ? state[@"profile"] : nil;
    id cache = [profiles isKindOfClass:NSDictionary.class] ? profiles[@"info_cache"] : nil;
    if (![cache isKindOfClass:NSDictionary.class]) return @{};
    NSMutableDictionary *names = [NSMutableDictionary new];
    NSMutableSet *ambiguous = [NSMutableSet new];
    for (NSString *identifier in cache) {
        id entry = cache[identifier];
        if (![entry isKindOfClass:NSDictionary.class] || [entry[@"is_omitted"] isEqual:@YES]) continue;
        NSString *name = [entry[@"name"] isKindOfClass:NSString.class] ? entry[@"name"] : nil;
        if (!name.length) continue;
        if (names[name]) [ambiguous addObject:name];
        names[name] = identifier;
    }
    [names removeObjectsForKeys:ambiguous.allObjects];
    loaded = modified;
    ids = names;
    return ids;
}

NSDictionary<NSString *, NSString *> *DPBridgeProfileIDs(NSDictionary *model) { return model[@"spaces"] ?: @{}; }

NSString *DPBridgeProfileID(id profile, NSDictionary<NSString *, NSString *> *ids) {
    NSString *space = DPBridgeSpace(profile), *name = DPBridgeText(profile, @selector(name)) ?: @"";
    return ids[space ?: @""] ?: DPLocalProfileIDs()[name] ?: name;
}

@interface DPBridgeProfileSnapshot : NSObject
@property(nonatomic, strong) NSMutableDictionary *payload;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSMutableDictionary *> *tabsByID;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSMutableDictionary *> *tabsBySession;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *groups;
@end

@implementation DPBridgeProfileSnapshot
@end

NSArray<NSString *> *DPBridgeGroupMembers(NSDictionary *groups, NSArray *children) {
    NSMutableOrderedSet *members = [NSMutableOrderedSet orderedSet];
    NSMutableArray<NSString *> *pending = [NSMutableArray arrayWithArray:children.reverseObjectEnumerator.allObjects];
    NSMutableSet *visited = [NSMutableSet new];
    while (pending.count) {
        NSString *identifier = pending.lastObject.lowercaseString;
        [pending removeLastObject];
        if ([visited containsObject:identifier]) continue;
        [visited addObject:identifier];
        NSDictionary *child = groups[identifier];
        if (child) [pending addObjectsFromArray:[child[@"children"] reverseObjectEnumerator].allObjects];
        else [members addObject:identifier];
    }
    return members.array;
}

static NSNumber *DPBridgeGroupPinned(NSArray<NSDictionary *> *tabs, NSNumber *whenEmpty) {
    if (!tabs.count) return whenEmpty ?: @NO;
    for (NSDictionary *tab in tabs) if (![tab[@"isPinned"] boolValue]) return @NO;
    return @YES;
}

static BOOL DPBridgeTabIsBlank(id tab) {
    for (NSString *name in @[@"isBlank", @"isNewTabPage"]) {
        SEL selector = NSSelectorFromString(name);
        if ([tab respondsToSelector:selector] && [DPValueForKey(tab, name) isEqual:@YES]) return YES;
    }
    return NO;
}

static DPBridgeProfileSnapshot *DPBridgeCaptureProfile(id profile, NSUInteger index, BOOL active, NSString *windowID,
                                                        NSDictionary *model, NSString *profileID, NSSet *expanded) {
    NSString *space = DPBridgeSpace(profile);
    NSDictionary *metadata = model[@"profiles"][profileID];
    NSSet *pinned = [NSSet setWithArray:metadata[@"pinned"] ?: @[]];
    NSSet *unpinned = [NSSet setWithArray:metadata[@"unpinned"] ?: @[]];
    NSSet *newTabPages = [NSSet setWithArray:metadata[@"newTabPages"] ?: @[]];
    DPBridgeProfileSnapshot *result = [DPBridgeProfileSnapshot new];
    result.tabsByID = [NSMutableDictionary new];
    result.tabsBySession = [NSMutableDictionary new];
    result.groups = [NSMutableDictionary new];
    NSMutableArray *tabs = [NSMutableArray new];
    NSArray *scriptTabs = DPAppleScriptTabs(profile);
    BOOL profilePartial = !metadata[@"pinned"] || !metadata[@"unpinned"] || !metadata[@"groups"] || !metadata[@"parents"] || !space.length || !scriptTabs;
    for (NSUInteger i = 0; i < scriptTabs.count; i++) {
        id tab = scriptTabs[i];
        NSString *tabID = DPBridgeText(tab, @selector(tabId));
        if (!tabID.length || result.tabsByID[tabID.lowercaseString]) { profilePartial = YES; continue; }
        NSString *key = tabID.lowercaseString;
        BOOL favorite = [tab respondsToSelector:@selector(isPinned)] && DPMsgBool(tab, @selector(isPinned));
        BOOL isPinned = favorite || [pinned containsObject:key];
        NSString *title = DPBridgeText(tab, @selector(title)) ?: @"";
        NSString *url = DPBridgeText(tab, @selector(URL)) ?: @"";
        BOOL urlUnreadable = ![url stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length &&
            ![newTabPages containsObject:key] && !DPBridgeTabIsBlank(tab);
        profilePartial |= urlUnreadable || (!isPinned &&
            (![tab respondsToSelector:@selector(isPinned)] || ![unpinned containsObject:key]));
        BOOL focused = [tab respondsToSelector:@selector(isFocused)] && DPMsgBool(tab, @selector(isFocused));
        NSMutableDictionary *raw = [@{@"tabId": tabID, @"title": title,
                                      @"url": url, @"isPinned": @(isPinned), @"isFavorite": @(favorite),
                                      @"isFocused": @(focused),
                                      @"orderIndex": @(i)} mutableCopy];
        if (urlUnreadable) raw[@"urlUnreadable"] = @YES;
        long long sessionID = DPLongID(tabID);
        NSArray *sessions = metadata[@"sessions"][key] ?: @[];
        if (sessionID > 0) result.tabsBySession[@(sessionID)] = raw;
        for (NSNumber *session in sessions) result.tabsBySession[session] = raw;
        raw[@"sessionId"] = sessionID > 0 ? @(sessionID) : sessions.firstObject;
        result.tabsByID[key] = raw;
        [tabs addObject:raw];
    }
    NSDictionary *groups = metadata[@"groups"];
    for (NSString *key in groups) {
        NSDictionary *group = groups[key];
        if (![group[@"space"] isEqual:space] || ([group[@"window"] length] && ![group[@"window"] isEqual:windowID])) continue;
        NSMutableArray *members = [NSMutableArray new];
        NSMutableArray *tabIDs = [NSMutableArray new];
        NSMutableOrderedSet *sessionIDs = [NSMutableOrderedSet orderedSet];
        for (NSString *tabID in DPBridgeGroupMembers(groups, group[@"children"])) {
            NSMutableDictionary *tab = result.tabsByID[tabID];
            if (!tab) { profilePartial = YES; continue; }
            [tabIDs addObject:tab[@"tabId"]];
            [members addObject:tab];
            [sessionIDs addObjectsFromArray:metadata[@"sessions"][tabID] ?: (tab[@"sessionId"] ? @[tab[@"sessionId"]] : @[])];
            if ([metadata[@"parents"][tabID] isEqual:key]) tab[@"groupId"] = group[@"groupId"];
        }
        BOOL collapsed = ![expanded containsObject:key];
        NSMutableDictionary *raw = [@{@"groupId": group[@"groupId"], @"title": group[@"title"], @"colorIndex": group[@"colorIndex"],
                                      @"collapsed": @(collapsed), @"isPinned": DPBridgeGroupPinned(members, group[@"isPinned"]),
                                      @"tabIds": tabIDs, @"tabSessionIds": sessionIDs.array} mutableCopy];
        NSString *parent = metadata[@"parents"][key];
        raw[@"parentGroupId"] = groups[parent ?: @""][@"groupId"];
        result.groups[key] = raw;
    }
    result.payload = [@{@"profileId": profileID, @"name": DPBridgeText(profile, @selector(name)) ?: @"", @"index": @(index),
                        @"isActive": @(active), @"isPartial": @(profilePartial), @"tabs": tabs, @"groups": @[]} mutableCopy];
    return result;
}

static void DPBridgeMergeGroup(id info, NSArray<DPBridgeProfileSnapshot *> *profiles) {
    NSString *groupID = DPBridgeText(info, @selector(groupId));
    if (!groupID.length) return;
    NSMutableOrderedSet *sessions = [NSMutableOrderedSet orderedSet];
    id values = DPBridgeGet(info, @selector(tabSessionIds));
    for (id value in [values isKindOfClass:NSArray.class] ? values : @[]) {
        long long sid = DPLongID(value);
        if (sid > 0) [sessions addObject:@(sid)];
    }
    NSString *key = groupID.lowercaseString;
    for (DPBridgeProfileSnapshot *profile in profiles) {
        NSDictionary *known = profile.groups[key];
        NSString *canonicalID = known[@"groupId"] ?: groupID;
        NSMutableOrderedSet *tabIDs = [NSMutableOrderedSet orderedSetWithArray:known[@"tabIds"] ?: @[]];
        for (NSNumber *session in sessions) {
            NSDictionary *tab = profile.tabsBySession[session];
            if (tab) [tabIDs addObject:tab[@"tabId"]];
        }
        if (!known && !tabIDs.count && profiles.count != 1) continue;
        NSMutableArray *members = [NSMutableArray new];
        for (NSString *tabID in tabIDs) {
            NSMutableDictionary *tab = profile.tabsByID[tabID.lowercaseString];
            if (!tab) continue;
            NSString *parent = [tab[@"groupId"] lowercaseString];
            if (!parent || [parent isEqual:key]) tab[@"groupId"] = canonicalID;
            [members addObject:tab];
        }
        NSInteger color = [info respondsToSelector:@selector(color)] ? ((NSInteger (*)(id, SEL))objc_msgSend)(info, @selector(color)) : 0;
        BOOL collapsed = [info respondsToSelector:@selector(collapsed)] && DPMsgBool(info, @selector(collapsed));
        NSMutableDictionary *raw = [@{@"groupId": canonicalID, @"title": DPBridgeText(info, @selector(title)) ?: @"", @"colorIndex": @(color),
                                      @"collapsed": @(collapsed), @"isPinned": DPBridgeGroupPinned(members, known[@"isPinned"]),
                                      @"tabIds": tabIDs.array, @"tabSessionIds": sessions.array} mutableCopy];
        raw[@"parentGroupId"] = known[@"parentGroupId"];
        profile.groups[key] = raw;
    }
}

static NSDictionary *DPBridgeUnreadWindow(NSString *windowID) {
    return @{@"windowId": windowID ?: @"", @"title": @"", @"profiles": @[], @"isPartial": @YES, @"hasUnknownProfiles": @YES};
}

void DPBridgeSnapshot(void (^reply)(NSDictionary *snapshot)) {
    NSDictionary *model = DPBridgeModel(), *profileIDs = DPBridgeProfileIDs(model);
    NSArray *scriptWindows = DPAppleScriptWindows();
    BOOL incompleteWindow = scriptWindows == nil;
    NSMutableArray *windows = [NSMutableArray new];
    NSMutableDictionary<NSString *, NSArray<DPBridgeProfileSnapshot *> *> *profilesByWindow = [NSMutableDictionary new];
    if (incompleteWindow) [windows addObject:DPBridgeUnreadWindow(nil)];
    for (id window in scriptWindows) {
        NSString *windowID = DPBridgeText(window, @selector(windowId));
        NSWindow *native = windowID.length ? DPBridgeWindow(windowID) : nil;
        DPBridgeWindowPrivacy privacy = DPBridgeClassifyWindow(window, native);
        if (privacy == DPBridgeWindowPrivate) continue;
        if (privacy == DPBridgeWindowUnknown) {
            incompleteWindow = YES;
            [windows addObject:DPBridgeUnreadWindow(windowID)];
            continue;
        }
        id activeProfile = DPBridgeGet(window, @selector(activeProfile));
        NSString *activeSpace = activeProfile ? DPBridgeSpace(activeProfile) : nil;
        id activeIndex = DPValueForKey(activeProfile, @"orderedIndex");
        NSString *activeName = DPBridgeText(activeProfile, @selector(name)) ?: @"";
        NSSet *expanded = DPBridgeExpandedGroups(native);
        NSMutableArray *profiles = [NSMutableArray new], *rawProfiles = [NSMutableArray new];
        NSArray *scriptProfiles = DPBridgeProfiles(window);
        BOOL hasUnknownProfiles = !scriptProfiles.count;
        BOOL capturedActiveProfile = NO;
        NSUInteger index = 0;
        for (id profile in scriptProfiles) {
            index++;
            NSString *space = DPBridgeSpace(profile), *name = DPBridgeText(profile, @selector(name));
            NSString *profileID = profileIDs[space ?: @""] ?: DPLocalProfileIDs()[name ?: @""];
            if (!profileID.length) { hasUnknownProfiles = YES; continue; }
            BOOL active = activeSpace ? [space isEqualToString:activeSpace]
                : activeIndex ? [activeIndex unsignedIntegerValue] == index : [name isEqual:activeName];
            DPBridgeProfileSnapshot *result = DPBridgeCaptureProfile(profile, index, active, windowID, model, profileID, expanded);
            capturedActiveProfile |= active;
            [profiles addObject:result];
            [rawProfiles addObject:result.payload];
        }
        BOOL windowPartial = hasUnknownProfiles || !activeName.length || !capturedActiveProfile;
        if (windowPartial) for (DPBridgeProfileSnapshot *profile in profiles) profile.payload[@"isPartial"] = @YES;
        incompleteWindow |= windowPartial;
        profilesByWindow[windowID] = profiles;
        [windows addObject:@{@"windowId": windowID, @"title": DPBridgeText(window, @selector(name)) ?: native.title ?: @"",
                             @"activeProfileName": activeName, @"isFocused": @((BOOL)(NSApp.isActive && native.isKeyWindow)), @"profiles": rawProfiles,
                             @"isPartial": @(windowPartial), @"hasUnknownProfiles": @(hasUnknownProfiles)}];
    }
    NSMutableDictionary *snapshot = [NSMutableDictionary dictionaryWithDictionary:@{
        @"protocolVersion": @1,
        @"capabilities": @[@"guardedDelete", @"explicitCollapse", @"expectedPinClose", @"confirmedPinState", @"bookmarkModel", @"liveBookmarkTree", @"sessionSharing"],
        @"diaVersion": [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"",
        @"capturedAt": @(NSDate.date.timeIntervalSince1970),
        @"windows": windows
    }];
    NSMutableArray<NSArray<DPBridgeProfileSnapshot *> *> *pending = [NSMutableArray new];
    __block BOOL finished = NO;
    void (^finish)(void) = ^{
        if (finished) return;
        finished = YES;
        for (NSArray *matching in pending) for (DPBridgeProfileSnapshot *profile in matching) profile.payload[@"isPartial"] = @YES;
        [pending removeAllObjects];
        BOOL partial = incompleteWindow;
        for (NSArray *profiles in profilesByWindow.allValues) for (DPBridgeProfileSnapshot *profile in profiles) {
            partial |= [profile.payload[@"isPartial"] boolValue];
            NSArray *keys = [profile.groups.allKeys sortedArrayUsingSelector:@selector(compare:)];
            profile.payload[@"groups"] = [profile.groups objectsForKeys:keys notFoundMarker:@{}];
        }
        snapshot[@"isPartial"] = @(partial);
        reply(snapshot);
    };
    for (id browser in DPTrackedBrowsers()) {
        if (!DPBridgeBrowserIsRegular(browser)) continue;
        id delegate = DPGroupingDelegate(browser);
        if (![delegate respondsToSelector:@selector(browser:getAllTabGroupsWithCompletion:)]) continue;
        NSWindow *native = DPBrowserWindow(browser);
        NSArray *profiles = profilesByWindow[native.identifier ?: DPBridgeText(browser, @selector(windowIdentifier)) ?: @""];
        if (!profiles.count) continue;
        NSMutableArray *matching = [NSMutableArray new];
        for (DPBridgeProfileSnapshot *profile in profiles) {
            if (DPBridgeBrowserMatchesProfile(browser, profile.payload[@"profileId"], profile.payload[@"name"])) [matching addObject:profile];
        }
        if (!matching.count) continue;
        [pending addObject:matching];
        void (*ask)(id, SEL, id, void (^)(NSArray *)) = (void *)objc_msgSend;
        ask(delegate, @selector(browser:getAllTabGroupsWithCompletion:), browser, ^(NSArray *groups) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (finished) return;
                if ([groups isKindOfClass:NSArray.class]) {
                    for (id group in groups) DPBridgeMergeGroup(group, matching);
                } else {
                    for (DPBridgeProfileSnapshot *profile in matching) profile.payload[@"isPartial"] = @YES;
                }
                [pending removeObjectIdenticalTo:matching];
                if (!pending.count) finish();
            });
        });
    }
    if (!pending.count) return finish();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 750 * NSEC_PER_MSEC), dispatch_get_main_queue(), finish);
}
