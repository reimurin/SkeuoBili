#import <UIKit/UIKit.h>

@interface SBDetailViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UIActionSheetDelegate, UIAlertViewDelegate>

- (instancetype)initWithSummary:(NSDictionary *)summary;
- (instancetype)initWithOfflineTask:(NSDictionary *)task;

@end
