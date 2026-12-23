#import "LittleDia.h"
#import <Carbon/Carbon.h>

extern BOOL DPTesting;

static NSMenuItem *gItem;
static NSUInteger gLookTurn;
static BOOL gLooking;
static int gLooks;
static EventHotKeyRef gHotKey;
static EventHandlerRef gHotKeyHandler;
static BOOL gTestHotKeyRegistered;
static const OSType DPLittleDiaHotKeySignature = 'LDia';
static const UInt32 DPLittleDiaHotKeyID = 1;

static NSMenu *DPFileMenu(void) { return [NSApp.mainMenu itemWithTitle:@"File"].submenu; }

static BOOL DPShouldShow(void) { return DPLittleDia.on && DPLittleDiaReady(); }

void DPFireLittleDiaHotKey(void) {
    if (!DPShouldShow() || DPShortcutRecording()) return;
    if (DPLittleDiaLauncher.on) DPToggleLittleDiaLauncher();
    else DPOpenBlankLittleDia();
}

static OSStatus DPLittleDiaHotKeyPressed(EventHandlerCallRef next, EventRef event, void *data) {
    EventHotKeyID hotKey = {0};
    OSStatus status = GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof hotKey, NULL, &hotKey);
    if (status != noErr || hotKey.signature != DPLittleDiaHotKeySignature || hotKey.id != DPLittleDiaHotKeyID) return eventNotHandledErr;
    DPFireLittleDiaHotKey();
    return noErr;
}

static void DPSyncLittleDiaHotKey(BOOL show) {
    if (DPTesting) {
        gTestHotKeyRegistered = show;
        return;
    }
    if (!show) {
        if (gHotKey) {
            UnregisterEventHotKey(gHotKey);
            gHotKey = NULL;
        }
        return;
    }
    if (!gHotKeyHandler) {
        EventTypeSpec spec = { .eventClass = kEventClassKeyboard, .eventKind = kEventHotKeyPressed };
        InstallEventHandler(GetApplicationEventTarget(), DPLittleDiaHotKeyPressed, 1, &spec, NULL, &gHotKeyHandler);
    }
    if (!gHotKey) {
        EventHotKeyID hotKey = { .signature = DPLittleDiaHotKeySignature, .id = DPLittleDiaHotKeyID };
        RegisterEventHotKey(kVK_ANSI_N, cmdKey | optionKey, hotKey, GetApplicationEventTarget(), 0, &gHotKey);
    }
}

BOOL DPLittleDiaHotKeyRegistered(void) { return DPTesting ? gTestHotKeyRegistered : gHotKey != NULL; }

// The extension is ready some time after launch, so this polls for a minute until it is.
void DPRefreshLittleDiaNewWindow(void) {
    NSMenu *file = DPFileMenu();
    BOOL show = DPShouldShow();
    DPSyncLittleDiaHotKey(show);
    if (gItem && file && show != ([file indexOfItem:gItem] >= 0)) {
        NSInteger after = [file indexOfItemWithTitle:@"New Incognito Window"];
        if (show) [file insertItem:gItem atIndex:after >= 0 ? after + 1 : file.numberOfItems];
        else [file removeItem:gItem];
    }
    if (show || !DPLittleDia.on) {
        gLooks = 0;
        gLooking = NO;
        gLookTurn++;
        return;
    }
    if (gLooking) return;
    if (gLooks >= 120) return;
    gLooking = YES;
    NSUInteger turn = gLookTurn;
    gLooks++;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (turn != gLookTurn) return;
        gLooking = NO;
        DPRefreshLittleDiaNewWindow();
    });
}

void DPInstallLittleDiaNewWindow(void) {
    gItem = DPMenuItem(@"New Little Dia Window", ^{
        if (!DPShouldShow()) return NSBeep();
        DPFireLittleDiaHotKey();
    });
    gItem.keyEquivalent = @"n";
    gItem.keyEquivalentModifierMask = NSEventModifierFlagOption | NSEventModifierFlagCommand;
    DPOnLaunch(^{ DPRefreshLittleDiaNewWindow(); });
    // With no window at launch the extension isn't ready until one opens, after the poll has given up.
    [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidBecomeMainNotification object:nil queue:nil usingBlock:^(NSNotification *note) { DPRefreshLittleDiaNewWindow(); }];
}

NSString *DPLittleDiaNewWindowProblem(void) {
    NSMenu *file = DPFileMenu();
    if (!file) return nil;
    BOOL shown = [file indexOfItem:gItem] >= 0;
    if (shown && !DPShouldShow()) return @"New Little Dia Window stays in the File menu";
    if (!shown && DPShouldShow()) return @"the File menu has no New Little Dia Window";
    return nil;
}
