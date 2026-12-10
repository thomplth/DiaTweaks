#import <dlfcn.h>
#import <objc/runtime.h>
#import <unistd.h>
#import "StdPatch/StdPatch.h"

static const char *DPTestDylib;
static int DPTestDladdr(const void *address, Dl_info *info) {
    int found = dladdr(address, info);
    info->dli_fname = DPTestDylib;
    return found;
}
#define dladdr DPTestDladdr

static void (^DPQuit)(void);
void DPOnQuit(void (^block)(void)) { DPQuit = [block copy]; }

#import "SafeMode/SafeMode.m"

extern const struct mach_header_64 _mh_execute_header;

static void child(const char *support, const char *home) {
    @autoreleasepool {
        NSURL *reports = [NSURL fileURLWithPath:@(home)];
        class_replaceMethod(NSFileManager.class, @selector(homeDirectoryForCurrentUser), imp_implementationWithBlock(^NSURL *(id self) { return reports; }), "@@:");
        DPTestDylib = [[@(support) stringByAppendingPathComponent:@"DiaPatches.dylib"] fileSystemRepresentation];
        // Keep DPLocalFolderHasTweaks off the real local folder, which would change the crash path.
        setenv("DIAPATCH_HOME", support, 1);
        DPBeginLaunch();
        printf("level %ld paused %d\n", (long)DPSafeLevel(), DPPaused);
        fflush(stdout);
        char command[16] = "";
        if (fgets(command, sizeof command, stdin)) {
            if (!strncmp(command, "quit", 4)) DPQuit();
            else if (!strncmp(command, "pause", 5)) DPSetPaused(YES);
        }
        printf("done\n");
        fflush(stdout);
        _exit(0);
    }
}

