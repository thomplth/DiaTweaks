#import "StdPatch/StdPatch.h"

extern DPPatch DPSiteSearch;

@interface DPSite : NSObject <NSCopying>
@property (copy) NSString *identifier, *name, *url;
@property (copy) NSString *shortcut;  // One or several, as in "g, gh".
@property (readonly) NSArray<NSString *> *shortcuts;
@property (copy) NSString *hex;    // "#FF0000"; nil for a black and white brand, which follows light and dark mode.
@property (copy) NSString *group;  // The heading of a catalog site in Settings; nil for one the user added.
@property (readonly) NSString *host;
@property (readonly) NSString *verb;  // "Ask" for an AI assistant, "Search" for the rest.
@property (readonly) NSColor *color;
@end

NSString *DPHexOfColor(NSColor *color);
CGFloat DPContrast(NSColor *a, NSColor *b);
NSColor *DPSolid(NSColor *color);
NSColor *DPFillOf(NSColor *color);  // The color as the background of a label.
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

NSString *DPFolded(NSString *text);  // Without case, accents or full-width letters.
DPSite *DPSiteMatching(NSString *typed);
NSURL *DPSiteSearchURL(DPSite *site, NSString *query);  // The site's front page for an empty query.
BOOL DPSuggestionOpens(NSArray<NSString *> *texts, NSURL *url);  // Whether a suggestion showing these texts is the address.

// Dia's own bar: its field's icon is centered 30 pt in, its text starts at 48 and its Go button is 100 by 32, 14 from the
// edge: on the field's row in the compact bar, on a row of its own 14 from the bottom in the regular one.
static const CGFloat DPBarIconMiddle = 30, DPBarTextLeft = 48, DPBarRightInset = 14, DPBarGoBottomInset = 14;

@interface DPSitePill : NSView
@property (nonatomic, strong) NSColor *color;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) void (^action)(void);  // Makes it a button, with Return's symbol.
@property (nonatomic, readonly) CGFloat fittedWidth;
@end

@interface DPSiteHint : NSView
@property (nonatomic, copy) NSString *title;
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
@property (nonatomic, copy) void (^submit)(NSString *query);
@property (nonatomic, copy) void (^leave)(void);
@property (nonatomic, copy) void (^cancel)(void);
@property (nonatomic, copy) void (^windowUpdated)(void);
- (void)enter;
- (void)leaveBehind;  // Fades out over Dia's own bar, which already has the keyboard again.
@end

void DPInstallSiteField(void);
void DPApplySiteField(void);

NSArray<NSView *> *DPSiteSearchRows(void);
