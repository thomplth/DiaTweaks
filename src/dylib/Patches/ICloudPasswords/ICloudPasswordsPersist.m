#import "Patches/Common/RelaunchGate.h"
#import "Patches/ICloudPasswords/HostWriteFailure.h"
#import "StdPatch/StdPatch.h"
#import "Updates/Updates.h"
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>
#import <mach-o/getsect.h>
#import <mach-o/ldsyms.h>
#import <sys/stat.h>

extern DPPatch DPICloudPasswordsPersist;

static NSString *const kPersistHostFile = @"com.diapatches.icloudpasswords.json";
static NSString *const kAppleExtensionID = @"pejdijmoenmkgeppbflobdenhhabjlaj";

static NSString *DPPersistExtensionFolder(void) { return DPAppSupport(@"DiaPatches/icloud-passwords-persist-extension"); }

static const uint8_t kPersistRSA2048SPKIHeader[] = { 0x30, 0x82, 0x01, 0x22, 0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86,
                                                     0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00, 0x03, 0x82, 0x01, 0x0f, 0x00 };

static NSData *DPPersistNewExtensionKey(void) {
    NSDictionary *attributes = @{ (id)kSecAttrKeyType : (id)kSecAttrKeyTypeRSA, (id)kSecAttrKeySizeInBits : @2048 };
    SecKeyRef private = SecKeyCreateRandomKey((__bridge CFDictionaryRef)attributes, NULL);
    SecKeyRef public = private ? SecKeyCopyPublicKey(private) : NULL;
    NSData *pkcs1 = public ? CFBridgingRelease(SecKeyCopyExternalRepresentation(public, NULL)) : nil;
    if (public) CFRelease(public);
    if (private) CFRelease(private);
    if (pkcs1.length != 270) return nil;
    NSMutableData *spki = [NSMutableData dataWithBytes:kPersistRSA2048SPKIHeader length:sizeof kPersistRSA2048SPKIHeader];
    [spki appendData:pkcs1];
    return spki;
}

static NSData *DPPersistExtensionKey(void) {
    NSString *path = DPAppSupport(@"DiaPatches/icloud-passwords-persist-extension.key");
    NSString *saved = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSData *key = saved ? [[NSData alloc] initWithBase64EncodedString:saved options:0] : nil;
    if (key.length) return key;
    key = DPPersistNewExtensionKey();
    if (!key) return nil;
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    if (![[key base64EncodedStringWithOptions:0] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]) return nil;
    chmod(path.fileSystemRepresentation, 0600);
    return key;
}

static NSString *DPPersistExtensionID(NSData *key) {
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(key.bytes, (CC_LONG)key.length, digest);
    NSMutableString *extID = [NSMutableString stringWithCapacity:32];
    for (int i = 0; i < 16; i++) [extID appendFormat:@"%c%c", 'a' + (digest[i] >> 4), 'a' + (digest[i] & 0xf)];
    return extID;
}

static NSData *DPPersistPrelude(void) {
    unsigned long size = 0;
    uint8_t *bytes = getsectiondata(&_mh_dylib_header, "__TEXT", "__icp_prelude", &size);
    return bytes ? [NSData dataWithBytes:bytes length:size] : nil;
}

static NSString *DPPersistLaunchVersion(void) {
    static NSString *version;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        unsigned long long seconds = (unsigned long long)NSDate.date.timeIntervalSince1970;
        version = [NSString stringWithFormat:@"1.%llu.%llu.%llu", (seconds >> 32) & 0xffff, (seconds >> 16) & 0xffff, seconds & 0xffff];
    });
    return version;
}

#ifndef DP_PERSIST_APPLE_HELPER_PATH
static NSString *DPPersistAppleHelperPath(void) {
    NSArray<NSString *> *manifests = @[
        @"/Library/Google/Chrome/NativeMessagingHosts/com.apple.passwordmanager.json",
        @"/System/Library/Templates/Data/Library/Google/Chrome/NativeMessagingHosts/com.apple.passwordmanager.json",
        @"/System/Cryptexes/App/Library/Google/Chrome/NativeMessagingHosts/com.apple.passwordmanager.json",
    ];
    for (NSString *manifest in manifests) {
        NSData *data = [NSData dataWithContentsOfFile:manifest];
        NSDictionary *host = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSString *path = [host isKindOfClass:NSDictionary.class] && [host[@"path"] isKindOfClass:NSString.class] ? host[@"path"] : nil;
        if (path && [NSFileManager.defaultManager isExecutableFileAtPath:path]) return path;
    }
    return nil;
}
#endif

