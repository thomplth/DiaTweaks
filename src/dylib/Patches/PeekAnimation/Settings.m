#import "Patches/PeekAnimation/PeekAnimation.h"

static NSString *const DPNativePeekGenieKey = @"nativePeekGenie", *const DPNativePeekDarknessKey = @"nativePeekDarkness",
                *const DPNativePeekSpeedKey = @"nativePeekSpeed";

double DPNativePeekDarkness(void) { return DPPeekSetting(DPNativePeekDarknessKey, 0.45); }
double DPNativePeekResponse(void) { return 0.24 / MAX(0.1, DPPeekSetting(DPNativePeekSpeedKey, 0.9)); }
BOOL DPNativePeekGenie(void) { return DPPeekSetting(DPNativePeekGenieKey, 1) != 0; }

NSArray<NSView *> *DPPeekAnimationSettingsRows(void) {
    NSView *genie = DPPeekSwitchRow(@"Genie Effect", @"Warp the card out of the link you clicked, and back into it as it closes.",
                                    DPNativePeekGenieKey, 1, nil);
    genie.identifier = DPLeadingOption;
    return @[
        genie,
        DPPeekSliderRow(@"Darken the page behind", DPNativePeekDarknessKey, 0.45, 0, 100, 100, @"%", DPPeekRetintAll),
        DPPeekSliderRow(@"Speed", DPNativePeekSpeedKey, 0.9, 25, 300, 100, @"%", nil),
    ];
}
