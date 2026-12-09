#import <Foundation/Foundation.h>

typedef NS_ENUM(NSUInteger, DPTidyRunPhase) { DPTidyReadingTabs, DPTidyAskingModel, DPTidyApplyingGroups };

@interface DPTidyRun : NSObject
@property (nonatomic) DPTidyRunPhase phase;
@end

DPTidyRun *DPTidyActiveRun(void);
