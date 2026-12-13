#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <poll.h>
#import <pthread.h>
#import <stdatomic.h>
#import <sys/file.h>
#import <sys/stat.h>
#import <sys/wait.h>
#import "LaunchServices.h"
#import "Passkeys.h"
#import "PasskeysParts.h"
#import "Disclaim.h"

static const int kSheetWidth = 480, kSheetHeight = 300;
static const uint32_t kMaxMessageLength = 1024 * 1024;
static const NSUInteger kMaxHelperMessageLength = 16 * 1024 * 1024;

@interface DPTLSProbe : NSObject <NSURLSessionDelegate, NSURLSessionTaskDelegate>
@property (nonatomic, copy) NSString *expectedHost;
@property (nonatomic) DPTLSStatus status;
@property (nonatomic) BOOL sawChallenge;
@property (nonatomic, strong) dispatch_semaphore_t done;
@end

@implementation DPTLSProbe
- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
 completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completionHandler {
    if ([challenge.protectionSpace.authenticationMethod isEqualToString:NSURLAuthenticationMethodServerTrust]) {
        self.sawChallenge = YES;
        NSString *host = challenge.protectionSpace.host.lowercaseString;
        SecTrustRef trust = challenge.protectionSpace.serverTrust;
        BOOL hostMatches = self.expectedHost.length && [host isEqualToString:self.expectedHost];
        CFErrorRef err = NULL;
        BOOL ok = hostMatches && trust && SecTrustEvaluateWithError(trust, &err);
        if (err) CFRelease(err);
        self.status = ok ? DPTLSStatusVerified : DPTLSStatusCertError;
        completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
        return;
    }
    completionHandler(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (!self.sawChallenge) {
        BOOL certErr = error && [error.domain isEqualToString:NSURLErrorDomain]
            && (error.code == NSURLErrorServerCertificateHasBadDate
                || error.code == NSURLErrorServerCertificateUntrusted
                || error.code == NSURLErrorServerCertificateHasUnknownRoot
                || error.code == NSURLErrorServerCertificateNotYetValid);
        self.status = certErr ? DPTLSStatusCertError : DPTLSStatusTransportError;
    }
    dispatch_semaphore_signal(self.done);
}
@end

DPTLSStatus DPVerifyOriginTLS(NSString *origin) {
    NSURLComponents *parts = [origin isKindOfClass:NSString.class] ? [NSURLComponents componentsWithString:origin] : nil;
    if (![parts.scheme.lowercaseString isEqualToString:@"https"] || !parts.host.length) return DPTLSStatusTransportError;
    NSURL *url = [NSURL URLWithString:[origin stringByAppendingString:@"/"]];
    if (!url) return DPTLSStatusTransportError;

    DPTLSProbe *probe = [DPTLSProbe new];
    probe.expectedHost = parts.host.lowercaseString;
    probe.status = DPTLSStatusTransportError;
    probe.done = dispatch_semaphore_create(0);

    NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.timeoutIntervalForRequest = 5;
    cfg.timeoutIntervalForResource = 5;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:cfg delegate:probe delegateQueue:nil];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"HEAD";
    [[session dataTaskWithRequest:req] resume];
    dispatch_semaphore_wait(probe.done, dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC));
    [session invalidateAndCancel];
    return probe.status;
}

static BOOL isVerifiedEntitledBrowser(NSString *appPath, NSString *bundleId, NSString *expectedTeam) {
    if (!appPath.length || ![NSFileManager.defaultManager isExecutableFileAtPath:appPath]) return NO;
    SecStaticCodeRef code = NULL;
    SecRequirementRef req = NULL;
    NSString *reqString = [NSString stringWithFormat:@"anchor apple generic and identifier \"%@\" and certificate leaf[subject.OU] = \"%@\"",
                                                     bundleId, expectedTeam];
    BOOL ok = NO;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:appPath], kSecCSDefaultFlags, &code) == errSecSuccess
        && SecRequirementCreateWithString((__bridge CFStringRef)reqString, kSecCSDefaultFlags, &req) == errSecSuccess
        && SecStaticCodeCheckValidity(code, kSecCSDoNotValidateResources, req) == errSecSuccess) {
        CFDictionaryRef info = NULL;
        if (SecCodeCopySigningInformation(code, kSecCSSigningInformation, &info) == errSecSuccess) {
            NSDictionary *dict = (__bridge NSDictionary *)info;
            NSDictionary *ent = dict[(__bridge NSString *)kSecCodeInfoEntitlementsDict];
            ok = [ent isKindOfClass:NSDictionary.class] && [ent[@"com.apple.developer.web-browser.public-key-credential"] isEqual:@YES];
        }
        if (info) CFRelease(info);
    }
    if (req) CFRelease(req);
    if (code) CFRelease(code);
    return ok;
}

NSString *DPVerifiedChromeApp(void) {
    NSArray<NSString *> *candidates = @[
        @"/Applications/Google Chrome.app",
        [NSHomeDirectory() stringByAppendingPathComponent:@"Applications/Google Chrome.app"],
    ];
    for (NSString *app in candidates) {
        NSString *exe = [app stringByAppendingPathComponent:@"Contents/MacOS/Google Chrome"];
        if (isVerifiedEntitledBrowser(app, @"com.google.Chrome", @"EQHXZ8M8AV") && [NSFileManager.defaultManager isExecutableFileAtPath:exe])
            return app;
    }
    return nil;
}

DPPasskeyBackend DPSelectPasskeyBackend(NSString *home, NSString *__autoreleasing *outAppPath) {
    if (outAppPath) *outAppPath = nil;
    NSString *pristine = [home stringByAppendingPathComponent:@"pristine/Dia.app"];
    NSString *pristineExe = [pristine stringByAppendingPathComponent:@"Contents/MacOS/Dia"];
    BOOL hasPristine = home.length && [NSFileManager.defaultManager isExecutableFileAtPath:pristineExe];
    const char *forced = getenv("DIAPATCH_PASSKEY_BACKEND");
    if (forced && !strcmp(forced, "dia")) {
        if (!hasPristine) return DPPasskeyBackendNone;
        if (outAppPath) *outAppPath = pristine;
        return DPPasskeyBackendDia;
    }
    if (forced && !strcmp(forced, "chrome")) {
        NSString *chrome = DPVerifiedChromeApp();
        if (!chrome) return DPPasskeyBackendNone;
        if (outAppPath) *outAppPath = chrome;
        return DPPasskeyBackendChrome;
    }
    // Default to Dia's own pristine copy; Chrome is strictly opt-in via DIAPATCH_PASSKEY_BACKEND=chrome.
    if (!hasPristine) return DPPasskeyBackendNone;
    if (outAppPath) *outAppPath = pristine;
    return DPPasskeyBackendDia;
}

void DPPasskeyLog(NSString *home, NSString *line) {
    if (!home.length || !line.length) return;
    FILE *log = fopen([home stringByAppendingPathComponent:@"diapatch.log"].fileSystemRepresentation, "a");
    if (!log) return;
    char stamp[20];
    time_t now = time(NULL);
    strftime(stamp, sizeof stamp, "%F %T", localtime(&now));
    fprintf(log, "%s passkeys[%d] %s\n", stamp, getpid(), line.UTF8String);
    fclose(log);
}

