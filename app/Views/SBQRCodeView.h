#import <UIKit/UIKit.h>

@interface SBQRCodeView : UIView
@property (nonatomic, strong) NSArray *matrixRows; // array of "0101..." strings from Rust core
@end
