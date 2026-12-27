#import "SiteSearch.h"
#import "Patches/CommandBar/BarMotion.h"

@interface DPSiteBar () <NSTextFieldDelegate>
@end

@implementation DPSiteBar {
    DPSitePill *_chip, *_button;
    NSImageView *_glass;
    __weak CALayer *_glow;
}

static const CGFloat DPChipHeight = 24, DPChipMaxWidth = 180, DPChipGap = 8, DPButtonHeight = 32, DPFieldMinWidth = 120;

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
    _field.placeholderString = [site.verb stringByAppendingString:@"…"];
    _field.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", site.verb, site.name];
    _field.cell.scrollable = YES;
    _field.delegate = self;

    _button = [DPSitePill new];
    _button.color = site.color;
    _button.title = site.verb;
    __weak DPSiteBar *weakSelf = self;
    _button.action = ^{ [weakSelf submitQuery]; };

    _glass = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:nil]];
    _glass.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium];
    _glass.contentTintColor = NSColor.secondaryLabelColor;

    for (NSView *view in @[ _glass, _chip, _field, _button ]) [self addSubview:view];
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }

- (NSColor *)washOf:(CGFloat)strength { return [NSColor.textBackgroundColor blendedColorWithFraction:strength ofColor:DPSolid(self.site.color)]; }

- (void)updateLayer {
    self.layer.backgroundColor = [self washOf:0.1].CGColor;
    self.layer.borderColor = [self.site.color colorWithAlphaComponent:0.5].CGColor;
    self.layer.borderWidth = 1;
    self.layer.cornerRadius = self.superview.layer.cornerRadius;
    self.layer.cornerCurve = self.superview.layer.cornerCurve;
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    self.needsDisplay = YES;
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center removeObserver:self name:NSWindowDidUpdateNotification object:nil];
    if (self.window) [center addObserver:self selector:@selector(windowDidUpdate:) name:NSWindowDidUpdateNotification object:self.window];
    [self windowDidUpdate:nil];
}

- (void)windowDidUpdate:(NSNotification *)note {
    if (self.windowUpdated) self.windowUpdated();
}

static NSRect DPCentered(CGFloat left, CGFloat middle, NSSize size) { return NSMakeRect(left, middle - size.height / 2, size.width, size.height); }

- (void)layout {
    [super layout];
    if (_glow) DPPlaceGlow(_glow, self.superview);
    CGFloat middle = MIN(self.rowMiddle, NSMidY(self.bounds)), edge = NSWidth(self.bounds) - DPBarRightInset, right = edge - _button.fittedWidth;
    CGFloat bottomRow = NSHeight(self.bounds) - DPBarGoBottomInset - DPButtonHeight / 2;
    BOOL ownRow = bottomRow - middle >= DPButtonHeight;
    CGFloat fieldEnd = ownRow ? edge : right - 10, room = MAX(0, fieldEnd - DPFieldMinWidth - DPChipGap - DPBarTextLeft);
    NSSize glass = _glass.fittingSize;
    _glass.frame = DPCentered(DPBarIconMiddle - glass.width / 2, middle, glass);
    _chip.frame = DPCentered(DPBarTextLeft, middle, NSMakeSize(MIN(_chip.fittedWidth, MIN(DPChipMaxWidth, room)), DPChipHeight));
    _button.frame = DPCentered(right, ownRow ? bottomRow : middle, NSMakeSize(_button.fittedWidth, DPButtonHeight));
    CGFloat left = NSMaxX(_chip.frame) + DPChipGap;
    _field.frame = DPCentered(left, middle, NSMakeSize(MAX(0, fieldEnd - left), ceil(_field.intrinsicContentSize.height)));
}

- (void)enter {
    [self layoutSubtreeIfNeeded];
    [self displayIfNeeded];
    DPBounce(self.superview.superview);
    DPPopIn(_chip);
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        DPFlash(self.layer, @"backgroundColor", [self washOf:0.25]);
        DPFlash(self.layer, @"borderColor", self.site.color);
        self->_glow = DPGlowBehind(self.superview, self.site.color);
    }];
}

- (void)leaveBehind {
    DPBounce(self.superview.superview);
    DPFadeAway(self);
}

- (void)viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    if (!self.superview) [_glow removeFromSuperlayer];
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
