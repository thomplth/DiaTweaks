#import "StdPatch/StdPatch.h"
#import <ctype.h>
#import <dlfcn.h>
#import <objc/message.h>
#import "Patches/CommandBar/Tabs.h"
#import "Patches/CommandBar/AutoPip.h"
#import "Patches/CommandBar/HideTab.h"
#import "Patches/CommandBar/BarMotion.h"
#import "Patches/CompactCommandBar/CompactCommandBar.h"

extern DPPatch DPCommandBar, DPCommandBarBlur, DPCommandBarDarken, DPCommandBarShadow, DPCommandBarInteractive, DPCommandBarKeepText;
char DPOverlayKey;
static char DPLayoutKey, DPHomeKey, DPRecentKey, DPBlankKey, DPSplitKey, DPOwnBarKey, DPLeftTextKey, DPClosedAtKey, DPNewGroupAtKey, DPSeenKey, DPSeenSetKey, DPKeptSetKey;
static char DPAnchorKey, DPShadeShapeKey;
static __weak NSWindow *DPOpeningInPlace;

static NSString *const DPHeightKey = @"commandBarHeight", *const DPDarknessKey = @"commandBarDarkness",
                *const DPBlurRadiusKey = @"commandBarBlurRadius", *const DPBlurWindowKey = @"commandBarBlurWindow",
                *const DPShadowIntensityKey = @"commandBarShadowIntensity";

@interface NSObject (DPCAFilter)
+ (id)filterWithType:(NSString *)type;
@end

static double DPTuned(NSString *key) {
    static NSDictionary *defaults;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defaults = @{ DPHeightKey : @0.3, DPDarknessKey : @0.24, DPBlurRadiusKey : @4, DPBlurWindowKey : @NO,
                      DPShadowIntensityKey : @0.3 };
    });
    return [([DPSettingsDefaults() objectForKey:key] ?: defaults[key]) doubleValue];
}

NSMenuItem *DPMenuItemTitled(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) {
        NSMenuItem *found = [item.title isEqual:title] ? item : DPMenuItemTitled(item.submenu, title);
        if (found) return found;
    }
    return nil;
}

static const NSEventModifierFlags DPShortcutMods = NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl;
static const NSEventModifierFlags DPTriggerMods = NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption | NSEventModifierFlagFunction;

static BOOL DPMatchesShortcut(NSEvent *event, NSMenuItem *item) {
    return item.keyEquivalent.length && (event.modifierFlags & DPShortcutMods) == item.keyEquivalentModifierMask
        && [event.charactersIgnoringModifiers caseInsensitiveCompare:item.keyEquivalent] == NSOrderedSame;
}

static NSMenuItem *DPMainMenuItem(NSString *title) {
    static NSMapTable<NSString *, NSMenuItem *> *found;
    if (!found) found = [NSMapTable strongToWeakObjectsMapTable];
    NSMenuItem *item = [found objectForKey:title];
    NSMenu *root = item.menu;
    while (root.supermenu) root = root.supermenu;
    if (item && root == NSApp.mainMenu && [item.title isEqualToString:title]) return item;
    item = DPMenuItemTitled(NSApp.mainMenu, title);
    [found setObject:item forKey:title];
    return item;
}

static BOOL DPIsShortcut(NSEvent *event, NSString *menuTitle) {
    if (event.type != NSEventTypeKeyDown && event.type != NSEventTypeKeyUp) return NO;
    NSMenuItem *item = DPMainMenuItem(menuTitle);
    if (DPMatchesShortcut(event, item)) return YES;
    // Dia still opens a tab when the layout reports a non-Latin letter.
    // Match the physical key too, so we can reuse the prepared bar.
    NSString *key = item.keyEquivalent;
    return [menuTitle isEqualToString:@"New Tab"] && (event.modifierFlags & DPShortcutMods) == item.keyEquivalentModifierMask
        && key.length == 1 && [key characterAtIndex:0] < 128 && isalpha([key characterAtIndex:0])
        && event.charactersIgnoringModifiers.length && DPEventIsKey(event, key);
}

static BOOL DPHasURL(id tab) { return [[DPValueForKey(tab, @"URL") description] length] > 0; }

static BOOL DPTakeStamp(NSWindow *window, const void *key) {
    NSNumber *at = DPGet(window, key);
    DPSet(window, key, nil);
    return at && NSProcessInfo.processInfo.systemUptime - at.doubleValue < 1;
}

static NSMutableSet<NSString *> *DPWindowSet(NSWindow *window, const void *key);

// Tabs already seen or kept on Dia's own page; a closed last tab's replacement is neither, even when its pane arrives first.
static NSMutableSet<NSString *> *DPSeenTabs(NSWindow *window) { return DPWindowSet(window, &DPSeenSetKey); }
static NSMutableSet<NSString *> *DPKeptTabs(NSWindow *window) { return DPWindowSet(window, &DPKeptSetKey); }

static void DPNoteTabs(NSMutableSet<NSString *> *tabs, id scriptWindow) {
    for (id tab in DPScriptTabs(scriptWindow)) if (DPTabID(tab)) [tabs addObject:DPTabID(tab)];
}

static void DPForgetClosedTabs(NSWindow *window, id scriptWindow, NSString *active) {
    NSMutableSet *seen = DPGet(window, &DPSeenSetKey), *kept = DPGet(window, &DPKeptSetKey);
    if (!seen.count && !kept.count) return;
    id profiles = DPValueForKey(scriptWindow, @"appleScriptProfiles");
    if (![profiles isKindOfClass:NSArray.class]) return;
    NSMutableSet *live = [NSMutableSet set];
    for (id profile in profiles) DPNoteTabs(live, profile);
    if (!live.count) return;
    if (active) [live addObject:active];
    [seen intersectSet:live];
    [kept intersectSet:live];
}

static void DPNoteRecent(NSWindow *window, NSString *active) {
    NSArray *recent = DPGet(window, &DPRecentKey);
    if (active && ![recent.lastObject isEqual:active]) DPSet(window, &DPRecentKey, recent.count ? @[ recent.lastObject, active ] : @[ active ]);
}

static NSString *DPNoteActiveTab(NSWindow *window, id scriptWindow, BOOL *seen) {
    id activeTab = DPValueForKey(scriptWindow, @"activeTab");
    NSString *active = DPTabID(activeTab);
    NSMutableSet *seenTabs = DPSeenTabs(window);
    if (scriptWindow && !DPGet(window, &DPSeenKey)) {
        DPSet(window, &DPSeenKey, @YES);
        DPNoteTabs(seenTabs, scriptWindow);
    }
    if (seen) *seen = active && [seenTabs containsObject:active];
    if (active && (seen || DPHasURL(activeTab))) [seenTabs addObject:active];
    DPNoteRecent(window, active);
    DPForgetClosedTabs(window, scriptWindow, active);
    return active;
}

// A mount names whichever tab Dia calls active as it happens, which can be the one just left, and switching tabs mounts nothing to put that right.
// Dia mounts its new tab page inside the same event, so clear the script window read here before it looks again.
void DPNoteFrontTab(NSWindow *window) {
    DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
    if (overlay.openedTab) return;
    DPNoteRecent(window, DPActiveTabID(window));
    DPClearScriptWindowCache();
}

static NSString *DPPreviousTabID(NSWindow *window) {
    NSArray *recent = DPGet(window, &DPRecentKey);
    return recent.count > 1 ? recent.firstObject : nil;
}

// Left in the recent tabs, a closed bar tab would be the next new tab's previous one and read as a closed last tab.
void DPCloseBarTab(NSWindow *window, id tab) {
    NSString *tabID = DPTabID(tab);
    NSMutableArray *recent = [DPGet(window, &DPRecentKey) mutableCopy];
    if (tabID && [recent containsObject:tabID]) {
        [recent removeObject:tabID];
        DPSet(window, &DPRecentKey, recent.count ? recent : nil);
    }
    DPCloseTab(tab);
}

static NSMutableSet<NSString *> *DPWindowSet(NSWindow *window, const void *key) {
    NSMutableSet *set = DPGet(window, key);
    if (!set && window) DPSet(window, key, set = [NSMutableSet set]);
    return set;
}

NSMutableSet<NSString *> *DPBlanks(NSWindow *window) { return DPWindowSet(window, &DPBlankKey); }
NSMutableSet<NSString *> *DPSplits(NSWindow *window) { return DPWindowSet(window, &DPSplitKey); }

BOOL DPInSplit(NSView *view) {
    NSView *pane = view;
    while (pane && !DPIsKind(pane, DPDiaSplitPane)) pane = pane.superview;
    for (NSView *other in pane.superview.subviews) if (other != pane && DPIsKind(other, DPDiaSplitPane)) return YES;
    return NO;
}

// Every keystroke and every row of suggestions asks for the bar's text view; the panel keeps it until Dia replaces one.
NSTextView *DPBarText(DPCommandBarOverlay *overlay) {
    static NSMapTable<DPCommandBarOverlay *, NSTextView *> *texts;
    if (!texts) texts = [NSMapTable weakToWeakObjectsMapTable];
    NSTextView *text = [texts objectForKey:overlay];
    if (text && [text isDescendantOf:overlay.panel]) return text;
    text = (NSTextView *)DPFindView(overlay.panel, ^BOOL(NSView *view) { return [view isKindOfClass:NSTextView.class]; });
    if (text) [texts setObject:text forKey:overlay];
    return text;
}

void DPFocusBar(DPCommandBarOverlay *overlay) {
    NSTextView *text = DPBarText(overlay);
    if (text && overlay.host.firstResponder != text) [overlay.host makeFirstResponder:text];
}

// Returning to the old tab stops Dia from closing ⌘L's bar on its own.
static void DPCloseCommandBarPopover(NSWindow *window) {
    NSView *popover = DPFindView(window.contentView.superview, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaPopover) && !DPIsFloatingChat(view); });
    NSView *text = DPFindView(popover, ^BOOL(NSView *view) { return [view isKindOfClass:NSTextView.class]; });
    [(NSTextView *)text doCommandBySelector:@selector(cancelOperation:)];
}

static CGFloat DPSuggestionsHeight(NSView *panel) {
    CGFloat height = DPFindView(panel, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaCommandBarSuggestions); }).intrinsicContentSize.height;
    return height > 0 ? height + 8 : 0;
}

// The bar is placed by the height Dia sets, which Compact Command Bar trims the panel below.
static CGFloat DPFullHeight(NSView *panel, CGFloat height) {
    return height + (height == NSHeight(panel.frame) ? DPTrim(panel) : 0);
}

static NSView *DPCardIn(NSWindow *window) {
    NSView *pane = DPFindView(window.contentView, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaContentPane) && !view.isHiddenOrHasHiddenAncestor; });
    for (NSView *view = pane; view && view != window.contentView; view = view.superview)
        if (view.layer.cornerRadius > 0 && view.layer.maskedCorners && view.layer.masksToBounds) return view;
    return pane;
}

// Like Spotlight, but over the part of the window that's on screen: a small or off-centre window keeps the bar in its middle
// instead of pinned to the edge nearest the screen's centre. In full screen and maximised windows that's the screen's spot.
NSPoint DPSpotlightTopLeft(NSRect window, NSRect screen, CGFloat width, CGFloat collapsedHeight, CGFloat height) {
    NSRect area = NSIntersectionRect(window, screen);
    if (NSIsEmptyRect(area)) area = window;
    return NSMakePoint(NSMidX(area) - width / 2, NSMaxY(area) - (NSHeight(area) - collapsedHeight) * height);
}

