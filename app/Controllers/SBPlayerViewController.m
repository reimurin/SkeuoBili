#import "SBPlayerViewController.h"
#import "../Views/SBDanmakuView.h"
#import "../Theme/SBTheme.h"
#import "../Services/SBCoreClient.h"
#import "../Services/SBSettings.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <MediaPlayer/MediaPlayer.h>

@interface SBPlayerViewController ()
@property (nonatomic, strong) NSDictionary *video;
@property (nonatomic, assign) unsigned long long cid;
@property (nonatomic, assign) NSInteger part;
@property (nonatomic, copy) NSString *partTitle;
@property (nonatomic, copy) NSString *offlineId;
@property (nonatomic, assign) NSInteger pendingResumeSec;

@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, strong) AVPlayerLayer *playerLayer;
@property (nonatomic, strong) SBDanmakuView *danmakuView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *toastLabel;

@property (nonatomic, strong) UIView *topBar;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIView *bottomBar;
@property (nonatomic, strong) UIButton *playBtn;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UIButton *dmToggleBtn;
@property (nonatomic, strong) UIButton *speedBtn;
@property (nonatomic, strong) UIButton *qualityBtn;

@property (nonatomic, strong) NSArray *availableQualities;
@property (nonatomic, assign) NSInteger currentQn;
@property (nonatomic, assign) float currentRate;
@property (nonatomic, assign) BOOL controlsVisible;
@property (nonatomic, assign) BOOL seeking;
@property (nonatomic, strong) NSTimer *uiTimer;
@property (nonatomic, strong) NSTimer *hideTimer;
@property (nonatomic, strong) NSTimer *reportTimer;
@property (nonatomic, assign) CGFloat panStartVal;
@property (nonatomic, assign) NSInteger panMode; // 0=none,1=seek,2=bright,3=vol
@end

@implementation SBPlayerViewController

- (instancetype)initWithVideo:(NSDictionary *)video
                          cid:(unsigned long long)cid
                         part:(NSInteger)part
                    partTitle:(NSString *)partTitle
                    offlineId:(NSString *)offlineId
                  resumeAtSec:(NSInteger)resumeSec {
    self = [super init];
    if (self) {
        _video = video ?: @{};
        _cid = cid;
        _part = MAX(1, part);
        _partTitle = partTitle ?: @"";
        _offlineId = offlineId;
        _pendingResumeSec = resumeSec;
        _currentQn = [SBSettings shared].defaultQuality;
        _currentRate = 1.0f;
        _controlsVisible = YES;
        self.wantsFullScreenLayout = YES;
    }
    return self;
}

- (BOOL)prefersStatusBarHidden { return YES; }

- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape | UIInterfaceOrientationMaskPortrait;
}
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation {
    return UIInterfaceOrientationLandscapeRight;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    [[UIApplication sharedApplication] setStatusBarHidden:YES withAnimation:UIStatusBarAnimationFade];

    // Enable hardware audio playback even when mute switch is on
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
    [[AVAudioSession sharedInstance] setActive:YES error:nil];

    self.playerLayer = [[AVPlayerLayer alloc] init];
    self.playerLayer.videoGravity = AVLayerVideoGravityResizeAspect;
    [self.view.layer addSublayer:self.playerLayer];

    // Danmaku layer
    SBSettings *st = [SBSettings shared];
    self.danmakuView = [[SBDanmakuView alloc] initWithFrame:self.view.bounds];
    self.danmakuView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.danmakuView.danmakuEnabled = st.danmakuEnabled;
    self.danmakuView.danmakuAlpha = st.danmakuAlpha;
    self.danmakuView.danmakuFontSize = st.danmakuFontSize;
    self.danmakuView.maxLines = st.danmakuMaxLines;
    [self.view addSubview:self.danmakuView];

    // Gestures
    UITapGestureRecognizer *singleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleControls)];
    singleTap.numberOfTapsRequired = 1;
    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(togglePlayPause)];
    doubleTap.numberOfTapsRequired = 2;
    [singleTap requireGestureRecognizerToFail:doubleTap];
    [self.view addGestureRecognizer:singleTap];
    [self.view addGestureRecognizer:doubleTap];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [self.view addGestureRecognizer:pan];

    // Loading spinner
    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    self.spinner.center = CGPointMake(self.view.bounds.size.width * 0.5f, self.view.bounds.size.height * 0.5f);
    self.spinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [self.spinner startAnimating];
    [self.view addSubview:self.spinner];

    // Toast overlay
    self.toastLabel = [[UILabel alloc] init];
    self.toastLabel.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.78f];
    self.toastLabel.textColor = [UIColor whiteColor];
    self.toastLabel.font = [SBTheme boldFont:13.0f];
    self.toastLabel.textAlignment = NSTextAlignmentCenter;
    self.toastLabel.layer.cornerRadius = 6.0f;
    self.toastLabel.layer.masksToBounds = YES;
    self.toastLabel.alpha = 0.0f;
    [self.view addSubview:self.toastLabel];

    [self buildHUD];
    [self loadDanmaku];
    [self startPlaybackWithQn:self.currentQn];
}

