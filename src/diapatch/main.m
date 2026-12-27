#import "AppIcon.h"
#import "BriefLanguage.h"
#import <AppKit/AppKit.h>
#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import "LaunchServices.h"
#import "Quarantine.h"
#import "Passkeys.h"
#import "Passwords.h"
#import "PasswordsParts.h"
#import "PasswordsPersist.h"
#import "TweakPrefs.h"
#include <dlfcn.h>
#include <libproc.h>
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#include <mach-o/loader.h>
#include <sys/clonefile.h>
#include <sys/file.h>
#include <sys/mount.h>
#include <sys/stat.h>

#define DYLIB "DiaPatches.dylib"
static NSString *const kFeedOrigin = @"https://releases.diabrowser.com/";
static NSString *const kFeed = @"https://releases.diabrowser.com/BoostBrowser-updates.xml";
static NSString *const kSparkle = @"http://www.andymatuschak.org/xml-namespaces/sparkle";
static NSString *const kLocalIdentity = @"DiaPatches Local Signing";
static NSString *const kTeam = @"S6N382Y83G";
static NSString *const kReleases = @"https://api.github.com/repos/thomplth/DiaTweaks/releases/latest";
static NSString *const kReleaseAsset = @"DiaTweaks.zip";
static NSString *const kReleaseSignature = @"DiaTweaks.zip.sig";
static NSString *const kReleaseSigner = @"diatweaks-release";
static NSString *const kAgent = @"com.diapatches.update";
static NSString *const kPrefsDomain = @"com.diapatches";
static NSString *const kCompare = @"https://api.github.com/repos/thomplth/DiaTweaks/compare";
static NSString *const kDiaReleaseNotes = @"https://www.diabrowser.com/release-notes/latest";

static NSString *gHome, *gApp, *gCache, *gPristine, *gStaged, *gReady;
static const char *gCommand;
static FILE *gLog;
static NSString *gFailure;

static BOOL emit(FILE *out, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);
static BOOL emit(FILE *out, NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    BOOL failure = out == stderr;
    if (failure) gFailure = line;
    if (gLog) {
        char stamp[20];
        time_t now = time(NULL);
        strftime(stamp, sizeof stamp, "%F %T", localtime(&now));
        fprintf(gLog, "%s %s[%d] %s%s\n", stamp, gCommand, getpid(), failure ? "error: " : "", line.UTF8String);
    }
    if (out) fprintf(out, "%s%s\n", failure ? "diapatch: " : "", line.UTF8String);
    return !failure;
}

#define note(...) emit(NULL, __VA_ARGS__)
#define say(...) emit(stdout, __VA_ARGS__)
#define fail(...) emit(stderr, __VA_ARGS__)

static NSString *env(const char *name) {
    const char *value = getenv(name);
    return value && *value ? @(value) : nil;
}

static NSString *trimmed(NSString *text) { return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }

static NSString *inHome(NSString *name) { return [gHome stringByAppendingPathComponent:name]; }

static BOOL exists(NSString *path) { return [NSFileManager.defaultManager fileExistsAtPath:path]; }

static BOOL inside(NSString *path, NSString *folder) { return [path hasPrefix:[folder stringByAppendingString:@"/"]]; }

static BOOL denied(int error) { return error == EACCES || error == EPERM; }

static BOOL onReadOnlyVolume(NSString *path) {
    struct statfs volume;
    return statfs(path.fileSystemRepresentation, &volume) == 0 && (volume.f_flags & MNT_RDONLY);
}

static BOOL ownedByOther(NSString *path) {
    struct stat info;
    return lstat(path.fileSystemRepresentation, &info) == 0 && info.st_uid != geteuid();
}

static NSString *unwritable(NSString *path) {
    NSString *target = path;
    for (NSString *root in @[ gHome, gCache ])
        if (inside(path, root) && exists(root)) target = root;
    while (target.length > 1 && !exists(target)) target = target.stringByDeletingLastPathComponent;
    if (!inside(target, NSHomeDirectory())) return [NSString stringWithFormat:@"your account can't write to %@; check its permissions and ownership", target];
    return [NSString stringWithFormat:@"your account can't write to %@, usually because DiaTweaks once ran with sudo; fix it with: sudo chown -R \"%@\" \"%@\"",
                                      target, NSUserName(), target];
}

static NSString *repairHint(void) {
    NSString *source = trimmed([NSString stringWithContentsOfFile:inHome(@"source-dir") encoding:NSUTF8StringEncoding error:NULL]);
    NSString *script = [(source.length ? source : @"~/DiaTweaks") stringByAppendingPathComponent:@"install.sh"];
    return [NSString stringWithFormat:@"run `diatweaks update` or %@", script.stringByAbbreviatingWithTildeInPath];
}

static NSString *offline(NSString *output) {
    NSString *text = trimmed(output);
    return text.length ? text : @"check your internet connection and try again";
}

static BOOL makeDir(NSString *path) {
    NSError *error;
    return [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:&error]
        || fail(@"cannot create %@: %@", path, error.code == NSFileWriteNoPermissionError ? unwritable(path) : error.localizedDescription);
}

static BOOL removeTree(NSString *path) {
    NSError *error;
    return [NSFileManager.defaultManager removeItemAtPath:path error:&error] || error.code == NSFileNoSuchFileError
        || fail(@"cannot remove %@: %@", path, error.localizedDescription);
}

static BOOL removeQuietly(NSString *path) {
    NSError *error;
    if ([NSFileManager.defaultManager removeItemAtPath:path error:&error] || error.code == NSFileNoSuchFileError) return YES;
    for (NSString *item in [NSFileManager.defaultManager enumeratorAtPath:path])
        [NSFileManager.defaultManager setAttributes:@{ NSFileImmutable : @NO } ofItemAtPath:[path stringByAppendingPathComponent:item] error:nil];
    return [NSFileManager.defaultManager removeItemAtPath:path error:nil];
}

// Unremovable leftovers (root-owned files) are set aside, or every later install would fail.
static BOOL emptyTrash(void) {
    NSString *trash = inHome(@".trash"), *aside = [trash stringByAppendingFormat:@"-%@", NSUUID.UUID.UUIDString];
    if (removeQuietly(trash)) return YES;
    if (rename(trash.fileSystemRepresentation, aside.fileSystemRepresentation) != 0) return fail(@"cannot remove %@: %s", trash, strerror(errno));
    note(@"cannot remove everything in %@, so it's set aside as %@", trash, aside.lastPathComponent);
    return YES;
}

static void removeSetAside(void) {
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:gHome error:nil])
        if ([name hasPrefix:@".trash-"]) removeQuietly(inHome(name));
}

// Rename to .trash first: a cut-short delete must not leave half a bundle where a whole one belongs.
static BOOL discard(NSString *path) {
    NSString *trash = inHome(@".trash");
    if (!emptyTrash()) return NO;
    if (rename(path.fileSystemRepresentation, trash.fileSystemRepresentation) == 0) return emptyTrash();
    if (errno == ENOENT) return YES;
    return errno == EXDEV ? removeTree(path) : fail(@"cannot remove %@: %s", path, strerror(errno));
}

static int runWithInput(NSArray<NSString *> *argv, NSString *input, NSString **output) {
    if (output) *output = nil;
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:argv[0]];
    task.arguments = [argv subarrayWithRange:NSMakeRange(1, argv.count - 1)];
    if (input) {
        task.standardInput = [NSFileHandle fileHandleForReadingAtPath:input];
        if (!task.standardInput) return -1;
    }
    NSPipe *pipe = NSPipe.pipe;
    task.standardInput = NSFileHandle.fileHandleWithNullDevice;
    task.standardOutput = task.standardError = pipe;
    dispatch_semaphore_t exited = dispatch_semaphore_create(0);
    // waitUntilExit polls, and returns about 65 ms after the child is gone.
    task.terminationHandler = ^(NSTask *_) { dispatch_semaphore_signal(exited); };
    if (![task launchAndReturnError:NULL]) return -1;
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    dispatch_semaphore_wait(exited, DISPATCH_TIME_FOREVER);
    if (output)
        *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
            ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] ?: @"";
    return task.terminationStatus;
}

static int run(NSArray<NSString *> *argv, NSString **output) { return runWithInput(argv, nil, output); }

static BOOL check(NSArray<NSString *> *argv) {
    NSString *output;
    int status = run(argv, &output);
    return status == 0
        || fail(@"%@ failed (%d): %@", argv[0].lastPathComponent, status, trimmed(output));
}

// Dia's feed server turns away some HTTP clients but accepts curl.
// file:// is only for the fixtures DIAPATCH_FEED, DIAPATCH_RELEASES and DIAPATCH_COMPARE point at, which only exist
// inside a test DIAPATCH_HOME; a URL read out of a feed's own JSON must never reach the local disk.
static NSArray<NSString *> *fetchArgv(NSString *url, int seconds, NSString *file) {
    NSMutableArray *argv = [@[ @"/usr/bin/curl", @"-fsSL", @"--proto", env("DIAPATCH_HOME") ? @"=https,file" : @"=https",
                               @"--proto-redir", @"=https", @"--max-time", @(seconds).stringValue, url ] mutableCopy];
    if (file) [argv addObjectsFromArray:@[ @"-o", file ]];
    return argv;
}

static int fetch(NSString *url, int seconds, NSString *file, NSString **output) {
    return run(fetchArgv(url, seconds, file), output);
}

// codesign --strict rejects the extended attributes Finder copies carry.
static BOOL clone(NSString *from, NSString *to) {
    BOOL copied = clonefile(from.fileSystemRepresentation, to.fileSystemRepresentation, 0) == 0
        || ((errno == EXDEV || errno == ENOTSUP) ? check(@[ @"/usr/bin/ditto", from, to ]) : fail(@"cannot clone %@ to %@: %s", from, to, strerror(errno)));
    return copied && check(@[ @"/usr/bin/xattr", @"-cr", to ]);
}

// Dia quarantines what it writes, so Gatekeeper would refuse the unnotarized diapatch it installs.
static BOOL unquarantine(NSString *path) {
    DPStripQuarantineTree(path);
    return YES;
}

static int place(NSString *from, NSString *to) {
    const char *source = from.fileSystemRepresentation, *target = to.fileSystemRepresentation;
    struct stat sourceInfo, targetInfo;
    if (lstat(source, &sourceInfo) != 0) return errno;
    if (lstat(target, &targetInfo) != 0) return rename(source, target) == 0 ? 0 : errno;
    // RENAME_SWAP rejects two different kinds, so a symlink is unlinked and renamed over instead.
    if (S_ISLNK(targetInfo.st_mode) && S_ISDIR(sourceInfo.st_mode))
        return unlink(target) == 0 ? (rename(source, target) == 0 ? 0 : errno) : errno;
    BOOL swap = S_ISDIR(sourceInfo.st_mode) || S_ISDIR(targetInfo.st_mode);
    return (swap ? renamex_np(source, target, RENAME_SWAP) : rename(source, target)) == 0 ? 0 : errno;
}

static sigset_t shield(void) {
    sigset_t signals, previous;
    sigemptyset(&signals);
    sigaddset(&signals, SIGINT);
    sigaddset(&signals, SIGTERM);
    sigaddset(&signals, SIGHUP);
    sigprocmask(SIG_BLOCK, &signals, &previous);
    return previous;
}

static NSString *moveProblem(NSString *from, NSString *to, int error) {
    NSString *dir = to.stringByDeletingLastPathComponent;
    BOOL dia = [to isEqualToString:gApp];
    if (dia && error == EROFS) return [NSString stringWithFormat:@"Dia is on a read-only volume (%@). Move Dia.app into /Applications first.", dir];
    if (!dia || !denied(error))
        return [NSString stringWithFormat:@"cannot move %@ to %@: %@", from, to, denied(error) ? unwritable(to) : @(strerror(error))];
    BOOL dirWritable = access(dir.fileSystemRepresentation, W_OK) == 0;
    if (dirWritable && !ownedByOther(to))
        return [NSString stringWithFormat:@"macOS stopped DiaTweaks from replacing %@. Allow your terminal app under System Settings > Privacy & Security > App Management, then try again.", to];
    return [NSString stringWithFormat:@"Cannot replace %@ because %@ isn't writable by your user account. Move Dia.app to ~/Applications, or fix ownership with: sudo chown -R \"%@\" \"%@\"",
                                      to, dirWritable ? to : dir, NSUserName(), to];
}

static BOOL moveBundle(NSString *from, NSString *to) {
    NSString *incoming = [to stringByAppendingString:@".incoming"];
    sigset_t previous = shield();
    int error = place(from, to);
    if (error == EXDEV) error = removeTree(incoming) && check(@[ @"/usr/bin/ditto", from, incoming ]) ? place(incoming, to) : -1;
    BOOL ok = !error && removeTree(incoming) && discard(from);
    if (error) removeTree(incoming);
    if (error > 0) fail(@"%@", moveProblem(from, to, error));
    sigprocmask(SIG_SETMASK, &previous, NULL);
    return ok;
}

