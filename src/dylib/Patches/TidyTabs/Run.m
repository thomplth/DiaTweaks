#import "Run.h"
#import "TidyTabs.h"

@implementation DPTidyRun
@end

static DPTidyRun *DPActiveTidy;

DPTidyRun *DPTidyActiveRun(void) { return DPActiveTidy; }
BOOL DPTidyIsBusy(void) { return DPActiveTidy != nil; }

void DPTidySetBusy(BOOL busy) {
    if (busy == DPTidyIsBusy()) return;
    DPActiveTidy = busy ? [DPTidyRun new] : nil;
    DPTidyBusyChanged();
}
