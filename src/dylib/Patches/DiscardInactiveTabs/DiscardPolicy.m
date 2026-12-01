#import "DiscardInactiveTabs.h"

static const NSTimeInterval DPDiscardCeiling = 24 * 3600;

NSTimeInterval DPDiscardCeilingFor(NSTimeInterval limit) { return MAX(DPDiscardCeiling, 2 * limit); }

NSString *DPDiscardKeepReason(DPTabFacts tab, NSTimeInterval limit) {
    if (tab.hiddenFor < limit) return @"hidden for less than the limit";
    if (!tab.tabPage) return @"not a tab's page";
    if (!tab.hasURL) return @"no address";
    if (tab.keptSite) return @"on Dia's keep-alive list";
    if (tab.visible) return @"on screen";
    if (tab.focused) return @"focused";
    if (tab.fullscreen) return @"full screen";
    if (tab.dirtyTextField) return @"has unsent text in a field";
    if (tab.hiddenFor >= DPDiscardCeilingFor(limit)) return nil;
    if (tab.loading) return @"still loading";
    if (tab.formEdits) return @"you typed on the page since it loaded";
    return nil;
}
