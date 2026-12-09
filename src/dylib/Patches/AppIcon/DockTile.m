#import "AppIcon.h"
#import <objc/message.h>

typedef NS_ENUM(NSUInteger, DPDockTilePhase) { DPDockNative, DPDockCustom, DPDockHandingBack };

static DPDockTilePhase DPDockPhase;
static NSUInteger DPHandbacks;
static BOOL DPSettingDockIcon;
static NSString *const DPOwnTileKey = @"appIconOwnTile";

// 0-2 default, 3-5 clear (3 auto, 5 dark), 6-8 tinted.
static unsigned DPIconStyle(void) {
    static Class configuration;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ configuration = NSClassFromString(@"SLSIconAppearanceConfiguration"); });
    SEL fetch = NSSelectorFromString(@"fetchCurrentIconAppearanceConfiguration"), theme = NSSelectorFromString(@"iconAppearanceTheme");
    id current = [configuration respondsToSelector:fetch] ? ((id (*)(id, SEL))objc_msgSend)(configuration, fetch) : nil;
    return [current respondsToSelector:theme] ? ((unsigned (*)(id, SEL))objc_msgSend)(current, theme) : 1;
}

static void DPSetTileImage(NSImage *image) {
    BOOL wasSetting = DPSettingDockIcon;
    DPSettingDockIcon = YES;
    @try {
        NSApp.applicationIconImage = image;
        if (!image) {
            NSApp.dockTile.contentView = nil;
            [NSApp.dockTile display];
        }
    } @finally {
        DPSettingDockIcon = wasSetting;
    }
}

static void DPDrawTile(void) {
    NSImage *icon = [NSWorkspace.sharedWorkspace iconForFile:NSBundle.mainBundle.bundlePath];
    icon.size = NSMakeSize(512, 512);
    unsigned style = DPIconStyle();
    BOOL dark = style == 5 || (style == 3 && [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]] == NSAppearanceNameDarkAqua);
    DPSetTileImage(style >= 3 && style <= 5 ? DPClearTile(icon, dark) : icon);
}

static void DPReturnToNativeTile(void) {
    DPDockTilePhase previous = DPDockPhase;
    DPDockPhase = DPDockNative;
    [DPSettingsDefaults() removeObjectForKey:DPOwnTileKey];
    if (previous != DPDockNative) DPSetTileImage(nil);
}

static void DPIconStyleDidChange(NSNotification *note) {
    if (DPDockPhase == DPDockNative) return;
    DPDockPhase = DPDockHandingBack;
    DPDrawTile();
    NSUInteger current = ++DPHandbacks;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC * 500), dispatch_get_main_queue(), ^{
        if (current == DPHandbacks && DPDockPhase == DPDockHandingBack) DPReturnToNativeTile();
    });
}

void DPDrawOwnTile(void) {
    DPDockPhase = DPDockCustom;
    [DPSettingsDefaults() setBool:YES forKey:DPOwnTileKey];
    DPDrawTile();
}

BOOL DPOwnTileInDock(void) { return [DPSettingsDefaults() boolForKey:DPOwnTileKey]; }

void DPResumeOwnTile(BOOL linked, BOOL enabled) {
    if (!linked) return DPReturnToNativeTile();
    if (enabled || DPOwnTileInDock()) dispatch_async(dispatch_get_main_queue(), ^{ DPDrawOwnTile(); });
}

static void DPDockTile_setContentView(NSDockTile *self, SEL _cmd, NSView *view) {
    if (!DPAppIcon.on || DPSettingDockIcon) DPCallOriginal(DPDockTile_setContentView, self, view);
}

void DPInstallDockTile(void) {
    DPHook("NSDockTile", @selector(setContentView:), (IMP)DPDockTile_setContentView);
    [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:@"NSWorkspaceIconAppearanceConfigurationDidChangeNotification" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DPIconStyleDidChange(note); }];
    [NSDistributedNotificationCenter.defaultCenter addObserverForName:@"AppleInterfaceThemeChangedNotification" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) { DPIconStyleDidChange(note); }];
}
