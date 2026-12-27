#import "SiteSearch.h"
#import "Patches/CompactCommandBar/CompactCommandBar.h"

static char DPHintPillKey, DPSiteBarKey, DPSubmittingKey, DPFocusWatchKey;

static NSView *DPAncestor(NSView *view, const char *className) {
    while (view && !DPIsKind(view, className)) view = view.superview;
    return view;
}

static DPSiteBar *DPSiteBarOver(NSTextView *text) { return DPGet(text, &DPSiteBarKey); }

// What Dia completes an address with is selected after what was typed.
static NSString *DPTypedText(NSTextView *text) {
    NSRange selected = text.selectedRange;
    BOOL completed = selected.length && selected.location && NSMaxRange(selected) == text.string.length;
    return completed ? [text.string substringToIndex:selected.location] : [text.string copy];
}

static DPSite *DPOfferedSite(NSTextView *text) {
    if (!DPSiteSearch.on || text.hasMarkedText || DPSiteBarOver(text) || !DPOnCommandBarSurface(text)) return nil;
    return DPSiteMatching(DPTypedText(text));
}

static void DPReplaceText(NSTextView *text, NSString *string) {
    [text insertText:string replacementRange:NSMakeRange(0, text.string.length)];
}

#pragma mark Searching a site

static void DPRemoveSiteBar(NSTextView *text) {
    DPSiteBar *bar = DPSiteBarOver(text);
    DPSet(text, &DPSiteBarKey, nil);
    DPSet(text, &DPSubmittingKey, nil);
    DPSet(text, &DPFocusWatchKey, nil);
    [bar removeFromSuperview];
}

static NSString *DPSelectedSuggestion(NSTextView *text) {
    NSView *suggestions = DPCommandBarPart(DPAncestor(text, DPDiaCommandBar), DPDiaCommandBarSuggestions);
    NSTableView *table = (NSTableView *)DPFindView(suggestions, ^BOOL(NSView *view) { return [view isKindOfClass:NSTableView.class]; });
    if (table.selectedRow < 0) return @"";
    NSMutableString *shown = [NSMutableString new];
    DPFindView([table rowViewAtRow:table.selectedRow makeIfNecessary:NO], ^BOOL(NSView *view) {
        if ([view isKindOfClass:NSTextField.class]) [shown appendString:((NSTextField *)view).stringValue];
        return NO;
    });
    return shown;
}

static BOOL DPSuggestsHost(NSTextView *text, NSURL *url) {
    NSString *host = [url.host hasPrefix:@"www."] ? [url.host substringFromIndex:4] : url.host;
    return [DPSelectedSuggestion(text) containsString:host];
}

static void DPPressReturn(NSWindow *window) {
    for (NSNumber *type in @[ @(NSEventTypeKeyDown), @(NSEventTypeKeyUp) ])
        [NSApp postEvent:[NSEvent keyEventWithType:type.unsignedIntegerValue location:NSZeroPoint modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                      windowNumber:window.windowNumber context:nil characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36]
                 atStart:NO];
}

// Return opens the suggestion Dia has selected, which trails what's in its field by a few frames.
static void DPReturnOnceSuggested(NSTextView *text, NSURL *url, int tries) {
    if (!text.window || !DPSiteBarOver(text)) return;
    __weak NSTextView *weakText = text;
    if (tries && !DPSuggestsHost(text, url))
        return dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 16 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ DPReturnOnceSuggested(weakText, url, tries - 1); });
    DPPressReturn(text.window);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ DPRemoveSiteBar(weakText); });
}

static void DPSubmit(NSTextView *text, NSString *query) {
    if (DPGet(text, &DPSubmittingKey)) return;
    NSURL *url = DPSiteSearchURL(DPSiteBarOver(text).site, query);
    DPSet(text, &DPSubmittingKey, @YES);
    [text.window makeFirstResponder:text];
    DPReplaceText(text, url.absoluteString);
    DPReturnOnceSuggested(text, url, 60);
}

static void DPGoBackToDia(NSTextView *text, NSString *typed) {
    NSWindow *window = text.window;
    DPRemoveSiteBar(text);
    [window makeFirstResponder:text];
    DPReplaceText(text, typed);
}

// Dia keeps the bar for the next time it opens and then focuses its own field, so that's when a search left behind ends.
@interface DPFocusWatch : NSObject
@end

@implementation DPFocusWatch {
    NSWindow *_window;
    __weak NSTextView *_text;
}

- (instancetype)initWithText:(NSTextView *)text {
    if (!(self = [super init])) return nil;
    _text = text;
    _window = text.window;
    [_window addObserver:self forKeyPath:@"firstResponder" options:0 context:nil];
    return self;
}

- (void)dealloc { [_window removeObserver:self forKeyPath:@"firstResponder"]; }

- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    NSTextView *text = _text;
    if (_window.firstResponder != text || DPGet(text, &DPSubmittingKey)) return;
    dispatch_async(dispatch_get_main_queue(), ^{ DPRemoveSiteBar(text); });
}

@end

static NSView *DPCardAround(NSView *view) {
    NSView *commandBar = DPAncestor(view, DPDiaCommandBar);
    for (NSView *card = commandBar; card; card = card.superview) if (card.layer.cornerRadius >= 10) return card;
    return commandBar;
}

static void DPSearchSite(NSTextView *text, DPSite *site) {
    NSView *card = DPCardAround(text), *input = DPAncestor(text, DPDiaCommandBarInput);
    if (!card || !input) return;
    NSString *typed = DPTypedText(text);
    DPSiteBar *bar = [[DPSiteBar alloc] initWithSite:site];
    bar.rowMiddle = NSMidY([card convertRect:input.bounds fromView:input]);
    bar.frame = card.bounds;
    __weak NSTextView *weakText = text;
    __weak DPSiteBar *weakBar = bar;
    bar.submit = ^(NSString *query) { DPSubmit(weakText, query); };
    bar.leave = ^{ DPGoBackToDia(weakText, typed); };
    bar.cancel = ^{
        DPGoBackToDia(weakText, @"");
        [weakText doCommandBySelector:@selector(cancelOperation:)];
    };
    DPSet(text, &DPSiteBarKey, bar);
    [card addSubview:bar positioned:NSWindowAbove relativeTo:nil];
    DPReplaceText(text, @"");
    [text.window makeFirstResponder:bar.field];
    DPSet(text, &DPFocusWatchKey, [[DPFocusWatch alloc] initWithText:text]);
    DPLoadSiteIcon(site, text.window, ^(NSImage *icon) { weakBar.icon = icon; });
}

#pragma mark The hint

static void DPUpdateHint(NSTextView *text) {
    NSView *input = DPAncestor(text, DPDiaCommandBarInput), *container = DPAncestor(text, DPDiaCommandBarText);
    DPSite *site = input ? DPOfferedSite(text) : nil;
    DPSitePill *pill = DPGet(text, &DPHintPillKey);
    if (!site) return (void)(pill.hidden = YES);
    if (!pill) {
        pill = [DPSitePill new];
        pill.soft = YES;
        pill.glyph = [NSImage imageWithSystemSymbolName:@"arrow.right.to.line" accessibilityDescription:@"Tab"];
        __weak NSTextView *weakText = text;
        pill.action = ^{
            DPSite *offered = DPOfferedSite(weakText);
            if (offered) DPSearchSite(weakText, offered);
            DPUpdateHint(weakText);
        };
        DPSet(text, &DPHintPillKey, pill);
    }
    if (pill.superview != input) [input addSubview:pill positioned:NSWindowAbove relativeTo:nil];
    pill.hidden = NO;
    pill.color = site.color;
    pill.title = [@"Search " stringByAppendingString:site.name];
    NSSize size = pill.fittedSize;
    pill.frame = NSMakeRect(NSMaxX(container.frame) - size.width - 4, round(NSMidY(input.bounds) - size.height / 2), size.width, size.height);
}

static NSTextView *DPTextIn(NSView *container) {
    return (NSTextView *)DPFindView(container, ^BOOL(NSView *view) { return [view isKindOfClass:NSTextView.class]; });
}

#pragma mark Hooks

static BOOL DPContainer_command(NSView *self, SEL _cmd, NSTextView *text, SEL command) {
    DPSite *site = command == @selector(insertTab:) ? DPOfferedSite(text) : nil;
    if (!site) return DPCallOriginal(DPContainer_command, self, text, command);
    DPSearchSite(text, site);
    DPUpdateHint(text);
    return YES;
}

static void DPInput_layout(NSView *self, SEL _cmd) {
    DPCallOriginal(DPInput_layout, self);
    NSTextView *text = DPTextIn(DPCommandBarPart(self, DPDiaCommandBarText));
    if (text) DPUpdateHint(text);
}

void DPInstallSiteField(void) {
    DPHook(DPDiaCommandBarText, @selector(textView:doCommandBySelector:), (IMP)DPContainer_command);
    DPHook(DPDiaCommandBarInput, @selector(layout), (IMP)DPInput_layout);
    [NSNotificationCenter.defaultCenter addObserverForName:NSTextDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        NSTextView *text = note.object;
        if ([text isKindOfClass:NSTextView.class] && DPAncestor(text, DPDiaCommandBarText)) DPUpdateHint(text);
    }];
}

void DPApplySiteField(void) {
    for (NSView *container in DPFindAllViews(DPDiaCommandBarText)) {
        NSTextView *text = DPTextIn(container);
        if (!DPSiteSearch.on && DPSiteBarOver(text)) DPGoBackToDia(text, @"");
        DPUpdateHint(text);
    }
}
