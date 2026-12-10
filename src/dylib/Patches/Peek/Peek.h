#import "StdPatch/StdPatch.h"

extern DPPatch DPPeek, DPPeekPinnedLinks;

// Extra layer around a card so its shadow isn't cut off while the card is warped.
static const CGFloat DPPeekShadowRoom = 48;

typedef NS_ENUM(NSInteger, DPPeekExit) { DPPeekClose, DPPeekTab, DPPeekSplit };
typedef NS_ENUM(NSInteger, DPPeekStep) { DPPeekBack, DPPeekForward, DPPeekReload };

@protocol DPPeekPage <NSObject>
- (NSView *)createPaneHostView;
- (void)attachToPaneHostView:(NSView *)host;
- (void)detachFromPaneHostView:(NSView *)host;
@end

// What AI Side Chat needs from a Peek, so Dia's own Peek can ride the same context routing as DiaTweaks' card.
@protocol DPPeekChatSession <NSObject>
@property (nonatomic, strong, readonly) id page;
@property (nonatomic, weak, readonly) id source;
@property (nonatomic, readonly) NSWindow *window;
@property (nonatomic, readonly) BOOL closing;
@property (nonatomic, readonly) BOOL isHiddenOrHasHiddenAncestor;
@property (nonatomic, strong) id chatBridge;
@end

// What the 👀 badge on the origin tab needs from a Peek.
@protocol DPPeekBadgeOwner <NSObject>
@property (nonatomic, strong) NSView *tabBadge;
@property (nonatomic, readonly) NSWindow *window;
@property (nonatomic, weak, readonly) NSWindow *originWindow;
@property (nonatomic, weak, readonly) id source;
@property (nonatomic, readonly) BOOL closing;
@property (nonatomic, readonly, getter=isHidden) BOOL hidden;
@optional
// A parked owner's tab is out of view, so its 👀 is found again by what the tab held, never by which tab is selected.
@property (nonatomic, readonly) BOOL parked;
@end

typedef NS_ENUM(NSUInteger, DPPeekCardPhase) {
    DPPeekCardOpening, DPPeekCardShown, DPPeekCardParked, DPPeekCardClosing, DPPeekCardExpanding,
    DPPeekCardAwaitingAttachment, DPPeekCardHandingOver, DPPeekCardGone,
};

@interface DPPeekCard : NSView <DPPeekChatSession, DPPeekBadgeOwner>
@property (nonatomic, strong) NSView *dim, *card, *shade, *clip, *host, *controls, *tabBadge, *toolbar, *toolbarZone;
@property (nonatomic, strong) id<DPPeekPage> page;
@property (nonatomic, weak) id sourceDelegate, source;
@property (nonatomic, copy) NSURL *requestedURL;
@property (nonatomic, copy) NSString *originTabID;
@property (nonatomic, weak) NSWindow *originWindow;
@property (nonatomic, weak) NSView *pane, *paneToolbar;
@property (nonatomic, strong) id paneObserver, monitor, chatBridge;
@property (nonatomic) NSRect link;
@property (nonatomic) CGFloat grown;
@property (nonatomic) DPPeekCardPhase phase;
@property (nonatomic, readonly) BOOL closing, parked;
@property (nonatomic) BOOL hadSource;
@property (nonatomic) NSInteger paneMoves;
- (NSRect)cardFrame;
- (void)close:(DPPeekExit)exit;
- (void)handOverTo:(NSView *)destination attach:(void (^)(void))attach;
@end

@interface DPPeekCard (Visibility)
- (void)setOriginVisible:(BOOL)visible;
@end

@interface DPPeekCard (Motion)
- (void)animateIn;
- (void)animateOut:(void (^)(void))completion;
- (void)animateExpand:(void (^)(void))completion;
- (void)stopMotion;
@end

@interface DPPeekCard (Handoff)
- (void)finish:(DPPeekExit)exit;
@end

DPPeekCard *DPPeekCardIn(NSWindow *window);
id DPPeekPageIn(NSWindow *window);
// Every tracked card in window (all windows when nil), hidden and closing ones included.
NSArray<DPPeekCard *> *DPPeekAllCards(NSWindow *window);
NSArray<DPPeekCard *> *DPPeekHiddenCards(NSWindow *window);
DPPeekCard *DPPeekCardForPage(id page);
DPPeekCard *DPPeekCardForOrigin(NSWindow *window, NSString *originTabID, id source);
BOOL DPPeekHasCards(void);
DPPeekCard *DPPeekShowCard(NSWindow *window, id<DPPeekPage> page, NSView *warmHost, NSRect screenLink);
NSView *DPPeekWarmHost(NSWindow *window, id<DPPeekPage> page);
NSView *DPPeekPane(NSWindow *window, NSRect area);
NSView *DPPeekHolder(NSWindow *window, NSView *pane);
void DPPeekWatchPane(DPPeekCard *peek, NSView *pane);
id DPPeekWatchKeys(DPPeekCard *card);
NSEvent *DPPeekHandleKeyEvent(DPPeekCard *peek, NSEvent *event);

