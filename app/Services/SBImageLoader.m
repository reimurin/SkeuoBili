#import "SBImageLoader.h"
#import "SBCoreClient.h"
#import "SBSettings.h"

@interface SBImageLoader ()
@property (nonatomic, strong) NSCache *memCache;
@property (nonatomic, strong) NSMutableSet *inflight;
@end

@implementation SBImageLoader

+ (instancetype)shared {
    static SBImageLoader *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        inst = [[SBImageLoader alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _memCache = [[NSCache alloc] init];
        // Strict memory cap for 512MB iPad mini 1 (~12MB max decoded images)
        _memCache.totalCostLimit = 12 * 1024 * 1024;
        _memCache.countLimit = 120;
        _inflight = [NSMutableSet set];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(clearMemoryCache)
                                                     name:UIApplicationDidReceiveMemoryWarningNotification
                                                   object:nil];
    }
    return self;
}

- (void)clearMemoryCache {
    [self.memCache removeAllObjects];
}

- (UIImage *)downsampleData:(NSData *)data toSize:(CGSize)ptSize {
    if (!data.length) return nil;
    UIImage *raw = [UIImage imageWithData:data];
    if (!raw) return nil;
    CGFloat scale = [[UIScreen mainScreen] scale];
    CGSize px = CGSizeMake(MAX(1.0f, ptSize.width * scale), MAX(1.0f, ptSize.height * scale));
    if (raw.size.width * raw.scale <= px.width * 1.25f && raw.size.height * raw.scale <= px.height * 1.25f) {
        return raw;
    }
    // Aspect fill thumbnail decode saves huge RAM on A5!
    CGFloat rw = raw.size.width, rh = raw.size.height;
    CGFloat ratio = MAX(ptSize.width / MAX(1.0f, rw), ptSize.height / MAX(1.0f, rh));
    CGSize drawSz = CGSizeMake(rw * ratio, rh * ratio);
    CGRect drawRect = CGRectMake((ptSize.width - drawSz.width) * 0.5f,
                                 (ptSize.height - drawSz.height) * 0.5f,
                                 drawSz.width, drawSz.height);
    UIGraphicsBeginImageContextWithOptions(ptSize, YES, scale);
    [raw drawInRect:drawRect];
    UIImage *thumb = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return thumb ?: raw;
}

- (void)loadImageURL:(NSString *)rawURL intoImageView:(UIImageView *)imageView targetSize:(CGSize)size {
    UIImage *placeholder = [UIImage imageNamed:@"cover_placeholder.png"];
    imageView.image = placeholder;
    if ([SBSettings shared].noImageMode || !rawURL.length) return;

    NSString *key = [NSString stringWithFormat:@"%@|%.0fx%.0f", rawURL, size.width, size.height];
    imageView.accessibilityIdentifier = key;

    UIImage *cached = [self.memCache objectForKey:key];
    if (cached) {
        imageView.image = cached;
        return;
    }

    // Check if it's a local file path
    if ([rawURL hasPrefix:@"/"]) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            NSData *data = [NSData dataWithContentsOfFile:rawURL];
            UIImage *img = [self downsampleData:data toSize:size];
            if (img) {
                NSUInteger cost = (NSUInteger)(img.size.width * img.size.height * img.scale * img.scale * 4);
                [self.memCache setObject:img forKey:key cost:cost];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if ([imageView.accessibilityIdentifier isEqualToString:key]) {
                        imageView.image = img;
                    }
                });
            }
        });
        return;
    }

    NSString *proxyPath = [SBCoreClient coverProxyURL:rawURL];
    __weak UIImageView *weakIV = imageView;
    [[SBCoreClient shared] fetchRawData:proxyPath completion:^(NSData *data) {
        if (!data.length) return;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            UIImage *img = [self downsampleData:data toSize:size];
            if (img) {
                NSUInteger cost = (NSUInteger)(img.size.width * img.size.height * img.scale * img.scale * 4);
                [self.memCache setObject:img forKey:key cost:cost];
                dispatch_async(dispatch_get_main_queue(), ^{
                    UIImageView *iv = weakIV;
                    if (iv && [iv.accessibilityIdentifier isEqualToString:key]) {
                        iv.image = img;
                    }
                });
            }
        });
    }];
}

@end
