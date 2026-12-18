#import "Patches/NativePeek/NativePeek.h"

extern DPPatch DPPeekAnimation;

@interface DPPeekDimView : NSView
@property (nonatomic) NSInteger fades;
@end

typedef NS_ENUM(NSUInteger, DPPeekWarpPhase) { DPPeekWarpClosed, DPPeekWarpOpen, DPPeekWarpOpening, DPPeekWarpClosing };
typedef NS_ENUM(NSUInteger, DPPeekHandoffPhase) { DPPeekHandoffIdle, DPPeekHandoffRecentlyHidden, DPPeekHandedOff };

@interface DPPeekState : NSObject {
  @public
    CFTimeInterval rowResponses[3];
    CGFloat startAway[3];
}
@property (nonatomic) DPPeekWarpPhase warp;
@property (nonatomic) DPPeekHandoffPhase handoff;
@property (nonatomic, readonly) BOOL opening, active, flying, handedOff;
@property (nonatomic) BOOL geometryConfirmed;
@property (nonatomic) CGFloat radius, shadow;
@property (nonatomic) CFTimeInterval duration, hiddenAt, startedAt;
@property (nonatomic) uint64_t handled;
@property (nonatomic) NSRect cardFrame, areaFrame, draggedLink;
@property (nonatomic, copy) NSString *tabID;
@property (nonatomic, weak) NSView *content;
@end

typedef struct {
    __unsafe_unretained NSView *transition, *card, *container, *source, *content;
    NSRect expandedFrame, sourceRect;
    CGFloat cornerRadius, progress;
    BOOL expanded, animating;
} DPPeekHostInfo;

extern NSInteger DPPeekMountedCount;
extern Class DPPeekHostClass;

double DPNativePeekDarkness(void);
double DPNativePeekResponse(void);
BOOL DPNativePeekGenie(void);
NSArray<NSView *> *DPPeekAnimationSettingsRows(void);

BOOL DPPeekKnowsHost(void);
BOOL DPPeekReadHost(NSView *host, DPPeekHostInfo *info);
BOOL DPPeekDismissing(NSView *host);
// The tab in front in window as Dia's scripting says, nil when it doesn't say.
NSString *DPPeekWindowTabID(NSWindow *window);
NSView *DPPeekHostAbove(NSView *view);
void DPPeekMount(NSView *host, BOOL mounted);
void DPPeekMountAll(void);
DPPeekState *DPPeekStateOf(NSView *host, BOOL create);
DPPeekDimView *DPPeekDimFor(NSView *host, BOOL create);
void DPPeekSync(NSView *host);
void DPPeekStripHost(NSView *host, const DPPeekHostInfo *info);
void DPPeekFree(NSView *host);
void DPPeekRestore(NSView *host);
void DPPeekRetintAll(void);

BOOL DPPeekIntercept(CALayer *layer, CAAnimation *animation, NSString *key);
NSRect DPPeekLink(NSView *host, DPPeekHostInfo *info);
void DPPeekAway(DPPeekState *state, CGFloat away[3]);
void DPPeekRetarget(NSView *host, DPPeekHostInfo *info, DPPeekState *state);

void DPPeekNoteDraggedLink(NSWindow *window, NSRect screenLink);
void DPPeekNoteHidden(NSView *host, BOOL hidden);
id DPPeekBeginHandoff(NSView *host);
void DPPeekFinishHandoff(id handoff);
CGFloat DPPeekTakeGhost(NSWindow *window);
