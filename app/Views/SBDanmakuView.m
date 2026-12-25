#import "SBDanmakuView.h"
#import <QuartzCore/QuartzCore.h>

// GPU-accelerated CoreAnimation danmaku item: 60fps smooth on A5 PowerVR SGX543MP2!
@interface SBDMActiveItem : NSObject
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, assign) NSInteger line;
@property (nonatomic, assign) NSInteger mode; // 1=scroll, 4=bottom, 5=top
@property (nonatomic, assign) NSTimeInterval spawnMediaTime;
@property (nonatomic, assign) NSTimeInterval spawnVideoTime;
@property (nonatomic, assign) NSTimeInterval duration;
@property (nonatomic, assign) CGFloat startX;
@property (nonatomic, assign) CGFloat endX;
@property (nonatomic, assign) CGFloat textWidth;
@end

@implementation SBDMActiveItem
@end

@interface SBDanmakuView ()
@property (nonatomic, strong) NSArray *allItems;
@property (nonatomic, assign) NSInteger cursor;
@property (nonatomic, strong) NSMutableArray *activeItems;
@property (nonatomic, strong) NSMutableArray *labelPool;
@property (nonatomic, assign) NSTimeInterval lastVideoTime;
@property (nonatomic, assign) BOOL currentlyPlaying;
@end

@implementation SBDanmakuView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        self.backgroundColor = [UIColor clearColor];
        _danmakuEnabled = YES;
        _danmakuAlpha = 0.90f;
        _danmakuFontSize = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 22.0f : 18.0f;
        _maxLines = 6;
        _playbackRate = 1.0f;
        _activeItems = [NSMutableArray array];
        _labelPool = [NSMutableArray array];
        _lastVideoTime = -1;
        _currentlyPlaying = YES;
    }
    return self;
}

- (void)loadItems:(NSArray *)items {
    [self clearActive];
    self.allItems = items ?: @[];
    self.cursor = 0;
    self.lastVideoTime = -1;
}

- (void)clearActive {
    for (SBDMActiveItem *a in self.activeItems) {
        [a.label.layer removeAllAnimations];
        a.label.layer.speed = 1.0f;
        a.label.layer.timeOffset = 0.0;
        a.label.layer.beginTime = 0.0;
        a.label.hidden = YES;
        [self.labelPool addObject:a.label];
    }
    [self.activeItems removeAllObjects];
}

- (void)seekToTime:(NSTimeInterval)time {
    [self clearActive];
    self.lastVideoTime = time;
    NSInteger idx = 0;
    for (NSDictionary *d in self.allItems) {
        if ([d[@"t"] doubleValue] >= time) break;
        idx++;
    }
    self.cursor = idx;
}

- (void)setPlaying:(BOOL)playing rate:(float)rate {
    if (rate < 0.25f) rate = 1.0f;
    BOOL wasPlaying = self.currentlyPlaying;
    float oldRate = self.playbackRate;
    self.currentlyPlaying = playing;
    self.playbackRate = rate;

    if (wasPlaying == playing && fabsf(oldRate - rate) < 0.01f) return;

    CFTimeInterval now = CACurrentMediaTime();
    for (SBDMActiveItem *a in self.activeItems) {
        if (a.mode != 1) continue;
        CALayer *l = a.label.layer;
        CALayer *sup = l.superlayer ?: self.layer;
        CFTimeInterval parentNow = [sup convertTime:now fromLayer:nil];
        // Exact Apple CAMediaTiming invariant: t_local = (t_parent - beginTime) * speed + timeOffset
        if (!playing) {
            if (l.speed != 0.0f) {
                CFTimeInterval localNow = [l convertTime:now fromLayer:nil];
                l.speed = 0.0f;
                l.timeOffset = localNow;
                l.beginTime = parentNow;
            }
        } else {
            CFTimeInterval localNow = (l.speed == 0.0f) ? l.timeOffset : [l convertTime:now fromLayer:nil];
            l.speed = rate;
            l.timeOffset = localNow;
            l.beginTime = parentNow;
        }
    }
}

- (void)applyVisualPrefs {
    for (SBDMActiveItem *a in self.activeItems) {
        a.label.alpha = self.danmakuAlpha;
    }
    if (!self.danmakuEnabled) {
        [self clearActive];
    }
}

