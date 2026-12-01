#import <objc/runtime.h>

// Dia 1.60 renamed Peek's host view and controller. A test built with -DDP_TEST_DIA_160 stands in for them under the 1.60 names,
// and one built without it under the 1.59 names, so the same checks run against both.
#ifdef DP_TEST_DIA_160
#define DPTestPeekHostView       _TtC15TabPresentation12PeekHostView
#define DPTestPeekViewController _TtC15TabPresentation18PeekViewController
#else
#define DPTestPeekHostView       _TtC15TabPresentation21WorkspacePeekHostView
#define DPTestPeekViewController _TtC15TabPresentation27WorkspacePeekViewController
#endif

// YES only when this build's names are registered and the other Dia's are not, so a 1.60 run can't pass on the 1.59 classes.
static inline BOOL DPTestPeekNamesOnly(BOOL withController) {
#ifdef DP_TEST_DIA_160
    const char *host = "_TtC15TabPresentation12PeekHostView", *controller = "_TtC15TabPresentation18PeekViewController";
    const char *otherHost = "_TtC15TabPresentation21WorkspacePeekHostView", *otherController = "_TtC15TabPresentation27WorkspacePeekViewController";
#else
    const char *host = "_TtC15TabPresentation21WorkspacePeekHostView", *controller = "_TtC15TabPresentation27WorkspacePeekViewController";
    const char *otherHost = "_TtC15TabPresentation12PeekHostView", *otherController = "_TtC15TabPresentation18PeekViewController";
#endif
    return objc_getClass(host) && !objc_getClass(otherHost) && !objc_getClass(otherController) &&
           (withController ? objc_getClass(controller) != Nil : YES);
}

static inline BOOL DPTestPeekHasClass(const char *name) {
    if (objc_getClass(name)) return YES;
    if (!strcmp(name, "_TtC15TabPresentation21WorkspacePeekHostView")) return objc_getClass("_TtC15TabPresentation12PeekHostView") != Nil;
    if (!strcmp(name, "_TtC15TabPresentation27WorkspacePeekViewController")) return objc_getClass("_TtC15TabPresentation18PeekViewController") != Nil;
    return NO;
}