static NSString *DPFindAppleExtensionInUserData(NSString *userDataDir) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *profiles = [fm contentsOfDirectoryAtPath:userDataDir error:nil];
    NSString *bestPath = nil, *bestVersion = nil;
    for (NSString *profile in profiles) {
        NSString *extDir = [[userDataDir stringByAppendingPathComponent:profile]
            stringByAppendingPathComponent:[@"Extensions" stringByAppendingPathComponent:kAppleExtensionID]];
        NSArray<NSString *> *versions = [fm contentsOfDirectoryAtPath:extDir error:nil];
        for (NSString *ver in versions) {
            NSString *candidate = [extDir stringByAppendingPathComponent:ver];
            NSString *manifest = [candidate stringByAppendingPathComponent:@"manifest.json"];
            NSString *bg = [candidate stringByAppendingPathComponent:@"background.js"];
            if (![fm fileExistsAtPath:manifest] || ![fm fileExistsAtPath:bg]) continue;
            if (!bestVersion || [ver compare:bestVersion options:NSNumericSearch] == NSOrderedDescending) {
                bestVersion = ver;
                bestPath = candidate;
            }
        }
    }
    return bestPath;
}

#ifndef DP_PERSIST_APPLE_EXTENSION_SOURCE
static NSString *DPAppleExtensionSource(void) {
    return DPFindAppleExtensionInUserData(DPAppSupport(@"Dia/User Data"))
        ?: DPFindAppleExtensionInUserData(DPAppSupport(@"Google/Chrome"));
}
#endif

static BOOL DPStockAppleExtensionEnabled(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *userData = DPAppSupport(@"Dia/User Data");
    for (NSString *profile in [fm contentsOfDirectoryAtPath:userData error:nil]) {
        for (NSString *file in @[ @"Secure Preferences", @"Preferences" ]) {
            NSString *path = [[userData stringByAppendingPathComponent:profile] stringByAppendingPathComponent:file];
            NSData *data = [NSData dataWithContentsOfFile:path];
            if (!data) continue;
            NSDictionary *prefs = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if (![prefs isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *extensions = [prefs[@"extensions"] isKindOfClass:NSDictionary.class] ? prefs[@"extensions"] : nil;
            NSDictionary *settings = [extensions[@"settings"] isKindOfClass:NSDictionary.class] ? extensions[@"settings"] : nil;
            NSDictionary *ext = [settings[kAppleExtensionID] isKindOfClass:NSDictionary.class] ? settings[kAppleExtensionID] : nil;
            if (!ext) continue;
            NSArray *reasons = [ext[@"disable_reasons"] isKindOfClass:NSArray.class] ? ext[@"disable_reasons"] : nil;
            NSNumber *state = [ext[@"state"] isKindOfClass:NSNumber.class] ? ext[@"state"] : nil;
            BOOL enabled = (reasons.count == 0) && (!state || state.intValue == 1);
            if (enabled) return YES;
        }
    }
    return NO;
}

static DPHostWriteFailure gPersistWriteFailure;
static BOOL gPersistExtensionLoaded;

static void DPPersistRemoveHostManifests(NSString *keep) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *dir in DPHostFolders()) {
        if ([dir isEqualToString:keep]) continue;
        NSString *path = [dir stringByAppendingPathComponent:kPersistHostFile];
        if ([fm fileExistsAtPath:path]) [fm removeItemAtPath:path error:nil];
    }
}

