#import "StdPatch/StdPatch.h"
#import "Updates/Updates.h"

extern DPPatch DPBriefLanguage;

// Must match diapatch's BriefLanguage.m.
static NSString *const DPBriefHeading = @"## Output language: ";
static BOOL DPBuilding, DPStale, DPBuilt;

static NSString *DPBriefPromptPath(void) {
    return [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"agent-server-resources/dist/prompts/skills/morning-brief/SKILL.md"];
}

static NSString *DPBriefStoriesPromptPath(void) {
    return [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"agent-server-resources/dist/prompts/skills/brief-stories/SKILL.md"];
}

static NSString *DPBriefStoriesPreviewPromptPath(void) {
    return [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"agent-server-resources/dist/prompts/skills/brief-stories-preview/SKILL.md"];
}

static NSString *DPBriefBundleConfigPath(void) {
    return [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"agent-server-resources/dist/prompt-bundle-configuration.json"];
}

static NSString *DPLanguageInFile(NSString *path) {
    NSString *prompt = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    NSRange heading = [prompt rangeOfString:DPBriefHeading options:NSBackwardsSearch];
    if (!heading.length) return nil;
    NSString *rest = [prompt substringFromIndex:NSMaxRange(heading)];
    NSUInteger end = [rest rangeOfString:@"\n"].location;
    return end == NSNotFound ? rest : [rest substringToIndex:end];
}

static NSString *DPInstalledLanguage(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *lang = DPLanguageInFile(DPBriefPromptPath());
    if (!lang) return nil;
    if ([fm fileExistsAtPath:DPBriefStoriesPromptPath()] && ![lang isEqual:DPLanguageInFile(DPBriefStoriesPromptPath())]) return nil;
    if ([fm fileExistsAtPath:DPBriefStoriesPreviewPromptPath()] && ![lang isEqual:DPLanguageInFile(DPBriefStoriesPreviewPromptPath())]) return nil;
    if ([fm fileExistsAtPath:DPBriefBundleConfigPath()]) {
        NSString *cfg = [[NSString stringWithContentsOfFile:DPBriefBundleConfigPath() encoding:NSUTF8StringEncoding error:NULL]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (![cfg isEqualToString:@"[]"]) return nil;
    }
    return lang;
}

static NSString *DPWantedLanguage(void) { return DPBriefLanguage.on ? DPChoice(&DPBriefLanguage) : nil; }

static BOOL DPSame(NSString *a, NSString *b) { return a == b || [a isEqual:b]; }

static NSString *DPKeptReason(NSString *output) {
    NSString *prefix = @"warning: kept the Morning Brief's language: ";
    for (NSString *line in [output componentsSeparatedByString:@"\n"])
        if ([line hasPrefix:prefix]) return [line substringFromIndex:prefix.length];
    return nil;
}

static void DPAlert(NSString *message, NSString *detail) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = message;
    alert.informativeText = detail;
    [alert runModal];
}

static void DPRebuild(void) {
    if (DPBuilding) return (void)(DPStale = YES);
    DPBuilding = YES;
    CFPreferencesAppSynchronize((__bridge CFStringRef)DPSettingsDomain());
    DPRunCLI(@[ @"build" ], ^(NSString *output) {
        DPBuilding = NO;
        DPBuilt = YES;
        if (DPStale) return DPStale = NO, DPRebuild();
        if (!output) return DPAlert(@"Couldn’t change the Morning Brief’s language", @"Dia keeps writing it as it does now.");
        NSString *kept = DPKeptReason(output);
        if (kept) return DPAlert(@"Couldn’t change the Morning Brief’s language", [NSString stringWithFormat:@"Dia keeps writing it as it does now: %@.", kept]);
        if (DPSame(DPWantedLanguage(), DPInstalledLanguage())) return;
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Relaunch Dia to change the Morning Brief’s language";
        alert.informativeText = @"Until then, Dia keeps writing it as it does now. The next brief Dia writes uses the new language.";
        [alert addButtonWithTitle:@"Relaunch"];
        [alert addButtonWithTitle:@"Later"];
        if ([alert runModal] == NSAlertFirstButtonReturn) DPHandOffAndQuit(@[ @"apply" ]);
    });
}