- (UILabel *)obtainLabel {
    UILabel *lbl = nil;
    if (self.labelPool.count > 0) {
        lbl = self.labelPool.lastObject;
        [self.labelPool removeLastObject];
    } else {
        lbl = [[UILabel alloc] init];
        lbl.backgroundColor = [UIColor clearColor];
        lbl.opaque = NO;
        // Soft thin shadow without heavy offscreen blur keeps 60fps rock-solid on A5
        lbl.shadowColor = [UIColor colorWithWhite:0.0f alpha:0.80f];
        lbl.shadowOffset = CGSizeMake(1.0f, 1.0f);
        [self addSubview:lbl];
    }
    [lbl.layer removeAllAnimations];
    lbl.layer.speed = 1.0f;
    lbl.layer.timeOffset = 0.0;
    lbl.layer.beginTime = 0.0;
    lbl.hidden = NO;
    return lbl;
}

- (UIColor *)colorFromInt:(uint32_t)c {
    CGFloat r = ((c >> 16) & 0xff) / 255.0f;
    CGFloat g = ((c >> 8) & 0xff) / 255.0f;
    CGFloat b = (c & 0xff) / 255.0f;
    return [UIColor colorWithRed:r green:g blue:b alpha:1.0f];
}

- (NSInteger)pickScrollLineForTextWidth:(CGFloat)w atVideoTime:(NSTimeInterval)now viewWidth:(CGFloat)vw {
    NSInteger lines = MAX(1, self.maxLines);
    for (NSInteger line = 0; line < lines; line++) {
        BOOL ok = YES;
        for (SBDMActiveItem *a in self.activeItems) {
            if (a.mode == 1 && a.line == line) {
                NSTimeInterval elapsed = now - a.spawnVideoTime;
                CGFloat frac = (CGFloat)(elapsed / MAX(0.1, a.duration));
                CGFloat curX = a.startX + (a.endX - a.startX) * frac;
                if (curX + a.textWidth > vw - 20.0f) {
                    ok = NO;
                    break;
                }
            }
        }
        if (ok) return line;
    }
    return -1;
}

- (void)spawnText:(NSString *)text color:(uint32_t)color mode:(NSInteger)mode atVideoTime:(NSTimeInterval)now force:(BOOL)force {
    if (!self.danmakuEnabled || !text.length) return;
    if (!force && self.activeItems.count >= (NSUInteger)(self.maxLines * 3 + 4)) return;

    CGFloat vw = self.bounds.size.width;
    CGFloat vh = self.bounds.size.height;
    if (vw < 80 || vh < 40) return;

    UIFont *font = [UIFont fontWithName:@"STHeitiSC-Medium" size:self.danmakuFontSize] ?: [UIFont boldSystemFontOfSize:self.danmakuFontSize];
    CGSize sz = [text sizeWithFont:font constrainedToSize:CGSizeMake(1400.0f, 64.0f)];
    CGFloat lineH = self.danmakuFontSize + 9.0f;
    NSTimeInterval dur = (mode == 4 || mode == 5) ? 4.0 : 6.8;

    NSInteger line = -1;
    if (mode == 4 || mode == 5) {
        NSInteger maxL = MAX(1, MIN(4, self.maxLines));
        for (NSInteger i = 0; i < maxL; i++) {
            BOOL busy = NO;
            for (SBDMActiveItem *a in self.activeItems) {
                if (a.mode == mode && a.line == i) { busy = YES; break; }
            }
            if (!busy) { line = i; break; }
        }
        if (line < 0) {
            if (!force) return;
            line = 0;
        }
    } else {
        line = [self pickScrollLineForTextWidth:sz.width atVideoTime:now viewWidth:vw];
        if (line < 0) {
            if (!force) return;
            line = 0;
        }
    }

    UILabel *lbl = [self obtainLabel];
    lbl.font = font;
    lbl.text = text;
    lbl.textColor = [self colorFromInt:color];
    lbl.alpha = self.danmakuAlpha;
    if (force) {
        lbl.layer.borderWidth = 1.0f;
        lbl.layer.borderColor = [UIColor whiteColor].CGColor;
    } else {
        lbl.layer.borderWidth = 0.0f;
    }

    CGFloat y = (mode == 4)
        ? (vh - 48.0f - (line + 1) * lineH)
        : (10.0f + line * lineH);
    CGFloat labelW = ceilf(sz.width) + 8.0f;
    CGFloat labelH = ceilf(sz.height) + 2.0f;
    CGFloat startX = (mode == 4 || mode == 5) ? floorf((vw - labelW) * 0.5f) : vw;
    CGFloat endX = (mode == 4 || mode == 5) ? startX : -labelW - 16.0f;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    lbl.frame = CGRectMake(startX, y, labelW, labelH);
    [CATransaction commit];

    // Hardware-interpolated 60fps CoreAnimation translation!
    if (mode == 1) {
        CGFloat fromCenterX = startX + labelW * 0.5f;
        CGFloat toCenterX = endX + labelW * 0.5f;
        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"position.x"];
        anim.fromValue = @(fromCenterX);
        anim.toValue = @(toCenterX);
        anim.duration = dur;
        anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        anim.removedOnCompletion = NO;
        anim.fillMode = kCAFillModeForwards;
        // Anchor layer timing cleanly at "now" so spawning at 0.75x/1.5x/2.0x NEVER jumps or freezes!
        CALayer *sup = lbl.layer.superlayer ?: self.layer;
        lbl.layer.beginTime = [sup convertTime:CACurrentMediaTime() fromLayer:nil];
        lbl.layer.timeOffset = 0.0;
        lbl.layer.speed = self.currentlyPlaying ? self.playbackRate : 0.0f;
        [lbl.layer addAnimation:anim forKey:@"dmScroll"];
    }

    SBDMActiveItem *item = [[SBDMActiveItem alloc] init];
    item.label = lbl;
    item.line = line;
    item.mode = mode;
    item.spawnMediaTime = CACurrentMediaTime();
    item.spawnVideoTime = now;
    item.duration = dur;
    item.startX = startX;
    item.endX = endX;
    item.textWidth = labelW;
    [self.activeItems addObject:item];
}