typedef NS_ENUM(NSUInteger, DPHelperPhase) {
    HelperWaiting, HelperCancelledBeforeStart, HelperRunning, HelperCancelling, HelperGone,
};

typedef struct {
    DPHelperPhase phase;
    pid_t pid;
    FILE *from, *to;
} DPPasskeyHelper;

static DPPasskeyHelper gHelper;
static pthread_mutex_t gHelperLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableData *gHelperReadBuf;
static FILE *gHelperReadStream;

static NSDictionary *asDictionary(id value) { return [value isKindOfClass:NSDictionary.class] ? value : nil; }
static NSArray *asArray(id value) { return [value isKindOfClass:NSArray.class] ? value : nil; }
static NSString *asString(id value) { return [value isKindOfClass:NSString.class] ? value : nil; }

static void resetHelperReadBuffer(FILE *stream) {
    if (gHelperReadStream != stream) {
        gHelperReadStream = stream;
        gHelperReadBuf = stream ? [NSMutableData data] : nil;
    }
}

static NSDictionary *readFromHelperTimed(int timeoutMs, int cancelFd, BOOL *outCancelled) {
    if (outCancelled) *outCancelled = NO;
    if (!gHelper.from) return nil;
    int fromFd = fileno(gHelper.from);
    if (fromFd < 0) {
        // fmemopen streams used in unit tests have no underlying fd.
        NSMutableData *data = [NSMutableData data];
        char chunk[16 * 1024];
        size_t used = 0;
        for (;;) {
            int c = getc_unlocked(gHelper.from);
            if (c == EOF) {
                if (!ferror(gHelper.from) || errno != EINTR) return nil;
                clearerr(gHelper.from);
                continue;
            }
            if (c) chunk[used++] = (char)c;
            if (c && used < sizeof chunk) continue;
            if (data.length + used > kMaxHelperMessageLength) return nil;
            [data appendBytes:chunk length:used];
            used = 0;
            if (!c) break;
        }
        return asDictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
    }

    resetHelperReadBuffer(gHelper.from);
    NSTimeInterval deadline = timeoutMs > 0 ? NSDate.timeIntervalSinceReferenceDate + (double)timeoutMs / 1000.0 : 0;
    for (;;) {
        const uint8_t *bytes = gHelperReadBuf.bytes;
        if (gHelperReadBuf.length > 0) {
            const uint8_t *nul = memchr(bytes, 0, gHelperReadBuf.length);
            if (nul) {
                NSUInteger msgLen = (NSUInteger)(nul - bytes);
                NSData *msgData = [NSData dataWithBytes:bytes length:msgLen];
                [gHelperReadBuf replaceBytesInRange:NSMakeRange(0, msgLen + 1) withBytes:NULL length:0];
                return asDictionary([NSJSONSerialization JSONObjectWithData:msgData options:0 error:nil]);
            }
        }
        int waitMs = -1;
        if (timeoutMs > 0) {
            double rem = (deadline - NSDate.timeIntervalSinceReferenceDate) * 1000.0;
            if (rem <= 0) return nil;
            waitMs = (int)rem + 1;
        }
        struct pollfd pfds[2] = {
            { .fd = fromFd, .events = POLLIN },
            { .fd = cancelFd >= 0 ? cancelFd : -1, .events = POLLIN },
        };
        int ready = poll(pfds, cancelFd >= 0 ? 2 : 1, waitMs);
        if (ready < 0) {
            if (errno == EINTR) continue;
            return nil;
        }
        if (ready == 0) return nil;
        if (cancelFd >= 0 && (pfds[1].revents & (POLLIN | POLLHUP | POLLERR))) {
            char byte;
            ssize_t n = read(cancelFd, &byte, 1);
            if (n <= 0 && errno != EINTR) {
                if (outCancelled) *outCancelled = YES;
                return nil;
            }
        }
        if (pfds[0].revents & (POLLIN | POLLHUP | POLLERR)) {
            uint8_t chunk[16 * 1024];
            ssize_t n = read(fromFd, chunk, sizeof chunk);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) return nil;
            if (gHelperReadBuf.length + (NSUInteger)n > kMaxHelperMessageLength) return nil;
            [gHelperReadBuf appendBytes:chunk length:(NSUInteger)n];
        }
    }
}

__attribute__((unused)) static NSDictionary *readFromHelper(void) {
    return readFromHelperTimed(-1, -1, NULL);
}

static int writeCDP(NSString *method, NSDictionary *params, NSString *session) {
    if (!gHelper.to || !method) return 0;
    static _Atomic int lastId = 0;
    int id = atomic_fetch_add(&lastId, 1) + 1;
    NSMutableDictionary *message = [@{ @"id" : @(id), @"method" : method, @"params" : params ?: @{} } mutableCopy];
    message[@"sessionId"] = session;
    NSData *data = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    if (!data) return 0;
    flockfile(gHelper.to);
    fwrite(data.bytes, 1, data.length, gHelper.to);
    fputc(0, gHelper.to);
    fflush(gHelper.to);
    funlockfile(gHelper.to);
    return id;
}

static BOOL eventIndicatesTargetClosed(NSDictionary *reply, NSString *session, NSString *targetId) {
    if (!session && !targetId) return NO;
    NSString *method = asString(reply[@"method"]);
    if (!method) return NO;
    NSDictionary *params = asDictionary(reply[@"params"]);
    if ([method isEqualToString:@"Inspector.detached"]) return YES;
    if ([method isEqualToString:@"Target.detachedFromTarget"]) {
        NSString *evSession = asString(params[@"sessionId"]);
        NSString *evTarget = asString(params[@"targetId"]);
        if ((session && [evSession isEqualToString:session]) || (targetId && [evTarget isEqualToString:targetId])) return YES;
    }
    if ([method isEqualToString:@"Target.targetDestroyed"] || [method isEqualToString:@"Target.targetCrashed"]) {
        NSString *evTarget = asString(params[@"targetId"]);
        if (targetId && [evTarget isEqualToString:targetId]) return YES;
    }
    return NO;
}

static NSDictionary *sendWithEventsTimed(NSString *method, NSDictionary *params, NSString *session, NSString *targetId,
                                         int timeoutMs, int cancelFd, BOOL *outCancelled, BOOL *outTargetClosed,
                                         void (^onEvent)(NSDictionary *event)) {
    if (outCancelled) *outCancelled = NO;
    if (outTargetClosed) *outTargetClosed = NO;
    if (!gHelper.to || !gHelper.from || !method) return nil;
    int id = writeCDP(method, params, session);
    if (!id) return nil;
    NSTimeInterval deadline = timeoutMs > 0 ? NSDate.timeIntervalSinceReferenceDate + (double)timeoutMs / 1000.0 : 0;
    for (;;) {
        int remMs = -1;
        if (timeoutMs > 0) {
            double rem = (deadline - NSDate.timeIntervalSinceReferenceDate) * 1000.0;
            if (rem <= 0) return nil;
            remMs = (int)rem + 1;
        }
        BOOL cancelled = NO;
        NSDictionary *reply = readFromHelperTimed(remMs, cancelFd, &cancelled);
        if (!reply) {
            if (outCancelled) *outCancelled = cancelled;
            return nil;
        }
        if ([reply[@"id"] intValue] == id) return reply;
        if (eventIndicatesTargetClosed(reply, session, targetId)) {
            if (outTargetClosed) *outTargetClosed = YES;
            return nil;
        }
        if (onEvent && reply[@"method"] && (!session || !reply[@"sessionId"] || [reply[@"sessionId"] isEqual:session])) onEvent(reply);
    }
}

