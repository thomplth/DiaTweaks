#import "Commands/GroupTabs/GroupTabs.h"
#import "Patches/CommandBar/CommandBarOverlay.h"
#import "Patches/NativePeek/NativePeek.h"
#import <objc/message.h>

extern DPPatch DPNewTabNextToCurrent;

@interface DPBarNavigation : NSObject
@property(weak) id source, controller, browser;
@end

@implementation DPBarNavigation
@end

static char DPBarNavigationKey;

static SEL DPCreateTab(void) { return @selector(browser:didCreateNewWebContents:isActive:); }

static id DPBarController_load(id self, SEL _cmd, NSURL *url, NSURL *origin, NSInteger transition, BOOL address, BOOL http) {
    NSWindow *window = address && DPCommandBar.on ? NSApp.keyWindow : nil;
    DPBarNavigation *submission = window ? DPGet(window, &DPBarNavigationKey) : nil;
    if (submission.controller == self && url) {
        id source = submission.source, browser = submission.browser;
        id delegate = browser ? DPGroupingDelegate(browser) : nil;
        SEL create = DPCreateTab();
        DPSet(window, &DPBarNavigationKey, nil);
        if (source && [delegate respondsToSelector:create]) {
            id page = DPMakeTabPage(window, source);
            id controller = DPValueForKey(page, @"navigationController");
            if (DPIsHooked([controller class], _cmd, (IMP)DPBarController_load)) {
                id navigation = DPCallOriginal(DPBarController_load, controller, url, origin, transition, address, http);
                // Dia places new tabs by its sidebar preference. Link-created tabs follow their opener.
                ((void (*)(id, SEL, id, id, BOOL))objc_msgSend)(delegate, create, browser, page, YES);
                return navigation;
            }
            if ([page respondsToSelector:@selector(close)]) ((void (*)(id, SEL))objc_msgSend)(page, @selector(close));
        }
        // A failed new tab must never load the accepted URL into the source.
        NSBeep();
        return nil;
    }
    return DPCallOriginal(DPBarController_load, self, url, origin, transition, address, http);
}

BOOL DPBeginBarNavigation(NSWindow *window) {
    if (DPNewTabNextToCurrent.on) return NO;
    id source = DPPeekSourceWebContentsIn(window, nil);
    if (!source || DPInSplit(DPValueForKey(source, @"nativeView"))) return NO;
    id browser = DPBrowserOfContents(source) ?: DPBrowserOfWindow(window);
    if (!browser || ![DPGroupingDelegate(browser) respondsToSelector:DPCreateTab()]) return NO;
    id controller = DPValueForKey(source, @"navigationController");
    SEL load = @selector(load:initiatorOrigin:transition:fromAddressBar:typedWithHttpScheme:);
    DPHookClass(objc_getClass(DPDiaWebContentsNavigationController), load, (IMP)DPBarController_load);
    if (!DPIsHooked([controller class], load, (IMP)DPBarController_load)) return NO;
    DPBarNavigation *submission = [DPBarNavigation new];
    submission.source = source;
    submission.controller = controller;
    submission.browser = browser;
    DPSet(window, &DPBarNavigationKey, submission);
    return YES;
}

void DPEndBarNavigation(NSWindow *window, BOOL allowSubmission) {
    DPBarNavigation *submission = DPGet(window, &DPBarNavigationKey);
    if (!submission) return;
    if (!allowSubmission) return DPSet(window, &DPBarNavigationKey, nil);
    // Dia dismisses its popover before loading the accepted result in the same turn.
    __weak NSWindow *weak = window;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (DPGet(weak, &DPBarNavigationKey) == submission) DPSet(weak, &DPBarNavigationKey, nil);
    });
}