NSView *DPPeekControls(id target, SEL action);
void DPPeekResetControlHints(NSView *controls);
extern const CGFloat DPPeekToolbarHeight;
NSView *DPPeekToolbarFor(id page);
void DPPeekAddToolbar(DPPeekCard *peek);
CGFloat DPPeekToolbarInset(DPPeekCard *peek);
void DPPeekPlaceToolbar(DPPeekCard *peek);
void DPPeekNavigate(id page, DPPeekStep step);
NSView *DPPeekToolbarAddress(NSView *toolbar);
NSView *DPPeekAddressFor(id page);
NSView *DPPeekGlowFor(id page);
void DPPeekRefreshAddress(NSView *address);
void DPPeekEditAddress(NSView *address);
BOOL DPPeekEditingAddress(NSView *address);
void DPPeekEditToolbarAddress(DPPeekCard *peek);
NSURL *DPPeekSearchURL(id page, NSString *text);
NSPasteboard *DPPeekPasteboard(void);
BOOL DPPeekCopyURL(DPPeekCard *peek, NSEvent *event);
BOOL DPPeekIsShortcut(NSEvent *event, NSMenuItem *item);
BOOL DPPeekZoomShortcut(DPPeekCard *peek, NSEvent *event);
BOOL DPPeekFindShortcut(DPPeekCard *peek, NSEvent *event, NSEventModifierFlags mods);
BOOL DPPeekHideFind(DPPeekCard *peek);
void DPPeekInstallZoom(void);
void DPPeekInstallCursor(void);
NSString *DPPeekZoomProblem(void);
NSString *DPPeekPinnedLinksProblem(void);
// Set at install when this Dia has a built-in Peek that Peek from Pinned Tabs can hand links to.
extern BOOL DPPeekPinnedNative;
void DPPeekLayoutHints(NSView *controls, CGFloat availableRight);
CATransform3D DPPeekScaled(NSView *view, CGFloat scale);
CASpringAnimation *DPPeekSpring(NSString *keyPath, CFTimeInterval response, CGFloat dampingRatio);
CASpringAnimation *DPPeekDim(BOOL dimming, CFTimeInterval response);
extern const CAFrameRateRange DPPeekFrameRate;

// One card warped between its resting rect and a link, all in the same coordinate space; area is what the pull is measured against.
typedef struct {
    NSRect card, outer, link, area;
    CFTimeInterval response;
    CGFloat radius, linkRadius, shadow;
    BOOL genie, opening, flipped, fadesShadow;
    BOOL skipMesh, hasAwayFrom;
    CGFloat awayFrom[3];  // Per row, 0 resting and 1 inside the link, for a warp that picks up another one halfway.
} DPPeekGenieSpec;
// Keyframes by the key path they animate: meshTransform (unless skipMesh), cornerRadius, shadowOpacity and, when closing, opacity.
NSDictionary<NSString *, CAKeyframeAnimation *> *DPPeekGenieAnimations(DPPeekGenieSpec spec);
CFTimeInterval DPPeekGenieRows(DPPeekGenieSpec spec, CFTimeInterval rows[3]);
CGFloat DPPeekRemaining(CFTimeInterval t, CFTimeInterval response);

// The content ID in a tab's state, which names the tab across the rebuilds of its row.
NSString *DPPeekTabContentKey(NSView *tab);
void DPPeekShowTabBadge(id<DPPeekBadgeOwner> owner, id source);
// A nil tab means the selected one in the owner's window.
void DPPeekShowTabBadgeOnTab(id<DPPeekBadgeOwner> owner, NSView *tab);
void DPPeekHideTabBadge(id<DPPeekBadgeOwner> owner);
void DPPeekRefreshTabBadge(id<DPPeekBadgeOwner> owner);
BOOL DPPeekTabBadgeSelected(id<DPPeekBadgeOwner> owner, BOOL *known);

void DPPeekInstallSelection(void);
void DPPeekSyncTabs(NSWindow *window);
void DPPeekCloseForSource(id source);
void DPPeekUpdateSyncTimer(void);

double DPPeekSetting(NSString *key, double fallback);
NSView *DPPeekSwitchRow(NSString *title, NSString *detail, NSString *key, double fallback, void (*changed)(void));
NSView *DPPeekSliderRow(NSString *title, NSString *key, double fallback, double min, double max, double scale, NSString *unit, void (*changed)(void));
double DPPeekDarkness(void);
double DPPeekResponse(void);
BOOL DPPeekGenie(void);
BOOL DPPeekShowsToolbar(void);
NSArray<NSView *> *DPPeekSettingsRows(void);

