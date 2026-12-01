#import "StdPatch/StdPatch.h"

extern DPPatch DPPeekTabIndicator;

// What the pass is holding, so verify and the test suite can tell a stray 👀 from a Peek's own tab.
NSUInteger DPPeekTabIndicatorCount(void);
BOOL DPPeekTabIndicatorWatching(void);
