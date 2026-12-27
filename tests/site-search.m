#import "Patches/CommandBar/BarMotion.m"
#import "Patches/SiteSearch/Bar.m"
#import "Patches/SiteSearch/Catalog.m"
#import "Patches/SiteSearch/Color.m"
#import "Patches/SiteSearch/Match.m"
#import "Patches/SiteSearch/Pill.m"
#import "Patches/SiteSearch/Sites.m"

static int failures;

static void check(const char *what, BOOL ok) {
    if (!ok) printf("FAIL: %s\n", what), failures++;
}

static void checkText(const char *what, NSString *got, NSString *wanted) {
    if (got != wanted && ![got isEqual:wanted]) printf("FAIL: %s: got “%s”, wanted “%s”\n", what, got.UTF8String ?: "nil", wanted.UTF8String ?: "nil"), failures++;
}

static DPSite *DPNewSite(NSString *name, NSString *shortcut, NSString *url) {
    DPSite *site = [DPSite new];
    site.identifier = NSUUID.UUID.UUIDString;
    site.name = name;
    site.shortcut = shortcut;
    site.url = url;
    return site;
}

static void DPStartOver(void) { [DPSettingsDefaults() removeObjectForKey:DPSitesKey]; }

static void checkMatching(void) {
    checkText("one letter finds the most popular site that starts with it", DPSiteMatching(@"y").name, @"YouTube");
    checkText("a shortcut finds its site", DPSiteMatching(@"gh").name, @"GitHub");
    checkText("a shortcut wins over a more popular site's name", DPSiteMatching(@"x").name, @"X");
    checkText("part of a name finds the site", DPSiteMatching(@"gith").name, @"GitHub");
    checkText("a later word of a name finds the site", DPSiteMatching(@"overflow").name, @"Stack Overflow");
    checkText("an address finds the site", DPSiteMatching(@"https://www.youtube.com/").name, @"YouTube");
    checkText("part of an address finds the site", DPSiteMatching(@"youtube.c").name, @"YouTube");
    checkText("capitals don't matter", DPSiteMatching(@"YOUT").name, @"YouTube");
    checkText("full-width letters from a Japanese keyboard work", DPSiteMatching(@"ｙｏｕｔ").name, @"YouTube");
    checkText("a subdomain isn't a site's name", DPSiteMatching(@"s").name, @"Google Scholar");
    check("nothing typed finds nothing", !DPSiteMatching(@""));
    check("a space finds nothing", !DPSiteMatching(@" "));
    check("words after a site are an ordinary search", !DPSiteMatching(@"youtube cats"));
    check("a page on a site isn't the site", !DPSiteMatching(@"youtube.com/feed"));
    check("an unknown word finds nothing", !DPSiteMatching(@"qqqq"));
}

static void checkOwnSites(void) {
    DPSite *yarn = DPNewSite(@"Yarn", @"yn", @"https://yarnpkg.com/search?q=%s");
    DPSaveSite(yarn);
    checkText("your own site wins a letter it shares with the catalog", DPSiteMatching(@"y").name, @"Yarn");
    checkText("a catalog shortcut typed in full still wins over the start of your own", DPSiteMatching(@"yt").name, @"YouTube");
    checkText("your own site is listed first", DPAllSites().firstObject.name, @"Yarn");
    DPTurnSite(yarn, NO);
    checkText("a site that's off isn't found", DPSiteMatching(@"y").name, @"YouTube");
    DPTurnSite(yarn, YES);
    yarn.name = @"Yarn Packages";
    DPSaveSite(yarn);
    checkText("editing your own site changes it in place", DPSiteMatching(@"yn").name, @"Yarn Packages");
    check("editing your own site doesn't add another", DPAllSites().count == DPCatalogSites().count + 1);
    DPForgetSite(yarn);
    check("deleting your own site removes it", DPAllSites().count == DPCatalogSites().count);
    DPStartOver();
}