static NSDictionary *infoOf(NSString *app) {
    return [NSDictionary dictionaryWithContentsOfURL:[NSURL fileURLWithPath:[app stringByAppendingPathComponent:@"Contents/Info.plist"]]
                                               error:NULL];
}

static NSString *buildOf(NSString *app) { return infoOf(app)[@"CFBundleVersion"]; }

static NSString *versionOf(NSString *app) {
    NSDictionary *info = infoOf(app);
    return info ? [NSString stringWithFormat:@"%@ (%@)", info[@"CFBundleShortVersionString"], info[@"CFBundleVersion"]] : nil;
}

static BOOL isPatched(NSString *app) { return [infoOf(app)[@"DiaPatches"] boolValue]; }

static BOOL claimsOfficial(NSString *app) {
    NSString *details;
    return run(@[ @"/usr/bin/codesign", @"-dv", app ], &details) == 0 && [details containsString:[NSString stringWithFormat:@"\nTeamIdentifier=%@\n", kTeam]];
}

typedef NS_ENUM(NSUInteger, DPDiaBuildResult) { DiaBuildReady, DiaBuildRetryable, DiaBuildRejected };

static DPDiaBuildResult signatureFailure(NSString *app, NSString *requirement) {
    SecStaticCodeRef code = NULL;
    SecRequirementRef required = NULL;
    OSStatus status = SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:app], kSecCSDefaultFlags, &code);
    if (status == errSecSuccess) {
        status = SecRequirementCreateWithString((__bridge CFStringRef)requirement, kSecCSDefaultFlags, &required);
        if (status == errSecSuccess)
            status = SecStaticCodeCheckValidity(code, kSecCSStrictValidate | kSecCSCheckNestedCode, required);
        if (required) CFRelease(required);
    }
    if (code) CFRelease(code);
    switch (status) {
        case errSecCSUnsigned:
        case errSecCSUnsignedNestedCode:
        case errSecCSSignatureFailed:
        case errSecCSSignatureInvalid:
        case errSecCSReqFailed:
            return DiaBuildRejected;
        default:
            return DiaBuildRetryable;
    }
}

static DPDiaBuildResult verifyOfficial(NSString *app, NSDictionary *info) {
    note(@"verifying %@", app);
    if (!info) return fail(@"cannot read %@/Contents/Info.plist", app), DiaBuildRetryable;
    if (![info[@"CFBundleIdentifier"] isEqual:@"company.thebrowser.dia"])
        return fail(@"%@ is not Dia", app), DiaBuildRejected;
    NSString *requirement = [NSString stringWithFormat:@"anchor apple generic and certificate leaf[subject.OU] = \"%@\"", kTeam];
    if (!check(@[ @"/usr/bin/codesign", @"--verify", @"--deep", @"--strict", @"-R", [@"=" stringByAppendingString:requirement], app ]))
        return signatureFailure(app, requirement);
    return check(@[ @"/usr/sbin/spctl", @"--assess", @"--type", @"execute", app ]) ? DiaBuildReady : DiaBuildRetryable;
}

static BOOL appRunning(void) {
    char root[PATH_MAX], path[PROC_PIDPATHINFO_MAXSIZE];
    if (!realpath(gApp.fileSystemRepresentation, root)) return NO;
    size_t rootLen = strlcat(root, "/", sizeof root);
    if (rootLen >= sizeof root) return NO;
    int listed = proc_listallpids(NULL, 0);
    int capacity = (listed > 0 ? listed : 0) + 64;
    pid_t *pids = calloc((size_t)capacity, sizeof *pids);
    if (!pids) return NO;
    int count = proc_listallpids(pids, capacity * (int)sizeof *pids);
    if (count > capacity) count = capacity;
    BOOL running = NO;
    for (int i = 0; i < count; i++) {
        if (proc_pidpath(pids[i], path, sizeof path) > 0 && strncmp(path, root, rootLen) == 0) {
            running = YES;
            break;
        }
    }
    free(pids);
    return running;
}

static void waitForQuit(pid_t pid) {
    note(@"waiting for %@ to quit", gApp);
    for (int i = 0; i < 240 && ((pid > 0 && kill(pid, 0) == 0) || appRunning()); i++) usleep(250000);
}

// Dia can cancel its own quit (a page's "Leave site?" prompt), and then nothing may change under it.
static BOOL quitCancelled(pid_t pid) { return pid > 0 && (kill(pid, 0) == 0 || errno == EPERM); }

static DPDiaBuildResult malformed(NSString *path) {
    fail(@"%@ has malformed load commands", path);
    return DiaBuildRejected;
}

static int writeAt(int fd, const void *bytes, size_t size, off_t offset) {
    ssize_t written = pwrite(fd, bytes, size, offset);
    return written == (ssize_t)size ? 0 : written < 0 ? errno : EIO;
}

static DPDiaBuildResult addLoadCommand(NSString *path, NSString *dylib) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0)
        return fail(@"cannot inspect %@: %s", path, strerror(errno)), DiaBuildRetryable;
    if (!S_ISREG(st.st_mode)) return fail(@"%@ is not a regular file", path), DiaBuildRejected;
    const char *name = dylib.fileSystemRepresentation;
    size_t nameLen = strlen(name);
    uint32_t size = (uint32_t)(sizeof(struct dylib_command) + nameLen + 8) & ~7u;
    uint64_t end = 0;
    uint32_t counts[2] = { 0, 0 };
    BOOL alreadyLoaded = NO;
    @autoreleasepool {
        NSError *error;
        NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:&error];
        if (!data) return fail(@"cannot read %@: %@", path, error.localizedDescription), DiaBuildRetryable;
        const uint8_t *bytes = data.bytes;
        const struct mach_header_64 *header = data.bytes;
        if (data.length < sizeof *header || header->magic != MH_MAGIC_64 || header->cputype != CPU_TYPE_ARM64)
            return fail(@"DiaTweaks requires Apple Silicon (arm64 Dia.app), and %@ isn't a thin arm64 executable", path), DiaBuildRejected;
        end = sizeof *header + (uint64_t)header->sizeofcmds;
        uint64_t firstSection = data.length;
        if (end > data.length) return malformed(path);
        for (uint64_t offset = sizeof *header, i = 0; i < header->ncmds; i++) {
            if (offset + sizeof(struct load_command) > end) return malformed(path);
            const struct load_command *lc = (const void *)(bytes + offset);
            if (lc->cmdsize < sizeof(struct load_command) || (lc->cmdsize & 7) != 0 || offset + lc->cmdsize > end)
                return malformed(path);
            if (lc->cmd == LC_LOAD_WEAK_DYLIB || lc->cmd == LC_LOAD_DYLIB) {
                if (lc->cmdsize < sizeof(struct dylib_command)) return malformed(path);
                const struct dylib_command *dc = (const void *)lc;
                uint32_t nameOff = dc->dylib.name.offset;
                if (nameOff < sizeof(struct dylib_command) || nameOff >= lc->cmdsize) return malformed(path);
                const char *existing = (const char *)lc + nameOff;
                size_t maxLen = lc->cmdsize - nameOff, existingLen = strnlen(existing, maxLen);
                if (existingLen == maxLen) return malformed(path);
                if (lc->cmd == LC_LOAD_WEAK_DYLIB && existingLen == nameLen && memcmp(existing, name, nameLen) == 0) alreadyLoaded = YES;
            } else if (lc->cmd == LC_SEGMENT_64) {
                if (lc->cmdsize < sizeof(struct segment_command_64)) return malformed(path);
                const struct segment_command_64 *segment = (const void *)lc;
                if (sizeof *segment + (uint64_t)segment->nsects * sizeof(struct section_64) > segment->cmdsize)
                    return malformed(path);
                if (!strncmp(segment->segname, SEG_TEXT, sizeof segment->segname)) {
                    const struct section_64 *sections = (const void *)(segment + 1);
                    for (uint32_t s = 0; s < segment->nsects; s++) {
                        uint32_t type = sections[s].flags & SECTION_TYPE;
                        if (sections[s].size && type != S_ZEROFILL && type != S_GB_ZEROFILL)
                            firstSection = MIN(firstSection, sections[s].offset);
                    }
                }
            }
            offset += lc->cmdsize;
        }
        if (alreadyLoaded) return DiaBuildReady;
        BOOL room = header->ncmds < UINT32_MAX && header->sizeofcmds <= UINT32_MAX - size && end + size <= firstSection;
        for (uint64_t i = end; room && i < end + size; i++) room = !bytes[i];
        if (!room) return fail(@"%@ has no room for another load command", path), DiaBuildRejected;
        counts[0] = header->ncmds + 1;
        counts[1] = header->sizeofcmds + size;
    }
    NSMutableData *command = [NSMutableData dataWithLength:size];
    *(struct dylib_command *)command.mutableBytes = (struct dylib_command){
        .cmd = LC_LOAD_WEAK_DYLIB, .cmdsize = size,
        .dylib = { .name.offset = sizeof(struct dylib_command), .timestamp = 2, .current_version = 0x10000,
                   .compatibility_version = 0x10000 },
    };
    memcpy((char *)command.mutableBytes + sizeof(struct dylib_command), name, nameLen + 1);
    // Patch a sibling copy and rename into place so a mapped Mach-O is never mutated in place.
    NSString *tmp = [path stringByAppendingString:@".tmp"];
    const char *src = path.fileSystemRepresentation, *dst = tmp.fileSystemRepresentation;
    unlink(dst);
    BOOL copied = clonefile(src, dst, 0) == 0
        || ((errno == EXDEV || errno == ENOTSUP) && [NSFileManager.defaultManager copyItemAtPath:path toPath:tmp error:NULL]);
    if (!copied) return fail(@"cannot copy %@: %s", path, strerror(errno)), DiaBuildRetryable;
    int fd = open(dst, O_WRONLY | O_CLOEXEC);
    int error = fd < 0 ? errno : writeAt(fd, command.bytes, size, (off_t)end);
    if (!error) error = writeAt(fd, counts, sizeof counts, offsetof(struct mach_header_64, ncmds));
    if (fd >= 0 && close(fd) != 0 && !error) error = errno;
    if (!error && rename(dst, src) != 0) error = errno;
    if (!error) return DiaBuildReady;
    unlink(dst);
    return fail(@"cannot write %@: %s", path, strerror(error)), DiaBuildRetryable;
}

static NSData *cdhashOf(NSString *path);

static BOOL configureInfo(NSString *app) {
    NSURL *url = [NSURL fileURLWithPath:[app stringByAppendingPathComponent:@"Contents/Info.plist"]];
    NSError *error;
    NSMutableDictionary *info = [[NSMutableDictionary alloc] initWithContentsOfURL:url error:&error];
    if (!info) return fail(@"cannot read %@: %@", url.path, error.localizedDescription);
    info[@"SUEnableAutomaticChecks"] = info[@"SUAutomaticallyUpdate"] = @NO;
    info[@"DiaPatches"] = @YES;
    info[DPDiapatchKey] = cdhashOf(inHome(@"bin/diapatch"));
    [info removeObjectForKey:@"SUFeedURL"];
    return [info writeToURL:url error:&error] || fail(@"cannot update %@: %@", url.path, error.localizedDescription);
}

// asked stays NO when security couldn't answer at all, so a locked keychain is never taken for "no identity yet".
static NSString *localIdentity(NSString *keychain, BOOL *asked) {
    NSString *list;
    int status = run(@[ @"/usr/bin/security", @"find-identity", @"-p", @"codesigning", keychain ], &list);
    if (asked) *asked = status == 0;
    if (status != 0 || !list.length) return nil;
    static NSRegularExpression *pattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pattern = [NSRegularExpression regularExpressionWithPattern:@"([0-9A-F]{40}) \"DiaPatches Local Signing\"" options:0 error:NULL];
    });
    NSTextCheckingResult *match = [pattern firstMatchInString:list options:0 range:NSMakeRange(0, list.length)];
    return match ? [list substringWithRange:[match rangeAtIndex:1]] : nil;
}

