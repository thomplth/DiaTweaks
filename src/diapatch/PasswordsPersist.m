#import <CommonCrypto/CommonDigest.h>
#import <fcntl.h>
#import <libproc.h>
#import <poll.h>
#import <signal.h>
#import <string.h>
#import <sys/file.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <sys/un.h>
#import <sys/wait.h>
#import <unistd.h>
#import "Disclaim.h"
#import "PasswordsParts.h"
#import "PasswordsPersist.h"

static const uint32_t kMaxFrameBytes = 16 * 1024 * 1024;
static const NSUInteger kMaxBufferBytes = 32 * 1024 * 1024;
static const NSUInteger kMaxSlots = 16;
static const int kIdleShutdownSeconds = 30;
static const int kCmdHello = 14;
static const int kCmdPasswordsDisabled = 9;
static const int kCmdReloginNeeded = 10;
static const int kCmdDiaTweaksSave = 9001;
static const int kCmdDiaTweaksClear = 9002;
static const char *const kApplePrimaryOrigin = "chrome-extension://pejdijmoenmkgeppbflobdenhhabjlaj/";

#ifdef DP_PERSIST_TEST_HOOKS
typedef pid_t (*DPPersistStartHelperFn)(NSString *home, const int fds[3], const char *origin);
typedef BOOL (*DPPersistVerifyClientFn)(pid_t peerPid, audit_token_t token, NSString *app);
typedef BOOL (*DPPersistVerifyParentFn)(pid_t parentPid, NSString *app);
static DPPersistStartHelperFn gTestStartHelper;
static DPPersistVerifyClientFn gTestVerifyClient;
static DPPersistVerifyParentFn gTestVerifyParent;
static int gTestIdleShutdownSeconds = kIdleShutdownSeconds;
static NSString *gTestDaemonExecutable;
#endif

static int gSignalPipe[2] = { -1, -1 };

static void handleStopSignal(int sig) {
    (void)sig;
    if (gSignalPipe[1] >= 0) {
        char byte = 1;
        ssize_t ignored = write(gSignalPipe[1], &byte, 1);
        (void)ignored;
    }
}

static void logPersist(NSString *home, NSString *line) {
    FILE *log = fopen([home stringByAppendingPathComponent:@"diapatch.log"].fileSystemRepresentation, "a");
    if (!log) return;
    char stamp[20];
    time_t now = time(NULL);
    strftime(stamp, sizeof stamp, "%F %T", localtime(&now));
    fprintf(log, "%s passwords-persist[%d] %s\n", stamp, getpid(), line.UTF8String);
    fclose(log);
}

static NSString *persistDir(NSString *home) {
    return [home stringByAppendingPathComponent:@"passwords-persist"];
}

static BOOL ensurePersistDir(NSString *home) {
    NSString *dir = persistDir(home);
    if (![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:nil])
        return NO;
    chmod(dir.fileSystemRepresentation, 0700);
    return YES;
}

static NSString *persistSocketPath(NSString *home) {
    NSString *direct = [persistDir(home) stringByAppendingPathComponent:@"relay.sock"];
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
    NSString *fallback = [@(temporary) stringByAppendingPathComponent:[NSString stringWithFormat:@"dp-icp-%@.sock", tag]];
    return strlen(fallback.fileSystemRepresentation) < sizeof((struct sockaddr_un *)NULL)->sun_path ? fallback : nil;
}

static NSString *persistExtensionID(NSString *home) {
    NSString *path = [home stringByAppendingPathComponent:@"icloud-passwords-persist-extension.key"];
    NSString *saved = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSData *key = saved ? [[NSData alloc] initWithBase64EncodedString:saved options:0] : nil;
    if (!key.length) return nil;
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(key.bytes, (CC_LONG)key.length, digest);
    NSMutableString *extID = [NSMutableString stringWithCapacity:32];
    for (int i = 0; i < 16; i++) [extID appendFormat:@"%c%c", 'a' + (digest[i] >> 4), 'a' + (digest[i] & 0xf)];
    return extID;
}

BOOL DPIsPasswordsPersistOrigin(NSString *home, const char *origin) {
    if (!origin) return NO;
    NSString *extID = persistExtensionID(home);
    if (!extID) return NO;
    NSString *expected = [NSString stringWithFormat:@"chrome-extension://%@/", extID];
    return strcmp(origin, expected.UTF8String) == 0;
}

static void setNonBlockingCloexec(int fd) {
    if (fd < 0) return;
    int flags = fcntl(fd, F_GETFL);
    if (flags >= 0) fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    fcntl(fd, F_SETFD, FD_CLOEXEC);
}

