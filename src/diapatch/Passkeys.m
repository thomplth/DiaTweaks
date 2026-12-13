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
#import "Disclaim.h"

static const int kSheetWidth = 480, kSheetHeight = 300;
static const uint32_t kMaxMessageLength = 1024 * 1024;
static const NSUInteger kMaxHelperMessageLength = 16 * 1024 * 1024;

typedef NS_ENUM(NSUInteger, DPTLSStatus) {
    DPTLSStatusVerified = 0,
    DPTLSStatusCertError,
    DPTLSStatusTransportError,
};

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

static DPTLSStatus verifyOriginTLS(NSString *origin) {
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

static void logPasskeyTiming(NSString *home, NSString *line) {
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
static BOOL gHelperReadEOF;

static NSDictionary *asDictionary(id value) { return [value isKindOfClass:NSDictionary.class] ? value : nil; }
static NSArray *asArray(id value) { return [value isKindOfClass:NSArray.class] ? value : nil; }
static NSString *asString(id value) { return [value isKindOfClass:NSString.class] ? value : nil; }

static void resetHelperReadBuffer(FILE *stream) {
    if (gHelperReadStream != stream) {
        gHelperReadStream = stream;
        gHelperReadBuf = stream ? [NSMutableData data] : nil;
        gHelperReadEOF = NO;
    }
}

static NSDictionary *readFromHelperTimed(int timeoutMs) {
    if (!gHelper.from) {
        gHelperReadEOF = YES;
        return nil;
    }
    gHelperReadEOF = NO;
    int fromFd = fileno(gHelper.from);
    if (fromFd < 0) {
        NSMutableData *data = [NSMutableData data];
        char chunk[16 * 1024];
        size_t used = 0;
        for (;;) {
            int c = getc_unlocked(gHelper.from);
            if (c == EOF) {
                if (!ferror(gHelper.from) || errno != EINTR) {
                    gHelperReadEOF = YES;
                    return nil;
                }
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
        if (gHelperReadBuf.length > 0) {
            const uint8_t *bytes = gHelperReadBuf.bytes;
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
        struct pollfd pfd = { .fd = fromFd, .events = POLLIN };
        int ready = poll(&pfd, 1, waitMs);
        if (ready < 0) {
            if (errno == EINTR) continue;
            gHelperReadEOF = YES;
            gHelperReadStream = NULL;
            gHelperReadBuf = nil;
            return nil;
        }
        if (ready == 0) return nil;
        uint8_t chunk[16 * 1024];
        ssize_t n = read(fromFd, chunk, sizeof chunk);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) {
            gHelperReadEOF = YES;
            gHelperReadStream = NULL;
            gHelperReadBuf = nil;
            return nil;
        }
        if (gHelperReadBuf.length + (NSUInteger)n > kMaxHelperMessageLength) return nil;
        [gHelperReadBuf appendBytes:chunk length:(NSUInteger)n];
    }
}

__attribute__((unused)) static NSDictionary *readFromHelper(void) { return readFromHelperTimed(-1); }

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
                                         int timeoutMs, void (^onEvent)(NSDictionary *event)) {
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
        NSDictionary *reply = readFromHelperTimed(remMs);
        if (!reply) return nil;
        if ([reply[@"id"] intValue] == id) return reply;
        if (eventIndicatesTargetClosed(reply, session, targetId)) return nil;
        if (onEvent && reply[@"method"] && (!session || !reply[@"sessionId"] || [reply[@"sessionId"] isEqual:session])) onEvent(reply);
    }
}

static NSDictionary *sendWithEvents(NSString *method, NSDictionary *params, NSString *session, void (^onEvent)(NSDictionary *event)) {
    return sendWithEventsTimed(method, params, session, nil, -1, onEvent);
}

static NSDictionary *send(NSString *method, NSDictionary *params, NSString *session) {
    return sendWithEvents(method, params, session, nil);
}

static id evaluateTimed(NSString *session, NSString *targetId, NSString *expression, int timeoutMs, void (^onEvent)(NSDictionary *event)) {
    if (!expression) return nil;
    NSDictionary *params = @{ @"expression" : expression, @"awaitPromise" : @YES, @"returnByValue" : @YES, @"userGesture" : @YES };
    NSDictionary *reply = sendWithEventsTimed(@"Runtime.evaluate", params, session, targetId, timeoutMs, onEvent);
    return asDictionary(asDictionary(reply[@"result"])[@"result"])[@"value"];
}

static id evaluateWithEvents(NSString *session, NSString *expression, void (^onEvent)(NSDictionary *event)) {
    return evaluateTimed(session, nil, expression, -1, onEvent);
}

__attribute__((unused)) static id evaluate(NSString *session, NSString *expression) {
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

static NSArray *accountStoreSignatures(NSString *folder) {
    NSMutableArray *sigs = [NSMutableArray array];
    for (NSString *name in kAccountStore) {
        NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:[folder stringByAppendingPathComponent:name] error:nil];
        [sigs addObject:attrs ? @[ @(attrs.fileSize), attrs.fileModificationDate ?: NSNull.null ] : NSNull.null];
    }
    return sigs;
}

// Dia may be writing its account store: copy until the files hold still.
static void signInAsDia(NSString *userData) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *dia = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Dia/User Data"];
    [files createDirectoryAtPath:userData withIntermediateDirectories:YES attributes:nil error:nil];
    NSArray *before = accountStoreSignatures(dia);
    if ([accountStoreSignatures(userData) isEqual:before]) return;
    for (int tries = 0; tries < 5; tries++) {
        if (tries > 0) before = accountStoreSignatures(dia);
        for (NSString *name in kAccountStore) {
            [files removeItemAtPath:[userData stringByAppendingPathComponent:name] error:nil];
            [files copyItemAtPath:[dia stringByAppendingPathComponent:name] toPath:[userData stringByAppendingPathComponent:name] error:nil];
        }
        if ([accountStoreSignatures(dia) isEqual:before]) return;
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

static void pruneProfileBloat(NSString *profileDir) {
    NSFileManager *files = NSFileManager.defaultManager;
    for (NSString *item in @[ @"Sessions", @"Sessions_Encrypted", @"tabs.db", @"tabs.db-wal", @"tabs.db-shm",
                              @"Extensions", @"Extension State", @"Service Worker", @"Cache", @"Code Cache" ])
        [files removeItemAtPath:[profileDir stringByAppendingPathComponent:item] error:nil];
}

static void forgetWindows(NSString *userData) {
    NSFileManager *files = NSFileManager.defaultManager;
    for (NSString *bloat in @[ @"Webstore Downloads", @"component_crx_cache", @"BrowserMetrics", @"BrowserMetrics-spare.pma",
                               @"WasmTtsEngine", @"WidevineCdm", @"CertificateRevocation", @"OnDeviceHeadSuggestModel",
                               @"ActorSafetyLists", @"ZxcvbnData", @"OptimizationHints" ])
        [files removeItemAtPath:[userData stringByAppendingPathComponent:bloat] error:nil];
    pruneProfileBloat([userData stringByAppendingPathComponent:@"Default"]);
    for (NSString *name in [files contentsOfDirectoryAtPath:userData error:nil])
        if ([name hasPrefix:@"Profile "]) pruneProfileBloat([userData stringByAppendingPathComponent:name]);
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

static pid_t launchHelper(NSString *home, int toHelper[2], int fromHelper[2]) {
    NSString *data = [home stringByAppendingPathComponent:@"passkey-helper"];
    // It holds a copy of Dia's signed-in account.
    [NSFileManager.defaultManager createDirectoryAtPath:data withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:nil];
    chmod(data.fileSystemRepresentation, 0700);
    NSString *userData = [data stringByAppendingPathComponent:@"ud/User Data"];
    signInAsDia(userData);
    skipIntro(data);
    forgetWindows(userData);
    allowSyntheticOrigin(userData);

    NSString *app = [home stringByAppendingPathComponent:@"pristine/Dia.app/Contents/MacOS/Dia"];
    NSString *profile = [@"--user-data-dir=" stringByAppendingString:[data stringByAppendingPathComponent:@"ud"]];
    NSDictionary *bounds = sheetBounds();
    NSString *size = [NSString stringWithFormat:@"--window-size=%@,%@", bounds[@"width"], bounds[@"height"]];
    NSString *position = [NSString stringWithFormat:@"--window-position=%@,%@", bounds[@"left"], bounds[@"top"]];
    // Disable sync and background components so the helper's empty profile boots fast and doesn't touch synced data.
    const char *argv[] = {
        app.fileSystemRepresentation,
        profile.UTF8String,
        size.UTF8String,
        position.UTF8String,
        "--no-first-run",
        "--no-default-browser-check",
        "--disable-extensions",
        "--disable-component-extensions-with-background-pages",
        "--disable-background-networking",
        "--disable-software-updater",
        "--disable-component-update",
        "--onboarding-force-complete",
        "--onboarding-skip-wizard",
        "--remote-debugging-pipe",
        "--mute-audio",
        "-transientFeatureFlagOverrides", "sync-enabled=false",
        NULL,
    };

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
        pid = DPSpawnDisclaimed(argv, @[ [@"CFFIXED_USER_HOME=" stringByAppendingString:data] ], &files);
        posix_spawn_file_actions_destroy(&files);
    }
    if (childIn >= 0 && childIn != toHelper[0]) close(childIn);
    if (childOut >= 0 && childOut != fromHelper[1]) close(childOut);
    return pid;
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
        NSDictionary *targets = sendWithEventsTimed(@"Target.getTargets", nil, nil, nil, 5000, nil);
        if (!targets) return DPStartupFailed;
        for (NSDictionary *target in asArray(asDictionary(targets[@"result"])[@"targetInfos"])) {
            if (![target isKindOfClass:NSDictionary.class] || ![target[@"type"] isEqual:@"page"]) continue;
            NSString *tid = asString(target[@"targetId"]);
            if (!tid) continue;
            NSDictionary *window = asDictionary(sendWithEventsTimed(@"Browser.getWindowForTarget", @{ @"targetId" : tid }, nil, nil, 2000, nil)[@"result"]);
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
        NSArray *state = evaluateTimed(session, nil, @"[location.origin, document.readyState]", 5000, onEvent);
        if (!state) {
            if (!gHelper.from || gHelperReadEOF) return NO;
            continue;
        }
        if (![state isKindOfClass:NSArray.class] || state.count < 2) return NO;
        if (![originOfURL(state.firstObject) isEqualToString:origin]) return NO;
        if ([state.lastObject isEqual:@"complete"]) return YES;
    }
    return NO;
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

static BOOL openOriginSynthetic(NSString *session, NSString *targetId, NSString *origin) {
    NSString *expectedOrigin = originOfURL(origin);
    if (!expectedOrigin || (![expectedOrigin hasPrefix:@"https://"] && ![expectedOrigin hasPrefix:@"http://"])) return NO;

    sendWithEventsTimed(@"Page.setBypassCSP", @{ @"enabled" : @YES }, session, targetId, 5000, nil);
    sendWithEventsTimed(@"Emulation.setScriptExecutionDisabled", @{ @"value" : @YES }, session, targetId, 5000, nil);
    sendWithEventsTimed(@"Fetch.enable", @{ @"patterns" : @[ @{ @"urlPattern" : @"*", @"requestStage" : @"Request" } ] }, session, targetId, 5000, nil);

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

    BOOL landed = NO;
    NSDictionary *nav = sendWithEventsTimed(@"Page.navigate", @{ @"url" : [expectedOrigin stringByAppendingString:@"/"] }, session, targetId, 5000, onEvent);
    if (nav && !navigationError(nav).length) landed = atOrigin(session, expectedOrigin, onEvent);

    sendWithEventsTimed(@"Fetch.disable", nil, session, targetId, 5000, nil);
    sendWithEventsTimed(@"Emulation.setScriptExecutionDisabled", @{ @"value" : @NO }, session, targetId, 5000, nil);
    return landed;
}

// Only the frontmost app can bring another forward, and that's Dia.
static void tellDia(NSString *what, pid_t helper) {
    [NSDistributedNotificationCenter.defaultCenter postNotificationName:[@"com.diapatches.passkeys." stringByAppendingString:what]
                                                                 object:@(helper).stringValue
                                                               userInfo:nil
                                                     deliverImmediately:YES];
}

static NSDictionary *runInHelperWithHome(NSString *home, pid_t pid, NSString *kind, NSString *origin, NSString *path, id options) {
    if (![kind isKindOfClass:NSString.class] || ![origin isKindOfClass:NSString.class] || ![options isKindOfClass:NSDictionary.class])
        return failure(@"Invalid passkey request.");

    CFAbsoluteTime tStart = CFAbsoluteTimeGetCurrent();
    // Verify the origin's TLS certificate in parallel with Dia's cold boot so the synthetic origin adds 0 ms.
    __block DPTLSStatus probeStatus = DPTLSStatusTransportError;
    dispatch_group_t tlsGroup = dispatch_group_create();
    dispatch_group_async(tlsGroup, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        probeStatus = verifyOriginTLS(origin);
    });

    NSString *targetId = nil;
    NSNumber *windowId = nil;
    NSString *mode = @"fast-target";
    NSDictionary *bounds = sheetBounds();

    // Create a clean target immediately once CDP responds instead of waiting for Dia's SwiftUI shell window.
    if (sendWithEventsTimed(@"Target.getTargets", nil, nil, nil, 15000, nil)) {
        NSDictionary *created = sendWithEventsTimed(@"Target.createTarget", @{
            @"url" : @"about:blank",
            @"newWindow" : @YES,
            @"width" : bounds[@"width"],
            @"height" : bounds[@"height"],
            @"left" : bounds[@"left"],
            @"top" : bounds[@"top"],
        }, nil, nil, 5000, nil);
        targetId = asString(asDictionary(created[@"result"])[@"targetId"]);
    }

    if (!targetId) {
        mode = @"startup-tab";
        DPStartup startup = waitForStartupTab(pid, 60, &targetId, &windowId);
        if (startup == DPStartupSignedOut) {
            tellDia(@"signIn", pid);
            startup = waitForStartupTab(pid, 600, &targetId, &windowId);
        }
        if (startup != DPStartupReady || !targetId || !windowId) return failure(@"The passkey copy of Dia didn't open.");
        sendWithEventsTimed(@"Browser.setWindowBounds", @{ @"windowId" : windowId, @"bounds" : bounds }, nil, nil, 2000, nil);
    }

    NSDictionary *attached = sendWithEventsTimed(@"Target.attachToTarget", @{ @"targetId" : targetId, @"flatten" : @YES }, nil, targetId, 5000, nil);
    NSString *session = asString(asDictionary(attached[@"result"])[@"sessionId"]);
    if (!session) return failure(@"Couldn't connect to the passkey copy of Dia.");
    CFAbsoluteTime tBoot = CFAbsoluteTimeGetCurrent();

    BOOL tlsDone = dispatch_group_wait(tlsGroup, dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC)) == 0;
    DPTLSStatus tlsStatus = tlsDone ? probeStatus : DPTLSStatusTransportError;
    if (tlsStatus == DPTLSStatusCertError) return failure(@"The site's TLS certificate isn't trusted.");

    BOOL opened = NO;
    if (tlsStatus == DPTLSStatusVerified) opened = openOriginSynthetic(session, targetId, origin);
    if (!opened) opened = openOrigin(session, origin, path);
    if (!opened) return failure(@"Couldn't open the site in the passkey copy of Dia.");
    CFAbsoluteTime tOpen = CFAbsoluteTimeGetCurrent();

    sendWithEventsTimed(@"Page.bringToFront", nil, session, targetId, 2000, nil);
    tellDia(@"show", pid);
    // WebAuthn refuses an unfocused page, and focus comes once Dia has brought the copy forward.
    for (int tries = 0; tries < 75; tries++) {
        id focused = evaluateTimed(session, targetId, @"document.hasFocus()", 2000, nil);
        if ([focused boolValue]) break;
        if (!gHelper.from || gHelperReadEOF) break;
        usleep(20000);
    }
    CFAbsoluteTime tReady = CFAbsoluteTimeGetCurrent();
    logPasskeyTiming(home, [NSString stringWithFormat:@"mode=%@ tls=%lu boot=%dms open=%dms focus=%dms ready=%dms origin=%@",
                                                      mode, (unsigned long)tlsStatus,
                                                      (int)((tBoot - tStart) * 1000),
                                                      (int)((tOpen - tBoot) * 1000),
                                                      (int)((tReady - tOpen) * 1000),
                                                      (int)((tReady - tStart) * 1000),
                                                      origin]);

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
    int requestedMs = 300000;
    id rawTimeout = options[@"timeout"];
    if ([rawTimeout isKindOfClass:NSNumber.class]) {
        long long t = [rawTimeout longLongValue];
        if (t > 0 && t < 600000) requestedMs = (int)t;
        else if (t >= 600000) requestedMs = 600000;
    }
    id result = evaluateTimed(session, targetId, script, requestedMs + 15000, nil);
    if (![result isKindOfClass:NSDictionary.class]) return failure(@"The passkey copy of Dia quit before answering.");
    if (result[@"credential"]) evaluateTimed(session, targetId, pageScript(@"Done", @"This window closes in a moment. Thanks for waiting."), 1500, nil);
    return result;
}

__attribute__((unused)) static NSDictionary *runInHelper(pid_t pid, NSString *kind, NSString *origin, NSString *path, id options) {
    return runInHelperWithHome(nil, pid, kind, origin, path, options);
}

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

int DPRunPasskeyHost(NSString *home) {
    NSDictionary *request = readMessageFrom(stdin);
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

    int toHelper[2] = { -1, -1 }, fromHelper[2] = { -1, -1 };
    pid_t pid = 0;
    if (pipe(toHelper) != 0 || pipe(fromHelper) != 0 || !(pid = launchHelper(home, toHelper, fromHelper))) {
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
    if (!gHelper.from || !gHelper.to) {
        closeHelperStreams();
        closePair(toHelper);
        closePair(fromHelper);
        killHelper(pid);
        close(lock);
        return bail(@"Couldn't connect to the passkey copy of Dia.", 1);
    }
    resetHelperReadBuffer(gHelper.from);

    NSDictionary *result = runInHelperWithHome(home, pid, request[@"kind"], request[@"origin"], request[@"path"], request[@"options"]);
    // Dia kills this process once it has the answer, so the copy has to quit before then.
    sendWithEventsTimed(@"Browser.close", nil, nil, nil, 1500, nil);
    BOOL exited = NO;
    for (int i = 0; i < 80 && !exited; i++) {
        pthread_mutex_lock(&gHelperLock);
        pid_t w = waitpid(pid, NULL, WNOHANG);
        exited = w == pid || (w < 0 && errno == ECHILD);
        if (exited) {
            gHelper.phase = HelperGone;
            gHelper.pid = 0;
        }
        pthread_mutex_unlock(&gHelperLock);
        if (!exited) usleep(25000);
    }
    if (!exited) killHelper(pid);
    closeHelperStreams();
    close(lock);
    DPForgetApp([home stringByAppendingPathComponent:@"pristine/Dia.app"]);
    writeMessage(result);
    return 0;
}
