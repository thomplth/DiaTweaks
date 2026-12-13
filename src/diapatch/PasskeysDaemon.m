#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#import <fcntl.h>
#import <libproc.h>
#import <poll.h>
#import <pthread.h>
#import <signal.h>
#import <sys/event.h>
#import <sys/file.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <sys/un.h>
#import <sys/wait.h>
#import <unistd.h>
#import "Disclaim.h"
#import "LaunchServices.h"
#import "Passkeys.h"
#import "PasskeysParts.h"
#import "PasswordsParts.h"

static const uint32_t kMaxDaemonMessage = 1024 * 1024;
static const int kChromeIdleSeconds = 90;
static const int kDiaIdleSeconds = 120;
static const NSTimeInterval kTLSCacheTTLSeconds = 60.0;
static const NSTimeInterval kWarmThrottleSeconds = 15.0;

#ifdef DP_PASSKEYS_TEST_HOOKS
typedef BOOL (*DPPasskeyVerifyPeerFn)(pid_t peerPid, audit_token_t token, NSString *app);
typedef BOOL (*DPPasskeyVerifyParentFn)(pid_t parentPid, NSString *app);
typedef NSDictionary *(*DPPasskeyHandleRequestFn)(NSDictionary *request, int clientFd);
static DPPasskeyVerifyPeerFn gTestPKVerifyPeer;
static DPPasskeyVerifyParentFn gTestPKVerifyParent;
static DPPasskeyHandleRequestFn gTestPKHandleRequest;
static int gTestPKIdleSeconds = 0;
static NSString *gTestPKDaemonExecutable;
#endif

static int gPKSignalPipe[2] = { -1, -1 };

static void handlePKStopSignal(int sig) {
    (void)sig;
    if (gPKSignalPipe[1] >= 0) {
        char byte = 1;
        ssize_t ignored = write(gPKSignalPipe[1], &byte, 1);
        (void)ignored;
    }
}

static NSString *passkeyDaemonDir(NSString *home) {
    return [home stringByAppendingPathComponent:@"passkey-daemon"];
}

static BOOL ensurePasskeyDaemonDir(NSString *home) {
    NSString *dir = passkeyDaemonDir(home);
    if (![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:nil])
        return NO;
    chmod(dir.fileSystemRepresentation, 0700);
    return YES;
}

static NSString *passkeyDaemonSocketPath(NSString *home) {
    NSString *direct = [passkeyDaemonDir(home) stringByAppendingPathComponent:@"relay.sock"];
    if (strlen(direct.fileSystemRepresentation) < sizeof((struct sockaddr_un *)NULL)->sun_path) return direct;
    char temporary[PATH_MAX];
    struct stat info;
    BOOL mine = confstr(_CS_DARWIN_USER_TEMP_DIR, temporary, sizeof temporary)
        && stat(temporary, &info) == 0 && info.st_uid == getuid() && !(info.st_mode & 077);
    if (!mine) return nil;
    NSData *homeData = [home dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(homeData.bytes, (CC_LONG)homeData.length, digest);
    NSMutableString *tag = [NSMutableString stringWithCapacity:16];
    for (int i = 0; i < 8; i++) [tag appendFormat:@"%02x", digest[i]];
    NSString *fallback = [@(temporary) stringByAppendingPathComponent:[NSString stringWithFormat:@"dp-pk-%@.sock", tag]];
    return strlen(fallback.fileSystemRepresentation) < sizeof((struct sockaddr_un *)NULL)->sun_path ? fallback : nil;
}

static NSString *passkeyDaemonPidPath(NSString *home) {
    return [passkeyDaemonDir(home) stringByAppendingPathComponent:@"daemon.pid"];
}

static void setPKNonBlockingCloexec(int fd) {
    if (fd < 0) return;
    int flags = fcntl(fd, F_GETFL);
    if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    fcntl(fd, F_SETFD, FD_CLOEXEC);
}

static int lockPKFile(NSString *path, BOOL nonBlocking) {
    int fd = open(path.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) return -1;
    int op = LOCK_EX | (nonBlocking ? LOCK_NB : 0);
    while (flock(fd, op) != 0) {
        if (errno == EINTR) continue;
        close(fd);
        return -1;
    }
    return fd;
}

static BOOL pkDaemonAlive(NSString *home, pid_t pid) {
    if (pid <= 1) return NO;
    struct proc_bsdinfo info;
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof info) != sizeof info) return NO;
    if (info.pbi_uid != getuid()) return NO;
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid, path, sizeof path) <= 0) return NO;
    NSString *exe = @(path);
#ifdef DP_PASSKEYS_TEST_HOOKS
    if (gTestPKDaemonExecutable) return [exe isEqualToString:gTestPKDaemonExecutable] || [exe.lastPathComponent isEqualToString:gTestPKDaemonExecutable.lastPathComponent];
