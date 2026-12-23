#import <Security/Security.h>
#import <libproc.h>
#import <mach-o/loader.h>
#import <poll.h>
#import <spawn.h>
#import <sys/clonefile.h>
#import <sys/event.h>
#import <sys/file.h>
#import <sys/stat.h>
#import <sys/xattr.h>
#import <sys/socket.h>
#import <sys/un.h>
#import <sys/wait.h>
#import "LaunchServices.h"
#import "PasswordsParts.h"
#import "Disclaim.h"

extern char **environ;

NSString *const DPCopyFolder = @"/Applications/.DiaTweaks";
const char *const DPHandoffVariable = "DIAPATCH_PASSWORDS_HANDOFF";
static const NSTimeInterval kStartupTimeout = 20;

static void logLine(NSString *home, NSString *line) {
    FILE *log = fopen([home stringByAppendingPathComponent:@"diapatch.log"].fileSystemRepresentation, "a");
    if (!log) return;
    char stamp[20];
    time_t now = time(NULL);
    strftime(stamp, sizeof stamp, "%F %T", localtime(&now));
    fprintf(log, "%s passwords[%d] %s\n", stamp, getpid(), line.UTF8String);
    fclose(log);
}

static NSArray<NSString *> *strings(const char *const *list, int count) {
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    for (int i = 0; count < 0 ? list[i] != NULL : i < count; i++) {
        NSString *string = [NSString stringWithUTF8String:list[i]];
        if (string) [result addObject:string];
    }
    return result;
}

// A socket path holds 103 bytes; a long home falls back to the user's short, private temporary folder.
static BOOL fitsSocket(NSString *path) { return strlen(path.fileSystemRepresentation) < sizeof((struct sockaddr_un *)NULL)->sun_path; }

static NSString *socketPath(NSString *folder, NSString **problem) {
    NSString *path = [folder stringByAppendingString:@".sock"];
    if (fitsSocket(path)) return path;
    char temporary[PATH_MAX];
    struct stat info;
    BOOL mine = confstr(_CS_DARWIN_USER_TEMP_DIR, temporary, sizeof temporary) && stat(temporary, &info) == 0 && info.st_uid == getuid() && !(info.st_mode & 077);
    NSString *shorter = mine ? [[@(temporary) stringByAppendingPathComponent:[NSString stringWithFormat:@"diapatch-%d", getpid()]] stringByAppendingString:@".sock"] : nil;
    if (shorter && fitsSocket(shorter)) return shorter;
    *problem = [NSString stringWithFormat:@"%@ is too long for a socket, and there is no short folder of yours to use instead", path];
    return nil;
}

static int listenAt(NSString *path) {
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    if (strlcpy(address.sun_path, path.fileSystemRepresentation, sizeof address.sun_path) >= sizeof address.sun_path) return -1;
    unlink(address.sun_path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd >= 0 && bind(fd, (struct sockaddr *)&address, sizeof address) == 0 && listen(fd, 8) == 0) return fd;
    if (fd >= 0) close(fd);
    return -1;
}

// Dia's Info.plist has no LSUIElement, so a genuine copy registers as a Foreground app and flashes
// in the Dock. Launching it through a symlink inside a UIElement bundle keeps the signature and the
// resolved path that 1Password and Apple's launch constraint check, but not the Dock icon.
static BOOL linkTo(NSString *target, NSString *path) {
    NSFileManager *files = NSFileManager.defaultManager;
    if ([[files destinationOfSymbolicLinkAtPath:path error:nil] isEqual:target]) return YES;
    NSString *tmp = [path stringByAppendingFormat:@".%d.%u", getpid(), arc4random()];
    unlink(tmp.fileSystemRepresentation);
    struct stat info;
    if (lstat(path.fileSystemRepresentation, &info) == 0 && S_ISDIR(info.st_mode)) [files removeItemAtPath:path error:nil];
    BOOL linked = symlink(target.fileSystemRepresentation, tmp.fileSystemRepresentation) == 0
        && rename(tmp.fileSystemRepresentation, path.fileSystemRepresentation) == 0;
    if (!linked) unlink(tmp.fileSystemRepresentation);
    return linked;
}

