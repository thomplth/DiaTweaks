#import "Patches/Peek/Peek.h"
#import "Patches/PeekAnimation/PeekAnimation.h"
#import "runloop.h"
#import "peek-classes.h"
#import <objc/message.h>

static int failures;
#define CHECK(cond, ...) do { if (!(cond)) { printf("FAIL: %s\n", [NSString stringWithFormat:@__VA_ARGS__].UTF8String); failures++; } } while (0)

// Dia's Peek host and controller, present so Drag Links to Peek can find them; DPPeekKnowsHost says whether this build reads them.
@interface DPTestPeekHostView : NSView
@end
@implementation DPTestPeekHostView
@end
@interface DPTestPeekViewController : NSViewController
@end
@implementation DPTestPeekViewController
@end

@interface DPFakeSession : NSObject
@property (nonatomic, strong) NSPasteboard *draggingPasteboard;
@end
@implementation DPFakeSession
@end

// Chromium's view for a page. Its drag hands back a session with the dragged link and never starts a real one.
@interface WebContentsViewCocoa : NSView
@property (nonatomic) int ends;
@end
@implementation WebContentsViewCocoa
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event source:(id<NSDraggingSource>)source {
    DPFakeSession *session = [DPFakeSession new];
    session.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    [session.draggingPasteboard clearContents];
    for (NSDraggingItem *item in items) [session.draggingPasteboard writeObjects:@[ item.item ]];
    return (NSDraggingSession *)session;
}
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point operation:(NSDragOperation)operation { self.ends++; }
@end

@interface DPFakePage : NSObject
@property (nonatomic, strong) NSView *nativeView;
@end
@implementation DPFakePage
@end

// Dia's delegate for a page, which takes a new page with a disposition the way Chromium hands one over on Shift-click.
@interface _TtC3ADK18WebContentChromium : NSObject
@property (nonatomic, weak) id adoptedSource, adoptedPage;
@property (nonatomic, strong) NSURL *adoptedURL;
@property (nonatomic) NSInteger adoptedDisposition, adoptions;
@end
@implementation _TtC3ADK18WebContentChromium
- (void)webContents:(id)webContents didChangeStatusText:(NSString *)text {}
- (void)webContents:(id)webContents didCreateNewWebContent:(id)page targetURL:(NSURL *)url disposition:(NSInteger)disposition {
    self.adoptions++;
    self.adoptedSource = webContents;
    self.adoptedPage = page;
    self.adoptedURL = url;
    self.adoptedDisposition = disposition;
}
@end

DPPatch DPPeek;
static BOOL gKnowsHost;
static NSArray *gPages;
static int gOpenedDragged, gMadePages, gInstalledPages;
static NSURL *gDraggedURL, *gMadeURL;
static NSPoint gDraggedOrigin;
static id gMadeSource, gMadePage;
static NSWindow *gMadeWindow, *gNotedWindow;
static NSRect gNotedLink;

BOOL DPPeekKnowsHost(void) { return gKnowsHost; }
NSArray *DPPeekKnownWebContents(void) { return gPages ?: @[]; }
void DPPeekTrackPage(id page) {}
void DPPeekInstallPages(void) { gInstalledPages++; }
void DPOnLaunch(void (^block)(void)) { block(); }
CASpringAnimation *DPPeekSpring(NSString *keyPath, CFTimeInterval response, CGFloat dampingRatio) { return [CASpringAnimation animationWithKeyPath:keyPath]; }
void DPPeekOpenDragged(NSURL *url, NSPoint origin) {
    gOpenedDragged++;
    gDraggedURL = url;
    gDraggedOrigin = origin;
}
id DPPeekMakeNativePage(NSWindow *window, id source, NSURL *url) {
    gMadePages++;
    gMadeWindow = window;
    gMadeSource = source;
    gMadeURL = url;
    return gMadePage = [DPFakePage new];
}
void DPPeekNoteDraggedLink(NSWindow *window, NSRect screenLink) {
    gNotedWindow = window;
    gNotedLink = screenLink;
}