#endif
    NSString *expected = [[home stringByAppendingPathComponent:@"bin/diapatch"] stringByResolvingSymlinksInPath];
    NSString *selfExe = [NSBundle.mainBundle.executablePath stringByResolvingSymlinksInPath];
    NSString *resolved = [exe stringByResolvingSymlinksInPath];
    return [resolved isEqualToString:expected] || (selfExe.length && [resolved isEqualToString:selfExe]);
}

void DPStopPasskeyDaemon(NSString *home) {
    if (!home.length) return;
    NSString *pidPath = passkeyDaemonPidPath(home);
    NSString *raw = [NSString stringWithContentsOfFile:pidPath encoding:NSUTF8StringEncoding error:nil];
    pid_t pid = raw ? (pid_t)raw.intValue : 0;
    BOOL stopped = NO;
    if (pid > 1 && pkDaemonAlive(home, pid)) {
        kill(pid, SIGTERM);
        for (int i = 0; i < 40; i++) {
            if (kill(pid, 0) != 0 && errno == ESRCH) {
                stopped = YES;
                break;
            }
            usleep(50000);
        }
        if (!stopped && kill(pid, 0) == 0) {
            kill(pid, SIGKILL);
            stopped = YES;
        }
    }
    int probeLock = lockPKFile([passkeyDaemonDir(home) stringByAppendingPathComponent:@"daemon.lock"], YES);
    if (stopped || probeLock >= 0) {
        unlink(pidPath.fileSystemRepresentation);
        NSString *sock = passkeyDaemonSocketPath(home);
        if (sock) unlink(sock.fileSystemRepresentation);
    }
    if (probeLock >= 0) close(probeLock);
}

static BOOL verifyPKClientPeer(int clientFd, NSString *app, pid_t *outDiaPid) {
    audit_token_t token;
    pid_t peerPid = 0;
    socklen_t tokenLen = sizeof token, pidLen = sizeof peerPid;
    if (getsockopt(clientFd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &tokenLen) != 0
        || getsockopt(clientFd, SOL_LOCAL, LOCAL_PEERPID, &peerPid, &pidLen) != 0
        || peerPid <= 0)
        return NO;
    pid_t parent = DPParentOf(peerPid);
    if (outDiaPid) *outDiaPid = parent;
#ifdef DP_PASSKEYS_TEST_HOOKS
    if (gTestPKVerifyPeer) return gTestPKVerifyPeer(peerPid, token, app);
#endif
    return DPRunsThisDiapatch(token) && DPRunsPatchedDia(parent, app);
}

static BOOL verifyPKCallerIsPatchedDia(NSString *app) {
#ifdef DP_PASSKEYS_TEST_HOOKS
    if (gTestPKVerifyParent) return gTestPKVerifyParent(getppid(), app);
#endif
    return DPRunsPatchedDia(getppid(), app);
}

static int connectToPKDaemon(NSString *socketPath) {
    if (!socketPath) return -1;
    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    if (strlcpy(addr.sun_path, socketPath.fileSystemRepresentation, sizeof addr.sun_path) >= sizeof addr.sun_path) return -1;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    if (connect(fd, (struct sockaddr *)&addr, sizeof addr) == 0) return fd;
    close(fd);
    return -1;
}

static BOOL writeAllPK(int fd, const void *bytes, size_t len) {
    const uint8_t *p = bytes;
    for (size_t sent = 0; sent < len;) {
        ssize_t n = write(fd, p + sent, len - sent);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return NO;
        sent += (size_t)n;
    }
    return YES;
}

static BOOL readAllPK(int fd, void *bytes, size_t len) {
    uint8_t *p = bytes;
    for (size_t got = 0; got < len;) {
        ssize_t n = read(fd, p + got, len - got);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return NO;
        got += (size_t)n;
    }
    return YES;
}

static BOOL writePKFramedJSON(int fd, NSDictionary *dict) {
    if (!dict) return NO;
    NSData *body = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
    if (!body.length || body.length > kMaxDaemonMessage) return NO;
    uint32_t len = (uint32_t)body.length;
    return writeAllPK(fd, &len, sizeof len) && writeAllPK(fd, body.bytes, body.length);
}

static NSDictionary *readPKFramedJSON(int fd) {
    uint32_t len = 0;
    if (!readAllPK(fd, &len, sizeof len) || !len || len > kMaxDaemonMessage) return nil;
    NSMutableData *body = [NSMutableData dataWithLength:len];
    if (!body || !readAllPK(fd, body.mutableBytes, len)) return nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
    return [parsed isKindOfClass:NSDictionary.class] ? parsed : nil;
}

