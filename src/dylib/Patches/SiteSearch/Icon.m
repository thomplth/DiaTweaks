#import "SiteSearch.h"
#import "Commands/GroupTabs/GroupTabs.h"
#import <objc/message.h>

// Dia only answers with icons it already has, so this never fetches anything.
void DPLoadSiteIcon(DPSite *site, NSWindow *window, void (^use)(NSImage *icon)) {
    id context = DPValueForKey(DPBrowserOfWindow(window) ?: DPCommandBrowser(), @"context");
    SEL sel = NSSelectorFromString(@"favicon:iconTypes:sizeInPixels:fallbackToHost:completion:");
    NSMethodSignature *signature = [context respondsToSelector:sel] ? [context methodSignatureForSelector:sel] : nil;
    if (signature.numberOfArguments != 7) return;
    static const long anyFavicon = 1;
    ((void (*)(id, SEL, id, long, long, BOOL, id))objc_msgSend)(context, sel, DPSiteSearchURL(site, @""), anyFavicon, 32, YES, ^(id icon) {
        if ([icon isKindOfClass:NSImage.class]) dispatch_async(dispatch_get_main_queue(), ^{ use(icon); });
    });
}