extern BOOL DPPeekGiving;
extern BOOL DPPeekFindingLink;

void DPPeekInstallChat(void);
void DPPeekInstallChatContext(void);
void DPPeekEnableChatContext(void);
NSString *DPPeekChatContextProblem(void);
BOOL DPPeekChatEnabled(void);
void DPPeekChatAttach(id<DPPeekChatSession> session);
void DPPeekChatDetach(id<DPPeekChatSession> session);
void DPPeekChatDetachQuiet(id<DPPeekChatSession> session);
void DPPeekChatDetachBridge(id bridge);
void DPPeekChatVisibilityDidChange(id<DPPeekChatSession> session);
// One native provider at a time, the last registered, and a NULL isEnabled unregisters it; a session only counts while it isn't closing or hidden.
typedef id<DPPeekChatSession> (*DPPeekChatWindowLookup)(NSWindow *window);
typedef id<DPPeekChatSession> (*DPPeekChatSourceLookup)(id webContents);
void DPPeekRegisterChatProvider(BOOL (*isEnabled)(void), DPPeekChatWindowLookup inWindow, DPPeekChatSourceLookup forSource);
void DPPeekChatSyncWindow(NSWindow *window);
void DPPeekChatSyncAll(void);
NSView *DPPeekChatHolder(NSWindow *window, NSView *pane);
NSArray *DPPeekWatchPaneAncestors(DPPeekCard *peek, NSView *pane, NSView *holder);
void DPPeekUnwatchPane(id observer);
BOOL DPPeekAllowsPaneClick(DPPeekCard *peek, NSPoint pointInSuperview);
NSRect DPPeekControlsFrame(DPPeekCard *peek, NSRect controlsFrame);
BOOL DPPeekResponderInChat(id responder);
BOOL DPPeekChatShortcut(DPPeekCard *peek, NSEvent *event, NSEventModifierFlags mods);

void DPPeekInstallPages(void);
// Every web contents Dia has shown us, weakly held; native Peek tweaks use it to map views back to pages.
void DPPeekTrackPage(id page);
NSArray *DPPeekKnownWebContents(void);
id DPPeekWebContentsUnder(NSView *container);
id DPPeekSourceWebContentsIn(NSWindow *window, NSView *excludingSubtree);
// Shift-hover preloading also runs for native tweaks: isEnabled gates it and hasOpenNativePeek stops a warm page while one is up.
void DPPeekRegisterNativePreload(BOOL (*isEnabled)(void), BOOL (*hasOpenNativePeek)(NSWindow *window));
BOOL DPPeekNativePreloadOn(void);
void DPPeekSyncHoverMonitor(void);
// The warmed page for window if it was loading url, detached from its warm host and counted as a tab page again; any other warm page is discarded.
// A page warmed for another source (another tab, possibly another profile) never matches, so a nil source is the only wildcard.
id DPPeekTakeWarmForSource(NSWindow *window, id source, NSURL *url);
id DPPeekTakeWarmForURL(NSWindow *window, NSURL *url);
void DPPeekDiscardPage(id page, NSView *host);
void DPPeekPrepareHandoff(DPPeekCard *peek, void (^complete)(void));
void DPPeekCompleteHandoff(DPPeekCard *peek, NSView *destination);
void DPPeekHandoffSelectionChanged(NSWindow *window, NSString *active);
void DPPeekHandoffSync(void);
void DPPeekCancelHandoffs(void);
BOOL DPPeekHandoffActive(void);
BOOL DPPeekCanOpen(id source);
BOOL DPPeekShows(id page);
void DPPeekLoad(id page, NSURL *url);
void DPPeekOpen(NSWindow *window, NSString *originTabID, NSURL *url, NSPoint origin, id delegate, id source);
void DPPeekWarm(NSWindow *window, id source, NSURL *url);
void DPPeekCool(void);
void DPPeekCoolIn(NSWindow *window);
void DPPeekCoolForSource(id source);
BOOL DPPeekHasWarm(void);
extern NSTimeInterval DPPeekWarmIdle, DPPeekDragZoneFade;
NSTimeInterval DPPeekLookAheadDelay(void);
NSTimeInterval DPPeekFindLinkDelay(void);
NSTimeInterval DPPeekBlankPollDelay(void);
NSTimeInterval DPPeekCaptureDelay(void);
NSTimeInterval DPPeekCoverDelay(void);
void DPPeekCloseAll(void);
void DPPeekHideDragZone(void);
void DPPeekOpenDragged(NSURL *url, NSPoint origin);
id DPPeekMakeNativePage(NSWindow *window, id source, NSURL *url);
BOOL DPPeekOpenInDia(id delegate, id source, NSURL *url);
// Where a dragged link began, in screen points, for Genie when Dia's own Peek has no link of its own to grow out of.
void DPPeekNoteDraggedLink(NSWindow *window, NSRect screenLink);