static NSRect DPBarFrame(NSView *view, NSSize size, CGFloat collapsedHeight) {
    NSString *position = DPChoice(&DPCommandBar);
    NSView *card = [position isEqual:@"page"] ? DPCardIn(view.window) : nil;
    if (NSIsEmptyRect(card.bounds)) card = nil;
    NSRect bounds = view.bounds, screen = view.window.screen.visibleFrame, page = card ? [view convertRect:card.bounds fromView:card] : bounds;
    NSPoint origin = NSMakePoint(NSMidX(page) - size.width / 2, NSMidY(page) - collapsedHeight / 2);
    if ([position isEqual:@"macos"] && view.window.screen) {
        NSPoint topLeft = DPSpotlightTopLeft(view.window.frame, screen, size.width, collapsedHeight, DPTuned(DPHeightKey));
        origin = [view convertPoint:[view.window convertPointFromScreen:topLeft] fromView:nil];
    }
    NSRect inside = NSInsetRect(bounds, 12, 12);
    CGFloat x = MAX(MIN(origin.x, NSMaxX(inside) - size.width), NSMinX(inside));
    CGFloat y = MAX(MIN(origin.y, NSMaxY(inside) - size.height), NSMinY(inside));
    return NSMakeRect(round(x), round(y), size.width, size.height);
}

// CABackdropLayer is the only blur that reaches GPU-composited web content.
static CALayer *DPBlurLayer(void) {
    static Class backdropClass, filterClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        backdropClass = objc_getClass("CABackdropLayer");
        filterClass = objc_getClass("CAFilter");
    });
    CALayer *backdrop = [backdropClass new];
    id blur = [(id)filterClass filterWithType:@"gaussianBlur"];
    if (!backdrop || !blur) return nil;
    DPSetValueForKey(blur, @"inputRadius", @(DPTuned(DPBlurRadiusKey)));
    DPSetValueForKey(blur, @"inputNormalizeEdges", @YES);
    backdrop.filters = @[ blur ];
    return backdrop;
}

@interface DPPassThroughView : NSView
@end

@implementation DPPassThroughView
- (NSView *)hitTest:(NSPoint)point { return nil; }
@end

static NSView *DPLayerView(NSRect frame, NSArray<CALayer *> *layers) {
    NSView *view = [[DPPassThroughView alloc] initWithFrame:frame];
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    view.wantsLayer = YES;
    for (CALayer *layer in layers) {
        layer.frame = view.bounds;
        layer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
        [view.layer addSublayer:layer];
    }
    return view;
}

static void DPPlaceShade(NSView *shade, NSWindow *window) {
    if (!shade) return;
    NSView *card = DPCardIn(window);
    if (!card || shade.superview == card) return;
    shade.frame = card.bounds;
    [card addSubview:shade];
}

static NSView *DPAddWindowBlur(NSView *bar) {
    CALayer *blur = DPBlurLayer();
    if (!blur) return nil;
    NSView *view = DPLayerView(bar.superview.bounds, @[ blur ]);
    [bar.superview addSubview:view positioned:NSWindowBelow relativeTo:bar];
    return view;
}

static NSView *DPAddShade(NSWindow *window, BOOL blur) {
    NSMutableArray<CALayer *> *layers = [NSMutableArray array];
    CALayer *backdrop = blur ? DPBlurLayer() : nil;
    if (backdrop) [layers addObject:backdrop];
    if (DPCommandBarDarken.on) {
        CALayer *dim = [CALayer layer];
        dim.backgroundColor = [NSColor colorWithWhite:0 alpha:DPTuned(DPDarknessKey)].CGColor;
        [layers addObject:dim];
    }
    if (!layers.count) return nil;
    NSView *shade = DPLayerView(NSZeroRect, layers);
    DPPlaceShade(shade, window);
    return shade;
}

static void DPUpdatePanelShadow(NSView *panel) {
    if (!panel || !DPCommandBarShadow.on) return (void)(panel.shadow = nil);
    NSColor *color = [NSColor colorWithWhite:0 alpha:MIN(MAX(DPTuned(DPShadowIntensityKey), 0), 0.8)];
    if ([panel.shadow.shadowColor isEqual:color]) return;
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = color;
    shadow.shadowBlurRadius = 32;
    panel.shadow = shadow;
}

// The settings sliders call this on every tick, so change the shade's values in place instead of building it again.
static void DPRefreshShade(DPCommandBarOverlay *overlay) {
    DPUpdatePanelShadow(overlay.panel);
    if (!overlay.windowBlur && !overlay.shade) return;
    Class backdropCls = objc_getClass("CABackdropLayer");
    for (NSView *view in @[ overlay.windowBlur ?: NSNull.null, overlay.shade ?: NSNull.null ]) {
        if (![view isKindOfClass:NSView.class]) continue;
        for (CALayer *layer in view.layer.sublayers) {
            if (backdropCls && [layer isKindOfClass:backdropCls])
                DPSetValueForKey(((NSArray *)layer.filters).firstObject, @"inputRadius", @(DPTuned(DPBlurRadiusKey)));
            else layer.backgroundColor = [NSColor colorWithWhite:0 alpha:DPTuned(DPDarknessKey)].CGColor;
        }
    }
}

void DPShowShade(DPCommandBarOverlay *overlay) {
    NSString *returnID = DPTabID(overlay.returnTab);
    BOOL show = overlay.inPlace || (returnID && ![(NSSet *)DPGet(overlay.host, &DPBlankKey) containsObject:returnID]);
    BOOL blur = show && DPCommandBarBlur.on;
    BOOL blurWindow = blur && DPTuned(DPBlurWindowKey);
    BOOL darken = show && DPCommandBarDarken.on;
    NSUInteger shape = blur | (blurWindow << 1) | (darken << 2);
    BOOL built = overlay.shade != nil || overlay.windowBlur != nil;
    if (built != (shape != 0) || [DPGet(overlay, &DPShadeShapeKey) unsignedIntegerValue] != shape) {
        DPRemoveShade(overlay);
        DPSet(overlay, &DPShadeShapeKey, @(shape));
        if (shape) {
            overlay.windowBlur = blurWindow ? DPAddWindowBlur(overlay.panel) : nil;
            overlay.shade = DPAddShade(overlay.host, blur && !overlay.windowBlur);
        }
    }
    DPRefreshShade(overlay);
}

static void DPFitText(DPCommandBarOverlay *overlay, NSTextView *text);

@implementation DPCommandBarOverlay

- (void)dealloc {
    [_watch invalidate];
    if (_keyMonitor) [NSEvent removeMonitor:_keyMonitor];
    DPStopWatchingText(self);
}

- (BOOL)isFlipped { return YES; }

// ⌘L's popover reports another collapsed height than the new tab bar, so both place their top from that window's new tab bar height.
- (NSRect)frameForPanelSize:(NSSize)size {
    if (DPIsKind(self.page, DPDiaPopover)) {
        size.width = MIN(652, NSWidth((DPCardIn(self.host) ?: self).bounds) - 28);
        CGFloat anchor = self.host ? [DPGet(self.host, &DPAnchorKey) doubleValue] : 0, full = DPFullHeight(self.panel, size.height);
        NSRect frame = DPBarFrame(self, NSMakeSize(size.width, full), anchor ?: full - DPSuggestionsHeight(self.panel));
        frame.size.height = size.height;
        return frame;
    }
    // Measure the bar directly because tweaks may clip the panel and launch restore lays it out narrow first.
    NSView *bar = DPFindView(self.panel, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaCommandBar); });
    if (!self.collapsedHeight || NSWidth(bar.frame) != self.collapsedWidth) {
        self.collapsedWidth = NSWidth(bar.frame);
        self.collapsedHeight = NSHeight(bar.frame) - DPSuggestionsHeight(self.panel) - self.extraHeight;
    }
    if (self.host) DPSet(self.host, &DPAnchorKey, @(self.collapsedHeight));
    return DPBarFrame(self, size, self.collapsedHeight);
}

- (void)layout {
    [super layout];
    DPFitText(self, DPBarText(self));
    if (self.panel) {
        NSRect target = [self frameForPanelSize:self.panel.frame.size];
        if (!NSEqualRects(self.panel.frame, target)) self.panel.frame = target;
    }
    DPPlaceShade(self.shade, self.host);
}

- (NSView *)hitTest:(NSPoint)point {
    if (self.passingThrough) return nil;
    NSView *hit = [super hitTest:point];
    if (!hit || (self.panel && [hit isDescendantOf:self.panel])) return hit;
    return DPHiding() && DPInTabLayout([self viewUnder:point]) ? nil : self;
}

- (NSView *)viewUnder:(NSPoint)point {
    NSView *content = self.superview;
    self.passingThrough = YES;
    NSView *under = [content hitTest:[content convertPoint:point toView:content.superview]];
    self.passingThrough = NO;
    return under;
}

- (void)mouseDown:(NSEvent *)event { DPCancelCommandBar(self); }
- (void)rightMouseDown:(NSEvent *)event {}
- (void)scrollWheel:(NSEvent *)event {
    if (!DPCommandBarInteractive.on) return;
    NSView *content = self.host.contentView;
    self.passingThrough = YES;
    NSView *under = [content hitTest:[content convertPoint:event.locationInWindow fromView:nil]];
    self.passingThrough = NO;
    [under scrollWheel:event];
}

@end

static void DPFitPanel(DPCommandBarOverlay *overlay, NSView *suggestions) {
    NSView *panel = overlay.panel;
    CGFloat want = overlay.collapsedHeight + overlay.extraHeight + DPSuggestionsHeight(panel);
    if (!panel || NSHeight(panel.frame) == want) return;
    panel.frame = [overlay frameForPanelSize:NSMakeSize(NSWidth(panel.frame), want)];
    for (NSView *view = suggestions.superview; view && view != panel; view = view.superview) {
        view.frame = NSMakeRect(0, 0, NSWidth(view.frame), NSHeight(panel.frame));
        view.needsLayout = YES;
    }
    [panel layoutSubtreeIfNeeded];
}

static CGFloat DPTextHeight(NSTextView *text) {
    NSTextLayoutManager *modern = text.textLayoutManager;
    if (!modern) return NSHeight([text.layoutManager usedRectForTextContainer:text.textContainer]);
    [modern ensureLayoutForRange:modern.documentRange];
    return NSHeight(modern.usageBoundsForTextContainer);
}

// The lifted bar has no constraints to grow it, so give it a second line once its text wraps, as Dia's own bar does.
static void DPFitText(DPCommandBarOverlay *overlay, NSTextView *text) {
    NSClipView *clip = text.enclosingScrollView.contentView;
    NSFont *font = text.font;
    if (!clip || !font || DPIsKind(overlay.page, DPDiaPopover)) return;
    BOOL wraps = DPTextHeight(text) > 1.5 * (font.ascender - font.descender + font.leading);
    CGFloat extra = wraps ? overlay.extraHeight ?: NSHeight(clip.bounds) : 0;
    if (extra == overlay.extraHeight) return;
    overlay.extraHeight = extra;
    DPFitPanel(overlay, DPFindView(overlay.panel, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaCommandBarSuggestions); }));
}

static void DPHideBars(NSView *page, BOOL hidden) {
    NSView *pane = page.superview;
    while (pane && !DPIsKind(pane, DPDiaContentPane)) pane = pane.superview;
    for (NSView *bar in pane.subviews) {
        if (!DPIsKind(bar, DPDiaToolbar) && !DPIsKind(bar, DPDiaBookmarksBar)) continue;
        if (hidden ? bar.hidden : !DPGet(bar, &DPBlankKey)) continue;
        DPSet(bar, &DPBlankKey, hidden ? @YES : nil);
        bar.hidden = hidden;
    }
}

