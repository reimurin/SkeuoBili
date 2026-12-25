#import "SBTheme.h"
#import "../Services/SBSettings.h"
#import <QuartzCore/QuartzCore.h>

@implementation SBTheme

+ (BOOL)isPad {
    return (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad);
}

+ (void)applyGlobalAppearance {
    UIImage *navBg = [UIImage imageNamed:@"nav_bar_bg.png"];
    if (navBg) {
        [[UINavigationBar appearance] setBackgroundImage:navBg forBarMetrics:UIBarMetricsDefault];
    }
    [[UINavigationBar appearance] setTintColor:[UIColor colorWithRed:0.62f green:0.24f blue:0.38f alpha:1.0f]];
    NSDictionary *attrs = @{
        UITextAttributeFont: [self titleFont:19.0f],
        UITextAttributeTextColor: [UIColor whiteColor],
        UITextAttributeTextShadowColor: [UIColor colorWithWhite:0.0f alpha:0.55f],
        UITextAttributeTextShadowOffset: [NSValue valueWithUIOffset:UIOffsetMake(0, -1)]
    };
    [[UINavigationBar appearance] setTitleTextAttributes:attrs];

    [[UITabBar appearance] setTintColor:[UIColor colorWithRed:0.13f green:0.13f blue:0.15f alpha:1.0f]];
    [[UITabBar appearance] setSelectedImageTintColor:[self accentPinkColor]];
}

+ (UIColor *)pinstripeColor {
    static UIColor *c = nil;
    if (!c) {
        CGSize sz = CGSizeMake(8.0f, 8.0f);
        UIGraphicsBeginImageContextWithOptions(sz, YES, 0.0f);
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:0.86f green:0.87f blue:0.89f alpha:1.0f].CGColor);
        CGContextFillRect(ctx, CGRectMake(0, 0, sz.width, sz.height));
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:0.90f green:0.91f blue:0.93f alpha:1.0f].CGColor);
        CGContextFillRect(ctx, CGRectMake(0, 0, 2.0f, sz.height));
        CGContextFillRect(ctx, CGRectMake(4.0f, 0, 2.0f, sz.height));
        UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        c = [UIColor colorWithPatternImage:img];
    }
    return c;
}

+ (UIColor *)darkLinenColor {
    static UIColor *c = nil;
    if (!c) {
        CGSize sz = CGSizeMake(12.0f, 12.0f);
        UIGraphicsBeginImageContextWithOptions(sz, YES, 0.0f);
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:0.16f green:0.17f blue:0.20f alpha:1.0f].CGColor);
        CGContextFillRect(ctx, CGRectMake(0, 0, sz.width, sz.height));
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithWhite:1.0f alpha:0.035f].CGColor);
        for (CGFloat i = 0; i < sz.width; i += 3.0f) {
            CGContextFillRect(ctx, CGRectMake(i, 0, 1.0f, sz.height));
            CGContextFillRect(ctx, CGRectMake(0, i, sz.width, 1.0f));
        }
        UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        c = [UIColor colorWithPatternImage:img];
    }
    return c;
}

+ (UIColor *)accentPinkColor {
    return [UIColor colorWithRed:0.92f green:0.39f blue:0.56f alpha:1.0f];
}

+ (UIColor *)accentBlueColor {
    return [UIColor colorWithRed:0.20f green:0.52f blue:0.80f alpha:1.0f];
}

+ (UIColor *)badgeGreenColor {
    return [UIColor colorWithRed:0.19f green:0.60f blue:0.34f alpha:1.0f];
}

+ (UIColor *)cardColor {
    return [UIColor colorWithRed:0.98f green:0.98f blue:0.985f alpha:1.0f];
}

+ (UIColor *)cardBorderColor {
    return [UIColor colorWithRed:0.72f green:0.73f blue:0.76f alpha:1.0f];
}

+ (UIColor *)primaryTextColor {
    return [UIColor colorWithRed:0.13f green:0.14f blue:0.17f alpha:1.0f];
}

+ (UIColor *)secondaryTextColor {
    return [UIColor colorWithRed:0.40f green:0.42f blue:0.47f alpha:1.0f];
}

// Authentic crisp Chinese typography for iOS 6, globally scaled by user preference
+ (CGFloat)scaled:(CGFloat)size {
    float s = [SBSettings shared].uiFontScale;
    if (s < 0.85f) s = 1.0f;
    return floorf(size * s + 0.5f);
}

+ (UIFont *)titleFont:(CGFloat)size {
    CGFloat sz = [self scaled:size];
    return [UIFont fontWithName:@"STHeitiSC-Medium" size:sz] ?: [UIFont boldSystemFontOfSize:sz];
}

+ (UIFont *)boldFont:(CGFloat)size {
    CGFloat sz = [self scaled:size];
    return [UIFont fontWithName:@"STHeitiSC-Medium" size:sz] ?: [UIFont boldSystemFontOfSize:sz];
}

