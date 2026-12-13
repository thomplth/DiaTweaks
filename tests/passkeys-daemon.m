#import <Foundation/Foundation.h>
#import <pthread.h>
#import <sys/wait.h>
#import <unistd.h>

#define DP_PASSKEYS_TEST_HOOKS 1

void DPForgetApp(NSString *path) { (void)path; }
BOOL DPRunsPatchedDia(pid_t pid, NSString *app) { (void)pid; (void)app; return NO; }
BOOL DPRunsThisDiapatch(audit_token_t token) { (void)token; return NO; }
pid_t DPParentOf(pid_t pid) { (void)pid; return 0; }

#define send passkeysSend
#import "diapatch/Passkeys.m"
#undef send
#import "diapatch/PasskeysDaemon.m"

static NSString *makeTempDir(void) {
    NSString *base = [NSTemporaryDirectory() stringByAppendingPathComponent:@"diatweaks-pkd-XXXXXX"];
    char *tmpl = strdup(base.fileSystemRepresentation);
    char *created = mkdtemp(tmpl);
    NSCAssert(created != NULL, @"mkdtemp failed");
    NSString *dir = [NSFileManager.defaultManager stringWithFileSystemRepresentation:created length:strlen(created)];
    free(tmpl);
    return dir;
}

static void testProfileCleanupAndBackendSelection(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *root = makeTempDir();

    // Empty home must refuse all backends.
    unsetenv("DIAPATCH_PASSKEY_BACKEND");
    NSString *appPath = nil;
    NSCAssert(DPSelectPasskeyBackend(root, &appPath) == DPPasskeyBackendNone && appPath == nil, @"empty home selects no backend");

    // Create dummy pristine Dia executable.
    NSString *pristineExe = [root stringByAppendingPathComponent:@"pristine/Dia.app/Contents/MacOS/Dia"];
    [fm createDirectoryAtPath:pristineExe.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [@"#!/bin/sh\n" writeToFile:pristineExe atomically:YES encoding:NSUTF8StringEncoding error:nil];
    chmod(pristineExe.fileSystemRepresentation, 0755);

    unsetenv("DIAPATCH_PASSKEY_BACKEND");
    NSCAssert(DPSelectPasskeyBackend(root, &appPath) == DPPasskeyBackendDia, @"default backend selects pristine Dia");
    NSCAssert([appPath isEqualToString:[root stringByAppendingPathComponent:@"pristine/Dia.app"]], @"default pristine app path");
    setenv("DIAPATCH_PASSKEY_BACKEND", "dia", 1);
    NSCAssert(DPSelectPasskeyBackend(root, &appPath) == DPPasskeyBackendDia, @"forced dia selects Dia");
    NSCAssert([appPath isEqualToString:[root stringByAppendingPathComponent:@"pristine/Dia.app"]], @"pristine app path");
    unsetenv("DIAPATCH_PASSKEY_BACKEND");

    // Verify forgetWindows cleans Default AND Profile 1..2 bloated folders, while keeping Preferences.
    NSString *ud = [root stringByAppendingPathComponent:@"ud"];
    for (NSString *prof in @[ @"Default", @"Profile 1", @"Profile 2" ]) {
        NSString *pdir = [ud stringByAppendingPathComponent:prof];
        for (NSString *junk in @[ @"Sessions", @"Extensions", @"Cache", @"Code Cache", @"Service Worker" ]) {
            NSString *jdir = [pdir stringByAppendingPathComponent:junk];
            [fm createDirectoryAtPath:jdir withIntermediateDirectories:YES attributes:nil error:nil];
            [@"x" writeToFile:[jdir stringByAppendingPathComponent:@"file"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        [@"{\"keep\":true}" writeToFile:[pdir stringByAppendingPathComponent:@"Preferences"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    forgetWindows(ud);
    allowSyntheticOrigin(ud);

    for (NSString *prof in @[ @"Default", @"Profile 1", @"Profile 2" ]) {
        NSString *pdir = [ud stringByAppendingPathComponent:prof];
        NSCAssert(![fm fileExistsAtPath:[pdir stringByAppendingPathComponent:@"Extensions"]], @"%@ Extensions pruned", prof);
        NSCAssert(![fm fileExistsAtPath:[pdir stringByAppendingPathComponent:@"Sessions"]], @"%@ Sessions pruned", prof);
        NSCAssert(![fm fileExistsAtPath:[pdir stringByAppendingPathComponent:@"Cache"]], @"%@ Cache pruned", prof);
        NSDictionary *prefs = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[pdir stringByAppendingPathComponent:@"Preferences"]] options:0 error:nil];
        NSCAssert([prefs[@"keep"] isEqual:@YES], @"%@ Preferences preserved", prof);
        NSCAssert([prefs[@"webauthn"][@"allow_with_broken_certs"] isEqual:@YES], @"%@ allow_with_broken_certs set", prof);
        NSCAssert([prefs[@"webauthn"][@"create_in_icloud_keychain"] isEqual:@YES], @"%@ create_in_icloud_keychain set", prof);
    }

    NSCAssert(DPValidPasskeyWarmRequest(@{ @"kind" : @"warm", @"origin" : @"https://github.com" }), @"valid warm accepted");
    NSCAssert(!DPValidPasskeyWarmRequest(@{ @"kind" : @"warm", @"origin" : @"http://github.com" }), @"insecure warm rejected");
    NSCAssert(!DPValidPasskeyWarmRequest(@{ @"kind" : @"get", @"origin" : @"https://github.com" }), @"get is not warm");

    [fm removeItemAtPath:root error:nil];
}

static BOOL gAllowPeer = YES;
static int gRequestCount = 0;

static BOOL testVerifyPeer(pid_t peerPid, audit_token_t token, NSString *app) {
    (void)peerPid; (void)token; (void)app;
    return gAllowPeer;
}

static NSDictionary *testHandleRequest(NSDictionary *request, int clientFd) {
    (void)clientFd;
    gRequestCount++;
    if ([request[@"kind"] isEqual:@"warm"]) return @{ @"warm" : @YES, @"reused" : @(gRequestCount > 1) };
    return @{ @"credential" : @{ @"id" : [NSString stringWithFormat:@"cred-%d", gRequestCount] } };
}

static void *runDaemonThread(void *ctx) {
    @autoreleasepool {
        NSString *home = (__bridge NSString *)ctx;
        DPRunPasskeyDaemon(home, @"/Applications/Dia.app");
    }
    return NULL;
}

static void testDaemonSocketPeerCheckAndIdleShutdown(void) {
    NSString *home = makeTempDir();
    gTestPKVerifyPeer = testVerifyPeer;
    gTestPKHandleRequest = testHandleRequest;
    gTestPKIdleSeconds = 2;
    gAllowPeer = YES;
    gRequestCount = 0;

    pthread_t th;
    NSCAssert(pthread_create(&th, NULL, runDaemonThread, (__bridge void *)home) == 0, @"pthread_create failed");

    NSString *sock = passkeyDaemonSocketPath(home);
    int fd = -1;
    for (int i = 0; i < 60 && fd < 0; i++) {
        fd = connectToPKDaemon(sock);
        if (fd < 0) usleep(25000);
    }
    NSCAssert(fd >= 0, @"connected to passkey daemon");

    // 1. Warm request
    NSCAssert(writePKFramedJSON(fd, @{ @"kind" : @"warm", @"origin" : @"https://github.com" }), @"write warm");
    NSDictionary *r1 = readPKFramedJSON(fd);
    close(fd);
    NSCAssert([r1[@"warm"] isEqual:@YES] && [r1[@"reused"] isEqual:@NO], @"first warm reply: %@", r1);

    // 2. Get request
    fd = connectToPKDaemon(sock);
    NSCAssert(fd >= 0, @"reconnected for get");
    NSCAssert(writePKFramedJSON(fd, @{ @"kind" : @"get", @"origin" : @"https://github.com", @"options" : @{} }), @"write get");
    NSDictionary *r2 = readPKFramedJSON(fd);
    close(fd);
    NSCAssert([r2[@"credential"][@"id"] isEqualToString:@"cred-2"], @"second request reply: %@", r2);

    // 3. Unauthorized peer rejected immediately (socket closed without response)
    gAllowPeer = NO;
    fd = connectToPKDaemon(sock);
    NSCAssert(fd >= 0, @"connected as rejected peer");
    (void)writePKFramedJSON(fd, @{ @"kind" : @"get", @"origin" : @"https://github.com", @"options" : @{} });
    NSDictionary *r3 = readPKFramedJSON(fd);
    close(fd);
    NSCAssert(r3 == nil && gRequestCount == 2, @"rejected peer must not reach handler (count=%d)", gRequestCount);

    // 4. Daemon exits automatically after idle timeout (2s) and removes socket & pidfile.
    pthread_join(th, NULL);
    NSCAssert(![NSFileManager.defaultManager fileExistsAtPath:sock], @"socket removed on exit");
    NSCAssert(![NSFileManager.defaultManager fileExistsAtPath:passkeyDaemonPidPath(home)], @"pidfile removed on exit");

    gTestPKVerifyPeer = NULL;
    gTestPKHandleRequest = NULL;
    gTestPKIdleSeconds = 0;
    [NSFileManager.defaultManager removeItemAtPath:home error:nil];
}

static void testWebAuthnCancelAndTargetDetachNeverHang(void) {
    // 1. Target.detachedFromTarget while Runtime.evaluate is pending must return immediately with targetClosed=YES.
    int c2s[2], s2c[2];
    NSCAssert(pipe(c2s) == 0 && pipe(s2c) == 0, @"pipes");
    FILE *from = fdopen(s2c[0], "r");
    FILE *to = fdopen(c2s[1], "w");
    DPSetActivePasskeyHelper(getpid(), from, to);

    int rfd = c2s[0], wfd = s2c[1];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        char sink[4096];
        (void)read(rfd, sink, sizeof sink);
        const char *ev = "{\"method\":\"Target.detachedFromTarget\",\"params\":{\"sessionId\":\"S1\",\"targetId\":\"T1\"}}\0";
        (void)write(wfd, ev, strlen(ev) + 1);
    });

    BOOL cancelled = NO, targetClosed = NO;
    NSDictionary *r1 = DPPasskeyExecuteWebAuthnWithCancel(@"S1", @"T1", @"get", @"https://github.com", @{ @"timeout" : @5000 }, -1, &cancelled, &targetClosed);
    NSCAssert(targetClosed && !cancelled && r1[@"error"] != nil, @"detached target must unblock immediately (closed=%d cancelled=%d)", targetClosed, cancelled);
    DPSetActivePasskeyHelper(0, NULL, NULL);
    fclose(from); fclose(to); close(c2s[0]); close(s2c[1]);

    // 2. Closing cancelFd while Runtime.evaluate is pending must return immediately with cancelled=YES.
    int cancelPipe[2];
    NSCAssert(pipe(c2s) == 0 && pipe(s2c) == 0 && pipe(cancelPipe) == 0, @"pipes");
    from = fdopen(s2c[0], "r");
    to = fdopen(c2s[1], "w");
    DPSetActivePasskeyHelper(getpid(), from, to);

    int cancelWrite = cancelPipe[1];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 80 * NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        close(cancelWrite);
    });

    cancelled = NO; targetClosed = NO;
    NSDictionary *r2 = DPPasskeyExecuteWebAuthnWithCancel(@"S2", @"T2", @"get", @"https://github.com", @{ @"timeout" : @5000 }, cancelPipe[0], &cancelled, &targetClosed);
    NSCAssert(cancelled && !targetClosed && r2[@"error"] != nil, @"client disconnect must cancel immediately (closed=%d cancelled=%d)", targetClosed, cancelled);
    DPSetActivePasskeyHelper(0, NULL, NULL);
    fclose(from); fclose(to); close(c2s[0]); close(s2c[1]); close(cancelPipe[0]);
}

int main(void) {
    @autoreleasepool {
        testProfileCleanupAndBackendSelection();
        testDaemonSocketPeerCheckAndIdleShutdown();
        testWebAuthnCancelAndTargetDetachNeverHang();
        puts("PASS: passkeys daemon, profile cleanup, backend selection, peer verification, and cancel/detach");
    }
    return 0;
}
