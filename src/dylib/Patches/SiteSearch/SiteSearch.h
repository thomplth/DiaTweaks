#import "StdPatch/StdPatch.h"

extern DPPatch DPSiteSearch;

@interface DPSite : NSObject <NSCopying>
@property (copy) NSString *identifier, *name, *url;
@property (copy) NSString *shortcut;  // One or several, as in "g, gh".
@property (readonly) NSArray<NSString *> *shortcuts;
@property (copy) NSString *hex;    // "#FF0000"; nil for a black and white brand, which follows light and dark mode.
@property (copy) NSString *group;  // The heading of a catalog site in Settings; nil for one the user added.
@property (readonly) NSString *host;
@property (readonly) NSColor *color;
@end

NSString *DPHexOfColor(NSColor *color);
NSColor *DPInkOn(NSColor *color);

NSArray<DPSite *> *DPCatalogSites(void);

NSArray<DPSite *> *DPAllSites(void);  // The user's own first, then the catalog with the user's changes in place.
BOOL DPSiteIsOff(DPSite *site);
BOOL DPSiteIsChanged(DPSite *site);  // A catalog site the user has edited.
void DPTurnSite(DPSite *site, BOOL on);
void DPSaveSite(DPSite *site);
void DPForgetSite(DPSite *site);  // Deletes the user's own site, or puts a catalog one back as it was.
NSString *DPSiteProblem(DPSite *site);
NSString *DPSavedSitesProblem(NSString *json);

DPSite *DPSiteMatching(NSString *typed);
NSURL *DPSiteSearchURL(DPSite *site, NSString *query);  // The site's front page for an empty query.

@interface DPSitePill : NSView
@property (nonatomic, strong) NSColor *color;
@property (nonatomic) BOOL soft;  // A pale wash of the color instead of the color itself.
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSImage *icon, *glyph;
@property (nonatomic, copy) void (^action)(void);
@property (nonatomic, readonly) NSSize fittedSize;
@end

// Covers the whole command bar in the site's color with a field of its own. Dia's field stays empty underneath, so Dia
// neither suggests pages nor completes the words typed here.
@interface DPSiteBar : NSView
- (instancetype)initWithSite:(DPSite *)site;
@property (nonatomic, readonly) DPSite *site;
@property (nonatomic, readonly) NSTextField *field;
@property (nonatomic) CGFloat rowMiddle;
@property (nonatomic, strong) NSImage *icon;
@property (nonatomic, copy) void (^submit)(NSString *query);
@property (nonatomic, copy) void (^leave)(void);
@property (nonatomic, copy) void (^cancel)(void);
@end

void DPInstallSiteField(void);
void DPApplySiteField(void);
void DPLoadSiteIcon(DPSite *site, NSWindow *window, void (^use)(NSImage *icon));

NSArray<NSView *> *DPSiteSearchRows(void);