static NSDictionary *sendWithEvents(NSString *method, NSDictionary *params, NSString *session, void (^onEvent)(NSDictionary *event)) {
    return sendWithEventsTimed(method, params, session, nil, -1, -1, NULL, NULL, onEvent);
}

static NSDictionary *send(NSString *method, NSDictionary *params, NSString *session) {
    return sendWithEvents(method, params, session, nil);
}

static id evaluateWithEvents(NSString *session, NSString *expression, void (^onEvent)(NSDictionary *event)) {
    if (!expression) return nil;
    NSDictionary *params = @{ @"expression" : expression, @"awaitPromise" : @YES, @"returnByValue" : @YES, @"userGesture" : @YES };
    NSDictionary *reply = sendWithEvents(@"Runtime.evaluate", params, session, onEvent);
    return asDictionary(asDictionary(reply[@"result"])[@"result"])[@"value"];
}

static id evaluate(NSString *session, NSString *expression) {
    return evaluateWithEvents(session, expression, nil);
}

static NSDictionary *readMessageFrom(FILE *stream) {
    uint32_t length = 0;
    if (!stream || fread(&length, sizeof length, 1, stream) != 1 || !length || length > kMaxMessageLength) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:length];
    if (!data || fread(data.mutableBytes, 1, length, stream) != length) return nil;
    return asDictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
}

// Chromium only lets the extension start this host, but the origin is navigated to and the kind picks the script,
// so neither is taken on trust.
static BOOL canonicalOrigin(id origin) {
    if (![origin isKindOfClass:NSString.class]) return NO;
    NSURLComponents *url = [NSURLComponents componentsWithString:origin];
    if (![url.scheme isEqualToString:@"https"] || !url.host.length || url.user || url.password || url.path.length || url.query || url.fragment)
        return NO;
    NSString *canonical = [NSString stringWithFormat:@"https://%@%@", url.host, url.port ? [@":" stringByAppendingString:url.port.stringValue] : @""];
    return [canonical isEqualToString:origin];
}

static BOOL validRequest(NSDictionary *request) {
    if (![request isKindOfClass:NSDictionary.class]) return NO;
    id kind = request[@"kind"], options = request[@"options"];
    return ([kind isEqual:@"create"] || [kind isEqual:@"get"])
        && canonicalOrigin(request[@"origin"])
        && [options isKindOfClass:NSDictionary.class]
        && [NSJSONSerialization isValidJSONObject:options];
}

static void writeMessage(NSDictionary *message) {
    if (!message) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    if (!data) return;
    uint32_t length = (uint32_t)data.length;
    fwrite(&length, 4, 1, stdout);
    fwrite(data.bytes, 1, length, stdout);
    fflush(stdout);
}

static NSDictionary *failure(NSString *message) { return @{ @"error" : @{ @"name" : @"NotAllowedError", @"message" : message } }; }

static int bail(NSString *message, int status) {
    writeMessage(failure(message));
    return status;
}

static void cancelRegisteredHelper(void) {
    gHelper.phase = HelperCancelling;
    pid_t helper = gHelper.pid;
    kill(helper, SIGTERM);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        pthread_mutex_lock(&gHelperLock);
        if (gHelper.phase == HelperCancelling && gHelper.pid == helper) kill(helper, SIGKILL);
        pthread_mutex_unlock(&gHelperLock);
    });
}

static BOOL helperCancelled(void) {
    pthread_mutex_lock(&gHelperLock);
    BOOL cancelled = gHelper.phase == HelperCancelledBeforeStart || gHelper.phase == HelperCancelling;
    pthread_mutex_unlock(&gHelperLock);
    return cancelled;
}

static void cancelHelper(void) {
    pthread_mutex_lock(&gHelperLock);
    if (gHelper.phase == HelperWaiting) gHelper.phase = HelperCancelledBeforeStart;
    else if (gHelper.phase == HelperRunning) cancelRegisteredHelper();
    pthread_mutex_unlock(&gHelperLock);
}

// The extension holds our stdin open until it has the answer, so EOF means the page gave up.
static void *watchForCancel(void *_) {
    char byte;
    for (ssize_t n;;) {
        n = read(STDIN_FILENO, &byte, 1);
        if (n > 0 || (n < 0 && errno == EINTR)) continue;
        break;
    }
    cancelHelper();
    return NULL;
}

static NSArray<NSString *> *const kAccountStore = @[ @"global_key_value_store.db", @"global_key_value_store.db-wal", @"global_key_value_store.db-shm" ];

static NSArray *modificationDates(NSString *folder) {
    NSMutableArray *dates = [NSMutableArray array];
    for (NSString *name in kAccountStore)
        [dates addObject:[NSFileManager.defaultManager attributesOfItemAtPath:[folder stringByAppendingPathComponent:name] error:nil].fileModificationDate ?: NSNull.null];
    return dates;
}

// Dia may be writing its account store: copy until the files hold still.
static void signInAsDia(NSString *userData) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *dia = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Dia/User Data"];
    [files createDirectoryAtPath:userData withIntermediateDirectories:YES attributes:nil error:nil];
    for (int tries = 0; tries < 5; tries++) {
        NSArray *before = modificationDates(dia);
        for (NSString *name in kAccountStore) {
            [files removeItemAtPath:[userData stringByAppendingPathComponent:name] error:nil];
            [files copyItemAtPath:[dia stringByAppendingPathComponent:name] toPath:[userData stringByAppendingPathComponent:name] error:nil];
        }
        if ([modificationDates(dia) isEqual:before]) return;
    }
}

// Through cfprefsd as `defaults write` did; macOS may map this path to Dia's own domain, so only write when unset.
static void skipIntro(NSString *data) {
    NSString *folder = [data stringByAppendingPathComponent:@"Library/Preferences"];
    CFStringRef preferences = (__bridge CFStringRef)[folder stringByAppendingPathComponent:@"company.thebrowser.dia"];
    Boolean valid = false;
    if (CFPreferencesGetAppBooleanValue(CFSTR("hasPresentedOnboardingIntro"), preferences, &valid) && valid) return;
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    CFPreferencesSetAppValue(CFSTR("hasPresentedOnboardingIntro"), kCFBooleanTrue, preferences);
    CFPreferencesAppSynchronize(preferences);
}

static void cleanHelperProfile(NSString *profileDir) {
    NSFileManager *files = NSFileManager.defaultManager;
    for (NSString *saved in @[ @"Sessions", @"Sessions_Encrypted", @"tabs.db", @"tabs.db-wal", @"tabs.db-shm",
                               @"Extensions", @"Extension State", @"Service Worker", @"Cache", @"Code Cache" ])
        [files removeItemAtPath:[profileDir stringByAppendingPathComponent:saved] error:nil];
}