static NSString *createLocalIdentity(NSString *keychain) {
    note(@"creating the signing identity \"%@\" in %@", kLocalIdentity, keychain);
    char dirTemplate[PATH_MAX];
    snprintf(dirTemplate, sizeof dirTemplate, "%sdiapatch-identity.XXXXXX", NSTemporaryDirectory().fileSystemRepresentation);
    if (!mkdtemp(dirTemplate)) return fail(@"cannot create a folder for the signing identity: %s", strerror(errno)), nil;
    NSString *dir = @(dirTemplate);
    NSString *config = [dir stringByAppendingPathComponent:@"req.cnf"], *key = [dir stringByAppendingPathComponent:@"key.pem"],
             *cert = [dir stringByAppendingPathComponent:@"cert.pem"], *p12 = [dir stringByAppendingPathComponent:@"id.p12"];
    NSString *request = @"[req]\ndistinguished_name = dn\nprompt = no\nx509_extensions = ext\n[dn]\nCN = DiaPatches Local Signing\n"
                        @"[ext]\nbasicConstraints = critical,CA:FALSE\nkeyUsage = critical,digitalSignature\n"
                        @"extendedKeyUsage = critical,codeSigning\nsubjectKeyIdentifier = hash\n";
    NSString *password = [NSString stringWithFormat:@"pass:%@", NSUUID.UUID.UUIDString];
    // The key is unencrypted only inside the mkdtemp folder, which no other user can open, until the keychain holds it.
    BOOL ok = [request writeToFile:config atomically:NO encoding:NSUTF8StringEncoding error:NULL]
        && check(@[ @"/usr/bin/openssl", @"req", @"-x509", @"-new", @"-newkey", @"rsa:2048", @"-nodes", @"-sha256", @"-days", @"7300",
                    @"-config", config, @"-keyout", key, @"-out", cert ])
        && check(@[ @"/usr/bin/openssl", @"pkcs12", @"-export", @"-inkey", key, @"-in", cert, @"-name", kLocalIdentity,
                    @"-passout", password, @"-out", p12 ])
        && check(@[ @"/usr/bin/security", @"import", p12, @"-k", keychain, @"-f", @"pkcs12", @"-P", [password substringFromIndex:5], @"-T",
                    @"/usr/bin/codesign" ]);
    removeTree(dir);
    return ok ? localIdentity(keychain, NULL) : nil;
}

// Macs upgraded from before Sierra can still keep the login keychain as login.keychain.
static NSString *firstKeychain(NSString *reported, NSString *folder) {
    NSString *named = [reported stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\" \t\r\n"]];
    for (NSString *path in @[ named ?: @"", [folder stringByAppendingPathComponent:@"login.keychain-db"], [folder stringByAppendingPathComponent:@"login.keychain"] ])
        if (path.length && exists(path)) return path;
    return nil;
}

static NSString *loginKeychain(void) {
    NSString *reported;
    run(@[ @"/usr/bin/security", @"default-keychain", @"-d", @"user" ], &reported);
    return firstKeychain(reported, [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Keychains"]);
}

static NSArray<NSString *> *signer(void) {
    NSString *identity = env("DIAPATCH_IDENTITY") ?: trimmed([NSString stringWithContentsOfFile:inHome(@"identity") encoding:NSUTF8StringEncoding error:NULL]);
    if (identity.length) return @[ identity ];
    NSString *keychain = loginKeychain();
    BOOL asked = NO;
    identity = keychain ? localIdentity(keychain, &asked) ?: (asked ? createLocalIdentity(keychain) : nil) : nil;
    if (identity) return @[ identity, @"--keychain", keychain ];
    say(@"warning: signing ad hoc because %@, so Dia will ask for keychain access and screen sharing again after every update",
        keychain ? @"DiaTweaks couldn't add its signing certificate to your login keychain (unlock it in Keychain Access if it's locked)"
                 : @"there's no login keychain to keep a signing certificate in");
    return @[ @"-" ];
}

static NSData *cdhashOf(NSString *path) {
    SecStaticCodeRef code = NULL;
    CFDictionaryRef info = NULL;
    NSData *cdhash = nil;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:path], kSecCSDefaultFlags, &code) == errSecSuccess
        && SecStaticCodeCheckValidity(code, kSecCSStrictValidate, NULL) == errSecSuccess
        && SecCodeCopySigningInformation(code, kSecCSDefaultFlags, &info) == errSecSuccess)
        cdhash = ((__bridge NSDictionary *)info)[(__bridge NSString *)kSecCodeInfoUnique];
    if (info) CFRelease(info);
    if (code) CFRelease(code);
    return cdhash;
}

static NSDictionary *entitlementsOf(NSString *app) {
    SecStaticCodeRef code = NULL;
    CFDictionaryRef info = NULL;
    NSDictionary *entitlements = nil;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:app], kSecCSDefaultFlags, &code) == errSecSuccess
        && SecCodeCopySigningInformation(code, kSecCSSigningInformation, &info) == errSecSuccess)
        entitlements = ((__bridge NSDictionary *)info)[(__bridge NSString *)kSecCodeInfoEntitlementsDict];
    if (info) CFRelease(info);
    if (code) CFRelease(code);
    return entitlements;
}

// Entitlements outside com.apple.security.* need The Browser Company's provisioning profile, and AMFI kills an app that
// claims them without one. The patched Dia keeps hardened runtime, so it only gives up library validation, which it needs
// to load The Browser Company's frameworks; the library constraint narrows what it can load back down.
static NSDictionary *patchedEntitlements(NSString *official) {
    NSSet *weakening = [NSSet setWithArray:@[
        @"com.apple.security.application-groups", @"com.apple.security.get-task-allow", @"com.apple.security.cs.debugger",
        @"com.apple.security.cs.allow-dyld-environment-variables",
    ]];
    NSMutableDictionary *granted = [NSMutableDictionary dictionary];
    [entitlementsOf(official) enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, BOOL *stop) {
        if ([key hasPrefix:@"com.apple.security."] && ![weakening containsObject:key]) granted[key] = value;
    }];
    granted[@"com.apple.security.cs.disable-library-validation"] = @YES;
    return granted;
}

// Without library validation any signed library could load into Dia. This lets in only macOS, The Browser Company's
// own frameworks and this exact build of the dylib, so swapping the dylib or a framework needs a new signature.
static NSDictionary *libraryConstraint(NSData *dylib) {
    return @{ @"$or" : @{ @"validation-category" : @1, @"team-identifier" : kTeam, @"cdhash" : dylib } };
}

static BOOL sign(NSString *app, NSString *official, NSData *dylib) {
    NSArray *codesign = [@[ @"/usr/bin/codesign", @"--force", @"--timestamp=none", @"--options", @"runtime", @"--sign" ] arrayByAddingObjectsFromArray:signer()];
    char dirTemplate[PATH_MAX];
    snprintf(dirTemplate, sizeof dirTemplate, "%sdiapatch-sign.XXXXXX", NSTemporaryDirectory().fileSystemRepresentation);
    if (!mkdtemp(dirTemplate)) return fail(@"cannot create a folder for signing: %s", strerror(errno));
    NSString *dir = @(dirTemplate);
    NSURL *entitlements = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"entitlements.plist"]];
    NSURL *constraint = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:@"library-constraint.plist"]];
    BOOL ok = ([patchedEntitlements(official) writeToURL:entitlements error:NULL] || fail(@"cannot write %@", entitlements.path))
        && ([libraryConstraint(dylib) writeToURL:constraint error:NULL] || fail(@"cannot write %@", constraint.path))
        && check([codesign arrayByAddingObjectsFromArray:@[ @"--entitlements", entitlements.path, @"--library-constraint", constraint.path, app ]]);
    removeTree(dir);
    if (ok) note(@"signed %@ with %@", app, codesign[6]);
    return ok;
}

// ready records the inode, which renames keep: a bundle a stopped apply swapped into staged/ never installs.
static NSString *stagedID(void) {
    struct stat info;
    return lstat(gStaged.fileSystemRepresentation, &info) == 0 ? @(info.st_ino).stringValue : nil;
}

typedef NS_ENUM(NSUInteger, DPDiaStage) { DiaStageAbsent, DiaStageIncomplete, DiaStageReady };

static NSString *stashedDiaMarker(void) { return inHome(@"staged/.ready.restore"); }

static BOOL restoreHasParkedUpdates(void) {
    return exists(inHome(@".restore-staged")) || exists(stashedDiaMarker())
        || exists(inHome(@"staged/DiaTweaks/.release.plist.restore"));
}

static DPDiaStage diaStage(void) {
    NSString *inode = stagedID();
    if (!inode) return DiaStageAbsent;
    NSString *recorded = [NSString stringWithContentsOfFile:gReady encoding:NSUTF8StringEncoding error:NULL];
    return [[recorded stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqualToString:inode]
        ? DiaStageReady : DiaStageIncomplete;
}

static BOOL stagedReady(void) { return diaStage() == DiaStageReady; }

static BOOL clearDiaMarkers(void) { return removeTree(gReady) && removeTree(stashedDiaMarker()); }

static BOOL unstage(void) { return discard(gStaged) && clearDiaMarkers(); }

static BOOL switchIcon(void) {
    NSString *problem = DPSwitchIcon(gApp, gHome);
    if (isPatched(gApp)) unquarantine(gApp);  // under Dia, the icon files and the new signature are written quarantined
    return !problem || fail(@"%@", problem);
}

static BOOL noteIcon(NSString *outcome) {
    if ([outcome hasPrefix:@"kept "]) say(@"warning: %@", outcome);
    else if (outcome) note(@"%@", outcome);
    return YES;
}

static NSString *buildingDia(void) { return [gStaged stringByAppendingString:@".building"]; }

static BOOL writeStagedReady(void) {
    return removeTree(stashedDiaMarker())
        && ([stagedID() writeToFile:gReady atomically:YES encoding:NSUTF8StringEncoding error:NULL] || fail(@"cannot write %@", gReady));
}

static DPDiaBuildResult buildCandidate(NSString *source, NSString *work) {
    NSDictionary *info = infoOf(source);
    NSString *executable = info[@"CFBundleExecutable"], *dylib = inHome(@DYLIB);
    if (!info)
        return fail(@"no official Dia at %@; reinstall Dia from https://www.diabrowser.com", source), DiaBuildRetryable;
    if (![executable isKindOfClass:NSString.class] || !executable.length)
        return fail(@"Dia at %@ has no executable in Info.plist", source), DiaBuildRejected;
    if (!exists(dylib))
        return fail(@"%@ is missing; %@ to put it back", dylib, repairHint()), DiaBuildRetryable;
    NSData *dylibHash = cdhashOf(dylib);
    if (!dylibHash)
        return fail(@"%@ isn't validly signed; %@ to put it back", dylib, repairHint()), DiaBuildRetryable;
    note(@"building patched Dia %@", versionOf(source));
    NSString *contents = [work stringByAppendingPathComponent:@"Contents"];
    if (!(removeTree(work) && makeDir(gStaged.stringByDeletingLastPathComponent) && clone(source, work)))
        return DiaBuildRetryable;
    DPDiaBuildResult patched = addLoadCommand([contents stringByAppendingPathComponent:[@"MacOS" stringByAppendingPathComponent:executable]], dylib);
    if (patched != DiaBuildReady) return patched;
    BOOL signedBundle = configureInfo(work) && removeTree([contents stringByAppendingPathComponent:@"embedded.provisionprofile"])
        && noteIcon(DPPrepareIcons(work, gApp, gHome)) && noteIcon(DPPrepareBriefLanguage(work, gHome)) && sign(work, source, dylibHash)
        // Under Dia, what this patches and codesign rewrites is quarantined again, so Gatekeeper would block the patched Dia.
        && unquarantine(work);
    return signedBundle ? DiaBuildReady : DiaBuildRetryable;
}

static BOOL build(NSString *source) {
    NSString *work = buildingDia();
    BOOL ok = buildCandidate(source, work) == DiaBuildReady && moveBundle(work, gStaged);
    if (!ok) {
        removeTree(work);
        return NO;
    }
    DPForgetApp(gStaged);
    return writeStagedReady();
}

@interface Release : NSObject
@property(nonatomic, copy) NSString *build, *version, *url, *channel, *minimumOS;
@property(nonatomic) long long size;
@end

@implementation Release
@end

static BOOL parseUint64(NSString *part, uint64_t *value) {
    if (!part.length) return NO;
    const char *s = part.UTF8String;
    for (const char *p = s; *p; p++) if (*p < '0' || *p > '9') return NO;
    errno = 0;
    char *end = NULL;
    unsigned long long parsed = strtoull(s, &end, 10);
    if (errno || !end || *end) return NO;
    *value = (uint64_t)parsed;
    return YES;
}

static BOOL newer(NSString *a, NSString *b) {
    if (!a.length) return NO;
    if (!b.length) return YES;
    NSArray<NSString *> *pa = [a componentsSeparatedByString:@"."], *pb = [b componentsSeparatedByString:@"."];
    NSUInteger count = MAX(pa.count, pb.count);
    for (NSUInteger i = 0; i < count; i++) {
        NSString *sa = i < pa.count ? pa[i] : @"0", *sb = i < pb.count ? pb[i] : @"0";
        uint64_t va = 0, vb = 0;
        if (parseUint64(sa, &va) && parseUint64(sb, &vb)) {
            if (va != vb) return va > vb;
        } else {
            NSComparisonResult cmp = [sa compare:sb options:NSNumericSearch];
            if (cmp != NSOrderedSame) return cmp == NSOrderedDescending;
        }
    }
    return NO;
}

static NSString *sparkle(NSXMLElement *item, NSXMLElement *enclosure, NSString *name) {
    NSString *value = [enclosure attributeForLocalName:name URI:kSparkle].stringValue
        ?: [item elementsForLocalName:name URI:kSparkle].firstObject.stringValue;
    value = trimmed(value);
    return value.length ? value : nil;
}

static NSArray<Release *> *releasesIn(NSXMLDocument *feed) {
    NSMutableArray<Release *> *releases = [NSMutableArray array];
    for (NSXMLElement *item in [feed nodesForXPath:@"/rss/channel/item" error:NULL]) {
        NSXMLElement *enclosure = [item nodesForXPath:@"enclosure[@url and not(@*[local-name()='deltaFrom'])]" error:NULL].firstObject;
        Release *release = [Release new];
        release.url = [enclosure attributeForName:@"url"].stringValue;
        release.build = sparkle(item, enclosure, @"version");
        release.channel = sparkle(item, nil, @"channel");
        release.minimumOS = sparkle(item, nil, @"minimumSystemVersion");
        release.size = [enclosure attributeForName:@"length"].stringValue.longLongValue;
        NSString *shortVersion = sparkle(item, enclosure, @"shortVersionString") ?: @"?";
        NSString *suffix = [NSString stringWithFormat:@" (%@)", release.build];
        release.version = [shortVersion hasSuffix:suffix] ? shortVersion : [shortVersion stringByAppendingString:suffix];
        if (release.url && release.build) [releases addObject:release];
    }
    return releases;
}

static Release *offer(NSArray<Release *> *releases) {
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    NSString *system = [NSString stringWithFormat:@"%ld.%ld.%ld", os.majorVersion, os.minorVersion, os.patchVersion];
    Release *best;
    for (Release *release in releases)
        if (!release.channel && !newer(release.minimumOS, system) && (!best || newer(release.build, best.build))) best = release;
    return best;
}

static NSString *diaFeed(void) {
    // Any process of this user can write com.diapatches, and a feed served elsewhere could hold Dia back from its fixes.
    NSString *saved = DPPref(@"diaFeed");
    BOOL official = [saved isKindOfClass:NSString.class] && [saved hasPrefix:kFeedOrigin];
    return env("DIAPATCH_FEED") ?: (official ? saved : nil) ?: infoOf(gPristine)[@"SUFeedURL"] ?: kFeed;
}

// Settings asks about updates every time it opens, and `diatweaks update-dia` asks twice in a row.
static const NSTimeInterval kFeedCacheAge = 300;
// A check someone asked for (update, self-update, check --fresh) always asks again; the saved answer is for Dia's own background checks.
static BOOL gFresh;

static NSString *feedCachePath(void) { return [gCache stringByAppendingPathComponent:@"feed.plist"]; }

static NSString *cachedFeed(NSString *url) {
    if ([url hasPrefix:@"file:"]) return nil;
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:feedCachePath()];
    NSDate *savedAt = saved[@"saved"];
    if (![saved[@"url"] isEqual:url] || ![saved[@"text"] isKindOfClass:NSString.class] || ![savedAt isKindOfClass:NSDate.class]) return nil;
    return !gFresh && -savedAt.timeIntervalSinceNow < kFeedCacheAge ? saved[@"text"] : nil;
}

