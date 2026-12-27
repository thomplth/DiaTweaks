#import "StdPatch/StdPatch.h"
#import "Patches/TurnOffAI/TurnOffAI.h"
#import "Patches/HideSetupSuggestions/HideSetupSuggestions.h"

extern DPPatch DPCompactCommandBar, DPCompactWithChat;

NSView *DPCommandBarPart(NSView *commandBar, const char *className);
BOOL DPOnCommandBarSurface(NSView *view);
BOOL DPChatLocked(NSView *view);
void DPForgetChatLocked(NSView *toolbar);
NSView *DPCompactToolbar(NSView *commandBar);
void DPRememberChatLocked(BOOL locked);
NSView *DPGoButton(NSView *toolbar);
NSView *DPInlineGo(NSView *toolbar);
void DPApplyCompactCommandBar(DPPatch *patch);
NSString *DPVerifyCommandBarLayout(void);
CGFloat DPTrim(NSView *container);
void DPSetTrim(NSView *container, CGFloat trim);
NSSize DPCompactSize(NSView *container, NSSize size);
void DPInstallCommandBarLayout(void);
void DPInstallNewTabLayout(void);
BOOL DPTrimsPanel(NSView *panel);

// Hiding the chat row trims the bar the same way compacting does, so both run the same layout.
static inline BOOL DPCompactsBar(void) {
    return DPCompactCommandBar.on || DPHideCommandBarChat.on;
}

// Every tweak that hides suggestion rows needs the bar, its panel and the new tab page trimmed the same way.
static inline BOOL DPTrimsSuggestions(void) {
    return DPCompactsBar() || DPTurnOffAI.on || DPHideSetupSuggestions.on;
}