static NSString *buildHeadlessApp(NSString *app, NSDictionary *info) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *wrapper = [app.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Headless.app"];
    NSString *contents = [wrapper stringByAppendingPathComponent:@"Contents"];
    NSMutableDictionary *headless = [info mutableCopy];
    headless[@"LSUIElement"] = @YES;
    NSData *plist = [NSPropertyListSerialization dataWithPropertyList:headless format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    NSString *plistPath = [contents stringByAppendingPathComponent:@"Info.plist"];
    if (!plist || ![files createDirectoryAtPath:[contents stringByAppendingPathComponent:@"MacOS"] withIntermediateDirectories:YES attributes:nil error:nil])
        return nil;
    if (![plist isEqualToData:[NSData dataWithContentsOfFile:plistPath]] && ![plist writeToFile:plistPath atomically:YES]) return nil;
    NSString *relative = [@"../" stringByAppendingString:app.lastPathComponent];
    for (NSString *part in @[ @"MacOS/Dia", @"Frameworks", @"Resources" ]) {
        NSString *inside = [@"Contents/" stringByAppendingString:part];
        if (![files fileExistsAtPath:[app stringByAppendingPathComponent:inside]]) continue;
        NSString *up = @"";
        for (NSUInteger i = part.pathComponents.count; i > 0; i--) up = [up stringByAppendingString:@"../"];
        if (!linkTo([[up stringByAppendingString:relative] stringByAppendingPathComponent:inside], [contents stringByAppendingPathComponent:part]))
            return nil;
    }
    return wrapper;
}

static int lockFolder(NSString *folder) {
    int lock = open([folder stringByAppendingPathComponent:@".lock"].fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    while (lock >= 0 && flock(lock, LOCK_EX) != 0) {
        if (errno == EINTR) continue;
        close(lock);
        return -1;
    }
    return lock;
}

static NSString *headlessApp(NSString *app) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Contents/Info.plist"]];
    if (!info) return nil;
    int lock = lockFolder(app.stringByDeletingLastPathComponent);
    if (lock < 0) return nil;
    NSString *wrapper = buildHeadlessApp(app, info);
    close(lock);
    return wrapper;
}

static pid_t launchOriginal(NSString *app, NSString *folder, NSString *socket) {
    NSString *dia = [app stringByAppendingPathComponent:@"Contents/MacOS/Dia"];
    NSString *profile = [@"--user-data-dir=" stringByAppendingString:[folder stringByAppendingPathComponent:@"ud"]];
    NSString *subprocess = [@"--browser-subprocess-path=" stringByAppendingString:NSBundle.mainBundle.executablePath];
    const char *argv[] = { dia.fileSystemRepresentation, profile.UTF8String, subprocess.UTF8String, "--headless=new", "--no-first-run",
                           "--no-default-browser-check", "--use-mock-keychain", "--mute-audio", NULL };
    NSArray<NSString *> *overrides = @[ [@"CFFIXED_USER_HOME=" stringByAppendingString:folder], [NSString stringWithFormat:@"%s=%@", DPHandoffVariable, socket] ];
    posix_spawn_file_actions_t files;
    posix_spawn_file_actions_init(&files);
    for (int fd = 0; fd < 3; fd++) posix_spawn_file_actions_addopen(&files, fd, "/dev/null", fd ? O_WRONLY : O_RDONLY, 0);
    pid_t pid = DPSpawnDisclaimed(argv, overrides, &files);
    posix_spawn_file_actions_destroy(&files);
    return pid;
}

static const char kWatch[] = "watch-passwords-launch";

BOOL DPIsPasswordsWatch(int argc, const char *argv[]) { return argc == 7 && !strcmp(argv[1], kWatch); }

// The browser kills this launch when its extension stops waiting, and the hidden Dia would then run on with nobody to
// quit it, restarting its subprocesses until it crashes. A second process, in its own session, outlives this one to quit it.
static pid_t watchLaunch(pid_t dia, NSString *app, NSString *folder, NSString *socket) {
    char executable[PATH_MAX];
    if (!realpath([app stringByAppendingPathComponent:@"Contents/MacOS/Dia"].fileSystemRepresentation, executable)) return 0;
    const char *self = NSBundle.mainBundle.executablePath.fileSystemRepresentation;
    const char *argv[] = { self, kWatch, @(getpid()).stringValue.UTF8String, @(dia).stringValue.UTF8String, executable,
                           folder.fileSystemRepresentation, socket.fileSystemRepresentation, NULL };
    posix_spawn_file_actions_t files;
    posix_spawn_file_actions_init(&files);
    for (int fd = 0; fd < 3; fd++) posix_spawn_file_actions_addopen(&files, fd, "/dev/null", fd ? O_WRONLY : O_RDONLY, 0);
    posix_spawnattr_t attrs;
    posix_spawnattr_init(&attrs);
    posix_spawnattr_setflags(&attrs, POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSID);
    pid_t pid = 0;
    int status = posix_spawn(&pid, self, &files, &attrs, (char *const *)argv, environ);
    posix_spawnattr_destroy(&attrs);
    posix_spawn_file_actions_destroy(&files);
    return status == 0 ? pid : 0;
}

int DPRunPasswordsWatch(const char *argv[]) {
    pid_t launcher = atoi(argv[2]), dia = atoi(argv[3]);
    int queue = kqueue();
    if (queue < 0 || launcher <= 1 || dia <= 1) return 1;
    struct kevent change, event;
    EV_SET(&change, dia, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
    if (kevent(queue, &change, 1, NULL, 0, NULL) != 0) return 0;
    EV_SET(&change, launcher, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
    // A launcher that died before this started watching has already handed this process to launchd.
    if (kevent(queue, &change, 1, NULL, 0, NULL) == 0 && getppid() == launcher) {
        int got;
        while ((got = kevent(queue, NULL, 0, &event, 1, NULL)) < 0 && errno == EINTR) {}
        if (got != 1 || event.ident == (uintptr_t)dia) return 0;
    }
    char path[PROC_PIDPATHINFO_MAXSIZE];
    // Only ever the copy this was started for, never the Dia in use.
    if (proc_pidpath(dia, path, sizeof path) > 0 && !strcmp(path, argv[4]) && kill(dia, SIGKILL) == 0)
        while (kevent(queue, NULL, 0, &event, 1, &(struct timespec){ .tv_sec = 5 }) < 0 && errno == EINTR) {}
    unlink(argv[6]);
    [NSFileManager.defaultManager removeItemAtPath:@(argv[5]) error:nil];
    return 0;
}

// Folders and sockets are named for the launch's process; one that's gone can't clean up after itself.
static void removeDeadLaunches(NSString *launches) {
    NSFileManager *files = NSFileManager.defaultManager;
    for (NSString *entry in [files contentsOfDirectoryAtPath:launches error:nil]) {
        pid_t pid = entry.intValue;
        if (pid > 1 && kill(pid, 0) != 0 && errno == ESRCH) [files removeItemAtPath:[launches stringByAppendingPathComponent:entry] error:nil];
    }
}

typedef NS_ENUM(NSUInteger, DPHelperLaunchPhase) { DPHelperLaunchWaiting, DPHelperLaunchExited, DPHelperLaunchAccepted };
typedef struct {
    DPHelperLaunchPhase phase;
    pid_t browser;
    struct { pid_t pid; int socket; } accepted;
} DPHelperLaunch;

static DPHelperLaunch acceptSubprocess(int listener, pid_t browser) {
    for (NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:kStartupTimeout]; deadline.timeIntervalSinceNow > 0;) {
        struct pollfd ready = { .fd = listener, .events = POLLIN };
        if (poll(&ready, 1, 100) <= 0) {
            if (waitpid(browser, NULL, WNOHANG) == browser)
                return (DPHelperLaunch){ .phase = DPHelperLaunchExited };
            continue;
        }
        int client = accept(listener, NULL, NULL);
        audit_token_t token;
        pid_t candidate;
        socklen_t tokenLength = sizeof token, pidLength = sizeof candidate;
        if (client >= 0 && getsockopt(client, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &tokenLength) == 0
            && getsockopt(client, SOL_LOCAL, LOCAL_PEERPID, &candidate, &pidLength) == 0
            && candidate > 0 && DPParentOf(candidate) == browser && DPRunsThisDiapatch(token))
            return (DPHelperLaunch){ .phase = DPHelperLaunchAccepted, .browser = browser, .accepted = {candidate, client} };
        if (client >= 0) close(client);
    }
    return (DPHelperLaunch){ .phase = DPHelperLaunchWaiting, .browser = browser };
}

static BOOL handOver(int client, NSString *helper, const int fds[3], int argc, const char *argv[]) {
    NSDictionary *launch = @{ @"helper" : helper, @"arguments" : strings(argv + 1, argc - 1), @"environment" : strings((const char *const *)environ, -1) };
    NSData *payload = [NSJSONSerialization dataWithJSONObject:launch options:0 error:nil];
    if (!payload.length) return NO;
    setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &(struct timeval){ .tv_sec = 5 }, sizeof(struct timeval));
    uint32_t length = (uint32_t)payload.length;
    int sendFDs[3] = { fds[0], fds[1], fds[2] };
    char control[CMSG_SPACE(sizeof sendFDs)] = { 0 };
    struct iovec iov = { &length, sizeof length };
    struct msghdr message = { .msg_iov = &iov, .msg_iovlen = 1, .msg_control = control, .msg_controllen = sizeof control };
    struct cmsghdr *header = CMSG_FIRSTHDR(&message);
    *header = (struct cmsghdr){ .cmsg_len = CMSG_LEN(sizeof sendFDs), .cmsg_level = SOL_SOCKET, .cmsg_type = SCM_RIGHTS };
    memcpy(CMSG_DATA(header), sendFDs, sizeof sendFDs);
    ssize_t head;
    do {
        head = sendmsg(client, &message, 0);
    } while (head < 0 && errno == EINTR);
    if (head != sizeof length) return NO;
    for (NSUInteger sent = 0; sent < payload.length;) {
        ssize_t n = write(client, (const char *)payload.bytes + sent, payload.length - sent);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return NO;
        sent += (NSUInteger)n;
    }
    return YES;
}

static BOOL becameHelper(int client, pid_t peer, NSString *helperPath) {
    char byte, path[PROC_PIDPATHINFO_MAXSIZE], helper[PATH_MAX];
    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &(struct timeval){ .tv_sec = 5 }, sizeof(struct timeval));
    for (ssize_t n;;) {
        n = read(client, &byte, 1);
        if (n > 0 || (n < 0 && errno == EINTR)) continue;
        break;
    }
    if (!realpath(helperPath.fileSystemRepresentation, helper)) return NO;
    for (int tries = 0; tries < 50; tries++, usleep(10000))
        if (proc_pidpath(peer, path, sizeof path) > 0 && !strcmp(path, helper)) return YES;
    return NO;
}