static void rememberFeed(NSString *url, NSString *text) {
    if (!gCache || [url hasPrefix:@"file:"]) return;
    [NSFileManager.defaultManager createDirectoryAtPath:gCache withIntermediateDirectories:YES attributes:nil error:NULL];
    [@{ @"url" : url, @"text" : text, @"saved" : NSDate.date } writeToFile:feedCachePath() atomically:YES];
}

static Release *latest(int seconds, NSString **channel, NSString **problem) {
    NSString *url = diaFeed(), *output = cachedFeed(url);
    NSError *error;
    BOOL cached = output != nil, fetched = cached;
    *channel = [url containsString:@"/release-candidate/"] ? @"Early Birds" : nil;
    if (!fetched) fetched = fetch(url, seconds, nil, &output) == 0 && output.length;
    NSXMLDocument *feed = fetched ? [[NSXMLDocument alloc] initWithXMLString:output options:0 error:&error] : nil;
    if (feed && !cached) rememberFeed(url, output);
    Release *release = offer(releasesIn(feed));
    if (!release)
        *problem = [NSString stringWithFormat:@"no update from %@: %@", url,
                                              feed ? @"nothing for this Mac" : error.localizedDescription ?: trimmed(output) ?: @"empty response"];
    return release;
}

static NSString *gStagedTweaks;

static NSDictionary *installedRelease(void) { return [NSDictionary dictionaryWithContentsOfFile:inHome(@"release.plist")]; }
typedef NS_ENUM(NSUInteger, DPTweaksStagePhase) {
    TweaksStageAbsent, TweaksStageBuilding, TweaksStageReady, TweaksStageApplying, TweaksStageFinished, TweaksStageIncomplete,
};

typedef struct {
    DPTweaksStagePhase phase;
    NSString *releasePath;
    NSDictionary *release;
    NSDictionary<NSString *, NSNumber *> *inodes;
} DPTweaksStage;

static DPTweaksStage readTweaksStage(void) {
    NSString *marker = [gStagedTweaks stringByAppendingPathComponent:@"release.plist"];
    NSString *applying = [gStagedTweaks stringByAppendingPathComponent:@".applying"];
    if (exists(marker)) {
        NSDictionary *release = [NSDictionary dictionaryWithContentsOfFile:marker];
        NSString *tag = release[@"tag"];
        if (exists(applying))
            return (DPTweaksStage){ TweaksStageApplying, marker, release, [NSDictionary dictionaryWithContentsOfFile:applying] };
        if ([tag isKindOfClass:NSString.class] && tag.length)
            return (DPTweaksStage){ .phase = TweaksStageReady, .releasePath = marker, .release = release };
        return (DPTweaksStage){ .phase = TweaksStageIncomplete };
    }
    if (exists(applying)) return (DPTweaksStage){ .phase = TweaksStageFinished };
    if (exists([gStagedTweaks stringByAppendingString:@".building"])) return (DPTweaksStage){ .phase = TweaksStageBuilding };
    return (DPTweaksStage){ .phase = exists(gStagedTweaks) ? TweaksStageIncomplete : TweaksStageAbsent };
}

static NSDictionary *stagedRelease(void) { return readTweaksStage().release; }

static NSDictionary<NSString *, NSString *> *tweaksTargets(void) {
    return @{ @"diapatch" : inHome(@"bin/diapatch"), @"diatweaks" : inHome(@"bin/diatweaks"), @DYLIB : inHome(@DYLIB),
              @"patches.json" : inHome(@"patches.json"), @"app-icons" : inHome(@"app-icons") };
}

static NSString *sha256(NSString *file) {
    NSData *data = [NSData dataWithContentsOfFile:file options:NSDataReadingMappedIfSafe error:NULL];
    if (!data) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", digest[i]];
    return [@"sha256:" stringByAppendingString:hex];
}

static NSDictionary *jsonObject(NSString *text) {
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    id object = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    return [object isKindOfClass:NSDictionary.class] ? object : nil;
}

static NSDictionary *latestTweaks(int seconds, NSString **problem) {
    NSString *url = env("DIAPATCH_RELEASES") ?: kReleases, *output;
    if (fetch(url, seconds, nil, &output) != 0) {
        *problem = [NSString stringWithFormat:@"cannot reach %@: %@", url, offline(output)];
        return nil;
    }
    NSDictionary *release = jsonObject(output);
    NSArray *assets = [release[@"assets"] isKindOfClass:NSArray.class] ? release[@"assets"] : nil;
    NSDictionary *asset, *signature;
    for (id candidate in assets) {
        if (![candidate isKindOfClass:NSDictionary.class]) continue;
        if ([candidate[@"name"] isEqual:kReleaseAsset]) asset = candidate;
        if ([candidate[@"name"] isEqual:kReleaseSignature]) signature = candidate;
    }
    NSString *digest = asset[@"digest"], *downloadURL = asset[@"browser_download_url"], *tag = release[@"tag_name"];
    if (![digest isKindOfClass:NSString.class] || ![digest hasPrefix:@"sha256:"] || ![tag isKindOfClass:NSString.class]
        || ![downloadURL isKindOfClass:NSString.class] || !downloadURL.length || ![signature[@"browser_download_url"] isKindOfClass:NSString.class]) {
        *problem = [NSString stringWithFormat:@"no signed %@ in the latest DiaTweaks release", kReleaseAsset];
        return nil;
    }
    NSNumber *size = [asset[@"size"] isKindOfClass:NSNumber.class] ? asset[@"size"] : @0;
    NSString *notes = [release[@"html_url"] isKindOfClass:NSString.class] ? release[@"html_url"] : @"";
    return @{ @"tag" : tag, @"digest" : digest, @"size" : size, @"releaseNotes" : notes, @"url" : downloadURL,
              @"signatureURL" : signature[@"browser_download_url"] };
}

static NSString *sourceCommit(void) {
    if (installedRelease()[@"tag"]) return nil;
#ifdef DIATWEAKS_COMMIT
    NSString *commit = env("DIAPATCH_COMMIT") ?: @DIATWEAKS_COMMIT;
#else
    NSString *commit = env("DIAPATCH_COMMIT");
#endif
    if (commit.length < 7 || commit.length > 40) return nil;
    for (NSUInteger i = 0; i < commit.length; i++) {
        unichar c = [commit characterAtIndex:i];
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return nil;
    }
    return commit;
}

