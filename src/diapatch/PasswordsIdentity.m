#import <Security/Security.h>
#import <libproc.h>
#import "PasswordsParts.h"

static NSData *cdhashOf(SecStaticCodeRef code) {
    CFDictionaryRef info = NULL;
    NSData *cdhash = nil;
    if (SecCodeCopySigningInformation(code, kSecCSDefaultFlags, &info) == errSecSuccess)
        cdhash = ((__bridge NSDictionary *)info)[(__bridge NSString *)kSecCodeInfoUnique];
    if (info) CFRelease(info);
    return cdhash;
}

static NSData *cdhashOnDisk(NSString *path) {
    SecStaticCodeRef code = NULL;
    NSData *cdhash = nil;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:path], kSecCSDefaultFlags, &code) == errSecSuccess
        && SecStaticCodeCheckValidity(code, kSecCSDoNotValidateResources, NULL) == errSecSuccess)
        cdhash = cdhashOf(code);
    if (code) CFRelease(code);
    return cdhash;
}

int csops(pid_t pid, unsigned int operation, void *bytes, size_t size);

// Asks the kernel, because Security reads the file at this process's path, which an install may have replaced.
static NSData *cdhashOfSelf(void) {
    static const unsigned int kCopyCDHash = 5;
    NSMutableData *cdhash = [NSMutableData dataWithLength:20];
    return csops(getpid(), kCopyCDHash, cdhash.mutableBytes, cdhash.length) == 0 ? cdhash : nil;
}

static BOOL runs(NSDictionary *guest, NSData *cdhash) {
    if (!cdhash) return NO;
    NSMutableString *hex = [NSMutableString stringWithCapacity:cdhash.length * 2];
    for (NSUInteger i = 0; i < cdhash.length; i++) [hex appendFormat:@"%02x", ((const uint8_t *)cdhash.bytes)[i]];
    SecCodeRef code = NULL;
    SecRequirementRef requirement = NULL;
    BOOL matches = SecCodeCopyGuestWithAttributes(NULL, (__bridge CFDictionaryRef)guest, kSecCSDefaultFlags, &code) == errSecSuccess
        && SecRequirementCreateWithString((__bridge CFStringRef)[NSString stringWithFormat:@"cdhash H\"%@\"", hex], kSecCSDefaultFlags, &requirement) == errSecSuccess
        && SecCodeCheckValidity(code, kSecCSDefaultFlags, requirement) == errSecSuccess;
    if (requirement) CFRelease(requirement);
    if (code) CFRelease(code);
    return matches;
}

static NSString *executableOf(NSString *app) { return [app stringByAppendingPathComponent:@"Contents/MacOS/Dia"]; }

BOOL DPRunsPatchedDia(pid_t pid, NSString *app) {
    return runs(@{ (__bridge NSString *)kSecGuestAttributePid : @(pid) }, cdhashOnDisk(executableOf(app)));
}

BOOL DPTokenRuns(audit_token_t token, NSData *cdhash) {
    return runs(@{ (__bridge NSString *)kSecGuestAttributeAudit : [NSData dataWithBytes:&token length:sizeof token] }, cdhash);
}

BOOL DPRunsThisDiapatch(audit_token_t token) { return DPTokenRuns(token, cdhashOfSelf()); }

BOOL DPProcessRuns(pid_t pid, NSData *cdhash) {
    return pid > 0 && runs(@{ (__bridge NSString *)kSecGuestAttributePid : @(pid) }, cdhash);
}

NSString *const DPDiapatchKey = @"DiaPatchesDiapatch";

NSString *DPRequirementOf(NSString *app) {
    SecStaticCodeRef code = NULL;
    SecRequirementRef requirement = NULL;
    CFStringRef text = NULL;
    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:executableOf(app)], kSecCSDefaultFlags, &code) == errSecSuccess
        && SecStaticCodeCheckValidity(code, kSecCSDoNotValidateResources, NULL) == errSecSuccess
        && SecCodeCopyDesignatedRequirement(code, kSecCSDefaultFlags, &requirement) == errSecSuccess)
        SecRequirementCopyString(requirement, kSecCSDefaultFlags, &text);
    if (requirement) CFRelease(requirement);
    if (code) CFRelease(code);
    return CFBridgingRelease(text);
}

NSData *DPDiapatchNamedBy(NSString *app, NSString *requirement) {
    SecStaticCodeRef code = NULL;
    SecRequirementRef required = NULL;
    CFDictionaryRef info = NULL;
    id named = nil;
    if (requirement && SecRequirementCreateWithString((__bridge CFStringRef)requirement, kSecCSDefaultFlags, &required) == errSecSuccess
        && SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:executableOf(app)], kSecCSDefaultFlags, &code) == errSecSuccess
        && SecStaticCodeCheckValidity(code, kSecCSDoNotValidateResources, required) == errSecSuccess
        && SecCodeCopySigningInformation(code, kSecCSDefaultFlags, &info) == errSecSuccess)
        named = ((__bridge NSDictionary *)info)[(__bridge NSString *)kSecCodeInfoPList][DPDiapatchKey];
    if (info) CFRelease(info);
    if (required) CFRelease(required);
    if (code) CFRelease(code);
    return [named isKindOfClass:NSData.class] && [named length] == 20 ? named : nil;
}

pid_t DPParentOf(pid_t pid) {
    struct proc_bsdinfo info;
    return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof info) == sizeof info ? (pid_t)info.pbi_ppid : 0;
}