static BOOL verifyClientPeer(int clientFd, NSString *app) {
    audit_token_t token;
    pid_t peerPid = 0;
    socklen_t tokenLen = sizeof token, pidLen = sizeof peerPid;
    if (getsockopt(clientFd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &tokenLen) != 0
        || getsockopt(clientFd, SOL_LOCAL, LOCAL_PEERPID, &peerPid, &pidLen) != 0
        || peerPid <= 0)
        return NO;
#ifdef DP_PERSIST_TEST_HOOKS
    if (gTestVerifyClient) return gTestVerifyClient(peerPid, token, app);
#endif
    return DPRunsThisDiapatch(token) && DPRunsPatchedDia(DPParentOf(peerPid), app);
}

static BOOL verifyCallerIsPatchedDia(NSString *app) {
#ifdef DP_PERSIST_TEST_HOOKS
    if (gTestVerifyParent) return gTestVerifyParent(getppid(), app);
#endif
    return DPRunsPatchedDia(getppid(), app);
}

static int connectToDaemon(NSString *socketPath) {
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

static int lockFile(NSString *path, BOOL nonBlocking) {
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

static NSArray<NSString *> *argumentsOf(pid_t pid) {
    int query[] = { CTL_KERN, KERN_PROCARGS2, pid };
    size_t size = 0;
    if (sysctl(query, 3, NULL, &size, NULL, 0) != 0) return nil;
    NSMutableData *data = [NSMutableData dataWithLength:size];
    if (sysctl(query, 3, data.mutableBytes, &size, NULL, 0) != 0 || size <= sizeof(int)) return nil;
    int count = *(const int *)data.bytes;
    const char *at = (const char *)data.bytes + sizeof count, *end = (const char *)data.bytes + size;
    at += strnlen(at, (size_t)(end - at));
    while (at < end && !*at) at++;
    NSMutableArray<NSString *> *arguments = [NSMutableArray new];
    while (count-- > 0 && at < end) {
        size_t length = strnlen(at, (size_t)(end - at));
        [arguments addObject:[[NSString alloc] initWithBytes:at length:length encoding:NSUTF8StringEncoding] ?: @""];
        at += length + 1;
    }
    return arguments;
}

// A daemon from an earlier install outlives its files and its executable, so only its arguments still tell whose it is.
static NSArray<NSNumber *> *daemonsOf(NSString *home) {
    NSString *executable = [home stringByAppendingPathComponent:@"bin/diapatch"];
    int capacity = proc_listallpids(NULL, 0) + 64;
    NSMutableData *pids = [NSMutableData dataWithLength:(NSUInteger)capacity * sizeof(pid_t)];
    int count = proc_listallpids(pids.mutableBytes, (int)pids.length);
    NSMutableArray<NSNumber *> *daemons = [NSMutableArray new];
    for (int i = 0; i < count; i++) {
        pid_t pid = ((const pid_t *)pids.bytes)[i];
        if (pid > 1 && pid != getpid() && [argumentsOf(pid) isEqual:@[ executable, @"passwords-persist-daemon" ]]) [daemons addObject:@(pid)];
    }
    return daemons;
}

void DPStopPasswordsPersistDaemon(NSString *home) {
    for (NSNumber *daemon in daemonsOf(home)) kill(daemon.intValue, SIGTERM);
    for (int i = 0; i < 40 && daemonsOf(home).count; i++) usleep(50000);
    for (NSNumber *daemon in daemonsOf(home)) kill(daemon.intValue, SIGKILL);
    NSString *sock = persistSocketPath(home);
    if (sock) unlink(sock.fileSystemRepresentation);
}

static int ensureDaemonAndConnect(NSString *home, NSString *app) {
    if (!ensurePersistDir(home)) return -1;
    NSString *sock = persistSocketPath(home);
    if (!sock) return -1;
    int fd = connectToDaemon(sock);
    if (fd >= 0) return fd;

    int spawnLock = lockFile([persistDir(home) stringByAppendingPathComponent:@"spawn.lock"], NO);
    if (spawnLock < 0) return -1;
    fd = connectToDaemon(sock);
    if (fd >= 0) {
        close(spawnLock);
        return fd;
    }

    NSString *exe = nil;
#ifdef DP_PERSIST_TEST_HOOKS
    exe = gTestDaemonExecutable;
#endif
    if (!exe) exe = NSBundle.mainBundle.executablePath;
    if (!exe.length) {
        close(spawnLock);
        return -1;
    }

    const char *argv[] = { exe.fileSystemRepresentation, "passwords-persist-daemon", NULL };
    NSArray<NSString *> *overrides = @[
        [@"DIAPATCH_HOME=" stringByAppendingString:home],
        [@"DIAPATCH_APP=" stringByAppendingString:app ?: @""],
    ];
    posix_spawn_file_actions_t files;
    posix_spawn_file_actions_init(&files);
    for (int i = 0; i < 3; i++) posix_spawn_file_actions_addopen(&files, i, "/dev/null", i ? O_WRONLY : O_RDONLY, 0);
    pid_t daemonPid = DPSpawnDisclaimed(argv, overrides, &files);
    posix_spawn_file_actions_destroy(&files);
    if (daemonPid <= 0) {
        logPersist(home, @"couldn't spawn persistent relay daemon");
        close(spawnLock);
        return -1;
    }

    for (int tries = 0; tries < 100 && fd < 0; tries++) {
        fd = connectToDaemon(sock);
        if (fd >= 0) break;
        if (waitpid(daemonPid, NULL, WNOHANG) == daemonPid) break;
        usleep(50000);
    }
    close(spawnLock);
    return fd;
}

static BOOL writeAllBlocking(int fd, const uint8_t *bytes, size_t len) {
    for (size_t sent = 0; sent < len;) {
        ssize_t n = write(fd, bytes + sent, len - sent);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return NO;
        sent += (size_t)n;
    }
    return YES;
}

int DPRunPasswordsPersistClient(NSString *home, NSString *app, const char *origin) {
    (void)origin;
    if (!verifyCallerIsPatchedDia(app)) return 1;
    int sock = ensureDaemonAndConnect(home, app);
    if (sock < 0) return 1;

    uint8_t buf[16384];
    for (;;) {
        struct pollfd fds[2] = {
            { .fd = STDIN_FILENO, .events = POLLIN },
            { .fd = sock, .events = POLLIN },
        };
        int ready = poll(fds, 2, -1);
        if (ready < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (fds[0].revents & (POLLIN | POLLHUP | POLLERR)) {
            ssize_t n = read(STDIN_FILENO, buf, sizeof buf);
            if (n <= 0) break;
            if (!writeAllBlocking(sock, buf, (size_t)n)) break;
        }
        if (fds[1].revents & (POLLIN | POLLHUP | POLLERR)) {
            ssize_t n = read(sock, buf, sizeof buf);
            if (n <= 0) break;
            if (!writeAllBlocking(STDOUT_FILENO, buf, (size_t)n)) break;
        }
    }
    close(sock);
    return 0;
}

#pragma mark - Persistent Daemon State

@interface DPPersistClient : NSObject
@property (nonatomic) int fd;
@property (nonatomic, strong) NSMutableData *inBuf;
@property (nonatomic, strong) NSMutableData *outBuf;
@property (nonatomic, copy) NSString *profileId;
@property (nonatomic) BOOL dead;
@end

@implementation DPPersistClient
- (instancetype)initWithFD:(int)fd {
    self = [super init];
    _fd = fd;
    _inBuf = [NSMutableData data];
    _outBuf = [NSMutableData data];
    return self;
}
- (void)closeFD {
    if (_fd >= 0) {
        close(_fd);
        _fd = -1;
    }
    _dead = YES;
}
- (void)dealloc {
    [self closeFD];
}
@end

@interface DPPersistSlot : NSObject {
    int32_t _encKey[4];
}
@property (nonatomic, copy) NSString *profileId;
@property (nonatomic) pid_t helperPid;
@property (nonatomic) int helperInFd;
@property (nonatomic) int helperOutFd;
@property (nonatomic, strong) NSMutableData *helperInBuf;
@property (nonatomic, strong) NSMutableData *helperOutBuf;
@property (nonatomic, strong) NSDictionary *capabilities;
@property (nonatomic, strong) NSMutableData *tidUTF8;
@property (nonatomic) BOOL hasSession;
@property (nonatomic, weak) DPPersistClient *client;
@property (nonatomic) NSTimeInterval lastActive;
@end

@implementation DPPersistSlot
- (instancetype)initWithProfileId:(NSString *)profileId {
    self = [super init];
    _profileId = [profileId copy];
    _helperInFd = -1;
    _helperOutFd = -1;
    _helperInBuf = [NSMutableData data];
    _helperOutBuf = [NSMutableData data];
    _lastActive = NSDate.timeIntervalSinceReferenceDate;
    return self;
}

- (void)wipeSession {
    if (_tidUTF8.length) memset_s(_tidUTF8.mutableBytes, _tidUTF8.length, 0, _tidUTF8.length);
    _tidUTF8 = nil;
    memset_s(_encKey, sizeof _encKey, 0, sizeof _encKey);
    _hasSession = NO;
}

- (void)saveTid:(NSString *)tid encKey:(NSArray<NSNumber *> *)encKey {
    [self wipeSession];
    NSData *utf8 = [tid dataUsingEncoding:NSUTF8StringEncoding];
    if (!utf8.length || encKey.count != 4) return;
    _tidUTF8 = [utf8 mutableCopy];
    for (int i = 0; i < 4; i++) _encKey[i] = encKey[(NSUInteger)i].intValue;
    _hasSession = YES;
}

- (NSDictionary *)resumeDictionary {
    if (!_hasSession || !_tidUTF8.length) return nil;
    NSString *tid = [[NSString alloc] initWithData:_tidUTF8 encoding:NSUTF8StringEncoding];
    if (!tid.length) return nil;
    return @{
        @"tid" : tid,
        @"encKey" : @[ @(_encKey[0]), @(_encKey[1]), @(_encKey[2]), @(_encKey[3]) ],
    };
}

- (BOOL)helperAlive {
    return _helperPid > 0 && _helperInFd >= 0 && _helperOutFd >= 0 && kill(_helperPid, 0) == 0;
}

- (void)stopHelper {
    if (_helperInFd >= 0) {
        close(_helperInFd);
        _helperInFd = -1;
    }
    if (_helperOutFd >= 0) {
        close(_helperOutFd);
        _helperOutFd = -1;
    }
    [_helperInBuf setLength:0];
    [_helperOutBuf setLength:0];
    if (_helperPid > 0) {
        pid_t pid = _helperPid;
        _helperPid = 0;
        kill(pid, SIGTERM);
        for (int i = 0; i < 10; i++) {
            if (waitpid(pid, NULL, WNOHANG) == pid || (kill(pid, 0) != 0 && errno == ESRCH)) break;
            usleep(10000);
        }
        if (kill(pid, 0) == 0) {
            kill(pid, SIGKILL);
            waitpid(pid, NULL, WNOHANG);
        }
    }
    _capabilities = nil;
    [self wipeSession];
}

- (void)dealloc {
    [self stopHelper];
}
@end

static BOOL enqueueFrame(NSMutableData *outBuf, NSData *payload) {
    if (!payload.length || payload.length > kMaxFrameBytes) return NO;
    if (outBuf.length + sizeof(uint32_t) + payload.length > kMaxBufferBytes) return NO;
    uint32_t len = (uint32_t)payload.length;
    [outBuf appendBytes:&len length:sizeof len];
    [outBuf appendData:payload];
    return YES;
}

static BOOL enqueueJSON(NSMutableData *outBuf, NSDictionary *object) {
    NSData *payload = [NSJSONSerialization dataWithJSONObject:object options:0 error:nil];
    return payload ? enqueueFrame(outBuf, payload) : NO;
}

// Returns nil if incomplete, NSData if a complete frame was popped, or sets *corrupt = YES on framing error.
static NSData *popFrame(NSMutableData *inBuf, BOOL *corrupt) {
    *corrupt = NO;
    if (inBuf.length < sizeof(uint32_t)) return nil;
    uint32_t len = 0;
    memcpy(&len, inBuf.bytes, sizeof len);
    if (len == 0 || len > kMaxFrameBytes) {
        *corrupt = YES;
        return nil;
    }
    NSUInteger total = sizeof(uint32_t) + (NSUInteger)len;
    if (inBuf.length < total) return nil;
    NSData *payload = [NSData dataWithBytes:(const uint8_t *)inBuf.bytes + sizeof(uint32_t) length:len];
    [inBuf replaceBytesInRange:NSMakeRange(0, total) withBytes:NULL length:0];
    return payload;
}

static BOOL drainReadInto(int fd, NSMutableData *buf, BOOL *eof) {
    *eof = NO;
    uint8_t chunk[16384];
    for (;;) {
        ssize_t n = read(fd, chunk, sizeof chunk);
        if (n > 0) {
            if (buf.length + (NSUInteger)n > kMaxBufferBytes) return NO;
            [buf appendBytes:chunk length:(NSUInteger)n];
            continue;
        }
        if (n == 0) {
            *eof = YES;
            return YES;
        }
        if (errno == EINTR) continue;
        if (errno == EAGAIN || errno == EWOULDBLOCK) return YES;
        return NO;
    }
}

static BOOL flushWriteFrom(int fd, NSMutableData *buf) {
    while (buf.length > 0) {
        ssize_t n = write(fd, buf.bytes, buf.length);
        if (n > 0) {
            [buf replaceBytesInRange:NSMakeRange(0, (NSUInteger)n) withBytes:NULL length:0];
            continue;
        }
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return YES;
        return NO;
    }
    return YES;
}

static BOOL spawnHelperForSlot(NSString *home, DPPersistSlot *slot) {
    [slot stopHelper];
    int toHelper[2] = { -1, -1 };
    int fromHelper[2] = { -1, -1 };
    if (pipe(toHelper) != 0 || pipe(fromHelper) != 0) {
        if (toHelper[0] >= 0) close(toHelper[0]);
        if (toHelper[1] >= 0) close(toHelper[1]);
        if (fromHelper[0] >= 0) close(fromHelper[0]);
        if (fromHelper[1] >= 0) close(fromHelper[1]);
        return NO;
    }
    setNonBlockingCloexec(toHelper[1]);
    setNonBlockingCloexec(fromHelper[0]);
    int nullFd = open("/dev/null", O_WRONLY);
    const int helperFds[3] = { toHelper[0], fromHelper[1], nullFd >= 0 ? nullFd : STDERR_FILENO };
    pid_t helperPid = 0;
#ifdef DP_PERSIST_TEST_HOOKS
    if (gTestStartHelper) {
        helperPid = gTestStartHelper(home, helperFds, kApplePrimaryOrigin);
    } else
#endif
    {
        NSString *helper = DPAppleHelper();
        if (helper) {
            const char *argv[] = { helper.fileSystemRepresentation, kApplePrimaryOrigin, NULL };
            helperPid = DPStartHelperThroughOriginalWithFDs(home, helper, NO, helperFds, 2, argv);
        }
    }
    close(toHelper[0]);
    close(fromHelper[1]);
    if (nullFd >= 0) close(nullFd);
    if (helperPid <= 0) {
        close(toHelper[1]);
        close(fromHelper[0]);
        return NO;
    }
    slot.helperPid = helperPid;
    slot.helperInFd = toHelper[1];
    slot.helperOutFd = fromHelper[0];
    return YES;
}

static NSString *sanitizeProfileId(id raw) {
    if (![raw isKindOfClass:NSString.class]) return @"default";
    NSString *s = (NSString *)raw;
    if (s.length == 0 || s.length > 128) return @"default";
    return s;
}

static DPPersistSlot *slotForProfile(NSMutableDictionary<NSString *, DPPersistSlot *> *slots, NSString *profileId) {
    DPPersistSlot *slot = slots[profileId];
    if (slot) return slot;
    if (slots.count >= kMaxSlots) {
        // Evict the oldest detached slot first (preferring unpaired slots).
        NSString *evictKey = nil;
        NSTimeInterval oldest = DBL_MAX;
        for (NSString *key in slots) {
            DPPersistSlot *cand = slots[key];
            if (cand.client) continue;
            NSTimeInterval score = cand.lastActive + (cand.hasSession ? 1e9 : 0);
            if (score < oldest) {
                oldest = score;
                evictKey = key;
            }
        }
        if (!evictKey) return nil;
        [slots[evictKey] stopHelper];
        [slots removeObjectForKey:evictKey];
    }
    slot = [[DPPersistSlot alloc] initWithProfileId:profileId];
    slots[profileId] = slot;
    return slot;
}

static void handleClientFrame(NSString *home, DPPersistClient *client, NSData *frame, NSMutableDictionary<NSString *, DPPersistSlot *> *slots) {
    id parsed = [NSJSONSerialization JSONObjectWithData:frame options:0 error:nil];
    if (![parsed isKindOfClass:NSDictionary.class]) {
        client.dead = YES;
        return;
    }
    NSDictionary *msg = (NSDictionary *)parsed;
    int cmd = [msg[@"cmd"] isKindOfClass:NSNumber.class] ? [msg[@"cmd"] intValue] : -1;

    DPPersistSlot *slot = client.profileId ? slots[client.profileId] : nil;
    if (!slot) {
        NSString *profileId = sanitizeProfileId(msg[@"diaTweaksProfileId"]);
        slot = slotForProfile(slots, profileId);
        if (!slot) {
            client.dead = YES;
            return;
        }
        if (slot.client && slot.client != client) {
            [slot.client closeFD];
        }
        client.profileId = profileId;
        slot.client = client;
        slot.lastActive = NSDate.timeIntervalSinceReferenceDate;

        if (cmd == kCmdHello && slot.helperAlive && slot.hasSession && slot.capabilities) {
            NSDictionary *resume = [slot resumeDictionary];
            if (resume) {
                NSDictionary *reply = @{
                    @"cmd" : @(kCmdHello),
                    @"capabilities" : slot.capabilities,
                    @"diaTweaksResume" : resume,
                };
                if (!enqueueJSON(client.outBuf, reply)) client.dead = YES;
                return;
            }
        }

        if (!slot.helperAlive && !spawnHelperForSlot(home, slot)) {
            client.dead = YES;
            return;
        }
    }

    slot.lastActive = NSDate.timeIntervalSinceReferenceDate;

    if (cmd == kCmdDiaTweaksSave) {
        id save = msg[@"diaTweaksSave"];
        if ([save isKindOfClass:NSDictionary.class]) {
            id tid = save[@"tid"];
            id encKey = save[@"encKey"];
            BOOL validKey = [encKey isKindOfClass:NSArray.class] && ((NSArray *)encKey).count == 4;
            if (validKey) {
                for (id elem in (NSArray *)encKey) {
                    if (![elem isKindOfClass:NSNumber.class]) {
                        validKey = NO;
                        break;
                    }
                }
            }
            if ([tid isKindOfClass:NSString.class] && ((NSString *)tid).length > 0 && ((NSString *)tid).length <= 512 && validKey) {
                [slot saveTid:tid encKey:encKey];
            }
        }
        return;
    }

    if (cmd == kCmdDiaTweaksClear) {
        [slot wipeSession];
        return;
    }

    if (!slot.helperAlive && !spawnHelperForSlot(home, slot)) {
        client.dead = YES;
        return;
    }

    if (cmd == kCmdHello) {
        // Explicit CmdHello forwarded to the helper starts a fresh session.
        [slot wipeSession];
        if (msg[@"diaTweaksProfileId"]) {
            NSMutableDictionary *clean = [msg mutableCopy];
            [clean removeObjectForKey:@"diaTweaksProfileId"];
            if (!enqueueJSON(slot.helperOutBuf, clean)) client.dead = YES;
            return;
        }
    }

    if (!enqueueFrame(slot.helperOutBuf, frame)) client.dead = YES;
}

static void handleHelperFrame(DPPersistSlot *slot, NSData *frame) {
    id parsed = [NSJSONSerialization JSONObjectWithData:frame options:0 error:nil];
    if ([parsed isKindOfClass:NSDictionary.class]) {
        NSDictionary *msg = (NSDictionary *)parsed;
        int cmd = [msg[@"cmd"] isKindOfClass:NSNumber.class] ? [msg[@"cmd"] intValue] : -1;
        if (cmd == kCmdHello && [msg[@"capabilities"] isKindOfClass:NSDictionary.class]) {
            slot.capabilities = [msg[@"capabilities"] copy];
        } else if (cmd == kCmdPasswordsDisabled || cmd == kCmdReloginNeeded) {
            [slot wipeSession];
        }
    }
    if (slot.client && !slot.client.dead) {
        if (!enqueueFrame(slot.client.outBuf, frame)) [slot.client closeFD];
    }
}

static int listenPersistSocket(NSString *path) {
    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    if (strlcpy(addr.sun_path, path.fileSystemRepresentation, sizeof addr.sun_path) >= sizeof addr.sun_path) return -1;
    unlink(addr.sun_path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    setNonBlockingCloexec(fd);
    if (bind(fd, (struct sockaddr *)&addr, sizeof addr) != 0 || listen(fd, 16) != 0) {
        close(fd);
        return -1;
    }
    chmod(addr.sun_path, 0600);
    return fd;
}

static ino_t inodeAt(NSString *path) {
    struct stat info;
    return lstat(path.fileSystemRepresentation, &info) == 0 ? info.st_ino : 0;
}

int DPRunPasswordsPersistDaemon(NSString *home, NSString *app) {
#ifndef DP_PERSIST_TEST_HOOKS
    setsid();
    // Strip Dia's per-launch XPC/LaunchServices variables so pristine Dia started hours later
    // doesn't inherit a retired LaunchInstanceID or XPC_SERVICE_NAME from an earlier Dia process.
    unsetenv("LaunchInstanceID");
    unsetenv("XPC_SERVICE_NAME");
    unsetenv("__CFBundleIdentifier");
    unsetenv("MACH_PORT_RENDEZVOUS_PEER_VALDATION");
#endif
    if (!ensurePersistDir(home)) return 1;
    int daemonLock = lockFile([persistDir(home) stringByAppendingPathComponent:@"daemon.lock"], YES);
    if (daemonLock < 0) return 0; // Another daemon already holds the lock.

    NSString *sockPath = persistSocketPath(home);
    if (!sockPath) {
        close(daemonLock);
        return 1;
    }
    int listener = listenPersistSocket(sockPath);
    if (listener < 0) {
        close(daemonLock);
        return 1;
    }

    ino_t boundSocket = inodeAt(sockPath);

    if (pipe(gSignalPipe) == 0) {
        setNonBlockingCloexec(gSignalPipe[0]);
        setNonBlockingCloexec(gSignalPipe[1]);
        signal(SIGTERM, handleStopSignal);
        signal(SIGINT, handleStopSignal);
        signal(SIGHUP, handleStopSignal);
    }

    NSMutableArray<DPPersistClient *> *clients = [NSMutableArray array];
    NSMutableDictionary<NSString *, DPPersistSlot *> *slots = [NSMutableDictionary dictionary];
    NSTimeInterval idleSince = 0;
    BOOL stopping = NO;

    int idleLimit = kIdleShutdownSeconds;
#ifdef DP_PERSIST_TEST_HOOKS
    idleLimit = gTestIdleShutdownSeconds;
#endif

    while (!stopping) {
        @autoreleasepool {
            // Reap any helper that died asynchronously.
            for (NSString *key in slots.allKeys) {
                DPPersistSlot *slot = slots[key];
                if (slot.helperPid > 0 && waitpid(slot.helperPid, NULL, WNOHANG) == slot.helperPid) {
                    slot.helperPid = 0;
                    [slot stopHelper];
                    if (slot.client) [slot.client closeFD];
                    [slots removeObjectForKey:key];
                }
            }

            // Drop dead clients and detach them from slots (keeping paired helpers alive!).
            for (NSInteger i = (NSInteger)clients.count - 1; i >= 0; i--) {
                DPPersistClient *c = clients[(NSUInteger)i];
                if (!c.dead) continue;
                [c closeFD];
                if (c.profileId) {
                    DPPersistSlot *slot = slots[c.profileId];
                    if (slot.client == c) {
                        slot.client = nil;
                        if (!slot.hasSession) {
                            [slot stopHelper];
                            [slots removeObjectForKey:c.profileId];
                        }
                    }
                }
                [clients removeObjectAtIndex:(NSUInteger)i];
            }

            BOOL reachable = inodeAt(sockPath) == boundSocket;
            if (!clients.count && !reachable) break;

            // Check idle exit condition: no clients and no paired helpers.
            BOOL anyActive = clients.count > 0;
            if (!anyActive) {
                for (DPPersistSlot *slot in slots.allValues) {
                    if (slot.hasSession && slot.helperAlive) {
                        anyActive = YES;
                        break;
                    }
                }
            }
            if (!anyActive) {
                if (idleSince == 0) idleSince = NSDate.timeIntervalSinceReferenceDate;
                else if (NSDate.timeIntervalSinceReferenceDate - idleSince >= idleLimit) break;
            } else {
                idleSince = 0;
            }

            // Build pollfd array: [0]=listener, [1]=signalPipe, clients, helper out/in fds.
            NSArray<DPPersistSlot *> *slotList = slots.allValues;
            NSUInteger maxFds = 2 + clients.count + slotList.count * 2;
            struct pollfd *pfds = calloc(maxFds, sizeof *pfds);
            if (!pfds) break;
            NSUInteger nfds = 0;
            pfds[nfds++] = (struct pollfd){ .fd = listener, .events = POLLIN };
            NSUInteger sigIdx = NSNotFound;
            if (gSignalPipe[0] >= 0) {
                sigIdx = nfds;
                pfds[nfds++] = (struct pollfd){ .fd = gSignalPipe[0], .events = POLLIN };
            }
            NSUInteger clientStart = nfds;
            NSUInteger polledClients = clients.count;
            for (DPPersistClient *c in clients) {
                short ev = POLLIN | (c.outBuf.length > 0 ? POLLOUT : 0);
                pfds[nfds++] = (struct pollfd){ .fd = c.fd, .events = ev };
            }
            NSUInteger helperOutStart = nfds;
            for (DPPersistSlot *s in slotList) {
                pfds[nfds++] = (struct pollfd){ .fd = s.helperOutFd, .events = s.helperOutFd >= 0 ? POLLIN : 0 };
            }
            NSUInteger helperInStart = nfds;
            for (DPPersistSlot *s in slotList) {
                short ev = (s.helperInFd >= 0 && s.helperOutBuf.length > 0) ? POLLOUT : 0;
                pfds[nfds++] = (struct pollfd){ .fd = ev ? s.helperInFd : -1, .events = ev };
            }

            int ready = poll(pfds, (nfds_t)nfds, 1000);
            if (ready < 0) {
                free(pfds);
                if (errno == EINTR) continue;
                break;
            }

            if (sigIdx != NSNotFound && (pfds[sigIdx].revents & POLLIN)) {
                char drain[16];
                while (read(gSignalPipe[0], drain, sizeof drain) > 0) {}
                stopping = YES;
            }

            if (!stopping && (pfds[0].revents & POLLIN)) {
                for (;;) {
                    int clientFd = accept(listener, NULL, NULL);
                    if (clientFd < 0) break;
                    if (!verifyClientPeer(clientFd, app)) {
                        close(clientFd);
                        continue;
                    }
                    setNonBlockingCloexec(clientFd);
                    [clients addObject:[[DPPersistClient alloc] initWithFD:clientFd]];
                }
            }

            for (NSUInteger i = 0; i < polledClients; i++) {
                DPPersistClient *c = clients[i];
                if (c.dead || c.fd < 0) continue;
                short rev = pfds[clientStart + i].revents;
                if (rev & (POLLERR | POLLNVAL)) {
                    c.dead = YES;
                    continue;
                }
                if (rev & POLLOUT) {
                    if (!flushWriteFrom(c.fd, c.outBuf)) {
                        c.dead = YES;
                        continue;
                    }
                }
                if (rev & (POLLIN | POLLHUP)) {
                    BOOL eof = NO;
                    if (!drainReadInto(c.fd, c.inBuf, &eof)) {
                        c.dead = YES;
                        continue;
                    }
                    for (;;) {
                        BOOL corrupt = NO;
                        NSData *frame = popFrame(c.inBuf, &corrupt);
                        if (corrupt) {
                            c.dead = YES;
                            break;
                        }
                        if (!frame) break;
                        handleClientFrame(home, c, frame, slots);
                        if (c.dead) break;
                    }
                    if (eof) c.dead = YES;
                }
            }

            for (NSUInteger i = 0; i < slotList.count; i++) {
                DPPersistSlot *s = slotList[i];
                if (slots[s.profileId] != s) continue;
                short revOut = pfds[helperOutStart + i].revents;
                if (s.helperOutFd >= 0 && (revOut & (POLLIN | POLLHUP | POLLERR))) {
                    BOOL eof = NO;
                    BOOL ok = drainReadInto(s.helperOutFd, s.helperInBuf, &eof);
                    if (ok) {
                        for (;;) {
                            BOOL corrupt = NO;
                            NSData *frame = popFrame(s.helperInBuf, &corrupt);
                            if (corrupt) {
                                ok = NO;
                                break;
                            }
                            if (!frame) break;
                            handleHelperFrame(s, frame);
                        }
                    }
                    if (!ok || eof || (revOut & POLLERR) || (!s.client && !s.hasSession)) {
                        DPPersistClient *bound = s.client;
                        [s stopHelper];
                        if (bound) bound.dead = YES;
                        [slots removeObjectForKey:s.profileId];
                        continue;
                    }
                }
                short revIn = pfds[helperInStart + i].revents;
                if (s.helperInFd >= 0 && (revIn & (POLLOUT | POLLERR | POLLHUP))) {
                    if ((revIn & (POLLERR | POLLHUP)) || !flushWriteFrom(s.helperInFd, s.helperOutBuf)) {
                        DPPersistClient *bound = s.client;
                        [s stopHelper];
                        if (bound) bound.dead = YES;
                        [slots removeObjectForKey:s.profileId];
                    }
                }
            }

            free(pfds);
        }
    }

    for (DPPersistClient *c in clients) [c closeFD];
    for (DPPersistSlot *s in slots.allValues) [s stopHelper];
    [slots removeAllObjects];
    close(listener);
    // An install starts the next daemon while this one waits out its idle time, and by then the path is that daemon's.
    if (inodeAt(sockPath) == boundSocket) unlink(sockPath.fileSystemRepresentation);
    if (gSignalPipe[0] >= 0) {
        close(gSignalPipe[0]);
        gSignalPipe[0] = -1;
    }
    if (gSignalPipe[1] >= 0) {
        close(gSignalPipe[1]);
        gSignalPipe[1] = -1;
    }
    close(daemonLock);
    return 0;
}
