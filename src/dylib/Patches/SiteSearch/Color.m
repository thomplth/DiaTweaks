#import "SiteSearch.h"

static const CGFloat DPReadable = 4.5;  // WCAG's contrast for small text.

static NSColor *DPRGB(NSColor *color) { return [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; }

static CGFloat DPLinear(CGFloat part) { return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4); }

static CGFloat DPLuminance(NSColor *color) {
    NSColor *rgb = DPRGB(color);
    return 0.2126 * DPLinear(rgb.redComponent) + 0.7152 * DPLinear(rgb.greenComponent) + 0.0722 * DPLinear(rgb.blueComponent);
}

CGFloat DPContrast(NSColor *a, NSColor *b) {
    CGFloat one = DPLuminance(a), other = DPLuminance(b);
    return (MAX(one, other) + 0.05) / (MIN(one, other) + 0.05);
}

NSString *DPHexOfColor(NSColor *color) {
    NSColor *rgb = DPRGB(color);
    return [NSString stringWithFormat:@"#%02lX%02lX%02lX", lround(rgb.redComponent * 255), lround(rgb.greenComponent * 255), lround(rgb.blueComponent * 255)];
}

static BOOL DPTakesWhite(NSColor *color) { return DPContrast(color, NSColor.whiteColor) >= 3; }

NSColor *DPInkOn(NSColor *color) { return DPTakesWhite(color) ? NSColor.whiteColor : [NSColor colorWithSRGBRed:0.1 green:0.1 blue:0.1 alpha:1]; }

// A black or white brand is labelColor, which lets some of what's behind it through.
NSColor *DPSolid(NSColor *color) {
    NSColor *rgb = DPRGB(color);
    return rgb.alphaComponent == 1 ? rgb : [NSColor.textBackgroundColor blendedColorWithFraction:rgb.alphaComponent ofColor:[rgb colorWithAlphaComponent:1]];
}

// Brands such as YouTube put white on a color that's a little too bright for small white text, so it's deepened until it reads.
NSColor *DPFillOf(NSColor *color) {
    color = DPSolid(color);
    if (!DPTakesWhite(color)) return color;
    NSColor *rgb = DPRGB(color), *fill = rgb;
    for (CGFloat bright = 0.98; DPContrast(fill, NSColor.whiteColor) < DPReadable; bright -= 0.02)
        fill = [NSColor colorWithSRGBRed:rgb.redComponent * bright green:rgb.greenComponent * bright blue:rgb.blueComponent * bright alpha:1];
    return fill;
}
