#import "StdPatch/StdPatch.h"

static const CGFloat DPPeekShadowRoom = 48;

@protocol DPPeekPage <NSObject>
- (NSView *)createPaneHostView;
- (void)attachToPaneHostView:(NSView *)host;
- (void)detachFromPaneHostView:(NSView *)host;
@end

@protocol DPPeekChatSession <NSObject>
@property (nonatomic, strong, readonly) id page;
@property (nonatomic, weak, readonly) id source;
@property (nonatomic, readonly) NSWindow *window;
@property (nonatomic, readonly) BOOL closing;
@property (nonatomic, readonly) BOOL isHiddenOrHasHiddenAncestor;
@property (nonatomic, strong) id chatBridge;
@end

void DPNativePeekInstall(void);

BOOL DPPeekIsShortcut(NSEvent *event, NSMenuItem *item);
NSView *DPPeekWarmHost(NSWindow *window, id<DPPeekPage> page);
CASpringAnimation *DPPeekSpring(NSString *keyPath, CFTimeInterval response, CGFloat dampingRatio);
CASpringAnimation *DPPeekDim(BOOL dimming, CFTimeInterval response);
extern const CAFrameRateRange DPPeekFrameRate;

typedef struct {
    NSRect card, outer, link, area;
    CFTimeInterval response;
    CGFloat radius, linkRadius, shadow;
    BOOL genie, opening, flipped, fadesShadow;
    BOOL skipMesh, hasAwayFrom;
    CGFloat awayFrom[3];  // Per row, 0 resting and 1 inside the link, for a warp that picks up another one halfway.
} DPPeekGenieSpec;
NSDictionary<NSString *, CAKeyframeAnimation *> *DPPeekGenieAnimations(DPPeekGenieSpec spec);
CFTimeInterval DPPeekGenieRows(DPPeekGenieSpec spec, CFTimeInterval rows[3]);
CGFloat DPPeekRemaining(CFTimeInterval t, CFTimeInterval response);

double DPPeekSetting(NSString *key, double fallback);
NSView *DPPeekSwitchRow(NSString *title, NSString *detail, NSString *key, double fallback, void (*changed)(void));
NSView *DPPeekSliderRow(NSString *title, NSString *key, double fallback, double min, double max, double scale, NSString *unit, void (*changed)(void));

void DPPeekInstallChatContext(void);
void DPPeekEnableChatContext(void);
NSString *DPPeekChatContextProblem(void);
void DPPeekChatAttach(id<DPPeekChatSession> session);
void DPPeekChatDetach(id<DPPeekChatSession> session);
void DPPeekChatDetachQuiet(id<DPPeekChatSession> session);
typedef id<DPPeekChatSession> (*DPPeekChatWindowLookup)(NSWindow *window);
typedef id<DPPeekChatSession> (*DPPeekChatSourceLookup)(id webContents);
void DPPeekRegisterChatProvider(BOOL (*isEnabled)(void), DPPeekChatWindowLookup inWindow, DPPeekChatSourceLookup forSource);
void DPPeekChatSyncWindow(NSWindow *window);
void DPPeekChatSyncAll(void);

void DPPeekTrackPage(id page);
NSArray *DPPeekKnownWebContents(void);
id DPMakeTabPage(NSWindow *window, id source);
id DPPeekWebContentsUnder(NSView *container);
id DPPeekSourceWebContentsIn(NSWindow *window, NSView *excludingSubtree);
void DPPeekRegisterNativePreload(BOOL (*isEnabled)(void), BOOL (*hasOpenNativePeek)(NSWindow *window));
void DPPeekSyncHoverMonitor(void);
// A page warmed for another source (maybe another profile) never matches; only a nil source is a wildcard.
id DPPeekTakeWarmForSource(NSWindow *window, id source, NSURL *url);
id DPPeekTakeWarmForURL(NSWindow *window, NSURL *url);
id DPPeekMakeNativePage(NSWindow *window, id source, NSURL *url);
void DPPeekDiscardPage(id page, NSView *host);
BOOL DPPeekCanOpen(id source);
void DPPeekWarm(NSWindow *window, id source, NSURL *url);
void DPPeekCool(void);
void DPPeekCoolIn(NSWindow *window);
BOOL DPPeekHasWarm(void);
extern NSTimeInterval DPPeekWarmIdle;
NSTimeInterval DPPeekLookAheadDelay(void);
NSTimeInterval DPPeekBlankPollDelay(void);
