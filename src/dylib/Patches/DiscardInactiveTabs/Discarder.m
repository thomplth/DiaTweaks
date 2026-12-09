#import "DiscardInactiveTabs.h"
#import <objc/message.h>

typedef NS_ENUM(long, DPVisibility) { DPVisibilityHidden = 0 };
typedef NS_ENUM(long, DPWebContentsState) { DPWebContentsAlive = 0 };
typedef NS_OPTIONS(NSUInteger, DPKeepReason) { DPKeepPiP = 1 << 0, DPKeepSharing = 1 << 1 };

typedef NS_ENUM(NSUInteger, DPContentsPhase) { DPContentsVisible, DPContentsHidden, DPContentsInUse, DPContentsAwaitingReload };

@interface DPDiscardContents : NSObject
@property (nonatomic) DPContentsPhase phase;
@property (nonatomic) NSTimeInterval hiddenAt;
@property (nonatomic) DPKeepReason keepReasons;
@property (nonatomic, weak) id uiDelegate;
@property (nonatomic, copy) NSString *loggedReason;
@end

@implementation DPDiscardContents
@end

static NSMapTable<id, DPDiscardContents *> *DPDiscardPages;

static DPDiscardContents *DPDiscardRecord(id contents) {
    if (!contents) return nil;
    DPDiscardContents *record = [DPDiscardPages objectForKey:contents];
    if (!record) [DPDiscardPages setObject:(record = [DPDiscardContents new]) forKey:contents];
    return record;
}

static long DPLongOf(id object, const char *selector) {
    return ((long (*)(id, SEL))objc_msgSend)(object, sel_registerName(selector));
}

static BOOL DPBoolOf(id object, const char *selector) {
    return ((BOOL (*)(id, SEL))objc_msgSend)(object, sel_registerName(selector));
}

static id DPObjectOf(id object, const char *selector) {
    return ((id (*)(id, SEL))objc_msgSend)(object, sel_registerName(selector));
}

static void DPNoteVisibility(id contents, long visibility) {
    DPDiscardContents *record = DPDiscardRecord(contents);
    if (visibility != DPVisibilityHidden) {
        record.phase = DPContentsVisible;
        return;
    }
    if (record.phase == DPContentsVisible) {
        record.phase = DPContentsHidden;
        record.hiddenAt = NSProcessInfo.processInfo.systemUptime;
    }
}

static id DPWebContents_init(id self, SEL _cmd, void *native) {
    id contents = DPCallOriginal(DPWebContents_init, self, native);
    DPNoteVisibility(contents, DPVisibilityHidden);
    DPRequestTabStates();
    return contents;
}

static void DPWebContents_setVisibility(id self, SEL _cmd, long visibility) {
    DPCallOriginal(DPWebContents_setVisibility, self, visibility);
    DPNoteVisibility(self, visibility);
    DPRequestTabStates();
}

static void DPWebContents_setUIDelegate(id self, SEL _cmd, id delegate) {
    DPCallOriginal(DPWebContents_setUIDelegate, self, delegate);
    DPDiscardRecord(self).uiDelegate = delegate;
}

static void DPSetKept(id contents, DPKeepReason reason, BOOL kept) {
    DPDiscardContents *record = DPDiscardRecord(contents);
    record.keepReasons = kept ? record.keepReasons | reason : record.keepReasons & ~reason;
}

static void DPDelegate_pipCreated(id self, SEL _cmd, id contents, id controller) {
    DPCallOriginal(DPDelegate_pipCreated, self, contents, controller);
    DPSetKept(contents, DPKeepPiP, YES);
}

static void DPDelegate_pipDestroyed(id self, SEL _cmd, id contents) {
    DPCallOriginal(DPDelegate_pipDestroyed, self, contents);
    DPSetKept(contents, DPKeepPiP, NO);
}

static void DPDelegate_pipShown(id self, SEL _cmd, id contents) {
    DPCallOriginal(DPDelegate_pipShown, self, contents);
    DPSetKept(contents, DPKeepPiP, YES);
}

static void DPDelegate_pipHidden(id self, SEL _cmd, id contents) {
    DPCallOriginal(DPDelegate_pipHidden, self, contents);
    DPSetKept(contents, DPKeepPiP, NO);
}

static void DPDelegate_pipClosed(id self, SEL _cmd, id contents) {
    DPCallOriginal(DPDelegate_pipClosed, self, contents);
    DPSetKept(contents, DPKeepPiP, NO);
}

static void DPDelegate_shareChanged(id self, SEL _cmd, id contents, long state) {
    DPCallOriginal(DPDelegate_shareChanged, self, contents, state);
    DPSetKept(contents, DPKeepSharing, state != 0);
}

