#import "SiteSearch.h"
#import "Patches/CompactCommandBar/CompactCommandBar.h"

static char DPHintKey, DPSiteBarKey, DPSubmittingKey;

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

static DPSiteBar *DPLetGoOfSiteBar(NSTextView *text) {
    DPSiteBar *bar = DPSiteBarOver(text);
    DPSet(text, &DPSiteBarKey, nil);
    DPSet(text, &DPSubmittingKey, nil);
    return bar;
}

static void DPRemoveSiteBar(NSTextView *text) { [DPLetGoOfSiteBar(text) removeFromSuperview]; }

static NSArray<NSString *> *DPSelectedSuggestion(NSTextView *text) {
    NSView *suggestions = DPCommandBarPart(DPAncestor(text, DPDiaCommandBar), DPDiaCommandBarSuggestions);
    NSTableView *table = (NSTableView *)DPFindView(suggestions, ^BOOL(NSView *view) { return [view isKindOfClass:NSTableView.class]; });
    NSMutableArray<NSString *> *shown = [NSMutableArray new];
    if (table.selectedRow < 0) return shown;
    DPFindView([table rowViewAtRow:table.selectedRow makeIfNecessary:NO], ^BOOL(NSView *view) {
        if ([view isKindOfClass:NSTextField.class]) [shown addObject:((NSTextField *)view).stringValue];
        return NO;
    });
    return shown;
}

static void DPPressReturn(NSWindow *window) {
    for (NSNumber *type in @[ @(NSEventTypeKeyUp), @(NSEventTypeKeyDown) ])
        [NSApp postEvent:[NSEvent keyEventWithType:type.unsignedIntegerValue location:NSZeroPoint modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                      windowNumber:window.windowNumber context:nil characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36]
                 atStart:YES];
}

static BOOL DPStillSubmitting(NSTextView *text, DPSiteBar *bar, NSURL *url) {
    return bar && DPSiteBarOver(text) == bar && bar.window.firstResponder == text && !bar.hiddenOrHasHiddenAncestor && [DPTypedText(text) isEqual:url.absoluteString];
}

static void DPAfter(NSTimeInterval seconds, void (^work)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), work);
}

static void DPAskAgain(NSTextView *text, DPSiteBar *bar) {
    if (!bar || DPSiteBarOver(text) != bar) return;
    if (!bar.window || bar.hiddenOrHasHiddenAncestor) return DPRemoveSiteBar(text);
    BOOL typing = bar.window.firstResponder == text;
    DPReplaceText(text, @"");
    if (typing) [bar.window makeFirstResponder:bar.field];
    DPSet(text, &DPSubmittingKey, nil);
}

// Return opens the suggestion Dia has selected, which trails what's in its field: pressed too early it opens an older
// one, and pressed after the bar has closed it reaches the page.
static void DPReturnOnceSuggested(NSTextView *text, DPSiteBar *bar, NSURL *url, NSTimeInterval left) {
    if (!DPStillSubmitting(text, bar, url)) return DPAskAgain(text, bar);
    __weak NSTextView *weakText = text;
    __weak DPSiteBar *weakBar = bar;
    if (DPSuggestionOpens(DPSelectedSuggestion(text), url)) {
        DPPressReturn(text.window);
        return DPAfter(1, ^{ if (weakBar && DPSiteBarOver(weakText) == weakBar) DPRemoveSiteBar(weakText); });
    }
    if (left <= 0) return DPAskAgain(text, bar);
    DPAfter(0.016, ^{ DPReturnOnceSuggested(weakText, weakBar, url, left - 0.016); });
}

static void DPSubmit(NSTextView *text, NSString *query) {
    DPSiteBar *bar = DPSiteBarOver(text);
    if (!bar || DPGet(text, &DPSubmittingKey)) return;
    NSURL *url = DPSiteSearchURL(bar.site, query);
    DPSet(text, &DPSubmittingKey, @YES);
    [text.window makeFirstResponder:text];
    DPReplaceText(text, url.absoluteString);
    DPReturnOnceSuggested(text, bar, url, 3);
}

static void DPGoBackToDia(NSTextView *text, NSString *typed) {
    DPSiteBar *bar = DPLetGoOfSiteBar(text);
    [text.window makeFirstResponder:text];
    DPReplaceText(text, typed);
    [bar leaveBehind];
}

// Dia keeps a closed bar for the next time it opens, so a search left in it has to go when it's hidden or Dia takes its
// field back.
static void DPEndLeftSearch(NSTextView *text, DPSiteBar *bar) {
    if (!text || DPSiteBarOver(text) != bar) return;
    BOOL gone = !bar.window || bar.hiddenOrHasHiddenAncestor, taken = bar.window.firstResponder == text && !DPGet(text, &DPSubmittingKey);
    if (gone || taken) DPRemoveSiteBar(text);
}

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
        DPRemoveSiteBar(weakText);
        [weakText.window makeFirstResponder:weakText];
        [weakText doCommandBySelector:@selector(cancelOperation:)];
    };
    DPSet(text, &DPSiteBarKey, bar);
    [card addSubview:bar positioned:NSWindowAbove relativeTo:nil];
    DPReplaceText(text, @"");
    [text.window makeFirstResponder:bar.field];
    bar.windowUpdated = ^{ DPEndLeftSearch(weakText, weakBar); };
    [bar enter];
}

#pragma mark The hint

static void DPUpdateHint(NSTextView *text) {
    NSView *input = DPAncestor(text, DPDiaCommandBarInput), *container = DPAncestor(text, DPDiaCommandBarText);
    DPSite *site = input ? DPOfferedSite(text) : nil;
    DPSiteHint *hint = DPGet(text, &DPHintKey);
    if (!site) return (void)(hint.hidden = YES);
    if (!hint) {
        hint = [DPSiteHint new];
        __weak NSTextView *weakText = text;
        hint.action = ^{
            DPSite *offered = DPOfferedSite(weakText);
            if (offered) DPSearchSite(weakText, offered);
            DPUpdateHint(weakText);
        };
        DPSet(text, &DPHintKey, hint);
    }
    hint.title = [NSString stringWithFormat:@"%@ %@", site.verb, site.name];
    CGFloat typed = [text.string sizeWithAttributes:@{NSFontAttributeName: text.font ?: [NSFont systemFontOfSize:16]}].width;
    NSSize size = hint.fittedSize;
    size.width = MIN(size.width, NSWidth(container.frame) - typed - 24);
    hint.hidden = size.width < 60;
    if (hint.superview != input) [input addSubview:hint positioned:NSWindowAbove relativeTo:nil];
    hint.frame = NSMakeRect(NSMaxX(container.frame) - size.width - 4, NSMidY(container.frame) - size.height / 2, size.width, size.height);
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
