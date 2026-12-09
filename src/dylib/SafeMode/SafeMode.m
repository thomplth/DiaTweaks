#import "SafeMode/SafeMode.h"
#import <dlfcn.h>
#import <mach-o/loader.h>

// Long on purpose: patches often crash only on a first resize or new tab.
static const int64_t DPSurviveSeconds = 180;

DPLaunchMode DPCurrentLaunch;
BOOL DPPaused;
static NSURL *DPStateURL, *DPPauseURL;

@interface DPSafeModeRecord : NSObject
@property(copy) NSString *build;
@property NSInteger level, crashes;
@property BOOL launching, steppedDown, localOff;
@property NSNumber *pid;
@property NSDate *launched;
@end

@implementation DPSafeModeRecord
+ (instancetype)readFrom:(NSURL *)url build:(NSString *)build {
    DPSafeModeRecord *record = [self new];
    record.build = build;
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfURL:url error:nil];
    if (![saved[@"build"] isEqual:build]) return record;
    NSNumber *(^number)(NSString *) = ^NSNumber *(NSString *key) { return [saved[key] isKindOfClass:NSNumber.class] ? saved[key] : nil; };
    record.level = MIN(MAX(number(@"level").integerValue, 0), 2);
    record.crashes = number(@"crashes").integerValue;
    record.launching = number(@"launching").boolValue;
    record.steppedDown = number(@"steppedDown").boolValue;
    record.localOff = number(@"localOff").boolValue;
    record.pid = number(@"pid");
    if ([saved[@"launched"] isKindOfClass:NSDate.class]) record.launched = saved[@"launched"];
    return record;
}

- (NSDictionary *)plist {
    NSMutableDictionary *plist = [@{ @"build": self.build ?: @"", @"level": @(self.level), @"crashes": @(self.crashes),
                                     @"launching": @(self.launching), @"steppedDown": @(self.steppedDown) } mutableCopy];
    if (self.localOff) plist[@"localOff"] = @YES;
    if (self.pid) plist[@"pid"] = self.pid;
    if (self.launched) plist[@"launched"] = self.launched;
    return plist;
}
@end

static DPSafeModeRecord *DPRecord;

static void DPMakeFolder(void) {
    [NSFileManager.defaultManager createDirectoryAtURL:DPStateURL.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
}

static void DPSaveState(void) {
    if (!DPRecord || !DPStateURL) return;
    DPMakeFolder();
    NSData *plist = [NSPropertyListSerialization dataWithPropertyList:DPRecord.plist format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
    [plist writeToURL:DPStateURL options:NSDataWritingAtomic error:nil];
}

BOOL DPPauseSaved(void) { return [NSFileManager.defaultManager fileExistsAtPath:DPPauseURL.path]; }

BOOL DPLocalSafeModeOff(void) { return DPRecord.localOff; }

void DPSetLocalSafeModeOff(BOOL off) {
    if (!DPRecord) return;
    DPRecord.localOff = off;
    DPSaveState();
}

// Local.m owns the folder, but this file is linked on its own in tests, so resolve the path here.
static BOOL DPLocalFolderHasTweaks(void) {
    const char *home = getenv("DIAPATCH_HOME");
    NSString *base = home && *home ? @(home)
                                   : [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                                         stringByAppendingPathComponent:@"DiaPatches"];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:[base stringByAppendingPathComponent:@"local"] error:NULL])
        if (![name hasPrefix:@"."] && ![name isEqual:@"README.md"]) return YES;
    return NO;
}

void DPSetPaused(BOOL paused) {
    DPPaused = paused;
    if (!DPPauseURL) return;
    if (paused) {
        DPMakeFolder();
        [NSData.data writeToURL:DPPauseURL options:NSDataWritingAtomic error:nil];
    } else [NSFileManager.defaultManager removeItemAtURL:DPPauseURL error:nil];
}

BOOL DPIsChildProcess(void) {
    NSProcessInfo *process = NSProcessInfo.processInfo;
    NSString *name = process.processName;
    if ([name hasPrefix:@"Dia Helper"] || [name isEqualToString:@"chrome_crashpad_handler"]) return YES;
    NSArray<NSString *> *args = process.arguments;
    for (NSUInteger i = 1; i < args.count; i++)
        if ([args[i] hasPrefix:@"--type="] || [args[i] hasPrefix:@"--utility-sub-type="]) return YES;
    return NO;
}

static NSString *DPBuildUUID(const struct mach_header_64 *header) {
    const struct load_command *command = (const void *)(header + 1);
    for (uint32_t i = 0; i < header->ncmds; i++, command = (const void *)((const uint8_t *)command + command->cmdsize))
        if (command->cmd == LC_UUID) return [[NSUUID alloc] initWithUUIDBytes:((const struct uuid_command *)command)->uuid].UUIDString;
    return @"";
}

