#import <UIKit/UIKit.h>

@interface SBImageLoader : NSObject

+ (instancetype)shared;
- (void)loadImageURL:(NSString *)rawURL intoImageView:(UIImageView *)imageView targetSize:(CGSize)size;
- (void)clearMemoryCache;

@end