static NSString *sourceNotOlder(NSDictionary *latest) {
    NSString *commit = sourceCommit();
    if (!commit || ![latest[@"tag"] isKindOfClass:NSString.class]) return nil;
    NSString *base = env("DIAPATCH_COMPARE") ?: kCompare, *output;
    NSString *tag = [latest[@"tag"] stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    // Without per_page the answer lists every commit and file between the two.
    NSString *url = [NSString stringWithFormat:@"%@/%@...%@%@", base, tag, commit, [base hasPrefix:@"https:"] ? @"?per_page=1" : @""];
    if (fetch(url, 10, nil, &output) != 0) return nil;
    return [@[ @"ahead", @"identical" ] containsObject:jsonObject(output)[@"status"]] ? [commit substringToIndex:7] : nil;
}

static BOOL tweaksInstalled(NSDictionary *latest) {
    if (![installedRelease()[@"digest"] isEqual:latest[@"digest"]]) return NO;
    for (NSString *path in tweaksTargets().allValues)
        if (!exists(path)) return NO;
    return YES;
}

// GitHub's digest only shows the download arrived intact. The signature shows a release key made it, so taking over the
// repository or its CI isn't enough to put code into Dia.
static BOOL verifyReleaseSignature(NSString *zip, NSString *signature, NSString *work) {
    unsigned long size = 0;
    const uint8_t *bytes = getsectiondata(&_mh_execute_header, "__TEXT", "__signers", &size);
    NSString *signers = [work stringByAppendingPathComponent:@"allowed_signers"], *output;
    if (!bytes || !size || ![[NSData dataWithBytes:bytes length:size] writeToFile:signers atomically:YES])
        return fail(@"this diapatch has no release keys to check DiaTweaks downloads with");
    int status = runWithInput(@[ @"/usr/bin/ssh-keygen", @"-Y", @"verify", @"-f", signers, @"-I", kReleaseSigner, @"-n", kReleaseSigner,
                                 @"-s", signature ], zip, &output);
    return status == 0
        || fail(@"the DiaTweaks download isn't signed with a release key: %@",
                [output stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
}

static BOOL tweaksDiffer(NSDictionary *latest) {
    return latest && !tweaksInstalled(latest) && ![stagedRelease()[@"digest"] isEqual:latest[@"digest"]];
}

static BOOL tweaksAvailable(NSDictionary *latest) { return tweaksDiffer(latest) && !sourceNotOlder(latest); }

// Quarantined files stop the dylib and the unnotarized binaries here from loading, and Dia from opening. Files come in
// quarantined from a browser download or from anything written by a process Dia started, and codesign and ditto keep it.
// Dia itself is only touched once it's the patched one: the official Dia is notarized, so the mark does no harm there.
static BOOL quarantinedFiles(NSString **where) {
    NSMutableArray<NSString *> *roots = [NSMutableArray arrayWithObject:gHome];
    if (isPatched(gApp)) [roots addObject:gApp];
    for (NSString *root in roots)
        if (DPTreeHasQuarantine(root)) {
            if (where) *where = root;
            return YES;
        }
    return NO;
}

// The "Not Opened" alert for a marked DiaPatches.dylib has a Move to Bin button; this puts the dylib back.
// A test DIAPATCH_HOME never reaches into the real Bin.
static void restoreDylib(void) {
    NSString *dylib = inHome(@DYLIB), *trash = env("DIAPATCH_TRASH") ?: (env("DIAPATCH_HOME") ? nil : [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"]);
    if (!exists(dylib) && trash && DPRestoreFromTrash(trash, dylib)) say(@"put DiaPatches.dylib back from the Bin");
}

static BOOL repairQuarantine(void) {
    restoreDylib();
    NSString *where;
    if (!quarantinedFiles(&where)) return YES;
    NSUInteger count = DPStripQuarantineTree(gHome);
    if (isPatched(gApp)) count += DPStripQuarantineTree(gApp);
    BOOL clean = !quarantinedFiles(&where);
    say(@"%@ the macOS download mark from %lu files", clean ? @"removed" : @"removed some of", (unsigned long)count);
    return clean || fail(@"macOS wouldn't let DiaTweaks clear the mark from %@; run: xattr -dr com.apple.quarantine \"%@\"", where, where);
}

static NSString *versionNumber(NSString *tag) { return [tag hasPrefix:@"v"] ? [tag substringFromIndex:1] : tag; }

static BOOL stageTweaks(void) {
    DPTweaksStage stage = readTweaksStage();
    if (stage.phase == TweaksStageApplying) {
        NSString *tag = stage.release[@"tag"];
        return tag ? say(@"DiaTweaks %@ is ready to finish installing", tag) : fail(@"cannot read the staged DiaTweaks release");
    }
    NSString *problem, *output;
    NSDictionary *latest = latestTweaks(30, &problem);
    if (!latest) return fail(@"%@", problem);
    if ([stage.release[@"digest"] isEqual:latest[@"digest"]]) return say(@"DiaTweaks %@ is ready to install", latest[@"tag"]);
    if (!tweaksDiffer(latest)) return say(@"DiaTweaks %@ is up to date", latest[@"tag"]);
    NSString *source = sourceNotOlder(latest);
    if (source) return say(@"DiaTweaks %@ is older than the source build %@ installed, so it isn't offered", latest[@"tag"], source);

    NSString *installed = installedRelease()[@"tag"];
    if (installed && !newer(versionNumber(latest[@"tag"]), versionNumber(installed)))
        return fail(@"the latest DiaTweaks release, %@, isn't newer than the installed %@", latest[@"tag"], installed);

    NSString *work = [gCache stringByAppendingPathComponent:@"release"], *zip = [work stringByAppendingPathComponent:kReleaseAsset];
    NSString *signature = [work stringByAppendingPathComponent:kReleaseSignature];
    NSString *building = [gStagedTweaks stringByAppendingString:@".building"];
    if (!removeTree(work) || !makeDir(work)) return NO;
    note(@"downloading DiaTweaks %@ from %@", latest[@"tag"], latest[@"url"]);
    if (fetch(latest[@"url"], 600, zip, &output) != 0 || fetch(latest[@"signatureURL"], 60, signature, &output) != 0) {
        removeTree(work);
        return fail(@"cannot download DiaTweaks %@: %@", latest[@"tag"], offline(output));
    }
    BOOL ok = ([sha256(zip) isEqual:latest[@"digest"]] || fail(@"the DiaTweaks %@ download doesn't match its digest", latest[@"tag"]))
        && verifyReleaseSignature(zip, signature, work)
        && removeTree(building) && makeDir(building) && check(@[ @"/usr/bin/ditto", @"-x", @"-k", zip, building ])
        && unquarantine(building);
    for (NSString *name in [tweaksTargets().allKeys arrayByAddingObject:@"VERSION"])
        ok = ok && (exists([building stringByAppendingPathComponent:name]) || fail(@"DiaTweaks %@ has no %@, so it can't replace this install", latest[@"tag"], name));
    // The tag on GitHub can be moved; the one inside the signed zip can't, so an old release can't come back as the latest.
    NSString *signedTag = [[NSString stringWithContentsOfFile:[building stringByAppendingPathComponent:@"VERSION"] encoding:NSUTF8StringEncoding error:NULL]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    ok = ok && ([signedTag isEqualToString:latest[@"tag"]] || fail(@"DiaTweaks %@ was signed as %@", latest[@"tag"], signedTag));
    ok = ok && [@{ @"digest" : latest[@"digest"], @"tag" : latest[@"tag"] } writeToFile:[building stringByAppendingPathComponent:@"release.plist"] atomically:YES]
        && moveBundle(building, gStagedTweaks);
    removeTree(work);
    removeTree(building);
    return ok && say(@"DiaTweaks %@ is ready to install", latest[@"tag"]);
}

static NSString *agentPlist(NSString *label) {
    return [NSHomeDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"Library/LaunchAgents/%@.plist", label]];
}

static NSString *agentDomain(void) { return [NSString stringWithFormat:@"gui/%d", getuid()]; }

// bootout returns before a busy job has exited, and bootstrapping it again before then fails with an I/O error.
static void removeAgent(NSString *label) {
    NSString *service = [NSString stringWithFormat:@"%@/%@", agentDomain(), label];
    run(@[ @"/bin/launchctl", @"bootout", service ], NULL);
    for (int i = 0; i < 100 && run(@[ @"/bin/launchctl", @"print", service ], NULL) == 0; i++) usleep(100000);
    removeTree(agentPlist(label));
}

static void removeOldRelay(void) {
    DPStopOutdatedPasswordsPersistDaemon(gHome);
    for (NSString *name in @[ @"passwords-helper", @"passwords.sock", @"onepassword.sock" ]) removeTree(inHome(name));
    if (env("DIAPATCH_HOME")) return;
    removeAgent(@"com.diapatches.passwords");
    removeTree(DPCopyFolder);
}

static NSNumber *inodeOf(NSString *path) {
    struct stat info;
    return lstat(path.fileSystemRepresentation, &info) == 0 ? @(info.st_ino) : nil;
}

static BOOL rebuildLocalTweaks(void) {
    BOOL any = NO;
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:inHome(@"local") error:NULL])
        if (![name hasPrefix:@"."] && ![name isEqual:@"README.md"]) any = YES;
    if (!any) return YES;
    NSString *output = nil;
    if (run(@[ inHome(@"bin/diapatch"), @"local", @"build" ], &output) != 0)
        note(@"your local tweaks need a rebuild: %@", trimmed(output) ?: @"run `diatweaks local build`");
    else
        note(@"rebuilt your local tweaks against the new DiaTweaks");
    return YES;
}

static void adoptOptionalTweaks(void) {
    NSString *output = nil;
    BOOL ok = run(@[ inHome(@"bin/diapatch"), @"local", @"adopt" ], &output) == 0;
    NSString *text = trimmed(output);
    if (ok && text.length) say(@"%@", text);
    else if (!ok) note(@"couldn't move tweaks you had on to your local tweaks: %@", text.length ? text : @"run `diatweaks local available`");
}

static BOOL applyTweaks(void) {
    DPTweaksStage stage = readTweaksStage();
    if (stage.phase == TweaksStageReady) {
        NSString *problem;
        NSDictionary *latest = latestTweaks(15, &problem);
        if (latest && tweaksInstalled(latest)) return removeTree(gStagedTweaks);
        if (tweaksAvailable(latest)) {
            stageTweaks();
            stage = readTweaksStage();
        }
    }
    BOOL resumed = stage.phase == TweaksStageApplying;
    NSString *tag = stage.release[@"tag"];
    if (resumed && (![tag isKindOfClass:NSString.class] || !tag.length || !stage.inodes))
        return fail(@"cannot read the staged DiaTweaks install record");
    if (!tag) return removeTree(gStagedTweaks);
    if (!repairQuarantine()) return NO;
    NSDictionary<NSString *, NSString *> *targets = tweaksTargets();
    removeOldRelay();
    BOOL ok = makeDir(inHome(@"bin")) && unquarantine(gStagedTweaks);
    NSString *started = [gStagedTweaks stringByAppendingPathComponent:@".applying"];
    NSMutableDictionary<NSString *, NSNumber *> *inodes = [NSMutableDictionary dictionary];
    for (NSString *name in targets) {
        NSNumber *inode = inodeOf([gStagedTweaks stringByAppendingPathComponent:name]);
        if (inode) inodes[name] = inode;
        ok = ok && (resumed || inode || fail(@"DiaTweaks %@ has no %@, so it can't replace this install", tag, name));
    }
    ok = ok && (resumed || [inodes writeToFile:started atomically:YES] || fail(@"cannot write %@", started));
    sigset_t previous = shield();
    for (NSString *name in targets) {
        NSString *from = [gStagedTweaks stringByAppendingPathComponent:name];
        NSNumber *actual = inodeOf(from);
        if (!actual) continue;
        NSNumber *expected = stage.inodes[name];
        if (resumed && ![actual isEqual:expected]) ok = ok && discard(from);
        else ok = ok && moveBundle(from, targets[name]);
    }
    ok = ok && moveBundle(stage.releasePath, inHome(@"release.plist"));
    sigprocmask(SIG_SETMASK, &previous, NULL);
    if (ok) {
        adoptOptionalTweaks();
        rebuildLocalTweaks();
    }
    return ok && removeTree(gStagedTweaks) && say(@"installed DiaTweaks %@", tag);
}

static NSString *signatureOf(NSString *app) {
    NSString *output;
    if (run(@[ @"/usr/bin/codesign", @"-dr", @"-", app ], &output) != 0) return nil;
    NSRange range = [output rangeOfString:@"designated => "];
    return range.location == NSNotFound ? nil : trimmed([output substringFromIndex:NSMaxRange(range)]);
}

// Only a changed signature needs the reset: a stale grant stays on and macOS never prompts again.
static void forgetScreenRecordingIfResigned(NSString *before) {
    NSString *bundleID = infoOf(gApp)[@"CFBundleIdentifier"];
    if (env("DIAPATCH_HOME") || !bundleID || [before isEqual:signatureOf(gApp)]) return;
    if (run(@[ @"/usr/bin/tccutil", @"reset", @"ScreenCapture", bundleID ], NULL) == 0)
        say(@"Dia's signature changed, so macOS asks again before Dia can share your screen: allow Dia under System Settings > "
            @"Privacy & Security > Screen & System Audio Recording, then reopen Dia");
}

static NSString *hexEncode(NSData *data) {
    const uint8_t *bytes = data.bytes;
    NSMutableString *out = [NSMutableString stringWithCapacity:data.length * 2];
    for (NSUInteger i = 0; i < data.length; i++) [out appendFormat:@"%02x", bytes[i]];
    return out;
}

static NSData *hexDecode(NSString *hex) {
    NSUInteger length = hex.length;
    if (!length || length % 2 != 0) return nil;
    NSMutableData *out = [NSMutableData dataWithCapacity:length / 2];
    const char *s = hex.UTF8String;
    if (!s) return nil;
    for (NSUInteger i = 0; i < length; i += 2) {
        char pair[3] = { s[i], s[i + 1], 0 }, *end = NULL;
        unsigned long byte = strtoul(pair, &end, 16);
        if (end != pair + 2) return nil;
        uint8_t value = (uint8_t)byte;
        [out appendBytes:&value length:1];
    }
    return out;
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static NSArray<NSString *> *diaSafeStoragePartitions(void) {
    NSDictionary *query = @{
        (__bridge id)kSecClass : (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService : @"Dia Safe Storage",
        (__bridge id)kSecAttrAccount : @"Dia",
        (__bridge id)kSecReturnRef : @YES,
    };
    CFTypeRef item = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &item) != errSecSuccess || !item) return nil;
    NSArray<NSString *> *partitions = nil;
    SecAccessRef access = NULL;
    if (SecKeychainItemCopyAccess((SecKeychainItemRef)item, &access) == errSecSuccess && access) {
        CFArrayRef acls = NULL;
        if (SecAccessCopyACLList(access, &acls) == errSecSuccess && acls) {
            for (id entry in (__bridge NSArray *)acls) {
                SecACLRef acl = (__bridge SecACLRef)entry;
                NSArray *auths = (__bridge_transfer NSArray *)SecACLCopyAuthorizations(acl);
                if (![auths containsObject:(__bridge id)kSecACLAuthorizationPartitionID]) continue;
                CFArrayRef apps = NULL;
                CFStringRef description = NULL;
                SecKeychainPromptSelector prompt = 0;
                if (SecACLCopyContents(acl, &apps, &description, &prompt) == errSecSuccess && description) {
                    NSData *xml = hexDecode((__bridge NSString *)description);
                    id plist = xml ? [NSPropertyListSerialization propertyListWithData:xml options:0 format:NULL error:NULL] : nil;
                    id list = [plist isKindOfClass:NSDictionary.class] ? plist[@"Partitions"] : nil;
                    if ([list isKindOfClass:NSArray.class]) partitions = list;
                    CFRelease(description);
                }
                if (apps) CFRelease(apps);
                if (partitions) break;
            }
            CFRelease(acls);
        }
        CFRelease(access);
    }
    CFRelease(item);
    return partitions;
}
#pragma clang diagnostic pop

static const NSUInteger kKeptBuildPartitions = 10;

static NSArray<NSString *> *partitionsAllowing(NSArray<NSString *> *partitions, NSString *build) {
    NSMutableArray<NSString *> *others = [NSMutableArray new], *builds = [NSMutableArray new];
    for (NSString *partition in partitions) {
        if ([partition isEqualToString:build]) continue;
        [[partition hasPrefix:@"cdhash:"] ? builds : others addObject:partition];
    }
    [builds addObject:build];
    NSUInteger dropped = builds.count > kKeptBuildPartitions ? builds.count - kKeptBuildPartitions : 0;
    return [others arrayByAddingObjectsFromArray:[builds subarrayWithRange:NSMakeRange(dropped, builds.count - dropped)]];
}

// Every build changes the dylib's cdhash and Dia's signature, so macOS would otherwise ask about "Dia Safe Storage"
// on the next launch. When a chmod-600 password file is configured, add the new cdhash to the item's partition list
// before Dia reopens.
static BOOL allowKeychainForApp(NSString *app) {
    NSString *pwPath = env("DIAPATCH_KEYCHAIN_PASSWORD_FILE");
    if (!pwPath && env("DIAPATCH_HOME")) return NO;
    if (!pwPath) pwPath = inHome(@"keychain-password");
    if (!exists(pwPath)) return NO;
    struct stat info;
    if (stat(pwPath.fileSystemRepresentation, &info) != 0 || !S_ISREG(info.st_mode) || info.st_uid != geteuid() || (info.st_mode & 0077) != 0) {
        say(@"warning: ignoring %@ (must be a regular file owned by you with chmod 600)", pwPath);
        return NO;
    }
    NSString *password = [NSString stringWithContentsOfFile:pwPath encoding:NSUTF8StringEncoding error:NULL];
    while (password.length && ([password hasSuffix:@"\n"] || [password hasSuffix:@"\r"]))
        password = [password substringToIndex:password.length - 1];
    if (!password.length) return NO;
    NSData *hash = cdhashOf(app);
    if (!hash.length) return NO;
    NSString *entry = [@"cdhash:" stringByAppendingString:hexEncode(hash)];
    NSArray<NSString *> *partitions = diaSafeStoragePartitions();
    if (!partitions.count) return NO;
    NSArray<NSString *> *allowed = partitionsAllowing(partitions, entry);
    if ([allowed isEqualToArray:partitions]) {
        note(@"Dia Safe Storage already allows %@", entry);
        return YES;
    }
    NSString *updated = [allowed componentsJoinedByString:@","];
    NSString *keychain = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Keychains/login.keychain-db"];
    int status = run(@[ @"/usr/bin/security", @"set-generic-password-partition-list", @"-s", @"Dia Safe Storage",
                        @"-a", @"Dia", @"-S", updated, @"-k", password, keychain ], NULL);
    if (status == 0) note(@"allowed Dia Safe Storage for %@", entry);
    else say(@"warning: couldn't allow Dia Safe Storage for %@ (%d)", entry, status);
    return status == 0;
}

typedef NS_ENUM(NSUInteger, DPApplyOutcome) {
    ApplyFailed, ApplyInstalled, ApplyNothingStaged, ApplyUnfinished, ApplyKeptOfficial,
};

static DPApplyOutcome apply(void) {
    DPDiaStage stage = diaStage();
    if (stage == DiaStageAbsent) return ApplyNothingStaged;
    if (!repairQuarantine()) return ApplyFailed;
    if (stage == DiaStageIncomplete) {
        if (!unstage()) return ApplyFailed;
        say(@"cleaned up an unfinished staged Dia update; run `diatweaks update` to stage it again");
        return ApplyUnfinished;
    }
    if (appRunning()) {
        fail(@"Dia is running; quit Dia, then run `diatweaks update-dia`");
        return ApplyFailed;
    }
    if (claimsOfficial(gApp) && ![buildOf(gApp) isEqual:buildOf(gPristine)]) {
        if (!unstage()) return ApplyFailed;
        say(@"kept the official Dia %@ at %@; run `diapatch install` to patch it", versionOf(gApp), gApp);
        return ApplyKeptOfficial;
    }
    NSString *signature = signatureOf(gApp);
    if (!(moveBundle(gStaged, gApp) && clearDiaMarkers())) return ApplyFailed;
    unquarantine(gApp);
    DPRegisterApp(gApp);
    if (!env("DIAPATCH_HOME")) DPMigratePrefs();
    forgetScreenRecordingIfResigned(signature);
    BOOL keychainAllowed = allowKeychainForApp(gApp);
    say(@"installed patched Dia %@ at %@", versionOf(gApp), gApp);
    if (!keychainAllowed && ![signature isEqual:signatureOf(gApp)])
        say(@"When Dia opens, macOS will ask for your Mac password so Dia can use \"Dia Safe Storage\", the key it encrypts your saved "
            @"passwords and cookies with. DiaTweaks signed Dia on this Mac, so macOS checks once more: enter your password and click Always Allow.");
    return ApplyInstalled;
}

static DPApplyOutcome applyChosen(BOOL dia, BOOL tweaks) {
    if (restoreHasParkedUpdates()) return ApplyNothingStaged;
    if (appRunning()) {
        fail(@"Dia is running; quit Dia, then run `diatweaks update-dia`");
        return ApplyFailed;
    }
    if (!dia && !tweaks) dia = YES, tweaks = installedRelease()[@"tag"] != nil;
    BOOL newDylib = tweaks && stagedRelease()[@"tag"];
    if (tweaks && !applyTweaks()) return ApplyFailed;
    if (newDylib && !build(gPristine)) return ApplyFailed;
    return (newDylib || dia) ? apply() : ApplyNothingStaged;
}

static BOOL reportApply(DPApplyOutcome outcome) {
    switch (outcome) {
        case ApplyFailed: return NO;
        case ApplyInstalled: return say(@"outcome=installed");
        case ApplyNothingStaged: return say(@"outcome=nothing-staged");
        case ApplyUnfinished: return say(@"outcome=unfinished");
        case ApplyKeptOfficial: return say(@"outcome=kept-official");
    }
}

static BOOL appMovable(void) {
    return !exists(gApp) || !onReadOnlyVolume(gApp)
        || fail(@"Dia is running from a disk image (%@). Move Dia.app to /Applications first, then run DiaTweaks again.", gApp);
}

static BOOL install(BOOL relaunch) {
    NSString *identity = env("DIAPATCH_IDENTITY");
    if (!exists(gApp))
        return fail(@"Dia isn't installed in %@. Download it from https://www.diabrowser.com first.", env("DIAPATCH_APP") ?: @"/Applications or ~/Applications");
    if (!appMovable()) return NO;
    if (!makeDir(gHome) || !repairQuarantine()) return NO;
    if (![gApp writeToFile:inHome(@"dia-app") atomically:YES encoding:NSUTF8StringEncoding error:NULL]) return fail(@"cannot save where Dia is installed");
    if (identity && ![identity writeToFile:inHome(@"identity") atomically:YES encoding:NSUTF8StringEncoding error:NULL])
        return fail(@"cannot save the signing identity");
    if (claimsOfficial(gApp) && ![buildOf(gApp) isEqual:buildOf(gPristine)]) {
        NSString *copy = [gPristine stringByAppendingString:@".new"];
        BOOL adopted = removeTree(copy) && makeDir(gPristine.stringByDeletingLastPathComponent) && clone(gApp, copy)
            && verifyOfficial(copy, infoOf(copy)) == DiaBuildReady && moveBundle(copy, gPristine);
        if (!adopted) {
            removeTree(copy);
            return NO;
        }
    }
    removeOldRelay();
    DPForgetApp(gPristine);
    if (!build(gPristine)) return NO;
    adoptOptionalTweaks();
    if (appRunning() && relaunch) {
        run(@[ @"/usr/bin/osascript", @"-e", @"tell application id \"company.thebrowser.dia\" to quit" ], NULL);
        waitForQuit(0);
    }
    if (!appRunning()) return apply() != ApplyFailed && rebuildLocalTweaks();
    if (isPatched(gApp)) return say(@"patched Dia %@ is staged and replaces Dia when it quits", versionOf(gStaged));
    return say(@"patched Dia %@ is staged: quit Dia, then run \"%@\" apply (or install --relaunch to do both)", versionOf(gStaged),
               inHome(@"bin/diapatch"));
}

static NSString *unpatchableFile(void) { return inHome(@"unpatchable.plist"); }

static NSString *ownDigest(void) { return sha256(NSBundle.mainBundle.executablePath); }

static void rememberUnpatchable(Release *release, NSString *action) {
    NSString *line = [gFailure componentsSeparatedByString:@"\n"].firstObject;
    note(@"Dia %@ can't be installed by this DiaTweaks (couldn't %@ it), so it isn't downloaded automatically again", release.version, action);
    [@{ @"build" : release.build, @"diapatch" : ownDigest() ?: @"", @"reason" : [NSString stringWithFormat:@"Couldn’t %@ this version: %@", action, line ?: @"unknown error"] }
        writeToFile:unpatchableFile() atomically:YES];
}

static NSString *unpatchableReason(Release *release) {
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:unpatchableFile()];
    NSString *reason = saved[@"reason"];
    return release && [saved[@"build"] isEqual:release.build] && [saved[@"diapatch"] isEqual:ownDigest()] && [reason isKindOfClass:NSString.class] ? reason : nil;
}

typedef NS_ENUM(NSInteger, DiaUpdate) { DiaUpToDate, DiaStaged, DiaAvailable, DiaUnpatchable };

static DiaUpdate diaUpdateFor(Release *release) {
    if (!newer(release.build, buildOf(gPristine))) return stagedReady() ? DiaStaged : DiaUpToDate;
    return unpatchableReason(release) ? DiaUnpatchable : DiaAvailable;
}

typedef NS_ENUM(NSUInteger, DPBundlePlacement) { BundleUnchanged, BundlePlaced, BundleExchanged };

static DPBundlePlacement placeUpdateBundle(NSString *candidate, NSString *path) {
    if (renamex_np(candidate.fileSystemRepresentation, path.fileSystemRepresentation, RENAME_SWAP) == 0) return BundleExchanged;
    if (errno == ENOENT && renamex_np(candidate.fileSystemRepresentation, path.fileSystemRepresentation, RENAME_EXCL) == 0) return BundlePlaced;
    fail(@"%@", moveProblem(candidate, path, errno));
    return BundleUnchanged;
}

static BOOL reverseUpdatePlacement(DPBundlePlacement placement, NSString *candidate, NSString *path) {
    if (placement == BundleUnchanged) return YES;
    unsigned int flags = placement == BundleExchanged ? RENAME_SWAP : RENAME_EXCL;
    return renamex_np(path.fileSystemRepresentation, candidate.fileSystemRepresentation, flags) == 0
        || fail(@"cannot restore the previous %@: %s (other bundle kept at %@)", path, strerror(errno), candidate);
}

static BOOL publishDiaUpdate(NSString *official, NSString *patched) {
    NSString *pristine = [gPristine stringByAppendingString:@".incoming"];
    BOOL prepared = makeDir(gPristine.stringByDeletingLastPathComponent) && removeTree(pristine) && clone(official, pristine);
    sigset_t previous = shield();
    DPBundlePlacement officialPlacement = prepared ? placeUpdateBundle(pristine, gPristine) : BundleUnchanged;
    DPBundlePlacement patchedPlacement = officialPlacement ? placeUpdateBundle(patched, gStaged) : BundleUnchanged;
    BOOL ok = patchedPlacement && writeStagedReady();
    if (ok || reverseUpdatePlacement(patchedPlacement, patched, gStaged)) removeTree(patched);
    if (ok || reverseUpdatePlacement(officialPlacement, pristine, gPristine)) removeTree(pristine);
    if (ok) {
        DPForgetApp(gPristine);
        DPForgetApp(gStaged);
    }
    sigprocmask(SIG_SETMASK, &previous, NULL);
    return ok;
}

static BOOL updateTo(Release *release, NSString *channel) {
    switch (diaUpdateFor(release)) {
        case DiaStaged: return say(@"Dia %@ is staged; relaunch Dia or run `diapatch apply` to install it", versionOf(gStaged));
        case DiaUpToDate: return say(@"Dia %@ is up to date", release.version);
        case DiaUnpatchable:
        case DiaAvailable: break;
    }
    NSString *output;
    NSString *work = [gCache stringByAppendingPathComponent:@"download"];
    NSString *zip = [work stringByAppendingPathComponent:@"Dia.zip"], *app = [work stringByAppendingPathComponent:@"Dia.app"];
    if (!removeTree(work) || !makeDir(work)) return NO;
    note(@"downloading Dia %@ (%@) from %@", release.version, channel ?: @"stable", release.url);
    if (fetch(release.url, 3600, zip, &output) != 0) {
        removeTree(work);
        return fail(@"cannot download Dia %@: %@", release.version, offline(output));
    }
    gFailure = nil;
    BOOL unpacked = check(@[ @"/usr/bin/ditto", @"-x", @"-k", zip, work ]) && check(@[ @"/usr/bin/xattr", @"-cr", work ]);
    DPDiaBuildResult verified = DiaBuildRetryable;
    if (unpacked) {
        NSDictionary *info = infoOf(app);
        if (info && ![info[@"CFBundleVersion"] isEqual:release.build]) {
            fail(@"the download holds build %@, not %@", info[@"CFBundleVersion"], release.build);
            verified = DiaBuildRejected;
        } else {
            verified = verifyOfficial(app, info);
        }
    }
    NSString *candidate = buildingDia();
    DPDiaBuildResult built = verified == DiaBuildReady ? buildCandidate(app, candidate) : DiaBuildRetryable;
    if (verified == DiaBuildRejected) rememberUnpatchable(release, @"verify");
    if (built == DiaBuildRejected) rememberUnpatchable(release, @"patch");
    BOOL ok = built == DiaBuildReady && publishDiaUpdate(app, candidate);
    if (verified == DiaBuildReady && built != DiaBuildReady) removeTree(candidate);
    removeTree(work);
    if (ok) removeTree(unpatchableFile());
    return ok && say(@"Dia %@ is staged; relaunch Dia or run `diapatch apply` to install it", release.version);
}

static BOOL update(void) {
    NSString *channel, *problem;
    Release *release = latest(60, &channel, &problem);
    return release ? updateTo(release, channel) : fail(@"%@", problem);
}

#pragma mark - Background updates

static BOOL loadAgent(NSDictionary *agent) {
    NSString *path = agentPlist(agent[@"Label"]);
    NSError *error;
    removeAgent(agent[@"Label"]);
    return makeDir(path.stringByDeletingLastPathComponent)
        && ([agent writeToURL:[NSURL fileURLWithPath:path] error:&error] || fail(@"cannot write %@: %@", path, error.localizedDescription))
        && check(@[ @"/bin/launchctl", @"bootstrap", agentDomain(), path ]);
}

// Dia's own updater is switched off, so this stands in for it: it checks whether or not Dia is open, and doesn't need
// the dylib, which safe mode or a mismatched Dia may keep from loading.
static BOOL installAgent(void) {
    if (env("DIAPATCH_NO_AGENT")) return YES;
    NSMutableDictionary *environment = [NSMutableDictionary dictionary];
    for (NSString *name in @[ @"DIAPATCH_HOME", @"DIAPATCH_APP", @"DIAPATCH_CACHE", @"DIATWEAKS_DOMAIN" ])
        environment[name] = env(name.UTF8String);
    NSDictionary *agent = @{
        @"Label" : kAgent,
        @"ProgramArguments" : @[ inHome(@"bin/diapatch"), @"scheduled" ],
        @"EnvironmentVariables" : environment,
        @"StartInterval" : @900,
        @"RunAtLoad" : @YES,
        @"ProcessType" : @"Background",
        @"LowPriorityIO" : @YES,
    };
    return loadAgent(agent);
}

typedef NS_ENUM(NSInteger, AutoLevel) { AutoOff, AutoNotify, AutoDownload, AutoInstall };

static AutoLevel autoLevel(NSString *key) {
    id level = [[[NSUserDefaults alloc] initWithSuiteName:env("DIATWEAKS_DOMAIN") ?: kPrefsDomain] objectForKey:key];
    return level ? MIN(MAX([level integerValue], AutoOff), AutoInstall) : AutoInstall;
}

static const NSTimeInterval kCheckEvery = 3600;

// Runs every 15 minutes: checks the feeds at most hourly, and installs what's staged as soon as Dia isn't open.
static BOOL scheduled(void) {
    if (restoreHasParkedUpdates() || !isPatched(gApp)) return YES;
    AutoLevel dia = autoLevel(@"autoUpdateDia"), tweaks = autoLevel(@"autoUpdateTweaks");
    NSString *stamp = inHome(@"last-check"), *channel, *problem;
    NSDate *checked = [NSFileManager.defaultManager attributesOfItemAtPath:stamp error:NULL].fileModificationDate;
    Release *release = nil;
    if ((dia >= AutoDownload || tweaks >= AutoDownload) && (!checked || -checked.timeIntervalSinceNow >= kCheckEvery)
        && (release = latest(60, &channel, &problem))) {
        [NSData.data writeToFile:stamp atomically:YES];
        if (dia >= AutoDownload && diaUpdateFor(release) == DiaAvailable) updateTo(release, channel);
        if (tweaks >= AutoDownload) stageTweaks();
    }
    BOOL installDia = dia == AutoInstall && stagedReady(), installTweaks = tweaks == AutoInstall && stagedRelease()[@"tag"];
    if (appRunning() || !(installDia || installTweaks)) return YES;
    return applyChosen(installDia, installTweaks) != ApplyFailed;
}

static void restoreHost(NSString *kept, NSString *path) {
    NSError *error;
    if (!exists(kept) || [NSFileManager.defaultManager moveItemAtPath:kept toPath:path error:&error]) return;
    say(@"warning: couldn't put your %@ back in %@: %@", kept.lastPathComponent, path.stringByDeletingLastPathComponent, error.localizedDescription);
}

// Only a host pointing at this diapatch is ours to remove; the one kept aside goes back.
static void removePasswordsHost(void) {
    NSArray<NSString *> *folders = @[
        [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Google/Chrome/NativeMessagingHosts"],
        [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/Dia/User Data/NativeMessagingHosts"],
    ];
    for (NSString *file in @[ @"com.apple.passwordmanager.json", @"io.github.fanckush.betterpasswords.bridge.json", @"com.openpasswords.icloud.json", @"com.diapatches.passkeys.json", @"com.diapatches.icloudpasswords.json" ]) {
        NSString *kept = inHome(file);
        for (NSString *folder in folders) {
            NSString *path = [folder stringByAppendingPathComponent:file];
            NSData *data = [NSData dataWithContentsOfFile:path];
            NSDictionary *host = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
            if (![host isKindOfClass:NSDictionary.class] || ![host[@"path"] isEqual:inHome(@"bin/diapatch")]) continue;
            removeTree(path);
            restoreHost(kept, path);
        }
        for (NSString *folder in folders) {
            NSString *path = [folder stringByAppendingPathComponent:file];
            if (exists(folder) && !exists(path)) restoreHost(kept, path);
        }
    }
}

static BOOL purge(void) {
    NSArray<NSString *> *linkDirs = env("DIATWEAKS_LINK_DIR") ? @[ env("DIATWEAKS_LINK_DIR") ]
        : @[ @"/opt/homebrew/bin", @"/usr/local/bin", [NSHomeDirectory() stringByAppendingPathComponent:@".local/bin"] ];
    for (NSString *dir in linkDirs) {
        NSString *link = [dir stringByAppendingPathComponent:@"diatweaks"];
        NSString *target = [NSFileManager.defaultManager destinationOfSymbolicLinkAtPath:link error:NULL];
        if (![target hasPrefix:[gHome stringByAppendingString:@"/"]]) continue;
        if (!removeTree(link)) return NO;
        say(@"deleted %@", link);
    }
    for (NSString *name in @[ @"bin", @DYLIB, @"patches.json", @"release.plist", @"pristine", @"staged", @"identity", @"diapatch.log", @"diapatch.old.log", @"safe-mode.plist", @"paused",
                              @".diatweaks.lock", @".restore.lock", @".incoming", @".cache", @"icons", @"app-icons", @"passwords-helper", @"passwords.sock", @"onepassword.sock", @"passwords-launch", @"passwords-persist",
                              @"passkey-helper", @"passkey-helper.lock", @"passkeys-extension", @"passkeys-extension.key", @"icloud-passwords-persist-extension", @"icloud-passwords-persist-extension.key", @"last-check", @"unpatchable.plist", @"local-state.json",
                              @"methods.txt", @"views.txt", @"layout-loops.txt", @"source-dir", @"dia-app", @"keychain-password" ])
        if (!discard(inHome(name))) return NO;
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:gHome error:NULL])
        if (([name hasPrefix:@".update-"] || [name hasPrefix:@"little-dia-"]) && !removeTree(inHome(name))) return NO;
    removeSetAside();
    for (NSString *name in @[ @"download", @"release", @"previews", @"feed.plist", @"tweaks.plist", @"local" ])
        if (!removeTree([gCache stringByAppendingPathComponent:name])) return NO;
    rmdir(gCache.fileSystemRepresentation);
    if (!discard(inHome(@".restore-staged"))) return NO;
    BOOL keptLocal = exists(inHome(@"local"));
    if (rmdir(gHome.fileSystemRepresentation) == 0) return say(@"deleted %@", gHome);
    if (keptLocal) say(@"kept your local tweaks in %@", inHome(@"local"));
    return say(@"kept %@: it holds files DiaPatches did not create", gHome);
}

static BOOL uninstall(BOOL purgeFiles) {
    if (appRunning()) return fail(@"Dia is running; quit it, then run `diapatch uninstall`");
    BOOL needRestore = !claimsOfficial(gApp);
    if (needRestore && !exists(gPristine)) return fail(@"no official Dia at %@; reinstall Dia from https://www.diabrowser.com", gPristine);
    removeAgent(kAgent);
    DPStopPasswordsPersistDaemon(gHome);
    removeTree(inHome(@"passwords-persist"));
    removeOldRelay();
    removePasswordsHost();
    if (!env("DIAPATCH_HOME") && !removeTree(DPCopyFolder)) return NO;
    NSString *signature = signatureOf(gApp);
    if (needRestore) {
        NSString *copy = [gPristine stringByAppendingString:@".restore"];
        if (!removeTree(copy) || !clone(gPristine, copy) || !moveBundle(copy, gApp)) {
            removeTree(copy);
            return NO;
        }
        DPRegisterApp(gApp);
    }
    forgetScreenRecordingIfResigned(signature);
    say(@"%@ is the official Dia %@", gApp, versionOf(gApp));
    return unstage() && removeTree(gStagedTweaks) && (!purgeFiles || purge());
}

static BOOL localCommand(int argc, const char *argv[]) {
    NSString *dylib = inHome(@DYLIB);
    restoreDylib();
    if (!exists(dylib)) return fail(@"%@ is missing; %@ to put it back", dylib, repairHint());
    setenv("DIAPATCH_LOCAL_BUILD", "1", 1);
    unquarantine(dylib);  // macOS won't load a quarantined dylib
    void *handle = dlopen(dylib.fileSystemRepresentation, RTLD_NOW);
    int (*build)(int, const char *const *) = handle ? (int (*)(int, const char *const *))dlsym(handle, "DPLocalBuildCommand") : NULL;
    if (!build) return fail(@"DiaTweaks' local tweak engine didn't load; %@ to repair it (%s)", repairHint(), dlerror() ?: "");
    return build(argc, argv) == 0;
}

static BOOL printJSON(NSDictionary *object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes error:NULL];
    printf("%.*s\n", (int)data.length, (const char *)data.bytes);
    return YES;
}

static BOOL status(BOOL json) {
    NSString *channel, *problem;
    Release *release = latest(15, &channel, &problem);
    NSDictionary *status = @{
        @"official" : versionOf(gPristine) ?: NSNull.null,
        @"installed" : versionOf(gApp) ?: NSNull.null,
        @"patched" : @(isPatched(gApp)),
        @"staged" : (stagedReady() ? versionOf(gStaged) : nil) ?: NSNull.null,
        @"feed" : release.version ?: NSNull.null,
        @"channel" : channel ?: @"stable",
        @"release" : installedRelease()[@"tag"] ?: NSNull.null,
        @"quarantined" : @(quarantinedFiles(NULL)),
    };
    if (json) return printJSON(status);
    for (NSString *key in @[ @"official", @"installed", @"patched", @"staged", @"feed", @"channel", @"release", @"quarantined" ]) {
        id value = status[key];
        if ([key isEqualToString:@"quarantined"]) value = [value boolValue] ? @"yes — run `diapatch repair`" : @"no";
        else if (value == NSNull.null) value = [key isEqualToString:@"feed"] ? problem : @"none";
        else if ([key isEqualToString:@"patched"]) value = [value boolValue] ? @"yes" : @"no";
        printf("%-12s%s\n", key.UTF8String, [value UTF8String]);
    }
    return YES;
}

static BOOL checkUpdates(void) {
    // Dia's feed and DiaTweaks' release feed are independent, so both are fetched at once.
    __block NSString *channel, *problem, *tweaksProblem;
    __block Release *dia;
    __block NSDictionary *tweaks;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ dia = latest(15, &channel, &problem); });
    dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ tweaks = latestTweaks(15, &tweaksProblem); });
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    BOOL ready = stagedReady();
    BOOL diaStaged = ready && [buildOf(gStaged) isEqual:dia.build];
    DiaUpdate diaUpdate = dia ? diaUpdateFor(dia) : DiaUpToDate;
    NSDictionary *result = @{
        @"dia" : @{
            @"installed" : versionOf(gPristine) ?: NSNull.null,
            @"latest" : dia.version ?: NSNull.null,
            @"size" : @(dia.size),
            @"releaseNotes" : kDiaReleaseNotes,
            @"staged" : (ready ? versionOf(gStaged) : nil) ?: NSNull.null,
            @"available" : @((BOOL)((diaUpdate == DiaAvailable || diaUpdate == DiaUnpatchable) && !diaStaged)),
            @"unpatchable" : diaUpdate == DiaUnpatchable ? unpatchableReason(dia) : NSNull.null,
            @"error" : dia ? NSNull.null : problem,
        },
        @"tweaks" : @{
            @"installed" : installedRelease()[@"tag"] ?: NSNull.null,
            @"latest" : tweaks[@"tag"] ?: NSNull.null,
            @"size" : tweaks[@"size"] ?: @0,
            @"releaseNotes" : tweaks[@"releaseNotes"] ?: NSNull.null,
            @"staged" : stagedRelease()[@"tag"] ?: NSNull.null,
            @"available" : @((BOOL)tweaksAvailable(tweaks)),
            @"error" : tweaks ? NSNull.null : tweaksProblem,
        },
    };
    return printJSON(result);
}