static void forgetWindows(NSString *userData) {
    NSFileManager *files = NSFileManager.defaultManager;
    for (NSString *top in @[ @"Webstore Downloads", @"component_crx_cache", @"BrowserMetrics" ])
        [files removeItemAtPath:[userData stringByAppendingPathComponent:top] error:nil];
    cleanHelperProfile([userData stringByAppendingPathComponent:@"Default"]);
    for (NSString *name in [files contentsOfDirectoryAtPath:userData error:nil])
        if ([name hasPrefix:@"Profile "]) cleanHelperProfile([userData stringByAppendingPathComponent:name]);
}

// Fetch.fulfillRequest creates a response without SSLInfo, so Chromium rejects WebAuthn on it unless this pref is set.
static void setAllowSyntheticOriginInProfile(NSString *profileDir, BOOL createIfMissing) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *path = [profileDir stringByAppendingPathComponent:@"Preferences"];
    NSMutableDictionary *prefs;
    if ([files fileExistsAtPath:path]) {
        NSData *raw = [NSData dataWithContentsOfFile:path];
        id parsed = raw ? [NSJSONSerialization JSONObjectWithData:raw options:NSJSONReadingMutableContainers error:nil] : nil;
        if (![parsed isKindOfClass:NSMutableDictionary.class]) return;
        prefs = parsed;
    } else if (createIfMissing) {
        [files createDirectoryAtPath:profileDir withIntermediateDirectories:YES attributes:nil error:nil];
        prefs = [NSMutableDictionary dictionary];
    } else {
        return;
    }
    NSMutableDictionary *webauthn = [prefs[@"webauthn"] isKindOfClass:NSDictionary.class]
        ? [prefs[@"webauthn"] mutableCopy]
        : [NSMutableDictionary dictionary];
    if ([webauthn[@"allow_with_broken_certs"] isEqual:@YES] && [webauthn[@"create_in_icloud_keychain"] isEqual:@YES]) return;
    webauthn[@"allow_with_broken_certs"] = @YES;
    webauthn[@"create_in_icloud_keychain"] = @YES;
    prefs[@"webauthn"] = webauthn;
    NSData *data = [NSJSONSerialization dataWithJSONObject:prefs options:0 error:nil];
    if (data) [data writeToFile:path options:NSDataWritingAtomic error:nil];
}

static void allowSyntheticOrigin(NSString *userData) {
    setAllowSyntheticOriginInProfile([userData stringByAppendingPathComponent:@"Default"], YES);
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:userData error:nil])
        if ([name hasPrefix:@"Profile "]) setAllowSyntheticOriginInProfile([userData stringByAppendingPathComponent:name], NO);
}

static NSDictionary *sheetBounds(void) {
    CGRect screen = CGDisplayBounds(CGMainDisplayID());
    return @{
        @"left" : @((int)(CGRectGetMidX(screen) - kSheetWidth / 2)), @"top" : @((int)(CGRectGetMidY(screen) - kSheetHeight / 2 - 100)),
        @"width" : @(kSheetWidth), @"height" : @(kSheetHeight),
    };
}

static pid_t spawnCDPProcess(NSArray<NSString *> *args, NSArray<NSString *> *envOverrides, int toHelper[2], int fromHelper[2]) {
    const char **argv = calloc(args.count + 1, sizeof *argv);
    if (!argv) return 0;
    for (NSUInteger i = 0; i < args.count; i++) argv[i] = args[i].UTF8String;
    // adddup2 onto 3 and 4 would clobber a pipe end already sitting there.
    int childIn = toHelper[0] <= 4 ? fcntl(toHelper[0], F_DUPFD_CLOEXEC, 5) : toHelper[0];
    int childOut = fromHelper[1] <= 4 ? fcntl(fromHelper[1], F_DUPFD_CLOEXEC, 5) : fromHelper[1];
    pid_t pid = 0;
    if (childIn >= 0 && childOut >= 0) {
        posix_spawn_file_actions_t files;
        posix_spawn_file_actions_init(&files);
        posix_spawn_file_actions_adddup2(&files, childIn, 3);
        posix_spawn_file_actions_adddup2(&files, childOut, 4);
        for (int fd = 0; fd < 3; fd++) posix_spawn_file_actions_addopen(&files, fd, "/dev/null", fd ? O_WRONLY : O_RDONLY, 0);
        pid = DPSpawnDisclaimed(argv, envOverrides, &files);
        posix_spawn_file_actions_destroy(&files);
    }
    if (childIn >= 0 && childIn != toHelper[0]) close(childIn);
    if (childOut >= 0 && childOut != fromHelper[1]) close(childOut);
    free(argv);
    return pid;
}

pid_t DPLaunchPasskeyBrowser(NSString *home, DPPasskeyBackend backend, NSString *appPath, BOOL startNoWindow, int toHelper[2], int fromHelper[2]) {
    if (backend == DPPasskeyBackendChrome && appPath.length) {
        NSString *data = [home stringByAppendingPathComponent:@"passkey-chrome"];
        [NSFileManager.defaultManager createDirectoryAtPath:data withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:nil];
        chmod(data.fileSystemRepresentation, 0700);
        NSString *userData = [data stringByAppendingPathComponent:@"ud"];
        forgetWindows(userData);
        allowSyntheticOrigin(userData);

        NSString *exe = [appPath stringByAppendingPathComponent:@"Contents/MacOS/Google Chrome"];
        NSDictionary *bounds = sheetBounds();
        NSMutableArray<NSString *> *args = [@[
            exe,
            [@"--user-data-dir=" stringByAppendingString:userData],
            @"--no-first-run",
            @"--no-default-browser-check",
            @"--hide-crash-restore-bubble",
            @"--disable-extensions",
            @"--disable-component-extensions-with-background-pages",
            @"--disable-background-networking",
            @"--disable-sync",
            @"--remote-debugging-pipe",
            @"--mute-audio",
        ] mutableCopy];
        if (startNoWindow) {
            [args addObject:@"--no-startup-window"];
        } else {
            [args addObject:[NSString stringWithFormat:@"--window-size=%@,%@", bounds[@"width"], bounds[@"height"]]];
            [args addObject:[NSString stringWithFormat:@"--window-position=%@,%@", bounds[@"left"], bounds[@"top"]]];
            [args addObject:@"about:blank"];
        }
        return spawnCDPProcess(args, nil, toHelper, fromHelper);
    }

    if (backend != DPPasskeyBackendDia) return 0;
    NSString *data = [home stringByAppendingPathComponent:@"passkey-helper"];
    // It holds a copy of Dia's signed-in account.
    [NSFileManager.defaultManager createDirectoryAtPath:data withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:nil];
    chmod(data.fileSystemRepresentation, 0700);
    NSString *userData = [data stringByAppendingPathComponent:@"ud/User Data"];
    signInAsDia(userData);
    skipIntro(data);
    forgetWindows(userData);
    allowSyntheticOrigin(userData);

    NSString *exe = [(appPath.length ? appPath : [home stringByAppendingPathComponent:@"pristine/Dia.app"]) stringByAppendingPathComponent:@"Contents/MacOS/Dia"];
    NSDictionary *bounds = sheetBounds();
    // Disable sync and extensions so the helper stays minimal and doesn't touch synced user state.
    NSArray<NSString *> *args = @[
        exe,
        [@"--user-data-dir=" stringByAppendingString:[data stringByAppendingPathComponent:@"ud"]],
        [NSString stringWithFormat:@"--window-size=%@,%@", bounds[@"width"], bounds[@"height"]],
        [NSString stringWithFormat:@"--window-position=%@,%@", bounds[@"left"], bounds[@"top"]],
        @"--no-first-run",
        @"--no-default-browser-check",
        @"--disable-extensions",
        @"--disable-component-extensions-with-background-pages",
        @"--disable-background-networking",
        @"--remote-debugging-pipe",
        @"--mute-audio",
        @"-transientFeatureFlagOverrides", @"sync-enabled=false",
    ];
    return spawnCDPProcess(args, @[ [@"CFFIXED_USER_HOME=" stringByAppendingString:data] ], toHelper, fromHelper);
}