@interface DPChildLaunch : NSObject
@property NSTask *task;
@property NSFileHandle *input, *output;
@property NSInteger level;
@property BOOL paused;
@end
@implementation DPChildLaunch
- (NSString *)line {
    NSMutableData *line = [NSMutableData data];
    for (NSData *byte = [self.output readDataOfLength:1]; byte.length && *(const char *)byte.bytes != '\n'; byte = [self.output readDataOfLength:1]) [line appendData:byte];
    return [[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding];
}
- (void)end:(NSString *)command {
    [self.input writeData:[[command stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
    [self line];
    [self.task waitUntilExit];
}
@end

static NSString *support, *home;
static int failures;

static DPChildLaunch *launchWithArgs(NSArray<NSString *> *extra) {
    DPChildLaunch *launch = [DPChildLaunch new];
    NSPipe *in = [NSPipe pipe], *out = [NSPipe pipe];
    launch.task = [NSTask new];
    launch.task.executableURL = [NSURL fileURLWithPath:NSBundle.mainBundle.executablePath];
    launch.task.arguments = [@[ @"child", support, home ] arrayByAddingObjectsFromArray:extra];
    launch.task.standardInput = in;
    launch.task.standardOutput = out;
    launch.input = in.fileHandleForWriting;
    launch.output = out.fileHandleForReading;
    [launch.task launchAndReturnError:nil];
    NSString *line = [launch line];
    launch.level = [[line substringFromIndex:6] integerValue];
    launch.paused = [line containsString:@"paused 1"];
    return launch;
}

static DPChildLaunch *launch(void) { return launchWithArgs(@[]); }

static NSDictionary *state(void) { return [NSDictionary dictionaryWithContentsOfFile:[support stringByAppendingPathComponent:@"safe-mode.plist"]]; }

static void expect(BOOL ok, NSString *what) {
    if (ok) return;
    failures++;
    printf("FAIL %s\n", what.UTF8String);
}

static void leaveCrashed(DPChildLaunch *launch) {
    [launch end:@"crash"];
    NSString *folder = [home stringByAppendingPathComponent:@"Library/Logs/DiagnosticReports"];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *report = [NSString stringWithFormat:@"%@-%d.ips", NSProcessInfo.processInfo.processName, launch.task.processIdentifier];
    [[NSString stringWithFormat:@"{\n  \"pid\" : %d,\n}\n", launch.task.processIdentifier] writeToFile:[folder stringByAppendingPathComponent:report] atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

int main(int argc, const char *argv[]) {
    if (argc >= 4 && !strcmp(argv[1], "child")) child(argv[2], argv[3]);
    @autoreleasepool {
        NSString *temporary = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
        support = [temporary stringByAppendingPathComponent:@"support"];
        home = [temporary stringByAppendingPathComponent:@"home"];
        [NSFileManager.defaultManager createDirectoryAtPath:support withIntermediateDirectories:YES attributes:nil error:nil];

        DPChildLaunch *first = launch();
        expect([state()[@"launching"] boolValue] && [state()[@"pid"] intValue] == first.task.processIdentifier, @"a launch marks the file with its pid");
        [first end:@"quit"];
        expect(![state()[@"launching"] boolValue], @"a launch that quits clears the marker");

        DPChildLaunch *old = launch(), *relaunched = launch();
        [old end:@"quit"];
        expect([state()[@"launching"] boolValue] && [state()[@"pid"] intValue] == relaunched.task.processIdentifier, @"the old process leaves the new process's marker alone");
        leaveCrashed(relaunched);
        DPChildLaunch *next = launch(), *again = launch();
        expect([state()[@"crashes"] integerValue] == 1, @"the crash of the relaunched Dia is counted");
        [next end:@"quit"];
        leaveCrashed(again);
        DPChildLaunch *last = launch();
        expect(last.level == 1, @"two crashes of relaunched Dias turn safe mode on");
        [last end:@"quit"];

        NSString *pause = [support stringByAppendingPathComponent:@"paused"];
        [NSData.data writeToFile:pause atomically:YES];
        DPChildLaunch *paused = launch();
        expect(paused.paused, @"a launch with the pause file reports paused");
        leaveCrashed(paused);
        DPChildLaunch *stillPaused = launch();
        expect(stillPaused.paused, @"a crash while paused leaves the pause alone");
        expect([state()[@"crashes"] integerValue] == 0, @"a crash while paused isn't counted");
        [stillPaused end:@"quit"];
        [NSFileManager.defaultManager removeItemAtPath:pause error:nil];
        DPChildLaunch *resumed = launch();
        expect(!resumed.paused, @"removing the pause file resumes");
        [resumed end:@"quit"];

        [NSData.data writeToFile:pause atomically:YES];
        DPChildLaunch *pausedCrash = launch();
        leaveCrashed(pausedCrash);
        [NSFileManager.defaultManager removeItemAtPath:pause error:nil];
        DPChildLaunch *afterPausedCrash = launch();
        expect(!afterPausedCrash.paused && [state()[@"crashes"] integerValue] == 0 && afterPausedCrash.level == 1,
               @"a crash while paused is not counted on the next unpaused launch");
        [afterPausedCrash end:@"quit"];

        DPChildLaunch *unpausedCrash = launch();
        leaveCrashed(unpausedCrash);
        [NSData.data writeToFile:pause atomically:YES];
        DPChildLaunch *cleanPaused = launch();
        [cleanPaused end:@"quit"];
        [NSFileManager.defaultManager removeItemAtPath:pause error:nil];
        DPChildLaunch *afterCleanPaused = launch();
        expect([state()[@"crashes"] integerValue] == 1, @"a clean paused launch preserves a prior unpaused crash");
        [afterCleanPaused end:@"quit"];

        NSMutableDictionary *levelTwo = [state() mutableCopy];
        levelTwo[@"level"] = @2;
        levelTwo[@"steppedDown"] = @NO;
        levelTwo[@"launching"] = @NO;
        [levelTwo writeToFile:[support stringByAppendingPathComponent:@"safe-mode.plist"] atomically:YES];
        [NSData.data writeToFile:pause atomically:YES];
        DPChildLaunch *pausedL2 = launch();
        expect(pausedL2.level == 2, @"paused launch preserves level 2");
        [pausedL2 end:@"quit"];
        expect([state()[@"level"] integerValue] == 2, @"a clean paused launch does not step down level 2");
        [NSFileManager.defaultManager removeItemAtPath:pause error:nil];

        [NSFileManager.defaultManager removeItemAtPath:[support stringByAppendingPathComponent:@"safe-mode.plist"] error:nil];
        NSMutableArray<NSNumber *> *levels = [NSMutableArray new];
        DPChildLaunch *cycle = launch();
        for (NSString *step in @[ @"crash", @"crash", @"crash", @"crash", @"quit", @"crash", @"crash", @"quit" ]) {
            if ([step isEqual:@"crash"]) leaveCrashed(cycle);
            else [cycle end:@"quit"];
            cycle = launch();
            [levels addObject:@(cycle.level)];
        }
        expect([levels isEqual:@[ @0, @1, @1, @2, @1, @1, @2, @2 ]], [NSString stringWithFormat:@"crash, crash, clean, crash, crash, clean parks at level 2 after one step down, got %@", levels]);
        [cycle end:@"quit"];
        expect([state()[@"level"] integerValue] == 2 && [state()[@"steppedDown"] boolValue], @"a parked level 2 stays parked after a clean launch");
        NSMutableDictionary *retry = [state() mutableCopy];
        retry[@"level"] = @1;
        retry[@"crashes"] = @0;
        retry[@"launching"] = @NO;
        [retry removeObjectForKey:@"pid"];
        [retry writeToFile:[support stringByAppendingPathComponent:@"safe-mode.plist"] atomically:YES];
        DPChildLaunch *retried = launch();
        expect(retried.level == 1, @"the record diatweaks resume writes for a parked safe mode launches with Settings");
        [retried end:@"quit"];
        expect([state()[@"level"] integerValue] == 1, @"a clean launch after diatweaks resume stays at level 1");

        [NSFileManager.defaultManager removeItemAtPath:[support stringByAppendingPathComponent:@"safe-mode.plist"] error:nil];
        DPChildLaunch *browser = launch();
        pid_t browserPid = browser.task.processIdentifier;
        for (NSString *flag in @[ @"--type=renderer", @"--type=gpu-process", @"--type=utility", @"--utility-sub-type=network.mojom.NetworkService" ]) {
            DPChildLaunch *helper = launchWithArgs(@[ flag ]);
            expect(helper.level == 0, [NSString stringWithFormat:@"child %@ leaves safe mode off", flag]);
            leaveCrashed(helper);
        }
        expect([state()[@"pid"] intValue] == browserPid && [state()[@"crashes"] integerValue] == 0 && [state()[@"level"] integerValue] == 0,
               @"crashed Chromium child processes never overwrite browser pid or increment SafeMode crashes");
        [browser end:@"quit"];
        expect(![state()[@"launching"] boolValue], @"browser still clears launching marker cleanly after child helper exits");

        NSMutableDictionary *corrupt = [state() mutableCopy];
        corrupt[@"launching"] = @YES;
        corrupt[@"launched"] = @"not-a-date";
        corrupt[@"pid"] = @"not-a-pid";
        corrupt[@"level"] = @(-5);
        [corrupt writeToFile:[support stringByAppendingPathComponent:@"safe-mode.plist"] atomically:YES];
        DPChildLaunch *afterCorrupt = launch();
        expect(afterCorrupt.level == 0, @"corrupt negative level and non-NSDate launched handled cleanly without crashing");
        [afterCorrupt end:@"quit"];

        DPChildLaunch *compactCrash = launch();
        [compactCrash end:@"crash"];
        NSString *folder = [home stringByAppendingPathComponent:@"Library/Logs/DiagnosticReports"];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *compactReport = [NSString stringWithFormat:@"%@-compact-%d.ips", NSProcessInfo.processInfo.processName, compactCrash.task.processIdentifier];
        [[NSString stringWithFormat:@"{\"pid\":%d,\"other\":1}\n", compactCrash.task.processIdentifier]
            writeToFile:[folder stringByAppendingPathComponent:compactReport] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        DPChildLaunch *afterCompact = launch();
        expect([state()[@"crashes"] integerValue] == 1, @"compact .ips pid format is counted as a crash");
        [afterCompact end:@"quit"];

        NSString *stateFile = [support stringByAppendingPathComponent:@"safe-mode.plist"];
        NSString *build = DPBuildUUID(&_mh_execute_header);
        NSString *bigReport = [NSString stringWithFormat:@"%@-big-%d.ips", NSProcessInfo.processInfo.processName, getpid()];
        DPChildLaunch *bigCrash = launch();
        [bigCrash end:@"crash"];
        NSMutableString *big = [NSMutableString stringWithFormat:@"{\n  \"pid\" : %d,\n", bigCrash.task.processIdentifier];
        for (int i = 0; i < 4096; i++) [big appendString:@"  \"padding\" : \"0123456789012345678901234567890123456789\",\n"];
        [big writeToFile:[folder stringByAppendingPathComponent:bigReport] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        DPChildLaunch *afterBig = launch();
        expect([state()[@"crashes"] integerValue] == 1, @"a crash report larger than the part we read still counts by its pid");
        [afterBig end:@"quit"];

        NSDictionary *wrongTypes = @{ @"build" : build, @"level" : @[ @1 ], @"crashes" : @{}, @"launching" : @"yes", @"pid" : @[ @1 ], @"launched" : @5, @"steppedDown" : @[], @"localOff" : @"x" };
        NSArray<NSData *> *broken = @[
            NSData.data,
            [@"<?xml version=\"1.0\"?><plist version=\"1.0\"><array><string>x</string></array></plist>" dataUsingEncoding:NSUTF8StringEncoding],
            [NSData dataWithBytes:"\x00\xff\xfe not a plist \x80" length:sizeof "\x00\xff\xfe not a plist \x80" - 1],
            [NSPropertyListSerialization dataWithPropertyList:wrongTypes format:NSPropertyListXMLFormat_v1_0 options:0 error:nil],
        ];
        for (NSData *bytes in broken) {
            [bytes writeToFile:stateFile atomically:YES];
            DPChildLaunch *afterBroken = launch();
            expect(afterBroken.level == 0 && [state()[@"launching"] boolValue], @"an unreadable or mistyped safe-mode.plist starts a fresh one");
            [afterBroken end:@"quit"];
            expect([state() isKindOfClass:NSDictionary.class] && ![state()[@"launching"] boolValue] && [state()[@"build"] isEqual:build], @"the fresh safe-mode.plist is a valid dictionary again");
        }

        [NSFileManager.defaultManager removeItemAtPath:support error:nil];
        DPChildLaunch *noFolder = launch();
        expect([state()[@"launching"] boolValue], @"a launch recreates a missing DiaPatches folder to write its marker");
        [NSFileManager.defaultManager removeItemAtPath:support error:nil];
        [noFolder end:@"pause"];
        expect([NSFileManager.defaultManager fileExistsAtPath:pause], @"pausing recreates a missing DiaPatches folder to write the pause file");
        [NSFileManager.defaultManager removeItemAtPath:pause error:nil];

        [NSFileManager.defaultManager removeItemAtPath:temporary error:nil];
    }
    if (!failures) printf("all launch guard checks passed\n");
    return failures ? 1 : 0;
}
