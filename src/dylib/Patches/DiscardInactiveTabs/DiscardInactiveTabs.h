#import "StdPatch/StdPatch.h"

extern DPPatch DPDiscardInactiveTabs;

BOOL DPDelegateShowsTabPage(id delegate);
NSDictionary<NSString *, NSString *> *DPLoadedPaneStates(void);
NSArray<NSString *> *DPPanesOfRow(NSView *row);
NSArray<NSString *> *DPPanesOfDockItem(NSView *item);

NSArray<NSString *> *DPPanesOfTabView(NSView *view);
NSArray<NSString *> *DPDressTabView(NSView *view, NSDictionary *states);
void DPClearTabView(NSView *view);
NSString *DPVerifyTabIndicators(void);

void DPInstallTabTracking(void);
void DPTrackTabView(NSView *view);
BOOL DPIsTabViewTracked(NSView *view);
void DPRequestTabStates(void);
void DPSweepTabViews(void);
void DPRefreshTabIndicators(void);
void DPClearTabIndicators(void);

typedef struct {
    NSTimeInterval hiddenFor;
    BOOL tabPage, hasURL, keptSite, visible, focused, fullscreen, dirtyTextField, loading, formEdits;
} DPTabFacts;

NSTimeInterval DPDiscardCeilingFor(NSTimeInterval limit);
NSString *DPDiscardKeepReason(DPTabFacts tab, NSTimeInterval limit);

void DPInstallDiscarder(void);
void DPDiscardIdleTabs(NSTimeInterval limit);
BOOL DPIsKeptSite(NSString *url);
