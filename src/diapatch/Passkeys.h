#import <Foundation/Foundation.h>

int DPRunPasskeyHost(NSString *home);
int DPRunPasskeyHostForApp(NSString *home, NSString *app);
int DPRunPasskeyDaemon(NSString *home, NSString *app);
void DPStopPasskeyDaemon(NSString *home);