- (void)buildHUD {
    // Top glossy translucent bar
    self.topBar = [[UIView alloc] init];
    self.topBar.backgroundColor = [UIColor colorWithWhite:0.08f alpha:0.82f];
    [self.view addSubview:self.topBar];

    UIButton *backBtn = [SBTheme glossyButtonWithTitle:@"← 返回" tint:[UIColor colorWithWhite:0.30f alpha:1.0f]];
    backBtn.frame = CGRectMake(10, 7, 68, 30);
    [backBtn addTarget:self action:@selector(closePlayer) forControlEvents:UIControlEventTouchUpInside];
    [self.topBar addSubview:backBtn];

    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.backgroundColor = [UIColor clearColor];
    self.titleLabel.textColor = [UIColor whiteColor];
    self.titleLabel.font = [SBTheme boldFont:14.0f];
    NSString *baseT = self.video[@"title"] ?: @"";
    self.titleLabel.text = (self.partTitle.length && self.part > 1)
        ? [NSString stringWithFormat:@"P%ld %@ — %@", (long)self.part, self.partTitle, baseT]
        : baseT;
    [self.topBar addSubview:self.titleLabel];

    UIButton *sendDmBtn = [SBTheme glossyButtonWithTitle:@"发弹幕" tint:[SBTheme accentPinkColor]];
    sendDmBtn.tag = 901;
    [sendDmBtn addTarget:self action:@selector(sendDanmakuTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.topBar addSubview:sendDmBtn];

    UIButton *dmCfgBtn = [SBTheme glossyButtonWithTitle:@"弹幕设置" tint:[UIColor colorWithWhite:0.35f alpha:1.0f]];
    dmCfgBtn.tag = 902;
    [dmCfgBtn addTarget:self action:@selector(danmakuSettingsTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.topBar addSubview:dmCfgBtn];

    // Bottom bar
    self.bottomBar = [[UIView alloc] init];
    self.bottomBar.backgroundColor = [UIColor colorWithWhite:0.08f alpha:0.84f];
    [self.view addSubview:self.bottomBar];

    self.slider = [[UISlider alloc] init];
    self.slider.minimumTrackTintColor = [SBTheme accentPinkColor];
    [self.slider addTarget:self action:@selector(sliderDown) forControlEvents:UIControlEventTouchDown];
    [self.slider addTarget:self action:@selector(sliderChanged) forControlEvents:UIControlEventValueChanged];
    [self.slider addTarget:self action:@selector(sliderUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self.bottomBar addSubview:self.slider];

    self.playBtn = [SBTheme glossyButtonWithTitle:@"暂停" tint:[SBTheme accentBlueColor]];
    [self.playBtn addTarget:self action:@selector(togglePlayPause) forControlEvents:UIControlEventTouchUpInside];
    [self.bottomBar addSubview:self.playBtn];

    self.timeLabel = [[UILabel alloc] init];
    self.timeLabel.backgroundColor = [UIColor clearColor];
    self.timeLabel.textColor = [UIColor whiteColor];
    self.timeLabel.font = [SBTheme bodyFont:12.0f];
    self.timeLabel.text = @"00:00 / 00:00";
    [self.bottomBar addSubview:self.timeLabel];

    self.dmToggleBtn = [SBTheme glossyButtonWithTitle:[SBSettings shared].danmakuEnabled ? @"弹:开" : @"弹:关"
                                                 tint:[SBSettings shared].danmakuEnabled ? [SBTheme accentPinkColor] : [UIColor colorWithWhite:0.35f alpha:1.0f]];
    [self.dmToggleBtn addTarget:self action:@selector(toggleDanmaku) forControlEvents:UIControlEventTouchUpInside];
    [self.bottomBar addSubview:self.dmToggleBtn];

    self.speedBtn = [SBTheme glossyButtonWithTitle:@"1.0x" tint:[UIColor colorWithWhite:0.35f alpha:1.0f]];
    [self.speedBtn addTarget:self action:@selector(pickSpeed) forControlEvents:UIControlEventTouchUpInside];
    [self.bottomBar addSubview:self.speedBtn];

    self.qualityBtn = [SBTheme glossyButtonWithTitle:self.offlineId.length ? @"已缓存" : [SBSettings labelForQuality:self.currentQn]
                                                tint:[UIColor colorWithWhite:0.35f alpha:1.0f]];
    [self.qualityBtn addTarget:self action:@selector(pickQuality) forControlEvents:UIControlEventTouchUpInside];
    [self.bottomBar addSubview:self.qualityBtn];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;
    self.playerLayer.frame = self.view.bounds;
    self.topBar.frame = CGRectMake(0, 0, w, 44);
    UIView *dmCfg = [self.topBar viewWithTag:902];
    UIView *sendDm = [self.topBar viewWithTag:901];
    dmCfg.frame = CGRectMake(w - 78, 7, 70, 30);
    sendDm.frame = CGRectMake(w - 144, 7, 60, 30);
    self.titleLabel.frame = CGRectMake(86, 7, MAX(80, w - 238), 30);

    self.bottomBar.frame = CGRectMake(0, h - 78, w, 78);
    self.slider.frame = CGRectMake(12, 4, w - 24, 28);
    self.playBtn.frame = CGRectMake(10, 38, 56, 32);
    self.timeLabel.frame = CGRectMake(74, 38, 120, 32);
    self.qualityBtn.frame = CGRectMake(w - 76, 38, 66, 32);
    self.speedBtn.frame = CGRectMake(w - 134, 38, 52, 32);
    self.dmToggleBtn.frame = CGRectMake(w - 196, 38, 56, 32);

    self.toastLabel.frame = CGRectMake(floorf((w - 260) * 0.5f), 58, 260, 32);
}

- (void)showToast:(NSString *)msg {
    self.toastLabel.text = msg;
    [UIView animateWithDuration:0.15 animations:^{ self.toastLabel.alpha = 1.0f; }];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideToast) object:nil];
    [self performSelector:@selector(hideToast) withObject:nil afterDelay:2.0];
}

- (void)hideToast {
    [UIView animateWithDuration:0.25 animations:^{ self.toastLabel.alpha = 0.0f; }];
}

- (void)loadDanmaku {
    NSString *bv = self.video[@"bvid"] ?: @"";
    NSString *path = [NSString stringWithFormat:@"/api/danmaku?bvid=%@&cid=%llu&max=2000",
                      [SBCoreClient urlEncode:bv], self.cid];
    [[SBCoreClient shared] getPath:path completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (ok && [json[@"items"] isKindOfClass:[NSArray class]]) {
            [self.danmakuView loadItems:json[@"items"]];
            [self showToast:[NSString stringWithFormat:@"已加载 %ld 条弹幕", (long)[json[@"count"] integerValue]]];
        }
    }];
}