static void checkCatalogEdits(void) {
    DPSite *youtube = DPSiteMatching(@"yt");
    youtube.shortcut = @"v";
    DPSaveSite(youtube);
    checkText("a catalog site answers to its new shortcut", DPSiteMatching(@"v").name, @"YouTube");
    check("a changed catalog site says so", DPSiteIsChanged(DPSiteMatching(@"v")));
    check("a changed catalog site keeps its heading", DPSiteMatching(@"v").group != nil);
    check("a changed catalog site isn't listed twice", DPAllSites().count == DPCatalogSites().count);
    DPForgetSite(youtube);
    checkText("resetting a catalog site brings its shortcut back", DPSiteMatching(@"yt").shortcut, @"yt");
    check("a reset catalog site isn't changed", !DPSiteIsChanged(DPSiteMatching(@"yt")));
    DPTurnSite(DPSiteMatching(@"yt"), NO);
    check("a catalog site can be turned off", ![DPSiteMatching(@"yt").name isEqual:@"YouTube"]);
    DPStartOver();
}

static void checkSeveralShortcuts(void) {
    DPSite *github = [DPSiteMatching(@"gh") copy];
    github.shortcut = @"g, gh";
    DPSaveSite(github);
    checkText("the first of several shortcuts works", DPSiteMatching(@"g").name, @"GitHub");
    checkText("the second of several shortcuts works", DPSiteMatching(@"gh").name, @"GitHub");
    check("several shortcuts are allowed", !DPSiteProblem(github));
    github.shortcut = @"ｇ，ｇｈ、hub";
    DPSaveSite(github);
    checkText("a full-width comma separates shortcuts", DPSiteMatching(@"g").name, @"GitHub");
    checkText("a Japanese comma separates shortcuts", DPSiteMatching(@"hub").name, @"GitHub");
    github.shortcut = @"g, gh";
    DPSaveSite(github);
    check("one shared shortcut out of several is a clash", DPSiteProblem(DPNewSite(@"Other", @"o,GH", @"https://other.com/?q=%s")) != nil);
    DPStartOver();
}

static void checkAddresses(void) {
    DPSite *site = DPNewSite(@"Example", @"ex", @"https://example.com/find?q=%s&lang=en");
    checkText("the query replaces %s", DPSiteSearchURL(site, @"cats").absoluteString, @"https://example.com/find?q=cats&lang=en");
    checkText("spaces and symbols can't break the address", DPSiteSearchURL(site, @"a b&c=d#e/f+g%").absoluteString,
              @"https://example.com/find?q=a%20b%26c%3Dd%23e%2Ff%2Bg%25&lang=en");
    checkText("Japanese is encoded", DPSiteSearchURL(site, @"猫").absoluteString, @"https://example.com/find?q=%E7%8C%AB&lang=en");
    checkText("an empty query opens the front page", DPSiteSearchURL(site, @"  ").absoluteString, @"https://example.com");
    site.url = @"https://example.com/search/{searchTerms}/";
    checkText("Chrome's placeholder works too", DPSiteSearchURL(site, @"cats").absoluteString, @"https://example.com/search/cats/");
    site.url = @"http://localhost:8080/?q=%s";
    checkText("the front page keeps its port", DPSiteSearchURL(site, @"").absoluteString, @"http://localhost:8080");
}

