#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <poll.h>
#import <pthread.h>
#import <signal.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <sys/un.h>
#import <sys/wait.h>
#import <unistd.h>
#import "StdPatch/StdPatch.h"
#import "Updates/Updates.h"

extern char **environ;

// Stubs for ICloudPasswordsPersist.m
static NSString *gAppSupportRoot;
NSString *DPAppSupport(NSString *path) { return [gAppSupportRoot stringByAppendingPathComponent:path]; }

BOOL DPTesting;
static NSMutableArray<NSString *> *gLoadedExtensions, *gDroppedExtensions;
void DPLoadExtension(NSString *folder) { [gLoadedExtensions addObject:folder]; }
void DPDropExtension(NSString *folder) { [gDroppedExtensions addObject:folder]; }
BOOL DPSavedOn(DPPatch *patch) { return NO; }
void DPHandOffAndQuit(NSArray<NSString *> *args) {}
void DPHandOffAfter(NSArray<NSString *> *preparation, NSArray<NSString *> *args) {}
DPHandoff DPHandoffPhase(void) { return DPHandoffIdle; }
BOOL DPCLITrusted(void) { return YES; }

static NSString *gFakeAppleHelperPath;
#define DP_PERSIST_APPLE_HELPER_PATH
static NSString *DPPersistAppleHelperPath(void) { return gFakeAppleHelperPath; }
#import "Patches/ICloudPasswords/ICloudPasswordsPersist.m"

// Stubs for PasswordsPersist.m
NSString *DPAppleHelper(void) { return gFakeAppleHelperPath; }
pid_t DPStartHelperThroughOriginal(NSString *home, NSString *helper, BOOL checksBrowser, int argc, const char *argv[]) { return 0; }
pid_t DPStartHelperThroughOriginalWithFDs(NSString *home, NSString *helper, BOOL checksBrowser, const int fds[3], int argc, const char *argv[]) { return 0; }
BOOL DPRunsPatchedDia(pid_t pid, NSString *app) { return NO; }
BOOL DPRunsThisDiapatch(audit_token_t token) { return NO; }
static BOOL gSuccessorIsGenuine = YES;
NSString *DPRequirementOf(NSString *app) { return @"requirement"; }
NSData *DPDiapatchNamedBy(NSString *app, NSString *requirement) { return [NSData dataWithBytes:"named" length:5]; }
BOOL DPTokenRuns(audit_token_t token, NSData *cdhash) { return NO; }
static NSString *gStartedMarker;
static BOOL gRanBeforeCheck;
BOOL DPProcessRuns(pid_t pid, NSData *cdhash) {
    usleep(300000);
    gRanBeforeCheck = [NSFileManager.defaultManager fileExistsAtPath:gStartedMarker];
    return gSuccessorIsGenuine;
}
pid_t DPParentOf(pid_t pid) { return getppid(); }

#define DP_PERSIST_TEST_HOOKS
#import "../diapatch/PasswordsPersist.m"

static NSString *makeTempDir(void) {
    NSString *base = [NSTemporaryDirectory() stringByAppendingPathComponent:@"dp-icp-XXXXXX"];
    char *tmpl = strdup(base.fileSystemRepresentation);
    char *created = mkdtemp(tmpl);
    NSCAssert(created != NULL, @"mkdtemp failed");
    NSString *dir = [NSFileManager.defaultManager stringWithFileSystemRepresentation:created length:strlen(created)];
    free(tmpl);
    return dir;
}

static BOOL writeFrame(int fd, NSDictionary *obj) {
    NSData *payload = [NSJSONSerialization dataWithJSONObject:obj options:0 error:nil];
    if (!payload.length) return NO;
    uint32_t len = (uint32_t)payload.length;
    if (!writeAllBlocking(fd, (const uint8_t *)&len, sizeof len)) return NO;
    return writeAllBlocking(fd, payload.bytes, payload.length);
}

static NSDictionary *readFrameWithTimeout(int fd, int timeoutMs) {
    struct pollfd p = { .fd = fd, .events = POLLIN };
    if (poll(&p, 1, timeoutMs) <= 0) return nil;
    uint32_t len = 0;
    size_t got = 0;
    while (got < sizeof len) {
        ssize_t n = read(fd, ((uint8_t *)&len) + got, sizeof len - got);
        if (n <= 0) return nil;
        got += (size_t)n;
    }
    if (len == 0 || len > kMaxFrameBytes) return nil;
    NSMutableData *buf = [NSMutableData dataWithLength:len];
    got = 0;
    while (got < len) {
        if (poll(&p, 1, timeoutMs) <= 0) return nil;
        ssize_t n = read(fd, (uint8_t *)buf.mutableBytes + got, len - got);
        if (n <= 0) return nil;
        got += (size_t)n;
    }
    id parsed = [NSJSONSerialization JSONObjectWithData:buf options:0 error:nil];
    return [parsed isKindOfClass:NSDictionary.class] ? parsed : nil;
}

// Fake Apple helper script written to a temp path, communicates using 4-byte-LE native messaging frames.
static NSString *gFakeHelperScript;
static DPPeer gPeer = DPPeerOurs;