static void DPPersistStopDaemon(void) {
    if (!DPCLITrusted()) return;
    NSString *cli = DPAppSupport(@"DiaPatches/bin/diapatch");
    if (![NSFileManager.defaultManager isExecutableFileAtPath:cli]) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:cli];
        task.arguments = @[ @"passwords-persist-stop" ];
        task.standardInput = task.standardOutput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
        if ([task launchAndReturnError:NULL]) [task waitUntilExit];
    });
}

static BOOL DPStagedExtensionReusable(NSString *folder) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *manifestPath = [folder stringByAppendingPathComponent:@"manifest.json"];
    NSString *bgPath = [folder stringByAppendingPathComponent:@"background.js"];
    if (![fm fileExistsAtPath:manifestPath] || ![fm fileExistsAtPath:bgPath]) return NO;
    NSData *data = [NSData dataWithContentsOfFile:manifestPath];
    NSDictionary *manifest = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [manifest isKindOfClass:NSDictionary.class] && [manifest[@"name"] isEqual:@"iCloud Passwords (Persistent)"];
}

static BOOL DPSetUpPersistICloudPasswords(void) {
    gPersistWriteFailure = (DPHostWriteFailure){0};
    if (!DPCLITrusted()) return NO;
    NSString *folder = DPPersistExtensionFolder();
    NSString *source = DPAppleExtensionSource();
    BOOL reuseStaged = !source && DPStagedExtensionReusable(folder);
    NSData *key = DPPersistExtensionKey();
    NSData *prelude = DPPersistPrelude();
    if ((!source && !reuseStaged) || !key || !prelude.length) return NO;

    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *error = nil;
    NSString *staging = [folder stringByAppendingFormat:@".staging.%d", getpid()];
    [fm removeItemAtPath:staging error:nil];

    if (![fm createDirectoryAtPath:folder.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&error]
        || ![fm copyItemAtPath:source ?: folder toPath:staging error:&error]) {
        gPersistWriteFailure = (DPHostWriteFailure){error, staging};
        [fm removeItemAtPath:staging error:nil];
        return NO;
    }

    [fm removeItemAtPath:[staging stringByAppendingPathComponent:@"_metadata"] error:nil];

    NSString *manifestPath = [staging stringByAppendingPathComponent:@"manifest.json"];
    NSData *manifestData = [NSData dataWithContentsOfFile:manifestPath options:0 error:&error];
    NSMutableDictionary *manifest = manifestData ? [NSJSONSerialization JSONObjectWithData:manifestData options:NSJSONReadingMutableContainers error:&error] : nil;
    if (![manifest isKindOfClass:NSMutableDictionary.class] || ![manifest[@"background"] isKindOfClass:NSMutableDictionary.class]
        || ![manifest[@"permissions"] isKindOfClass:NSArray.class]) {
        gPersistWriteFailure = (DPHostWriteFailure){error, manifestPath};
        [fm removeItemAtPath:staging error:nil];
        return NO;
    }
    NSString *origVersion = [manifest[@"version"] isKindOfClass:NSString.class] ? manifest[@"version"] : @"3.0";
    [manifest removeObjectForKey:@"update_url"];
    manifest[@"key"] = [key base64EncodedStringWithOptions:0];
    manifest[@"name"] = @"iCloud Passwords (Persistent)";
    manifest[@"version"] = DPPersistLaunchVersion();
    NSMutableArray *permissions = manifest[@"permissions"];
    if (![permissions containsObject:@"management"]) [permissions addObject:@"management"];
    if (!reuseStaged) manifest[@"version_name"] = [NSString stringWithFormat:@"%@ (DiaTweaks)", origVersion];
    NSString *bgPath = [staging stringByAppendingPathComponent:@"background.js"];
    NSData *origBG = [NSData dataWithContentsOfFile:bgPath options:0 error:&error];
    if (!origBG.length) {
        gPersistWriteFailure = (DPHostWriteFailure){error, bgPath};
        [fm removeItemAtPath:staging error:nil];
        return NO;
    }
    NSData *legacyHost = [@"com.diapatches.icloudpasswords" dataUsingEncoding:NSUTF8StringEncoding];
    if (reuseStaged && [origBG rangeOfData:legacyHost options:0 range:NSMakeRange(0, origBG.length)].location != NSNotFound) {
        NSData *separator = [@"\n})();\n\n" dataUsingEncoding:NSUTF8StringEncoding];
        NSRange end = [origBG rangeOfData:separator options:0 range:NSMakeRange(0, origBG.length)];
        if (end.location == NSNotFound || NSMaxRange(end) >= origBG.length) {
            [fm removeItemAtPath:staging error:nil];
            return NO;
        }
        origBG = [origBG subdataWithRange:NSMakeRange(NSMaxRange(end), origBG.length - NSMaxRange(end))];
        if (![origBG writeToFile:bgPath options:NSDataWritingAtomic error:&error]) {
            gPersistWriteFailure = (DPHostWriteFailure){error, bgPath};
            [fm removeItemAtPath:staging error:nil];
            return NO;
        }
    }
    NSMutableData *patchedBG = [NSMutableData dataWithCapacity:prelude.length + 1 + origBG.length];
    [patchedBG appendData:prelude];
    [patchedBG appendBytes:"\n" length:1];
    [patchedBG appendData:origBG];
    // Chromium can start the old cached worker even after loading a new manifest version.
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(patchedBG.bytes, (CC_LONG)patchedBG.length, digest);
    NSString *worker = [NSString stringWithFormat:@"background-%08x%08x.js", OSReadBigInt32(digest, 0), OSReadBigInt32(digest, 4)];
    NSString *previous = manifest[@"background"][@"service_worker"];
    if (reuseStaged && [previous isKindOfClass:NSString.class] && [previous hasPrefix:@"background-"] && [previous isEqual:previous.lastPathComponent])
        [fm removeItemAtPath:[staging stringByAppendingPathComponent:previous] error:nil];
    bgPath = [staging stringByAppendingPathComponent:worker];
    if (![patchedBG writeToFile:bgPath options:NSDataWritingAtomic error:&error]) {
        gPersistWriteFailure = (DPHostWriteFailure){error, bgPath};
        [fm removeItemAtPath:staging error:nil];
        return NO;
    }
    manifest[@"background"][@"service_worker"] = worker;
    NSData *newManifest = [NSJSONSerialization dataWithJSONObject:manifest options:NSJSONWritingPrettyPrinted error:&error];
    if (!newManifest || ![newManifest writeToFile:manifestPath options:NSDataWritingAtomic error:&error]) {
        gPersistWriteFailure = (DPHostWriteFailure){error, manifestPath};
        [fm removeItemAtPath:staging error:nil];
        return NO;
    }

    BOOL replaced = [fm fileExistsAtPath:folder]
        ? [fm replaceItemAtURL:[NSURL fileURLWithPath:folder] withItemAtURL:[NSURL fileURLWithPath:staging] backupItemName:nil
                       options:NSFileManagerItemReplacementUsingNewMetadataOnly resultingItemURL:NULL error:&error]
        : [fm moveItemAtPath:staging toPath:folder error:&error];
    if (!replaced) {
        gPersistWriteFailure = (DPHostWriteFailure){error, folder};
        [fm removeItemAtPath:staging error:nil];
        return NO;
    }

    NSString *hostFolder = DPHostFolder(YES, &error);
    if (!hostFolder) {
        gPersistWriteFailure = (DPHostWriteFailure){error, [DPHostFolders().lastObject stringByAppendingPathComponent:kPersistHostFile]};
        return NO;
    }
    NSDictionary *hostManifest = @{
        @"name" : @"com.diapatches.icloudpasswords",
        @"description" : @"DiaTweaks persistent relay to iCloud Passwords",
        @"path" : DPAppSupport(@"DiaPatches/bin/diapatch"),
        @"type" : @"stdio",
        @"allowed_origins" : @[ [NSString stringWithFormat:@"chrome-extension://%@/", DPPersistExtensionID(key)] ],
    };
    NSData *hostData = [NSJSONSerialization dataWithJSONObject:hostManifest options:NSJSONWritingPrettyPrinted error:&error];
    NSString *hostPath = [hostFolder stringByAppendingPathComponent:kPersistHostFile];
    if (!hostData || ![hostData writeToFile:hostPath options:NSDataWritingAtomic error:&error]) {
        gPersistWriteFailure = (DPHostWriteFailure){error, hostPath};
        return NO;
    }
    DPPersistRemoveHostManifests(hostFolder);
    return YES;
}

