#import "SiteSearch.h"

@implementation DPSitePill {
    NSTextField *_label;
    NSImageView *_iconView, *_glyphView;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.wantsLayer = YES;
    _label = [NSTextField labelWithString:@""];
    _label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    _iconView = [NSImageView new];
    _iconView.imageScaling = NSImageScaleProportionallyDown;
    _iconView.wantsLayer = YES;
    _iconView.layer.backgroundColor = NSColor.whiteColor.CGColor;
    _iconView.layer.cornerRadius = 5;
    _glyphView = [NSImageView new];
    for (NSView *view in @[ _iconView, _label, _glyphView ]) [self addSubview:view];
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }

- (void)updateLayer {
    NSColor *fill = self.soft ? [NSColor.textBackgroundColor blendedColorWithFraction:0.14 ofColor:self.color] : self.color;
    NSColor *ink = self.soft ? NSColor.labelColor : DPInkOn(self.color);
    self.layer.backgroundColor = fill.CGColor;
    self.layer.cornerRadius = NSHeight(self.bounds) / 2;
    _label.textColor = ink;
    _glyphView.contentTintColor = [ink colorWithAlphaComponent:0.6];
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
    [_label sizeToFit];
    self.needsLayout = YES;
}

- (void)setIcon:(NSImage *)icon {
    _icon = icon;
    _iconView.image = [NSImage imageWithSize:NSMakeSize(18, 18) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [icon drawInRect:NSInsetRect(rect, 2, 2)];
        return YES;
    }];
    self.needsLayout = YES;
}

- (void)setGlyph:(NSImage *)glyph {
    _glyph = glyph;
    _glyphView.image = [glyph imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightSemibold]];
    self.needsLayout = YES;
}

- (NSSize)fittedSize {
    CGFloat icon = self.icon ? 19 : 0, glyph = self.glyph ? _glyphView.image.size.width + 6 : 0;
    return NSMakeSize(ceil(11 + icon + NSWidth(_label.frame) + glyph + 11), 28);
}

- (void)layout {
    [super layout];
    CGFloat x = 11, middle = NSMidY(self.bounds);
    if (self.icon) {
        _iconView.frame = NSMakeRect(x - 5, middle - 9, 18, 18);
        x += 19;
    }
    _label.frame = NSMakeRect(x, round(middle - NSHeight(_label.frame) / 2), NSWidth(_label.frame), NSHeight(_label.frame));
    NSSize glyph = _glyphView.image.size;
    _glyphView.frame = NSMakeRect(NSMaxX(_label.frame) + 6, round(middle - glyph.height / 2), glyph.width, glyph.height);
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
