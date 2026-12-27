#import "SiteSearch.h"

static const CGFloat DPKeyWidth = 32, DPKeyHeight = 22, DPKeyGap = 6;

@implementation DPSiteHint {
    NSTextField *_label, *_key;
    NSView *_cap;
}

- (instancetype)initWithFrame:(NSRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _label = [NSTextField labelWithString:@""];
    _label.lineBreakMode = NSLineBreakByTruncatingTail;
    _key = [NSTextField labelWithString:@"Tab"];
    _label.font = [NSFont systemFontOfSize:13];
    _key.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    _label.textColor = _key.textColor = NSColor.secondaryLabelColor;
    _cap = [NSView new];
    _cap.wantsLayer = YES;
    _cap.layer.cornerRadius = 5;
    for (NSView *view in @[ _label, _cap, _key ]) [self addSubview:view];
    return self;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }
- (void)updateLayer { _cap.layer.backgroundColor = NSColor.quaternaryLabelColor.CGColor; }

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    self.needsDisplay = YES;
}

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    _label.stringValue = title;
    self.needsLayout = YES;
}

- (NSSize)fittedSize { return NSMakeSize(ceil(_label.cell.cellSize.width) + DPKeyGap + DPKeyWidth, DPKeyHeight); }

- (void)layout {
    [super layout];
    CGFloat middle = NSMidY(self.bounds);
    NSSize label = _label.cell.cellSize, key = _key.cell.cellSize;
    _cap.frame = NSMakeRect(NSMaxX(self.bounds) - DPKeyWidth, middle - DPKeyHeight / 2, DPKeyWidth, DPKeyHeight);
    _key.frame = NSMakeRect(NSMidX(_cap.frame) - key.width / 2, middle - key.height / 2, key.width, key.height);
    _label.frame = NSMakeRect(0, middle - label.height / 2, NSMinX(_cap.frame) - DPKeyGap, label.height);
}

- (NSView *)hitTest:(NSPoint)point { return NSPointInRect(point, self.frame) ? self : nil; }
- (void)mouseDown:(NSEvent *)event {}

- (void)mouseUp:(NSEvent *)event {
    if (NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) [self accessibilityPerformPress];
}

- (BOOL)isAccessibilityElement { return YES; }
- (NSAccessibilityRole)accessibilityRole { return NSAccessibilityButtonRole; }
- (NSString *)accessibilityLabel { return self.title; }

- (BOOL)accessibilityPerformPress {
    if (self.action) self.action();
    return self.action != nil;
}

@end