static NSString *DPPersistICloudPasswordsProblem(DPPatch *patch) {
    if (!DPPersistAppleHelperPath())
        return @"This Mac doesn’t have Apple’s iCloud Passwords helper, which comes with macOS 14 and later.";
    if (!DPCLITrusted())
        return [NSString stringWithFormat:@"%@ isn’t the diapatch this build shipped with.", DPAppSupport(@"DiaPatches/bin/diapatch")];
    NSString *folder = DPPersistExtensionFolder();
    if (!DPAppleExtensionSource() && !DPStagedExtensionReusable(folder))
        return @"Install Apple’s iCloud Passwords extension from the Chrome Web Store first.";
    if (gPersistWriteFailure.error) return DPWriteProblem(gPersistWriteFailure.path ?: folder, gPersistWriteFailure.error);
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *name in @[ @"manifest.json", @"background.js" ]) {
        NSString *file = [folder stringByAppendingPathComponent:name];
        if (![fm fileExistsAtPath:file]) return [NSString stringWithFormat:@"%@ is missing.", file];
    }
    NSString *manifest = [DPHostFolder(NO, nil) stringByAppendingPathComponent:kPersistHostFile];
    return DPRelayProblem() ?: DPHostProblem(manifest, @"com.diapatches.icloudpasswords");
}