static BOOL DPReportHasPid(NSURL *report, NSArray<NSData *> *needles) {
    NSData *head = [[NSFileHandle fileHandleForReadingFromURL:report error:nil] readDataUpToLength:64 * 1024 error:nil];
    for (NSData *needle in needles)
        if ([head rangeOfData:needle options:0 range:NSMakeRange(0, head.length)].location != NSNotFound) return YES;
    return NO;
}

static BOOL DPCrashed(DPSafeModeRecord *record) {
    NSDate *launched = record.launched;
    if (!launched) return YES;
    NSNumber *pid = record.pid;
    if (!pid) return NO;
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *prefix = [NSProcessInfo.processInfo.processName stringByAppendingString:@"-"];
    NSArray<NSData *> *needles = @[ [[NSString stringWithFormat:@"\"pid\" : %@,", pid] dataUsingEncoding:NSUTF8StringEncoding],
                                    [[NSString stringWithFormat:@"\"pid\":%@,", pid] dataUsingEncoding:NSUTF8StringEncoding] ];
    NSURL *reports = [files.homeDirectoryForCurrentUser URLByAppendingPathComponent:@"Library/Logs/DiagnosticReports"];
    for (NSURL *url in [files contentsOfDirectoryAtURL:reports includingPropertiesForKeys:@[NSURLContentModificationDateKey] options:0 error:nil]) {
        if (![url.lastPathComponent hasPrefix:prefix] || ![url.pathExtension isEqual:@"ips"]) continue;
        NSDate *modified = nil;
        [url getResourceValue:&modified forKey:NSURLContentModificationDateKey error:nil];
        if ([modified isKindOfClass:NSDate.class] && [modified compare:launched] != NSOrderedAscending && DPReportHasPid(url, needles)) return YES;
    }
    return NO;
}

static void DPSurvived(void) {
    if (!DPRecord.launching || DPRecord.pid.intValue != getpid()) return;
    // A newer relaunch, or diatweaks resume retrying a parked safe mode, may already own safe-mode.plist.
    NSNumber *owner = [NSDictionary dictionaryWithContentsOfURL:DPStateURL error:nil][@"pid"];
    if (![owner isKindOfClass:NSNumber.class] || owner.intValue != getpid()) return;
    DPRecord.launching = NO;
    // Level 2 skips Settings, so one clean launch steps down to 1 once per build; `diatweaks resume` retries after that.
    if (DPCurrentLaunch == DPLaunchSafeWithoutSettings && !DPRecord.steppedDown) {
        DPRecord.level = 1;
        DPRecord.steppedDown = YES;
    }
    DPSaveState();
}

static DPLaunchMode DPModeFor(NSInteger level, BOOL paused) {
    if (level >= 2) return DPLaunchSafeWithoutSettings;
    if (level == 1) return DPLaunchSafe;
    return paused ? DPLaunchPaused : DPLaunchNormal;
}

void DPBeginLaunch(void) {
    if (DPIsChildProcess()) return;
    Dl_info info = { 0 };
    if (!dladdr((const void *)DPBeginLaunch, &info) || !info.dli_fname || !info.dli_fbase) return;
    DPStateURL = [NSURL fileURLWithPath:[@(info.dli_fname).stringByDeletingLastPathComponent stringByAppendingPathComponent:@"safe-mode.plist"]];
    DPPauseURL = [DPStateURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"paused"];
    DPPaused = DPPauseSaved();
    DPRecord = [DPSafeModeRecord readFrom:DPStateURL build:DPBuildUUID(info.dli_fbase)];
    DPOnQuit(^{ DPSurvived(); });
    // Crashes while paused neither count toward nor reset safe mode.
    if (DPPaused) {
        DPCurrentLaunch = DPModeFor(DPRecord.level, YES);
        return;
    }
    NSInteger crashes = DPRecord.launching ? DPRecord.crashes + DPCrashed(DPRecord) : 0;
    if (crashes >= 2) {
        // Try the user's own tweaks alone first: dropping 100 official ones to fix one local file is a bad trade.
        if (!DPRecord.localOff && DPLocalFolderHasTweaks()) {
            DPRecord.localOff = YES;
            crashes = 0;
        } else if (DPRecord.level < 2) {
            DPRecord.level++;
            crashes = 0;
        }
    }
    DPCurrentLaunch = DPModeFor(DPRecord.level, NO);
    DPRecord.crashes = crashes;
    DPRecord.launching = YES;
    DPRecord.launched = NSDate.date;
    DPRecord.pid = @(getpid());
    DPSaveState();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, DPSurviveSeconds * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ DPSurvived(); });
}

void DPLeaveSafeMode(void) {
    DPSafeModeRecord *fresh = [DPSafeModeRecord new];
    fresh.build = DPRecord.build ?: @"";
    DPRecord = fresh;
    DPSaveState();
}
