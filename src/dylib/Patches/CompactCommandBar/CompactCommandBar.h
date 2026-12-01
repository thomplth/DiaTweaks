#import "StdPatch/StdPatch.h"
#import "Patches/TurnOffAI/TurnOffAI.h"
#import "Patches/HideSetupSuggestions/HideSetupSuggestions.h"

extern DPPatch DPCompactCommandBar, DPCompactWithChat;

NSView *DPCommandBarPart(NSView *commandBar, const char *className);
BOOL DPChatLocked(NSView *view);
void DPForgetChatLocked(NSView *toolbar);
NSView *DPCompactToolbar(NSView *commandBar);
void DPRememberChatLocked(BOOL locked);
NSView *DPGoButton(NSView *toolbar);
void DPApplyCompactCommandBar(DPPatch *patch);
CGFloat DPTrim(NSView *container);
void DPSetTrim(NSView *container, CGFloat trim);
NSSize DPCompactSize(NSView *container, NSSize size);
void DPInstallCommandBarLayout(void);
void DPInstallNewTabLayout(void);
BOOL DPTrimsPanel(NSView *panel);

// Every tweak that hides suggestion rows needs the bar, its panel and the new tab page trimmed the same way.
static inline BOOL DPTrimsSuggestions(void) {
    return DPCompactCommandBar.on || DPTurnOffAI.on || DPHideSetupSuggestions.on;
}