static void checkProblems(void) {
    DPSite *site = DPNewSite(@"Example", @"ex", @"https://example.com/find?q=%s");
    check("a complete site has no problem", !DPSiteProblem(site));
    site.url = @"https://example.com/find?q=";
    check("an address without %s is refused", DPSiteProblem(site) != nil);
    site.url = @"javascript:alert('%s')";
    check("a script is refused", DPSiteProblem(site) != nil);
    site.url = @"https://%s.example.com/";
    check("a query in the host is refused", DPSiteProblem(site) != nil);
    site.url = @"https://example.com/find?q=%s";
    site.name = @" ";
    check("a blank name is refused", DPSiteProblem(site) != nil);
    site.name = @"Example";
    site.shortcut = @"e x";
    check("a shortcut with a space is refused", DPSiteProblem(site) != nil);
    site.shortcut = @"";
    check("a shortcut is optional", !DPSiteProblem(site));
    site.shortcut = @"ex";
    DPSaveSite(site);
    check("saving a site again isn't a clash with itself", !DPSiteProblem(site));
    check("two of your own sites can't share a shortcut", DPSiteProblem(DPNewSite(@"Other", @"EX", @"https://other.com/?q=%s")) != nil);
    DPSaveSite(DPNewSite(@"Bare", nil, @"https://bare.com/?q=%s"));
    check("a site without a shortcut clashes with nothing", !DPSiteProblem(DPNewSite(@"Other", @"ot", @"https://other.com/?q=%s")));
    check("a shortcut saved in full-width letters is the same shortcut", DPSiteProblem(DPNewSite(@"Other", @"ＥＸ", @"https://other.com/?q=%s")) != nil);
    check("your own site may take a catalog shortcut", !DPSiteProblem(DPNewSite(@"Other", @"yt", @"https://other.com/?q=%s")));
    DPStartOver();
}

static void checkSaved(void) {
    DPSaveSite(DPNewSite(@"Wide", @"ｚｑ", @"https://wide.com/?q=%s"));
    checkText("a shortcut saved in full-width letters works", DPSiteMatching(@"zq").name, @"Wide");
    DPStartOver();
    check("a settings file with an address that drops the search is refused", DPSavedSitesProblem(@"{\"sites\":[{\"id\":\"a\",\"name\":\"A\",\"url\":\"https://a.com/\"}]}") != nil);
    for (NSString *broken in @[ @"nonsense", @"[]", @"{\"sites\":3}", @"{\"sites\":[4]}", @"{\"sites\":[{\"id\":\"a\"}]}", @"{\"off\":[1]}" ]) {
        check("a settings file with broken sites is refused", DPSavedSitesProblem(broken) != nil);
        [DPSettingsDefaults() setObject:broken forKey:DPSitesKey];
        check("broken saved sites leave the catalog working", [DPSiteMatching(@"yt").name isEqual:@"YouTube"]);
    }
    [DPSettingsDefaults() setObject:@[ @1 ] forKey:DPSitesKey];
    check("saved sites of the wrong type leave the catalog working", [DPSiteMatching(@"yt").name isEqual:@"YouTube"]);
    DPStartOver();
    DPSite *site = DPNewSite(@"Example", @"ex", @"https://example.com/find?q=%s");
    site.hex = @"#12AB9F";
    DPSaveSite(site);
    check("what's saved can be imported again", !DPSavedSitesProblem([DPSettingsDefaults() stringForKey:DPSitesKey]));
    checkText("a color survives saving", DPHexOfColor(DPSiteMatching(@"ex").color), @"#12AB9F");
    DPStartOver();
}