static DPPeer testVerifyPeer(pid_t peerPid, audit_token_t token, NSString *app) {
    (void)peerPid;
    (void)token;
    (void)app;
    return gPeer;
}

static pid_t testStartFakeHelper(NSString *home, const int fds[3], const char *origin) {
    (void)home;
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, fds[0], STDIN_FILENO);
    posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, fds[2], STDERR_FILENO);
    const char *argv[] = { "/usr/bin/python3", gFakeHelperScript.fileSystemRepresentation, origin, NULL };
    pid_t pid = 0;
    int rc = posix_spawn(&pid, argv[0], &actions, NULL, (char *const *)argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    return rc == 0 ? pid : 0;
}

static volatile BOOL gDaemonEnded;

static void *daemonThreadMain(void *ctx) {
    NSDictionary *args = (__bridge_transfer NSDictionary *)ctx;
    @autoreleasepool {
        DPRunPasswordsPersistDaemon(args[@"home"], args[@"app"]);
    }
    gDaemonEnded = YES;
    return NULL;
}

static int connectWait(NSString *home) {
    NSString *sock = persistSocketPath(home);
    for (int i = 0; i < 100; i++) {
        int fd = connectToDaemon(sock);
        if (fd >= 0) return fd;
        usleep(20000);
    }
    return -1;
}

static void writeFakeHelper(NSString *home) {
    gFakeHelperScript = [home stringByAppendingPathComponent:@"fake_helper.py"];
    NSString *py =
        @"import os, sys, json, struct, select\n"
        @"hello_count = 0\n"
        @"saw_private = False\n"
        @"saw_profile_id = False\n"
        @"pid = os.getpid()\n"
        @"def send(obj):\n"
        @"    raw = json.dumps(obj).encode('utf-8')\n"
        @"    os.write(1, struct.pack('<I', len(raw)) + raw)\n"
        @"def read_exact(n):\n"
        @"    buf = b''\n"
        @"    while len(buf) < n:\n"
        @"        chunk = os.read(0, n - len(buf))\n"
        @"        if not chunk: return None\n"
        @"        buf += chunk\n"
        @"    return buf\n"
        @"pending_relogin = False\n"
        @"while True:\n"
        @"    r, _, _ = select.select([0], [], [], 0.05)\n"
        @"    if pending_relogin:\n"
        @"        send({'cmd': 10})\n"
        @"        pending_relogin = False\n"
        @"    if not r: continue\n"
        @"    hdr = read_exact(4)\n"
        @"    if not hdr: break\n"
        @"    ln = struct.unpack('<I', hdr)[0]\n"
        @"    body = read_exact(ln)\n"
        @"    if not body: break\n"
        @"    msg = json.loads(body.decode('utf-8'))\n"
        @"    cmd = msg.get('cmd')\n"
        @"    if 'diaTweaksProfileId' in msg: saw_profile_id = True\n"
        @"    if cmd in (9001, 9002): saw_private = True\n"
        @"    if cmd == 14:\n"
        @"        hello_count += 1\n"
        @"        send({'cmd': 14, 'capabilities': {'shouldUseBase64': True, 'helloCount': hello_count, 'helperPid': pid}})\n"
        @"    elif cmd == 2:\n"
        @"        send({'cmd': 2, 'payload': {'QID': 'm2', 'PAKE': 'ok'}})\n"
        @"    elif cmd == 4:\n"
        @"        send({'cmd': 4, 'helperPid': pid, 'helloCount': hello_count, 'sawPrivate': saw_private, 'sawProfileId': saw_profile_id})\n"
        @"    elif cmd == 99:\n"
        @"        pending_relogin = True\n"
        @"        send({'cmd': 99, 'armed': True})\n";
    NSCAssert([py writeToFile:gFakeHelperScript atomically:YES encoding:NSUTF8StringEncoding error:nil], @"write fake helper failed");
}

