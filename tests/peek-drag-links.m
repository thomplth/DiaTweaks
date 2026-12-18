#import "Patches/PeekDragLinks/PeekDragLinks.h"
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

@interface ArcWebContents : NSObject
@property (nonatomic, strong) NSView *nativeView;
@property (nonatomic, strong) id chosenDelegate;
@end
@implementation ArcWebContents
- (void)setUIDelegate:(id)delegate { self.chosenDelegate = delegate; }
@end

// Dia's delegate for a page, which takes a new page with a disposition the way Chromium hands one over on Shift-click.
@interface _TtC3ADK18WebContentChromium : NSObject
@property (nonatomic, weak) id adoptedSource, adoptedPage;
@property (nonatomic, strong) NSURL *adoptedURL;
@property (nonatomic) NSInteger adoptedDisposition, adoptions;
@end
@implementation _TtC3ADK18WebContentChromium
- (void)webContents:(id)webContents didChangeStatusText:(NSString *)text {}
- (NSInteger)webContents:(id)webContents decidePolicyForNavigationAction:(id)action { return 0; }
- (void)webContents:(id)webContents didCreateNewWebContent:(id)page targetURL:(NSURL *)url disposition:(NSInteger)disposition {
    self.adoptions++;
    self.adoptedSource = webContents;
    self.adoptedPage = page;
    self.adoptedURL = url;
    self.adoptedDisposition = disposition;
}
@end

static BOOL gKnowsHost;
static NSArray *gPages;
static int gMadePages, gInstalledPages;
static NSURL *gMadeURL;
static id gMadeSource, gMadePage;
static NSWindow *gMadeWindow, *gNotedWindow;
static NSRect gNotedLink;

BOOL DPPeekKnowsHost(void) { return gKnowsHost; }
NSArray *DPPeekKnownWebContents(void) { return gPages ?: @[]; }
void DPPeekTrackPage(id page) {
    if (page && ![gPages containsObject:page]) gPages = [(gPages ?: @[]) arrayByAddingObject:page];
}
void DPNativePeekInstall(void) { gInstalledPages++; }
void DPOnLaunch(void (^block)(void)) { block(); }
CASpringAnimation *DPPeekSpring(NSString *keyPath, CFTimeInterval response, CGFloat dampingRatio) { return [CASpringAnimation animationWithKeyPath:keyPath]; }
id DPPeekMakeNativePage(NSWindow *window, id source, NSURL *url) {
    gMadePages++;
    gMadeWindow = window;
    gMadeSource = source;
    gMadeURL = url;
    return gMadePage = [ArcWebContents new];
}
void DPPeekNoteDraggedLink(NSWindow *window, NSRect screenLink) {
    gNotedWindow = window;
    gNotedLink = screenLink;
}

#import "Patches/PeekDragLinks/PeekDragLinks.m"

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
static NSView *gHost;
static WebContentsViewCocoa *gView;
static ArcWebContents *gPage;
static _TtC3ADK18WebContentChromium *gDelegate;

static void Reset(void) {
    DPPeekHideDragZone();
    DPDrainMainQueue(DPPeekDragZoneFade + 0.05);
    gMadePages = 0;
    gMadeURL = nil;
    gMadeSource = gMadePage = nil;
    gMadeWindow = gNotedWindow = nil;
    gNotedLink = NSZeroRect;
    gDelegate.adoptions = 0;
}

// A page showing in the window's view that Peek hasn't heard of yet, as one that Dia just restored.
static ArcWebContents *FreshPage(void) {
    ArcWebContents *page = [ArcWebContents new];
    page.nativeView = gHost;
    gPages = nil;
    return page;
}

static void Hover(id page) {
    ((void (*)(id, SEL, id, id))objc_msgSend)(gDelegate, @selector(webContents:didChangeStatusText:), page, gLink.absoluteString);
}

// Drags the link from the page's view and reports the card it brought up, if any.
static DPPeekZone *Drag(NSURL *url) {
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:url];
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(120, 150) modifierFlags:0 timestamp:0
                                    windowNumber:gView.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    [gView beginDraggingSessionWithItems:@[ item ] event:event source:(id<NSDraggingSource>)gView];
    // The pointer is still down in a real drag; the release timer would otherwise take the test's idle mouse as let go.
    [DPCurrentZone.releaseTimer invalidate];
    return DPCurrentZone.phase == DPDragZoneShown ? (DPPeekZone *)DPCurrentZone.panel.contentView : nil;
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
    DPPeekDragLinks.on = YES;
    DPPeekDragLinks.unavailable = NO;
    DPInstallPeekDragLinks();
    CHECK(DPPeekDragLinks.unavailable && !DPPeekDragLinks.on, "without Dia's Peek known the tweak is unavailable and off");
    CHECK(!DPIsHooked(objc_getClass("WebContentsViewCocoa"), @selector(beginDraggingSessionWithItems:event:source:), (IMP)DPPage_beginDrag),
          "and leaves link drags alone");
    DPPeekDragLinks.unavailable = NO;
}

