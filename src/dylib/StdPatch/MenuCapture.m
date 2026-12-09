#import "StdPatch/StdPatch.h"

@interface DPMenuCapture : NSObject
@property (nonatomic) NSMenu *menu;
@end

@implementation DPMenuCapture
@end

static DPMenuCapture *DPActiveCapture;

NSMenu *DPCaptureMenu(void (^show)(void)) {
    DPMenuCapture *outer = DPActiveCapture, *capture = [DPMenuCapture new];
    DPActiveCapture = capture;
    @try {
        show();
    } @finally {
        DPActiveCapture = outer;
    }
    return capture.menu;
}

BOOL DPCaptureShownMenu(NSMenu *menu) {
    if (!NSThread.isMainThread || !DPActiveCapture) return NO;
    DPActiveCapture.menu = menu;
    return YES;
}
