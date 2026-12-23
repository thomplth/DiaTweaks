#import "Patches/AppIcon/AppIcon.h"

DPPatch DPAppIcon;
NSString *DPAppSupport(NSString *path) { return [NSTemporaryDirectory() stringByAppendingPathComponent:path]; }
NSImage *DPClearTile(NSImage *icon, BOOL dark) { return icon; }
#import "Patches/AppIcon/DockTile.m"

int main(void) {
    @autoreleasepool {
        NSString *domain = [@"com.diapatches.icon-test." stringByAppendingString:NSUUID.UUID.UUIDString];
        setenv("DIATWEAKS_DOMAIN", domain.UTF8String, 1);
        [DPSettingsDefaults() setBool:YES forKey:DPOwnTileKey];
        DPResumeOwnTile(NO, YES);
        BOOL keptMarker = DPOwnTileInDock();
        [DPSettingsDefaults() removePersistentDomainForName:domain];
        NSCAssert(!keptMarker, @"a launch with Dia's original asset catalog clears the remembered custom Dock tile");
        puts("all app icon tile checks passed");
    }
    return 0;
}
