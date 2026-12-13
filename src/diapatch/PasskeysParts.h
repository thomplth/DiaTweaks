#import <Foundation/Foundation.h>

typedef NS_ENUM(NSUInteger, DPPasskeyBackend) {
    DPPasskeyBackendNone = 0,
    DPPasskeyBackendChrome,
    DPPasskeyBackendDia,
};

typedef NS_ENUM(NSUInteger, DPTLSStatus) {
    DPTLSStatusVerified = 0,
    DPTLSStatusCertError,
    DPTLSStatusTransportError,
};

DPPasskeyBackend DPSelectPasskeyBackend(NSString *home, NSString *__autoreleasing *outAppPath);
NSString *DPVerifiedChromeApp(void);
DPTLSStatus DPVerifyOriginTLS(NSString *origin);

BOOL DPValidPasskeyRequest(NSDictionary *request);
BOOL DPValidPasskeyWarmRequest(NSDictionary *request);
NSDictionary *DPReadPasskeyNativeMessage(FILE *stream);
void DPWritePasskeyNativeMessage(NSDictionary *message);
NSDictionary *DPPasskeyFailure(NSString *message);
int DPRunPasskeyHostWithRequest(NSString *home, NSDictionary *request);

NSDictionary *DPPasskeySheetBounds(void);
void DPPasskeyTellDia(NSString *what, pid_t helper);
void DPPasskeyLog(NSString *home, NSString *line);

pid_t DPLaunchPasskeyBrowser(NSString *home, DPPasskeyBackend backend, NSString *appPath, BOOL startNoWindow, int toHelper[2], int fromHelper[2]);
void DPSetActivePasskeyHelper(pid_t pid, FILE *from, FILE *to);
NSDictionary *DPPasskeyCDPSend(NSString *method, NSDictionary *params, NSString *session);
NSDictionary *DPPasskeyCDPSendTimed(NSString *method, NSDictionary *params, NSString *session, int timeoutMs);
int DPPasskeyCDPWrite(NSString *method, NSDictionary *params, NSString *session);
id DPPasskeyCDPEvaluate(NSString *session, NSString *expression);

BOOL DPPasskeyWaitForCDP(int timeoutMs);
BOOL DPPasskeyWaitForStartupTab(pid_t pid, int seconds, NSString *__autoreleasing *targetId, NSNumber *__autoreleasing *windowId, BOOL *outSignedOut);
BOOL DPPasskeyOpenOriginSynthetic(NSString *session, NSString *origin);
BOOL DPPasskeyOpenOriginFallback(NSString *session, NSString *origin, NSString *pagePath);
NSDictionary *DPPasskeyExecuteWebAuthnWithCancel(NSString *session, NSString *targetId, NSString *kind, NSString *origin, NSDictionary *options, int cancelFd, BOOL *outCancelled, BOOL *outTargetClosed);
NSString *DPPasskeyPageScript(NSString *title, NSString *detail);