void DPShowHiddenBars(void) {
    Class pageCls = objc_getClass(DPDiaNewTabPage);
    if (!pageCls) return;
    for (NSWindow *window in NSApp.windows)
        DPFindView(window.contentView, ^BOOL(NSView *page) {
            if ([page isKindOfClass:pageCls]) DPHideBars(page, NO);
            return NO;
        });
}

static void DPHidePage(NSView *page, BOOL hidden) {
    page.hidden = hidden;
    if (!hidden) DPHideBars(page, NO);
    for (NSView *view = page.superview; view; view = view.superview)
        if (DPIsKind(view, DPDiaContentPane)) view.needsLayout = YES;
}

BOOL DPHasStrip(NSWindow *window) {
    if (!window) return NO;
    static NSMapTable<NSWindow *, NSView *> *strips, *footers;
    if (!strips) {
        strips = [NSMapTable weakToWeakObjectsMapTable];
        footers = [NSMapTable weakToWeakObjectsMapTable];
    }
    NSView *strip = [strips objectForKey:window];
    if (strip && strip.window == window && !strip.isHiddenOrHasHiddenAncestor) return YES;
    NSView *footer = [footers objectForKey:window];
    if (footer && footer.window == window) return NO;
    strip = DPFindView(window.contentView, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaTabStripTabs) && !view.isHiddenOrHasHiddenAncestor; });
    if (strip) {
        [strips setObject:strip forKey:window];
        [footers removeObjectForKey:window];
        return YES;
    }
    [strips removeObjectForKey:window];
    footer = DPFindView(window.contentView, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaSidebarFooter); });
    if (footer) [footers setObject:footer forKey:window];
    return NO;
}

static BOOL DPInBlankPage(NSResponder *responder) {
    if (![responder isKindOfClass:NSView.class]) return NO;
    for (NSView *view = (NSView *)responder; view; view = view.superview)
        if (DPIsKind(view, DPDiaNewTabPage)) return DPGet(view, &DPBlankKey) != nil;
    return NO;
}

// Dia keeps handing focus back to its new tab page's bar, which a blank tab hides, so the user would type into a bar they can't see.
static BOOL DPWindow_makeFirstResponder(NSWindow *self, SEL _cmd, NSResponder *responder) {
    if (DPCommandBar.on && DPInBlankPage(responder)) return NO;
    return DPCallOriginal(DPWindow_makeFirstResponder, self, responder);
}

void DPMakeBlank(NSView *page, NSString *tab, NSString *closing) {
    if (!tab || DPInSplit(page)) return;
    [DPBlanks(page.window) addObject:tab];
    DPSet(page, &DPBlankKey, @YES);
    DPHidePage(page, YES);
    if (DPInBlankPage(page.window.firstResponder)) [page.window makeFirstResponder:nil];
    if (DPHasStrip(page.window) || !DPOnlyListedTab(tab, closing, page.window) || DPHasURL(DPScriptTab(page.window, tab))) return;
    DPHideBlank(tab, YES, page.window);
    if (DPHidesTab(tab)) DPHideBars(page, YES);
}

NSView *DPBlankPage(NSWindow *window) {
    if (![(NSSet *)DPGet(window, &DPBlankKey) count]) return nil;
    return DPFindView(window.contentView, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaNewTabPage) && DPGet(view, &DPBlankKey); });
}

id DPDismiss(DPCommandBarOverlay *overlay, BOOL closing) {
    NSWindow *window = overlay.host;
    if (!window || (overlay.phase != DPOverlayLive && overlay.phase != DPOverlayParked)) return nil;
    overlay.phase = DPOverlayDismissed;
    if (overlay.inPlace) DPEndBarNavigation(window, YES);
    NSString *openedID = DPTabID(overlay.openedTab);
    if (openedID) DPNoteSpare(openedID, NO);
    DPStopWatching(overlay);
    if (openedID) DPShowTabRow(openedID, closing);
    DPBarLeave(overlay);
    DPRemoveShade(overlay);
    if (openedID) DPStandInForTab(window, openedID);
    if (DPGet(window, &DPOverlayKey) == overlay) DPSet(window, &DPOverlayKey, nil);
    overlay.host = nil;
    NSView *page = overlay.page, *panel = overlay.panel, *home = DPGet(panel, &DPHomeKey);
    DPSet(page, &DPOverlayKey, nil);
    DPSet(panel, &DPHomeKey, nil);
    panel.shadow = nil;
    if (panel && home) [home addSubview:panel];
    for (NSView *view in overlay.shownShadows) view.hidden = YES;
    DPHidePage(page, NO);
    home.needsLayout = YES;
    [overlay removeFromSuperview];
    return overlay.openedTab;
}

static BOOL DPNowhereToGo(DPCommandBarOverlay *overlay) {
    NSWindow *host = overlay.host;
    id scriptWindow = overlay.returnTab ? DPScriptWindow(host) : nil, space = scriptWindow;
    NSString *openedID = DPTabID(overlay.openedTab);
    // Once another space is in front, the bar's tab and the tab it came from are counted in their own space.
    if (!DPScriptTabIn(scriptWindow, openedID)) space = DPScriptProfileHolding(scriptWindow, openedID) ?: scriptWindow;
    return !overlay.returnTab || (!DPScriptTabIn(space, DPTabID(overlay.returnTab)) && DPScriptTabs(space).count < 2);
}

static id DPDismissCommandBar(DPCommandBarOverlay *overlay) { return DPDismiss(overlay, NO); }

void DPCancelCommandBar(DPCommandBarOverlay *overlay) {
    if (!overlay.host || overlay.phase == DPOverlayDismissed || overlay.phase == DPOverlayHandingOver) return;
    if (!overlay.inPlace && DPParkSpare(overlay)) return;
    NSView *page = overlay.page;
    BOOL overBlank = overlay.overBlank;
    NSWindow *window = overlay.host;
    BOOL popover = DPIsKind(page, DPDiaPopover);
    if (overlay.inPlace) DPEndBarNavigation(window, NO);
    if (DPCommandBarKeepText.on && (overlay.inPlace || !popover)) DPSet(window, &DPLeftTextKey, DPBarText(overlay).string.copy);
    if (popover) [DPBarText(overlay) doCommandBySelector:@selector(cancelOperation:)];
    if (overlay.inPlace) {
        // Cancelling the popover can already have removed it synchronously.
        if (overlay.host) DPDismissCommandBar(overlay);
        return;
    }
    BOOL nowhereToGo = DPNowhereToGo(overlay);
    id tab = DPDismiss(overlay, !overBlank && !nowhereToGo);
    if (!tab) return;
    // Closing a window's only tab would close the window, and Dia with it.
    if (overBlank || nowhereToGo) DPMakeBlank(page, DPTabID(tab), nil);
    else DPCloseBarTab(window, tab);
}

static void DPCloseOnNewLayout(NSWindow *window) {
    DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
    NSNumber *strip = DPGet(overlay, &DPLayoutKey);
    if (overlay.openedTab && DPHidesTab(DPTabID(overlay.openedTab))) {
        if (!strip) DPSet(overlay, &DPLayoutKey, @(DPHasStrip(window)));
        else if (strip.boolValue != DPHasStrip(window)) DPCancelCommandBar(overlay);
    }
    if (DPSpareIn(window) && DPHasStrip(window)) DPDropSpare(window);
}

static void *DPIvarSpan(id object, const char *name, size_t size) {
    Class cls = object ? object_getClass(object) : Nil;
    Ivar ivar = cls ? class_getInstanceVariable(cls, name) : NULL;
    ptrdiff_t offset = ivar ? ivar_getOffset(ivar) : -1;
    if (offset < 0 || (size_t)offset + size > class_getInstanceSize(cls)) return NULL;
    return (uint8_t *)(__bridge void *)object + offset;
}

static id DPBarController(DPCommandBarOverlay *overlay) {
    NSView *bar = DPCommandBarPart(overlay.panel, DPDiaCommandBar)
               ?: DPFindView(overlay.panel, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaCommandBar); });
    __unsafe_unretained id *vmSlot = (__unsafe_unretained id *)DPIvarSpan(bar, "viewModel", sizeof(id));
    id vm = vmSlot ? *vmSlot : nil;
    return DPWeakExistential(DPIvarSpan(vm, "delegate", sizeof(id)));
}

static id DPPageController(id barController) {
    return DPWeakExistential(DPIvarSpan(barController, "delegate", sizeof(id)));
}

static NSData *DPIvarData(id object, const char *name, size_t length) {
    void *slot = DPIvarSpan(object, name, length);
    return slot ? [NSData dataWithBytes:slot length:length] : nil;
}

void DPNoteBarStart(DPCommandBarOverlay *overlay) {
    id cbc = DPBarController(overlay), ntpc = DPPageController(cbc);
    overlay.startSessionID = DPIvarData(cbc, "supertabSessionID", 16);
    overlay.startPending = DPIvarData(ntpc, "pendingCliaCommandBarResult", 16);
}

static BOOL DPChatStarted(DPCommandBarOverlay *overlay) {
    id cbc = DPBarController(overlay);
    if (overlay.startSessionID) {
        NSData *now = DPIvarData(cbc, "supertabSessionID", 16);
        if (now && ![now isEqualToData:overlay.startSessionID]) return YES;
    }
    id ntpc = DPPageController(cbc);
    if (!ntpc) return NO;
    if (overlay.startPending) {
        NSData *now = DPIvarData(ntpc, "pendingCliaCommandBarResult", 16);
        if (now && ![now isEqualToData:overlay.startPending]) return YES;
    }
    BOOL *tornDown = DPIvarSpan(ntpc, "isTornDown", sizeof(BOOL));
    if (tornDown && *tornDown) return YES;
    __unsafe_unretained id *vmSlot = (__unsafe_unretained id *)DPIvarSpan(ntpc, "viewModel", sizeof(id));
    id vm = vmSlot ? *vmSlot : nil;
    __unsafe_unretained id *onboard = (__unsafe_unretained id *)DPIvarSpan(vm, "cliaOnboardingViewModel", sizeof(id));
    if (onboard && *onboard) return YES;
    return NO;
}

// A result is opening in the bar's tab; a chat loads no page, so Dia emptying the bar or starting a chat counts too.
static BOOL DPTaken(DPCommandBarOverlay *overlay, id tab) {
    NSString *url = DPValueForKey(tab, @"URL");
    return (overlay.picked && !DPBarText(overlay).string.length) || !(url == overlay.startURL || [url isEqual:overlay.startURL])
        || DPChatStarted(overlay);
}

// Midway through a swipe between spaces Dia lists no tabs at all. Wait it out, but not for good.
static BOOL DPSwipeSettling(DPCommandBarOverlay *overlay, id scriptWindow) {
    NSArray *tabs = DPScriptTabs(scriptWindow);
    if (!tabs || tabs.count) return overlay.listlessSince = 0, NO;
    CFTimeInterval now = CACurrentMediaTime();
    if (!overlay.listlessSince) overlay.listlessSince = now;
    return now - overlay.listlessSince < 3;
}

static void DPLeaveSpace(DPCommandBarOverlay *overlay, id scriptWindow) {
    NSString *openedID = DPTabID(overlay.openedTab);
    id space = DPScriptProfileHolding(scriptWindow, openedID), left = DPScriptTabIn(space, openedID);
    BOOL close = left && DPHiding() && !overlay.overBlank && !overlay.picked && !DPTaken(overlay, left) && DPScriptTabs(space).count > 1;
    NSWindow *window = overlay.host;
    DPDismiss(overlay, close);
    if (close) DPCloseBarTab(window, left);
}