static void testDaemonSessionPersistence(void) {
    NSString *home = makeTempDir();
    writeFakeHelper(home);

    gTestStartHelper = testStartFakeHelper;
    gTestVerifyClient = testVerifyPeer;
    gTestIdleShutdownSeconds = 30;
    gPeer = DPPeerOurs;

    pthread_t thread;
    NSDictionary *args = @{ @"home" : home, @"app" : @"/Applications/Dia.app" };
    NSCAssert(pthread_create(&thread, NULL, daemonThreadMain, (__bridge_retained void *)args) == 0, @"pthread_create failed");

    // 1. Peer verification rejection closes connection immediately
    gPeer = DPPeerStranger;
    int rejected = connectWait(home);
    NSCAssert(rejected >= 0, @"should connect to socket before rejection");
    NSCAssert(readFrameWithTimeout(rejected, 1000) == nil, @"rejected peer should see EOF");
    close(rejected);
    gPeer = DPPeerOurs;

    // 2. First connection for profile A pairs and saves session key in RAM
    int c1 = connectWait(home);
    NSCAssert(c1 >= 0, @"c1 connect failed");
    NSCAssert(writeFrame(c1, @{ @"cmd" : @14, @"diaTweaksProfileId" : @"prof-a" }), @"c1 cmd 14");
    NSDictionary *hello1 = readFrameWithTimeout(c1, 2000);
    NSCAssert(hello1 && [hello1[@"cmd"] intValue] == 14, @"expected hello1, got %@", hello1);
    NSCAssert(!hello1[@"diaTweaksResume"], @"first connect must not resume");
    pid_t helperPidA = [hello1[@"capabilities"][@"helperPid"] intValue];
    NSCAssert(helperPidA > 0, @"expected helperPidA");

    NSCAssert(writeFrame(c1, @{ @"cmd" : @2, @"msg" : @"{\"QID\":\"m2\"}" }), @"c1 cmd 2");
    NSDictionary *m2 = readFrameWithTimeout(c1, 2000);
    NSCAssert([m2[@"cmd"] intValue] == 2, @"expected m2 passthrough");

    NSCAssert(writeFrame(c1, @{ @"cmd" : @9001, @"diaTweaksSave" : @{ @"tid" : @"0xdeadbeef", @"encKey" : @[ @11, @22, @-33, @44 ] } }), @"c1 save");
    // Verify cmd 4 works and helper never saw private cmds or diaTweaksProfileId
    NSCAssert(writeFrame(c1, @{ @"cmd" : @4 }), @"c1 cmd 4");
    NSDictionary *r4 = readFrameWithTimeout(c1, 2000);
    NSCAssert([r4[@"helperPid"] intValue] == helperPidA, @"same helper");
    NSCAssert([r4[@"sawPrivate"] boolValue] == NO, @"helper must never see cmd 9001/9002");
    NSCAssert([r4[@"sawProfileId"] boolValue] == NO, @"helper must never see diaTweaksProfileId");

    // 3. Disconnect client (simulate Dia quit) -> helper MUST stay alive!
    close(c1);
    usleep(100000);
    NSCAssert(kill(helperPidA, 0) == 0, @"helperPidA must stay alive after client disconnects");

    // 4. Reconnect profile A -> resumes immediately WITHOUT sending a second cmd 14 to helper!
    int c2 = connectWait(home);
    NSCAssert(c2 >= 0, @"c2 connect failed");
    NSCAssert(writeFrame(c2, @{ @"cmd" : @14, @"diaTweaksProfileId" : @"prof-a" }), @"c2 cmd 14");
    NSDictionary *hello2 = readFrameWithTimeout(c2, 2000);
    NSCAssert([hello2[@"cmd"] intValue] == 14, @"expected resumed hello2");
    NSDictionary *resume = hello2[@"diaTweaksResume"];
    NSCAssert([resume[@"tid"] isEqualToString:@"0xdeadbeef"], @"resumed tid matches");
    NSArray *expectedKey = @[ @11, @22, @-33, @44 ];
    NSCAssert([resume[@"encKey"] isEqual:expectedKey], @"resumed encKey matches");

    NSCAssert(writeFrame(c2, @{ @"cmd" : @4 }), @"c2 cmd 4");
    NSDictionary *r4After = readFrameWithTimeout(c2, 2000);
    NSCAssert([r4After[@"helperPid"] intValue] == helperPidA, @"c2 must talk to SAME helperPidA");
    NSCAssert([r4After[@"helloCount"] intValue] == 1, @"helper must NOT receive a second cmd 14 on resume");

    // 5. Profile B is isolated: spawns a DIFFERENT helper and gets NO resume key!
    int cb = connectWait(home);
    NSCAssert(cb >= 0, @"cb connect failed");
    NSCAssert(writeFrame(cb, @{ @"cmd" : @14, @"diaTweaksProfileId" : @"prof-b" }), @"cb cmd 14");
    NSDictionary *helloB = readFrameWithTimeout(cb, 2000);
    NSCAssert([helloB[@"cmd"] intValue] == 14 && !helloB[@"diaTweaksResume"], @"prof-b must not get prof-a session");
    pid_t helperPidB = [helloB[@"capabilities"][@"helperPid"] intValue];
    NSCAssert(helperPidB > 0 && helperPidB != helperPidA, @"prof-b must have its own helper");
    close(cb);
    usleep(100000);
    // Unpaired prof-b helper must be torn down on disconnect
    NSCAssert(kill(helperPidB, 0) != 0, @"unpaired helperPidB should stop when client disconnects");

    // 6. Disconnected invalidation: arm helper A to send cmd 10 after c2 disconnects
    NSCAssert(writeFrame(c2, @{ @"cmd" : @99 }), @"arm relogin");
    NSDictionary *armed = readFrameWithTimeout(c2, 2000);
    NSCAssert([armed[@"armed"] boolValue], @"expected armed");
    close(c2);
    usleep(250000);
    // Daemon should have received cmd 10 while disconnected, wiped RAM key, and stopped helperPidA
    int c3 = connectWait(home);
    NSCAssert(c3 >= 0, @"c3 connect failed");
    NSCAssert(writeFrame(c3, @{ @"cmd" : @14, @"diaTweaksProfileId" : @"prof-a" }), @"c3 cmd 14");
    NSDictionary *hello3 = readFrameWithTimeout(c3, 2000);
    NSCAssert([hello3[@"cmd"] intValue] == 14 && !hello3[@"diaTweaksResume"], @"relogin must prevent resume");
    pid_t helperPidA2 = [hello3[@"capabilities"][@"helperPid"] intValue];
    NSCAssert(helperPidA2 > 0 && helperPidA2 != helperPidA, @"should spawn fresh helper after cmd 10");

    // 7. Extension-triggered cmd 9002 clears session so next connect does NOT resume
    NSCAssert(writeFrame(c3, @{ @"cmd" : @9001, @"diaTweaksSave" : @{ @"tid" : @"0x1234", @"encKey" : @[ @1, @2, @3, @4 ] } }), @"c3 save");
    NSCAssert(writeFrame(c3, @{ @"cmd" : @9002, @"diaTweaksClear" : @YES }), @"c3 clear");
    NSCAssert(writeFrame(c3, @{ @"cmd" : @4 }), @"c3 sync");
    NSDictionary *r4c3 = readFrameWithTimeout(c3, 2000);
    NSCAssert([r4c3[@"sawPrivate"] boolValue] == NO, @"cmd 9002 must not reach helper");
    close(c3);
    usleep(150000);
    NSCAssert(kill(helperPidA2, 0) != 0, @"cleared helper should stop on disconnect");

    // 8. Clean stop via signal pipe
    handleStopSignal(SIGTERM);
    pthread_join(thread, NULL);
    NSCAssert(![NSFileManager.defaultManager fileExistsAtPath:persistSocketPath(home)], @"socket should be unlinked on shutdown");

    [NSFileManager.defaultManager removeItemAtPath:home error:nil];
    gTestStartHelper = NULL;
    gTestVerifyClient = NULL;
}

