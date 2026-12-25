#import <Foundation/Foundation.h>

extern NSString *const SBFontScaleDidChangeNotification;

@interface SBSettings : NSObject

+ (instancetype)shared;

@property (nonatomic, assign) NSInteger defaultQuality;     // 80=1080P, 64=720P, 16=360P
@property (nonatomic, copy) NSString *streamMode;           // @"auto" | @"mp4"
@property (nonatomic, assign) float uiFontScale;            // 0.90..1.40 (default 1.15 on iPad, 1.05 on iPhone)
@property (nonatomic, assign) BOOL danmakuEnabled;
@property (nonatomic, assign) float danmakuAlpha;           // 0.3..1.0
@property (nonatomic, assign) float danmakuFontSize;        // 12..22
@property (nonatomic, assign) NSInteger danmakuMaxLines;    // 3..10 (A5 safe default 6)
@property (nonatomic, assign) BOOL noImageMode;
@property (nonatomic, assign) BOOL incognitoMode;
@property (nonatomic, assign) BOOL autoSyncCloudHistory;
@property (nonatomic, assign) BOOL showAdvancedSettings;
@property (nonatomic, copy) NSString *customApiBase;
@property (nonatomic, strong) NSMutableArray *searchHistory;

- (void)addSearchKeyword:(NSString *)kw;
- (void)clearSearchHistory;
- (void)save;

+ (NSString *)labelForQuality:(NSInteger)qn;

@end
