#import <UIKit/UIKit.h>

@interface SBTheme : NSObject

+ (void)applyGlobalAppearance;
+ (BOOL)isPad;

// Classic iOS 6 skeuomorphic palette (retro Bilibili sakura-rose + slate + linen)
+ (UIColor *)pinstripeColor;
+ (UIColor *)darkLinenColor;
+ (UIColor *)accentPinkColor;
+ (UIColor *)accentBlueColor;
+ (UIColor *)cardColor;
+ (UIColor *)cardBorderColor;
+ (UIColor *)primaryTextColor;
+ (UIColor *)secondaryTextColor;
+ (UIColor *)badgeGreenColor;

// Typography
+ (UIFont *)titleFont:(CGFloat)size;
+ (UIFont *)bodyFont:(CGFloat)size;
+ (UIFont *)boldFont:(CGFloat)size;

// Helpers
+ (void)styleCard:(UIView *)view;
+ (UIButton *)glossyButtonWithTitle:(NSString *)title tint:(UIColor *)tint;
+ (void)applyEmbossedLight:(UILabel *)label;
+ (void)applyEmbossedDark:(UILabel *)label;
+ (NSString *)formatCount:(long long)n;
+ (NSString *)formatDuration:(NSInteger)seconds;
+ (NSString *)formatBytes:(unsigned long long)bytes;
+ (UIImage *)imageFromColor:(UIColor *)top bottom:(UIColor *)bottom height:(CGFloat)h cornerRadius:(CGFloat)r;

@end