- (void)startPlaybackWithQn:(NSInteger)qn {
    [self.spinner startAnimating];
    if (self.offlineId.length > 0) {
        NSString *localURL = [NSString stringWithFormat:@"%@/cache/video/%@", SBCoreBaseURL, self.offlineId];
        [self attachStreamURL:localURL];
        [self showToast:@"正在离线播放（已缓存）"];
        return;
    }

    NSString *bv = self.video[@"bvid"] ?: @"";
    NSString *mode = [SBSettings shared].streamMode ?: @"auto";
    NSString *path = [NSString stringWithFormat:@"/api/video/playurl?bvid=%@&cid=%llu&qn=%ld&mode=%@",
                      [SBCoreClient urlEncode:bv], self.cid, (long)qn, mode];
    [[SBCoreClient shared] getPath:path completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (!ok) {
            [self.spinner stopAnimating];
            [self showToast:[NSString stringWithFormat:@"播放地址获取失败：%@", err ?: @"网络错误"]];
            return;
        }
        self.availableQualities = json[@"qualities"];
        self.currentQn = [json[@"actual_qn"] integerValue];
        NSString *label = json[@"actual_label"] ?: [SBSettings labelForQuality:self.currentQn];
        [self.qualityBtn setTitle:label forState:UIControlStateNormal];

        if ([json[@"degraded"] boolValue]) {
            [self showToast:[NSString stringWithFormat:@"服务端已降级至 %@（可能需登录或限流）", label]];
        } else {
            NSString *fmt = [json[@"format"] isEqualToString:@"hls"] ? @"HLS/DASH" : @"MP4";
            [self showToast:[NSString stringWithFormat:@"%@ · %@", label, fmt]];
        }
        [self attachStreamURL:json[@"play_url"]];
    }];
}