static void DPWatchNewTab(DPCommandBarOverlay *overlay, id scriptWindow) {
    NSWindow *window = overlay.host;
    NSView *content = window.contentView;
    if (!window) return (void)DPDismissCommandBar(overlay);
    if (DPSpareIn(window) == overlay) return;
    if (overlay.superview != content) {
        overlay.frame = content.bounds;
        [content addSubview:overlay positioned:NSWindowAbove relativeTo:nil];
    }
    DPPlaceShade(overlay.shade, window);
    scriptWindow = scriptWindow ?: DPScriptWindow(window);
    id tab = DPScriptTabIn(scriptWindow, DPTabID(overlay.openedTab));
    if (!tab && DPSwipeSettling(overlay, scriptWindow)) return;
    if (!tab) return DPLeaveSpace(overlay, scriptWindow);
    overlay.listlessSince = 0;
    NSString *active = DPActiveTabIDIn(scriptWindow);
    if (active && ![active isEqual:DPTabID(tab)] && ![active isEqual:DPTabID(overlay.returnTab)]) {
        NSString *left = DPTabID(overlay.returnTab);
        if (DPParkSpare(overlay)) return DPStandInWhileSwitching(window, DPTabID(tab), left);
        DPDismiss(overlay, YES);
        DPStandInWhileSwitching(window, DPTabID(tab), left);
        return DPCloseBarTab(window, tab);
    }
    if (overlay.returnTab && !DPScriptTabIn(scriptWindow, DPTabID(overlay.returnTab))) {
        DPDismissCommandBar(overlay);
        return DPFocusTab(tab);
    }
    if (!DPTaken(overlay, tab)) return;
    DPDismissCommandBar(overlay);
    DPFocusTab(tab);
}

static void DPWatchSoon(DPCommandBarOverlay *overlay, int checks) {
    if (!checks || !overlay.watch.valid) return;
    __weak DPCommandBarOverlay *weak = overlay;
    __weak NSTimer *watch = overlay.watch;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        DPCommandBarOverlay *current = weak;
        if (!watch.valid || current.watch != watch || !current.picked) return;
        DPWatchNewTab(current, nil);
        DPWatchSoon(current, checks - 1);
    });
}

static BOOL DPClickSubmits(DPCommandBarOverlay *overlay, NSEvent *event) {
    NSView *hit = [overlay hitTest:[overlay.superview convertPoint:event.locationInWindow fromView:nil]];
    for (NSView *view = hit; view && view != overlay.panel; view = view.superview)
        if (DPIsKind(view, "_TtC5ARCUI15HoverableButton")) return NO;
    NSView *suggestions = DPCommandBarPart(overlay.panel, DPDiaCommandBarSuggestions);
    NSView *toolbar = DPCommandBarPart(overlay.panel, DPDiaCommandBarToolbar), *go = DPGoButton(toolbar);
    NSView *group = DPCommandBarPart(overlay.panel, DPDiaCommandBarResponseGroup);
    if (group && [hit isDescendantOf:group])
        for (NSView *view = hit; view && view != group; view = view.superview)
            if (DPIsKind(view, DPDiaCommandBarButton)) return YES;
    return (suggestions && [hit isDescendantOf:suggestions]) || (go && [hit isDescendantOf:go]);
}

static void DPCheckAfterSubmit(DPCommandBarOverlay *overlay) {
    if (!overlay.openedTab || overlay.submitCheckScheduled) return;
    overlay.submitCheckScheduled = YES;
    __weak DPCommandBarOverlay *weak = overlay;
    // Give Dia a chance to handle the event before moving its panel or focusing a tab.
    dispatch_async(dispatch_get_main_queue(), ^{
        DPCommandBarOverlay *current = weak;
        current.submitCheckScheduled = NO;
        if (current.host && current.picked) DPWatchNewTab(current, nil);
    });
}

id DPWatchKeys(DPCommandBarOverlay *overlay) {
    __weak DPCommandBarOverlay *weak = overlay;
    DPStopWatchingText(overlay);
    NSTextView *text = DPIsKind(overlay.page, DPDiaPopover) ? nil : DPBarText(overlay);
    if (text) {
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        id resize = [center addObserverForName:NSTextDidChangeNotification object:text queue:nil usingBlock:^(NSNotification *note) {
            DPFitText(weak, note.object);
        }];
        NSTextStorage *storage = text.textStorage;
        // A direct reset of the text field updates storage without posting NSTextDidChangeNotification.
        id clear = storage ? [center addObserverForName:NSTextStorageDidProcessEditingNotification object:storage queue:nil usingBlock:^(NSNotification *note) {
            DPCommandBarOverlay *overlay = weak;
            NSTextStorage *edited = note.object;
            if (!overlay.openedTab || !overlay.picked || !(edited.editedMask & NSTextStorageEditedCharacters) || edited.length) return;
            // Hide the empty bar now. Dia still owns the text edit, so detach the panel on the next turn.
            DPWithoutAnimation(^{
                overlay.alphaValue = overlay.shade.alphaValue = overlay.windowBlur.alphaValue = 0;
            });
            DPCheckAfterSubmit(overlay);
        }] : nil;
        overlay.textWatch = clear ? @[ resize, clear ] : @[ resize ];
    }
    NSEventMask mask = NSEventMaskKeyDown | NSEventMaskLeftMouseUp | NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown;
    return [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent *(NSEvent *event) {
        DPCommandBarOverlay *overlay = weak;
        if (!overlay || event.window != overlay.host || overlay.host.attachedSheet) return event;
        if (event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeRightMouseDown) return DPHiding() ? DPTabLayoutMouseDown(overlay, event) : event;
        BOOL click = event.type == NSEventTypeLeftMouseUp;
        if (click) DPTabLayoutMouseUp(overlay);
        if (click || event.keyCode == 36 || event.keyCode == 76) {
            if (overlay.openedTab && !overlay.picked) {
                NSTextView *field = DPBarText(overlay);
                if (field.string.length && (click ? DPClickSubmits(overlay, event) : !field.hasMarkedText)) {
                    overlay.picked = YES;
                    DPCheckAfterSubmit(overlay);
                    DPWatchSoon(overlay, 60);
                }
            }
        }
        if (click) return event;
        BOOL escape = event.keyCode == 53, close = NO;
        if (!escape && (event.modifierFlags & DPTriggerMods)) {
            NSMenuItem *closeItem = DPMainMenuItem(@"Close Tab");
            close = closeItem ? DPMatchesShortcut(event, closeItem)
                              : (event.modifierFlags & DPShortcutMods) == NSEventModifierFlagCommand && event.keyCode == 13;
        }
        if (!escape && !close) return event;
        if (escape) {
            NSResponder *typing = overlay.host.firstResponder;
            if ([typing isKindOfClass:NSTextView.class] && ((NSTextView *)typing).hasMarkedText) return event;
            NSRect bar = [overlay.host convertRectToScreen:[overlay.panel convertRect:overlay.panel.bounds toView:nil]];
            for (NSWindow *child in overlay.host.childWindows)
                if (child.visible && NSIntersectsRect(child.frame, bar)) return event;
        }
        DPCancelCommandBar(overlay);
        return nil;
    }];
}

// Dia detaches the previous web view mid-switch and retitles the window; restore both.
static void DPGoBack(DPCommandBarOverlay *overlay) {
    NSView *web = DPFindView(overlay.host.contentView, ^BOOL(NSView *view) { return DPIsKind(view, "WebContentsHostView") && !view.isHiddenOrHasHiddenAncestor; });
    NSView *paneHost = web.superview;
    NSString *returnID = DPTabID(overlay.returnTab);
    __weak DPCommandBarOverlay *weak = overlay;
    DPFocusTab(overlay.returnTab);
    if (web) {
        CFRunLoopObserverRef beforeDraw = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, NO, 0, ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) {
            if (web.superview || !paneHost.window) return;
            [paneHost addSubview:web positioned:NSWindowBelow relativeTo:nil];
            [NSLayoutConstraint activateConstraints:@[
                [web.topAnchor constraintEqualToAnchor:paneHost.topAnchor], [web.bottomAnchor constraintEqualToAnchor:paneHost.bottomAnchor],
                [web.leadingAnchor constraintEqualToAnchor:paneHost.leadingAnchor], [web.trailingAnchor constraintEqualToAnchor:paneHost.trailingAnchor],
            ]];
            NSWindow *window = paneHost.window;
            NSResponder *focus = window.firstResponder;
            if (weak.superview || (focus != paneHost && focus != window) || ![DPActiveTabID(window) isEqual:returnID]) return;
            NSView *page = DPFindView(web, ^BOOL(NSView *view) { return DPIsKind(view, "RenderWidgetHostViewCocoa"); });
            if (page) [window makeFirstResponder:page];
        });
        CFRunLoopAddObserver(CFRunLoopGetMain(), beforeDraw, kCFRunLoopCommonModes);
        CFRelease(beforeDraw);
    }
    dispatch_async(dispatch_get_main_queue(), ^{ if (weak.superview && !weak.hidden) DPFocusBar(weak); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        // Only retry while Dia is still on the bar's own tab: refocusing an already-active tab steals focus from the bar, and any
        // other tab is one the user switched to meanwhile.
        NSString *active = DPActiveTabID(weak.host), *opened = DPTabID(weak.openedTab);
        if (!weak.superview || [active isEqual:DPTabID(weak.returnTab)] || (opened && ![active isEqual:opened])) return;
        DPFocusTab(weak.returnTab);
        dispatch_async(dispatch_get_main_queue(), ^{ if (weak.superview && !weak.hidden) DPFocusBar(weak); });
    });
}

// Match the new-tab bar's 21pt top inset and 16pt font when Dia resets ⌘L's 19pt inset.
static CGFloat DPStyleAsNewTab(NSView *panel) {
    NSView *bar = DPFindView(panel, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaCommandBar); });
    NSView *input = DPFindView(panel, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaCommandBarText); });
    NSTextView *text = (NSTextView *)DPFindView(input, ^BOOL(NSView *view) { return [view isKindOfClass:NSTextView.class]; });
    __strong NSFont **font = (__strong NSFont **)DPIvar(input, "font");
    double *top = DPIvar(bar, "layoutConfiguration");
    if (!text || !font || !top) return 0;
    CGFloat grown = 21 - *top;
    BOOL resizeText = text.font.pointSize != 16;
    if (!grown && !resizeText) return 0;
    if (resizeText) *font = text.font = [NSFont systemFontOfSize:16];
    *top = 21;
    bar.needsLayout = YES;
    return grown;
}

// Dia moves its bar from the centre to its place with animations of its own, and opens it inside any animation group; the bar stays put from its first frame.
static void DPStopMoving(NSView *panel) {
    CALayer *layer = panel.layer;
    for (NSString *key in layer.animationKeys) {
        NSString *path = [(CAPropertyAnimation *)[layer animationForKey:key] keyPath];
        if ([path hasPrefix:@"position"] || [path hasPrefix:@"bounds"] || [path isEqualToString:@"frame"]) [layer removeAnimationForKey:key];
    }
}

static void DPPanel_setFrame(NSView *self, SEL _cmd, NSRect frame);