static int ensurePKDaemonAndConnect(NSString *home, NSString *app) {
    if (!ensurePasskeyDaemonDir(home)) return -1;
    NSString *sock = passkeyDaemonSocketPath(home);
    if (!sock) return -1;
    int fd = connectToPKDaemon(sock);
    if (fd >= 0) return fd;

    int spawnLock = lockPKFile([passkeyDaemonDir(home) stringByAppendingPathComponent:@"spawn.lock"], NO);
    if (spawnLock < 0) return -1;
    fd = connectToPKDaemon(sock);
    if (fd >= 0) {
        close(spawnLock);
        return fd;
    }

    NSString *exe = nil;
#ifdef DP_PASSKEYS_TEST_HOOKS
    exe = gTestPKDaemonExecutable;
#endif
    if (!exe) exe = NSBundle.mainBundle.executablePath;
    if (!exe.length) {
        close(spawnLock);
        return -1;
    }

    const char *argv[] = { exe.fileSystemRepresentation, "passkey-daemon", NULL };
    NSMutableArray<NSString *> *overrides = [@[
        [@"DIAPATCH_HOME=" stringByAppendingString:home],
        [@"DIAPATCH_APP=" stringByAppendingString:app ?: @""],
    ] mutableCopy];
    const char *backend = getenv("DIAPATCH_PASSKEY_BACKEND");
    if (backend && *backend) [overrides addObject:[NSString stringWithFormat:@"DIAPATCH_PASSKEY_BACKEND=%s", backend]];
    const char *idle = getenv("DIAPATCH_PASSKEY_IDLE_SECONDS");
    if (idle && *idle) [overrides addObject:[NSString stringWithFormat:@"DIAPATCH_PASSKEY_IDLE_SECONDS=%s", idle]];

    posix_spawn_file_actions_t files;
    posix_spawn_file_actions_init(&files);
    for (int i = 0; i < 3; i++) posix_spawn_file_actions_addopen(&files, i, "/dev/null", i ? O_WRONLY : O_RDONLY, 0);
    pid_t daemonPid = DPSpawnDisclaimed(argv, overrides, &files);
    posix_spawn_file_actions_destroy(&files);
    if (daemonPid <= 0) {
        DPPasskeyLog(home, @"couldn't spawn passkey daemon");
        close(spawnLock);
        return -1;
    }

    for (int tries = 0; tries < 100 && fd < 0; tries++) {
        fd = connectToPKDaemon(sock);
        if (fd >= 0) break;
        if (waitpid(daemonPid, NULL, WNOHANG) == daemonPid) break;
        usleep(30000);
    }
    close(spawnLock);
    return fd;
}

static NSDictionary *waitForDaemonReplyOrStdinEOF(int sock, int timeoutMs, BOOL *outStdinEOF) {
    if (outStdinEOF) *outStdinEOF = NO;
    NSTimeInterval deadline = timeoutMs > 0 ? NSDate.timeIntervalSinceReferenceDate + (double)timeoutMs / 1000.0 : 0;
    for (;;) {
        int waitMs = -1;
        if (timeoutMs > 0) {
            double rem = (deadline - NSDate.timeIntervalSinceReferenceDate) * 1000.0;
            if (rem <= 0) return nil;
            waitMs = (int)rem + 1;
        }
        struct pollfd fds[2] = {
            { .fd = sock, .events = POLLIN },
            { .fd = STDIN_FILENO, .events = POLLIN },
        };
        int ready = poll(fds, 2, waitMs);
        if (ready < 0) {
            if (errno == EINTR) continue;
            return nil;
        }
        if (ready == 0) return nil;
        if (fds[0].revents & (POLLIN | POLLHUP | POLLERR)) return readPKFramedJSON(sock);
        if (fds[1].revents & (POLLIN | POLLHUP | POLLERR)) {
            char byte;
            ssize_t n = read(STDIN_FILENO, &byte, 1);
            if (n <= 0 && errno != EINTR) {
                if (outStdinEOF) *outStdinEOF = YES;
                return nil;
            }
        }
    }
}

int DPRunPasskeyHostForApp(NSString *home, NSString *app) {
    const char *cold = getenv("DIAPATCH_PASSKEY_COLD");
    if (cold && !strcmp(cold, "1")) return DPRunPasskeyHost(home);
    if (!verifyPKCallerIsPatchedDia(app)) return DPRunPasskeyHost(home);

    NSDictionary *request = DPReadPasskeyNativeMessage(stdin);
    BOOL isWarm = DPValidPasskeyWarmRequest(request);
    if (!isWarm && !DPValidPasskeyRequest(request)) return 1;

    int sock = ensurePKDaemonAndConnect(home, app);
    if (sock < 0) {
        if (isWarm) {
            DPWritePasskeyNativeMessage(@{ @"warm" : @NO });
            return 0;
        }
        return DPRunPasskeyHostWithRequest(home, request);
    }

    if (isWarm) setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &(struct timeval){ .tv_sec = 2 }, sizeof(struct timeval));
    if (!writePKFramedJSON(sock, request)) {
        close(sock);
        if (isWarm) {
            DPWritePasskeyNativeMessage(@{ @"warm" : @NO });
            return 0;
        }
        return DPRunPasskeyHostWithRequest(home, request);
    }

    BOOL stdinEOF = NO;
    NSDictionary *reply = waitForDaemonReplyOrStdinEOF(sock, isWarm ? 3000 : -1, &stdinEOF);
    close(sock);
    if (!reply) {
        if (isWarm) {
            DPWritePasskeyNativeMessage(@{ @"warm" : @NO });
            return 0;
        }
        if (stdinEOF) {
            DPWritePasskeyNativeMessage(DPPasskeyFailure(@"The passkey request was cancelled."));
            return 0;
        }
        // Daemon dropped or rejected connection while stdin is still alive: fall back to cold one-shot.
        return DPRunPasskeyHostWithRequest(home, request);
    }
    DPWritePasskeyNativeMessage(reply);
    return 0;
}

