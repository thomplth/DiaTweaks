#import "StdPatch/Hide.h"

extern DPPatch DPTurnOffAI, DPHideCommandBarChat;

BOOL DPIsAITitle(NSString *title);

CGFloat DPHiddenSuggestionsHeight(NSView *suggestions);

void DPInstallAIRows(void);
void DPApplyAIRows(void);