static const char kUsage[] =
    "usage: diapatch <command>\n"
    "  install [--relaunch]\n"
    "                   keep the official Dia as the pristine copy, patch it and put it in place;\n"
    "                   --relaunch quits a running Dia first and reopens it afterwards\n"
    "  build            rebuild the staged patched Dia from the pristine copy\n"
    "  update           download, verify and stage a newer Dia from your channel (stable or Early Birds)\n"
    "  self-update      download, verify and stage the latest DiaTweaks release if it isn't the one installed\n"
    "  apply [--wait PID] [--relaunch] [--dia] [--tweaks]\n"
    "                   install what's staged once PID and Dia have quit, then reopen Dia; --dia or --tweaks limits it,\n"
    "                   and only --tweaks installs a staged DiaTweaks release over a source build\n"
    "  check --json     what's installed, available and staged for Dia and DiaTweaks\n"
    "  check --fresh    the same, without reusing an answer from the last 5 minutes\n"
    "  repair           remove the macOS download mark (com.apple.quarantine) from DiaPatches' files and the patched Dia\n"
    "  set-icon         use the icon chosen in the App Icon tweak\n"
    "  uninstall [--wait PID] [--relaunch] [--purge]\n"
    "                   put the official Dia back; --purge also deletes DiaPatches' files and the diatweaks command\n"
    "  status [--json]  official, installed, staged and offered versions, the update channel, and whether files carry the download mark\n"
    "  local [list|build [NAME...]|doctor]\n"
    "                   list, compile or check the tweaks in DiaPatches/local\n"
    "  scheduled        what the background agent runs: check hourly, stage updates and install them while Dia is closed\n"
    "environment: DIAPATCH_IDENTITY (codesigning identity, remembered by install),\n"
    "  DIAPATCH_HOME (DiaPatches' folder; setting it also keeps install, apply and uninstall from clearing Dia's Screen Recording permission or changing Launch Services),\n"
    "  DIAPATCH_APP (remembered by install), DIAPATCH_CACHE, DIAPATCH_FEED, DIAPATCH_RELEASES, DIAPATCH_COMMIT (the source commit installed), DIAPATCH_COMPARE, DIATWEAKS_LINK_DIR, DIATWEAKS_DOMAIN (the settings domain, instead of com.diapatches), DIAPATCH_NO_RELAUNCH (ignore --relaunch)\n"
    "  DIAPATCH_ALLOW_ROOT (lets root run commands that change files), DIAPATCH_NO_AGENT (install leaves the background update agent alone),\n"
    "  DIAPATCH_KEYCHAIN_PASSWORD_FILE (chmod-600 login keychain password file to pre-allow Dia Safe Storage after re-signing)\n";