static BOOL hasWindowOnScreen(pid_t pid) {
    NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *window in windows)
        if ([window[(id)kCGWindowOwnerPID] intValue] == pid && [window[(id)kCGWindowLayer] intValue] == 0) return YES;
    return NO;
}

typedef NS_ENUM(int, DPStartup) { DPStartupReady, DPStartupSignedOut, DPStartupFailed };

static DPStartup waitForStartupTab(pid_t pid, int seconds, NSString **targetId, NSNumber **windowId) {
    int maxTries = seconds * 33;
    for (int tries = 0, tablessWindow = 0; tries < maxTries; tries++, usleep(30000)) {
        NSDictionary *targets = send(@"Target.getTargets", nil, nil);
        if (!targets) return DPStartupFailed;
        for (NSDictionary *target in asArray(asDictionary(targets[@"result"])[@"targetInfos"])) {
            if (![target isKindOfClass:NSDictionary.class] || ![target[@"type"] isEqual:@"page"]) continue;
            NSString *tid = asString(target[@"targetId"]);
            if (!tid) continue;
            NSDictionary *window = asDictionary(send(@"Browser.getWindowForTarget", @{ @"targetId" : tid }, nil)[@"result"]);
            if (![asDictionary(window[@"bounds"])[@"width"] intValue] || !window[@"windowId"]) continue;
            *targetId = tid;
            *windowId = window[@"windowId"];
            return DPStartupReady;
        }
        tablessWindow = hasWindowOnScreen(pid) ? tablessWindow + 1 : 0;
        if (tablessWindow == 66) return DPStartupSignedOut;
    }
    return DPStartupFailed;
}

static NSString *pageHTML(NSString *title, NSString *detail, NSString *site) {
    NSString *html = [NSString stringWithFormat:
        @"<!doctype html><meta name=color-scheme content='light dark'><title>Passkey</title>"
         "<style>html,body{height:100%%;margin:0}body{display:grid;place-items:center;text-align:center;font:13px -apple-system,sans-serif;"
         "background:Canvas;color:CanvasText}b{display:block;font-size:15px;margin-bottom:6px}p{margin:0;opacity:.6}</style>"
         "<div><b>%@</b><p>%@</p></div>", title, detail];
    return site ? [html stringByReplacingOccurrencesOfString:@"{site}" withString:site] : html;
}

static NSString *pageScript(NSString *title, NSString *detail) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:@[ pageHTML(title, detail, nil) ] options:0 error:nil];
    return [NSString stringWithFormat:@"(() => { const h = %@[0].replace('{site}', location.host);"
                                       " try { document.open(); document.write(h); document.close(); }"
                                       " catch { document.documentElement.replaceWith(document.importNode(new DOMParser().parseFromString(h, 'text/html').documentElement, true)); } })()",
                                      [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]];
}

static NSString *originOfURL(NSString *url) {
    if (![url isKindOfClass:NSString.class]) return nil;
    NSURLComponents *parts = [NSURLComponents componentsWithString:url];
    NSString *scheme = parts.scheme.lowercaseString, *host = parts.host.lowercaseString;
    if (!scheme.length || !host.length) return nil;
    NSNumber *port = parts.port;
    if (port && (([scheme isEqualToString:@"https"] && port.intValue == 443) || ([scheme isEqualToString:@"http"] && port.intValue == 80)))
        port = nil;
    if ([host containsString:@":"] && ![host hasPrefix:@"["]) host = [NSString stringWithFormat:@"[%@]", host];
    return port ? [NSString stringWithFormat:@"%@://%@:%@", scheme, host, port]
                : [NSString stringWithFormat:@"%@://%@", scheme, host];
}

static NSArray<NSString *> *candidatePaths(NSString *pagePath) {
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithObjects:@"/robots.txt", @"/.well-known/webauthn", @"/", nil];
    if ([pagePath isKindOfClass:NSString.class] && [pagePath hasPrefix:@"/"]
        && ![pagePath containsString:@"?"] && ![pagePath containsString:@"#"] && ![paths containsObject:pagePath])
        [paths addObject:pagePath];
    return paths;
}

static BOOL isTLSError(NSString *errorText) {
    return [errorText isKindOfClass:NSString.class]
        && ([errorText containsString:@"ERR_CERT_"] || [errorText containsString:@"ERR_SSL_"]);
}

static NSString *navigationError(NSDictionary *navigation) { return asString(asDictionary(navigation[@"result"])[@"errorText"]); }

static BOOL atOrigin(NSString *session, NSString *origin, void (^onEvent)(NSDictionary *event)) {
    for (int tries = 0; tries < 250; tries++, usleep(20000)) {
        NSArray *state = evaluateWithEvents(session, @"[location.origin, document.readyState]", onEvent);
        if (!state) {
            if (!gHelper.from || feof(gHelper.from)) return NO;
            continue;
        }
        if (![state isKindOfClass:NSArray.class] || state.count < 2) return NO;
        if (![originOfURL(state.firstObject) isEqualToString:origin]) return NO;
        if ([state.lastObject isEqual:@"complete"]) return YES;
    }
    return NO;
}

