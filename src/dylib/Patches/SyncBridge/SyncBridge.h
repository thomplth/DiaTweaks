#import "Commands/GroupTabs/GroupTabs.h"

typedef void (^DPBridgeReply)(NSDictionary *response);
typedef void (^DPBridgeRequest)(NSDictionary *request, DPBridgeReply reply);
typedef void (^DPBridgeActionReply)(NSString *error);
typedef NS_ENUM(NSInteger, DPBridgeOutcome) { DPBridgeExecuted, DPBridgeFailed, DPBridgeNotAttempted };
typedef void (^DPBridgeCommandDone)(DPBridgeOutcome outcome, NSString *error);

extern _Atomic(uint64_t) DPBridgeGeneration;
extern NSString *const DPBridgeTrustedKey;

BOOL DPBridgeListen(NSString *path, DPBridgeRequest request, void (^clientCountChanged)(NSUInteger));
void DPBridgeStop(void);
void DPBridgeSendChanged(void);

id DPBridgeGet(id object, SEL selector);
NSString *DPBridgeText(id object, SEL selector);
NSArray *DPBridgeProfiles(id window);
NSWindow *DPBridgeWindow(NSString *windowID);
BOOL DPBridgeIsPrivateWindow(id window, NSWindow *native);
BOOL DPBridgeIsPrivateBrowser(id browser);
BOOL DPBridgeBrowserMatchesProfile(id browser, NSString *profileID, NSString *profileName);
BOOL DPBridgeIsPrivateContext(id context);
NSDictionary *DPBridgeModel(void);
NSString *DPBridgeSpace(id profile);
NSSet<NSString *> *DPBridgeExpandedGroups(NSWindow *window);
NSString *DPBridgeGroupViewID(NSView *view);
NSDictionary<NSString *, NSString *> *DPBridgeProfileIDs(NSDictionary *model);
NSString *DPBridgeProfileID(id profile, NSDictionary<NSString *, NSString *> *ids);
NSArray<NSString *> *DPBridgeGroupMembers(NSDictionary *groups, NSArray *children);
void DPBridgeSnapshot(void (^reply)(NSDictionary *snapshot));
void DPBridgeMarkChanged(void);
BOOL DPBridgeIsServing(void);
void DPBridgeTakeSnapshot(DPBridgeReply reply);
void DPBridgeObserve(NSUInteger clients);
void DPBridgeStopSnapshots(void);
void DPBridgeNoteWindowUpdate(void);
void DPBridgeInstallControls(void);
void DPBridgeCancelControls(void);
void DPBridgeRunCommand(NSString *commandID, void (^run)(DPBridgeActionReply), DPBridgeActionReply reply);
void DPBridgeRunJournaledCommand(NSString *commandID, BOOL canRetryInterrupted, void (^run)(DPBridgeCommandDone), DPBridgeActionReply reply);
DPBridgeOutcome DPBridgeOutcomeOf(NSString *error);
void DPBridgeLoadCommandResults(void);
void DPBridgeReadCommandStatus(NSString *commandID, DPBridgeReply reply);
BOOL DPBridgeMayRequestWindow(NSTimeInterval now);
void DPBridgeNoteWindowRequested(NSTimeInterval now);
void DPBridgeForgetWindowRequest(void);
@class DPBridgeProfileLoad;
DPBridgeProfileLoad *DPBridgeBeginProfileLoad(NSString *profileID, NSTimeInterval now);
void DPBridgeEndProfileLoad(DPBridgeProfileLoad *load);
BOOL DPBridgeControl(NSString *method, NSDictionary<NSString *, NSString *> *params, DPBridgeActionReply done);
id DPBridgeProfileContext(NSString *profileID);
BOOL DPBridgeSession(NSString *method, NSDictionary *params, BOOL trusted, DPBridgeReply reply, DPBridgeActionReply done);
