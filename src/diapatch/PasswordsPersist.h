#import <Foundation/Foundation.h>

BOOL DPIsPasswordsPersistOrigin(NSString *home, const char *origin);
int DPRunPasswordsPersistClient(NSString *home, NSString *app, const char *origin);
int DPRunPasswordsPersistDaemon(NSString *home, NSString *app);
void DPStopPasswordsPersistDaemon(NSString *home);
void DPStopOutdatedPasswordsPersistDaemon(NSString *home);  // Leaves one that can hand its session to the next install.