#pragma mark - Warm Passkey Daemon

@interface DPWarmPasskeyState : NSObject
@property (nonatomic) DPPasskeyBackend backend;
@property (nonatomic, copy) NSString *appPath;
@property (nonatomic) pid_t pid;
@property (nonatomic) FILE *from;
@property (nonatomic) FILE *to;
@property (nonatomic, copy) NSString *diaTargetId;
@property (nonatomic, strong) NSNumber *diaWindowId;
@property (nonatomic, copy) NSString *diaSessionId;
@property (nonatomic) NSTimeInterval lastActive;
@property (nonatomic) NSTimeInterval lastWarmAt;
@property (nonatomic) pid_t diaPid;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *tlsVerifiedAt;
@end

@implementation DPWarmPasskeyState
- (instancetype)init {
    self = [super init];
    _tlsVerifiedAt = [NSMutableDictionary dictionary];
    return self;
}

- (BOOL)alive {
    if (_pid <= 0 || !_from || !_to) return NO;
    if (waitpid(_pid, NULL, WNOHANG) == _pid) {
        _pid = 0;
        return NO;
    }
    return kill(_pid, 0) == 0;
}

- (BOOL)hasRecentTLSForOrigin:(NSString *)origin {
    if (!origin.length) return NO;
    NSNumber *ts = _tlsVerifiedAt[origin];
    if (!ts) return NO;
    if (NSDate.timeIntervalSinceReferenceDate - ts.doubleValue <= kTLSCacheTTLSeconds) return YES;
    [_tlsVerifiedAt removeObjectForKey:origin];
    return NO;
}

- (void)recordVerifiedTLSForOrigin:(NSString *)origin {
    if (!origin.length) return;
    if (_tlsVerifiedAt.count > 64) [_tlsVerifiedAt removeAllObjects];
    _tlsVerifiedAt[origin] = @(NSDate.timeIntervalSinceReferenceDate);
}

- (void)closeBrowser:(NSString *)home {
    BOOL wasDia = (_backend == DPPasskeyBackendDia);
    if (_pid > 0) {
        if (_to) DPPasskeyCDPWrite(@"Browser.close", nil, nil);
        BOOL exited = NO;
        for (int i = 0; i < 20 && !exited; i++) {
            pid_t w = waitpid(_pid, NULL, WNOHANG);
            exited = (w == _pid || (w < 0 && errno == ECHILD));
            if (!exited) usleep(50000);
        }
        if (!exited) {
            kill(_pid, SIGKILL);
            while (waitpid(_pid, NULL, 0) < 0 && errno == EINTR) {}
        }
    }
    if (wasDia && home.length)
        DPForgetApp([home stringByAppendingPathComponent:@"pristine/Dia.app"]);
    if (_from) fclose(_from);
    if (_to) fclose(_to);
    _from = _to = NULL;
    _pid = 0;
    _diaTargetId = nil;
    _diaWindowId = nil;
    _diaSessionId = nil;
    DPSetActivePasskeyHelper(0, NULL, NULL);
}
@end

static BOOL targetExistsInReply(NSDictionary *reply, NSString *targetId) {
    if (!targetId.length) return NO;
    NSArray *infos = [reply[@"result"] isKindOfClass:NSDictionary.class] ? reply[@"result"][@"targetInfos"] : nil;
    if (![infos isKindOfClass:NSArray.class]) return NO;
    for (NSDictionary *t in infos) {
        if ([t isKindOfClass:NSDictionary.class] && [t[@"targetId"] isEqual:targetId]) return YES;
    }
    return NO;
}

