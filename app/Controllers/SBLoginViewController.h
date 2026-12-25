#import <UIKit/UIKit.h>

@interface SBLoginViewController : UIViewController <UIAlertViewDelegate>
@property (nonatomic, copy) void (^onLoginSuccess)(NSDictionary *account);
@end