#import "Patches/Peek/DragLinks.m"
NSString *DPPeekPinnedLinksProblem(void) { return nil; }
#import "Patches/Peek/PinnedLinks.m"

// What AppKit tells a drop target, at a point in the card panel's coordinates.
@interface DPFakeDrop : NSObject <NSDraggingInfo>
@property (nonatomic, strong) NSPasteboard *draggingPasteboard;
@property (nonatomic) NSPoint draggingLocation;
@end
@implementation DPFakeDrop
@synthesize draggingFormation, animatesToDestination, numberOfValidItemsForDrop, springLoadingHighlight;
- (NSWindow *)draggingDestinationWindow { return nil; }
- (NSDragOperation)draggingSourceOperationMask { return NSDragOperationCopy | NSDragOperationLink | NSDragOperationGeneric; }
- (NSPoint)draggedImageLocation { return self.draggingLocation; }
- (NSImage *)draggedImage { return nil; }
- (id)draggingSource { return nil; }
- (NSInteger)draggingSequenceNumber { return 1; }
- (void)slideDraggedImageTo:(NSPoint)screenPoint {}
- (void)enumerateDraggingItemsWithOptions:(NSDraggingItemEnumerationOptions)enumOpts forView:(NSView *)view classes:(NSArray<Class> *)classArray
                            searchOptions:(NSDictionary *)searchOptions usingBlock:(void (^)(NSDraggingItem *, NSInteger, BOOL *))block {}
- (void)resetSpringLoading {}
@end

static NSURL *gLink;
static WebContentsViewCocoa *gView;
static DPFakePage *gPage;
static _TtC3ADK18WebContentChromium *gDelegate;

static void Reset(void) {
    DPPeekHideDragZone();
    DPDrainMainQueue(DPPeekDragZoneFade + 0.05);
    gOpenedDragged = gMadePages = 0;
    gDraggedURL = gMadeURL = nil;
    gMadeSource = gMadePage = nil;
    gMadeWindow = gNotedWindow = nil;
    gNotedLink = NSZeroRect;
    gDelegate.adoptions = 0;
}

// Drags the link from the page's view and reports the card it brought up, if any.
static DPPeekZone *Drag(NSURL *url) {
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:url];
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(120, 150) modifierFlags:0 timestamp:0
                                    windowNumber:gView.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    [gView beginDraggingSessionWithItems:@[ item ] event:event source:(id<NSDraggingSource>)gView];
    // The pointer is still down in a real drag; the release timer would otherwise take the test's idle mouse as let go.
    [DPCurrentZone.releaseTimer invalidate];
    return (DPPeekZone *)DPCurrentZone.panel.contentView;
}

static BOOL Drop(DPPeekZone *zone, NSURL *url, BOOL onCard) {
    DPFakeDrop *drop = [DPFakeDrop new];
    drop.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    [drop.draggingPasteboard clearContents];
    [drop.draggingPasteboard writeObjects:@[ url ]];
    drop.draggingLocation = onCard ? zone.rest : NSMakePoint(2, 2);
    [zone draggingEntered:drop];
    BOOL taken = [zone performDragOperation:drop];
    DPDrainMainQueue(0);
    return taken;
}

static void TestUnavailable(void) {
    gKnowsHost = NO;
    DPPeek.on = NO;
    DPPeekDragLinks.on = YES;
    DPPeekDragLinks.unavailable = NO;
    DPInstallPeekDragLinks();
    CHECK(DPPeekDragLinks.unavailable && !DPPeekDragLinks.on, "with neither Peek available the tweak is unavailable and off");
    CHECK(!DPIsHooked(objc_getClass("WebContentsViewCocoa"), @selector(beginDraggingSessionWithItems:event:source:), (IMP)DPPage_beginDrag),
          "and leaves link drags alone");
    DPPeekDragLinks.unavailable = NO;

    DPPeek.on = YES;
    DPInstallPeekDragLinks();
    CHECK(!DPPeekDragLinks.unavailable && gInstalledPages == 0, "DiaTweaks' own Peek is enough on its own, without Dia's page hooks");
}

