#import "DevTools/DevTools.h"
#import "Updates/Updates.h"
#import "Patches/HideToolbar/HideToolbar.h"
#include <dlfcn.h>

static void DPDescribe(NSView *view, NSUInteger depth, NSMutableString *out) {
    NSString *label = view.accessibilityLabel;
    [out appendFormat:@"%*s%@ %@", (int)depth * 2, "", NSStringFromClass(view.class), NSStringFromRect(view.frame)];
    if (label.length) [out appendFormat:@" label=\"%@\"", label];
    if (view.layer.cornerRadius > 0)
        [out appendFormat:@" radius=%g corners=%lu", view.layer.cornerRadius, (unsigned long)view.layer.maskedCorners];
    if ([view.layer respondsToSelector:NSSelectorFromString(@"_usesCornerRadii")] && [[view.layer valueForKey:@"_usesCornerRadii"] boolValue]) {
        struct { CGSize topLeft, topRight, bottomRight, bottomLeft; } radii;
        [[view.layer valueForKey:@"cornerRadii"] getValue:&radii size:sizeof radii];
        [out appendFormat:@" radii=%g,%g,%g,%g", radii.topLeft.width, radii.topRight.width, radii.bottomRight.width, radii.bottomLeft.width];
    }
    [out appendFormat:@" win=%ld inWindow=%@ alpha=%g masks=%d flipped=%d", (long)view.window.windowNumber,
                      NSStringFromRect([view convertRect:view.bounds toView:nil]), view.alphaValue, view.layer.masksToBounds, view.isFlipped];
    if ([view isKindOfClass:NSTextField.class] && [(NSTextField *)view stringValue].length)
        [out appendFormat:@" text=\"%@\"", [(NSTextField *)view stringValue]];
    if ([view isKindOfClass:NSTableRowView.class] && [(NSTableRowView *)view isSelected]) [out appendString:@" selected"];
    if (view.hidden) [out appendString:@" hidden"];
    [out appendString:@"\n"];
    for (NSView *sub in view.subviews) DPDescribe(sub, depth + 1, out);
}

NSString *DPBesideDylib(NSString *name) {
    Dl_info dylib;
    dladdr((const void *)DPInstallDevTools, &dylib);
    return [@(dylib.dli_fname).stringByDeletingLastPathComponent stringByAppendingPathComponent:name];
}

NSString *DPDescribeViews(NSView *root) {
    NSMutableString *out = [NSMutableString new];
    if (root) DPDescribe(root, 0, out);
    return out;
}

static void DPCopyViewTree(void) {
    NSWindow *window = NSApp.keyWindow ?: NSApp.orderedWindows.firstObject;
    NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
    [pasteboard clearContents];
    [pasteboard setString:DPDescribeViews(window.contentView.superview) forType:NSPasteboardTypeString];
}

static void DPScriptSet(NSNotification *note) {
    if (![note.object isKindOfClass:NSString.class]) return;
    NSArray<NSString *> *parts = [note.object componentsSeparatedByString:@"="];
    if (parts.count != 2) return;
    DPPatch *patch = DPPatchNamed(parts[0]);
    if (patch) DPSetPatch(patch, parts[1].boolValue, YES);
    for (NSUInteger i = 0; i < DPPatchCount; i++)
        if ([DPPatches[i]->choice isEqualToString:parts[0]]) DPSetChoice(DPPatches[i], parts[1]);
}

static void DPScriptType(NSNotification *note) {
    id responder = (NSApp.keyWindow ?: NSApp.orderedWindows.firstObject).firstResponder;
    if (![responder isKindOfClass:NSTextView.class] || ![note.object isKindOfClass:NSString.class]) return;
    NSString *text = note.object;
    if ([text hasPrefix:@"@"]) @try { [responder doCommandBySelector:NSSelectorFromString([text substringFromIndex:1])]; } @catch (NSException *e) {}
    else if ([text hasPrefix:@"="]) [responder insertText:[text substringFromIndex:1] replacementRange:NSMakeRange(0, [[responder string] length])];
    else [responder insertText:text replacementRange:[responder selectedRange]];
}