static DPCommandBarOverlay *DPLiftBar(NSView *page, id tabBehind, BOOL inPlace) {
    NSWindow *window = page.window;
    NSView *content = window.contentView, *panel = DPFindView(page, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaAssistantPanel); });
    if (!DPCommandBar.on || !panel || !content || DPGet(page, &DPOverlayKey)) return nil;
    DPCommandBarOverlay *overlay = [[DPCommandBarOverlay alloc] initWithFrame:content.bounds];
    overlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    overlay.page = page;
    overlay.panel = panel;
    overlay.host = window;
    overlay.returnTab = tabBehind;
    overlay.inPlace = overlay.openingLayout = inPlace;
    [content addSubview:overlay positioned:NSWindowAbove relativeTo:nil];
    DPSet(page, &DPOverlayKey, overlay);
    DPSet(window, &DPOverlayKey, overlay);
    DPSet(panel, &DPHomeKey, panel.superview);
    [overlay addSubview:panel];
    NSMutableArray<NSView *> *shadows = [NSMutableArray array];
    for (NSView *view in panel.subviews)
        if (DPIsKind(view, DPDiaShadowView) && view.hidden) {
            view.hidden = NO;
            [shadows addObject:view];
        }
    overlay.shownShadows = shadows;
    DPShowShade(overlay);
    NSRect frame = panel.frame;
    // The native panel's frame hook resolves its final size and position.
    BOOL hooked = inPlace && DPIsHooked(panel.class, @selector(setFrame:), (IMP)DPPanel_setFrame);
    if (!hooked)
        frame = [overlay frameForPanelSize:frame.size];
    panel.frame = frame;
    if (inPlace && !hooked) DPStopMoving(panel);
    DPHidePage(page, YES);
    if (!inPlace) DPFocusBar(overlay);
    overlay.keyMonitor = DPWatchKeys(overlay);
    if (!inPlace) DPNoteBarStart(overlay);
    return overlay;
}

static void DPCaughtUpSoon(NSWindow *window) {
    __weak NSWindow *weak = window;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ DPDiaCaughtUp(weak); });
}

static void DPHoldBarTab(DPCommandBarOverlay *overlay) {
    NSWindow *window = overlay.host;
    NSString *openedID = DPTabID(overlay.openedTab);
    BOOL overBlank = overlay.overBlank;
    if (overlay.returnTab) {
        DPHideTabRow(openedID, window);
        DPStandInFor(window, openedID);
        DPNoteSpare(openedID, YES);
        DPNoteOpenTab(openedID, YES);
    } else if (overBlank && DPParksTab(openedID)) {
        DPFreezeLists(window);
        DPParkTab(openedID, NO);
        DPStandInFor(window, openedID);
    } else if (!overBlank && DPHiding() && !DPHasStrip(window)) {
        DPHideTabRow(openedID, window);
        DPStandInFor(window, openedID);
        DPNoteOpenTab(openedID, YES);
    } else DPStopExpecting();
}

// A new tab can open before Dia has named it, and its row can't be hidden by a name it hasn't got.
static void DPHoldBarTabOnceNamed(DPCommandBarOverlay *overlay, int checks) {
    if (!checks) return;
    __weak DPCommandBarOverlay *weak = overlay;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (!weak.host) return;
        if (DPTabID(weak.openedTab)) DPHoldBarTab(weak);
        else DPHoldBarTabOnceNamed(weak, checks - 1);
    });
}

static void DPPresentCommandBar(NSView *page, BOOL overBlank);

// Dia can mount the new tab page a moment before the bar's panel arrives in it.
static void DPPresentWhenBuilt(NSView *page, BOOL overBlank, int checks) {
    if (!checks) return;
    __weak NSView *weak = page;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        NSView *page = weak;
        if (!DPCommandBar.on || !page.window || DPGet(page, &DPOverlayKey) || DPGet(page, &DPOwnBarKey) || DPGet(page, &DPBlankKey)) return;
        if (DPFindView(page, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaAssistantPanel); })) DPPresentCommandBar(page, overBlank);
        else DPPresentWhenBuilt(page, overBlank, checks - 1);
    });
}

static void DPPresentCommandBar(NSView *page, BOOL overBlank) {
    NSWindow *window = page.window;
    DPCaughtUpSoon(window);
    DPCloseCommandBarPopover(window);
    id scriptWindow = DPScriptWindow(window), openedTab = DPValueForKey(scriptWindow, @"activeTab");
    NSString *openedID = DPTabID(openedTab), *returnID = DPPreviousTabID(window);
    NSArray *recent = DPGet(window, &DPRecentKey);
    if (![recent.lastObject isEqual:openedID]) returnID = recent.lastObject;
    id returnTab = overBlank || !returnID ? nil : DPScriptTabIn(scriptWindow, returnID);
    NSMutableSet *kept = DPKeptTabs(window);
    BOOL hasPage = openedID && !overBlank && (DPHasURL(openedTab) || [kept containsObject:openedID]);
    BOOL returnsToPage = returnTab && [kept containsObject:returnID] && !DPHasURL(returnTab);
    // Keep Dia's own page for tabs with history or splits, since returning mid-switch to a split crashes Dia.
    if (hasPage || returnsToPage || DPInSplit(page) || (!overBlank && [(NSSet *)DPGet(window, &DPSplitKey) containsObject:returnID])) {
        if (openedID) [kept addObject:openedID];
        DPStopExpecting();
        return (void)DPSet(page, &DPOwnBarKey, @YES);
    }
    DPCommandBarOverlay *overlay = openedTab ? DPLiftBar(page, returnTab, NO) : nil;
    if (!overlay) {
        DPStopExpecting();
        return DPPresentWhenBuilt(page, overBlank, 8);
    }
    DPBarAppear(overlay);
    if (overBlank) {
        [DPBlanks(window) removeObject:openedID];
        DPSet(page, &DPBlankKey, nil);
    }
    NSTextView *text = DPBarText(overlay);
    NSString *left = DPCommandBarKeepText.on ? DPGet(window, &DPLeftTextKey) : nil;
    DPSet(window, &DPLeftTextKey, nil);
    if (overBlank || left.length) [text insertText:left ?: @"" replacementRange:NSMakeRange(0, text.string.length)];
    if (left.length) [text selectAll:nil];
    overlay.overBlank = overBlank;
    overlay.openedTab = openedTab;
    overlay.startURL = DPValueForKey(openedTab, @"URL");
    DPNoteBarStart(overlay);
    DPSet(overlay, &DPLayoutKey, @(DPHasStrip(window)));
    DPHoldBarTab(overlay);
    if (!openedID) DPHoldBarTabOnceNamed(overlay, 10);
    DPWatch(overlay);
    if (!overlay.returnTab) return DPParkIfSpare(overlay);
    __weak DPCommandBarOverlay *weak = overlay;
    // Defer DPGoBack past Dia's tab switch (calling it inline crashes) inside a transaction to hide the flash.
    [CATransaction begin];
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        @try { if (weak.superview) { DPGoBack(weak); DPParkIfSpare(weak); } } @finally { [CATransaction commit]; }
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

void DPWatch(DPCommandBarOverlay *overlay) {
    __weak DPCommandBarOverlay *weak = overlay;
    [overlay.watch invalidate];
    overlay.watch = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
        if (weak) DPWatchNewTab(weak, nil); else [timer invalidate];
    }];
}

static BOOL DPOpenOverBlank(NSWindow *window) {
    NSSet *blanks = DPGet(window, &DPBlankKey);
    if (!DPCommandBar.on || !blanks.count || ![blanks containsObject:DPActiveTabID(window)]) return NO;
    NSView *page = DPBlankPage(window);
    if (page) DPPresentCommandBar(page, YES);
    return page != nil;
}

static void DPCloseLeftBlank(NSWindow *window) {
    NSMutableSet<NSString *> *blanks = DPGet(window, &DPBlankKey);
    if (!window || !blanks.count || DPGet(window, &DPOverlayKey)) return;
    NSString *previous = DPPreviousTabID(window), *latest = [DPGet(window, &DPRecentKey) lastObject];
    id scriptWindow = [blanks containsObject:previous] && ![blanks containsObject:latest] ? DPScriptWindow(window) : nil;
    id blank = DPScriptTabIn(scriptWindow, previous);
    if (!blank || !DPScriptTabIn(scriptWindow, latest)) return;
    [blanks removeObject:previous];
    DPShowTabRow(previous, YES);
    if (!DPHasURL(blank)) DPCloseTab(blank);
}

static void DPLayoutWithoutAnimation(void (^layout)(void)) {
    [NSAnimationContext beginGrouping];
    NSAnimationContext.currentContext.duration = 0;
    NSAnimationContext.currentContext.allowsImplicitAnimation = NO;
    DPWithoutAnimation(layout);
    [NSAnimationContext endGrouping];
}

static void DPPanel_setFrame(NSView *self, SEL _cmd, NSRect frame) {
    if (![self.superview isKindOfClass:DPCommandBarOverlay.class]) return DPCallOriginal(DPPanel_setFrame, self, frame);
    DPCommandBarOverlay *overlay = (DPCommandBarOverlay *)self.superview;
    DPLayoutWithoutAnimation(^{
        NSSize size = frame.size;
        if (DPIsKind(overlay.page, DPDiaPopover)) {
            size.height = DPFullHeight(self, size.height) + DPStyleAsNewTab(self);
            overlay.sizedAt = CACurrentMediaTime();
        }
        DPCallOriginal(DPPanel_setFrame, self, [overlay frameForPanelSize:size]);
    });
    DPStopMoving(self);
}

static DPCommandBarOverlay *DPOverlayAbove(NSView *view) {
    while (view && ![view isKindOfClass:DPCommandBarOverlay.class]) view = view.superview;
    return (DPCommandBarOverlay *)view;
}

static void DPSuggestions_invalidateIntrinsicContentSize(NSView *self, SEL _cmd) {
    DPCallOriginal(DPSuggestions_invalidateIntrinsicContentSize, self);
    if (!DPCommandBar.on) return;
    DPCommandBarOverlay *overlay = DPOverlayAbove(self);
    if (!overlay || DPIsKind(overlay.page, DPDiaPopover)) return;
    __weak NSView *suggestions = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (suggestions.intrinsicContentSize.height >= 0) DPFitPanel(overlay, suggestions);
    });
}

static void DPCapability_mouseDown(NSView *self, SEL _cmd, NSEvent *event) {
    if (!DPCommandBar.on) return DPCallOriginal(DPCapability_mouseDown, self, event);
    DPCommandBarOverlay *overlay = DPOverlayAbove(self);
    if (!overlay.inPlace && !overlay.returnTab) return DPCallOriginal(DPCapability_mouseDown, self, event);
    DPFocusBar(overlay);
    [DPBarText(overlay) insertText:@"@" replacementRange:DPBarText(overlay).selectedRange];
}

static BOOL DPCloseStoodIn(NSWindow *window) {
    DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
    if (!DPHidesTab(DPTabID(overlay.openedTab))) return NO;
    if (!(NSEvent.pressedMouseButtons & 1)) return DPCancelCommandBar(overlay), YES;
    __weak DPCommandBarOverlay *weak = overlay;
    __block id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseUp handler:^NSEvent *(NSEvent *event) {
        if (monitor) [NSEvent removeMonitor:monitor];
        monitor = nil;
        if (weak.host) DPCancelCommandBar(weak);
        return event;
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!monitor) return;
        [NSEvent removeMonitor:monitor];
        monitor = nil;
    });
    return YES;
}

// A click the bar takes never reaches AutoPip's hooks underneath, so it holds PiP itself.
static BOOL DPClickedNewTab(NSWindow *window) {
    if (!DPCommandBar.on) return NO;
    BOOL taken = DPCloseStoodIn(window);
    if (!taken) {
        DPSet(window, &DPClosedAtKey, nil);
        DPNotMakingSpare();
        DPNoteFrontTab(window);
        taken = DPShowSpare(window) || DPOpenOverBlank(window);
    }
    if (taken) DPHoldAutoPip();
    else DPExpectNewTab(window);
    return taken;
}

