#import "SiteSearch.h"

NSString *DPFolded(NSString *text) {
    return [text ?: @"" stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSWidthInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
}

static NSString *DPBareAddress(NSString *typed) {
    NSString *text = DPFolded(typed);
    for (NSString *prefix in @[ @"https://", @"http://", @"www." ])
        if ([text hasPrefix:prefix]) text = [text substringFromIndex:prefix.length];
    return [text hasSuffix:@"/"] ? [text substringToIndex:text.length - 1] : text;
}

static BOOL DPLaterWordStarts(NSString *name, NSString *text) {
    if (text.length < 3) return NO;
    for (NSString *word in [name componentsSeparatedByString:@" "]) if ([word hasPrefix:text]) return YES;
    return NO;
}

// "youtube" for youtube.com, but nothing for s.taobao.com, whose first part names no one.
static NSString *DPDomainName(NSString *host) {
    NSArray<NSString *> *labels = [host componentsSeparatedByString:@"."];
    return labels.count == 2 ? labels[0] : nil;
}

static NSInteger DPMatchRank(DPSite *site, NSString *text) {
    NSArray<NSString *> *shortcuts = site.shortcuts;
    NSString *name = DPFolded(site.name), *host = site.host;
    if ([shortcuts containsObject:text]) return 0;
    if ([name isEqual:text] || [host isEqual:text] || [DPDomainName(host) isEqual:text]) return 1;
    for (NSString *shortcut in shortcuts) if ([shortcut hasPrefix:text]) return 2;
    if ([name hasPrefix:text]) return 3;
    if ([host hasPrefix:text]) return 4;
    return DPLaterWordStarts(name, text) ? 5 : NSNotFound;
}

DPSite *DPSiteMatching(NSString *typed) {
    NSString *text = DPBareAddress(typed);
    if (!text.length || [text rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) return nil;
    DPSite *best = nil;
    NSInteger bestRank = NSNotFound;
    for (DPSite *site in DPAllSites()) {
        NSInteger rank = DPMatchRank(site, text);
        if (rank == NSNotFound || DPSiteIsOff(site)) continue;
        BOOL users = !site.group || DPSiteIsChanged(site);
        rank = rank * 2 + !users;
        if (rank >= bestRank) continue;
        best = site;
        bestRank = rank;
    }
    return best;
}

NSURL *DPSiteSearchURL(DPSite *site, NSString *query) {
    query = [query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableCharacterSet *plain = [NSMutableCharacterSet characterSetWithCharactersInString:@"-._~"];
    [plain addCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"];
    NSString *encoded = [query stringByAddingPercentEncodingWithAllowedCharacters:plain];
    NSString *address = site.url;
    for (NSString *placeholder in @[ @"%s", @"{searchTerms}" ]) address = [address stringByReplacingOccurrencesOfString:placeholder withString:encoded];
    NSURL *url = [NSURL URLWithString:address];
    if (query.length) return url;
    NSString *port = url.port ? [NSString stringWithFormat:@":%@", url.port] : @"";
    return [NSURL URLWithString:[NSString stringWithFormat:@"%@://%@%@", url.scheme, url.host, port]];
}

static NSString *DPPlainAddress(NSString *text) {
    if ([text hasPrefix:@"— "]) text = [text substringFromIndex:2];
    return DPBareAddress(text.stringByRemovingPercentEncoding ?: text);
}

static NSString *DPWithoutBrokenEscape(NSString *text) {
    NSString *whole = text;
    while (whole.length && !whole.stringByRemovingPercentEncoding) whole = [whole substringToIndex:whole.length - 1];
    return whole;
}

// Dia shows only the first 100 characters of a suggestion. A page from the history can share those with this address, so
// only the suggestion for the address as typed counts, which unlike the history's keeps its https://.
static BOOL DPStartsAddress(NSString *text, NSURL *url) {
    static const NSUInteger DPShownLength = 100;
    if (text.length < DPShownLength || ![text hasPrefix:[url.scheme stringByAppendingString:@"://"]]) return NO;
    return [DPPlainAddress(url.absoluteString) hasPrefix:DPPlainAddress(DPWithoutBrokenEscape(text))];
}

BOOL DPSuggestionOpens(NSArray<NSString *> *texts, NSURL *url) {
    NSString *wanted = DPPlainAddress(url.absoluteString);
    for (NSString *text in texts) if ([DPPlainAddress(text) isEqual:wanted] || DPStartsAddress(text, url)) return YES;
    return NO;
}
