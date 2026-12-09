#import <Foundation/Foundation.h>

typedef NS_ENUM(NSUInteger, DPTidyRunPhase) { DPTidyReadingTabs, DPTidyAskingModel, DPTidyApplyingGroups };

@interface DPTidyRun : NSObject
@property (nonatomic) DPTidyRunPhase phase;
@property (nonatomic, copy) dispatch_block_t onStop;
@end

DPTidyRun *DPTidyActiveRun(void);