static void checkSuggestions(void) {
    NSURL *url = [NSURL URLWithString:@"https://www.youtube.com/results?search_query=lofi%20beats"];
    check("the address itself is what Return opens", DPSuggestionOpens(@[ @"youtube.com/results?search_query=lofi beats" ], url));
    check("a visited page shows its address after its title", DPSuggestionOpens(@[ @"lofi beats - YouTube", @"— youtube.com/results?search_query=lofi%20beats" ], url));
    check("the site's front page isn't the search", !DPSuggestionOpens(@[ @"YouTube", @"— youtube.com" ], url));
    check("an earlier search on the site isn't this one", !DPSuggestionOpens(@[ @"youtube.com/results?search_query=lofi" ], url));
    check("a longer search on the site isn't this one", !DPSuggestionOpens(@[ @"youtube.com/results?search_query=lofi beats live" ], url));
    check("no suggestion is no match", !DPSuggestionOpens(@[], url));
    check("Japanese may show decoded", DPSuggestionOpens(@[ @"example.com/?q=猫" ], [NSURL URLWithString:@"https://example.com/?q=%E7%8C%AB"]));
    check("a percent sign in the search may show encoded", DPSuggestionOpens(@[ @"example.com/?q=50%25" ], [NSURL URLWithString:@"https://example.com/?q=50%25"]));
    NSURL *question = [NSURL URLWithString:@"https://chatgpt.com/?q=please%20compare%20these%20two%20plans%20%26%20say%20which%20is%20cheaper%2C%20please%20compare%20them%20again"];
    check("a long address matches the part Dia shows", DPSuggestionOpens(@[ @"https://chatgpt.com/?q=please compare these two plans %26 say which is cheaper%2C please compare the" ], question));
    check("a long address matches when Dia cuts through an escaped character",
          DPSuggestionOpens(@[ @"https://chatgpt.com/?q=please%20compare%20these%20two%20plans%20%26%20say%20which%20is%20cheaper%2C%" ], question));
    NSString *cats = [@"" stringByPaddingToLength:300 withString:@"cat 🐈 " startingAtIndex:0], *shown = [@"https://chatgpt.com/?q=" stringByAppendingString:cats];
    shown = [shown substringToIndex:[shown rangeOfComposedCharacterSequenceAtIndex:114].location];
    check("emoji don't hide that an address was cut", DPSuggestionOpens(@[ shown ], DPSiteSearchURL(DPSiteMatching(@"gpt"), cats)));
    check("an earlier chat that starts the same isn't this question", !DPSuggestionOpens(@[ @"ChatGPT", @"— chatgpt.com/?q=please%20compare%20these%20two%20plans%20&%20say%20which%20is%20cheaper,%20please%20" ], question));
    check("a short address that starts the same isn't a cut one", !DPSuggestionOpens(@[ @"https://chatgpt.com/?q=please compare these" ], question));
    check("the front page matches with or without a slash", DPSuggestionOpens(@[ @"YouTube", @"— youtube.com/" ], [NSURL URLWithString:@"https://www.youtube.com"]));
}

static void checkColors(void) {
    for (DPSite *site in DPCatalogSites()) {
        if (!site.hex) continue;
        NSColor *fill = DPFillOf(site.color);
        if (DPContrast(fill, DPInkOn(fill)) < 4.5) printf("FAIL: %s's label is hard to read on its color\n", site.name.UTF8String), failures++;
    }
    checkText("a dark enough color is left alone", DPHexOfColor(DPFillOf(DPSiteMatching(@"li").color)), @"#0A66C2");
    NSColor *red = [DPFillOf(DPSiteMatching(@"yt").color) colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    check("a deepened color keeps its hue", red.greenComponent == 0 && red.blueComponent == 0);
    checkText("YouTube keeps white on a slightly deeper red", DPHexOfColor(DPInkOn(DPFillOf(DPSiteMatching(@"yt").color))), @"#FFFFFF");
}

static void checkMonochrome(void) {
    for (NSAppearanceName name in @[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ])
        [[NSAppearance appearanceNamed:name] performAsCurrentDrawingAppearance:^{
            DPSiteBar *bar = [[DPSiteBar alloc] initWithSite:DPSiteMatching(@"gh")];
            [bar updateLayer];
            NSColor *fill = DPFillOf(bar.site.color);
            check("Dia's bar can't show through a black or white brand", CGColorGetAlpha(bar.layer.backgroundColor) == 1);
            check("a black or white brand's fill is solid", fill.alphaComponent == 1);
            check("a black or white brand's label is readable", DPContrast(fill, DPInkOn(fill)) >= 4.5);
        }];
}

static DPSiteBar *DPBarOfSite(DPSite *site, NSSize size) {
    DPSiteBar *bar = [[DPSiteBar alloc] initWithSite:site];
    bar.rowMiddle = 30.5;
    bar.frame = (NSRect){NSZeroPoint, size};
    [bar layoutSubtreeIfNeeded];
    return bar;
}

static DPSiteBar *DPBarSized(CGFloat height) { return DPBarOfSite(DPSiteMatching(@"yt"), NSMakeSize(652, height)); }

static NSRect DPSearchButtonFrame(DPSiteBar *bar) {
    for (NSView *view in bar.subviews) if ([view isKindOfClass:DPSitePill.class] && ((DPSitePill *)view).action) return view.frame;
    return NSZeroRect;
}

static DPSiteBar *DPEnteredBar(NSString *shortcut, NSAppearanceName appearance) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(-3000, -3000, 700, 200) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.appearance = [NSAppearance appearanceNamed:appearance];
    NSView *panel = [[NSView alloc] initWithFrame:NSMakeRect(20, 60, 652, 61)], *card = [[NSView alloc] initWithFrame:panel.bounds];
    window.contentView.wantsLayer = panel.wantsLayer = card.wantsLayer = YES;
    [window.contentView addSubview:panel];
    [panel addSubview:card];
    [window orderBack:nil];
    [window displayIfNeeded];
    DPSiteBar *bar = [[DPSiteBar alloc] initWithSite:DPSiteMatching(shortcut)];
    bar.rowMiddle = 30.5;
    bar.frame = card.bounds;
    [card addSubview:bar];
    [bar enter];
    return bar;
}

