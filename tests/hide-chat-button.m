#import "StdPatch/Hide.h"
#import <objc/message.h>

DPPatch *const *DPPatches;
NSUInteger DPPatchCount;
BOOL DPTesting = YES;

void DPAddLaunchFlag(NSString *flag) {}
void DPDropLaunchFlag(NSString *flag) {}
void DPHandOffAndQuit(NSArray<NSString *> *args) {}
void DPInstallAIRows(void) {}
void DPApplyAIRows(void) {}
void DPDismissConnectAppPrompts(void) {}
BOOL DPShortcutRecording(void) { return NO; }
BOOL DPSavedOn(DPPatch *patch) { return NO; }
void DPOnLaunch(void (^block)(void)) {}

#import "Patches/HideChatButton/HideChatButton.m"
#import "Patches/TurnOffAI/TurnOffAI.m"
#import "StdPatch/Hide.m"
#import "StdPatch/HideHosts.m"

@interface _TtC13NavigationBar17NavigationBarView : NSView
@end
@implementation _TtC13NavigationBar17NavigationBarView
@end

@interface _TtC13NavigationBar26NavigationBarCapsuleButton : NSButton
@end
@implementation _TtC13NavigationBar26NavigationBarCapsuleButton
@end

@interface _TtC5TabUI21TabPopoverActionsView : NSView
@end
@implementation _TtC5TabUI21TabPopoverActionsView
@end

@interface _TtC13NavigationBar16AssistantBarView : NSView {
@public
    NSView *browserUseButton;
    NSView *bookmarkButton;
}
@end
@implementation _TtC13NavigationBar16AssistantBarView
@end

@interface _TtC11Preferences25SettingsSectionHeaderView : NSView
@end
@implementation _TtC11Preferences25SettingsSectionHeaderView
@end

static void DPFakePane_layout(NSView *self, SEL _cmd) {
    struct objc_super sup = { self, NSView.class };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, _cmd);
}

static Class DPRegisterClass(Class superclass, const char *name) {
    Class cls = objc_getClass(name);
    if (cls) return cls;
    cls = objc_allocateClassPair(superclass, name, 0);
    objc_registerClassPair(cls);
    return cls;
}

static Class DPRegisterDia161PaneControls(void) {
    Class cls = objc_getClass(DPDiaTabPaneControls);
    if (cls) return cls;
    cls = objc_allocateClassPair(NSView.class, DPDiaTabPaneControls, 0);
    static const char *const ivars[] = {
        "browserUseControl", "browserUseSessionControls", "scheduleButton", "appSuggestionPill", "workspaceButton", NULL
    };
    for (const char *const *name = ivars; *name; name++)
        class_addIvar(cls, *name, sizeof(void *), 3, "@");
    class_addMethod(cls, @selector(layout), (IMP)DPFakePane_layout, "v@:");
    objc_registerClassPair(cls);
    return cls;
}

@interface DPTestWindow : NSWindow
@end
@implementation DPTestWindow
- (BOOL)isVisible { return YES; }
@end

static int failures;

// Counts how often the hide rules are asked, so a cached miss can be measured instead of timed.
static int gHideChecks;
static BOOL DPCountedHide(NSView *view) { gHideChecks++; return NO; }
static DPPatch DPCountedPatch = { .key = @"countedHide", .hides = DPCountedHide };

static void check(const char *what, BOOL ok) {
    if (!ok) printf("FAIL: %s\n", what), failures++;
}

