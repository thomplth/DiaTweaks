#import "Patches/DiscardInactiveTabs/DiscardInactiveTabs.h"

void DPRequestTabStates(void) {}
void DPOnLaunch(void (^block)(void)) { block(); }
BOOL DPDelegateShowsTabPage(id delegate) { return YES; }
BOOL DPIsKeptSite(NSString *url) { return NO; }

@interface ArcWebContents : NSObject
@property long state;
@property long visibility;
@property NSUInteger discards;
- (instancetype)initWithWebContents:(void *)native;
- (void)setUIDelegate:(id)delegate;
@end

@implementation ArcWebContents
- (instancetype)initWithWebContents:(void *)native { return [super init]; }
- (void)setUIDelegate:(id)delegate {}
- (NSURL *)url { return [NSURL URLWithString:@"https://reload.test"]; }
- (BOOL)audible { return NO; }
- (BOOL)hasFocus { return NO; }
- (BOOL)isFullscreen { return NO; }
- (BOOL)hasDirtyTextField { return NO; }
- (BOOL)isLoading { return NO; }
- (BOOL)hadFormOrUserEdits { return NO; }
- (void)discard { self.discards++; }
@end

@interface _TtC3ADK18WebContentChromium : NSObject
- (void)webContents:(ArcWebContents *)page finalizeDiscardRequest:(BOOL)discarded;
@end

@implementation _TtC3ADK18WebContentChromium
- (void)webContents:(ArcWebContents *)page finalizeDiscardRequest:(BOOL)discarded { if (discarded) page.state = 1; }
@end

int main(void) {
    @autoreleasepool {
        DPInstallDiscarder();
        ArcWebContents *page = [[ArcWebContents alloc] initWithWebContents:NULL];
        NSObject *delegate = [NSObject new];
        [page setUIDelegate:delegate];
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
        DPDiscardIdleTabs(0.1);
        NSCAssert(page.discards == 1, @"a page that has been hidden for the full delay can be discarded");
        _TtC3ADK18WebContentChromium *chromium = [_TtC3ADK18WebContentChromium new];
        [chromium webContents:page finalizeDiscardRequest:YES];
        page.state = 0;
        DPDiscardIdleTabs(0.1);
        NSCAssert(page.discards == 1, @"a page reloaded while hidden starts a fresh idle period");
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
        DPDiscardIdleTabs(0.1);
        NSCAssert(page.discards == 2, @"a reloaded page can be discarded once the fresh idle period elapses");
        puts("all discard contents checks passed");
    }
    return 0;
}