// Peek from Pinned Tabs hands links to Dia's Peek, so it needs Dia's Peek known or DiaTweaks' own Peek on.
static void TestPinnedAvailability(void) {
    gKnowsHost = NO;
    DPPeek.on = NO;
    DPPeekPinnedLinks.on = YES;
    DPPeekPinnedLinks.unavailable = NO;
    DPPeekPinnedLinks.install();
    CHECK(DPPeekPinnedLinks.unavailable && !DPPeekPinnedLinks.on && !DPPeekPinnedNative, "with neither Peek Peek from Pinned Tabs is unavailable and off");
    DPPeekPinnedLinks.unavailable = NO;
    DPPeek.on = YES;
    DPPeekPinnedLinks.on = YES;
    DPPeekPinnedLinks.install();
    CHECK(!DPPeekPinnedLinks.unavailable && DPPeekPinnedLinks.on && !DPPeekPinnedNative, "DiaTweaks' own Peek is enough on its own");
    gKnowsHost = YES;
    DPPeek.on = NO;
    DPPeekPinnedLinks.install();
    CHECK(!DPPeekPinnedLinks.unavailable && DPPeekPinnedNative, "Dia's Peek known lets it hand links to Dia");
    CHECK(DPPeekPinnedLinks.section && [DPPeekPinnedLinks.section isEqualToString:@"Links"] && !DPPeekPinnedLinks.requires, "it sits in Links and doesn't need DiaTweaks' Peek");
    // It needed DiaTweaks' Peek, which has been off since 1.2, so an update mustn't start opening pinned tabs' links in Peek.
    CHECK(!DPPeekPinnedLinks.defaultOn, "it starts off");
}

static void TestCardGating(void) {
    gKnowsHost = YES;
    DPPeek.on = NO;
    DPPeekDragLinks.on = YES;
    DPInstallPeekDragLinks();
    CHECK(!DPPeekDragLinks.unavailable && gInstalledPages > 0, "Dia's Peek known makes the tweak available and installs Peek's page hooks");

    Reset();
    CHECK(Drag(gLink) == nil, "no card before the page's delegate is known");
    ((void (*)(id, SEL, id, id))objc_msgSend)(gDelegate, @selector(webContents:didChangeStatusText:), gPage, gLink.absoluteString);
    DPPeekZone *zone = Drag(gLink);
    CHECK(zone && zone.source == gPage, "the card shows with Dia's Peek known and DiaTweaks' Peek off, tied to the page dragged from");
    CHECK(zone && NSEqualPoints(zone.link, [gView.window convertPointToScreen:NSMakePoint(120, 150)]), "and remembers where the drag began");

    Reset();
    DPPeekDragLinks.on = NO;
    CHECK(Drag(gLink) == nil, "no card with the tweak off");
    DPPeekDragLinks.on = YES;

    Reset();
    CHECK(Drag([NSURL URLWithString:@"mailto:someone@example.com"]) == nil, "no card for a link that isn't a web page");

    Reset();
    gKnowsHost = NO;
    DPPeek.on = YES;
    DPInstallPeekDragLinks();
    DPPeek.on = NO;
    CHECK(Drag(gLink) == nil, "no card when Dia's Peek is unknown and DiaTweaks' Peek is off");
    DPPeek.on = YES;
    zone = Drag(gLink);
    CHECK(zone && zone.source == nil, "DiaTweaks' Peek alone still brings the card up");
    Reset();
    DPPeek.on = NO;
    gKnowsHost = YES;
    DPInstallPeekDragLinks();
}

