#import "sidebar-grain-render.h"

// Mirrors Dia's Swift view KVC bridge.
@interface DPTestSwiftView : NSView
@property NSDictionary *itemViews;
@property BOOL isSelected;
@end
@implementation DPTestSwiftView
- (id)safeSwiftValueForKey:(NSString *)key { return [self valueForKey:key]; }
@end

@interface DPGrainVisibleWindow : NSWindow
@end
@implementation DPGrainVisibleWindow
- (BOOL)isVisible { return YES; }
@end

static NSView *DPTestHostView(const char *name, NSRect frame) {
    Class cls = objc_getClass(name);
    if (!cls) {
        cls = objc_allocateClassPair(!strcmp(name, DPDiaSpaceSwitcher) ? DPTestSwiftView.class : NSView.class, name, 0);
        objc_registerClassPair(cls);
    }
    return [[cls alloc] initWithFrame:frame];
}

static NSUInteger DPTextureCount(NSView *host) {
    NSUInteger count = 0;
    for (NSView *view in host.subviews) count += [view isKindOfClass:DPSidebarGrainView.class];
    return count;
}

static void DPTestTextureProfiles(NSWindow *window, NSView *sidebar, NSView *footer) {
    NSUserDefaults *defaults = DPSettingsDefaults();
    [window.contentView addSubview:sidebar]; [sidebar addSubview:footer];
    DPTestSwiftView *switcher = (id)DPTestHostView(DPDiaSpaceSwitcher, NSMakeRect(0, 0, 100, 28));
    DPTestSwiftView *first = [DPTestSwiftView new], *second = [DPTestSwiftView new];
    switcher.itemViews = @{ @"A" : first, @"B" : second };
    first.isSelected = YES;
    [sidebar addSubview:switcher];
    assert([DPGrainSpaceOf(sidebar) isEqual:@"A"]);
    DPGrainSave(@"sidebarGrainAmount", @100, @"B");
    DPGrainSave(@"sidebarGrainMaterial", @"denim", @"B");
    DPGrainSave(@"sidebarGrain", @NO, @"A");
    DPRefreshSidebarGrain();
    DPSidebarGrainView *grain = (id)[sidebar.subviews filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self isKindOfClass: %@", DPSidebarGrainView.class]].firstObject;
    // The test window is never active.
    grain.tracksWindowActivity = NO;
    [grain reloadSettings];
    assert(grain && [[grain valueForKey:@"_grainOpacity"] doubleValue] == 0);
    first.isSelected = NO; second.isSelected = YES;
    assert([DPGrainSpaceOf(sidebar) isEqual:@"B"]);
    DPRefreshSidebarGrain();
    assert([[grain valueForKey:@"_grainOpacity"] doubleValue] > 0.5 && [[grain valueForKey:@"_material"] isEqual:@"denim"]);
    [defaults removeObjectForKey:@"sidebarGrainProfiles"];
    DPRefreshSidebarGrain();
    assert([[grain valueForKey:@"_grainOpacity"] doubleValue] < 0.5 && ![[grain valueForKey:@"_material"] isEqual:@"denim"]);
    [switcher removeFromSuperview];
}

void DPTestTextureHosts(void) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 500)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    NSView *sidebar = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 500)];
    NSView *footer = DPTestHostView(DPDiaSidebarFooter, NSMakeRect(0, 0, 200, 40));
    NSView *strip = DPTestHostView(DPDiaTabStrip, NSMakeRect(0, 460, 600, 40));
    NSView *content = DPTestHostView(DPDiaContentContainer, NSMakeRect(0, 0, 600, 480));
    // Registered before the first lookup, as in Dia: a class that isn't there is only looked for again when a library loads.
    DPTestHostView(DPDiaSpaceSwitcher, NSZeroRect);
    DPTestHostView(DPDiaSidebarHeader, NSZeroRect);
    DPTestHostView(DPDiaSidebarCorner, NSZeroRect);
    [window.contentView addSubview:content];
    [window.contentView addSubview:sidebar]; [sidebar addSubview:footer];
    [window.contentView addSubview:strip];
    DPSidebarGrain.on = YES;
    DPTrackGrainHost(sidebar); DPTrackGrainHost(strip);
    assert(DPTextureCount(sidebar) == 1 && DPTextureCount(strip) == 0);
    sidebar.hidden = YES; footer.hidden = YES;
    DPRefreshSidebarGrain();
    assert(DPTextureCount(strip) == 0);
    [footer removeFromSuperview]; DPRefreshSidebarGrain();
    assert(DPTextureCount(sidebar) == 0 && DPTextureCount(strip) == 1);
    DPSidebarGrainView *grain = (id)strip.subviews.firstObject;
    assert([grain isKindOfClass:DPSidebarGrainView.class] && ![grain hitTest:NSMakePoint(10, 10)]);
    grain.frame = NSMakeRect(80, 0, 520, 40);
    assert(NSEqualRects(grain.frame, NSMakeRect(0, 20, 600, 20)));
    content.frame = NSMakeRect(0, 0, 600, 470); DPRefreshSidebarGrain();
    assert(NSEqualRects(grain.frame, NSMakeRect(0, 10, 600, 30)));
    NSWindow *other = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 300, 500)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    [other.contentView addSubview:sidebar]; [sidebar addSubview:footer];
    DPRefreshSidebarGrain(); assert(DPTextureCount(strip) == 1);
    DPTestTextureMenu(window, strip);
    DPSidebarGrain.on = NO; DPRefreshSidebarGrain();
    assert(DPTextureCount(sidebar) == 0 && DPTextureCount(strip) == 0);
    DPTrackGrainHost(sidebar); DPTrackGrainHost(strip);
    assert(DPTextureCount(sidebar) == 0 && DPTextureCount(strip) == 0);
    DPSidebarGrain.on = YES; DPTrackGrainHost(strip);
    assert(DPTextureCount(strip) == 1);
    DPSidebarGrain.on = NO; DPTrackGrainHost(strip);
    assert(DPTextureCount(strip) == 0);
    [strip removeFromSuperview];
    DPSidebarGrain.on = YES;
    DPTestTextureProfiles(window, sidebar, footer);
    DPSidebarGrain.on = NO; DPRefreshSidebarGrain();
    [sidebar removeFromSuperview];
    NSWindow *win163 = [[DPGrainVisibleWindow alloc] initWithContentRect:NSMakeRect(0, 0, 600, 500)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    NSView *sidebar163 = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 500)];
    NSView *header163 = DPTestHostView(DPDiaSidebarHeader, NSMakeRect(0, 0, 200, 50));
    NSView *corner163 = DPTestHostView(DPDiaSidebarCorner, NSMakeRect(0, 0, 128, 50));
    NSView *cornerHeader163 = DPTestHostView(DPDiaSidebarHeader, NSMakeRect(0, 0, 128, 50));
    NSView *strip163 = DPTestHostView(DPDiaTabStrip, NSMakeRect(0, 460, 600, 40));
    NSView *content163 = DPTestHostView(DPDiaContentContainer, NSMakeRect(200, 0, 400, 500));
    [sidebar163 addSubview:header163];
    [corner163 addSubview:cornerHeader163];
    [win163.contentView addSubview:content163];
    [win163.contentView addSubview:sidebar163];
    [win163.contentView addSubview:corner163];
    [win163.contentView addSubview:strip163];
    DPSidebarGrain.on = YES;
    assert([DPVerifyGrainHosts(&DPSidebarGrain) isEqual:@"tab texture is missing"]);
    DPTrackGrainHost(sidebar163);
    DPTrackGrainHost(corner163);
    DPTrackGrainHost(strip163);
    assert(DPTextureCount(sidebar163) == 1 && DPTextureCount(corner163) == 0 && DPTextureCount(strip163) == 0);
    assert(DPVerifyGrainHosts(&DPSidebarGrain) == nil);
    DPSidebarGrain.on = NO;
    DPRefreshSidebarGrain();
    assert(DPTextureCount(sidebar163) == 0 && DPVerifyGrainHosts(&DPSidebarGrain) == nil);
    [sidebar163 removeFromSuperview];
    [corner163 removeFromSuperview];
    [strip163 removeFromSuperview];
    [win163 orderOut:nil];
}