BOOL DPPasskeyOpenOriginSynthetic(NSString *session, NSString *origin) {
    NSString *expectedOrigin = originOfURL(origin);
    if (!expectedOrigin || ![expectedOrigin hasPrefix:@"https://"]) return NO;

    send(@"Page.setBypassCSP", @{ @"enabled" : @YES }, session);
    send(@"Emulation.setScriptExecutionDisabled", @{ @"value" : @YES }, session);
    send(@"Fetch.enable", @{ @"patterns" : @[ @{ @"urlPattern" : @"*", @"requestStage" : @"Request" } ] }, session);

    NSRange schemeEnd = [expectedOrigin rangeOfString:@"://"];
    NSString *site = schemeEnd.location != NSNotFound ? [expectedOrigin substringFromIndex:NSMaxRange(schemeEnd)] : expectedOrigin;
    NSString *syntheticBody = [[pageHTML(@"Use your passkey for {site}",
                                         @"DiaTweaks opened this window to reach Apple Passwords. It closes by itself.",
                                         site) dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];

    void (^onEvent)(NSDictionary *) = ^(NSDictionary *event) {
        if (![event[@"method"] isEqualToString:@"Fetch.requestPaused"]) return;
        NSDictionary *params = asDictionary(event[@"params"]);
        NSString *requestId = asString(params[@"requestId"]);
        NSString *url = asString(asDictionary(params[@"request"])[@"url"]);
        NSString *type = asString(params[@"resourceType"]);
        if (!requestId) return;
        if ([type isEqualToString:@"Document"] && [originOfURL(url) isEqualToString:expectedOrigin]) {
            writeCDP(@"Fetch.fulfillRequest", @{
                @"requestId" : requestId,
                @"responseCode" : @200,
                @"responseHeaders" : @[ @{ @"name" : @"Content-Type", @"value" : @"text/html; charset=utf-8" } ],
                @"body" : syntheticBody,
            }, session);
            return;
        }
        writeCDP(@"Fetch.failRequest", @{ @"requestId" : requestId, @"errorReason" : @"Aborted" }, session);
    };

    NSDictionary *nav = sendWithEvents(@"Page.navigate", @{ @"url" : [expectedOrigin stringByAppendingString:@"/"] }, session, onEvent);
    BOOL landed = nav && !navigationError(nav).length && atOrigin(session, expectedOrigin, onEvent);
    send(@"Fetch.disable", nil, session);
    send(@"Emulation.setScriptExecutionDisabled", @{ @"value" : @NO }, session);
    return landed;
}

static BOOL openOrigin(NSString *session, NSString *origin, NSString *pagePath) {
    NSString *expectedOrigin = originOfURL(origin);
    if (!expectedOrigin || (![expectedOrigin hasPrefix:@"https://"] && ![expectedOrigin hasPrefix:@"http://"])) return NO;

    send(@"Page.setBypassCSP", @{ @"enabled" : @YES }, session);
    send(@"Emulation.setScriptExecutionDisabled", @{ @"value" : @YES }, session);
    send(@"Fetch.enable", @{ @"patterns" : @[ @{ @"urlPattern" : @"*", @"requestStage" : @"Request" } ] }, session);

    __block BOOL sawCrossOriginRedirect = NO;
    __block BOOL sawServerResponse = NO;
    __block BOOL synthetic = NO;
    NSMutableSet<NSString *> *originRequestIds = [NSMutableSet set];
    NSRange schemeEnd = [expectedOrigin rangeOfString:@"://"];
    NSString *site = schemeEnd.location != NSNotFound ? [expectedOrigin substringFromIndex:NSMaxRange(schemeEnd)] : expectedOrigin;
    NSString *syntheticBody = [[pageHTML(@"Use your passkey for {site}",
                                         @"DiaTweaks opened this window to reach Apple Passwords. It closes by itself.",
                                         site) dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];

    void (^onEvent)(NSDictionary *) = ^(NSDictionary *event) {
        if (![event[@"method"] isEqualToString:@"Fetch.requestPaused"]) return;
        NSDictionary *params = asDictionary(event[@"params"]);
        NSString *requestId = asString(params[@"requestId"]);
        NSString *url = asString(asDictionary(params[@"request"])[@"url"]);
        NSString *type = asString(params[@"resourceType"]);
        if (!requestId) return;
        if ([type isEqualToString:@"Document"] && [originOfURL(url) isEqualToString:expectedOrigin]) {
            if (synthetic) {
                writeCDP(@"Fetch.fulfillRequest", @{
                    @"requestId" : requestId,
                    @"responseCode" : @200,
                    @"responseHeaders" : @[ @{ @"name" : @"Content-Type", @"value" : @"text/html; charset=utf-8" } ],
                    @"body" : syntheticBody,
                }, session);
            } else {
                [originRequestIds addObject:requestId];
                writeCDP(@"Fetch.continueRequest", @{ @"requestId" : requestId }, session);
            }
            return;
        }
        NSString *fromId = asString(params[@"redirectedRequestId"]);
        if ([type isEqualToString:@"Document"] && fromId && [originRequestIds containsObject:fromId])
            sawCrossOriginRedirect = YES;
        writeCDP(@"Fetch.failRequest", @{ @"requestId" : requestId, @"errorReason" : @"Aborted" }, session);
    };

    BOOL landed = NO;
    BOOL sawTLSError = NO;
    for (NSString *path in candidatePaths(pagePath)) {
        NSDictionary *nav = sendWithEvents(@"Page.navigate", @{ @"url" : [expectedOrigin stringByAppendingString:path] }, session, onEvent);
        if (!nav) break;
        NSString *errorText = navigationError(nav);
        if (isTLSError(errorText)) {
            sawTLSError = YES;
            break;
        }
        if (!errorText.length || [errorText isEqualToString:@"net::ERR_HTTP_RESPONSE_CODE_FAILURE"])
            sawServerResponse = YES;
        if (!errorText.length && atOrigin(session, expectedOrigin, onEvent)) {
            landed = YES;
            break;
        }
    }

    if (!landed && !sawTLSError && (sawCrossOriginRedirect || sawServerResponse)) {
        synthetic = YES;
        NSDictionary *nav = sendWithEvents(@"Page.navigate", @{ @"url" : [expectedOrigin stringByAppendingString:@"/"] }, session, onEvent);
        if (nav && !navigationError(nav).length) landed = atOrigin(session, expectedOrigin, onEvent);
    }

    if (landed && !synthetic)
        evaluateWithEvents(session, pageScript(@"Use your passkey for {site}",
                                               @"DiaTweaks opened this window to reach Apple Passwords. It closes by itself."), onEvent);

    send(@"Fetch.disable", nil, session);
    send(@"Emulation.setScriptExecutionDisabled", @{ @"value" : @NO }, session);
    return landed;
}

// Only the frontmost app can bring another forward, and that's Dia.
static void tellDia(NSString *what, pid_t helper) {
    [NSDistributedNotificationCenter.defaultCenter postNotificationName:[@"com.diapatches.passkeys." stringByAppendingString:what]
                                                                 object:@(helper).stringValue
                                                               userInfo:nil
                                                     deliverImmediately:YES];
}

NSDictionary *DPPasskeyExecuteWebAuthnWithCancel(NSString *session, NSString *targetId, NSString *kind, NSString *origin, NSDictionary *options,
                                                 int cancelFd, BOOL *outCancelled, BOOL *outTargetClosed) {
    if (outCancelled) *outCancelled = NO;
    if (outTargetClosed) *outTargetClosed = NO;
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{ @"kind" : kind, @"options" : options, @"origin" : origin } options:0 error:nil];
    if (!json) return failure(@"Invalid passkey request.");
    // The site can navigate away after arriving, and the passkey would then be for wherever it went. Checked in the same
    // task that starts the request, it can't move in between.
    NSString *script = [NSString stringWithFormat:@"(async ({ kind, options, origin }) => {"
                                                    "  if (location.origin !== origin) return { error: { name: 'NotAllowedError', message: 'The site left before the passkey request.' } };"
                                                    "  const signal = AbortSignal.timeout(Math.min(options.timeout || 300000, 600000));"
                                                    "  try {"
                                                    "    const credential = kind === 'create'"
                                                    "      ? await navigator.credentials.create({ publicKey: PublicKeyCredential.parseCreationOptionsFromJSON(options), signal })"
                                                    "      : await navigator.credentials.get({ publicKey: PublicKeyCredential.parseRequestOptionsFromJSON(options), signal });"
                                                    "    return { credential: credential.toJSON() };"
                                                    "  } catch (e) { return { error: { name: e.name === 'TimeoutError' ? 'NotAllowedError' : e.name, message: e.message } }; }"
                                                    "})(%@)",
                                                   [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]];
    int requestedMs = [options[@"timeout"] isKindOfClass:NSNumber.class] ? [options[@"timeout"] intValue] : 300000;
    if (requestedMs <= 0) requestedMs = 300000;
    if (requestedMs > 600000) requestedMs = 600000;
    int cdpTimeoutMs = requestedMs + 15000;
    NSDictionary *params = @{ @"expression" : script, @"awaitPromise" : @YES, @"returnByValue" : @YES, @"userGesture" : @YES };
    NSDictionary *reply = sendWithEventsTimed(@"Runtime.evaluate", params, session, targetId, cdpTimeoutMs, cancelFd, outCancelled, outTargetClosed, nil);
    id result = asDictionary(asDictionary(reply[@"result"])[@"result"])[@"value"];
    if (![result isKindOfClass:NSDictionary.class]) {
        if (outCancelled && *outCancelled) return failure(@"The passkey request was cancelled.");
        return failure(@"The passkey helper quit before answering.");
    }
    if (result[@"credential"]) evaluate(session, pageScript(@"Done", @"This window closes in a moment. Thanks for waiting."));
    return result;
}

static NSDictionary *runInHelperWithBackend(NSString *home, DPPasskeyBackend backend, pid_t pid, NSString *kind, NSString *origin, NSString *path, id options) {
    if (![kind isKindOfClass:NSString.class] || ![origin isKindOfClass:NSString.class] || ![options isKindOfClass:NSDictionary.class])
        return failure(@"Invalid passkey request.");
    NSDate *t0 = NSDate.date;

    // Verify TLS in parallel with helper startup so cold boot pays 0 ms extra for the TLS check.
    __block DPTLSStatus tlsStatus = DPTLSStatusTransportError;
    dispatch_group_t tlsGroup = dispatch_group_create();
    dispatch_group_async(tlsGroup, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        tlsStatus = DPVerifyOriginTLS(origin);
    });

    NSString *targetId = nil;
    NSNumber *windowId = nil;
    if (backend == DPPasskeyBackendChrome) {
        if (!send(@"Target.getTargets", nil, nil)) {
            dispatch_group_wait(tlsGroup, dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC));
            return failure(@"The passkey helper didn't open.");
        }
        NSDictionary *bounds = sheetBounds();
        NSDictionary *created = send(@"Target.createTarget", @{
            @"url" : @"about:blank",
            @"newWindow" : @YES,
            @"width" : bounds[@"width"],
            @"height" : bounds[@"height"],
            @"left" : bounds[@"left"],
            @"top" : bounds[@"top"],
        }, nil);
        targetId = asString(asDictionary(created[@"result"])[@"targetId"]);
        if (!targetId) {
            dispatch_group_wait(tlsGroup, dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC));
            return failure(@"Couldn't open a passkey window.");
        }
        NSDictionary *window = asDictionary(send(@"Browser.getWindowForTarget", @{ @"targetId" : targetId }, nil)[@"result"]);
        windowId = window[@"windowId"];
    } else {
        DPStartup startup = waitForStartupTab(pid, 60, &targetId, &windowId);
        if (startup == DPStartupSignedOut) {
            tellDia(@"signIn", pid);
            startup = waitForStartupTab(pid, 600, &targetId, &windowId);
        }
        if (startup != DPStartupReady || !targetId || !windowId) return failure(@"The passkey copy of Dia didn't open.");
    }
    NSTimeInterval bootMs = -t0.timeIntervalSinceNow * 1000.0;

    if (windowId) send(@"Browser.setWindowBounds", @{ @"windowId" : windowId, @"bounds" : sheetBounds() }, nil);
    NSDictionary *attached = send(@"Target.attachToTarget", @{ @"targetId" : targetId, @"flatten" : @YES }, nil);
    NSString *session = asString(asDictionary(attached[@"result"])[@"sessionId"]);
    if (!session) return failure(@"Couldn't connect to the passkey helper.");

    dispatch_group_wait(tlsGroup, dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC));
    NSDate *tOpen = NSDate.date;
    BOOL opened = NO;
    if (tlsStatus == DPTLSStatusCertError) {
        return failure(@"The site's TLS certificate isn't trusted.");
    } else if (tlsStatus == DPTLSStatusVerified) {
        opened = DPPasskeyOpenOriginSynthetic(session, origin);
    } else {
        opened = openOrigin(session, origin, path);
    }
    if (!opened) return failure(@"Couldn't open the site in the passkey helper.");
    NSTimeInterval openMs = -tOpen.timeIntervalSinceNow * 1000.0;

    NSDate *tFocus = NSDate.date;
    tellDia(@"show", pid);
    // WebAuthn refuses an unfocused page, and focus comes once Dia has brought the copy forward.
    for (int tries = 0; tries < 80; tries++, usleep(25000))
        if ([evaluate(session, @"document.hasFocus()") boolValue]) break;
    NSTimeInterval focusMs = -tFocus.timeIntervalSinceNow * 1000.0;
    DPPasskeyLog(home, [NSString stringWithFormat:@"backend=%s mode=cold boot=%.0fms open=%.0fms focus=%.0fms ready=%.0fms",
                                                  backend == DPPasskeyBackendChrome ? "chrome" : "dia",
                                                  bootMs, openMs, focusMs, -t0.timeIntervalSinceNow * 1000.0]);

    return DPPasskeyExecuteWebAuthnWithCancel(session, targetId, kind, origin, options, -1, NULL, NULL);
}

