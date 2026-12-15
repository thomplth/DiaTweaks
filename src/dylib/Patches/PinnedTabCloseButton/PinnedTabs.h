#import "StdPatch/StdPatch.h"

extern DPPatch DPPinnedTabCloseButton, DPPinnedTabMinusButton;

id DPViewModelDelegate(NSView *view);
NSView *DPEnclosingTab(NSView *view);
void DPRelayoutTabContents(void);

id DPPageController(NSView *content);
NSUInteger DPTabPageCount(NSView *tab);
id DPAttributes(NSView *content);
BOOL DPIsOpenPinned(NSView *content);
BOOL DPClickWithCloseStyle(NSView *content, uint8_t closeStyle, void (^click)(void));
BOOL DPClickKeepingTab(NSView *content, void (^click)(void));
BOOL DPCloseKeepingTab(NSView *content);

void DPInstallFolderButtons(void);
void DPSyncFolderButtons(void);
NSString *DPVerifyFolderButtons(BOOL on);

// Dia 1.60 renamed isInFavoritesOrPinnedContainer to isPinned and replaced activeURL with active.
static inline BOOL *DPPinnedIvar(id attributes) {
    return (BOOL *)(DPIvar(attributes, "isPinned") ?: DPIvar(attributes, "isInFavoritesOrPinnedContainer"));
}

static inline BOOL DPAttributesKnowOpenState(id attributes) {
    return DPPinnedIvar(attributes) && (DPIvar(attributes, "active") || DPIvar(attributes, "activeURL"));
}
