#import "StdPatch/Hide.h"

extern DPPatch DPHideSetupSuggestions;

BOOL DPIsCollapsedSetupRow(NSTableView *table, NSInteger row);
CGFloat DPUncollapsedSuggestionRowHeight(NSTableView *table, NSInteger row);