static void DPNewTabButton_mouseDown(NSView *self, SEL _cmd, NSEvent *event) {
    if (DPClickedNewTab(self.window)) return;
    DPHoldAutoPip();
    DPCallOriginal(DPNewTabButton_mouseDown, self, event);
}

static void DPPlusButton_mouseDown(NSView *self, SEL _cmd, NSEvent *event) {
    if (!DPIsKind(self.superview, DPDiaTabStripTabs) || !DPClickedNewTab(self.window)) DPCallOriginal(DPPlusButton_mouseDown, self, event);
}

static void DPTabList_backgroundDoubleClick(NSView *self, SEL _cmd, id gesture) {
    if (DPOverPinnedHeader(self, gesture) || !DPClickedNewTab(self.window))
        DPCallOriginal(DPTabList_backgroundDoubleClick, self, gesture);
}

static BOOL DPToolbarShowing(NSWindow *window);

static BOOL DPResponderInSidePanel(id responder) {
    if (![responder isKindOfClass:NSView.class]) return NO;
    for (NSView *view = responder; view; view = view.superview) {
        if (DPIsKind(view, DPDiaAssistantPanel) || DPIsKind(view, DPDiaChatHeader)) return YES;
        if (DPIsKind(view, DPDiaPopover) && DPIsFloatingChat(view)) return YES;
        if ([NSStringFromClass(view.class) containsString:@"ExtensionSidePanel"]) return YES;
    }
    return NO;
}

static BOOL DPTypingElsewhere(NSWindow *window) {
    NSResponder *responder = window.firstResponder;
    if (![responder isKindOfClass:NSView.class]) return NO;
    NSView *view = (NSView *)responder, *blank = DPBlankPage(window);
    if (blank && [view isDescendantOf:blank]) return NO;
    if ([view isKindOfClass:NSText.class] || DPResponderInSidePanel(view)) return YES;
    NSView *peek = DPVisiblePeek(window);
    return peek && [view isDescendantOf:peek];
}

static BOOL DPVisiblePeekTakesCommandL(NSWindow *window) {
    if (DPResponderInSidePanel(window.firstResponder)) return NO;
    NSView *peek = DPVisiblePeek(window);
    if (!peek) return NO;
    SEL closingSel = NSSelectorFromString(@"closing"), toolbarSel = NSSelectorFromString(@"toolbar");
    if ([peek respondsToSelector:closingSel] && ((BOOL (*)(id, SEL))objc_msgSend)(peek, closingSel)) return NO;
    return [peek respondsToSelector:toolbarSel] && ((id (*)(id, SEL))objc_msgSend)(peek, toolbarSel) != nil;
}

// Give the page one pending momentum update on either side of Dia's synchronous
// open action. Never skip past a key, click or a new scroll gesture.
static void DPContinueMomentum(NSWindow *window) {
    NSEvent *next = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantPast inMode:NSEventTrackingRunLoopMode dequeue:NO];
    if (next.type != NSEventTypeScrollWheel || next.momentumPhase != NSEventPhaseChanged || next.window != window) return;
    NSEvent *scroll = [NSApp nextEventMatchingMask:NSEventMaskScrollWheel untilDate:NSDate.distantPast inMode:NSEventTrackingRunLoopMode dequeue:YES];
    if (scroll) [NSApp sendEvent:scroll];
}

static BOOL DPTryOpeningInPlace(NSWindow *window) {
    NSMenuItem *address = DPMainMenuItem(@"Open Command Bar");
    if (!address.action || !DPBeginBarNavigation(window)) return NO;
    DPContinueMomentum(window);
    DPOpeningInPlace = window;
    BOOL sent = [NSApp sendAction:address.action to:address.target from:address];
    DPOpeningInPlace = nil;
    DPContinueMomentum(window);
    DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
    NSTextView *field = overlay.inPlace ? DPBarText(overlay) : nil;
    if (!sent || !overlay.inPlace || !field) {
        DPEndBarNavigation(window, NO);
        if (overlay.inPlace) DPCancelCommandBar(overlay);
        return NO;
    }
    if (window.firstResponder != field) [window makeFirstResponder:field];
    NSString *text = DPCommandBarKeepText.on ? DPGet(window, &DPLeftTextKey) : nil;
    DPSet(window, &DPLeftTextKey, nil);
    if (field.string.length || text.length) {
        [field insertText:text ?: @"" replacementRange:NSMakeRange(0, field.string.length)];
        field.selectedRange = NSMakeRange(0, field.string.length);
    }
    return YES;
}

static NSEvent *DPCommandBarKey(NSEvent *event) {
    NSWindow *window = event.window;
    if (!DPCommandBar.on || !DPIsKind(window, DPDiaWindow) || window.attachedSheet) return event;
    NSEventModifierFlags mods = event.modifierFlags;
    BOOL hasShortcutMod = (mods & DPTriggerMods) != 0;
    if (hasShortcutMod && DPIsShortcut(event, @"Close Tab")) DPSet(window, &DPClosedAtKey, @(NSProcessInfo.processInfo.systemUptime));
    NSSet *blanks = DPGet(window, &DPBlankKey);
    if (blanks.count && DPHiding() && !(mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl))
        && !DPGet(window, &DPOverlayKey) && event.characters.length) {
        unichar ch = [event.characters characterAtIndex:0];
        if (ch >= 0x20 && ch != 0x7f && [blanks containsObject:DPActiveTabID(window)] && !DPTypingElsewhere(window)) {
            DPOpenOverBlank(window);
            return event;
        }
    }
    if (!hasShortcutMod) return event;
    BOOL newTab = DPIsShortcut(event, @"New Tab");
    if (!(newTab || DPIsShortcut(event, @"Open Command Bar"))) return event;
    DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
    if (!newTab && !overlay && DPVisiblePeekTakesCommandL(window)) return event;
    DPSet(window, &DPClosedAtKey, nil);
    DPNotMakingSpare();
    if (event.isARepeat) {
        if (overlay) DPFocusBar(overlay);
        return nil;
    }
    if (DPWaitForDia(window, event, newTab)) return nil;
    if (overlay.inPlace) {
        DPCancelCommandBar(overlay);
        if (newTab) return nil;
        return DPToolbarShowing(window) ? event : DPHandToDia(window, event, NO);
    }
    if (newTab && !overlay && !DPSpareIn(window) && !DPVisiblePeek(window)
        && !DPResponderInSidePanel(window.firstResponder) && DPTryOpeningInPlace(window)) return nil;
    if (newTab) DPNoteFrontTab(window);
    if (newTab && DPIsKind(overlay.page, DPDiaPopover) && !DPSpareIn(window)) {
        DPExpectNewTab(window);
        return DPHandToDia(window, event, newTab);
    }
    if (overlay && !newTab && overlay.openedTab) {
        DPHandOver(overlay);
        return DPToolbarShowing(window) ? event : DPHandToDia(window, event, newTab);
    }
    if (overlay) {
        DPCancelCommandBar(overlay);
        if (newTab == (overlay.openedTab != nil)) return nil;
    }
    if ((newTab && DPShowSpare(window)) || DPOpenOverBlank(window)) return nil;
    if (newTab) DPExpectNewTab(window);
    return newTab || !DPToolbarShowing(window) ? DPHandToDia(window, event, newTab) : event;
}

static BOOL DPToolbarShowing(NSWindow *window) {
    return DPFindView(window.contentView, ^BOOL(NSView *view) {
        return DPIsKind(view, DPDiaToolbar) && !view.isHiddenOrHasHiddenAncestor && view.alphaValue > 0;
    }) != nil;
}

static void DPRemoveDiaAnimations(CALayer *layer) {
    for (NSString *key in layer.animationKeys) if (![key hasPrefix:@"dp."]) [layer removeAnimationForKey:key];
    for (CALayer *sublayer in layer.sublayers) DPRemoveDiaAnimations(sublayer);
}

static void DPShowWhenBuilt(DPCommandBarOverlay *overlay) {
    overlay.alphaValue = overlay.shade.alphaValue = 0;
    CFTimeInterval opened = CACurrentMediaTime();
    __weak DPCommandBarOverlay *weak = overlay;
    NSTimer *check = [NSTimer timerWithTimeInterval:1.0 / 120 repeats:YES block:^(NSTimer *timer) {
        DPCommandBarOverlay *overlay = weak;
        if (!overlay.host || !DPCommandBar.on) return [timer invalidate];
        NSView *toolbar = DPFindView(overlay.panel, ^BOOL(NSView *view) { return DPIsKind(view, DPDiaCommandBarToolbar); });
        CFTimeInterval now = CACurrentMediaTime();
        if (!(toolbar.alphaValue == 1 && now - overlay.sizedAt > 0.02) && now - opened < 0.5) return;
        [timer invalidate];
        DPRemoveDiaAnimations(overlay.panel.layer);
        DPBarAppear(overlay);
        overlay.alphaValue = overlay.shade.alphaValue = 1;
        DPFinishHandOver(overlay.host);
        DPDiaCaughtUp(overlay.host);
    }];
    [NSRunLoop.mainRunLoop addTimer:check forMode:NSRunLoopCommonModes];
}

// Route clicks inside the lifted bar back to the hidden popover so Dia doesn't dismiss ⌘L.
static NSView *DPPopover_hitTest(NSView *self, SEL _cmd, NSPoint point) {
    if (DPCommandBar.on) {
        DPCommandBarOverlay *overlay = DPGet(self, &DPOverlayKey);
        if (overlay.panel && !overlay.passingThrough) {
            NSRect bar = [self.superview convertRect:overlay.panel.bounds fromView:overlay.panel];
            if (NSPointInRect(point, bar)) return self;
        }
    }
    return DPCallOriginal(DPPopover_hitTest, self, point);
}

static void DPPopover_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPPopover_viewDidMoveToWindow, self);
    DPCommandBarOverlay *overlay = DPGet(self, &DPOverlayKey);
    if (overlay) return (void)DPDismissCommandBar(overlay);
    NSWindow *window = self.window;
    BOOL inPlace = window && window == DPOpeningInPlace;
    if (!DPCommandBar.on || !window || (!inPlace && DPToolbarShowing(window)) || DPIsFloatingChat(self)) return;
    overlay = DPLiftBar(self, inPlace ? nil : DPValueForKey(DPScriptWindow(window), @"activeTab"), inPlace);
    if (inPlace) DPBarAppear(overlay);
    else if (overlay) DPShowWhenBuilt(overlay);
}

static void DPPopover_layoutSubtreeIfNeeded(NSView *self, SEL _cmd) {
    DPCommandBarOverlay *overlay = DPGet(self, &DPOverlayKey);
    if (!overlay.openingLayout || !NSAnimationContext.currentContext.allowsImplicitAnimation)
        return DPCallOriginal(DPPopover_layoutSubtreeIfNeeded, self);
    // Dia queues this animated layout after its open action has returned.
    overlay.openingLayout = NO;
    DPLayoutWithoutAnimation(^{
        DPCallOriginal(DPPopover_layoutSubtreeIfNeeded, self);
        DPRemoveDiaAnimations(overlay.panel.layer);
    });
}

static char DPPaneNoteGenKey;

