#import "StdPatch/Hide.h"
#import <dlfcn.h>
#import <objc/runtime.h>

BOOL DPTesting = YES;

static int failures;

static void check(const char *what, BOOL ok) {
    if (!ok) printf("FAIL: %s\n", what), failures++;
}

// The runtime asks this hook only after its own tables miss, so it counts the slow lookups.
static unsigned DPLookups, DPPeekLookups;
static objc_hook_getClass DPPreviousLookup;

static BOOL DPCountLookup(const char *name, Class *cls) {
    if (!strncmp(name, "DiaTweaksTests.Missing", 22)) DPLookups++;
    if (!strcmp(name, DPDiaPeekHostView160) || !strcmp(name, DPDiaPeekViewController160)) DPPeekLookups++;
    return DPPreviousLookup(name, cls);
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        objc_setHook_getClass(DPCountLookup, &DPPreviousLookup);
        NSView *view = [NSView new];

        check("a class that exists is found", DPIsKind([NSView new], "NSView") && !DPIsKind([NSObject new], "NSView"));

        unsigned before = DPLookups;
        BOOL any = NO;
        for (int i = 0; i < 1000; i++) any |= DPIsKind(view, "DiaTweaksTests.Missing");
        check("a missing class is looked up once", !any && DPLookups == before + 1);

        // Dia before 1.60 has only the old Peek names, and superview walks ask for them on every level.
        before = DPPeekLookups;
        BOOL old = YES;
        for (int i = 0; i < 1000; i++)
            old &= !strcmp(DPPeekHostViewName(), DPDiaPeekHostView) && !strcmp(DPPeekViewControllerName(), DPDiaPeekViewController);
        check("Peek's 1.60 class names are looked up once each when Dia doesn't have them", old && DPPeekLookups == before + 2);

        char names[300][40];
        for (unsigned i = 0; i < 300; i++) snprintf(names[i], sizeof names[i], "DiaTweaksTests.Missing%u", i);
        before = DPLookups;
        for (unsigned i = 0; i < 300; i++) DPIsKind(view, names[i]);
        unsigned first = DPLookups - before;
        before = DPLookups;
        for (unsigned i = 0; i < 300; i++) DPIsKind(view, names[i]);
        check("every missing class is remembered, also when their slots collide", first == 300 && DPLookups == before);

        static const char *const candidates[][2] = {
            {"/System/Library/Frameworks/MapKit.framework/MapKit", "MKPointAnnotation"},
            {"/System/Library/Frameworks/Contacts.framework/Contacts", "CNMutableContact"},
        };
        const char *path = NULL, *cls = NULL;
        for (size_t i = 0; i < sizeof candidates / sizeof *candidates; i++)
            if (!objc_lookUpClass(candidates[i][1])) {
                path = candidates[i][0];
                cls = candidates[i][1];
                break;
            }
        if (!path) {
            check("no library left to load for the test", NO);
        } else {
            BOOL missingFirst = !DPIsKind([NSObject new], cls);
            BOOL loaded = dlopen(path, RTLD_NOW) != NULL;
            id made = loaded ? [objc_lookUpClass(cls) new] : nil;
            check("a class a library brings is found after it loads", missingFirst && loaded && made && DPIsKind(made, cls));
        }

        before = DPLookups;
        for (int i = 0; i < 10; i++) DPIsKind(view, "DiaTweaksTests.Missing");
        check("a missing class is checked again once after a library loads", DPLookups == before + 1);
    }
    if (failures) return 1;
    puts("all class lookup checks passed");
    return 0;
}
