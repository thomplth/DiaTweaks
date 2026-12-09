#import "SyncBridge.h"
#import <CommonCrypto/CommonDigest.h>
#import <objc/message.h>

static NSString *const DPBridgeContextLoading = @"retryable: profile loading";
static NSArray<NSString *> *DPBridgeSameSiteNames(void) { return @[@"unspecified", @"none", @"lax", @"strict"]; }
static const NSUInteger DPBridgeDefaultVisitLimit = 2000;

static NSArray *DPBridgeJSONArray(NSString *text) {
    id value = text.length ? [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
    return [value isKindOfClass:NSArray.class] ? value : nil;
}

static NSString *DPBridgeString(NSDictionary *object, NSString *key) {
    id value = object[key];
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static BOOL DPBridgeFlag(NSDictionary *object, NSString *key) {
    id value = object[key];
    return [value isKindOfClass:NSNumber.class] && [value boolValue];
}

static NSString *DPBridgeBareDomain(NSString *domain) {
    NSString *bare = [domain hasPrefix:@"."] ? [domain substringFromIndex:1] : domain;
    return bare.lowercaseString;
}

static BOOL DPBridgeDomainMatches(NSString *domain, NSArray<NSString *> *wanted) {
    if (!wanted.count) return YES;
    NSString *bare = DPBridgeBareDomain(domain);
    for (NSString *entry in wanted) {
        if ([bare isEqualToString:entry] || [bare hasSuffix:[@"." stringByAppendingString:entry]]) return YES;
    }
    return NO;
}

static NSArray<NSString *> *DPBridgeDomainList(NSString *text) {
    NSMutableArray *domains = [NSMutableArray new];
    for (NSString *part in [text componentsSeparatedByString:@","]) {
        NSString *domain = DPBridgeBareDomain([part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]);
        if (domain.length) [domains addObject:domain];
    }
    return domains;
}

static NSDictionary *DPBridgeCookieJSON(id cookie) {
    NSString *name = [cookie valueForKey:@"name"], *value = [cookie valueForKey:@"value"];
    NSString *domain = [cookie valueForKey:@"domain"], *path = [cookie valueForKey:@"path"];
    if (![name isKindOfClass:NSString.class] || ![value isKindOfClass:NSString.class] || ![domain isKindOfClass:NSString.class]) return nil;
    BOOL session = [[cookie valueForKey:@"session"] boolValue];
    NSInteger sameSite = [[cookie valueForKey:@"sameSite"] integerValue];
    NSArray *sameSites = DPBridgeSameSiteNames();
    return @{
        @"name": name, @"value": value, @"domain": domain,
        @"path": [path isKindOfClass:NSString.class] && path.length ? path : @"/",
        @"hostOnly": @([[cookie valueForKey:@"hostOnly"] boolValue]),
        @"httpOnly": @([[cookie valueForKey:@"httpOnly"] boolValue]),
        @"secure": @([[cookie valueForKey:@"secure"] boolValue]),
        @"session": @(session),
        @"expires": session ? @0 : @([[cookie valueForKey:@"expirationDate"] doubleValue]),
        @"sameSite": sameSite >= 0 && sameSite < (NSInteger)sameSites.count ? sameSites[sameSite] : @"unspecified",
    };
}

static NSURL *DPBridgeCookieURL(NSDictionary *cookie) {
    NSString *host = DPBridgeBareDomain(DPBridgeString(cookie, @"domain") ?: @"");
    NSString *path = DPBridgeString(cookie, @"path");
    if (!host.length || [host rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#@: "]].location != NSNotFound) return nil;
    NSURLComponents *components = [NSURLComponents new];
    components.scheme = @"https";
    components.host = host;
    components.path = [path hasPrefix:@"/"] ? path : @"/";
    return components.URL;
}

static id DPBridgeMakeCookie(NSDictionary *json) {
    Class cookieClass = NSClassFromString(@"ArcCookie");
    NSString *name = DPBridgeString(json, @"name"), *value = DPBridgeString(json, @"value");
    if (!cookieClass || !name.length || !value) return nil;
    id cookie = [cookieClass new];
    BOOL hostOnly = DPBridgeFlag(json, @"hostOnly"), session = DPBridgeFlag(json, @"session");
    NSUInteger sameSite = [DPBridgeSameSiteNames() indexOfObject:DPBridgeString(json, @"sameSite") ?: @""];
    id expires = json[@"expires"];
    [cookie setValue:name forKey:@"name"];
    [cookie setValue:value forKey:@"value"];
    [cookie setValue:hostOnly ? nil : DPBridgeString(json, @"domain") forKey:@"domain"];
    [cookie setValue:DPBridgeString(json, @"path") ?: @"/" forKey:@"path"];
    [cookie setValue:@(hostOnly) forKey:@"hostOnly"];
    [cookie setValue:@(DPBridgeFlag(json, @"httpOnly")) forKey:@"httpOnly"];
    [cookie setValue:@(DPBridgeFlag(json, @"secure")) forKey:@"secure"];
    [cookie setValue:@(session) forKey:@"session"];
    [cookie setValue:@(session || ![expires isKindOfClass:NSNumber.class] ? 0 : [expires doubleValue]) forKey:@"expirationDate"];
    [cookie setValue:@(sameSite == NSNotFound ? 0 : sameSite) forKey:@"sameSite"];
    return cookie;
}

static id DPBridgeSessionContext(NSDictionary *params, DPBridgeActionReply done, SEL required) {
    NSString *profileID = params[@"profileId"];
    if (!profileID.length) return done(@"profileId is required"), nil;
    id context = DPBridgeProfileContext(profileID);
    if (!context) return done(DPBridgeContextLoading), nil;
    if (![context respondsToSelector:required]) return done(@"This version of Dia cannot share sign-ins or history"), nil;
    return context;
}

static void DPBridgeCookies(NSDictionary *params, DPBridgeReply reply, DPBridgeActionReply done) {
    SEL getAll = @selector(getAllCookies:);
    id context = DPBridgeSessionContext(params, done, getAll);
    if (!context) return;
    NSArray<NSString *> *domains = DPBridgeDomainList(params[@"domains"] ?: @"");
    ((void (*)(id, SEL, void (^)(NSArray *)))objc_msgSend)(context, getAll, ^(NSArray *cookies) {
        NSMutableArray *result = [NSMutableArray new];
        for (id cookie in cookies) {
            NSDictionary *json = DPBridgeCookieJSON(cookie);
            if (json && DPBridgeDomainMatches(json[@"domain"], domains)) [result addObject:json];
        }
        reply(@{@"cookies": result});
    });
}

static void DPBridgeSetCookies(NSDictionary *params, DPBridgeActionReply done) {
    SEL set = @selector(setCookie:withCookie:), save = @selector(saveCookiesToDisk);
    id context = DPBridgeSessionContext(params, done, set);
    if (!context) return;
    NSArray *cookies = DPBridgeJSONArray(params[@"cookies"]);
    if (!cookies) return done(@"cookies must be a JSON array");
    for (NSDictionary *json in cookies) {
        if (![json isKindOfClass:NSDictionary.class]) return done(@"Each cookie must be an object");
        NSURL *url = DPBridgeCookieURL(json);
        id cookie = DPBridgeMakeCookie(json);
        if (!url || !cookie) return done(@"Each cookie needs a name, value, domain and path");
        ((void (*)(id, SEL, NSURL *, id))objc_msgSend)(context, set, url, cookie);
    }
    if ([context respondsToSelector:save]) ((void (*)(id, SEL))objc_msgSend)(context, save);
    done(nil);
}

static void DPBridgeRemoveCookies(NSDictionary *params, DPBridgeActionReply done) {
    SEL remove = @selector(removeCookie:withName:);
    id context = DPBridgeSessionContext(params, done, remove);
    if (!context) return;
    NSArray *cookies = DPBridgeJSONArray(params[@"cookies"]);
    if (!cookies) return done(@"cookies must be a JSON array");
    for (NSDictionary *json in cookies) {
        NSString *name = [json isKindOfClass:NSDictionary.class] ? DPBridgeString(json, @"name") : nil;
        NSURL *url = name.length ? DPBridgeCookieURL(json) : nil;
        if (!url) return done(@"Each cookie needs a name, domain and path");
        ((void (*)(id, SEL, NSURL *, NSString *))objc_msgSend)(context, remove, url, name);
    }
    done(nil);
}

static id DPBridgeHistory(NSDictionary *params, DPBridgeActionReply done, SEL required) {
    id context = DPBridgeSessionContext(params, done, @selector(history));
    if (!context) return nil;
    id history = DPBridgeGet(context, @selector(history));
    if (![history respondsToSelector:required]) return done(@"This version of Dia cannot share history"), nil;
    return history;
}

static void DPBridgeHistorySince(NSDictionary *params, DPBridgeReply reply, DPBridgeActionReply done) {
    SEL since = @selector(getVisitsSince:completion:);
    id history = DPBridgeHistory(params, done, since);
    if (!history) return;
    NSDate *start = [NSDate dateWithTimeIntervalSince1970:[params[@"since"] doubleValue]];
    NSInteger requested = [params[@"limit"] integerValue];
    NSUInteger limit = requested > 0 ? (NSUInteger)requested : DPBridgeDefaultVisitLimit;
    ((void (*)(id, SEL, NSDate *, void (^)(NSArray *)))objc_msgSend)(history, since, start, ^(NSArray *visits) {
        NSMutableArray *result = [NSMutableArray new];
        for (id visit in visits) {
            NSURL *url = [visit valueForKey:@"url"];
            NSDate *time = [visit valueForKey:@"visitTime"];
            if (![url isKindOfClass:NSURL.class] || ![time isKindOfClass:NSDate.class] || [[visit valueForKey:@"hidden"] boolValue]) continue;
            if ([time compare:start] == NSOrderedAscending) continue;
            NSString *title = [visit valueForKey:@"title"], *originator = [visit valueForKey:@"originatorCacheGuid"];
            [result addObject:@{@"url": url.absoluteString, @"title": [title isKindOfClass:NSString.class] ? title : @"",
                                @"visitTime": @(time.timeIntervalSince1970),
                                @"originator": [originator isKindOfClass:NSString.class] ? originator : @""}];
        }
        [result sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"visitTime"] compare:b[@"visitTime"]]; }];
        BOOL more = result.count > limit;
        if (more) [result removeObjectsInRange:NSMakeRange(limit, result.count - limit)];
        reply(@{@"visits": result, @"more": @(more)});
    });
}

static int64_t DPBridgeVisitID(NSString *url, double time) {
    NSData *data = [[NSString stringWithFormat:@"%@\n%.6f", url, time] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    int64_t value;
    memcpy(&value, digest, sizeof value);
    return (value & INT64_MAX) ?: 1;
}

static void DPBridgeAddHistory(NSDictionary *params, DPBridgeActionReply done) {
    SEL add = @selector(addVisits:completion:);
    id history = DPBridgeHistory(params, done, add);
    if (!history) return;
    Class visitClass = NSClassFromString(@"ArcAnnotatedVisit");
    NSString *originator = params[@"originator"];
    NSArray *entries = DPBridgeJSONArray(params[@"visits"]);
    if (!visitClass) return done(@"This version of Dia cannot share history");
    if (!originator.length) return done(@"originator is required");
    if (!entries) return done(@"visits must be a JSON array");
    NSMutableArray *visits = [NSMutableArray new];
    for (NSDictionary *entry in entries) {
        NSString *address = [entry isKindOfClass:NSDictionary.class] ? DPBridgeString(entry, @"url") : nil;
        NSURL *url = address ? [NSURL URLWithString:address] : nil;
        id time = [entry isKindOfClass:NSDictionary.class] ? entry[@"visitTime"] : nil;
        if (!url.scheme.length || ![time isKindOfClass:NSNumber.class]) return done(@"Each visit needs a url and visitTime");
        id visit = [visitClass new];
        [visit setValue:url forKey:@"url"];
        [visit setValue:DPBridgeString(entry, @"title") ?: @"" forKey:@"title"];
        [visit setValue:[NSDate dateWithTimeIntervalSince1970:[time doubleValue]] forKey:@"visitTime"];
        [visit setValue:originator forKey:@"originatorCacheGuid"];
        [visit setValue:@(DPBridgeVisitID(address, [time doubleValue])) forKey:@"originatorVisitId"];
        [visits addObject:visit];
    }
    if (!visits.count) return done(nil);
    ((void (*)(id, SEL, NSArray *, void (^)(BOOL)))objc_msgSend)(history, add, visits, ^(BOOL success) {
        done(success ? nil : @"Dia could not add the visits");
    });
}

static void DPBridgeDeleteHistory(NSDictionary *params, DPBridgeActionReply done) {
    SEL remove = @selector(deleteUrlsFromHistory:completion:);
    id history = DPBridgeHistory(params, done, remove);
    if (!history) return;
    NSMutableArray<NSURL *> *urls = [NSMutableArray new];
    for (id address in DPBridgeJSONArray(params[@"urls"]) ?: @[]) {
        NSURL *url = [address isKindOfClass:NSString.class] ? [NSURL URLWithString:address] : nil;
        if (!url.scheme.length) return done(@"urls must be absolute URLs");
        [urls addObject:url];
    }
    if (!urls.count) return done(nil);
    ((void (*)(id, SEL, NSArray *, void (^)(NSInteger)))objc_msgSend)(history, remove, urls, ^(NSInteger code) {
        done(code == 0 ? nil : @"Dia could not delete the visits");
    });
}

BOOL DPBridgeSession(NSString *method, NSDictionary *params, BOOL trusted, DPBridgeReply reply, DPBridgeActionReply done) {
    static NSSet *methods;
    if (!methods) methods = [NSSet setWithArray:@[@"cookies", @"setCookies", @"removeCookies", @"historySince", @"addHistory", @"deleteHistory"]];
    if (![methods containsObject:method]) return NO;
    if (!trusted) return done(@"Untrusted client"), YES;
    if ([method isEqualToString:@"cookies"]) DPBridgeCookies(params, reply, done);
    else if ([method isEqualToString:@"setCookies"]) DPBridgeSetCookies(params, done);
    else if ([method isEqualToString:@"removeCookies"]) DPBridgeRemoveCookies(params, done);
    else if ([method isEqualToString:@"historySince"]) DPBridgeHistorySince(params, reply, done);
    else if ([method isEqualToString:@"addHistory"]) DPBridgeAddHistory(params, done);
    else DPBridgeDeleteHistory(params, done);
    return YES;
}
