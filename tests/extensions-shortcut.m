#import "Patches/ExtensionsShortcut/ExtensionsShortcut.m"

static int failures;
static void expect(BOOL ok, NSString *what) {
    if (ok) return;
    failures++;
    printf("FAIL: %s\n", what.UTF8String);
}

@interface ArcBrowser : NSObject {
@public
    __weak NSWindow *_window;
}
@property (strong) id context;
- (void)setWindow:(NSWindow *)window;
@end
@implementation ArcBrowser
- (void)setWindow:(NSWindow *)window { _window = window; }
@end

static ArcBrowser *gFocusedBrowser;
id DPBrowserOfWindow(NSWindow *window) { return gFocusedBrowser; }

@interface DPTestExtensions : NSObject
@property (copy) NSArray<NSDictionary *> *list;
@end
@implementation DPTestExtensions
- (NSArray *)listExtensions { return self.list; }
@end

@interface DPTestContext : NSObject
@property (strong) DPTestExtensions *extensions;
@end
@implementation DPTestContext
@end

@interface DPTestWindow : NSWindow
@end
@implementation DPTestWindow
- (BOOL)isVisible { return YES; }
@end

static id gMonitorToken;
static NSEvent *(^gMonitorHandler)(NSEvent *);
static id DPEvent_addMonitor(Class self, SEL _cmd, NSEventMask mask, NSEvent *(^handler)(NSEvent *)) {
    gMonitorHandler = [handler copy];
    return gMonitorToken = [NSObject new];
}
static void DPEvent_removeMonitor(Class self, SEL _cmd, id monitor) {
    if (monitor != gMonitorToken) return;
    gMonitorToken = nil;
    gMonitorHandler = nil;
}

static NSMenu *gPopped;
static BOOL DPNSMenu_popUp(NSMenu *self, SEL _cmd, NSMenuItem *item, NSPoint location, NSView *view) {
    gPopped = self;
    return YES;
}

BOOL DPShortcutMatches(NSEvent *event, DPPatch *patch) {
    return (event.modifierFlags & (NSEventModifierFlagShift | NSEventModifierFlagCommand)) == (NSEventModifierFlagShift | NSEventModifierFlagCommand)
        && event.keyCode == 7;
}

NSMenuItem *DPMenuItem(NSString *title, void (^action)(void)) {
    return [[NSMenuItem alloc] initWithTitle:title ?: @"" action:nil keyEquivalent:@""];
}

static ArcBrowser *DPBrowser(NSArray<NSDictionary *> *extensions) {
    DPTestExtensions *list = [DPTestExtensions new];
    list.list = extensions;
    DPTestContext *context = [DPTestContext new];
    context.extensions = list;
    ArcBrowser *browser = [ArcBrowser new];
    browser.context = context;
    return browser;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        DPHookClass(object_getClass(NSEvent.class), @selector(addLocalMonitorForEventsMatchingMask:handler:), (IMP)DPEvent_addMonitor);
        DPHookClass(object_getClass(NSEvent.class), @selector(removeMonitor:), (IMP)DPEvent_removeMonitor);
        DPHookClass(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), (IMP)DPNSMenu_popUp);

        DPTestWindow *window = [[DPTestWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 400, 300)
                                                               styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;

        ArcBrowser *focused = DPBrowser(@[ @{@"name" : @"Focused Extension", @"id" : @"focused", @"enabled" : @YES, @"hasAction" : @YES} ]);
        ArcBrowser *other = DPBrowser(@[ @{@"name" : @"Other Extension", @"id" : @"other", @"enabled" : @YES, @"hasAction" : @YES} ]);
        gFocusedBrowser = focused;

        DPExtensionsShortcut.on = NO;
        DPExtensionsShortcut.install();
        expect(gMonitorHandler == nil, @"installing while off watches no keys");
        [focused setWindow:window];
        [other setWindow:window];

        DPExtensionsShortcut.on = YES;
        DPExtensionsShortcut.apply(&DPExtensionsShortcut);
        expect(gMonitorHandler != nil, @"turning the shortcut on installs a key monitor");

        NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
                                     modifierFlags:NSEventModifierFlagShift | NSEventModifierFlagCommand timestamp:1
                                      windowNumber:window.windowNumber context:nil characters:@"X" charactersIgnoringModifiers:@"X"
                                         isARepeat:NO keyCode:7];
        expect(event.window == window, @"the key event names its window");
        expect(gMonitorHandler(event) == nil, @"the shortcut consumes the key press");
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];

        expect(gPopped != nil, @"the shortcut opens an extensions menu");
        NSArray<NSString *> *titles = [gPopped.itemArray valueForKey:@"title"];
        expect([titles containsObject:@"Focused Extension"] && ![titles containsObject:@"Other Extension"],
               @"the menu lists the focused profile's extensions");

        DPExtensionsShortcut.on = NO;
        DPExtensionsShortcut.apply(&DPExtensionsShortcut);
        expect(gMonitorHandler == nil, @"turning the shortcut off removes the key monitor");

        if (failures) return 1;
        puts("PASS: the extensions shortcut menu uses the focused profile's browser");
        return 0;
    }
}
