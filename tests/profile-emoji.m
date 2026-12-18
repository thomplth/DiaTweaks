#import <AppKit/AppKit.h>
#import "StdPatch/StdPatch.h"

extern DPPatch DPProfileEmoji, DPProfileEmojiCurrentOnly;

NSNotificationName const DPPatchesDidChangeNotification = @"DPPatchesDidChange";
void DPOnLaunch(void (^block)(void)) { block(); }

static int failures;
static void Check(BOOL ok, NSString *msg) {
    if (ok) return;
    failures++;
    printf("FAIL: %s\n", msg.UTF8String);
}

@interface _TtC10TabSidebar21SpaceSwitcherItemView : NSView
@property BOOL isSelected;
@end
@implementation _TtC10TabSidebar21SpaceSwitcherItemView
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqual:@"isSelected"] ? @(self.isSelected) : nil; }
@end

@interface _TtC10TabSidebar17SpaceSwitcherView : NSView
@property NSDictionary *itemViews;
@end
@implementation _TtC10TabSidebar17SpaceSwitcherView
- (id)safeSwiftValueForKey:(NSString *)key { return [key isEqual:@"itemViews"] ? self.itemViews : nil; }
@end

@interface _TtC8TabStripP33_B0CB782161153EFE9133A89C9E1DF5E27DotView : NSView
@end
@implementation _TtC8TabStripP33_B0CB782161153EFE9133A89C9E1DF5E27DotView
@end

static NSString *LabelOf(NSView *view) {
    for (NSView *sub in view.subviews) if ([sub isKindOfClass:NSTextField.class]) return ((NSTextField *)sub).stringValue;
    return nil;
}

// The emoji sits on the item's own layout, so the check reads what a layout drew.
static void LayOut(_TtC10TabSidebar21SpaceSwitcherItemView *item) {
    item.needsLayout = YES;
    [item layoutSubtreeIfNeeded];
}

int main(void) {
    @autoreleasepool {
        NSString *domain = [NSString stringWithFormat:@"com.diapatches.profile-emoji.%d", getpid()];
        setenv("DIATWEAKS_DOMAIN", domain.UTF8String, 1);
        [NSApplication sharedApplication];
        NSUserDefaults *defaults = DPSettingsDefaults();
        NSUserDefaults *elsewhere = [[NSUserDefaults alloc] initWithSuiteName:domain];
        [defaults setObject:@{ @"SPACE-1" : @"🚀", @"SPACE-2" : @"🦊" } forKey:@"profileEmojis"];

        DPProfileEmoji.install();
        DPProfileEmoji.on = YES;
        DPProfileEmojiCurrentOnly.on = NO;

        _TtC10TabSidebar17SpaceSwitcherView *switcher = [[_TtC10TabSidebar17SpaceSwitcherView alloc] initWithFrame:NSMakeRect(0, 0, 100, 24)];
        _TtC10TabSidebar21SpaceSwitcherItemView *one = [[_TtC10TabSidebar21SpaceSwitcherItemView alloc] initWithFrame:NSMakeRect(0, 0, 16, 16)];
        _TtC10TabSidebar21SpaceSwitcherItemView *two = [[_TtC10TabSidebar21SpaceSwitcherItemView alloc] initWithFrame:NSMakeRect(20, 0, 16, 16)];
        one.isSelected = YES;
        switcher.itemViews = @{ @"SPACE-1" : one, @"SPACE-2" : two };
        [switcher addSubview:one];
        [switcher addSubview:two];

        LayOut(one);
        LayOut(two);
        Check([LabelOf(one) isEqual:@"🚀"] && [LabelOf(two) isEqual:@"🦊"], @"each profile item shows its saved emoji");

        [elsewhere setObject:@{ @"SPACE-1" : @"🐙", @"SPACE-2" : @"🦊" } forKey:@"profileEmojis"];
        [NSNotificationCenter.defaultCenter postNotificationName:DPPatchesDidChangeNotification object:nil];
        LayOut(one);
        Check([LabelOf(one) isEqual:@"🐙"], @"a changed emoji shows after the settings signal");

        [elsewhere setObject:@{ @"SPACE-2" : @"🦊" } forKey:@"profileEmojis"];
        [NSNotificationCenter.defaultCenter postNotificationName:DPPatchesDidChangeNotification object:nil];
        LayOut(one);
        Check(LabelOf(one) == nil, @"a removed emoji brings back the dot after the settings signal");

        [elsewhere setObject:@{ @"SPACE-1" : @"🦄", @"SPACE-2" : @"🦊" } forKey:@"profileEmojis"];
        [NSNotificationCenter.defaultCenter postNotificationName:NSUserDefaultsDidChangeNotification object:nil];
        LayOut(one);
        Check([LabelOf(one) isEqual:@"🦄"], @"a changed emoji shows after the defaults change notification");

        Class fieldClass = objc_getClass("DPEmojiField");
        NSTextField *field = [fieldClass new];
        [field setValue:@"SPACE-1" forKey:@"spaceID"];
        field.stringValue = @"🐢";
        [(id<NSTextFieldDelegate>)field controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:field]];
        LayOut(one);
        Check([LabelOf(one) isEqual:@"🐢"], @"an emoji typed in Settings shows at once");

        DPProfileEmoji.on = NO;
        LayOut(one);
        Check(LabelOf(one) == nil, @"turning the tweak off removes the emoji");

        [defaults removePersistentDomainForName:domain];
        if (failures) printf("%d profile-emoji check(s) failed\n", failures);
        else printf("profile-emoji: all checks passed\n");
        return failures ? 1 : 0;
    }
}