// 1Password's helper checks its browser a few ms after starting, so the browser must outlive it.
static const useconds_t kBrowserCheck = 300000;

static BOOL sameStat(const struct stat *a, const struct stat *b) {
    return a->st_size == b->st_size
        && a->st_mtimespec.tv_sec == b->st_mtimespec.tv_sec
        && a->st_mtimespec.tv_nsec == b->st_mtimespec.tv_nsec;
}

static NSData *machOUUID(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return nil;
    struct mach_header_64 header;
    if (read(fd, &header, sizeof header) != sizeof header || header.magic != MH_MAGIC_64 || header.sizeofcmds > 1024 * 1024) {
        close(fd);
        return nil;
    }
    NSMutableData *cmds = [NSMutableData dataWithLength:header.sizeofcmds];
    ssize_t got = cmds ? read(fd, cmds.mutableBytes, header.sizeofcmds) : -1;
    close(fd);
    if (got != (ssize_t)header.sizeofcmds) return nil;
    const uint8_t *bytes = cmds.bytes;
    for (uint64_t offset = 0, i = 0; i < header.ncmds; i++) {
        if (offset + sizeof(struct load_command) > header.sizeofcmds) break;
        const struct load_command *lc = (const void *)(bytes + offset);
        if (lc->cmdsize < sizeof(struct load_command) || offset + lc->cmdsize > header.sizeofcmds) break;
        if (lc->cmd == LC_UUID && lc->cmdsize >= sizeof(struct uuid_command))
            return [NSData dataWithBytes:((const struct uuid_command *)lc)->uuid length:sizeof(((struct uuid_command *)lc)->uuid)];
        offset += lc->cmdsize;
    }
    return nil;
}

