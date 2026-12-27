#import "CommandBarOverlay.h"

// Every movement runs on layers alone, so the bar already takes typing, and is already gone, before any of it ends.
void DPBarAppear(DPCommandBarOverlay *overlay);
void DPBarLeave(DPCommandBarOverlay *overlay);

void DPBounce(NSView *view);
void DPPopIn(NSView *view);
void DPFadeAway(NSView *view);  // Removes the view and leaves a picture of it to fade.
CALayer *DPGlowBehind(NSView *card, NSColor *color);
void DPPlaceGlow(CALayer *glow, NSView *card);
void DPFlash(CALayer *layer, NSString *key, NSColor *from);
