#import <UIKit/UIKit.h>

@interface SBPlayerViewController : UIViewController <UIActionSheetDelegate, UIAlertViewDelegate>

- (instancetype)initWithVideo:(NSDictionary *)video
                          cid:(unsigned long long)cid
                         part:(NSInteger)part
                    partTitle:(NSString *)partTitle
                    offlineId:(NSString *)offlineId
                  resumeAtSec:(NSInteger)resumeSec;

@end