static NSData *codeHashOnDisk(NSString *app) {
    SecStaticCodeRef code = NULL;
    NSData *cdhash = nil;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:app], kSecCSDefaultFlags, &code) == errSecSuccess
        && SecStaticCodeCheckValidity(code, kSecCSDoNotValidateResources, NULL) == errSecSuccess) {
        CFDictionaryRef info = NULL;
        if (SecCodeCopySigningInformation(code, kSecCSDefaultFlags, &info) == errSecSuccess)
            cdhash = ((__bridge NSDictionary *)info)[(__bridge NSString *)kSecCodeInfoUnique];
        if (info) CFRelease(info);
    }
    if (code) CFRelease(code);
    return cdhash;
}

static BOOL copyMatches(NSString *pristine, NSString *clone, struct stat *original) {
    NSString *executable = @"Contents/MacOS/Dia";
    NSString *origExe = [pristine stringByAppendingPathComponent:executable];
    NSString *cloneExe = [clone stringByAppendingPathComponent:executable];
    struct stat copy;
    if (stat(origExe.fileSystemRepresentation, original) != 0 || stat(cloneExe.fileSystemRepresentation, &copy) != 0 || !sameStat(original, &copy))
        return NO;

    NSDictionary *origInfo = [NSDictionary dictionaryWithContentsOfFile:[pristine stringByAppendingPathComponent:@"Contents/Info.plist"]];
    if (origInfo) {
        NSDictionary *cloneInfo = [NSDictionary dictionaryWithContentsOfFile:[clone stringByAppendingPathComponent:@"Contents/Info.plist"]];
        if (!cloneInfo) return NO;
        for (NSString *key in @[ @"CFBundleShortVersionString", @"CFBundleVersion" ]) {
            id expected = origInfo[key];
            if (expected && ![expected isEqual:cloneInfo[key]]) return NO;
        }
    }

    NSData *origUUID = machOUUID(origExe);
    if (origUUID) {
        NSData *cloneUUID = machOUUID(cloneExe);
        if (!cloneUUID || ![origUUID isEqualToData:cloneUUID]) return NO;
    }

    struct stat origRes, cloneRes;
    NSString *codeRes = @"Contents/_CodeSignature/CodeResources";
    if (stat([pristine stringByAppendingPathComponent:codeRes].fileSystemRepresentation, &origRes) == 0) {
        if (stat([clone stringByAppendingPathComponent:codeRes].fileSystemRepresentation, &cloneRes) != 0 || !sameStat(&origRes, &cloneRes))
            return NO;
    }

    NSData *origHash = codeHashOnDisk(pristine);
    if (origHash) {
        NSData *cloneHash = codeHashOnDisk(clone);
        if (!cloneHash || ![origHash isEqualToData:cloneHash]) return NO;
    }
    return YES;
}