static void DPDiscardFinalized(id self, SEL _cmd, id contents, BOOL discarded) {
    DPCallOriginal(DPDiscardFinalized, self, contents, discarded);
    if (!discarded || !contents) return;
    DPDiscardContents *record = [DPDiscardPages objectForKey:contents];
    record.phase = DPContentsAwaitingReload;
    record.loggedReason = nil;
}

static DPTabFacts DPFactsOf(id contents, NSTimeInterval hiddenFor) {
    id delegate = [DPDiscardPages objectForKey:contents].uiDelegate;
    NSString *url = [DPObjectOf(contents, "url") description];
    return (DPTabFacts){
        .hiddenFor = hiddenFor,
        .tabPage = delegate && DPDelegateShowsTabPage(delegate),
        .hasURL = url.length > 0,
        .keptSite = url.length && DPIsKeptSite(url),
        .visible = DPLongOf(contents, "visibility") != DPVisibilityHidden,
        .focused = DPBoolOf(contents, "hasFocus"),
        .fullscreen = DPBoolOf(contents, "isFullscreen"),
        .dirtyTextField = DPBoolOf(contents, "hasDirtyTextField"),
        .loading = DPBoolOf(contents, "isLoading"),
        .formEdits = DPBoolOf(contents, "hadFormOrUserEdits"),
    };
}

// Logged once per tab and reason, so `log stream --predicate 'eventMessage CONTAINS "DiaPatches: keeping"'` says why an
// old hidden tab is still loaded without repeating every minute.
static void DPNoteKept(id contents, NSString *reason, NSTimeInterval hiddenFor) {
    DPDiscardContents *record = [DPDiscardPages objectForKey:contents];
    if ([record.loggedReason isEqualToString:reason]) return;
    record.loggedReason = reason;
    id url = DPObjectOf(contents, "url");
    NSString *host = ([url isKindOfClass:NSURL.class] ? [(NSURL *)url host] : nil) ?: @"a page";
    NSLog(@"DiaPatches: keeping %@, hidden for %.1f hours: %@", host, hiddenFor / 3600, reason);
}

// Lowering the timeouts in WebContentLifecycleController's config instead changed no tab's state in about 9 minutes at a
// 1-minute limit (seen in a VM, on a small tab set), so what gates its optimizer is unknown and can't be relied on.
void DPDiscardIdleTabs(NSTimeInterval limit) {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    for (id contents in DPDiscardPages.keyEnumerator.allObjects) {
        DPDiscardContents *record = [DPDiscardPages objectForKey:contents];
        if (record.phase == DPContentsVisible) continue;
        if (DPLongOf(contents, "state") != DPWebContentsAlive) {
            record.phase = DPContentsAwaitingReload;
            continue;
        }
        if (DPBoolOf(contents, "audible") || record.keepReasons) {
            record.phase = DPContentsInUse;
            continue;
        }
        if (record.phase != DPContentsHidden) {
            record.phase = DPContentsHidden;
            record.hiddenAt = now;
        }
        NSTimeInterval hiddenFor = now - record.hiddenAt;
        if (hiddenFor < limit) continue;
        NSString *reason = DPDiscardKeepReason(DPFactsOf(contents, hiddenFor), limit);
        if (reason) {
            DPNoteKept(contents, reason, hiddenFor);
            continue;
        }
        record.loggedReason = nil;
        ((void (*)(id, SEL))objc_msgSend)(contents, sel_registerName("discard"));
    }
}

void DPInstallDiscarder(void) {
    DPDiscardPages = [NSMapTable weakToStrongObjectsMapTable];
    DPOnLaunch(^{
        DPHook(DPDiaWebContent, @selector(webContents:finalizeDiscardRequest:), (IMP)DPDiscardFinalized);
    });
    DPHook(DPDiaWebContents, sel_registerName("initWithWebContents:"), (IMP)DPWebContents_init);
    DPHook(DPDiaWebContents, sel_registerName("setVisibility:"), (IMP)DPWebContents_setVisibility);
    DPHook(DPDiaWebContents, sel_registerName("setUIDelegate:"), (IMP)DPWebContents_setUIDelegate);
    DPHook(DPDiaWebContentDelegate, sel_registerName("webContents:pipControllerCreated:"), (IMP)DPDelegate_pipCreated);
    DPHook(DPDiaWebContentDelegate, sel_registerName("webContentsPiPControllerDestroyed:"), (IMP)DPDelegate_pipDestroyed);
    DPHook(DPDiaWebContentDelegate, sel_registerName("webContentsShowPiP:"), (IMP)DPDelegate_pipShown);
    DPHook(DPDiaWebContentDelegate, sel_registerName("webContentsHidePiP:"), (IMP)DPDelegate_pipHidden);
    DPHook(DPDiaWebContentDelegate, sel_registerName("webContentsClosePiP:"), (IMP)DPDelegate_pipClosed);
    DPHook(DPDiaWebContentDelegate, sel_registerName("webContents:onShareThisTabStateChanged:"), (IMP)DPDelegate_shareChanged);
}