static void TestCardGating(void) {
    gKnowsHost = YES;
    DPPeekDragLinks.on = YES;
    DPInstallPeekDragLinks();
    CHECK(!DPPeekDragLinks.unavailable && gInstalledPages > 0, "Dia's Peek known makes the tweak available and installs Peek's page hooks");
    CHECK(DPPeekDragLinks.verify(&DPPeekDragLinks) == nil, "and its hooks verify");

    Reset();
    ArcWebContents *known = FreshPage();
    gPages = @[ known ];
    CHECK(Drag(gLink) == nil, "no card before the page's delegate is known");
    [known setUIDelegate:[NSObject new]];
    CHECK(Drag(gLink) == nil, "a delegate that isn't Dia's leaves the page unknown");

    Reset();
    ArcWebContents *restored = FreshPage();
    [restored setUIDelegate:gDelegate];
    DPPeekZone *zone = Drag(gLink);
    CHECK(zone && zone.source == restored, "a restored tab's page gets the card before any link is hovered, tied to the page dragged from");

    Reset();
    ArcWebContents *hovered = FreshPage();
    Hover(hovered);
    zone = Drag(gLink);
    CHECK(zone && zone.source == hovered, "a page whose link was hovered gets the card, tied to the page dragged from");
    CHECK(zone && NSEqualPoints(zone.link, [gView.window convertPointToScreen:NSMakePoint(120, 150)]), "and remembers where the drag began");

    Reset();
    ArcWebContents *navigated = FreshPage();
    ((NSInteger (*)(id, SEL, id, id))objc_msgSend)(gDelegate, @selector(webContents:decidePolicyForNavigationAction:), navigated, nil);
    zone = Drag(gLink);
    CHECK(zone && zone.source == navigated, "a page that decided a navigation gets the card too");

    Reset();
    CHECK(Drag([NSURL URLWithString:@"mailto:someone@example.com"]) == nil, "no card for a link that isn't a web page");

    Reset();
    zone = Drag(gLink);
    CHECK(zone != nil, "the card is up before the tweak turns off");
    DPPeekDragLinks.on = NO;
    CHECK(DPPeekDragLinks.verify(&DPPeekDragLinks) != nil, "a card still showing with the tweak off is a problem");
    DPApplyPeekDragLinks(&DPPeekDragLinks);
    CHECK(DPPeekDragLinks.verify(&DPPeekDragLinks) == nil, "turning the tweak off hides the card");
    CHECK(Drag(gLink) == nil, "and no card shows with the tweak off");
    DPPeekDragLinks.on = YES;
    Reset();
}

static void TestDropRouting(void) {
    gKnowsHost = YES;
    DPPeekDragLinks.on = YES;
    DPInstallPeekDragLinks();
    gPage = FreshPage();
    Hover(gPage);

    Reset();
    DPPeekZone *zone = Drag(gLink);
    NSPoint start = zone.link;
    CHECK(zone && Drop(zone, gLink, YES), "a drop on the card is taken");
    CHECK(gMadePages == 1 && gMadeSource == gPage && gMadeWindow == gView.window && [gMadeURL isEqual:gLink],
          "the dropped link gets a page made from the source page's factory");
    CHECK(gDelegate.adoptions == 1 && gDelegate.adoptedSource == gPage && gDelegate.adoptedPage == gMadePage && [gDelegate.adoptedURL isEqual:gLink],
          "and the source page's delegate takes it as a new page from the source");
    CHECK(gDelegate.adoptedDisposition == DPPeekDisposition && gDelegate.adoptedDisposition == 11, "with Peek's disposition, as Shift-click does");
    CHECK(gNotedWindow == gView.window && NSEqualRects(gNotedLink, NSMakeRect(start.x - 40, start.y - 10, 80, 20)),
          "and Genie is told the link the drag began on, not the card");

    Reset();
    zone = Drag(gLink);
    CHECK(zone && !Drop(zone, gLink, NO) && gMadePages == 0 && gDelegate.adoptions == 0, "a drop off the card opens nothing");
    int ends = gView.ends;
    [gView draggingSession:(NSDraggingSession *)[DPFakeSession new] endedAtPoint:NSZeroPoint operation:NSDragOperationNone];
    CHECK(gView.ends == ends + 1 && DPCurrentZone.phase == DPDragZoneFading, "and the card hides when the drag ends, after Chromium hears of it");

    Reset();
    __weak id gone = nil;
    @autoreleasepool {
        ArcWebContents *closing = FreshPage();
        Hover(closing);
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
        CHECK(DPTestPeekNamesOnly(YES), "only this Dia's Peek classes are registered");
        gLink = [NSURL URLWithString:@"https://example.com/target"];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-30000, -30000, 600, 400) styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        gHost = [[NSView alloc] initWithFrame:window.contentView.bounds];
        gView = [[WebContentsViewCocoa alloc] initWithFrame:gHost.bounds];
        [gHost addSubview:gView];
        [window.contentView addSubview:gHost];
        gDelegate = [_TtC3ADK18WebContentChromium new];
        DPPeekDragZoneFade = 0.03;

        TestUnavailable();
        TestCardGating();
        TestDropRouting();
        [window close];
    }
    if (failures) printf("%d failure(s)\n", failures);
    else printf("peek-drag-links: all passed\n");
    return failures ? 1 : 0;
}
