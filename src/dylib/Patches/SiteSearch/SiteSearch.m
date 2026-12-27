#import "SiteSearch.h"

static void DPApplySiteSearch(DPPatch *patch) { DPApplySiteField(); }

static NSString *DPVerifySiteSearch(DPPatch *patch) {
    Class container = objc_getClass(DPDiaCommandBarText);
    return [container instancesRespondToSelector:@selector(textView:doCommandBySelector:)] ? nil : @"the command bar’s field doesn’t hand its keys over";
}

DP_PATCH(DPSiteSearch) {
    .key = @"siteSearch",
    .order = 93,
    .title = @"Search Sites with Tab",
    .detail = @"Type part of a site’s name or its shortcut in the command bar, like y for YouTube, and press Tab to search that site. Return opens its results, and Delete goes back.",
    .symbol = @"magnifyingglass.circle.fill",
    .tint = @"systemOrangeColor",
    .section = @"Command Bar",
    .page = @"https://github.com/thomplth/DiaTweaks/blob/main/docs/tweaks/Search-sites-with-Tab.md",
    .classes = DPClasses(DPDiaCommandBar, DPDiaCommandBarInput, DPDiaCommandBarText, DPDiaCommandBarSuggestions),
    .settings = DPSettingList({DPSettingString, @"siteSearchSites", .problem = DPSavedSitesProblem}),
    .rows = DPSiteSearchRows,
    .install = DPInstallSiteField,
    .apply = DPApplySiteSearch,
    .verify = DPVerifySiteSearch,
};
