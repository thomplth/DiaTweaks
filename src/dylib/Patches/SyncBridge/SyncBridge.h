#import "Commands/GroupTabs/GroupTabs.h"

typedef void (^DPBridgeReply)(NSDictionary *response);
typedef void (^DPBridgeRequest)(NSDictionary *request, DPBridgeReply reply);

BOOL DPBridgeListen(NSString *path, DPBridgeRequest request, void (^clientCountChanged)(NSUInteger));
void DPBridgeStop(void);
void DPBridgeSendChanged(void);

id DPBridgeGet(id object, SEL selector);
NSString *DPBridgeText(id object, SEL selector);
NSArray *DPBridgeProfiles(id window);
NSWindow *DPBridgeWindow(NSString *windowID);
BOOL DPBridgeIsPrivateWindow(id window, NSWindow *native);
BOOL DPBridgeIsPrivateContext(id context);
NSDictionary *DPBridgeModel(void);
NSString *DPBridgeSpace(id profile);
NSSet<NSString *> *DPBridgeExpandedGroups(NSWindow *window);
NSDictionary<NSString *, NSString *> *DPBridgeProfileIDs(NSDictionary *model);
NSString *DPBridgeProfileID(id profile, NSDictionary<NSString *, NSString *> *ids);
void DPBridgeSnapshot(void (^reply)(NSDictionary *snapshot));
