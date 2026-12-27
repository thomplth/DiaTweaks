#import "Patches/SiteSearch/Catalog.m"
#import "Patches/SiteSearch/Match.m"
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
    check("your own site may take a catalog shortcut", !DPSiteProblem(DPNewSite(@"Other", @"yt", @"https://other.com/?q=%s")));
    DPStartOver();
}

static void checkSaved(void) {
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

static void checkCatalog(void) {
    NSCountedSet<NSString *> *identifiers = [NSCountedSet new], *shortcuts = [NSCountedSet new];
    for (DPSite *site in DPCatalogSites()) {
        [identifiers addObject:site.identifier];
        [shortcuts addObject:site.shortcut];
        NSString *problem = DPSiteProblem(site);
        if (problem) printf("FAIL: %s: %s\n", site.name.UTF8String, problem.UTF8String), failures++;
        if (![DPSiteMatching(site.shortcut).identifier isEqual:site.identifier]) printf("FAIL: “%s” doesn't find %s\n", site.shortcut.UTF8String, site.name.UTF8String), failures++;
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
        checkMatching();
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
