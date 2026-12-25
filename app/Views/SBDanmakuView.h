#import <UIKit/UIKit.h>

@interface SBDanmakuView : UIView

@property (nonatomic, assign) BOOL danmakuEnabled;
@property (nonatomic, assign) float danmakuAlpha;
@property (nonatomic, assign) float danmakuFontSize;
@property (nonatomic, assign) NSInteger maxLines;
@property (nonatomic, assign) float playbackRate; // synced with AVPlayer (0.75..2.0)

- (void)loadItems:(NSArray *)items;
- (void)updatePlaybackTime:(NSTimeInterval)currentTime playing:(BOOL)isPlaying;
- (void)seekToTime:(NSTimeInterval)time;
- (void)setPlaying:(BOOL)playing rate:(float)rate;
- (void)insertLocalDanmakuText:(NSString *)text color:(uint32_t)color mode:(NSInteger)mode atTime:(NSTimeInterval)t;
- (void)clearActive;
- (void)applyVisualPrefs;

@end