static pthread_t startDaemon(NSString *home, int idleSeconds) {
    gTestStartHelper = testStartFakeHelper;
    gTestVerifyClient = testVerifyPeer;
    gTestIdleShutdownSeconds = idleSeconds;
    gPeer = DPPeerOurs;
    gDaemonEnded = NO;
    pthread_t thread;
    NSDictionary *args = @{ @"home" : home, @"app" : @"/Applications/Dia.app" };
    NSCAssert(pthread_create(&thread, NULL, daemonThreadMain, (__bridge_retained void *)args) == 0, @"pthread_create failed");
    return thread;
}

static BOOL daemonEndsWithin(double seconds) {
    for (NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds]; !gDaemonEnded && deadline.timeIntervalSinceNow > 0;) usleep(20000);
    return gDaemonEnded;
}

static void testRetiredDaemonLeavesItsSuccessorReachable(void) {
    NSString *home = makeTempDir(), *sock = persistSocketPath(home);
    pthread_t retired = startDaemon(home, 1);
    int client = connectWait(home);
    NSCAssert(client >= 0, @"the first daemon should answer");
    int successor = listenPersistSocket(sock);
    NSCAssert(successor >= 0, @"the successor should take the socket's place");
    close(client);
    NSCAssert(daemonEndsWithin(5), @"the retired daemon should end once nobody uses it");
    pthread_join(retired, NULL);
    int next = connectToDaemon(sock);
    NSCAssert(next >= 0, @"Dia must still reach the new daemon after the old one has ended");
    close(next);
    close(successor);
    [NSFileManager.defaultManager removeItemAtPath:home error:nil];
}

static void testUnreachableDaemonForgetsItsSession(void) {
    NSString *home = makeTempDir();
    writeFakeHelper(home);
    pthread_t thread = startDaemon(home, 30);
    int client = connectWait(home);
    NSCAssert(writeFrame(client, @{ @"cmd" : @14, @"diaTweaksProfileId" : @"prof-a" }), @"hello");
    pid_t helper = [readFrameWithTimeout(client, 2000)[@"capabilities"][@"helperPid"] intValue];
    NSCAssert(helper > 0, @"expected a helper");
    NSCAssert(writeFrame(client, @{ @"cmd" : @9001, @"diaTweaksSave" : @{ @"tid" : @"0x1234", @"encKey" : @[ @1, @2, @3, @4 ] } }), @"save");
    NSCAssert(writeFrame(client, @{ @"cmd" : @4 }) && readFrameWithTimeout(client, 2000), @"the session should be saved");
    unlink(persistSocketPath(home).fileSystemRepresentation);
    usleep(1500000);
    NSCAssert(!gDaemonEnded, @"a daemon Dia is still connected to must keep running");
    close(client);
    NSCAssert(daemonEndsWithin(5), @"a daemon nobody can reach again must not keep a session key");
    pthread_join(thread, NULL);
    NSCAssert(kill(helper, 0) != 0, @"its helper should end with it");
    [NSFileManager.defaultManager removeItemAtPath:home error:nil];
}

