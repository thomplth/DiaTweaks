#import "CompactCommandBar.h"

static void DPApplyHideCommandBarChat(DPPatch *patch) {
    DPApplyCompactCommandBar(patch);
    DPApplyAIRows();
}

static NSString *DPVerifyHideCommandBarChat(DPPatch *patch) {
    return DPVerifyCommandBarLayout();
}

DP_PATCH(DPHideCommandBarChat) {
    .key = @"hideCommandBarChat",
    .order = 92,
    .section = @"Command Bar",
    .title = @"Hide Chat in Command Bar",
    .detail = @"Hide the chat row under the input (Add tabs or files, dictation and Go) and the chat suggestions in the command bar. Return still opens what you type.",
    .symbol = @"bubble.left.fill",
    .tint = @"systemOrangeColor",
    .classes = DPClasses(DPDiaPopover, DPDiaAssistantPanel, DPDiaNewTabPage, DPDiaCommandBar, DPDiaCommandBarInput, DPDiaCommandBarText, DPDiaCommandBarSuggestions, DPDiaCommandBarToolbar, DPDiaCommandBarButton),
    .apply = DPApplyHideCommandBarChat,
    .verify = DPVerifyHideCommandBarChat,
};