__attribute__((unused)) static NSDictionary *runInHelper(pid_t pid, NSString *kind, NSString *origin, NSString *path, id options) {
    return runInHelperWithBackend(nil, DPPasskeyBackendDia, pid, kind, origin, path, options);
}

BOOL DPValidPasskeyRequest(NSDictionary *request) { return validRequest(request); }
BOOL DPValidPasskeyWarmRequest(NSDictionary *request) {
    return [request isKindOfClass:NSDictionary.class] && [request[@"kind"] isEqual:@"warm"] && canonicalOrigin(request[@"origin"]);
}
NSDictionary *DPReadPasskeyNativeMessage(FILE *stream) { return readMessageFrom(stream); }
void DPWritePasskeyNativeMessage(NSDictionary *message) { writeMessage(message); }
NSDictionary *DPPasskeyFailure(NSString *message) { return failure(message); }
NSDictionary *DPPasskeySheetBounds(void) { return sheetBounds(); }
void DPPasskeyTellDia(NSString *what, pid_t helper) { tellDia(what, helper); }
void DPSetActivePasskeyHelper(pid_t pid, FILE *from, FILE *to) {
    pthread_mutex_lock(&gHelperLock);
    gHelper.pid = pid;
    gHelper.from = from;
    gHelper.to = to;
    gHelper.phase = pid > 0 ? HelperRunning : HelperGone;
    resetHelperReadBuffer(from);
    pthread_mutex_unlock(&gHelperLock);
}
NSDictionary *DPPasskeyCDPSend(NSString *method, NSDictionary *params, NSString *session) { return send(method, params, session); }
NSDictionary *DPPasskeyCDPSendTimed(NSString *method, NSDictionary *params, NSString *session, int timeoutMs) {
    return sendWithEventsTimed(method, params, session, nil, timeoutMs, -1, NULL, NULL, nil);
}
int DPPasskeyCDPWrite(NSString *method, NSDictionary *params, NSString *session) { return writeCDP(method, params, session); }
id DPPasskeyCDPEvaluate(NSString *session, NSString *expression) { return evaluate(session, expression); }
BOOL DPPasskeyWaitForCDP(int timeoutMs) {
    return sendWithEventsTimed(@"Target.getTargets", nil, nil, nil, timeoutMs > 0 ? timeoutMs : 15000, -1, NULL, NULL, nil) != nil;
}
BOOL DPPasskeyWaitForStartupTab(pid_t pid, int seconds, NSString *__autoreleasing *targetId, NSNumber *__autoreleasing *windowId, BOOL *outSignedOut) {
    DPStartup s = waitForStartupTab(pid, seconds, targetId, windowId);
    if (outSignedOut) *outSignedOut = (s == DPStartupSignedOut);
    return s == DPStartupReady;
}
BOOL DPPasskeyOpenOriginFallback(NSString *session, NSString *origin, NSString *pagePath) { return openOrigin(session, origin, pagePath); }
NSString *DPPasskeyPageScript(NSString *title, NSString *detail) { return pageScript(title, detail); }