static int pairedClient(NSString *home, NSString *profile, pid_t *helper) {
    int client = connectWait(home);
    NSCAssert(writeFrame(client, @{ @"cmd" : @14, @"diaTweaksProfileId" : profile }), @"hello");
    *helper = [readFrameWithTimeout(client, 2000)[@"capabilities"][@"helperPid"] intValue];
    NSCAssert(*helper > 0, @"expected a helper");
    NSCAssert(writeFrame(client, @{ @"cmd" : @9001, @"diaTweaksSave" : @{ @"tid" : @"0x1234", @"encKey" : @[ @1, @-2, @3, @4 ] } }), @"save");
    NSCAssert(writeFrame(client, @{ @"cmd" : @4 }) && readFrameWithTimeout(client, 2000), @"the session should be saved");
    return client;
}

static void testInstalledSuccessorTakesOverThePairing(void) {
    NSString *home = makeTempDir();
    writeFakeHelper(home);
    pthread_t outgoing = startDaemon(home, 30);
    pid_t helper = 0, otherHelper = 0;
    close(pairedClient(home, @"prof-a", &helper));
    close(pairedClient(home, @"prof-c", &otherHelper));
    usleep(100000);
    gStartedMarker = [home stringByAppendingPathComponent:@"started"];
    gPeer = DPPeerSuccessor;
    gTestDaemonExecutable = NSBundle.mainBundle.executablePath;
    int client = connectWait(home), together = connectWait(home);
    NSCAssert(writeFrame(client, @{ @"cmd" : @14, @"diaTweaksProfileId" : @"prof-a" }) && writeFrame(together, @{ @"cmd" : @14, @"diaTweaksProfileId" : @"prof-c" }), @"hello after the install");
    NSDictionary *hello = readFrameWithTimeout(client, 10000);
    NSCAssert([hello[@"diaTweaksResume"] isEqual:(@{ @"tid" : @"0x1234", @"encKey" : @[ @1, @-2, @3, @4 ] })], @"the pairing must survive the install, got %@", hello);
    NSCAssert([hello[@"capabilities"][@"helperPid"] intValue] == helper, @"Apple's helper must stay the same");
    NSDictionary *otherHello = readFrameWithTimeout(together, 10000);
    NSCAssert(otherHello[@"diaTweaksResume"] && [otherHello[@"capabilities"][@"helperPid"] intValue] == otherHelper, @"every profile must keep its own pairing, got %@", otherHello);
    NSCAssert(writeFrame(together, @{ @"cmd" : @4 }) && [readFrameWithTimeout(together, 2000)[@"helperPid"] intValue] == otherHelper, @"every profile must reach its own helper");
    NSCAssert(writeFrame(together, @{ @"cmd" : @9002, @"diaTweaksClear" : @YES }), @"clear the other profile");
    close(together);
    NSCAssert(daemonEndsWithin(5), @"the old daemon should end once it has handed over");
    pthread_join(outgoing, NULL);
    NSCAssert(writeFrame(client, @{ @"cmd" : @4 }), @"ask the helper");
    NSDictionary *reply = readFrameWithTimeout(client, 2000);
    NSCAssert([reply[@"helperPid"] intValue] == helper && [reply[@"helloCount"] intValue] == 1, @"the helper must answer through the new daemon, got %@", reply);
    int another = connectToDaemon(persistSocketPath(home));
    NSCAssert(another >= 0 && writeFrame(another, @{ @"cmd" : @14, @"diaTweaksProfileId" : @"prof-b" }) && readFrameWithTimeout(another, 2000), @"other profiles must reach the new daemon");
    close(another);
    NSCAssert(writeFrame(client, @{ @"cmd" : @9002, @"diaTweaksClear" : @YES }), @"clear");
    close(client);
    for (int i = 0; i < 300 && inodeAt(persistSocketPath(home)); i++) usleep(20000);
    NSCAssert(!inodeAt(persistSocketPath(home)), @"the new daemon should own the socket and remove it when it ends");
    NSCAssert(kill(helper, 0) != 0 || waitpid(helper, NULL, WNOHANG) == helper, @"the helper should end with the new daemon");
    gTestDaemonExecutable = nil;
    [NSFileManager.defaultManager removeItemAtPath:home error:nil];
}

static void checkPairingIsWipedFor(DPPeer peer, BOOL genuine, NSString *message) {
    NSString *home = makeTempDir();
    writeFakeHelper(home);
    pthread_t thread = startDaemon(home, 30);
    pid_t helper = 0;
    close(pairedClient(home, @"prof-a", &helper));
    usleep(100000);
    gStartedMarker = [home stringByAppendingPathComponent:@"started"];
    gRanBeforeCheck = NO;
    gPeer = peer;
    gSuccessorIsGenuine = genuine;
    gTestDaemonExecutable = NSBundle.mainBundle.executablePath;
    int client = connectWait(home);
    writeFrame(client, @{ @"cmd" : @14, @"diaTweaksProfileId" : @"prof-a" });
    NSDictionary *hello = readFrameWithTimeout(client, 6000);
    int lock = lockFile([persistDir(home) stringByAppendingPathComponent:@"daemon.lock"], YES);
    NSCAssert(!hello, @"%@: got %@", message, hello);
    NSCAssert(lock >= 0 && !inodeAt(persistSocketPath(home)), @"%@: a new daemon must be able to start as soon as Dia is turned away", message);
    close(lock);
    NSCAssert(!gRanBeforeCheck, @"%@: it must not run before it is checked", message);
    NSCAssert(daemonEndsWithin(5), @"%@: the old daemon should make room", message);
    pthread_join(thread, NULL);
    NSCAssert(kill(helper, 0) != 0, @"%@: the helper should end", message);
    NSCAssert(!inodeAt(persistSocketPath(home)), @"%@: the socket should be gone", message);
    close(client);
    gSuccessorIsGenuine = YES;
    gTestDaemonExecutable = nil;
    [NSFileManager.defaultManager removeItemAtPath:home error:nil];
}