static CALayer *DPGlowIn(NSWindow *window) {
    for (CALayer *layer in window.contentView.layer.sublayers) if (layer.shadowOpacity == 1 && !layer.delegate) return layer;
    return nil;
}

static CGFloat DPBrightness(CGColorRef color) { return [[NSColor colorWithCGColor:color] colorUsingColorSpace:NSColorSpace.genericGrayColorSpace].whiteComponent; }

static void checkEntering(void) {
    DPSiteBar *dark = DPEnteredBar(@"gh", NSAppearanceNameDarkAqua);
    CABasicAnimation *flash = (CABasicAnimation *)[dark.layer animationForKey:@"dp.flash.backgroundColor"];
    check("a dark bar doesn't flash white", flash && DPBrightness((__bridge CGColorRef)flash.fromValue) < 0.5);
    check("a white brand glows white on a dark bar", DPBrightness(DPGlowIn(dark.window).shadowColor) > 0.5);
    DPSiteBar *light = DPEnteredBar(@"yt", NSAppearanceNameAqua);
    NSWindow *window = light.window;
    check("a site glows as its bar opens", DPGlowIn(window) != nil);
    [light removeFromSuperview];
    check("the glow goes with the bar", !DPGlowIn(window));
    DPSiteBar *left = DPEnteredBar(@"yt", NSAppearanceNameAqua);
    window = left.window;
    [left leaveBehind];
    check("a bar that was left can't be used while it fades", !left.superview && !DPGlowIn(window));
}

static BOOL DPHasNegativeWidth(NSView *view) {
    if (view.frame.size.width < 0) return YES;
    for (NSView *sub in view.subviews) if (DPHasNegativeWidth(sub)) return YES;
    return NO;
}

static void checkNarrowLayout(void) {
    DPSite *wordy = DPNewSite(@"A Site With Quite a Long Name", @"long", @"https://example.com/?q=%s");
    check("a long name leaves the field room to type", NSWidth(DPBarOfSite(wordy, NSMakeSize(420, 61)).field.frame) >= 120);
    for (CGFloat width = 120; width <= 480; width += 10)
        if (DPHasNegativeWidth(DPBarOfSite(wordy, NSMakeSize(width, 61)))) printf("FAIL: something is narrower than nothing in a %.0f pt bar\n", width), failures++;
}

