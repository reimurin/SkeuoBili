#import <UIKit/UIKit.h>

@interface SBVideoCell : UITableViewCell

@property (nonatomic, strong) UIImageView *coverView;
@property (nonatomic, strong) UILabel *durationLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *ownerLabel;
@property (nonatomic, strong) UILabel *statLabel;

- (void)configureWithDict:(NSDictionary *)item;
+ (CGFloat)preferredHeight;

@end
