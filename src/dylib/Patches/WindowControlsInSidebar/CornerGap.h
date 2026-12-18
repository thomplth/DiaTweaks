#import <AppKit/AppKit.h>

BOOL DPIsCornerHeader(NSView *header);
BOOL DPInFloatingSidebar(NSView *view);
BOOL DPSidebarClosed(NSView *corner);
NSStackView *DPHeaderRow(NSView *header);
void DPRelayoutCorner(NSView *header);
void DPRelayoutToolbars(void);
void DPInstallCornerGap(void);
NSString *DPVerifyCornerGap(void);