static BOOL DPHasBriefPrompt(void) { return [NSFileManager.defaultManager fileExistsAtPath:DPBriefPromptPath()]; }

static void DPApplyBriefLanguage(DPPatch *patch) {
    // Pause turns patches off without saving: keep the language Dia was built with.
    if (DPTesting || patch->on != DPSavedOn(patch) || !DPHasBriefPrompt()) return;
    // diapatch reads only saved settings, so persist the macOS-derived default before building.
    if (patch->on && ![DPSettingsDefaults() stringForKey:patch->choice]) [DPSettingsDefaults() setObject:DPChoice(patch) forKey:patch->choice];
    if (DPBuilt || DPBuilding || !DPSame(DPWantedLanguage(), DPInstalledLanguage())) DPRebuild();
}

static NSString *DPVerifyBriefLanguage(DPPatch *patch) {
    if (!DPHasBriefPrompt()) return @"Dia’s Morning Brief prompt isn’t in its bundle";
    if (!DPTesting && ![NSFileManager.defaultManager fileExistsAtPath:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"agent-server-resources/dist/handler"]])
        return @"Dia’s Morning Brief runner isn’t in its bundle";
    return nil;
}

static NSArray<NSArray<NSString *> *> *DPLanguages(void) {
    return @[
        @[ @"English", @"English", @"en" ], @[ @"日本語", @"Japanese", @"ja" ], @[ @"简体中文", @"Chinese (Simplified)", @"zh-Hans" ],
        @[ @"繁體中文", @"Chinese (Traditional)", @"zh-Hant" ], @[ @"한국어", @"Korean", @"ko" ], @[ @"Español", @"Spanish", @"es" ],
        @[ @"Français", @"French", @"fr" ], @[ @"Deutsch", @"German", @"de" ], @[ @"Italiano", @"Italian", @"it" ], @[ @"Português", @"Portuguese", @"pt" ],
        @[ @"Nederlands", @"Dutch", @"nl" ], @[ @"Русский", @"Russian", @"ru" ], @[ @"Türkçe", @"Turkish", @"tr" ], @[ @"Bahasa Indonesia", @"Indonesian", @"id" ],
        @[ @"Tiếng Việt", @"Vietnamese", @"vi" ], @[ @"ไทย", @"Thai", @"th" ], @[ @"हिन्दी", @"Hindi", @"hi" ], @[ @"العربية", @"Arabic", @"ar" ],
    ];
}

static NSString *DPSystemLanguage(void) {
    for (NSString *preferred in NSLocale.preferredLanguages)
        for (NSArray<NSString *> *language in DPLanguages())
            if ([preferred isEqual:language[2]] || [preferred hasPrefix:[language[2] stringByAppendingString:@"-"]]) return language[1];
    return @"English";
}

static void DPInstallBriefLanguage(void) { DPBriefLanguage.defaultChoice = DPSystemLanguage(); }

static NSMenu *DPBriefLanguageChoices(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Language"];
    for (NSArray<NSString *> *language in DPLanguages()) [menu addItemWithTitle:language[0] action:nil keyEquivalent:@""].representedObject = language[1];
    return menu;
}

DP_PATCH(DPBriefLanguage) {
    .key = @"briefLanguage",
    .experimental = YES,
    .order = 117,
    .title = @"Morning Brief Language",
    .detail = @"Choose the language Dia writes your Morning Brief in, whatever language your messages and documents are in. "
              @"Dia is rebuilt with that language added to its Morning Brief prompt, then relaunches. The next brief uses it.",
    .symbol = @"character.bubble.fill character.bubble",
    .tint = @"systemPurpleColor",
    .section = @"AI",
    .disabledBy = @"turnOffAI",
    .choice = @"briefLanguageChoice",
    .choices = DPBriefLanguageChoices,
    .install = DPInstallBriefLanguage,
    .apply = DPApplyBriefLanguage,
    .verify = DPVerifyBriefLanguage,
    .ready = DPVerifyBriefLanguage,
};