static BOOL ensureWarmBrowser(NSString *home, DPWarmPasskeyState *state, BOOL warmOnly, BOOL *outReused) {
    if (outReused) *outReused = NO;
    if (state.alive) {
        DPSetActivePasskeyHelper(state.pid, state.from, state.to);
        NSDictionary *targets = DPPasskeyCDPSendTimed(@"Target.getTargets", nil, nil, 1500);
        if (targets && (state.backend == DPPasskeyBackendChrome || targetExistsInReply(targets, state.diaTargetId))) {
            if (outReused) *outReused = YES;
            return YES;
        }
    }
    // Always tear down stale pipes/state even when _pid was already reaped.
    if (state.from || state.to || state.pid > 0 || state.diaTargetId) [state closeBrowser:home];

    NSString *appPath = nil;
    DPPasskeyBackend backend = DPSelectPasskeyBackend(home, &appPath);
    if (backend == DPPasskeyBackendNone) return NO;
    // Never pre-warm pristine Dia (it opens a visible window and may show a sign-in dialog).
    if (warmOnly && backend != DPPasskeyBackendChrome) return NO;

    int toHelper[2] = { -1, -1 }, fromHelper[2] = { -1, -1 };
    pid_t pid = 0;
    if (pipe(toHelper) != 0 || pipe(fromHelper) != 0
        || !(pid = DPLaunchPasskeyBrowser(home, backend, appPath, backend == DPPasskeyBackendChrome, toHelper, fromHelper))) {
        for (int i = 0; i < 2; i++) {
            if (toHelper[i] >= 0) close(toHelper[i]);
            if (fromHelper[i] >= 0) close(fromHelper[i]);
        }
        return NO;
    }
    close(toHelper[0]);
    close(fromHelper[1]);
    FILE *from = fdopen(fromHelper[0], "r");
    FILE *to = fdopen(toHelper[1], "w");
    if (!from || !to) {
        if (from) fclose(from); else close(fromHelper[0]);
        if (to) fclose(to); else close(toHelper[1]);
        kill(pid, SIGKILL);
        while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
        return NO;
    }

    state.backend = backend;
    state.appPath = appPath;
    state.pid = pid;
    state.from = from;
    state.to = to;
    DPSetActivePasskeyHelper(pid, from, to);

    if (backend == DPPasskeyBackendChrome) {
        if (!DPPasskeyWaitForCDP(15000)) {
            [state closeBrowser:home];
            return NO;
        }
        return YES;
    }

    NSString *targetId = nil;
    NSNumber *windowId = nil;
    BOOL signedOut = NO;
    BOOL ready = DPPasskeyWaitForStartupTab(pid, 60, &targetId, &windowId, &signedOut);
    if (!ready && signedOut) {
        DPPasskeyTellDia(@"signIn", pid);
        ready = DPPasskeyWaitForStartupTab(pid, 600, &targetId, &windowId, &signedOut);
    }
    if (!ready || !targetId || !windowId) {
        [state closeBrowser:home];
        return NO;
    }
    NSDictionary *attached = DPPasskeyCDPSendTimed(@"Target.attachToTarget", @{ @"targetId" : targetId, @"flatten" : @YES }, nil, 5000);
    NSString *session = [attached[@"result"] isKindOfClass:NSDictionary.class] ? attached[@"result"][@"sessionId"] : nil;
    if (![session isKindOfClass:NSString.class]) {
        [state closeBrowser:home];
        return NO;
    }
    state.diaTargetId = targetId;
    state.diaWindowId = windowId;
    state.diaSessionId = session;
    return YES;
}

static BOOL clientDisconnected(int clientFd) {
    if (clientFd < 0) return NO;
    struct pollfd pfd = { .fd = clientFd, .events = POLLIN };
    if (poll(&pfd, 1, 0) <= 0) return NO;
    if (pfd.revents & (POLLHUP | POLLERR)) return YES;
    if (pfd.revents & POLLIN) {
        char byte;
        ssize_t n = recv(clientFd, &byte, 1, MSG_PEEK | MSG_DONTWAIT);
        if (n == 0) return YES;
    }
    return NO;
}

