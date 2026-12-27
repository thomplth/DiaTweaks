#import "SiteSearch.h"
#import "Settings/Settings.h"

static NSString *const DPYourSites = @"Your Sites";
static char DPRowOwnerKey;

static NSMapTable<NSView *, NSString *> *DPCards;  // Each card on an open Settings page, by the group it lists.

static void DPFillCards(void);

#pragma mark Editing

@interface DPSiteEditor : NSObject
@end

@implementation DPSiteEditor {
    DPSite *_site;
    NSWindow *_window;
    NSTextField *_name, *_shortcut, *_url;
    NSColorWell *_color;
}

- (instancetype)initWithSite:(DPSite *)site window:(NSWindow *)window {
    if (!(self = [super init])) return nil;
    _site = [site copy];
    _window = window;
    _name = [self fieldWithText:site.name placeholder:@"YouTube"];
    _shortcut = [self fieldWithText:site.shortcut placeholder:@"y, yt"];
    _url = [self fieldWithText:site.url placeholder:@"https://www.youtube.com/results?search_query=%s"];
    _color = [NSColorWell new];
    _color.color = site.color;
    [_color.widthAnchor constraintEqualToConstant:44].active = YES;
    return self;
}

- (NSTextField *)fieldWithText:(NSString *)text placeholder:(NSString *)placeholder {
    NSTextField *field = [NSTextField textFieldWithString:text ?: @""];
    field.placeholderString = placeholder;
    field.cell.scrollable = YES;
    [field.widthAnchor constraintEqualToConstant:300].active = YES;
    return field;
}

