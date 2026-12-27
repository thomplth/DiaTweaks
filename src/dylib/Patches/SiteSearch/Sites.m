#import "SiteSearch.h"

static NSString *const DPSitesKey = @"siteSearchSites";

@implementation DPSite

- (id)copyWithZone:(NSZone *)zone {
    DPSite *copy = [DPSite new];
    copy.identifier = self.identifier;
    copy.name = self.name;
    copy.shortcut = self.shortcut;
    copy.url = self.url;
    copy.hex = self.hex;
    copy.group = self.group;
    return copy;
}

- (NSString *)host {
    NSString *host = DPSiteSearchURL(self, @"x").host.lowercaseString ?: @"";
    return [host hasPrefix:@"www."] ? [host substringFromIndex:4] : host;
}

- (NSArray<NSString *> *)shortcuts {
    NSMutableArray<NSString *> *shortcuts = [NSMutableArray new];
    for (NSString *part in [self.shortcut componentsSeparatedByString:@","]) {
        NSString *shortcut = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
        if (shortcut.length) [shortcuts addObject:shortcut];
    }
    return shortcuts;
}

- (NSColor *)color {
    unsigned rgb = 0;
    NSScanner *scanner = [NSScanner scannerWithString:[self.hex stringByReplacingOccurrencesOfString:@"#" withString:@""] ?: @""];
    if (![scanner scanHexInt:&rgb]) return NSColor.labelColor;
    return [NSColor colorWithSRGBRed:(rgb >> 16 & 0xFF) / 255.0 green:(rgb >> 8 & 0xFF) / 255.0 blue:(rgb & 0xFF) / 255.0 alpha:1];
}

@end

NSString *DPHexOfColor(NSColor *color) {
    NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return [NSString stringWithFormat:@"#%02lX%02lX%02lX", lround(rgb.redComponent * 255), lround(rgb.greenComponent * 255), lround(rgb.blueComponent * 255)];
}

NSColor *DPInkOn(NSColor *color) {
    NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    CGFloat light = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent;
    return light > 0.65 ? [NSColor colorWithWhite:0.1 alpha:1] : NSColor.whiteColor;
}

#pragma mark Saved

static BOOL DPIsText(id value) { return [value isKindOfClass:NSString.class]; }

static BOOL DPIsSavedSite(id entry) {
    if (![entry isKindOfClass:NSDictionary.class]) return NO;
    for (NSString *key in @[ @"id", @"name", @"url" ]) if (!DPIsText(entry[key])) return NO;
    for (NSString *key in @[ @"shortcut", @"color" ]) if (entry[key] && !DPIsText(entry[key])) return NO;
    return YES;
}

static NSDictionary *DPParseSites(NSString *json) {
    NSData *data = DPIsText(json) ? [json dataUsingEncoding:NSUTF8StringEncoding] : nil;
    NSDictionary *root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![root isKindOfClass:NSDictionary.class]) return nil;
    for (NSString *key in @[ @"sites", @"off" ]) if (root[key] && ![root[key] isKindOfClass:NSArray.class]) return nil;
    for (id entry in root[@"sites"]) if (!DPIsSavedSite(entry)) return nil;
    for (id identifier in root[@"off"]) if (!DPIsText(identifier)) return nil;
    return root;
}

static DPSite *DPSiteFromSaved(NSDictionary *entry) {
    DPSite *site = [DPSite new];
    site.identifier = entry[@"id"];
    site.name = entry[@"name"];
    site.shortcut = entry[@"shortcut"];
    site.url = entry[@"url"];
    site.hex = entry[@"color"];
    return site;
}

static NSDictionary *DPSavedFromSite(DPSite *site) {
    NSMutableDictionary *entry = [@{ @"id" : site.identifier, @"name" : site.name, @"url" : site.url } mutableCopy];
    if (site.shortcut.length) entry[@"shortcut"] = site.shortcut;
    if (site.hex) entry[@"color"] = site.hex;
    return entry;
}

static NSString *DPSavedText(void) { return [DPSettingsDefaults() stringForKey:DPSitesKey] ?: @""; }

static NSDictionary *DPSaved(void) {
    static NSString *read;
    static NSDictionary *saved;
    NSString *text = DPSavedText();
    if (![text isEqual:read]) {
        read = text;
        saved = DPParseSites(text) ?: @{};
    }
    return saved;
}

static NSArray<NSDictionary *> *DPSavedSites(void) { return DPSaved()[@"sites"] ?: @[]; }

