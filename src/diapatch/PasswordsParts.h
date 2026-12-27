#import <Foundation/Foundation.h>

extern const char *const DPHandoffVariable;
NSString *DPAppleHelper(void);
NSString *DPOnePasswordHelper(void);
BOOL DPIsOnePasswordOrigin(const char *origin);
pid_t DPStartHelperThroughOriginal(NSString *home, NSString *helper, BOOL checksBrowser, int argc, const char *argv[]);
pid_t DPStartHelperThroughOriginalWithFDs(NSString *home, NSString *helper, BOOL checksBrowser, const int fds[3], int argc, const char *argv[]);

BOOL DPRunsPatchedDia(pid_t pid, NSString *app);
BOOL DPRunsThisDiapatch(audit_token_t token);
pid_t DPParentOf(pid_t pid);

extern NSString *const DPDiapatchKey;  // In the patched Dia's Info.plist: the cdhash of the diapatch it was built with.
NSString *DPRequirementOf(NSString *app);
NSData *DPDiapatchNamedBy(NSString *app, NSString *requirement);  // nil unless the app on disk meets the requirement.
BOOL DPProcessRuns(pid_t pid, NSData *cdhash);
BOOL DPTokenRuns(audit_token_t token, NSData *cdhash);