- (void)insertLocalDanmakuText:(NSString *)text color:(uint32_t)color mode:(NSInteger)mode atTime:(NSTimeInterval)t {
    [self spawnText:text color:color mode:mode atVideoTime:t force:YES];
}

- (void)updatePlaybackTime:(NSTimeInterval)currentTime playing:(BOOL)isPlaying {
    if (!self.danmakuEnabled) {
        if (self.activeItems.count > 0) [self clearActive];
        return;
    }
    if (self.lastVideoTime >= 0 && fabs(currentTime - self.lastVideoTime) > 2.5) {
        [self seekToTime:currentTime];
    }
    self.lastVideoTime = currentTime;

    // Keep active GPU layers synced with play/pause & playback rate
    if (self.currentlyPlaying != isPlaying) {
        [self setPlaying:isPlaying rate:self.playbackRate];
    }

    // Spawn due items
    if (isPlaying && self.allItems.count > 0) {
        while (self.cursor < (NSInteger)self.allItems.count) {
            NSDictionary *d = self.allItems[self.cursor];
            NSTimeInterval t = [d[@"t"] doubleValue];
            if (t > currentTime) break;
            if (currentTime - t <= 1.2) {
                NSInteger m = [d[@"m"] integerValue];
                uint32_t c = (uint32_t)[d[@"c"] unsignedIntValue];
                [self spawnText:d[@"x"] color:c mode:(m == 4 || m == 5 ? m : 1) atVideoTime:currentTime force:NO];
            }
            self.cursor++;
        }
    }

    // Reclaim finished labels (GPU already drove their 60fps animation!)
    NSMutableArray *expired = nil;
    for (SBDMActiveItem *a in self.activeItems) {
        NSTimeInterval elapsed = currentTime - a.spawnVideoTime;
        if (elapsed >= a.duration + 0.35 || elapsed < -0.5) {
            if (!expired) expired = [NSMutableArray array];
            [expired addObject:a];
        }
    }
    if (expired) {
        for (SBDMActiveItem *a in expired) {
            [a.label.layer removeAllAnimations];
            a.label.layer.speed = 1.0f;
            a.label.layer.timeOffset = 0.0;
            a.label.layer.beginTime = 0.0;
            a.label.hidden = YES;
            [self.labelPool addObject:a.label];
            [self.activeItems removeObject:a];
        }
    }
}

@end