static void DPInstallICloudPasswordsPersist(void) {
    NSString *folder = DPPersistExtensionFolder();
    if (!DPICloudPasswordsPersist.on) {
        DPPersistStopDaemon();
        [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
        DPPersistRemoveHostManifests(nil);
        DPDropExtension(folder);
        return;
    }
    if (!DPSetUpPersistICloudPasswords()) return (void)NSLog(@"DiaPatches: couldn't set up persistent iCloud Passwords");
    DPLoadExtension(folder);
    gPersistExtensionLoaded = YES;
}

static void DPApplyICloudPasswordsPersist(DPPatch *patch) {
    if (patch->on) {
        DPSetUpPersistICloudPasswords();
    } else {
        DPPersistStopDaemon();
        [NSFileManager.defaultManager removeItemAtPath:DPPersistExtensionFolder() error:nil];
        DPPersistRemoveHostManifests(nil);
    }
    if (DPRelaunchGateFor(patch, gPersistExtensionLoaded) != DPRelaunchPending || (patch->on && DPPersistICloudPasswordsProblem(patch))) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = patch->on ? @"Relaunch Dia to keep iCloud Passwords signed in" : @"Relaunch Dia to stop keeping iCloud Passwords signed in";
    if (patch->on && DPStockAppleExtensionEnabled()) {
        alert.informativeText = @"The persistent copy will disable Apple’s original extension after connecting. It stays installed for updates.";
    }
    [alert addButtonWithTitle:@"Relaunch"];
    [alert addButtonWithTitle:@"Later"];
    if ([alert runModal] == NSAlertFirstButtonReturn) DPHandOffAndQuit(@[ @"apply" ]);
}

DP_PATCH(DPICloudPasswordsPersist) {
    .key = @"persistICloudPasswords",
    .order = 104,
    .defaultOn = NO,
    .title = @"Keep iCloud Passwords Signed In",
    .detail = @"Keep iCloud Passwords authenticated across Dia relaunches. Loads a local copy of Apple’s extension and keeps Apple’s helper running with the session key in RAM only. Automatically disables the original extension to avoid duplicate codes.",
    .symbol = @"key.viewfinder",
    .tint = @"systemGreenColor",
    .section = @"Passwords",
    .relaunch = YES,
    .page = @"https://github.com/thomplth/DiaTweaks/blob/main/docs/tweaks/Keep-iCloud-Passwords-signed-in.md",
    .install = DPInstallICloudPasswordsPersist,
    .apply = DPApplyICloudPasswordsPersist,
    .ready = DPPersistICloudPasswordsProblem,
};