- (void)attachStreamURL:(NSString *)urlStr {
    if (!urlStr.length) return;
    NSURL *url = [NSURL URLWithString:urlStr];
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:url];
    if (!self.player) {
        self.player = [AVPlayer playerWithPlayerItem:item];
        self.playerLayer.player = self.player;
    } else {
        [self.player replaceCurrentItemWithPlayerItem:item];
    }
    [self.player play];
    self.player.rate = self.currentRate;
    [self.playBtn setTitle:@"暂停" forState:UIControlStateNormal];

    if (self.pendingResumeSec > 3) {
        NSInteger seekSec = self.pendingResumeSec;
        self.pendingResumeSec = 0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self.player seekToTime:CMTimeMake(seekSec, 1)];
            [self.danmakuView seekToTime:seekSec];
            [self showToast:[NSString stringWithFormat:@"已续播至 %@", [SBTheme formatDuration:seekSec]]];
        });
    }

    if (!self.uiTimer) {
        self.uiTimer = [NSTimer scheduledTimerWithTimeInterval:0.05 target:self selector:@selector(onTick) userInfo:nil repeats:YES];
    }
    if (!self.reportTimer) {
        self.reportTimer = [NSTimer scheduledTimerWithTimeInterval:15.0 target:self selector:@selector(reportHistory) userInfo:nil repeats:YES];
    }
    [self scheduleHideHUD];
}