static void DPNoteContentPane(NSWindow *window, BOOL inSplit) {
    if (!window || !DPCommandBar.on) return;
    id scriptWindow = DPScriptWindow(window);
    NSString *active = DPNoteActiveTab(window, scriptWindow, NULL);
    if (active && inSplit) [DPSplits(window) addObject:active];
    else if (active) [(NSMutableSet *)DPGet(window, &DPSplitKey) removeObject:active];
    DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
    if (overlay.openedTab) DPWatchNewTab(overlay, scriptWindow);
    NSSet *blanks = DPGet(window, &DPBlankKey);
    if (blanks.count && !overlay) {
        NSString *previous = DPPreviousTabID(window), *latest = [DPGet(window, &DPRecentKey) lastObject];
        if ([blanks containsObject:previous] && ![blanks containsObject:latest]
            && DPScriptTabIn(scriptWindow, previous) && DPScriptTabIn(scriptWindow, latest))
            dispatch_async(dispatch_get_main_queue(), ^{ DPCloseLeftBlank(window); });
    }
}

static void DPContentPane_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPContentPane_viewDidMoveToWindow, self);
    if (!DPCommandBar.on) return;
    NSWindow *window = self.window;
    if (!window) return;
    BOOL inSplit = DPInSplit(self);
    static BOOL inDia;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inDia = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"company.thebrowser.dia"]; });
    DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
    NSSet *blanks = DPGet(window, &DPBlankKey);
    NSString *latest = [DPGet(window, &DPRecentKey) lastObject];
    BOOL leavingBlank = blanks.count && latest && [blanks containsObject:latest];
    BOOL immediate = !inDia || !DPGet(window, &DPSeenKey) || overlay.openedTab || leavingBlank || inSplit;
    if (immediate) return DPNoteContentPane(window, inSplit);
    NSUInteger gen = [DPGet(window, &DPPaneNoteGenKey) unsignedIntegerValue] + 1;
    DPSet(window, &DPPaneNoteGenKey, @(gen));
    __weak NSWindow *weakWindow = window;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 600 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        NSWindow *w = weakWindow;
        if (!w || [DPGet(w, &DPPaneNoteGenKey) unsignedIntegerValue] != gen) return;
        DPNoteContentPane(w, NO);
    });
}

static void DPScheduleLayoutCheck(NSWindow *window) {
    if (!DPCommandBar.on || (!DPGet(window, &DPOverlayKey) && !DPSpareIn(window))) return;
    __weak NSWindow *weak = window;
    dispatch_async(dispatch_get_main_queue(), ^{ DPCloseOnNewLayout(weak); });
}

static void DPTabList_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPTabList_viewDidMoveToWindow, self);
    DPScheduleLayoutCheck(self.window);
    if (self.window && (DPHidingATab(self.window) || DPParkingAny())) DPRelayoutLists();
}

static void DPStrip_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPStrip_viewDidMoveToWindow, self);
    DPScheduleLayoutCheck(self.window);
}

static void DPNewTabPage_viewDidMoveToWindow(NSView *self, SEL _cmd) {
    DPCallOriginal(DPNewTabPage_viewDidMoveToWindow, self);
    NSWindow *window = self.window;
    if (!window || !DPCommandBar.on) return;
    DPClearScriptWindowCache();
    id scriptWindow = DPScriptWindow(window);
    BOOL seen;
    NSString *active = DPNoteActiveTab(window, scriptWindow, &seen);
    if (DPStepOverSpare(window) || DPAdoptSpare(window, self)) return;
    NSString *previous = DPPreviousTabID(window);
    NSMutableSet<NSString *> *blanks = DPGet(window, &DPBlankKey);
    DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
    if (overlay && [active isEqual:DPTabID(overlay.openedTab)]) {
        if (overlay.returnTab) dispatch_async(dispatch_get_main_queue(), ^{ if (overlay.host) DPFocusTab(overlay.returnTab); });
        return;
    }
    if (overlay.returnTab && [active isEqual:DPTabID(overlay.returnTab)] && ![blanks containsObject:active]) return (void)DPSet(self, &DPOwnBarKey, @YES);
    // Dia opens a closing last tab's replacement before removing it; returning to a closing tab crashes Dia.
    // A tab Dia still reports active after it left every space was closed under it, however it was closed.
    BOOL gone = seen && DPTabListing(scriptWindow, active) == 0;
    BOOL closing = gone || DPTakeStamp(window, &DPClosedAtKey) || DPIsShortcut(NSApp.currentEvent, @"Close Tab") || (previous && !DPScriptTabIn(scriptWindow, previous));
    BOOL wasBlank = [blanks containsObject:active];
    if (active && (wasBlank || closing)) {
        if (!wasBlank && (seen || gone || DPInSplit(self))) {
            [DPKeptTabs(window) addObject:active];
            DPSet(self, &DPOwnBarKey, @YES);
        } else DPMakeBlank(self, active, previous);
        if (overlay.returnTab && !DPScriptTabIn(scriptWindow, DPTabID(overlay.returnTab))) DPCancelCommandBar(overlay);
        return;
    }
    if (overlay) DPCancelCommandBar(overlay);
    if (DPTakeStamp(window, &DPNewGroupAtKey)) {
        DPStopExpecting();
        return (void)DPSet(self, &DPOwnBarKey, @YES);
    }
    id blank = [blanks containsObject:previous] ? DPScriptTabIn(scriptWindow, previous) : nil;
    if (blank) {
        [blanks removeObject:previous];
        DPShowTabRow(previous, YES);
        if (DPHasURL(blank)) blank = nil;
        else DPCloseTab(blank);
    }
    NSView *pane = self.superview;
    while (pane && !DPIsKind(pane, DPDiaContentPane)) pane = pane.superview;
    [pane layoutSubtreeIfNeeded];
    DPPresentCommandBar(self, blank != nil);
}

static void DPBarControls_layoutSubtreeIfNeeded(NSView *self, SEL _cmd) {
    // Dia lays out the toolbar again when it attaches the popover. Keep the
    // offscreen controls dirty so that pass can lay them out together.
    if (DPOpeningInPlace && !self.window
        && (DPIsKind(self, DPDiaCommandBarResponseGroup) || DPIsKind(self.superview, DPDiaCommandBarToolbar))) return;
    DPCallOriginal(DPBarControls_layoutSubtreeIfNeeded, self);
}

static id DPKeyMonitor;

static void DPWatchCommandBarKeys(BOOL on) {
    if (on == (DPKeyMonitor != nil)) return;
    if (!on) {
        [NSEvent removeMonitor:DPKeyMonitor];
        DPKeyMonitor = nil;
        return;
    }
    DPHook(DPDiaPopover, @selector(layoutSubtreeIfNeeded), (IMP)DPPopover_layoutSubtreeIfNeeded);
    Class responseGroup = objc_getClass(DPDiaCommandBarResponseGroup);
    if (responseGroup) {
        DPHookClass(responseGroup, @selector(layoutSubtreeIfNeeded), (IMP)DPBarControls_layoutSubtreeIfNeeded);
        DPHookClass(NSStackView.class, @selector(layoutSubtreeIfNeeded), (IMP)DPBarControls_layoutSubtreeIfNeeded);
    }
    DPKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) { return DPCommandBarKey(event); }];
}

static void DPApplyCommandBar(DPPatch *patch) {
    BOOL on = DPCommandBar.on;
    DPWatchCommandBarKeys(on);
    for (NSWindow *window in NSApp.windows) {
        if (!on) {
            DPEndBarNavigation(window, NO);
            for (NSString *blank in (NSSet *)DPGet(window, &DPBlankKey)) DPHideBlank(blank, NO, window);
            DPSet(window, &DPBlankKey, nil);
            DPDropSpare(window);
            DPClearCatchUp(window);
            DPFinishHandOver(window);
            // Nothing maintains the bar's tab bookkeeping while it is off, so start fresh when it comes back.
            DPSet(window, &DPSeenKey, nil);
            DPSet(window, &DPSeenSetKey, nil);
            DPSet(window, &DPKeptSetKey, nil);
            DPSet(window, &DPRecentKey, nil);
            DPSet(window, &DPSplitKey, nil);
            DPSet(window, &DPAnchorKey, nil);
        }
        DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
        if (!overlay) continue;
        if (on) {
            DPShowShade(overlay);
            overlay.needsLayout = YES;
            continue;
        }
        BOOL nowhereToGo = DPNowhereToGo(overlay);
        id tab = DPDismissCommandBar(overlay);
        if (tab && !nowhereToGo) DPCloseTab(tab);
    }
    if (!on) {
        DPCleanHideTab();
        DPUpdateSpareTimer();
        Class pageCls = objc_getClass(DPDiaNewTabPage);
        if (pageCls)
            for (NSWindow *window in NSApp.windows)
                DPFindView(window.contentView, ^BOOL(NSView *page) {
                    if ([page isKindOfClass:pageCls] && DPGet(page, &DPBlankKey)) {
                        DPSet(page, &DPBlankKey, nil);
                        DPHidePage(page, NO);
                    }
                    return NO;
                });
        return;
    }
    if (patch != &DPCommandBar) return;
    for (NSView *page in DPFindViews(DPDiaNewTabPage))
        if (!DPGet(page, &DPBlankKey) && !DPGet(page, &DPOverlayKey) && !DPGet(page, &DPOwnBarKey)) DPPresentCommandBar(page, NO);
}

static NSString *DPVerifyCommandBar(DPPatch *patch) {
    for (NSView *page in DPFindViews(DPDiaNewTabPage)) {
        DPCommandBarOverlay *overlay = DPGet(page, &DPOverlayKey);
        BOOL blank = DPGet(page, &DPBlankKey) != nil;
        if (blank && !page.hidden) return @"a blank tab shows its new tab page";
        if (DPCommandBar.on && !overlay && !blank && !DPGet(page, &DPOwnBarKey)) return @"a new tab page shows without the bar over it";
        if (overlay && overlay.panel.superview != overlay) return @"the bar isn't on the overlay";
    }
    for (NSWindow *window in NSApp.windows) {
        DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
        NSString *standIn = DPVerifyStandIn(window, DPTabID(overlay.openedTab));
        if (standIn) return standIn;
        if (!overlay) continue;
        if (!DPCommandBar.on) return @"the bar is still open";
        BOOL hasShadow = overlay.panel.shadow != nil;
        if (DPCommandBarShadow.on && !hasShadow) return @"the bar has no shadow";
        if (!DPCommandBarShadow.on && hasShadow) return @"the bar still has a shadow";
        if (overlay.superview != window.contentView) return @"the bar is outside the content view, where hovering can't highlight suggestions";
        NSString *active = DPActiveTabID(window);
        if (overlay.openedTab && active && ![active isEqual:DPTabID(overlay.openedTab)] && ![active isEqual:DPTabID(overlay.returnTab)])
            return @"the bar stays over a tab it wasn't opened for";
    }
    return nil;
}

static void DPTabContent_closeButtonClicked(NSView *self, SEL _cmd) {
    if (DPCommandBar.on && self.window) DPSet(self.window, &DPClosedAtKey, @(NSProcessInfo.processInfo.systemUptime));
    DPCallOriginal(DPTabContent_closeButtonClicked, self);
}

static void DPNoteMenuAction(NSNotification *note) {
    NSString *title = [note.userInfo[@"MenuItem"] title];
    NSWindow *window = DPIsKind(NSApp.keyWindow, DPDiaWindow) ? NSApp.keyWindow : NSApp.mainWindow;
    if (!DPCommandBar.on || !window) return;
    if ([title isEqualToString:@"New Tab"]) {
        DPSet(window, &DPClosedAtKey, nil);
        DPNoteFrontTab(window);
    }
    BOOL closes = [title hasPrefix:@"Close Tab"] || [title hasPrefix:@"Close Other Tabs"];
    const void *key = closes ? &DPClosedAtKey : [title hasPrefix:@"New Group"] ? &DPNewGroupAtKey : NULL;
    if (key) DPSet(window, key, @(NSProcessInfo.processInfo.systemUptime));
}