static _TtC13NavigationBar26NavigationBarCapsuleButton *makeAskCapsule(BOOL withAction, BOOL withChatFill, NSString *toolTip, NSString *title) {
    _TtC13NavigationBar26NavigationBarCapsuleButton *button = [[_TtC13NavigationBar26NavigationBarCapsuleButton alloc] initWithFrame:NSMakeRect(0, 0, 72, 28)];
    if (withAction) button.action = @selector(didClickAskButton:);
    button.toolTip = toolTip;
    if (withChatFill) {
        NSView *holder = [[NSView alloc] initWithFrame:NSZeroRect];
        holder.hidden = YES;
        NSImageView *icon = [[NSImageView alloc] initWithFrame:NSZeroRect];
        icon.accessibilityLabel = @"chat fill";
        [holder addSubview:icon];
        [button addSubview:holder];
    }
    if (title) {
        NSTextField *label = [NSTextField labelWithString:title];
        [button addSubview:label];
    }
    return button;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];

        Class paneCls = DPRegisterDia161PaneControls();
        Class pillCls = DPRegisterClass(NSView.class, DPDiaTabSuggestionPill);
        Class paneBrowserUseBtnCls = DPRegisterClass(NSButton.class, DPDiaTabBrowserUseButton);
        Class paneBrowserUseCtrlsCls = DPRegisterClass(NSView.class, DPDiaTabBrowserUseCtrls);
        Class navBrowserUseStatusCls = DPRegisterClass(NSView.class, DPDiaBrowserUseStatus);
        Class paneBrowserUseStatCls = DPRegisterClass(NSView.class, DPDiaPaneBrowserUseStat);

        DPPatch *patches[] = { &DPHideChatButton, &DPTurnOffAI };
        DPPatches = patches;
        DPPatchCount = 2;

        DPHideChatButton.on = NO;
        DPTurnOffAI.on = NO;
        DPTurnOffAI.install();
        DPInstallHides();

        DPTestWindow *window = [[DPTestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 600)
                                                               styleMask:NSWindowStyleMaskBorderless
                                                                 backing:NSBackingStoreBuffered
                                                                   defer:NO];
        _TtC13NavigationBar17NavigationBarView *toolbar = [[_TtC13NavigationBar17NavigationBarView alloc] initWithFrame:NSMakeRect(0, 560, 1000, 40)];

        // 1.58.0 toolbar button with accessibilityLabel = "Chat with this tab"
        NSButton *legacyChat = [[NSButton alloc] initWithFrame:NSMakeRect(900, 6, 70, 28)];
        legacyChat.accessibilityLabel = @"Chat with this tab";

        // 1.58.1+ "Ask" capsule button: no accessibilityLabel, no toolTip, hidden "chat fill" image + "Ask" text
        _TtC13NavigationBar26NavigationBarCapsuleButton *askByIconOnly = makeAskCapsule(NO, YES, nil, @"Ask");
        // 1.58.1+/1.59.0 "Ask" capsule button matched by didClickAskButton: action (e.g. Split View tooltip)
        _TtC13NavigationBar26NavigationBarCapsuleButton *askByAction = makeAskCapsule(YES, NO, @"Chat with these tabs", @"Chat with Tabs");
        _TtC13NavigationBar26NavigationBarCapsuleButton *askByTooltip = makeAskCapsule(NO, NO, @"Chat with this tab", @"Chat about…");
        _TtC13NavigationBar26NavigationBarCapsuleButton *diaHiddenAsk = makeAskCapsule(YES, YES, nil, @"Ask");
        diaHiddenAsk.hidden = YES;

        // Other NavigationBarCapsuleButtons in Dia 1.58.0/1.59.0 that must NEVER be hidden
        _TtC13NavigationBar26NavigationBarCapsuleButton *shareCapsule = makeAskCapsule(NO, NO, @"Share", @"Share");
        shareCapsule.action = @selector(didClickShareButton:);
        _TtC13NavigationBar26NavigationBarCapsuleButton *exportCapsule = makeAskCapsule(NO, NO, @"Export logs", @"Export Logs");
        exportCapsule.action = @selector(didClickExportLogsButton:);
        _TtC13NavigationBar26NavigationBarCapsuleButton *popupCapsule = makeAskCapsule(NO, NO, nil, @"Open pop-up window");
        popupCapsule.action = @selector(didClickPopUpButton:);

        for (NSView *v in @[ legacyChat, askByIconOnly, askByAction, askByTooltip, diaHiddenAsk, shareCapsule, exportCapsule, popupCapsule ])
            [toolbar addSubview:v];
        [window.contentView addSubview:toolbar];

        _TtC5TabUI21TabPopoverActionsView *popoverActions = [[_TtC5TabUI21TabPopoverActionsView alloc] initWithFrame:NSMakeRect(0, 0, 120, 30)];
        NSButton *cardChat = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 24, 24)];
        cardChat.accessibilityLabel = @"Chat with this tab";
        [popoverActions addSubview:cardChat];

        check("DPIsChatButton matches legacy label button", DPIsChatButton(legacyChat));
        check("DPIsChatButton matches Ask capsule by chat fill subview", DPIsChatButton(askByIconOnly));
        check("DPIsChatButton matches Ask capsule by didClickAskButton: action", DPIsChatButton(askByAction));
        check("DPIsChatButton matches Ask capsule by tooltip", DPIsChatButton(askByTooltip));
        check("DPIsChatButton ignores Share capsule", !DPIsChatButton(shareCapsule));
        check("DPIsChatButton ignores Export Logs capsule", !DPIsChatButton(exportCapsule));
        check("DPIsChatButton ignores Pop-up blocker capsule", !DPIsChatButton(popupCapsule));
        check("DPIsAIView matches Ask capsule", DPIsAIView(askByIconOnly) && DPIsAIView(askByAction) && DPIsAIView(askByTooltip));
        check("DPIsAIView matches TabPopoverActionsView chat button", DPIsAIView(cardChat));
        check("DPIsAIView ignores non-chat capsules", !DPIsAIView(shareCapsule) && !DPIsAIView(exportCapsule) && !DPIsAIView(popupCapsule));

        [toolbar layout];
        check("off at launch keeps visible chat buttons visible",
              !legacyChat.hidden && !askByIconOnly.hidden && !askByAction.hidden && !askByTooltip.hidden);
        check("off at launch keeps Dia-hidden ask button hidden", diaHiddenAsk.hidden);
        check("off at launch keeps DPSuppressed empty", DPSuppressed.count == 0);
        check("off at launch verifies clean", !DPVerifyHides(&DPHideChatButton) && !DPVerifyHides(&DPTurnOffAI));

        DPHideChatButton.on = YES;
        DPApplyHides(&DPHideChatButton);
        check("Hide Chat Button hides legacy + all Ask capsule variants",
              legacyChat.hidden && askByIconOnly.hidden && askByAction.hidden && askByTooltip.hidden && diaHiddenAsk.hidden);
        check("Hide Chat Button never hides Share/Export/PopUp capsules",
              !shareCapsule.hidden && !exportCapsule.hidden && !popupCapsule.hidden);
        check("Hide Chat Button does not track Dia-hidden button in DPSuppressed", ![DPSuppressed containsObject:diaHiddenAsk]);
        check("Hide Chat Button blocks Dia re-showing Ask capsule while on", ({
            askByIconOnly.hidden = NO;
            askByAction.hidden = NO;
            askByIconOnly.hidden && askByAction.hidden;
        }));
        check("Share capsule setHidden: passes through while Hide Chat Button is on", ({
            shareCapsule.hidden = YES;
            BOOL hid = shareCapsule.hidden;
            shareCapsule.hidden = NO;
            hid && !shareCapsule.hidden;
        }));
        check("Hide Chat Button verifies clean while on", !DPVerifyHides(&DPHideChatButton));

        DPTurnOffAI.on = YES;
        DPApplyHides(&DPTurnOffAI);
        DPHideChatButton.on = NO;
        DPApplyHides(&DPHideChatButton);
        check("Turn Off AI keeps chat/Ask buttons hidden after Hide Chat Button turns off",
              legacyChat.hidden && askByIconOnly.hidden && askByAction.hidden && askByTooltip.hidden);
        check("Turn Off AI verifies clean while on", !DPVerifyHides(&DPTurnOffAI));

        DPTurnOffAI.on = NO;
        DPApplyHides(&DPTurnOffAI);
        check("turning both off restores all visible chat/Ask buttons",
              !legacyChat.hidden && !askByIconOnly.hidden && !askByAction.hidden && !askByTooltip.hidden);
        check("turning both off leaves Dia-hidden Ask button hidden", diaHiddenAsk.hidden);
        check("turning both off clears DPSuppressed", DPSuppressed.count == 0);
        check("turning both off verifies clean", !DPVerifyHides(&DPHideChatButton) && !DPVerifyHides(&DPTurnOffAI));

        DPTurnOffAI.on = YES;
        DPApplyHides(&DPTurnOffAI);
        DPEnforceHides(popoverActions);
        check("Turn Off AI alone hides legacy + Ask capsules + card chat button",
              legacyChat.hidden && askByIconOnly.hidden && askByAction.hidden && askByTooltip.hidden && cardChat.hidden);
        check("Turn Off AI alone leaves Share/Export/PopUp visible",
              !shareCapsule.hidden && !exportCapsule.hidden && !popupCapsule.hidden);
        DPTurnOffAI.on = NO;
        DPApplyHides(&DPTurnOffAI);
        check("Turn Off AI off restores card chat button and Ask capsules",
              !cardChat.hidden && !askByIconOnly.hidden && !askByAction.hidden && !askByTooltip.hidden && diaHiddenAsk.hidden && DPSuppressed.count == 0);

        // A view the rules passed over must be looked at again once it could match: Dia labels its views late.
        DPHideChatButton.on = YES;
        DPApplyHides(&DPHideChatButton);
        _TtC13NavigationBar26NavigationBarCapsuleButton *lateIcon = makeAskCapsule(NO, NO, nil, @"Ask");
        NSView *lateLabel = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 20, 20)];
        [toolbar addSubview:lateIcon];
        [toolbar addSubview:lateLabel];
        DPEnforceHides(toolbar);
        check("a capsule without a chat fill icon stays visible", !lateIcon.hidden && !lateLabel.hidden);
        NSView *lateHolder = [[NSView alloc] initWithFrame:NSZeroRect];
        NSImageView *lateChatFill = [[NSImageView alloc] initWithFrame:NSZeroRect];
        lateChatFill.accessibilityLabel = @"chat fill";
        [lateHolder addSubview:lateChatFill];
        [lateIcon addSubview:lateHolder];
        DPEnforceHides(toolbar);
        check("a chat fill icon added after the first look still hides its capsule", lateIcon.hidden);
        lateLabel.accessibilityLabel = @"Chat with this tab";
        DPEnforceHides(toolbar);
        check("a label set after the first look still hides its view", lateLabel.hidden);
        DPHideChatButton.on = NO;
        DPApplyHides(&DPHideChatButton);

        // Dia 1.61 pane AI controls, AssistantBarView->browserUseButton, Autopilot/Browser Use titles, and DPVerifyTurnOffAI.
        NSView *paneControls = [[paneCls alloc] initWithFrame:NSMakeRect(0, 500, 400, 32)];
        NSButton *browserUseControl = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 28, 28)];
        NSStackView *paneStack = [[NSStackView alloc] initWithFrame:NSMakeRect(30, 0, 120, 28)];
        NSView *browserUseSessionControls = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 60, 28)];
        [paneStack addSubview:browserUseSessionControls];
        NSButton *scheduleButton = [[NSButton alloc] initWithFrame:NSMakeRect(160, 0, 28, 28)];
        NSView *appSuggestionPill = [[NSView alloc] initWithFrame:NSMakeRect(196, 0, 80, 28)];
        NSButton *workspaceButton = [[NSButton alloc] initWithFrame:NSMakeRect(284, 0, 28, 28)];
        *(void **)DPIvar(paneControls, "browserUseControl") = (__bridge void *)browserUseControl;
        *(void **)DPIvar(paneControls, "browserUseSessionControls") = (__bridge void *)browserUseSessionControls;
        *(void **)DPIvar(paneControls, "scheduleButton") = (__bridge void *)scheduleButton;
        *(void **)DPIvar(paneControls, "appSuggestionPill") = (__bridge void *)appSuggestionPill;
        *(void **)DPIvar(paneControls, "workspaceButton") = (__bridge void *)workspaceButton;
        NSView *pillByClass = [[pillCls alloc] initWithFrame:NSMakeRect(0, 0, 60, 24)];
        NSButton *browserUseByClass = [[paneBrowserUseBtnCls alloc] initWithFrame:NSMakeRect(0, 0, 28, 28)];
        NSView *sessionControlsByClass = [[paneBrowserUseCtrlsCls alloc] initWithFrame:NSMakeRect(0, 0, 80, 28)];
        NSView *paneStatusByClass = [[paneBrowserUseStatCls alloc] initWithFrame:NSMakeRect(0, 0, 80, 24)];
        for (NSView *v in @[
            browserUseControl, paneStack, scheduleButton,
            appSuggestionPill, workspaceButton,
            pillByClass, browserUseByClass, sessionControlsByClass, paneStatusByClass
        ]) [paneControls addSubview:v];
        [window.contentView addSubview:paneControls];

        _TtC13NavigationBar16AssistantBarView *addressField = [[_TtC13NavigationBar16AssistantBarView alloc] initWithFrame:NSMakeRect(100, 6, 500, 28)];
        addressField->browserUseButton = [[NSButton alloc] initWithFrame:NSMakeRect(440, 2, 24, 24)];
        addressField->bookmarkButton = [[NSButton alloc] initWithFrame:NSMakeRect(470, 2, 24, 24)];
        [addressField addSubview:addressField->browserUseButton];
        [addressField addSubview:addressField->bookmarkButton];
        NSView *navStatusByClass = [[navBrowserUseStatusCls alloc] initWithFrame:NSMakeRect(610, 6, 80, 24)];
        [toolbar addSubview:addressField];
        [toolbar addSubview:navStatusByClass];

        check("DPIsAIView matches Dia 1.61 TabPaneControlsView AI ivars and dotted runtime classes",
              DPIsAIView(browserUseControl) && DPIsAIView(browserUseSessionControls)
              && DPIsAIView(scheduleButton) && DPIsAIView(appSuggestionPill)
              && DPIsAIView(pillByClass) && DPIsAIView(browserUseByClass) && DPIsAIView(sessionControlsByClass)
              && DPIsAIView(navStatusByClass) && DPIsAIView(paneStatusByClass));
        check("DPIsAIView ignores TabPaneControlsView workspaceButton", !DPIsAIView(workspaceButton));
        check("DPIsAIView matches AssistantBarView->browserUseButton and ignores bookmarkButton",
              DPIsAIView(addressField->browserUseButton) && !DPIsAIView(addressField->bookmarkButton));
        check("DPIsAITitle matches Dia 1.61 Browser Use / Autopilot / Scheduled Tasks titles",
              DPIsAITitle(@"Browser Use") && DPIsAITitle(@"Autopilot") && DPIsAITitle(@"Scheduled Tasks")
              && DPIsAITitle(@"Autopilot permissions") && DPIsAITitle(@"autopilot")
              && !DPIsAITitle(@"Chat with Support") && !DPIsAITitle(@"Bookmark This Tab"));

        [paneControls layout];
        [addressField layout];
        check("TabPaneControlsView layout hook registers paneControls in DPHideHosts",
              [DPHideHosts containsObject:paneControls]);
        check("Dia 1.61 AI controls stay visible when Turn Off AI is off",
              !browserUseControl.hidden && !browserUseSessionControls.hidden
              && !scheduleButton.hidden && !appSuggestionPill.hidden
              && !pillByClass.hidden && !browserUseByClass.hidden && !sessionControlsByClass.hidden
              && !navStatusByClass.hidden && !paneStatusByClass.hidden
              && !addressField->browserUseButton.hidden
              && !workspaceButton.hidden && !addressField->bookmarkButton.hidden);

        DPHideChatButton.on = YES;
        DPApplyHides(&DPHideChatButton);
        check("Hide Chat Button leaves Dia 1.61 pane and address bar controls untouched",
              !browserUseControl.hidden && !browserUseSessionControls.hidden
              && !scheduleButton.hidden && !appSuggestionPill.hidden
              && !pillByClass.hidden && !browserUseByClass.hidden && !sessionControlsByClass.hidden
              && !navStatusByClass.hidden && !paneStatusByClass.hidden
              && !addressField->browserUseButton.hidden
              && !workspaceButton.hidden && !addressField->bookmarkButton.hidden);
        DPHideChatButton.on = NO;
        DPApplyHides(&DPHideChatButton);

        NSMenu *menu161 = [[NSMenu alloc] initWithTitle:@"Tools"];
        NSMenuItem *autopilotItem = [[NSMenuItem alloc] initWithTitle:@"Autopilot" action:nil keyEquivalent:@""];
        NSMenuItem *diaHiddenItem = [[NSMenuItem alloc] initWithTitle:@"Browser Use" action:nil keyEquivalent:@""];
        diaHiddenItem.hidden = YES;
        [menu161 addItem:autopilotItem];
        [menu161 addItem:diaHiddenItem];

        NSView *briefSection = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 300, 80)];
        _TtC11Preferences25SettingsSectionHeaderView *briefHeader = [[_TtC11Preferences25SettingsSectionHeaderView alloc] initWithFrame:NSMakeRect(0, 0, 300, 24)];
        [briefHeader addSubview:[NSTextField labelWithString:@"Morning Brief"]];
        [briefSection addSubview:briefHeader];
        [briefHeader layout];
        check("Turn Off AI off: menu items, Morning Brief section, and DPVerifyTurnOffAI match initial state",
              !autopilotItem.hidden && diaHiddenItem.hidden && !briefSection.hidden && !DPTurnOffAI.verify(&DPTurnOffAI));

        DPTurnOffAI.on = YES;
        check("DPVerifyTurnOffAI fails before apply when AI views/items are still visible", DPTurnOffAI.verify(&DPTurnOffAI) != nil);
        DPTurnOffAI.apply(&DPTurnOffAI);
        check("Turn Off AI ON hides TabPaneControlsView AI controls and status views and keeps workspaceButton visible",
              browserUseControl.hidden && browserUseSessionControls.hidden
              && scheduleButton.hidden && appSuggestionPill.hidden
              && pillByClass.hidden && browserUseByClass.hidden && sessionControlsByClass.hidden
              && navStatusByClass.hidden && paneStatusByClass.hidden
              && !workspaceButton.hidden);
        check("Turn Off AI ON hides AssistantBarView->browserUseButton and keeps bookmarkButton visible",
              addressField->browserUseButton.hidden && !addressField->bookmarkButton.hidden);
        check("Turn Off AI ON blocks Dia re-showing AI NSButton and NSView controls while allowing workspaceButton / bookmarkButton", ({
            browserUseControl.hidden = NO;
            browserUseByClass.hidden = NO;
            pillByClass.hidden = NO;
            sessionControlsByClass.hidden = NO;
            navStatusByClass.hidden = NO;
            paneStatusByClass.hidden = NO;
            addressField->browserUseButton.hidden = NO;
            workspaceButton.hidden = YES;
            BOOL wsHid = workspaceButton.hidden;
            workspaceButton.hidden = NO;
            addressField->bookmarkButton.hidden = YES;
            BOOL bmHid = addressField->bookmarkButton.hidden;
            addressField->bookmarkButton.hidden = NO;
            browserUseControl.hidden && browserUseByClass.hidden && pillByClass.hidden && sessionControlsByClass.hidden
                && navStatusByClass.hidden && paneStatusByClass.hidden && addressField->browserUseButton.hidden
                && wsHid && !workspaceButton.hidden && bmHid && !addressField->bookmarkButton.hidden;
        }));
        check("Turn Off AI ON hides tracked AI menu items and Morning Brief section and verifies clean",
              autopilotItem.hidden && diaHiddenItem.hidden && briefSection.hidden && !DPTurnOffAI.verify(&DPTurnOffAI));

        // Verify unapplied menu / brief state is caught by DPVerifyTurnOffAI even when view hides already match.
        DPTurnOffAI.on = NO;
        DPApplyHides(&DPTurnOffAI);
        check("DPVerifyTurnOffAI catches still-hidden AI menu item before DPApplyTurnOffAI runs", DPTurnOffAI.verify(&DPTurnOffAI) != nil);
        for (NSMenuItem *item in DPAIItems.allObjects) DPTrack(item);
        check("DPVerifyTurnOffAI catches still-hidden Morning Brief section before DPHideBrief runs", DPTurnOffAI.verify(&DPTurnOffAI) != nil);
        DPTurnOffAI.apply(&DPTurnOffAI);
        check("Turn Off AI OFF restores Dia 1.61 TabPaneControlsView and AssistantBarView AI controls while keeping non-AI controls visible",
              !browserUseControl.hidden && !browserUseSessionControls.hidden
              && !scheduleButton.hidden && !appSuggestionPill.hidden
              && !pillByClass.hidden && !browserUseByClass.hidden && !sessionControlsByClass.hidden
              && !navStatusByClass.hidden && !paneStatusByClass.hidden
              && !addressField->browserUseButton.hidden
              && !workspaceButton.hidden && !addressField->bookmarkButton.hidden
              && DPSuppressed.count == 0);
        check("Turn Off AI OFF restores visible AI menu items, keeps Dia-hidden item hidden, restores Morning Brief, and verifies clean",
              !autopilotItem.hidden && diaHiddenItem.hidden && !briefSection.hidden && !DPTurnOffAI.verify(&DPTurnOffAI));

        // Unmatched views are the ones a layout pass spends its time on, so they are remembered until they change.
        DPPatch *counted[] = { &DPCountedPatch };
        DPPatches = counted;
        DPPatchCount = 1;
        DPCountedPatch.on = YES;
        DPApplyHides(&DPCountedPatch);
        _TtC13NavigationBar17NavigationBarView *plain = [[_TtC13NavigationBar17NavigationBarView alloc] initWithFrame:NSMakeRect(0, 0, 600, 40)];
        for (NSInteger i = 0; i < 300; i++) {
            NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
            [view addSubview:[NSImageView new]];
            [plain addSubview:view];
        }
        // 300 views, each holding one image view, so 601 views in the tree.
        gHideChecks = 0;
        DPEnforceHides(plain);
        int firstPass = gHideChecks;
        for (int pass = 0; pass < 49; pass++) DPEnforceHides(plain);
        check("every view is checked once, not once per layout pass", firstPass >= 601 && gHideChecks == firstPass);
        [[plain.subviews firstObject] addSubview:[NSImageView new]];
        DPEnforceHides(plain);
        check("a view that gains a subview is checked again", gHideChecks > firstPass);
        DPTesting = NO;
        check("DPAnyHidesOn stays YES on the cached production path while a hide patch is on", DPAnyHidesOn());
        DPCountedPatch.on = NO;
        DPApplyHides(&DPCountedPatch);
        check("DPAnyHidesOn flips to NO on the cached production path once every hide patch is off", !DPAnyHidesOn());
        DPTesting = YES;
    }
    if (failures) return 1;
    puts("PASS: hide-chat-button");
    return 0;
}