- (void)onTick {
    if (!self.player) return;
    AVPlayerItem *item = self.player.currentItem;
    if (!item) return;

    if (item.status == AVPlayerItemStatusReadyToPlay) {
        [self.spinner stopAnimating];
    } else if (item.status == AVPlayerItemStatusFailed) {
        [self.spinner stopAnimating];
        NSString *desc = item.error.localizedDescription ?: @"解码失败";
        [self showToast:[NSString stringWithFormat:@"播放出错：%@", desc]];
    }

    NSTimeInterval cur = CMTimeGetSeconds(self.player.currentTime);
    NSTimeInterval dur = CMTimeGetSeconds(item.duration);
    if (isnan(cur) || cur < 0) cur = 0;
    if (isnan(dur) || dur < 0) dur = 0;

    if (!self.seeking && dur > 0) {
        self.slider.maximumValue = (float)dur;
        self.slider.value = (float)cur;
    }
    self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@",
                           [SBTheme formatDuration:(NSInteger)cur],
                           [SBTheme formatDuration:(NSInteger)dur]];

    BOOL playing = (self.player.rate > 0.01f);
    [self.danmakuView updatePlaybackTime:cur playing:playing];
}

- (void)reportHistory {
    if (!self.player) return;
    NSTimeInterval cur = CMTimeGetSeconds(self.player.currentTime);
    if (isnan(cur) || cur < 2.0) return;
    SBSettings *st = [SBSettings shared];
    NSDictionary *payload = @{
        @"bvid": self.video[@"bvid"] ?: @"",
        @"aid": self.video[@"aid"] ?: @(0),
        @"cid": @(self.cid),
        @"part": @(self.part),
        @"part_title": self.partTitle ?: @"",
        @"title": self.video[@"title"] ?: @"",
        @"cover": self.video[@"cover"] ?: @"",
        @"owner": self.video[@"owner"] ?: @"",
        @"duration": self.video[@"duration"] ?: @(0),
        @"progress_sec": @((NSInteger)cur),
        @"incognito": @(st.incognitoMode),
        @"sync_cloud": @(st.autoSyncCloudHistory)
    };
    [[SBCoreClient shared] postPath:@"/api/history/report" jsonBody:payload completion:nil];
}

- (void)scheduleHideHUD {
    [self.hideTimer invalidate];
    self.hideTimer = [NSTimer scheduledTimerWithTimeInterval:4.5 target:self selector:@selector(autoHideHUD) userInfo:nil repeats:NO];
}

- (void)autoHideHUD {
    if (self.player.rate > 0.01f && !self.seeking) {
        self.controlsVisible = NO;
        [UIView animateWithDuration:0.25 animations:^{
            self.topBar.alpha = 0.0f;
            self.bottomBar.alpha = 0.0f;
        }];
    }
}

- (void)toggleControls {
    self.controlsVisible = !self.controlsVisible;
    [UIView animateWithDuration:0.2 animations:^{
        self.topBar.alpha = self.controlsVisible ? 1.0f : 0.0f;
        self.bottomBar.alpha = self.controlsVisible ? 1.0f : 0.0f;
    }];
    if (self.controlsVisible) [self scheduleHideHUD];
}

- (void)togglePlayPause {
    if (!self.player) return;
    if (self.player.rate > 0.01f) {
        [self.player pause];
        [self.playBtn setTitle:@"播放" forState:UIControlStateNormal];
        [self.hideTimer invalidate];
    } else {
        [self.player play];
        self.player.rate = self.currentRate;
        [self.playBtn setTitle:@"暂停" forState:UIControlStateNormal];
        [self scheduleHideHUD];
    }
}

- (void)sliderDown {
    self.seeking = YES;
    [self.hideTimer invalidate];
}

- (void)sliderChanged {
    self.timeLabel.text = [NSString stringWithFormat:@"%@ / %@",
                           [SBTheme formatDuration:(NSInteger)self.slider.value],
                           [SBTheme formatDuration:(NSInteger)self.slider.maximumValue]];
}

