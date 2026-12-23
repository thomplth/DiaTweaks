#import "Patches/TidyTabs/TidyTabs.h"
#import "Patches/TidyTabs/Run.m"
#import "Patches/TidyTabs/Action.m"
#import "runloop.h"

static int failures;

static void expectEqual(id got, id want, NSString *what) {
    if ([got isEqual:want] || got == want) return;
    failures++;
    printf("FAIL %s: got %s, want %s\n", what.UTF8String, [[got description] UTF8String], [[want description] UTF8String]);
}

@interface DPFakeContents : NSObject
@property long long sessionId;
@property NSString *url;
@end
@implementation DPFakeContents
@end

@interface DPFakeDelegate : NSObject
@property NSMutableArray *folderAnswers;
@end
@implementation DPFakeDelegate
- (void)browser:(id)browser getAllTabGroupsWithCompletion:(void (^)(NSArray *))done {
    [self.folderAnswers addObject:[done copy]];
}
@end

void DPTidyBusyChanged(void) {}

static id worldBrowser, worldDelegate;
static NSArray *worldContents;
static NSDictionary<NSString *, NSString *> *worldLoose;
static DPFakeDelegate *delegate;
static NSMutableArray *modelPrompts, *modelAnswers, *madeOps, *undoIDs;

id DPBrowserOfWindow(NSWindow *window) { return worldBrowser; }
id DPGroupingDelegate(id browser) { return worldDelegate; }
NSArray *DPTrackedContents(id browser) { return worldContents ?: @[]; }
long long DPSessionOf(id contents) { return [(DPFakeContents *)contents sessionId]; }
NSString *DPDomainKey(NSString *urlString) { return urlString.length ? @"example.com" : nil; }
NSDictionary<NSString *, NSString *> *DPTidyLooseTabs(NSWindow *window) { return worldLoose; }
NSString *DPTidyAddress(NSString *url, NSString *host) { return url; }
NSDictionary *DPTabPlaces(id browser, NSDictionary<NSNumber *, NSString *> *urls) { return @{}; }

static void applyOps(NSArray<NSDictionary *> *ops, NSUInteger index, BOOL (^willApply)(NSArray *), void (^done)(void)) {
    if (index >= ops.count || (willApply && !willApply(ops[index][@"ids"]))) return done();
    [madeOps addObject:ops[index][@"ids"]];
    dispatch_async(dispatch_get_main_queue(), ^{ applyOps(ops, index + 1, willApply, done); });
}

void DPRunOps(id delegate, id browser, NSArray<NSDictionary *> *ops, BOOL (^willApply)(NSArray *), void (^done)(void)) {
    applyOps(ops, 0, willApply, done);
}

void DPOfferUndo(id delegate, id browser, NSArray *ids, NSDictionary *places) {
    [undoIDs addObject:ids ?: @[]];
}

void DPTidyAskModel(NSArray *tabs, void (^done)(NSArray *groups, NSString *error)) {
    [modelPrompts addObject:tabs];
    [modelAnswers addObject:[done copy]];
}

@implementation DPTidyHover
+ (DPTidyHover *)forList:(NSView *)list { return nil; }
+ (DPTidyHover *)attachToList:(NSView *)list { return [DPTidyHover new]; }
- (void)detach {}
- (void)track {}
@end
@implementation DPTidyBrush
- (void)showBusy {}
@end
@implementation DPTidyRowView
@end
DPTidyRowView *DPTidyRowIn(NSView *list, BOOL create) { return nil; }
NSHashTable<DPTidyBrush *> *DPTidyBrushes(void) { return [NSHashTable weakObjectsHashTable]; }
NSArray<NSView *> *DPTidyTrackedLists(void) { return @[]; }
void DPRelayoutTidyLists(void) {}
void DPInstallTidyLayout(void) {}
void DPInstallTidySeparator(void) {}
void DPPlaceSeparatorBrush(NSView *separator) {}
BOOL DPIsKind(id object, const char *className) { return NO; }
NSArray<NSView *> *DPFindViews(const char *className) { return @[]; }

#import "Patches/TidyTabs/TidyTabs.m"

static void drain(NSTimeInterval seconds) {
    DPDrainMainQueue(seconds);
}

static void resetCase(void) {
    DPTidySetBusy(NO);
    worldBrowser = [NSObject new];
    delegate = [DPFakeDelegate new];
    delegate.folderAnswers = [NSMutableArray array];
    worldDelegate = delegate;
    modelPrompts = [NSMutableArray array];
    modelAnswers = [NSMutableArray array];
    madeOps = [NSMutableArray array];
    undoIDs = [NSMutableArray array];
    NSMutableArray *contents = [NSMutableArray array];
    NSMutableDictionary *loose = [NSMutableDictionary dictionary];
    for (NSUInteger i = 1; i <= 6; i++) {
        DPFakeContents *page = [DPFakeContents new];
        page.sessionId = (long long)i;
        page.url = [NSString stringWithFormat:@"https://site%lu.example/page", (unsigned long)i];
        [contents addObject:page];
        loose[page.url] = [NSString stringWithFormat:@"Tab %lu", (unsigned long)i];
    }
    worldContents = contents;
    worldLoose = loose;
    DPTidyTabs.on = YES;
}

static void switchOff(void) {
    DPTidyTabs.on = NO;
    DPTidyTabs.apply(&DPTidyTabs);
}

static void switchOn(void) {
    DPTidyTabs.on = YES;
    DPTidyTabs.apply(&DPTidyTabs);
}