static void stripQuarantine(NSString *path) {
    // Only strip it when present: macOS warns when a process changes an app it didn't make.
    if (getxattr(path.fileSystemRepresentation, "com.apple.quarantine", NULL, 0, 0, 0) >= 0)
        removexattr(path.fileSystemRepresentation, "com.apple.quarantine", 0);
}

static BOOL cloneBundle(NSString *from, NSString *to) {
    if (clonefile(from.fileSystemRepresentation, to.fileSystemRepresentation, 0) == 0) return YES;
    if (errno != EXDEV && errno != ENOTSUP) return NO;
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/ditto"];
    task.arguments = @[ from, to ];
    task.standardInput = task.standardOutput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:NULL]) return NO;
    [task waitUntilExit];
    return task.terminationStatus == 0;
}

static BOOL swapIntoPlace(NSString *fresh, NSString *clone) {
    const char *src = fresh.fileSystemRepresentation, *dst = clone.fileSystemRepresentation;
    struct stat info;
    if (lstat(dst, &info) != 0) return rename(src, dst) == 0;
    if (!S_ISDIR(info.st_mode)) return unlink(dst) == 0 && rename(src, dst) == 0;
    return renamex_np(src, dst, RENAME_SWAP) == 0
        || (errno == ENOTSUP && [NSFileManager.defaultManager removeItemAtPath:clone error:nil] && rename(src, dst) == 0);
}