static void DPWriteSites(NSArray *sites, NSArray *off) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{ @"sites" : sites, @"off" : off } options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes error:nil];
    [DPSettingsDefaults() setObject:[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] forKey:DPSitesKey];
}

static NSUInteger DPIndexOfSaved(NSArray<NSDictionary *> *sites, NSString *identifier) {
    return [sites indexOfObjectPassingTest:^BOOL(NSDictionary *entry, NSUInteger i, BOOL *stop) { return [entry[@"id"] isEqual:identifier]; }];
}

NSString *DPSavedSitesProblem(NSString *json) { return DPParseSites(json) ? nil : @"isn’t a list of sites"; }

#pragma mark Sites

static NSArray<DPSite *> *DPReadSites(void) {
    NSMutableDictionary<NSString *, DPSite *> *saved = [NSMutableDictionary new];
    NSMutableArray<DPSite *> *own = [NSMutableArray new], *catalog = [NSMutableArray new];
    for (NSDictionary *entry in DPSavedSites()) saved[entry[@"id"]] = DPSiteFromSaved(entry);
    for (DPSite *site in DPCatalogSites()) {
        DPSite *changed = saved[site.identifier];
        changed.group = site.group;
        [catalog addObject:changed ?: site];
    }
    for (NSDictionary *entry in DPSavedSites()) {
        DPSite *site = saved[entry[@"id"]];
        if (!site.group) [own addObject:site];
    }
    return [own arrayByAddingObjectsFromArray:catalog];
}

NSArray<DPSite *> *DPAllSites(void) {
    static NSString *read;
    static NSArray<DPSite *> *sites;
    NSString *saved = DPSavedText();
    if (!sites || ![saved isEqual:read]) {
        read = saved;
        sites = DPReadSites();
    }
    return sites;
}

BOOL DPSiteIsOff(DPSite *site) { return [DPSaved()[@"off"] containsObject:site.identifier]; }

BOOL DPSiteIsChanged(DPSite *site) { return site.group && DPIndexOfSaved(DPSavedSites(), site.identifier) != NSNotFound; }

void DPTurnSite(DPSite *site, BOOL on) {
    NSMutableArray *off = [DPSaved()[@"off"] ?: @[] mutableCopy];
    [off removeObject:site.identifier];
    if (!on) [off addObject:site.identifier];
    DPWriteSites(DPSavedSites(), off);
}

void DPSaveSite(DPSite *site) {
    NSMutableArray<NSDictionary *> *sites = [DPSavedSites() mutableCopy];
    NSUInteger index = DPIndexOfSaved(sites, site.identifier);
    if (index == NSNotFound) [sites addObject:DPSavedFromSite(site)];
    else sites[index] = DPSavedFromSite(site);
    DPWriteSites(sites, DPSaved()[@"off"] ?: @[]);
}

void DPForgetSite(DPSite *site) {
    NSMutableArray<NSDictionary *> *sites = [DPSavedSites() mutableCopy];
    NSUInteger index = DPIndexOfSaved(sites, site.identifier);
    if (index != NSNotFound) [sites removeObjectAtIndex:index];
    NSMutableArray *off = [DPSaved()[@"off"] ?: @[] mutableCopy];
    [off removeObject:site.identifier];
    DPWriteSites(sites, off);
}

#pragma mark Checking

static BOOL DPHasSpace(NSString *text) { return [text rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound; }

static NSString *DPAddressProblem(DPSite *site) {
    if (![site.url containsString:@"%s"] && ![site.url containsString:@"{searchTerms}"])
        return @"Put %s in the address where your search goes, like https://example.com/search?q=%s.";
    static NSString *const probe = @"dpquery";
    NSURL *url = DPHasSpace(site.url) ? nil : DPSiteSearchURL(site, probe);
    if (![@[ @"http", @"https" ] containsObject:url.scheme.lowercaseString ?: @""] || !url.host.length || [url.host containsString:probe])
        return @"The address must start with https:// and a site, like https://example.com/search?q=%s.";
    return nil;
}

NSString *DPSiteProblem(DPSite *site) {
    if (![site.name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) return @"Give the site a name.";
    for (NSString *shortcut in site.shortcuts) {
        if (DPHasSpace(shortcut)) return @"A shortcut can’t have spaces. Put a comma between two shortcuts.";
        for (NSDictionary *entry in DPSavedSites())
            if (![entry[@"id"] isEqual:site.identifier] && [DPSiteFromSaved(entry).shortcuts containsObject:shortcut])
                return [NSString stringWithFormat:@"%@ already uses the shortcut “%@”.", entry[@"name"], shortcut];
    }
    return DPAddressProblem(site);
}