static void testUnverifiedSuccessorsGetNothing(void) {
    checkPairingIsWipedFor(DPPeerUnnamed, YES, @"a diapatch the new Dia doesn't name");
    checkPairingIsWipedFor(DPPeerSuccessor, NO, @"a diapatch swapped in before it started");
}

static pid_t spawnStandIn(NSString *executable, NSString *folder, BOOL handsOver) {
    [@"while :; do sleep 0.1; done" writeToFile:[folder stringByAppendingPathComponent:@"passwords-persist-daemon"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addchdir_np(&actions, folder.fileSystemRepresentation);
    const char *argv[] = { executable.fileSystemRepresentation, "passwords-persist-daemon", handsOver ? "--hands-over" : NULL, NULL };
    pid_t pid = 0;
    NSCAssert(posix_spawn(&pid, "/bin/bash", &actions, NULL, (char *const *)argv, environ) == 0, @"couldn't start the stand-in");
    posix_spawn_file_actions_destroy(&actions);
    return pid;
}

static void testStoppingFindsEveryDaemonOfThisHome(void) {
    NSString *home = makeTempDir(), *other = makeTempDir();
    pid_t first = spawnStandIn([home stringByAppendingPathComponent:@"bin/diapatch"], home, NO);
    pid_t second = spawnStandIn([home stringByAppendingPathComponent:@"bin/diapatch"], home, YES);
    pid_t foreign = spawnStandIn([other stringByAppendingPathComponent:@"bin/diapatch"], other, NO);
    usleep(300000);
    DPStopPasswordsPersistDaemon(home);
    BOOL stopped = waitpid(first, NULL, WNOHANG) == first && waitpid(second, NULL, WNOHANG) == second;
    BOOL foreignRuns = waitpid(foreign, NULL, WNOHANG) == 0;
    for (NSNumber *left in @[ @(first), @(second), @(foreign) ]) kill(left.intValue, SIGKILL);
    NSCAssert(stopped, @"daemons whose files are gone must stop too");
    NSCAssert(foreignRuns, @"a daemon of another DiaTweaks folder must keep running");
    for (NSString *folder in @[ home, other ]) [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
}

static void testInstallingStopsOnlyDaemonsThatCantHandOver(void) {
    NSString *home = makeTempDir(), *diapatch = [home stringByAppendingPathComponent:@"bin/diapatch"];
    pid_t outdated = spawnStandIn(diapatch, home, NO), current = spawnStandIn(diapatch, home, YES);
    usleep(300000);
    DPStopOutdatedPasswordsPersistDaemon(home);
    BOOL stopped = waitpid(outdated, NULL, WNOHANG) == outdated, runs = waitpid(current, NULL, WNOHANG) == 0;
    for (NSNumber *left in @[ @(outdated), @(current) ]) kill(left.intValue, SIGKILL);
    NSCAssert(stopped, @"a daemon that can't hand over must stop, or nothing could replace it");
    NSCAssert(runs, @"a daemon that can hand over must keep the pairing until Dia is back");
    [NSFileManager.defaultManager removeItemAtPath:home error:nil];
}

static void testExtensionStagingAndOrigin(void) {
    gAppSupportRoot = makeTempDir();
    gLoadedExtensions = [NSMutableArray array];
    gDroppedExtensions = [NSMutableArray array];

    // Create fake relay + pristine Dia + fake Apple helper
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *cli = DPAppSupport(@"DiaPatches/bin/diapatch");
    NSString *pristine = DPAppSupport(@"DiaPatches/pristine/Dia.app/Contents/MacOS/Dia");
    gFakeAppleHelperPath = DPAppSupport(@"FakeAppleHelper");
    for (NSString *exe in @[ cli, pristine, gFakeAppleHelperPath ]) {
        [fm createDirectoryAtPath:exe.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [@"#!/bin/sh\n" writeToFile:exe atomically:YES encoding:NSUTF8StringEncoding error:nil];
        chmod(exe.fileSystemRepresentation, 0755);
    }

    // Without Apple extension installed, ready reports missing extension
    NSString *problem = DPPersistICloudPasswordsProblem(&DPICloudPasswordsPersist);
    NSCAssert([problem containsString:@"Chrome Web Store"], @"expected missing extension problem, got %@", problem);

    // Install two versions across two profiles; staging must pick highest (3.4.1)
    for (NSArray *spec in @[ @[ @"Profile 1", @"3.3.0_0", @"3.3.0" ], @[ @"Profile 2", @"3.4.1_0", @"3.4.1" ] ]) {
        NSString *dir = DPAppSupport([NSString stringWithFormat:@"Dia/User Data/%@/Extensions/%@/%@", spec[0], kAppleExtensionID, spec[1]]);
        [fm createDirectoryAtPath:[dir stringByAppendingPathComponent:@"_metadata"] withIntermediateDirectories:YES attributes:nil error:nil];
        [@"{\"verified\":true}" writeToFile:[dir stringByAppendingPathComponent:@"_metadata/verified_contents.json"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSDictionary *manifest = @{
            @"manifest_version" : @3,
            @"name" : @"__MSG_extName__",
            @"version" : spec[2],
            @"update_url" : @"https://clients2.google.com/service/update2/crx",
            @"key" : @"OLD_APPLE_KEY",
            @"permissions" : @[ @"storage", @"nativeMessaging" ],
            @"background" : @{ @"service_worker" : @"background.js" },
        };
        NSData *mData = [NSJSONSerialization dataWithJSONObject:manifest options:0 error:nil];
        [mData writeToFile:[dir stringByAppendingPathComponent:@"manifest.json"] atomically:YES];
        [@"var APPLE_BG = true;" writeToFile:[dir stringByAppendingPathComponent:@"background.js"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }

    // Add Secure Preferences with enabled stock extension
    NSString *secPrefsPath = DPAppSupport(@"Dia/User Data/Profile 2/Secure Preferences");
    NSDictionary *secPrefs = @{ @"extensions" : @{ @"settings" : @{ kAppleExtensionID : @{ @"location" : @1, @"disable_reasons" : @[] } } } };
    [[NSJSONSerialization dataWithJSONObject:secPrefs options:0 error:nil] writeToFile:secPrefsPath atomically:YES];
    NSCAssert(DPStockAppleExtensionEnabled(), @"should detect enabled stock extension");

    // Stage!
    DPICloudPasswordsPersist.on = YES;
    DPInstallICloudPasswordsPersist();
    NSCAssert(gLoadedExtensions.count == 1, @"should load staged extension");
    NSString *staged = DPPersistExtensionFolder();
    NSCAssert(![fm fileExistsAtPath:[staged stringByAppendingPathComponent:@"_metadata"]], @"_metadata must be stripped");

    NSDictionary *stagedManifest = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[staged stringByAppendingPathComponent:@"manifest.json"]] options:0 error:nil];
    NSCAssert(([stagedManifest[@"permissions"] isEqual:@[ @"storage", @"nativeMessaging", @"management" ]]), @"the persistent copy can disable the duplicate without losing Apple permissions");
    NSCAssert(!stagedManifest[@"update_url"], @"update_url must be removed");
    NSCAssert([stagedManifest[@"version_name"] isEqualToString:@"3.4.1 (DiaTweaks)"], @"must pick latest version 3.4.1, got %@", stagedManifest[@"version_name"]);
    NSCAssert(![stagedManifest[@"key"] isEqualToString:@"OLD_APPLE_KEY"], @"must replace key with per-Mac key");

    NSString *worker = stagedManifest[@"background"][@"service_worker"];
    NSCAssert([worker hasPrefix:@"background-"], @"a new wrapper gets a distinct worker URL so Chromium cannot run the cached worker");
    NSString *stagedBG = [NSString stringWithContentsOfFile:[staged stringByAppendingPathComponent:worker] encoding:NSUTF8StringEncoding error:nil];
    NSString *original = [NSString stringWithContentsOfFile:[staged stringByAppendingPathComponent:@"background.js"] encoding:NSUTF8StringEncoding error:nil];
    NSCAssert([original isEqual:@"var APPLE_BG = true;"], @"Apple’s original script remains available for future upgrades");
    NSCAssert([stagedBG containsString:@"com.diapatches.icloudpasswords"], @"prelude must be prepended");
    NSCAssert([stagedBG hasSuffix:@"var APPLE_BG = true;"], @"original background.js must remain intact");

    // Native messaging host manifest + DPIsPasswordsPersistOrigin match
    NSString *hostPath = [DPHostFolder(NO, nil) stringByAppendingPathComponent:kPersistHostFile];
    NSDictionary *host = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:hostPath] options:0 error:nil];
    NSString *origin = [host[@"allowed_origins"] firstObject];
    NSCAssert(origin.length > 0, @"expected allowed_origin");
    NSCAssert(DPIsPasswordsPersistOrigin(DPAppSupport(@"DiaPatches"), origin.UTF8String), @"origin must match per-Mac key");
    NSCAssert(!DPIsPasswordsPersistOrigin(DPAppSupport(@"DiaPatches"), "chrome-extension://pejdijmoenmkgeppbflobdenhhabjlaj/"), @"unrelated origin must not match");
    NSCAssert(DPPersistICloudPasswordsProblem(&DPICloudPasswordsPersist) == nil, @"ready should report no problem, got %@", DPPersistICloudPasswordsProblem(&DPICloudPasswordsPersist));

    // Removing the Chrome Web Store extension after staging must keep the staged copy working on relaunch
    [fm removeItemAtPath:DPAppSupport(@"Dia/User Data/Profile 1/Extensions") error:nil];
    [fm removeItemAtPath:DPAppSupport(@"Dia/User Data/Profile 2/Extensions") error:nil];
    NSCAssert(DPAppleExtensionSource() == nil, @"source should now be gone");
    NSCAssert(DPSetUpPersistICloudPasswords(), @"re-staging should reuse already-staged copy");
    NSString *reusedBG = [NSString stringWithContentsOfFile:[staged stringByAppendingPathComponent:worker] encoding:NSUTF8StringEncoding error:nil];
    NSCAssert([reusedBG isEqual:stagedBG], @"restaging preserves the worker and wraps Apple’s script exactly once");
    NSCAssert(DPPersistICloudPasswordsProblem(&DPICloudPasswordsPersist) == nil, @"ready should still pass after Web Store uninstall");

    NSString *legacy = @"(function () { const host = 'com.diapatches.icloudpasswords';\n})();\n\nvar APPLE_BG = true;";
    [legacy writeToFile:[staged stringByAppendingPathComponent:@"background.js"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [fm removeItemAtPath:[staged stringByAppendingPathComponent:worker] error:nil];
    NSCAssert(DPSetUpPersistICloudPasswords(), @"an old staged copy upgrades without the Web Store extension");
    NSString *upgraded = [NSString stringWithContentsOfFile:[staged stringByAppendingPathComponent:worker] encoding:NSUTF8StringEncoding error:nil];
    NSCAssert([upgraded isEqual:stagedBG], @"the current wrapper replaces the old wrapper exactly once");

    // Disable cleans up staged extension + host manifest + drops flag
    DPICloudPasswordsPersist.on = NO;
    DPInstallICloudPasswordsPersist();
    NSCAssert(![fm fileExistsAtPath:staged], @"staged extension removed on disable");
    NSCAssert(![fm fileExistsAtPath:hostPath], @"host manifest removed on disable");
    NSCAssert(gDroppedExtensions.count == 1, @"extension dropped on disable");

    [fm removeItemAtPath:gAppSupportRoot error:nil];
}

static void testPreludeJS(void) {
    NSString *prelude = [NSString stringWithContentsOfFile:@"src/dylib/Patches/ICloudPasswords/prelude.js" encoding:NSUTF8StringEncoding error:nil];
    NSString *harness = [NSString stringWithContentsOfFile:@"tests/passwords-persist-prelude.js" encoding:NSUTF8StringEncoding error:nil];
    NSCAssert(prelude.length && harness.length, @"missing JS files");

    JSContext *ctx = [JSContext new];
    __block NSString *exception = nil;
    ctx.exceptionHandler = ^(JSContext *c, JSValue *e) {
        (void)c;
        exception = e.toString;
    };
    [ctx evaluateScript:harness];
    NSCAssert(!exception, @"harness JS error: %@", exception);

    __block NSString *result = nil;
    __block NSString *rejected = nil;
    ctx[@"__done"] = ^(NSString *v) { result = v; };
    ctx[@"__fail"] = ^(NSString *e) { rejected = e; };
    ctx[@"__prelude"] = prelude;
    [ctx evaluateScript:@"runPreludeTests(__prelude).then(__done, e => __fail(String(e)))"];
    // Run microtasks on the run loop briefly
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2.0];
    while (!result && !rejected && !exception && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    NSCAssert(!exception, @"JS exception: %@", exception);
    NSCAssert(!rejected, @"prelude test failed: %@", rejected);
    NSCAssert([result isEqualToString:@"OK"], @"unexpected prelude test result: %@", result);
}

static int runAsSuccessor(void) {
    NSString *home = @(getenv("DIAPATCH_HOME"));
    [NSData.data writeToFile:[home stringByAppendingPathComponent:@"started"] atomically:NO];
    gFakeHelperScript = [home stringByAppendingPathComponent:@"fake_helper.py"];
    gTestStartHelper = testStartFakeHelper;
    gTestVerifyClient = testVerifyPeer;
    gTestIdleShutdownSeconds = 1;
    alarm(30);
    return DPRunPasswordsPersistDaemon(home, @"/Applications/Dia.app");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        if (argc > 1 && !strcmp(argv[1], "passwords-persist-daemon")) return runAsSuccessor();
        testPreludeJS();
        testExtensionStagingAndOrigin();
        testDaemonSessionPersistence();
        testRetiredDaemonLeavesItsSuccessorReachable();
        testUnreachableDaemonForgetsItsSession();
        testStoppingFindsEveryDaemonOfThisHome();
        testInstallingStopsOnlyDaemonsThatCantHandOver();
        testInstalledSuccessorTakesOverThePairing();
        testUnverifiedSuccessorsGetNothing();
        puts("passwords-persist: all tests passed");
    }
    return 0;
}
