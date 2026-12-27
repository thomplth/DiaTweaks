#import "SiteSearch.h"

@interface DPSiteBar () <NSTextFieldDelegate>
@end

@implementation DPSiteBar {
    DPSitePill *_chip, *_button;
}

- (instancetype)initWithSite:(DPSite *)site {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    _site = site;
    self.wantsLayer = YES;
    self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    _chip = [DPSitePill new];
    _chip.color = site.color;
    _chip.title = site.name;

    _field = [NSTextField textFieldWithString:@""];
    _field.bordered = _field.drawsBackground = NO;
    _field.focusRingType = NSFocusRingTypeNone;
    _field.font = [NSFont systemFontOfSize:16];
    _field.placeholderString = [NSString stringWithFormat:@"Search %@", site.name];
    _field.accessibilityLabel = _field.placeholderString;
    _field.cell.scrollable = YES;
    _field.delegate = self;

    _button = [DPSitePill new];
    _button.color = site.color;
    _button.title = @"Search";
    _button.glyph = [NSImage imageWithSystemSymbolName:@"return" accessibilityDescription:nil];
    __weak DPSiteBar *weakSelf = self;
    _button.action = ^{ [weakSelf submitQuery]; };

    for (NSView *view in @[ _chip, _field, _button ]) [self addSubview:view];
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }

- (void)updateLayer {
    self.layer.backgroundColor = [NSColor.textBackgroundColor blendedColorWithFraction:0.13 ofColor:self.site.color].CGColor;
    self.layer.borderColor = [self.site.color colorWithAlphaComponent:0.7].CGColor;
    self.layer.borderWidth = 1.5;
    self.layer.cornerRadius = self.superview.layer.cornerRadius;
    self.layer.cornerCurve = self.superview.layer.cornerCurve;
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    self.needsDisplay = YES;
}

- (void)setIcon:(NSImage *)icon {
    _icon = icon;
    _chip.icon = icon;
    self.needsLayout = YES;
}

- (void)layout {
    [super layout];
    NSSize chip = _chip.fittedSize, button = _button.fittedSize;
    CGFloat middle = MIN(self.rowMiddle, NSMidY(self.bounds)), height = ceil(_field.intrinsicContentSize.height);
    _chip.frame = NSMakeRect(16, round(middle - chip.height / 2), chip.width, chip.height);
    _button.frame = NSMakeRect(NSWidth(self.bounds) - button.width - 14, round(middle - button.height / 2), button.width, button.height);
    CGFloat left = NSMaxX(_chip.frame) + 8;
    _field.frame = NSMakeRect(left, round(middle - height / 2), MAX(0, NSMinX(_button.frame) - 10 - left), height);
}

// Dia's own bar is still underneath, so a click between the controls must not reach it.
- (void)mouseDown:(NSEvent *)event { [self.window makeFirstResponder:self.field]; }

- (void)submitQuery {
    if (self.submit) self.submit(self.field.stringValue);
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)text doCommandBySelector:(SEL)command {
    if (command == @selector(insertNewline:)) return [self submitQuery], YES;
    if (command == @selector(insertTab:) || command == @selector(insertBacktab:)) return YES;
    if (command == @selector(cancelOperation:)) return self.cancel ? self.cancel(), YES : NO;
    if (command == @selector(deleteBackward:) && !text.string.length) return self.leave ? self.leave(), YES : NO;
    return NO;
}

@end