static void TestDropRouting(void) {
    gKnowsHost = YES;
    DPPeek.on = NO;
    DPPeekDragLinks.on = YES;
    DPInstallPeekDragLinks();
    ((void (*)(id, SEL, id, id))objc_msgSend)(gDelegate, @selector(webContents:didChangeStatusText:), gPage, gLink.absoluteString);

    Reset();
    DPPeekZone *zone = Drag(gLink);
    NSPoint start = zone.link;
    CHECK(zone && Drop(zone, gLink, YES), "a drop on the card is taken");
    CHECK(gMadePages == 1 && gMadeSource == gPage && gMadeWindow == gView.window && [gMadeURL isEqual:gLink],
          "with DiaTweaks' Peek off the dropped link gets a page made from the source page's factory");
    CHECK(gDelegate.adoptions == 1 && gDelegate.adoptedSource == gPage && gDelegate.adoptedPage == gMadePage && [gDelegate.adoptedURL isEqual:gLink],
          "and the source page's delegate takes it as a new page from the source");
    CHECK(gDelegate.adoptedDisposition == DPPeekDisposition && gDelegate.adoptedDisposition == 11, "with Peek's disposition, as Shift-click does");
    CHECK(gNotedWindow == gView.window && NSEqualRects(gNotedLink, NSMakeRect(start.x - 40, start.y - 10, 80, 20)),
          "and Genie is told the link the drag began on, not the card");
    CHECK(gOpenedDragged == 0, "DiaTweaks' own Peek isn't asked");

    Reset();
    zone = Drag(gLink);
    CHECK(zone && !Drop(zone, gLink, NO) && gMadePages == 0 && gDelegate.adoptions == 0 && gOpenedDragged == 0, "a drop off the card opens nothing");
    int ends = gView.ends;
    [gView draggingSession:(NSDraggingSession *)[DPFakeSession new] endedAtPoint:NSZeroPoint operation:NSDragOperationNone];
    CHECK(gView.ends == ends + 1 && DPCurrentZone.phase == DPDragZoneFading, "and the card hides when the drag ends, after Chromium hears of it");

    Reset();
    DPPeek.on = YES;
    zone = Drag(gLink);
    start = zone.link;
    CHECK(zone && Drop(zone, gLink, YES), "with DiaTweaks' Peek on a drop on the card is taken too");
    CHECK(gOpenedDragged == 1 && [gDraggedURL isEqual:gLink] && NSEqualPoints(gDraggedOrigin, start),
          "and goes to DiaTweaks' own Peek from the link, as before");
    CHECK(gMadePages == 0 && gDelegate.adoptions == 0, "without asking Dia's");
    DPPeek.on = NO;

    Reset();
    __weak id gone = nil;
    @autoreleasepool {
        DPFakePage *closing = [DPFakePage new];
        closing.nativeView = gPage.nativeView;
        gPages = @[ closing ];
        ((void (*)(id, SEL, id, id))objc_msgSend)(gDelegate, @selector(webContents:didChangeStatusText:), closing, gLink.absoluteString);
        zone = Drag(gLink);
        CHECK(zone.source == closing, "a second page's drag is tied to that page");
        gone = closing;
        gPages = nil;
    }
    CHECK(zone && gone == nil, "the page dragged from closes mid-drag");
    CHECK(zone && Drop(zone, gLink, YES) && gMadePages == 0 && gDelegate.adoptions == 0, "a page gone by the drop opens nothing");
    Reset();
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        gLink = [NSURL URLWithString:@"https://example.com/target"];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        NSView *host = [[NSView alloc] initWithFrame:window.contentView.bounds];
        gView = [[WebContentsViewCocoa alloc] initWithFrame:host.bounds];
        [host addSubview:gView];
        [window.contentView addSubview:host];
        gPage = [DPFakePage new];
        gPage.nativeView = host;
        gPages = @[ gPage ];
        gDelegate = [_TtC3ADK18WebContentChromium new];
        DPPeekDragZoneFade = 0.03;

        TestUnavailable();
        TestPinnedAvailability();
        gPage = [DPFakePage new];
        gPage.nativeView = host;
        gPages = @[ gPage ];
        TestCardGating();
        TestDropRouting();
        [window close];
    }
    if (failures) printf("%d failure(s)\n", failures);
    else printf("peek-drag-links: all passed\n");
    return failures ? 1 : 0;
}
