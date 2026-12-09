#import "StdPatch/StdPatch.h"

extern DPPatch DPAppIcon;

NSImage *DPClearTile(NSImage *icon, BOOL dark);
void DPDrawOwnTile(void);
BOOL DPOwnTileInDock(void);
void DPInstallDockTile(void);
void DPResumeOwnTile(BOOL linked, BOOL enabled);