- (NSView *)form {
    NSMutableArray<NSArray<NSView *> *> *rows = [NSMutableArray new];
    NSArray<NSView *> *controls = @[ _name, _shortcut, _url, _color ];
    [@[ @"Name", @"Shortcut", @"Search address", @"Color" ] enumerateObjectsUsingBlock:^(NSString *title, NSUInteger i, BOOL *stop) {
        controls[i].accessibilityLabel = title;
        [rows addObject:@[ [NSTextField labelWithString:title], controls[i] ]];
    }];
    NSGridView *grid = [NSGridView gridViewWithViews:rows];
    grid.rowSpacing = 8;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
    [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    [grid rowAtIndex:3].rowAlignment = NSGridRowAlignmentNone;
    [grid rowAtIndex:3].yPlacement = NSGridCellPlacementCenter;
    [grid cellForView:_color].xPlacement = NSGridCellPlacementLeading;
    grid.frame = (NSRect){NSZeroPoint, grid.fittingSize};
    return grid;
}

- (void)readForm {
    NSCharacterSet *space = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    _site.name = [_name.stringValue stringByTrimmingCharactersInSet:space];
    _site.shortcut = [_shortcut.stringValue stringByTrimmingCharactersInSet:space];
    _site.url = [_url.stringValue stringByTrimmingCharactersInSet:space];
    if (![_color.color isEqual:_site.color]) _site.hex = DPHexOfColor(_color.color);
}

- (void)presentWithProblem:(NSString *)problem isNew:(BOOL)isNew {
    NSAlert *alert = [NSAlert new];
    alert.messageText = isNew ? @"Add a Site" : [@"Edit " stringByAppendingString:_site.name.length ? _site.name : @"Site"];
    alert.informativeText = problem ?: @"Search for anything on the site, copy the address of the results, and put %s in place of what you searched for.";
    if (problem) alert.alertStyle = NSAlertStyleCritical;
    alert.accessoryView = [self form];
    [alert addButtonWithTitle:@"Save"];
    [alert addButtonWithTitle:@"Cancel"];
    BOOL catalog = _site.group != nil;
    if (!isNew && (!catalog || DPSiteIsChanged(_site))) [alert addButtonWithTitle:catalog ? @"Reset" : @"Delete"].hasDestructiveAction = !catalog;
    alert.window.initialFirstResponder = _name;
    DPPresentAlert(alert, _window, ^(NSModalResponse response) {
        [NSColorPanel.sharedColorPanel orderOut:nil];
        if (response == NSAlertSecondButtonReturn) return;
        if (response == NSAlertThirdButtonReturn) {
            DPForgetSite(self->_site);
            return DPFillCards();
        }
        [self readForm];
        NSString *wrong = DPSiteProblem(self->_site);
        // The sheet that just ended has to leave the window before it takes another.
        if (wrong) return dispatch_async(dispatch_get_main_queue(), ^{ [self presentWithProblem:wrong isNew:isNew]; });
        DPSaveSite(self->_site);
        DPFillCards();
    });
}

@end

static void DPEditSite(DPSite *site, NSWindow *window) {
    DPSiteEditor *editor = [[DPSiteEditor alloc] initWithSite:site window:window];
    [editor presentWithProblem:nil isNew:!site.name];
}

static DPSite *DPNewSite(void) {
    DPSite *site = [DPSite new];
    site.identifier = NSUUID.UUID.UUIDString;
    site.hex = @"#3478F6";
    return site;
}

#pragma mark Rows

@interface DPSiteRowOwner : NSObject
@property (nonatomic, strong) DPSite *site;
@end

@implementation DPSiteRowOwner
- (void)toggle:(NSSwitch *)sender { DPTurnSite(self.site, sender.state == NSControlStateValueOn); }
- (void)edit:(NSButton *)sender { DPEditSite(self.site ?: DPNewSite(), sender.window); }
@end

static NSButton *DPRowButton(NSString *title, DPSiteRowOwner *owner) {
    NSButton *button = [NSButton buttonWithTitle:title target:owner action:@selector(edit:)];
    button.controlSize = NSControlSizeSmall;
    return button;
}

static NSView *DPSiteRowView(DPSite *site) {
    DPSiteRowOwner *owner = [DPSiteRowOwner new];
    owner.site = site;

    DPSitePill *swatch = [DPSitePill new];
    swatch.color = site.color;
    [swatch.widthAnchor constraintEqualToConstant:12].active = [swatch.heightAnchor constraintEqualToConstant:12].active = YES;
    NSString *where = site.shortcut.length ? [NSString stringWithFormat:@"%@  ·  %@", site.shortcut, site.host] : site.host;
    NSStackView *leading = [NSStackView stackViewWithViews:@[ swatch, DPColumn(@[
        DPLabel(site.name, 13, NSFontWeightRegular, NSColor.labelColor),
        DPLabel(where, 11, NSFontWeightRegular, NSColor.secondaryLabelColor),
    ], 1) ]];
    leading.spacing = 10;

    NSButton *edit = DPRowButton(@"Edit…", owner);
    edit.accessibilityLabel = [@"Edit " stringByAppendingString:site.name];
    NSSwitch *toggle = [NSSwitch new];
    toggle.controlSize = NSControlSizeMini;
    toggle.state = DPSiteIsOff(site) ? NSControlStateValueOff : NSControlStateValueOn;
    toggle.target = owner;
    toggle.action = @selector(toggle:);
    toggle.accessibilityLabel = site.name;

    NSView *row = DPRow(leading, [NSStackView stackViewWithViews:@[ edit, toggle ]]);
    DPSet(row, &DPRowOwnerKey, owner);
    return row;
}

static NSView *DPAddSiteRow(void) {
    DPSiteRowOwner *owner = [DPSiteRowOwner new];
    NSView *row = DPRow(DPLabel(@"Any site with a search page. Yours come before the ones below.", 11, NSFontWeightRegular, NSColor.secondaryLabelColor),
                        DPRowButton(@"Add Site…", owner));
    DPSet(row, &DPRowOwnerKey, owner);
    return row;
}

static void DPFillCard(NSView *card, NSString *group) {
    BOOL yours = [group isEqual:DPYourSites];
    NSMutableArray<NSView *> *rows = [NSMutableArray new];
    for (DPSite *site in DPAllSites())
        if (yours ? !site.group : [site.group isEqual:group]) [rows addObject:DPSiteRowView(site)];
    if (yours) [rows addObject:DPAddSiteRow()];
    DPSetGroupRows(card, rows);
}

static void DPFillCards(void) {
    for (NSView *card in DPCards.keyEnumerator.allObjects) DPFillCard(card, [DPCards objectForKey:card]);
}

NSArray<NSView *> *DPSiteSearchRows(void) {
    if (!DPCards) {
        DPCards = [NSMapTable weakToStrongObjectsMapTable];
        [NSNotificationCenter.defaultCenter addObserverForName:DPPatchesDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) { DPFillCards(); }];
    }
    NSMutableOrderedSet<NSString *> *groups = [NSMutableOrderedSet orderedSetWithObject:DPYourSites];
    for (DPSite *site in DPCatalogSites()) [groups addObject:site.group];
    NSMutableArray<NSView *> *cards = [NSMutableArray new];
    for (NSString *group in groups) {
        NSView *card = DPGroup(@[]);
        card.identifier = group;
        [DPCards setObject:group forKey:card];
        DPFillCard(card, group);
        [cards addObject:card];
    }
    return cards;
}