- (void)sliderUp {
    self.seeking = NO;
    NSTimeInterval t = self.slider.value;
    [self.player seekToTime:CMTimeMake((int64_t)(t * 1000), 1000)];
    [self.danmakuView seekToTime:t];
    [self scheduleHideHUD];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    CGPoint loc = [pan locationInView:self.view];
    CGPoint trans = [pan translationInView:self.view];
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;

    if (pan.state == UIGestureRecognizerStateBegan) {
        if (fabsf(trans.x) > fabsf(trans.y)) {
            self.panMode = 1;
            self.panStartVal = (float)CMTimeGetSeconds(self.player.currentTime);
        } else if (loc.x < w * 0.5f) {
            self.panMode = 2;
            self.panStartVal = [UIScreen mainScreen].brightness;
        } else {
            self.panMode = 3;
            self.panStartVal = [MPMusicPlayerController applicationMusicPlayer].volume;
        }
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        if (self.panMode == 1) {
            NSTimeInterval target = MAX(0, MIN(self.slider.maximumValue, self.panStartVal + (trans.x / MAX(100, w)) * 120.0));
            [self showToast:[NSString stringWithFormat:@"快进/退至 %@", [SBTheme formatDuration:(NSInteger)target]]];
            self.slider.value = (float)target;
        } else if (self.panMode == 2) {
            CGFloat b = MAX(0.05f, MIN(1.0f, self.panStartVal - trans.y / MAX(100, h)));
            [UIScreen mainScreen].brightness = b;
            [self showToast:[NSString stringWithFormat:@"亮度 %d%%", (int)(b * 100)]];
        } else if (self.panMode == 3) {
            float v = MAX(0.0f, MIN(1.0f, self.panStartVal - trans.y / MAX(100, h)));
            [MPMusicPlayerController applicationMusicPlayer].volume = v;
            [self showToast:[NSString stringWithFormat:@"音量 %d%%", (int)(v * 100)]];
        }
    } else if (pan.state == UIGestureRecognizerStateEnded) {
        if (self.panMode == 1) {
            NSTimeInterval t = self.slider.value;
            [self.player seekToTime:CMTimeMake((int64_t)(t * 1000), 1000)];
            [self.danmakuView seekToTime:t];
        }
        self.panMode = 0;
    }
}

- (void)toggleDanmaku {
    SBSettings *st = [SBSettings shared];
    st.danmakuEnabled = !st.danmakuEnabled;
    [st save];
    self.danmakuView.danmakuEnabled = st.danmakuEnabled;
    [self.dmToggleBtn setTitle:st.danmakuEnabled ? @"弹:开" : @"弹:关" forState:UIControlStateNormal];
    [self showToast:st.danmakuEnabled ? @"已开启弹幕" : @"已关闭弹幕"];
}

- (void)pickSpeed {
    UIActionSheet *as = [[UIActionSheet alloc] initWithTitle:@"播放倍速"
                                                    delegate:self
                                           cancelButtonTitle:@"取消"
                                      destructiveButtonTitle:nil
                                           otherButtonTitles:@"0.75x", @"1.0x", @"1.25x", @"1.5x", @"2.0x", nil];
    as.tag = 1;
    [as showInView:self.view];
}

- (void)pickQuality {
    if (self.offlineId.length > 0) {
        [self showToast:@"当前为离线缓存视频"];
        return;
    }
    UIActionSheet *as = [[UIActionSheet alloc] initWithTitle:@"切换清晰度"
                                                    delegate:self
                                           cancelButtonTitle:@"取消"
                                      destructiveButtonTitle:nil
                                           otherButtonTitles:nil];
    if (self.availableQualities.count > 0) {
        for (NSDictionary *q in self.availableQualities) {
            [as addButtonWithTitle:q[@"label"] ?: @"清晰度"];
        }
    } else {
        [as addButtonWithTitle:@"1080P"];
        [as addButtonWithTitle:@"720P"];
        [as addButtonWithTitle:@"360P"];
    }
    as.tag = 2;
    [as showInView:self.view];
}

- (void)danmakuSettingsTapped {
    UIActionSheet *as = [[UIActionSheet alloc] initWithTitle:@"弹幕透明度与行数"
                                                    delegate:self
                                           cancelButtonTitle:@"取消"
                                      destructiveButtonTitle:nil
                                           otherButtonTitles:@"精简（3行 · 最流畅）", @"标准（6行 · 推荐）", @"密集（8行）", @"半透明（55%）", @"清晰（90%）", nil];
    as.tag = 3;
    [as showInView:self.view];
}