static NSDictionary *handleDaemonRequest(NSString *home, DPWarmPasskeyState *state, NSDictionary *request, int clientFd) {
#ifdef DP_PASSKEYS_TEST_HOOKS
    if (gTestPKHandleRequest) return gTestPKHandleRequest(request, clientFd);
#endif
    NSDate *t0 = NSDate.date;
    BOOL isWarm = DPValidPasskeyWarmRequest(request);
    if (isWarm) {
        NSString *origin = request[@"origin"];
        NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
        if (state.alive && state.backend == DPPasskeyBackendChrome && now - state.lastWarmAt < kWarmThrottleSeconds) {
            state.lastActive = now;
            if (![state hasRecentTLSForOrigin:origin]) {
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                    if (DPVerifyOriginTLS(origin) == DPTLSStatusVerified) {
                        @synchronized(state) { [state recordVerifiedTLSForOrigin:origin]; }
                    }
                });
            }
            return @{ @"warm" : @YES, @"reused" : @YES };
        }
        state.lastWarmAt = now;

        // Pre-verify TLS for this login page's origin in parallel with Chrome warm boot.
        __block DPTLSStatus warmTLS = DPTLSStatusTransportError;
        dispatch_group_t tlsGroup = dispatch_group_create();
        BOOL needTLS = ![state hasRecentTLSForOrigin:origin];
        if (needTLS) {
            dispatch_group_async(tlsGroup, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                warmTLS = DPVerifyOriginTLS(origin);
            });
        }
        BOOL reused = NO;
        BOOL ok = ensureWarmBrowser(home, state, YES, &reused);
        if (needTLS) {
            if (dispatch_group_wait(tlsGroup, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0 && warmTLS == DPTLSStatusVerified) {
                @synchronized(state) { [state recordVerifiedTLSForOrigin:origin]; }
            }
        }
        if (ok) state.lastActive = NSDate.timeIntervalSinceReferenceDate;
        DPPasskeyLog(home, [NSString stringWithFormat:@"backend=%s mode=warm ok=%d reused=%d total=%.0fms",
                                                      state.backend == DPPasskeyBackendChrome ? "chrome" : "dia",
                                                      ok, reused, -t0.timeIntervalSinceNow * 1000.0]);
        return @{ @"warm" : @(ok), @"reused" : @(reused) };
    }

    if (!DPValidPasskeyRequest(request)) return DPPasskeyFailure(@"Invalid passkey request.");
    NSString *kind = request[@"kind"];
    NSString *origin = request[@"origin"];
    NSString *path = [request[@"path"] isKindOfClass:NSString.class] ? request[@"path"] : nil;
    NSDictionary *options = request[@"options"];

    // Use 60s in-memory TLS cache if pre-warmed; otherwise verify TLS in parallel with helper wake/launch.
    BOOL cachedTLS = NO;
    @synchronized(state) { cachedTLS = [state hasRecentTLSForOrigin:origin]; }
    __block DPTLSStatus tlsStatus = cachedTLS ? DPTLSStatusVerified : DPTLSStatusTransportError;
    dispatch_group_t tlsGroup = dispatch_group_create();
    if (!cachedTLS) {
        dispatch_group_async(tlsGroup, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            tlsStatus = DPVerifyOriginTLS(origin);
        });
    }

    BOOL reused = NO;
    if (!ensureWarmBrowser(home, state, NO, &reused)) {
        if (!cachedTLS) dispatch_group_wait(tlsGroup, dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC));
        return DPPasskeyFailure(@"Couldn't start the passkey helper.");
    }
    NSTimeInterval bootMs = -t0.timeIntervalSinceNow * 1000.0;

    NSString *targetId = nil;
    NSNumber *windowId = nil;
    NSString *session = nil;
    NSDictionary *bounds = DPPasskeySheetBounds();
    if (state.backend == DPPasskeyBackendChrome) {
        NSDictionary *created = DPPasskeyCDPSendTimed(@"Target.createTarget", @{
            @"url" : @"about:blank",
            @"newWindow" : @YES,
            @"width" : bounds[@"width"],
            @"height" : bounds[@"height"],
            @"left" : bounds[@"left"],
            @"top" : bounds[@"top"],
        }, nil, 5000);
        targetId = [created[@"result"] isKindOfClass:NSDictionary.class] ? created[@"result"][@"targetId"] : nil;
        if (![targetId isKindOfClass:NSString.class]) {
            [state closeBrowser:home];
            if (!cachedTLS) dispatch_group_wait(tlsGroup, dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC));
            return DPPasskeyFailure(@"Couldn't open a passkey window.");
        }
        NSDictionary *win = DPPasskeyCDPSendTimed(@"Browser.getWindowForTarget", @{ @"targetId" : targetId }, nil, 3000);
        windowId = [win[@"result"] isKindOfClass:NSDictionary.class] ? win[@"result"][@"windowId"] : nil;
        if (windowId) DPPasskeyCDPSendTimed(@"Browser.setWindowBounds", @{ @"windowId" : windowId, @"bounds" : bounds }, nil, 3000);
        NSDictionary *attached = DPPasskeyCDPSendTimed(@"Target.attachToTarget", @{ @"targetId" : targetId, @"flatten" : @YES }, nil, 3000);
        session = [attached[@"result"] isKindOfClass:NSDictionary.class] ? attached[@"result"][@"sessionId"] : nil;
    } else {
        targetId = state.diaTargetId;
        windowId = state.diaWindowId;
        session = state.diaSessionId;
        if (windowId) {
            DPPasskeyCDPSendTimed(@"Browser.setWindowBounds", @{ @"windowId" : windowId, @"bounds" : @{ @"windowState" : @"normal" } }, nil, 3000);
            DPPasskeyCDPSendTimed(@"Browser.setWindowBounds", @{ @"windowId" : windowId, @"bounds" : bounds }, nil, 3000);
        }
    }

    void (^teardown)(BOOL hardReset) = ^(BOOL hardReset) {
        if (hardReset) {
            [state closeBrowser:home];
        } else if (state.backend == DPPasskeyBackendChrome) {
            if (targetId && !DPPasskeyCDPSendTimed(@"Target.closeTarget", @{ @"targetId" : targetId }, nil, 1500))
                [state closeBrowser:home];
        } else if (state.alive) {
            BOOL okNav = session && DPPasskeyCDPSendTimed(@"Page.navigate", @{ @"url" : @"about:blank" }, session, 1500) != nil;
            BOOL okMin = !windowId || DPPasskeyCDPSendTimed(@"Browser.setWindowBounds", @{ @"windowId" : windowId, @"bounds" : @{ @"windowState" : @"minimized" } }, nil, 1500) != nil;
            if (!okNav || !okMin) [state closeBrowser:home];
        }
        state.lastActive = NSDate.timeIntervalSinceReferenceDate;
    };

    if (![session isKindOfClass:NSString.class]) {
        teardown(YES);
        if (!cachedTLS) dispatch_group_wait(tlsGroup, dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC));
        return DPPasskeyFailure(@"Couldn't connect to the passkey helper.");
    }

    if (!cachedTLS) {
        dispatch_group_wait(tlsGroup, dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC));
        if (tlsStatus == DPTLSStatusVerified) {
            @synchronized(state) { [state recordVerifiedTLSForOrigin:origin]; }
        }
    }
    if (clientDisconnected(clientFd)) {
        teardown(NO);
        return DPPasskeyFailure(@"The passkey request was cancelled.");
    }

    NSDate *tOpen = NSDate.date;
    BOOL opened = NO;
    if (tlsStatus == DPTLSStatusCertError) {
        teardown(NO);
        return DPPasskeyFailure(@"The site's TLS certificate isn't trusted.");
    } else if (tlsStatus == DPTLSStatusVerified) {
        opened = DPPasskeyOpenOriginSynthetic(session, origin);
    } else {
        opened = DPPasskeyOpenOriginFallback(session, origin, path);
    }
    if (!opened) {
        teardown(state.backend == DPPasskeyBackendDia);
        return DPPasskeyFailure(@"Couldn't open the site in the passkey helper.");
    }
    if (clientDisconnected(clientFd)) {
        teardown(NO);
        return DPPasskeyFailure(@"The passkey request was cancelled.");
    }
    NSTimeInterval openMs = -tOpen.timeIntervalSinceNow * 1000.0;

    NSDate *tFocus = NSDate.date;
    DPPasskeyTellDia(@"show", state.pid);
    for (int tries = 0; tries < 80; tries++, usleep(25000)) {
        if (clientDisconnected(clientFd)) {
            teardown(NO);
            return DPPasskeyFailure(@"The passkey request was cancelled.");
        }
        if ([DPPasskeyCDPEvaluate(session, @"document.hasFocus()") boolValue]) break;
    }
    NSTimeInterval focusMs = -tFocus.timeIntervalSinceNow * 1000.0;
    DPPasskeyLog(home, [NSString stringWithFormat:@"backend=%s mode=%s tls=%s boot=%.0fms open=%.0fms focus=%.0fms ready=%.0fms",
                                                  state.backend == DPPasskeyBackendChrome ? "chrome" : "dia",
                                                  reused ? "warm" : "cold-daemon",
                                                  cachedTLS ? "cached" : "live",
                                                  bootMs, openMs, focusMs, -t0.timeIntervalSinceNow * 1000.0]);

    BOOL cancelled = NO, targetClosed = NO;
    NSDictionary *result = DPPasskeyExecuteWebAuthnWithCancel(session, targetId, kind, origin, options, clientFd, &cancelled, &targetClosed);
    teardown(targetClosed && state.backend == DPPasskeyBackendDia);
    if (!cancelled) DPPasskeyTellDia(@"focusBack", state.pid);
    return result;
}

