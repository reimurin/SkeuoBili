#import <UIKit/UIKit.h>

@interface SBCacheSelectViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UIActionSheetDelegate>
- (instancetype)initWithVideoDetail:(NSDictionary *)detail;
@end