- (void)sendDanmakuTapped {
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"发送弹幕"
                                                 message:@"发送前请确认已登录账号"
                                                delegate:self
                                       cancelButtonTitle:@"取消"
                                       otherButtonTitles:@"发送", nil];
    av.alertViewStyle = UIAlertViewStylePlainTextInput;
    [av textFieldAtIndex:0].placeholder = @"说点什么吧…";
    [av show];
}

- (void)alertView:(UIAlertView *)av clickedButtonAtIndex:(NSInteger)idx {
    if (idx != 1) return;
    NSString *msg = [av textFieldAtIndex:0].text ?: @"";
    if (!msg.length) return;
    NSTimeInterval cur = CMTimeGetSeconds(self.player.currentTime);
    if (isnan(cur) || cur < 0) cur = 0;
    NSDictionary *payload = @{
        @"aid": self.video[@"aid"] ?: @(0),
        @"cid": @(self.cid),
        @"msg": msg,
        @"progress_ms": @((long long)(cur * 1000)),
        @"color": @(0xffffff),
        @"mode": @(1)
    };
    [[SBCoreClient shared] postPath:@"/api/danmaku/send" jsonBody:payload completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (ok) {
            [self.danmakuView insertLocalDanmakuText:msg color:0xffffff mode:1 atTime:cur];
            [self showToast:@"弹幕已发送"];
        } else {
            [self showToast:[NSString stringWithFormat:@"发送失败：%@", err ?: @"未登录"]];
        }
    }];
}

- (void)actionSheet:(UIActionSheet *)as clickedButtonAtIndex:(NSInteger)idx {
    if (idx == as.cancelButtonIndex) return;
    NSInteger pos = idx - 1;
    if (as.tag == 1) {
        float rates[] = {0.75f, 1.0f, 1.25f, 1.5f, 2.0f};
        if (pos >= 0 && pos < 5) {
            self.currentRate = rates[pos];
            self.player.rate = self.currentRate;
            [self.speedBtn setTitle:[NSString stringWithFormat:@"%.2gx", self.currentRate] forState:UIControlStateNormal];
        }
    } else if (as.tag == 2) {
        NSInteger targetQn = 80;
        if (self.availableQualities.count > 0 && pos >= 0 && pos < (NSInteger)self.availableQualities.count) {
            targetQn = [self.availableQualities[pos][@"qn"] integerValue];
        } else {
            NSInteger vals[] = {80, 64, 16};
            if (pos >= 0 && pos < 3) targetQn = vals[pos];
        }
        self.pendingResumeSec = (NSInteger)CMTimeGetSeconds(self.player.currentTime);
        [self startPlaybackWithQn:targetQn];
    } else if (as.tag == 3) {
        SBSettings *st = [SBSettings shared];
        if (pos == 0) st.danmakuMaxLines = 3;
        else if (pos == 1) st.danmakuMaxLines = 6;
        else if (pos == 2) st.danmakuMaxLines = 8;
        else if (pos == 3) st.danmakuAlpha = 0.55f;
        else if (pos == 4) st.danmakuAlpha = 0.90f;
        [st save];
        self.danmakuView.maxLines = st.danmakuMaxLines;
        self.danmakuView.danmakuAlpha = st.danmakuAlpha;
        [self showToast:@"已应用弹幕设置"];
    }
}

- (void)closePlayer {
    [self reportHistory];
    [self.uiTimer invalidate];
    self.uiTimer = nil;
    [self.hideTimer invalidate];
    self.hideTimer = nil;
    [self.reportTimer invalidate];
    self.reportTimer = nil;
    [self.player pause];
    self.player = nil;
    [[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationFade];
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
