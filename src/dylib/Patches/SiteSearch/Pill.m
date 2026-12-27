#import "SiteSearch.h"

@implementation DPSitePill {
    NSTextField *_label;
    NSImageView *_glyph;
}

// A label's cell already keeps 2 pt clear on each side of its text.
static const CGFloat DPPillPadding = 8, DPButtonWidth = 100;

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.wantsLayer = YES;
    _label = [NSTextField labelWithString:@""];
    _label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    _label.lineBreakMode = NSLineBreakByTruncatingTail;
    [self addSubview:_label];
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }

- (void)updateLayer {
    NSColor *fill = DPFillOf(self.color), *ink = DPInkOn(fill);
    self.layer.backgroundColor = fill.CGColor;
    self.layer.cornerRadius = NSHeight(self.bounds) / 2;
    _label.textColor = ink;
    _glyph.contentTintColor = [ink colorWithAlphaComponent:0.8];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    self.needsDisplay = YES;
}

- (void)setColor:(NSColor *)color {
    _color = color;
    self.needsDisplay = YES;
}

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    _label.stringValue = title;
    self.needsLayout = YES;
}

- (void)setAction:(void (^)(void))action {
    _action = [action copy];
    _label.font = [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
    _glyph = [NSImageView imageViewWithImage:[NSImage imageWithSystemSymbolName:@"return" accessibilityDescription:nil]];
    _glyph.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightSemibold];
    [self addSubview:_glyph];
}

- (CGFloat)fittedWidth { return self.action ? DPButtonWidth : ceil(_label.cell.cellSize.width) + 2 * DPPillPadding; }

- (void)layout {
    [super layout];
    NSSize label = _label.cell.cellSize, glyph = _glyph ? _glyph.fittingSize : NSZeroSize;
    CGFloat gap = _glyph ? 4 : 0, width = MAX(0, MIN(ceil(label.width), NSWidth(self.bounds) - 2 * DPPillPadding - glyph.width - gap));
    CGFloat left = (NSWidth(self.bounds) - width - gap - glyph.width) / 2, middle = NSMidY(self.bounds);
    _label.frame = NSMakeRect(left, middle - label.height / 2, width, label.height);
    _glyph.frame = NSMakeRect(left + width + gap, middle - glyph.height / 2, glyph.width, glyph.height);
}

- (NSView *)hitTest:(NSPoint)point { return self.action && NSPointInRect(point, self.frame) ? self : nil; }
- (void)mouseDown:(NSEvent *)event {}

- (void)mouseUp:(NSEvent *)event {
    if (NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) [self accessibilityPerformPress];
}

- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return self.action ? NSAccessibilityButtonRole : NSAccessibilityStaticTextRole; }
- (NSString *)accessibilityLabel { return self.title; }

- (BOOL)accessibilityPerformPress {
    if (self.action) self.action();
    return self.action != nil;
}

@end