static void closePair(int fds[2]) {
    for (int i = 0; i < 2; i++) {
        if (fds[i] >= 0) close(fds[i]);
        fds[i] = -1;
    }
}

static void closeHelperStreams(void) {
    resetHelperReadBuffer(NULL);
    if (gHelper.from) fclose(gHelper.from);
    if (gHelper.to) fclose(gHelper.to);
    gHelper.from = gHelper.to = NULL;
}

static void registerHelper(pid_t pid) {
    pthread_mutex_lock(&gHelperLock);
    gHelper.pid = pid;
    if (gHelper.phase == HelperCancelledBeforeStart) cancelRegisteredHelper();
    else gHelper.phase = HelperRunning;
    pthread_mutex_unlock(&gHelperLock);
}

static void killHelper(pid_t pid) {
    pthread_mutex_lock(&gHelperLock);
    gHelper.phase = HelperGone;
    gHelper.pid = 0;
    kill(pid, SIGKILL);
    pthread_mutex_unlock(&gHelperLock);
    while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
}

static int openPasskeyLock(NSString *home) {
    if (!home.length) return -1;
    if (![NSFileManager.defaultManager createDirectoryAtPath:home withIntermediateDirectories:YES attributes:nil error:nil]) return -1;
    return open([home stringByAppendingPathComponent:@"passkey-helper.lock"].fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
}

static BOOL lockPasskeyHelper(int lock) {
    while (flock(lock, LOCK_EX | LOCK_NB) != 0) {
        if (errno == EINTR) continue;
        if (errno != EWOULDBLOCK || helperCancelled()) return NO;
        usleep(50000);
    }
    return !helperCancelled();
}

int DPRunPasskeyHostWithRequest(NSString *home, NSDictionary *request) {
    if (DPValidPasskeyWarmRequest(request)) {
        writeMessage(@{ @"warm" : @YES, @"reused" : @NO });
        return 0;
    }
    if (!validRequest(request)) return 1;
    pthread_t watcher;
    if (pthread_create(&watcher, NULL, watchForCancel, NULL) == 0) pthread_detach(watcher);

    int lock = openPasskeyLock(home);
    if (lock < 0) return bail(@"Couldn't open the passkey lock file.", 1);
    if (!lockPasskeyHelper(lock)) {
        close(lock);
        if (helperCancelled()) return bail(@"The passkey request was cancelled.", 0);
        return bail(@"Couldn't lock the passkey helper.", 1);
    }

    NSString *appPath = nil;
    DPPasskeyBackend backend = DPSelectPasskeyBackend(home, &appPath);
    int toHelper[2] = { -1, -1 }, fromHelper[2] = { -1, -1 };
    pid_t pid = 0;
    if (backend == DPPasskeyBackendNone
        || pipe(toHelper) != 0 || pipe(fromHelper) != 0
        || !(pid = DPLaunchPasskeyBrowser(home, backend, appPath, backend == DPPasskeyBackendChrome, toHelper, fromHelper))) {
        closePair(toHelper);
        closePair(fromHelper);
        close(lock);
        return bail(@"Couldn't start the passkey copy of Dia.", 1);
    }
    registerHelper(pid);
    close(toHelper[0]);
    toHelper[0] = -1;
    close(fromHelper[1]);
    fromHelper[1] = -1;

    gHelper.from = fdopen(fromHelper[0], "r");
    if (gHelper.from) fromHelper[0] = -1;
    gHelper.to = fdopen(toHelper[1], "w");
    if (gHelper.to) toHelper[1] = -1;
    resetHelperReadBuffer(gHelper.from);
    if (!gHelper.from || !gHelper.to) {
        closeHelperStreams();
        closePair(toHelper);
        closePair(fromHelper);
        killHelper(pid);
        close(lock);
        return bail(@"Couldn't connect to the passkey copy of Dia.", 1);
    }

    NSDictionary *result = runInHelperWithBackend(home, backend, pid, request[@"kind"], request[@"origin"], request[@"path"], request[@"options"]);
    // Dia kills this process once it has the answer, so the copy has to quit before then.
    sendWithEventsTimed(@"Browser.close", nil, nil, nil, 1500, -1, NULL, NULL, nil);
    BOOL exited = NO;
    for (int i = 0; i < 50 && !exited; i++) {
        pthread_mutex_lock(&gHelperLock);
        pid_t w = waitpid(pid, NULL, WNOHANG);
        exited = w == pid || (w < 0 && errno == ECHILD);
        if (exited) {
            gHelper.phase = HelperGone;
            gHelper.pid = 0;
        }
        pthread_mutex_unlock(&gHelperLock);
        if (!exited) usleep(100000);
    }
    if (!exited) killHelper(pid);
    closeHelperStreams();
    close(lock);
    if (backend == DPPasskeyBackendDia) DPForgetApp([home stringByAppendingPathComponent:@"pristine/Dia.app"]);
    writeMessage(result);
    return 0;
}

int DPRunPasskeyHost(NSString *home) {
    return DPRunPasskeyHostWithRequest(home, readMessageFrom(stdin));
}