static void checkLayout(void) {
    DPSiteBar *compact = DPBarSized(61), *regular = DPBarSized(112);
    check("Search takes Go's place in the compact bar", NSEqualRects(DPSearchButtonFrame(compact), NSMakeRect(538, 14.5, 100, 32)));
    check("Search takes Go's place at the bottom of the regular bar", NSEqualRects(DPSearchButtonFrame(regular), NSMakeRect(538, 66, 100, 32)));
    check("the field stays on the top row of the regular bar", NSMidY(regular.field.frame) == NSMidY(compact.field.frame));
    check("the field reaches the edge of the regular bar", NSMaxX(regular.field.frame) == 638);
}

static NSArray<NSString *> *DPNamesInGroup(NSString *group) {
    NSMutableArray<NSString *> *names = [NSMutableArray new];
    for (DPSite *site in DPCatalogSites()) if ([site.group isEqual:group]) [names addObject:site.name];
    return names;
}

static void checkAssistants(void) {
    NSArray<NSString *> *assistants = DPNamesInGroup(@"AI");
    for (NSString *name in @[ @"ChatGPT", @"Claude", @"Perplexity", @"Google AI Mode", @"Grok", @"Mistral", @"T3 Chat", @"Duck.ai" ])
        if (![assistants containsObject:name]) printf("FAIL: %s isn't listed under AI\n", name.UTF8String), failures++;
    checkText("typing duck still finds DuckDuckGo", DPSiteMatching(@"duck").name, @"DuckDuckGo");
    checkText("an assistant is asked", DPSiteMatching(@"gpt").verb, @"Ask");
    checkText("a site is searched", DPSiteMatching(@"yt").verb, @"Search");
    DPSite *claude = DPSiteMatching(@"claude");
    claude.shortcut = @"c";
    DPSaveSite(claude);
    checkText("an assistant with a changed shortcut is still asked", DPSiteMatching(@"c").verb, @"Ask");
    DPStartOver();
    DPSiteBar *bar = DPBarOfSite(DPSiteMatching(@"gpt"), NSMakeSize(652, 61));
    checkText("an assistant's field asks for a question", bar.field.placeholderString, @"Ask…");
    checkText("VoiceOver says who is asked", bar.field.accessibilityLabel, @"Ask ChatGPT");
}

static void checkCatalog(void) {
    NSCountedSet<NSString *> *identifiers = [NSCountedSet new], *shortcuts = [NSCountedSet new];
    for (DPSite *site in DPCatalogSites()) {
        [identifiers addObject:site.identifier];
        NSString *problem = DPSiteProblem(site);
        if (problem) printf("FAIL: %s: %s\n", site.name.UTF8String, problem.UTF8String), failures++;
        for (NSString *shortcut in site.shortcuts) {
            [shortcuts addObject:shortcut];
            if (![DPSiteMatching(shortcut).identifier isEqual:site.identifier]) printf("FAIL: “%s” doesn't find %s\n", shortcut.UTF8String, site.name.UTF8String), failures++;
        }
        if (![DPSiteMatching(site.name.lowercaseString).name isEqual:site.name] && ![site.name containsString:@" "])
            printf("FAIL: %s's name doesn't find it\n", site.name.UTF8String), failures++;
    }
    for (NSString *identifier in identifiers) check("every catalog site has its own identifier", [identifiers countForObject:identifier] == 1);
    for (NSString *shortcut in shortcuts) check("every catalog site has its own shortcut", [shortcuts countForObject:shortcut] == 1);
    check("the catalog covers the usual services", DPCatalogSites().count >= 50);
}

int main(void) {
    @autoreleasepool {
        setenv("DIATWEAKS_DOMAIN", [NSString stringWithFormat:@"com.diapatches.site-search.%d", getpid()].UTF8String, 1);
        checkCatalog();
        checkSuggestions();
        checkColors();
        checkMonochrome();
        [NSApplication sharedApplication];
        checkEntering();
        checkLayout();
        checkNarrowLayout();
        checkMatching();
        checkAssistants();
        checkOwnSites();
        checkCatalogEdits();
        checkSeveralShortcuts();
        checkAddresses();
        checkProblems();
        checkSaved();
        puts(failures ? "site search: failed" : "site search: ok");
        return failures != 0;
    }
}