static int listenPKDaemonSocket(NSString *path) {
    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    if (strlcpy(addr.sun_path, path.fileSystemRepresentation, sizeof addr.sun_path) >= sizeof addr.sun_path) return -1;
    unlink(addr.sun_path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    setPKNonBlockingCloexec(fd);
    if (bind(fd, (struct sockaddr *)&addr, sizeof addr) != 0 || listen(fd, 16) != 0) {
        close(fd);
        return -1;
    }
    chmod(addr.sun_path, 0600);
    return fd;
}

static int daemonIdleSeconds(DPPasskeyBackend backend) {
#ifdef DP_PASSKEYS_TEST_HOOKS
    if (gTestPKIdleSeconds > 0) return gTestPKIdleSeconds;
#endif
    const char *envIdle = getenv("DIAPATCH_PASSKEY_IDLE_SECONDS");
    if (envIdle && atoi(envIdle) > 0) return atoi(envIdle);
    return backend == DPPasskeyBackendDia ? kDiaIdleSeconds : kChromeIdleSeconds;
}

int DPRunPasskeyDaemon(NSString *home, NSString *app) {
#ifndef DP_PASSKEYS_TEST_HOOKS
    setsid();
    unsetenv("LaunchInstanceID");
    unsetenv("XPC_SERVICE_NAME");
    unsetenv("__CFBundleIdentifier");
    unsetenv("MACH_PORT_RENDEZVOUS_PEER_VALDATION");
#endif
    if (!ensurePasskeyDaemonDir(home)) return 1;
    int daemonLock = lockPKFile([passkeyDaemonDir(home) stringByAppendingPathComponent:@"daemon.lock"], YES);
    if (daemonLock < 0) return 0;

    NSString *sockPath = passkeyDaemonSocketPath(home);
    if (!sockPath) {
        close(daemonLock);
        return 1;
    }
    int listener = listenPKDaemonSocket(sockPath);
    if (listener < 0) {
        close(daemonLock);
        return 1;
    }

    NSString *pidPath = passkeyDaemonPidPath(home);
    [[NSString stringWithFormat:@"%d\n", getpid()] writeToFile:pidPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    chmod(pidPath.fileSystemRepresentation, 0600);

    if (pipe(gPKSignalPipe) == 0) {
        setPKNonBlockingCloexec(gPKSignalPipe[0]);
        setPKNonBlockingCloexec(gPKSignalPipe[1]);
        signal(SIGPIPE, SIG_IGN);
        signal(SIGTERM, handlePKStopSignal);
        signal(SIGINT, handlePKStopSignal);
        signal(SIGHUP, handlePKStopSignal);
    }

    int kq = kqueue();
    if (kq >= 0) fcntl(kq, F_SETFD, FD_CLOEXEC);

    DPWarmPasskeyState *state = [DPWarmPasskeyState new];
    state.lastActive = NSDate.timeIntervalSinceReferenceDate;
    BOOL stopping = NO;

    while (!stopping) {
        @autoreleasepool {
            // If patched Dia exited, shut down immediately so no warm helper lingers.
            if (state.diaPid > 1 && kill(state.diaPid, 0) != 0 && errno == ESRCH) break;
            int idleLimit = daemonIdleSeconds(state.backend);
            if (NSDate.timeIntervalSinceReferenceDate - state.lastActive >= idleLimit) break;

            struct pollfd pfds[3] = {
                { .fd = listener, .events = POLLIN },
                { .fd = gPKSignalPipe[0], .events = gPKSignalPipe[0] >= 0 ? POLLIN : 0 },
                { .fd = kq, .events = kq >= 0 ? POLLIN : 0 },
            };
            int ready = poll(pfds, 3, 1000);
            if (ready < 0) {
                if (errno == EINTR) continue;
                break;
            }
            if (gPKSignalPipe[0] >= 0 && (pfds[1].revents & POLLIN)) {
                stopping = YES;
                break;
            }
            if (kq >= 0 && (pfds[2].revents & POLLIN)) {
                struct kevent ev;
                struct timespec zero = { 0, 0 };
                if (kevent(kq, NULL, 0, &ev, 1, &zero) > 0 && ev.filter == EVFILT_PROC) {
                    stopping = YES;
                    break;
                }
            }
            if (pfds[0].revents & POLLIN) {
                int clientFd = accept(listener, NULL, NULL);
                if (clientFd >= 0) {
                    int cflags = fcntl(clientFd, F_GETFL);
                    if (cflags >= 0) fcntl(clientFd, F_SETFL, cflags & ~O_NONBLOCK);
                    fcntl(clientFd, F_SETFD, FD_CLOEXEC);
                    setsockopt(clientFd, SOL_SOCKET, SO_RCVTIMEO, &(struct timeval){ .tv_sec = 5 }, sizeof(struct timeval));
                    setsockopt(clientFd, SOL_SOCKET, SO_SNDTIMEO, &(struct timeval){ .tv_sec = 5 }, sizeof(struct timeval));
                    pid_t diaPid = 0;
                    if (!verifyPKClientPeer(clientFd, app, &diaPid)) {
                        close(clientFd);
                    } else {
                        if (diaPid > 1 && diaPid != state.diaPid) {
                            if (kq >= 0 && state.diaPid > 1) {
                                struct kevent del;
                                EV_SET(&del, state.diaPid, EVFILT_PROC, EV_DELETE, 0, 0, NULL);
                                kevent(kq, &del, 1, NULL, 0, NULL);
                            }
                            state.diaPid = diaPid;
                            if (kq >= 0) {
                                struct kevent change;
                                EV_SET(&change, diaPid, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
                                kevent(kq, &change, 1, NULL, 0, NULL);
                            }
                        }
                        NSDictionary *req = readPKFramedJSON(clientFd);
                        if (req) {
                            NSDictionary *reply = handleDaemonRequest(home, state, req, clientFd);
                            if (reply) writePKFramedJSON(clientFd, reply);
                        }
                        close(clientFd);
                    }
                }
            }
        }
    }

    [state closeBrowser:home];
    if (kq >= 0) close(kq);
    close(listener);
    unlink(sockPath.fileSystemRepresentation);
    unlink(pidPath.fileSystemRepresentation);
    if (gPKSignalPipe[0] >= 0) {
        close(gPKSignalPipe[0]);
        close(gPKSignalPipe[1]);
        gPKSignalPipe[0] = gPKSignalPipe[1] = -1;
    }
    close(daemonLock);
    return 0;
}