// Its sandbox reads only apps under /Applications, hence the clone.
static NSString *applicationsCopyIn(NSString *copyFolder, NSString *pristine) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *clone = [copyFolder stringByAppendingPathComponent:@"Dia.app"];
    struct stat original;
    if (stat([pristine stringByAppendingPathComponent:@"Contents/MacOS/Dia"].fileSystemRepresentation, &original) != 0) return nil;
    if (![files createDirectoryAtPath:copyFolder withIntermediateDirectories:YES attributes:nil error:nil]) return nil;

    int lock = lockFolder(copyFolder);
    if (lock < 0) return nil;

    for (NSString *entry in [files contentsOfDirectoryAtPath:copyFolder error:nil])
        if ([entry hasPrefix:@"Dia.app."]) [files removeItemAtPath:[copyFolder stringByAppendingPathComponent:entry] error:nil];

    NSString *result = clone;
    if (!copyMatches(pristine, clone, &original)) {
        NSString *fresh = [clone stringByAppendingFormat:@".%d", getpid()];
        [files removeItemAtPath:fresh error:nil];
        BOOL cloned = cloneBundle(pristine, fresh);
        if (cloned) stripQuarantine(fresh);
        BOOL placed = cloned && swapIntoPlace(fresh, clone);
        [files removeItemAtPath:fresh error:nil];
        if (!placed) result = nil;
    }
    if (result) stripQuarantine(result);
    close(lock);
    return result;
}

pid_t DPStartHelperThroughOriginalWithFDs(NSString *home, NSString *helperPath, BOOL checksBrowser, const int fds[3], int argc, const char *argv[]) {
    static unsigned long launchSeq = 0;
    NSString *launches = [home stringByAppendingPathComponent:@"passwords-launch"];
    NSString *folder = [launches stringByAppendingPathComponent:[NSString stringWithFormat:@"%d-%lu", getpid(), ++launchSeq]], *problem = nil;
    NSString *socket = socketPath(folder, &problem);
    NSString *pristine = [home stringByAppendingPathComponent:@"pristine/Dia.app"];
    NSString *app = checksBrowser ? applicationsCopyIn(DPCopyFolder, pristine) : pristine;
    NSString *headless = app ? headlessApp(app) : nil;
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions : @0700 } error:nil];
    chmod(launches.fileSystemRepresentation, 0700);
    removeDeadLaunches(launches);
    NSDate *start = NSDate.date;
    int listener = socket ? listenAt(socket) : -1;
    if (listener < 0) logLine(home, problem ?: [NSString stringWithFormat:@"couldn't listen at %@", socket]);
    pid_t dia = listener >= 0 && app ? launchOriginal(headless ?: app, folder, socket) : 0;
    pid_t watcher = dia ? watchLaunch(dia, app, folder, socket) : 0;
    DPHelperLaunch launch = dia ? acceptSubprocess(listener, dia) : (DPHelperLaunch){ .phase = DPHelperLaunchExited };
    if (listener >= 0) {
        close(listener);
        unlink(socket.fileSystemRepresentation);
    }
    pid_t helper = 0;
    const char *reason = NULL;
    if (listener < 0) reason = "listener";
    else if (!app) reason = "no-app";
    else if (!dia) reason = "spawn";
    else if (launch.phase == DPHelperLaunchExited) reason = "dia-exited";
    else if (launch.phase == DPHelperLaunchWaiting) reason = "timeout";
    if (launch.phase == DPHelperLaunchAccepted) {
        int client = launch.accepted.socket;
        pid_t peer = launch.accepted.pid;
        if (!handOver(client, helperPath, fds, argc, argv)) reason = "handover";
        else if (!becameHelper(client, peer, helperPath)) reason = "exec";
        else helper = peer;
        close(client);
        if (!helper) kill(peer, SIGKILL);
    }
    if (helper && checksBrowser) usleep(kBrowserCheck);
    if (launch.browser) {
        kill(launch.browser, SIGKILL);
        while (waitpid(launch.browser, NULL, 0) < 0 && errno == EINTR) {}
        DPForgetApp(app);
        if (headless) DPForgetApp(headless);
    }
    if (watcher) {
        kill(watcher, SIGKILL);
        while (waitpid(watcher, NULL, 0) < 0 && errno == EINTR) {}
    }
    [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
    logLine(home, helper ? [NSString stringWithFormat:@"the original Dia started %@ in %.2f s", helperPath.lastPathComponent, -start.timeIntervalSinceNow]
                         : [NSString stringWithFormat:@"the original Dia didn't start %@ (%.2f s, %s)", helperPath.lastPathComponent, -start.timeIntervalSinceNow, reason ?: "unknown"]);
    return helper;
}

pid_t DPStartHelperThroughOriginal(NSString *home, NSString *helperPath, BOOL checksBrowser, int argc, const char *argv[]) {
    const int fds[3] = { STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO };
    return DPStartHelperThroughOriginalWithFDs(home, helperPath, checksBrowser, fds, argc, argv);
}