+ (UIFont *)bodyFont:(CGFloat)size {
    CGFloat sz = [self scaled:size];
    return [UIFont fontWithName:@"STHeitiSC-Light" size:sz] ?: [UIFont systemFontOfSize:sz];
}

// ZERO offscreen shadow/rasterization so A5 rotates & scrolls at silky 60fps!
+ (void)styleCard:(UIView *)view {
    view.backgroundColor = [self cardColor];
    view.layer.cornerRadius = 7.0f;
    view.layer.borderWidth = 1.0f;
    view.layer.borderColor = [self cardBorderColor].CGColor;
    view.layer.shouldRasterize = NO;
    view.layer.shadowOpacity = 0.0f;
}

+ (UIImage *)imageFromColor:(UIColor *)top bottom:(UIColor *)bottom height:(CGFloat)h cornerRadius:(CGFloat)r {
    CGFloat w = MAX(20.0f, r * 2.0f + 4.0f);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(w, h), NO, 0.0f);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5f, 0.5f, w - 1.0f, h - 1.0f) cornerRadius:r];
    CGContextSaveGState(ctx);
    [path addClip];

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    NSArray *colors = @[(id)top.CGColor, (id)bottom.CGColor];
    CGGradientRef grad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(ctx, grad, CGPointMake(0, 0), CGPointMake(0, h), 0);
    CGGradientRelease(grad);

    CGContextSetFillColorWithColor(ctx, [UIColor colorWithWhite:1.0f alpha:0.22f].CGColor);
    CGContextFillRect(ctx, CGRectMake(0, 0, w, h * 0.48f));
    CGColorSpaceRelease(cs);

    CGContextRestoreGState(ctx);
    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:0.0f alpha:0.26f].CGColor);
    CGContextSetLineWidth(ctx, 1.0f);
    [path stroke];

    UIImage *raw = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [raw stretchableImageWithLeftCapWidth:(NSInteger)(r + 1) topCapHeight:(NSInteger)(h * 0.5f)];
}

+ (UIButton *)glossyButtonWithTitle:(NSString *)title tint:(UIColor *)tint {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [tint getRed:&r green:&g blue:&b alpha:&a];
    UIColor *top = [UIColor colorWithRed:MIN(1.0f, r + 0.12f) green:MIN(1.0f, g + 0.12f) blue:MIN(1.0f, b + 0.12f) alpha:1.0f];
    UIColor *bot = [UIColor colorWithRed:MAX(0.0f, r - 0.14f) green:MAX(0.0f, g - 0.14f) blue:MAX(0.0f, b - 0.14f) alpha:1.0f];
    UIImage *bg = [self imageFromColor:top bottom:bot height:34.0f cornerRadius:6.0f];
    UIImage *bgHi = [self imageFromColor:bot bottom:top height:34.0f cornerRadius:6.0f];

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    [btn setBackgroundImage:bg forState:UIControlStateNormal];
    [btn setBackgroundImage:bgHi forState:UIControlStateHighlighted];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [btn setTitleShadowColor:[UIColor colorWithWhite:0.0f alpha:0.50f] forState:UIControlStateNormal];
    btn.titleLabel.shadowOffset = CGSizeMake(0, -1);
    btn.titleLabel.font = [self boldFont:13.5f];
    return btn;
}

+ (void)applyEmbossedLight:(UILabel *)label {
    label.shadowColor = [UIColor colorWithWhite:1.0f alpha:0.85f];
    label.shadowOffset = CGSizeMake(0.0f, 1.0f);
}

+ (void)applyEmbossedDark:(UILabel *)label {
    label.shadowColor = [UIColor colorWithWhite:0.0f alpha:0.55f];
    label.shadowOffset = CGSizeMake(0.0f, -1.0f);
}

+ (NSString *)formatCount:(long long)n {
    if (n >= 100000000LL) return [NSString stringWithFormat:@"%.1f亿", n / 100000000.0];
    if (n >= 10000LL) return [NSString stringWithFormat:@"%.1f万", n / 10000.0];
    return [NSString stringWithFormat:@"%lld", MAX(0LL, n)];
}

+ (NSString *)formatDuration:(NSInteger)seconds {
    if (seconds < 0) seconds = 0;
    NSInteger h = seconds / 3600;
    NSInteger m = (seconds % 3600) / 60;
    NSInteger s = seconds % 60;
    if (h > 0) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)h, (long)m, (long)s];
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)m, (long)s];
}

+ (NSString *)formatBytes:(unsigned long long)bytes {
    if (bytes >= 1073741824ULL) return [NSString stringWithFormat:@"%.2f GB", bytes / 1073741824.0];
    if (bytes >= 1048576ULL) return [NSString stringWithFormat:@"%.1f MB", bytes / 1048576.0];
    if (bytes >= 1024ULL) return [NSString stringWithFormat:@"%.0f KB", bytes / 1024.0];
    return [NSString stringWithFormat:@"%llu B", bytes];
}

@end
