#import "Patches/Peek/Peek.h"
#import "Settings/Settings.h"

static NSString *const DPPeekDarknessKey = @"peekDarkness", *const DPPeekSpeedKey = @"peekSpeed", *const DPPeekGenieKey = @"peekGenie",
                *const DPPeekToolbarKey = @"peekToolbar";

double DPPeekSetting(NSString *key, double fallback) {
    id value = [DPSettingsDefaults() objectForKey:key];
    return value ? [value doubleValue] : fallback;
}

// The fallbacks repeat the defaults declared on DPPeek, because Settings can read these before the table is.
double DPPeekDarkness(void) { return DPPeekSetting(DPPeekDarknessKey, 0.45); }
double DPPeekResponse(void) { return 0.24 / MAX(0.1, DPPeekSetting(DPPeekSpeedKey, 0.9)); }
BOOL DPPeekGenie(void) { return DPPeekSetting(DPPeekGenieKey, 1) != 0; }
BOOL DPPeekShowsToolbar(void) { return DPPeekSetting(DPPeekToolbarKey, 1) != 0; }

@interface DPPeekTuneRow : NSStackView <NSTextFieldDelegate>
@property (copy) NSString *key;
@property double scale;
@property NSSlider *slider;
@property NSTextField *field;
@property void (*changed)(void);
@end

static double DPPeekArrowStep(SEL command) {
    if (command == @selector(moveUp:)) return 1;
    if (command == @selector(moveDown:)) return -1;
    if (command == @selector(moveUpAndModifySelection:)) return 10;
    if (command == @selector(moveDownAndModifySelection:)) return -10;
    return 0;
}

@implementation DPPeekTuneRow
- (void)tune:(NSControl *)control {
    double shown = [control isKindOfClass:NSSwitch.class] ? ((NSSwitch *)control).state
                                                          : round(MIN(MAX(control.doubleValue, self.slider.minValue), self.slider.maxValue));
    self.slider.doubleValue = shown;
    self.field.doubleValue = shown;
    [DPSettingsDefaults() setDouble:shown / self.scale forKey:self.key];
    if (self.changed) self.changed();
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)command {
    double step = DPPeekArrowStep(command);
    if (!step) return NO;
    self.field.doubleValue = textView.string.doubleValue + step;
    [self tune:self.field];
    [textView selectAll:nil];
    return YES;
}
@end

static DPPeekTuneRow *DPPeekRow(NSString *title, NSString *key, double scale, NSView *control) {
    NSTextField *label = [NSTextField labelWithString:title];
    [label setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    DPPeekTuneRow *row = [DPPeekTuneRow stackViewWithViews:@[ label, control ]];
    row.key = key;
    row.scale = scale;
    return row;
}

NSView *DPPeekSliderRow(NSString *title, NSString *key, double fallback, double min, double max, double scale, NSString *unit, void (*changed)(void)) {
    double shown = round(DPPeekSetting(key, fallback) * scale);
    NSSlider *slider = [NSSlider sliderWithValue:shown minValue:min maxValue:max target:nil action:@selector(tune:)];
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
    DPPeekTuneRow *row = DPPeekRow(title, key, scale, controls);
    row.orientation = NSUserInterfaceLayoutOrientationVertical;
    row.alignment = NSLayoutAttributeLeading;
    [controls.widthAnchor constraintEqualToAnchor:row.widthAnchor].active = YES;
    row.slider = slider;
    row.field = field;
    row.changed = changed;
    slider.target = field.target = field.delegate = row;
    return row;
}

NSView *DPPeekSwitchRow(NSString *title, NSString *detail, NSString *key, double fallback, void (*changed)(void)) {
    NSSwitch *toggle = [NSSwitch new];
    toggle.controlSize = NSControlSizeSmall;
    toggle.state = DPPeekSetting(key, fallback) ? NSControlStateValueOn : NSControlStateValueOff;
    toggle.action = @selector(tune:);
    NSStackView *lines = DPColumn(@[DPLabel(title, 13, NSFontWeightRegular, NSColor.labelColor),
                                    DPLabel(detail, 11, NSFontWeightRegular, NSColor.secondaryLabelColor)], 2);
    [lines setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [lines setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    DPPeekTuneRow *row = [DPPeekTuneRow stackViewWithViews:@[ lines, toggle ]];
    row.key = key;
    row.scale = 1;
    row.changed = changed;
    row.distribution = NSStackViewDistributionFill;
    row.spacing = 12;
    toggle.target = row;
    return row;
}

static void DPPeekRetint(void) {
    CGColorRef dim = [NSColor colorWithWhite:0 alpha:DPPeekDarkness()].CGColor;
    for (DPPeekCard *peek in DPPeekAllCards(nil)) peek.dim.layer.backgroundColor = dim;
}

NSArray<NSView *> *DPPeekSettingsRows(void) {
    NSView *toolbar = DPPeekSwitchRow(@"Show Address Toolbar",
        @"Show back, forward, reload and the address across the top of the card, like Little Dia. It hides and shows with Hide Toolbar.",
        DPPeekToolbarKey, 1, DPPeekRetint);
    toolbar.identifier = DPLeadingOption;
    return @[
        toolbar,
        DPPeekSwitchRow(@"Genie Effect", @"Grow the card out of the link you clicked, and shrink it back into it as it closes.", DPPeekGenieKey, 1, DPPeekRetint),
        DPPeekSliderRow(@"Darken the page behind", DPPeekDarknessKey, 0.45, 0, 100, 100, @"%", DPPeekRetint),
        DPPeekSliderRow(@"Speed", DPPeekSpeedKey, 0.9, 25, 300, 100, @"%", DPPeekRetint),
    ];
}
