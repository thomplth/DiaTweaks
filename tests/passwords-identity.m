#import <Foundation/Foundation.h>
#import "../src/diapatch/PasswordsIdentity.m"

static int failures;

static void check(const char *what, BOOL ok) {
    if (!ok) printf("FAIL: %s\n", what), failures++;
}

static int runTool(NSArray<NSString *> *command) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:command[0]];
    task.arguments = [command subarrayWithRange:NSMakeRange(1, command.count - 1)];
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![task launchAndReturnError:nil]) return -1;
    [task waitUntilExit];
    return task.terminationStatus;
}

static NSString *signedApp(NSString *folder, NSString *identifier, id named) {
    NSString *app = [folder stringByAppendingPathComponent:[identifier stringByAppendingString:@".app"]], *contents = [app stringByAppendingPathComponent:@"Contents"];
    NSFileManager *files = NSFileManager.defaultManager;
    [files createDirectoryAtPath:[contents stringByAppendingPathComponent:@"MacOS"] withIntermediateDirectories:YES attributes:nil error:nil];
    [files copyItemAtPath:NSBundle.mainBundle.executablePath toPath:[contents stringByAppendingPathComponent:@"MacOS/Dia"] error:nil];
    NSMutableDictionary *info = [@{ @"CFBundleExecutable" : @"Dia", @"CFBundleIdentifier" : identifier } mutableCopy];
    info[DPDiapatchKey] = named;
    [info writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES];
    check("the test app can be signed", runTool(@[ @"/usr/bin/codesign", @"--force", @"--sign", @"-", app ]) == 0);
    return app;
}

static void checkNaming(NSString *folder) {
    NSData *cdhash = cdhashOfSelf();
    NSString *requirement = @"identifier \"dia\"";
    NSString *app = signedApp(folder, @"dia", cdhash);
    check("an app with the same signer names its diapatch", [DPDiapatchNamedBy(app, requirement) isEqual:cdhash]);
    check("an app from another signer names nothing", !DPDiapatchNamedBy(signedApp(folder, @"other", cdhash), requirement));
    check("without a signer to compare nothing is named", !DPDiapatchNamedBy(app, nil));
    check("an app that names nothing gives nothing", !DPDiapatchNamedBy(signedApp(folder, @"dia", nil), requirement));
    check("a name that isn't a cdhash is refused", !DPDiapatchNamedBy(signedApp(folder, @"dia", @"diapatch"), requirement));
    app = signedApp(folder, @"dia", [NSMutableData dataWithLength:20]);
    NSString *plist = [app stringByAppendingPathComponent:@"Contents/Info.plist"];
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithContentsOfFile:plist];
    info[DPDiapatchKey] = cdhash;
    [info writeToFile:plist atomically:YES];
    check("a name changed after signing is refused", !DPDiapatchNamedBy(app, requirement));
    app = signedApp(folder, @"dia", cdhash);
    NSString *own = DPRequirementOf(app);
    check("an ad hoc app vouches for itself", [DPDiapatchNamedBy(app, own) isEqual:cdhash]);
    NSMutableData *another = [cdhash mutableCopy];
    ((uint8_t *)another.mutableBytes)[0] ^= 1;
    check("an ad hoc app doesn't vouch for the next one", !DPDiapatchNamedBy(signedApp(folder, @"dia", another), own));
}

static void checkProcesses(void) {
    NSMutableData *other = [cdhashOfSelf() mutableCopy];
    ((uint8_t *)other.mutableBytes)[0] ^= 1;
    check("a process runs its own code", DPProcessRuns(getpid(), cdhashOfSelf()));
    check("a process doesn't run other code", !DPProcessRuns(getpid(), other));
    check("no name matches no process", !DPProcessRuns(getpid(), nil));
}

static int replaceOwnFile(void) {
    NSString *path = NSBundle.mainBundle.executablePath;
    NSData *before = cdhashOfSelf();
    if (unlink(path.fileSystemRepresentation) != 0 || ![NSFileManager.defaultManager copyItemAtPath:@"/usr/bin/true" toPath:path error:nil]) return 2;
    return before && [cdhashOfSelf() isEqual:before] ? 0 : 1;
}

static void checkReplacedFile(NSString *folder) {
    NSString *copy = [folder stringByAppendingPathComponent:@"diapatch"];
    [NSFileManager.defaultManager copyItemAtPath:NSBundle.mainBundle.executablePath toPath:copy error:nil];
    check("a process whose file was replaced isn't taken for the new file", runTool(@[ copy, @"replace-own-file" ]) == 0);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc > 1 && !strcmp(argv[1], "replace-own-file")) return replaceOwnFile();
        NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        checkNaming(folder);
        checkProcesses();
        checkReplacedFile(folder);
        [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
        puts(failures ? "passwords identity: failed" : "passwords identity: ok");
        return failures != 0;
    }
}