static NSString *findDia(void) {
    NSString *remembered = trimmed([NSString stringWithContentsOfFile:inHome(@"dia-app") encoding:NSUTF8StringEncoding error:NULL]);
    for (NSString *path in @[ remembered ?: @"", @"/Applications/Dia.app", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications/Dia.app"] ])
        if (path.length && exists(path)) return path;
    for (NSURL *url in [NSWorkspace.sharedWorkspace URLsForApplicationsWithBundleIdentifier:@"company.thebrowser.dia"]) {
        NSString *path = url.path.stringByStandardizingPath;
        if (exists(path) && !inside(path, gHome) && !inside(path, gCache) && ![path containsString:@"/.Trash"]) return path;
    }
    return @"/Applications/Dia.app";
}

static BOOL refusesRoot(NSString *command, uid_t user) {
    return user == 0 && !env("DIAPATCH_ALLOW_ROOT") && ![@[ @"", @"status", @"check", @"help", @"-h", @"--help" ] containsObject:command];
}

// Truncated in place, not renamed: the log's inode is the lock other runs wait on.
static void capLog(void) {
    struct stat info;
    if (fstat(fileno(gLog), &info) != 0 || info.st_size <= 1 << 20) return;
    NSString *old = inHome(@"diapatch.old.log");
    [NSFileManager.defaultManager removeItemAtPath:old error:NULL];
    [NSFileManager.defaultManager copyItemAtPath:inHome(@"diapatch.log") toPath:old error:NULL];
    ftruncate(fileno(gLog), 0);
}

static int lockOutRestore(BOOL *restoring) {
    NSString *path = inHome(@".restore.lock");
    int fd = open(path.fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) return -1;
    if (!flock(fd, LOCK_SH | LOCK_NB)) return fd;
    *restoring = errno == EWOULDBLOCK;
    close(fd);
    return -1;
}

static BOOL runCommand(NSString *command, NSSet<NSString *> *flags) {
    if ([command isEqualToString:@"install"]) return install([flags containsObject:@"--relaunch"]) && installAgent();
    if ([command isEqualToString:@"repair"]) return makeDir(gHome) && repairQuarantine();
    if ([command isEqualToString:@"set-icon"]) return switchIcon();
    if ([command isEqualToString:@"build"]) return appMovable() && build(gPristine) && say(@"staged patched Dia %@", versionOf(gStaged));
    if ([command isEqualToString:@"update"]) return update();
    if ([command isEqualToString:@"self-update"]) return stageTweaks();
    if ([command isEqualToString:@"scheduled"]) return scheduled();
    if ([command isEqualToString:@"apply"]) return reportApply(applyChosen([flags containsObject:@"--dia"], [flags containsObject:@"--tweaks"]));
    return uninstall([flags containsObject:@"--purge"]);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (DPIsPasswordsHandoff(argc, argv)) return DPRunPasswordsHandoff();
        if (DPIsPasswordsWatch(argc, argv)) return DPRunPasswordsWatch(argv);
        signal(SIGPIPE, SIG_IGN);
        gHome = (env("DIAPATCH_HOME") ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/DiaPatches"]).stringByStandardizingPath;
        gCache = (env("DIAPATCH_CACHE") ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/DiaPatches"]).stringByStandardizingPath;
        gApp = (env("DIAPATCH_APP") ?: findDia()).stringByStandardizingPath;
        gPristine = inHome(@"pristine/Dia.app");
        gStaged = inHome(@"staged/Dia.app");
        gReady = inHome(@"staged/ready");
        gStagedTweaks = inHome(@"staged/DiaTweaks");
        // Started by a browser as a native messaging host.
        if (argc > 1 && !strncmp(argv[1], "chrome-extension://", 19)) {
            if (DPIsPasswordsPersistOrigin(gHome, argv[1])) return DPRunPasswordsPersistClient(gHome, gApp, argv[1]);
            if (!DPIsPasswordsOrigin(argv[1])) return DPRunPasskeyHost(gHome);
            return DPRunPasswordsHost(gHome, gApp, argc, argv);
        }

        NSString *command = argc > 1 ? @(argv[1]) : @"";
        if ([command isEqualToString:@"passwords-persist-daemon"]) return DPRunPasswordsPersistDaemon(gHome, gApp);
        if ([command isEqualToString:@"passwords-persist-stop"]) {
            DPStopPasswordsPersistDaemon(gHome);
            return 0;
        }
        if (refusesRoot(command, geteuid())) {
            fputs("Don't run diapatch with sudo — it manages your own Dia and settings. Run it as yourself.\n", stderr);
            return 1;
        }
        if ([command isEqualToString:@"local"]) return localCommand(argc, argv) ? 0 : 1;
        NSArray<NSString *> *allowed = @{
            @"install" : @[ @"--relaunch" ], @"build" : @[], @"repair" : @[], @"set-icon" : @[], @"update" : @[], @"self-update" : @[], @"status" : @[ @"--json" ],
            @"apply" : @[ @"--wait", @"--relaunch", @"--dia", @"--tweaks" ], @"check" : @[ @"--json", @"--fresh" ], @"uninstall" : @[ @"--wait", @"--relaunch", @"--purge" ],
            @"scheduled" : @[],
        }[command];
        NSMutableSet<NSString *> *flags = [NSMutableSet set];
        pid_t pid = 0;
        for (int i = 2; allowed && i < argc; i++) {
            [flags addObject:@(argv[i])];
            if (![allowed containsObject:@(argv[i])] || (!strcmp(argv[i], "--wait") && (++i == argc || (pid = atoi(argv[i])) <= 0)))
                allowed = nil;
        }
        if (!allowed) {
            BOOL help = argc == 2 && [@[ @"help", @"-h", @"--help" ] containsObject:command];
            fputs(kUsage, help ? stdout : stderr);
            return help ? 0 : 2;
        }
        if (env("DIAPATCH_NO_RELAUNCH")) [flags removeObject:@"--relaunch"];
        gFresh = [@[ @"update", @"self-update" ] containsObject:command] || [flags containsObject:@"--fresh"];
        if ([command isEqualToString:@"status"]) return status([flags containsObject:@"--json"]) ? 0 : 1;
        if ([command isEqualToString:@"check"]) return checkUpdates() ? 0 : 1;

        if (pid) setsid();  // Dia is about to quit: leave its process group
        gCommand = argv[1];
        if (!makeDir(gHome)) return 1;
        NSString *log = inHome(@"diapatch.log");
        gLog = fopen(log.fileSystemRepresentation, "ae");
        if (!gLog) {
            int error = errno;
            fail(@"cannot open %@: %@", log, denied(error) ? unwritable(log) : @(strerror(error)));
            return 1;
        }
        setvbuf(gLog, NULL, _IOLBF, 0);
        if (pid) waitForQuit(pid);
        if (quitCancelled(pid)) {
            fail(@"Dia didn't quit, so nothing was changed. Try again from Dia's Settings.");
            return 1;
        }
        int restoreGuard = -1;
        if ([command isEqualToString:@"scheduled"] || [command isEqualToString:@"apply"]) {
            BOOL restoring = NO;
            restoreGuard = lockOutRestore(&restoring);
            if (restoreGuard < 0) {
                if (restoring) {
                    if ([command isEqualToString:@"apply"]) reportApply(ApplyNothingStaged);
                    return 0;
                }
                fail(@"cannot lock staged updates in %@", gHome);
                return 1;
            }
        }
        if (flock(fileno(gLog), LOCK_EX | LOCK_NB) != 0) {  // the log doubles as the lock: one run at a time
            int busy = errno;
            if ([command isEqualToString:@"scheduled"]) return 0;
            if (busy == EWOULDBLOCK) say(@"waiting for another diapatch run to finish");
            while (flock(fileno(gLog), LOCK_EX) != 0 && errno == EINTR) {}
        }
        capLog();
        removeSetAside();
        emptyTrash();
        BOOL ok = runCommand(command, flags);
        if (restoreGuard >= 0) close(restoreGuard);
        // open sometimes fails with -600 right after Dia quits itself.
        if ((ok || ![command isEqualToString:@"apply"]) && [flags containsObject:@"--relaunch"] && exists(gApp)) {
            NSString *relaunchOut = nil;
            int relaunchStatus = -1;
            for (int i = 0; i < 20; i++) {
                if ((relaunchStatus = run(@[ @"/usr/bin/open", gApp ], &relaunchOut)) == 0) break;
                usleep(500000);
            }
            if (relaunchStatus != 0) fail(@"open failed (%d): %@", relaunchStatus, trimmed(relaunchOut) ?: @"unknown error");
        }
        return ok ? 0 : 1;
    }
}