static void DPInstallCommandBar(void) {
    DPWatchCommandBarKeys(DPCommandBar.on);
    [NSNotificationCenter.defaultCenter addObserverForName:NSMenuWillSendActionNotification object:nil queue:nil usingBlock:^(NSNotification *note) { DPNoteMenuAction(note); }];
    [NSNotificationCenter.defaultCenter addObserverForName:NSWindowWillCloseNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        NSWindow *window = note.object;
        DPEndBarNavigation(window, NO);
        DPForgetSpare(window);
        DPClearCatchUp(window);
        DPCommandBarOverlay *old = DPTakeHandOver(window);
        if (old) DPDismiss(old, NO);
        DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
        if (!overlay) return;
        DPNoteOpenTab(DPTabID(overlay.openedTab), NO);
        DPDismiss(overlay, NO);
    }];
    DPInstallAutoPipHold();
    DPHook(DPDiaPopover, @selector(viewDidMoveToWindow), (IMP)DPPopover_viewDidMoveToWindow);
    DPHook(DPDiaPopover, @selector(hitTest:), (IMP)DPPopover_hitTest);
    DPHook(DPDiaNewTabButton, @selector(mouseDown:), (IMP)DPNewTabButton_mouseDown);
    DPHook(DPDiaTabSurfaceButton, @selector(mouseDown:), (IMP)DPPlusButton_mouseDown);
    DPHook(DPDiaWindow, @selector(makeFirstResponder:), (IMP)DPWindow_makeFirstResponder);
    DPHook(DPDiaTabList, @selector(handleBackgroundDoubleClick:), (IMP)DPTabList_backgroundDoubleClick);
    DPHook(DPDiaContentPane, @selector(viewDidMoveToWindow), (IMP)DPContentPane_viewDidMoveToWindow);
    DPHook(DPDiaTabList, @selector(viewDidMoveToWindow), (IMP)DPTabList_viewDidMoveToWindow);
    DPHook(DPDiaTabStripTabs, @selector(viewDidMoveToWindow), (IMP)DPStrip_viewDidMoveToWindow);
    DPHook(DPDiaNewTabPage, @selector(viewDidMoveToWindow), (IMP)DPNewTabPage_viewDidMoveToWindow);
    DPHook(DPDiaAssistantPanel, @selector(setFrame:), (IMP)DPPanel_setFrame);
    DPHook(DPDiaCommandBarSuggestions, @selector(invalidateIntrinsicContentSize), (IMP)DPSuggestions_invalidateIntrinsicContentSize);
    DPHook(DPDiaCapabilityButton, @selector(mouseDown:), (IMP)DPCapability_mouseDown);
    DPHook(DPDiaTabContentView, NSSelectorFromString(@"closeButtonClicked"), (IMP)DPTabContent_closeButtonClicked);
}

@interface DPCommandBarTuneRow : NSStackView <NSTextFieldDelegate>
@property(copy) NSString *key;
@property double scale;
@property NSSlider *slider;
@property NSTextField *field;
@end

@implementation DPCommandBarTuneRow

- (void)tune:(NSControl *)control {
    double shown = [control isKindOfClass:NSSwitch.class] ? ((NSSwitch *)control).state
                                                          : round(MIN(MAX(control.doubleValue, 0), self.slider.maxValue));
    self.slider.doubleValue = shown;
    self.field.doubleValue = shown;
    [DPSettingsDefaults() setDouble:shown / self.scale forKey:self.key];
    for (NSWindow *window in NSApp.windows) {
        DPCommandBarOverlay *overlay = DPGet(window, &DPOverlayKey);
        if (!overlay) continue;
        DPShowShade(overlay);
        overlay.needsLayout = YES;
    }
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    static NSDictionary<NSString *, NSNumber *> *steps;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        steps = @{ @"moveUp:" : @1, @"moveDown:" : @-1, @"moveUpAndModifySelection:" : @10, @"moveDownAndModifySelection:" : @-10 };
    });
    NSNumber *step = steps[NSStringFromSelector(command)];
    if (!step) return NO;
    self.field.doubleValue = textView.string.doubleValue + step.doubleValue;
    [self tune:self.field];
    [textView selectAll:nil];
    return YES;
}

@end

static DPCommandBarTuneRow *DPTuneRow(NSString *title, NSString *key, double scale, NSView *control) {
    NSTextField *label = [NSTextField labelWithString:title];
    [label setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    DPCommandBarTuneRow *row = [DPCommandBarTuneRow stackViewWithViews:@[ label, control ]];
    row.key = key;
    row.scale = scale;
    return row;
}

static NSView *DPSliderRow(NSString *title, NSString *key, double max, double scale, NSString *unit) {
    double shown = round(DPTuned(key) * scale);
    NSSlider *slider = [NSSlider sliderWithValue:shown minValue:0 maxValue:max target:nil action:@selector(tune:)];
    [slider setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSNumberFormatter *whole = [NSNumberFormatter new];
    whole.maximumFractionDigits = 0;
    NSTextField *field = [NSTextField textFieldWithString:@""];
    field.formatter = whole;
    field.doubleValue = shown;
    field.alignment = NSTextAlignmentRight;
    field.action = @selector(tune:);
    [field.widthAnchor constraintEqualToConstant:44].active = YES;
    NSStackView *controls = [NSStackView stackViewWithViews:@[ slider, field, [NSTextField labelWithString:unit] ]];

    DPCommandBarTuneRow *row = DPTuneRow(title, key, scale, controls);
    row.orientation = NSUserInterfaceLayoutOrientationVertical;
    row.alignment = NSLayoutAttributeLeading;
    [controls.widthAnchor constraintEqualToAnchor:row.widthAnchor].active = YES;
    row.slider = slider;
    row.field = field;
    slider.target = field.target = field.delegate = row;
    return row;
}

static NSView *DPSwitchRow(NSString *title, NSString *key) {
    NSSwitch *toggle = [NSSwitch new];
    toggle.state = DPTuned(key) ? NSControlStateValueOn : NSControlStateValueOff;
    toggle.action = @selector(tune:);
    DPCommandBarTuneRow *row = DPTuneRow(title, key, 1, toggle);
    row.distribution = NSStackViewDistributionFill;
    toggle.target = row;
    return row;
}

static NSArray<NSView *> *DPCommandBarRows(void) {
    return @[ DPSliderRow(@"Space Above Bar", DPHeightKey, 50, 100, @"%") ];
}

static NSArray<NSView *> *DPCommandBarBlurRows(void) {
    return @[ DPSliderRow(@"Blur Radius", DPBlurRadiusKey, 60, 1, @"pt"), DPSwitchRow(@"Blur Sidebar Too", DPBlurWindowKey) ];
}

static NSArray<NSView *> *DPCommandBarDarkenRows(void) {
    return @[ DPSliderRow(@"Darkness", DPDarknessKey, 80, 100, @"%") ];
}

static NSArray<NSView *> *DPCommandBarShadowRows(void) {
    return @[ DPSliderRow(@"Shadow Intensity", DPShadowIntensityKey, 80, 100, @"%") ];
}

static NSMenu *DPCommandBarPositions(void) {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Position"];
    for (NSArray *item in @[ @[ @"Like Spotlight", @"macos" ], @[ @"Center of Window", @"window" ], @[ @"Center of Page", @"page" ] ]) {
        NSMenuItem *entry = [[NSMenuItem alloc] initWithTitle:item[0] action:nil keyEquivalent:@""];
        entry.representedObject = item[1];
        [menu addItem:entry];
    }
    return menu;
}

DP_PATCH(DPCommandBar) {
    .key = @"commandBar",
    .order = 87,
    .title = @"Open New Tabs in Command Bar",
    .detail = @"Open new tabs as Dia’s command bar over the current page, like Arc. Choose a result to open it in a new tab, or press Escape or ⌘T again to go back.",
    .symbol = @"command.square.fill",
    .tint = @"systemOrangeColor",
    .section = @"Command Bar",
    .classes = DPClasses(DPDiaContentPane, DPDiaNewTabPage, DPDiaAssistantPanel, DPDiaCommandBarSuggestions),
    .choice = @"commandBarPosition",
    .defaultChoice = @"macos",
    .choices = DPCommandBarPositions,
    .settings = DPSettingList({DPSettingNumber, @"commandBarHeight", .defaultNumber = 0.3, .min = 0, .max = 0.5}),
    .rows = DPCommandBarRows,
    .install = DPInstallCommandBar,
    .apply = DPApplyCommandBar,
    .verify = DPVerifyCommandBar,
};

DP_PATCH(DPCommandBarBlur) {
    .key = @"commandBarBlur",
    .defaultOn = YES,
    .order = 94,
    .title = @"Blur Page Behind",
    .detail = @"Blur the page behind the command bar.",
    .symbol = @"aqi.medium",
    .tint = @"systemOrangeColor",
    .requires = @"commandBar",
    .section = @"Appearance",
    .settings = DPSettingList({DPSettingNumber, @"commandBarBlurRadius", .defaultNumber = 4, .min = 0, .max = 60},
                              {DPSettingBool, @"commandBarBlurWindow", .defaultBool = NO}),
    .rows = DPCommandBarBlurRows,
    .apply = DPApplyCommandBar,
};

DP_PATCH(DPCommandBarDarken) {
    .key = @"commandBarDarken",
    .defaultOn = YES,
    .order = 95,
    .title = @"Darken Page Behind",
    .detail = @"Darken the page behind the command bar.",
    .symbol = @"moon.fill",
    .tint = @"systemOrangeColor",
    .requires = @"commandBar",
    .section = @"Appearance",
    .settings = DPSettingList({DPSettingNumber, @"commandBarDarkness", .defaultNumber = 0.24, .min = 0, .max = 0.8}),
    .rows = DPCommandBarDarkenRows,
    .apply = DPApplyCommandBar,
};

DP_PATCH(DPCommandBarShadow) {
    .key = @"commandBarShadow",
    .defaultOn = YES,
    .order = 96,
    .title = @"Shadow Behind Bar",
    .detail = @"Add a shadow behind the command bar so it stands out when Blur and Darken are off, like Arc.",
    .symbol = @"shadow rectangle.fill.on.rectangle.fill",
    .tint = @"systemOrangeColor",
    .requires = @"commandBar",
    .section = @"Appearance",
    .settings = DPSettingList({DPSettingNumber, @"commandBarShadowIntensity", .defaultNumber = 0.3, .min = 0, .max = 0.8}),
    .rows = DPCommandBarShadowRows,
    .apply = DPApplyCommandBar,
};

DP_PATCH(DPCommandBarInteractive) {
    .key = @"commandBarInteractive",
    .defaultOn = YES,
    .order = 92,
    .title = @"Scroll Page Behind",
    .detail = @"Scroll the page behind the command bar while it’s open, like Arc. The pointer doesn’t highlight it, and clicking outside closes the bar without clicking the page.",
    .symbol = @"cursorarrow.rays",
    .tint = @"systemOrangeColor",
    .requires = @"commandBar",
    .section = @"Behavior",
    .apply = DPApplyCommandBar,
};

DP_PATCH(DPCommandBarKeepText) {
    .key = @"commandBarKeepText",
    .order = 93,
    .title = @"Remember What You Typed",
    .detail = @"Bring back what you typed when you open the bar again after Escape, selected so you can carry on or type over it.",
    .symbol = @"text.cursor",
    .tint = @"systemOrangeColor",
    .requires = @"commandBar",
    .section = @"Behavior",
};