static void fireFolder(NSUInteger index, NSArray *groups) {
    void (^answer)(NSArray *) = delegate.folderAnswers[index];
    answer(groups);
}

static void fireModel(NSUInteger index, NSArray *groups) {
    void (^answer)(NSArray *, NSString *) = modelAnswers[index];
    answer(groups, nil);
}

static void checkOffBeforeFolders(NSWindow *win) {
    resetCase();
    DPTidyTabsNow(win);
    expectEqual(@(delegate.folderAnswers.count), @1, @"off before folders: Dia was asked for its folders");
    switchOff();
    expectEqual(@(DPTidyIsBusy()), @NO, @"off before folders: switching off clears busy");
    if (delegate.folderAnswers.count) fireFolder(0, @[]);
    drain(0.1);
    expectEqual(@(modelPrompts.count), @0, @"off before folders: nothing is asked of the model");
    expectEqual(@(madeOps.count), @0, @"off before folders: no group is made");
    expectEqual(@(undoIDs.count), @0, @"off before folders: no undo is offered");
    expectEqual(@(DPTidyIsBusy()), @NO, @"off before folders: not busy");
}

static void checkOffWhileModelAnswers(NSWindow *win) {
    resetCase();
    DPTidyTabsNow(win);
    fireFolder(0, @[]);
    drain(0.1);
    expectEqual(@(modelPrompts.count), @1, @"off while answering: the model is asked");
    switchOff();
    expectEqual(@(DPTidyIsBusy()), @NO, @"off while answering: switching off clears busy");
    if (modelAnswers.count) fireModel(0, @[ @[@1, @2], @[@3, @4], @[@5, @6] ]);
    drain(0.2);
    expectEqual(@(madeOps.count), @0, @"off while answering: the late answer makes no group");
    expectEqual(@(undoIDs.count), @0, @"off while answering: no undo is offered");
    expectEqual(@(DPTidyIsBusy()), @NO, @"off while answering: not busy");
}

static void checkOffMidRun(NSWindow *win) {
    resetCase();
    DPTidyTabsNow(win);
    fireFolder(0, @[]);
    drain(0.1);
    expectEqual(@(modelAnswers.count), @1, @"off mid-run: the model is asked");
    if (modelAnswers.count) fireModel(0, @[ @[@1, @2], @[@3, @4], @[@5, @6] ]);
    expectEqual(@(madeOps.count), @1, @"off mid-run: one group has been made");
    switchOff();
    drain(0.2);
    expectEqual(@(madeOps.count), @1, @"off mid-run: no group is made after switching off");
    expectEqual(@(undoIDs.count), @1, @"off mid-run: undo is offered once");
    expectEqual(undoIDs.lastObject, (@[ @1, @2 ]), @"off mid-run: undo is offered only for the group made");
    expectEqual(@(DPTidyIsBusy()), @NO, @"off mid-run: not busy");
}

static void checkStaysOn(NSWindow *win) {
    resetCase();
    DPTidyTabsNow(win);
    fireFolder(0, @[]);
    drain(0.1);
    expectEqual(@(modelAnswers.count), @1, @"stays on: the model is asked");
    if (modelAnswers.count) fireModel(0, @[ @[@1, @2], @[@3, @4], @[@5, @6] ]);
    drain(0.3);
    expectEqual(madeOps, (@[ @[ @1, @2 ], @[ @3, @4 ], @[ @5, @6 ] ]), @"stays on: all three groups are made in order");
    expectEqual(@(undoIDs.count), @1, @"stays on: undo is offered once");
    expectEqual(undoIDs.lastObject, (@[ @1, @2, @3, @4, @5, @6 ]), @"stays on: undo covers every grouped tab in order");
    expectEqual(@(DPTidyIsBusy()), @NO, @"stays on: not busy at the end");
}

static void checkOffOnNewRun(NSWindow *win) {
    resetCase();
    DPTidyTabsNow(win);
    fireFolder(0, @[]);
    drain(0.1);
    expectEqual(@(modelAnswers.count), @1, @"off then on: the first run asks the model");
    void (^oldAnswer)(NSArray *, NSString *) = modelAnswers.count ? modelAnswers[0] : nil;
    switchOff();
    switchOn();
    NSUInteger before = delegate.folderAnswers.count;
    DPTidyTabsNow(win);
    expectEqual(@(delegate.folderAnswers.count), @(before + 1), @"off then on: a new run asks Dia for its folders");
    if (delegate.folderAnswers.count > before) {
        fireFolder(before, @[]);
        drain(0.1);
    }
    if (modelAnswers.count > 1) fireModel(1, @[ @[@3, @4], @[@5, @6] ]);
    drain(0.3);
    if (oldAnswer) oldAnswer(@[ @[@1, @2] ], nil);
    drain(0.2);
    expectEqual(madeOps, (@[ @[ @3, @4 ], @[ @5, @6 ] ]), @"off then on: the new run makes its groups and the old run's late answer makes none");
    expectEqual(@(undoIDs.count), @1, @"off then on: undo is offered once");
    expectEqual(undoIDs.lastObject, (@[ @3, @4, @5, @6 ]), @"off then on: undo covers the new run's tabs");
    expectEqual(@(DPTidyIsBusy()), @NO, @"off then on: not busy at the end");
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
        win.releasedWhenClosed = NO;
        checkOffBeforeFolders(win);
        checkOffWhileModelAnswers(win);
        checkOffMidRun(win);
        checkStaysOn(win);
        checkOffOnNewRun(win);
        if (!failures) printf("all Tidy Tabs off checks passed\n");
        return failures ? 1 : 0;
    }
}