static void DPScriptMethods(NSNotification *note) {
    if (![note.object isKindOfClass:NSString.class] || ![note.object length]) return;
    NSMutableString *out = [NSMutableString new];
    NSView *live = DPFindViews([note.object UTF8String]).firstObject;
    NSMutableArray *classes = [NSMutableArray arrayWithObjects:note.object, nil];
    for (NSString *key in @[@"delegate", @"dataSource"])
        if ([live respondsToSelector:NSSelectorFromString(key)]) {
            id value = DPValueForKey(live, key);
            [out appendFormat:@"%@: %s\n", key, value ? object_getClassName(value) : "nil"];
            if (value) [classes addObject:@(object_getClassName(value))];
        }
    for (NSString *name in classes)
        for (Class cls = NSClassFromString(name); cls && cls != NSObject.class && cls != NSView.class && cls != NSResponder.class; cls = class_getSuperclass(cls)) {
            unsigned count = 0;
            Method *methods = class_copyMethodList(cls, &count);
            [out appendFormat:@"== %s\n", class_getName(cls)];
            for (unsigned i = 0; i < count; i++) [out appendFormat:@"  %s %s\n", sel_getName(method_getName(methods[i])), method_getTypeEncoding(methods[i])];
            free(methods);
        }
    [out writeToFile:DPBesideDylib(@"methods.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void DPScriptDump(NSNotification *note) {
    NSMutableString *out = [NSMutableString new];
    for (NSWindow *window in NSApp.windows)
        [out appendFormat:@"== window \"%@\" win=%ld\n%@", window.title, (long)window.windowNumber, DPDescribeViews(window.contentView.superview)];
    [out writeToFile:DPBesideDylib(@"views.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static NSControl *DPControlLabelled(NSView *view, NSString *label) {
    if ([view isKindOfClass:NSControl.class] && [view.accessibilityLabel isEqualToString:label] && !view.hiddenOrHasHiddenAncestor) return (NSControl *)view;
    for (NSView *sub in view.subviews) {
        NSControl *found = DPControlLabelled(sub, label);
        if (found) return found;
    }
    return nil;
}

// Dia's buttons often run a closure, not a target and action.
static void DPScriptClick(NSNotification *note) {
    if (![note.object isKindOfClass:NSString.class] || ![note.object length]) return;
    for (NSWindow *window in NSApp.windows) {
        NSControl *control = DPControlLabelled(window.contentView.superview, note.object);
        if (!control) continue;
        if (control.target && control.action) [control performClick:nil];
        else [control accessibilityPerformPress];
        return;
    }
}

static NSMenuItem *DPMenuItemTitled(NSMenu *menu, NSString *title) {
    [menu update];
    for (NSMenuItem *item in menu.itemArray) {
        if (item.enabled && [item.title isEqualToString:title]) return item;
        NSMenuItem *found = item.hasSubmenu ? DPMenuItemTitled(item.submenu, title) : nil;
        if (found) return found;
    }
    return nil;
}

static void DPScriptMenu(NSNotification *note) {
    if (![note.object isKindOfClass:NSString.class] || ![note.object length]) return;
    NSMenuItem *item = DPMenuItemTitled(NSApp.mainMenu, note.object);
    if (item) [item.menu performActionForItemAtIndex:[item.menu indexOfItem:item]];
}

static void DPScriptReveal(NSNotification *note) {
    BOOL revealed = [note.object boolValue];
    for (NSView *pane in DPFindViews(DPDiaContentPane)) [DPToolbarHover forPane:pane].revealed = revealed;
}

static void DPScriptHit(NSNotification *note) {
    NSArray<NSString *> *parts = [note.object componentsSeparatedByString:@","];
    if (parts.count != 2) return;
    NSWindow *window = NSApp.mainWindow ?: NSApp.orderedWindows.firstObject;
    NSView *root = window.contentView.superview;
    NSView *hit = [root hitTest:[root convertPoint:NSMakePoint(parts[0].doubleValue, parts[1].doubleValue) fromView:nil]];
    NSMutableString *out = [NSMutableString string];
    for (NSView *view = hit; view; view = view.superview) [out appendFormat:@"%s\n", object_getClassName(view)];
    [out writeToFile:DPBesideDylib(@"hit.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void DPScriptSample(NSNotification *note) {
    NSMutableString *out = [NSMutableString string];
    CFTimeInterval start = CACurrentMediaTime();
    [NSTimer scheduledTimerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *timer) {
        CFTimeInterval elapsed = CACurrentMediaTime() - start;
        [out appendFormat:@"%.3f", elapsed];
        for (NSView *bar in DPFindViews(DPDiaToolbar)) [out appendFormat:@" bar=%.3f", bar.alphaValue];
        for (NSView *corner in DPFindViews(DPDiaSidebarCorner)) [out appendFormat:@" corner=%.3f", corner.alphaValue];
        [out appendString:@"\n"];
        if (elapsed < 1) return;
        [timer invalidate];
        [out writeToFile:DPBesideDylib(@"alpha.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }];
}

static void DPListen(NSString *name, void (*handler)(NSNotification *)) {
    [NSDistributedNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                                                           usingBlock:^(NSNotification *note) { handler(note); }];
}

void DPInstallDevTools(void) {
    DPTraceLayoutLoops();
    if (![DPSettingsDefaults() boolForKey:@"devTools"]) return;
    DPListen(@"com.diapatches.dev.set", DPScriptSet);
    DPListen(@"com.diapatches.dev.type", DPScriptType);
    DPListen(@"com.diapatches.dev.methods", DPScriptMethods);
    DPListen(@"com.diapatches.dev.dump", DPScriptDump);
    DPListen(@"com.diapatches.dev.click", DPScriptClick);
    DPListen(@"com.diapatches.dev.menu", DPScriptMenu);
    DPListen(@"com.diapatches.dev.reveal", DPScriptReveal);
    DPListen(@"com.diapatches.dev.sample", DPScriptSample);
    DPListen(@"com.diapatches.dev.hit", DPScriptHit);
    DPOnLaunch(^{
        DPAddMenuItem(@"Help", @"DiaPatches: Copy View Tree", ^{ DPCopyViewTree(); });
        NSMenu *debug = [[NSMenu alloc] initWithTitle:@"Debug"];
        [debug addItem:DPMenuItem(@"Pretend Dia Has an Update", ^{ [DPUpdates.shared pretend:DPDia]; })];
        [debug addItem:DPMenuItem(@"Pretend DiaTweaks Has an Update", ^{ [DPUpdates.shared pretend:DPTweaks]; })];
        [debug addItem:DPMenuItem(@"Stop Pretending", ^{ [DPUpdates.shared stopPretending]; })];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Debug" action:nil keyEquivalent:@""];
        item.submenu = debug;
        [NSApp.mainMenu insertItem:item atIndex:1];
    });
}
