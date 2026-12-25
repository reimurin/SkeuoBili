#import "SBDetailViewController.h"
#import "SBCacheSelectViewController.h"
#import "../Views/SBVideoCell.h"
#import "../Views/SBDanmakuView.h"
#import "../Theme/SBTheme.h"
#import "../Services/SBCoreClient.h"
#import "../Services/SBSettings.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>

@interface SBDetailViewController ()
@property (nonatomic, strong) NSDictionary *summary;
@property (nonatomic, strong) NSDictionary *detail;
@property (nonatomic, strong) NSArray *pages;
@property (nonatomic, strong) NSMutableDictionary *cachedMap;
@property (nonatomic, strong) NSArray *replies;
@property (nonatomic, strong) NSArray *related;
@property (nonatomic, strong) NSArray *favFolders;
@property (nonatomic, copy) NSString *initialOfflineId;
@property (nonatomic, assign) unsigned long long activeCid;
@property (nonatomic, assign) NSInteger activePart;
@property (nonatomic, copy) NSString *activePartTitle;
@property (nonatomic, copy) NSString *activeOfflineId;
@property (nonatomic, assign) NSInteger pendingResumeSec;

// Player container (inline in portrait, fills whole screen in landscape/fullscreen)
@property (nonatomic, strong) UIView *playerContainer;
@property (nonatomic, strong) AVPlayer *player;
@property (nonatomic, strong) AVPlayerLayer *playerLayer;
@property (nonatomic, strong) SBDanmakuView *danmakuView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UILabel *toastLabel;

@property (nonatomic, strong) UIView *topBar;
@property (nonatomic, strong) UILabel *pTitleLabel;
@property (nonatomic, strong) UIView *bottomBar;
@property (nonatomic, strong) UIButton *playBtn;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UIButton *dmToggleBtn;
@property (nonatomic, strong) UIButton *speedBtn;
@property (nonatomic, strong) UIButton *qualityBtn;
@property (nonatomic, strong) UIButton *fullBtn;

// Full interactive danmaku settings panel (with real-time font size slider!)
@property (nonatomic, strong) UIView *dmPanel;
@property (nonatomic, strong) UISwitch *dmPanelSwitch;
@property (nonatomic, strong) UISlider *dmSizeSlider;
@property (nonatomic, strong) UILabel *dmSizeLbl;
@property (nonatomic, strong) UISlider *dmAlphaSlider;
@property (nonatomic, strong) UILabel *dmAlphaLbl;
@property (nonatomic, strong) UISlider *dmLinesSlider;
@property (nonatomic, strong) UILabel *dmLinesLbl;

// Playback state
@property (nonatomic, strong) NSArray *availableQualities;
@property (nonatomic, assign) NSInteger currentQn;
@property (nonatomic, assign) float currentRate;
@property (nonatomic, assign) float rateBeforeHold;
@property (nonatomic, assign) float rateBeforeLock;
@property (nonatomic, assign) BOOL speedLocked2x;
@property (nonatomic, assign) BOOL longPressActive;
@property (nonatomic, assign) BOOL longPressWillToggleLock;
@property (nonatomic, assign) CGPoint longPressStartPt;
@property (nonatomic, assign) BOOL controlsVisible;
@property (nonatomic, assign) BOOL manualFullscreen;
@property (nonatomic, assign) BOOL seeking;
@property (nonatomic, strong) NSTimer *uiTimer;
@property (nonatomic, strong) NSTimer *hideTimer;
@property (nonatomic, strong) NSTimer *reportTimer;
@property (nonatomic, assign) CGFloat panStartVal;
@property (nonatomic, assign) NSInteger panMode; // 0=none,1=seek,2=bright,3=vol
@property (nonatomic, strong) UIProgressView *hudMeter;
@property (nonatomic, strong) UIView *hudBox;

// Detail lower half
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIView *headerView;
@property (nonatomic, strong) UILabel *titleLbl;
@property (nonatomic, strong) UILabel *metaLbl;
@property (nonatomic, strong) UIButton *cacheBtn;
@property (nonatomic, strong) UISegmentedControl *seg;
@property (nonatomic, assign) BOOL hasAutoStarted;
@property (nonatomic, assign) BOOL isRotating;
@end

@implementation SBDetailViewController

- (instancetype)initWithSummary:(NSDictionary *)summary {
    self = [super init];
    if (self) {
        _summary = summary ?: @{};
        _cachedMap = [NSMutableDictionary dictionary];
        _currentQn = [SBSettings shared].defaultQuality;
        _currentRate = 1.0f;
        _controlsVisible = YES;
        _activePart = 1;
    }
    return self;
}

- (instancetype)initWithOfflineTask:(NSDictionary *)task {
    self = [self initWithSummary:task];
    if (self) {
        _initialOfflineId = task[@"id"];
        _activeOfflineId = task[@"id"];
        _activeCid = [task[@"cid"] unsignedLongLongValue];
        _activePart = MAX(1, [task[@"part"] integerValue]);
        _activePartTitle = task[@"part_title"] ?: @"";
    }
    return self;
}

- (BOOL)isFullscreenMode {
    return self.manualFullscreen || UIInterfaceOrientationIsLandscape(self.interfaceOrientation);
}

- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return [SBTheme isPad]
        ? UIInterfaceOrientationMaskAll
        : (UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskLandscape);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.summary[@"bvid"] ?: @"视频播放";
    self.view.backgroundColor = [SBTheme pinstripeColor];

    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
    [[AVAudioSession sharedInstance] setActive:YES error:nil];

    // Table view sits below the inline player in portrait
    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tableView.backgroundColor = [SBTheme pinstripeColor];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.view addSubview:self.tableView];

    [self buildDetailHeader];
    [self buildPlayerView];
    [self buildDanmakuPanel];
    [self layoutForCurrentModeAnimated:NO];

    // Start playing immediately!
    if (self.initialOfflineId.length > 0) {
        self.hasAutoStarted = YES;
        [self loadDanmakuForCid:self.activeCid];
        [self startStreamWithQn:self.currentQn];
    }
    [self loadDetail];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self layoutForCurrentModeAnimated:NO];
    if (self.detail) {
        [self refreshCachedFlagsOnly];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if ([self isMovingFromParentViewController]) {
        [self teardownPlayer];
        [[UIApplication sharedApplication] setStatusBarHidden:NO withAnimation:UIStatusBarAnimationFade];
        [self.navigationController setNavigationBarHidden:NO animated:YES];
    }
}

- (void)willRotateToInterfaceOrientation:(UIInterfaceOrientation)toInterfaceOrientation duration:(NSTimeInterval)duration {
    [super willRotateToInterfaceOrientation:toInterfaceOrientation duration:duration];
    self.isRotating = YES;
    // Pause danmaku updates during rotation to keep A5 GPU silky smooth!
    BOOL goingLand = UIInterfaceOrientationIsLandscape(toInterfaceOrientation);
    [[UIApplication sharedApplication] setStatusBarHidden:(goingLand || self.manualFullscreen) withAnimation:UIStatusBarAnimationNone];
    [self.navigationController setNavigationBarHidden:(goingLand || self.manualFullscreen) animated:NO];
}

- (void)willAnimateRotationToInterfaceOrientation:(UIInterfaceOrientation)toInterfaceOrientation duration:(NSTimeInterval)duration {
    [super willAnimateRotationToInterfaceOrientation:toInterfaceOrientation duration:duration];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [self layoutForBounds:self.view.bounds fullscreen:(self.manualFullscreen || UIInterfaceOrientationIsLandscape(toInterfaceOrientation))];
    [CATransaction commit];
}

- (void)didRotateFromInterfaceOrientation:(UIInterfaceOrientation)fromInterfaceOrientation {
    [super didRotateFromInterfaceOrientation:fromInterfaceOrientation];
    self.isRotating = NO;
    [self layoutForCurrentModeAnimated:NO];
}

- (void)layoutForCurrentModeAnimated:(BOOL)animated {
    BOOL full = [self isFullscreenMode];
    [[UIApplication sharedApplication] setStatusBarHidden:full withAnimation:animated ? UIStatusBarAnimationFade : UIStatusBarAnimationNone];
    [self.navigationController setNavigationBarHidden:full animated:animated];
    [CATransaction begin];
    [CATransaction setDisableActions:!animated];
    [self layoutForBounds:self.view.bounds fullscreen:full];
    [CATransaction commit];
}

- (void)layoutForBounds:(CGRect)b fullscreen:(BOOL)full {
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;

    if (full) {
        self.playerContainer.frame = CGRectMake(0, 0, w, h);
        self.tableView.hidden = YES;
    } else {
        // Classic crisp 16:9 embedded video player at top of detail page
        CGFloat maxInlineH = [SBTheme isPad] ? 432.0f : floorf(h * 0.42f);
        CGFloat ph = MIN(maxInlineH, floorf(w * 9.0f / 16.0f));
        self.playerContainer.frame = CGRectMake(0, 0, w, ph);
        self.tableView.hidden = NO;
        self.tableView.frame = CGRectMake(0, ph, w, MAX(0.0f, h - ph));
    }

    CGRect pb = self.playerContainer.bounds;
    CGFloat pw = pb.size.width;
    CGFloat ph = pb.size.height;
    self.playerLayer.frame = pb;
    self.danmakuView.frame = pb;
    self.spinner.center = CGPointMake(pw * 0.5f, ph * 0.5f);

    // Top bar inside player
    self.topBar.frame = CGRectMake(0, 0, pw, 40.0f);
    UIView *backBtn = [self.topBar viewWithTag:900];
    UIView *dmCfgBtn = [self.topBar viewWithTag:902];
    UIView *sendDmBtn = [self.topBar viewWithTag:901];
    backBtn.hidden = !full;
    backBtn.frame = CGRectMake(8, 5, 62, 30);
    dmCfgBtn.frame = CGRectMake(pw - 76, 5, 68, 30);
    sendDmBtn.frame = CGRectMake(pw - 140, 5, 58, 30);
    CGFloat tx = full ? 78.0f : 10.0f;
    self.pTitleLabel.frame = CGRectMake(tx, 5, MAX(60.0f, pw - tx - 148.0f), 30);

    // Bottom bar inside player
    CGFloat bh = full ? 72.0f : 64.0f;
    self.bottomBar.frame = CGRectMake(0, ph - bh, pw, bh);
    self.slider.frame = CGRectMake(10, 2, pw - 20, 26);
    CGFloat rowY = full ? 34.0f : 30.0f;
    CGFloat btnH = 28.0f;
    self.playBtn.frame = CGRectMake(8, rowY, 48, btnH);
    self.timeLabel.frame = CGRectMake(60, rowY, pw > 420 ? 105 : 86, btnH);

    self.fullBtn.frame = CGRectMake(pw - 54, rowY, 46, btnH);
    self.qualityBtn.frame = CGRectMake(pw - 116, rowY, 56, btnH);
    self.speedBtn.frame = CGRectMake(pw - 166, rowY, 44, btnH);
    self.dmToggleBtn.frame = CGRectMake(pw - 220, rowY, 48, btnH);
    self.speedBtn.hidden = (pw < 370);
    if (pw < 370) {
        self.dmToggleBtn.frame = CGRectMake(pw - 168, rowY, 48, btnH);
    }

    [self.fullBtn setTitle:full ? @"小窗" : @"全屏" forState:UIControlStateNormal];

    // Toast / HUD indicator box
    CGFloat tw = MIN(310.0f, pw - 24.0f);
    self.hudBox.frame = CGRectMake(floorf((pw - tw) * 0.5f), 48.0f, tw, self.hudMeter.hidden ? 32.0f : 44.0f);
    self.toastLabel.frame = CGRectMake(8.0f, 3.0f, tw - 16.0f, 26.0f);
    self.hudMeter.frame = CGRectMake(14.0f, 30.0f, tw - 28.0f, 9.0f);

    // Danmaku settings panel centered
    CGFloat panW = MIN(340.0f, pw - 24.0f);
    CGFloat panH = 236.0f;
    self.dmPanel.frame = CGRectMake(floorf((pw - panW) * 0.5f), floorf((ph - panH) * 0.5f), panW, panH);
}

- (void)buildPlayerView {
    self.playerContainer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 200)];
    self.playerContainer.backgroundColor = [UIColor blackColor];
    self.playerContainer.clipsToBounds = YES;
    [self.view addSubview:self.playerContainer];

    self.playerLayer = [[AVPlayerLayer alloc] init];
    self.playerLayer.videoGravity = AVLayerVideoGravityResizeAspect;
    [self.playerContainer.layer addSublayer:self.playerLayer];

    SBSettings *st = [SBSettings shared];
    self.danmakuView = [[SBDanmakuView alloc] initWithFrame:self.playerContainer.bounds];
    self.danmakuView.danmakuEnabled = st.danmakuEnabled;
    self.danmakuView.danmakuAlpha = st.danmakuAlpha;
    self.danmakuView.danmakuFontSize = st.danmakuFontSize;
    self.danmakuView.maxLines = st.danmakuMaxLines;
    [self.playerContainer addSubview:self.danmakuView];

    UITapGestureRecognizer *singleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleControls)];
    singleTap.numberOfTapsRequired = 1;
    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(togglePlayPause)];
    doubleTap.numberOfTapsRequired = 2;
    [singleTap requireGestureRecognizerToFail:doubleTap];
    [self.playerContainer addGestureRecognizer:singleTap];
    [self.playerContainer addGestureRecognizer:doubleTap];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [self.playerContainer addGestureRecognizer:pan];

    // Hold left/right side for temporary 2.0x; drag up to top to lock/unlock 2.0x!
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    lp.minimumPressDuration = 0.35;
    lp.allowableMovement = 1000.0;
    [self.playerContainer addGestureRecognizer:lp];

    self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhiteLarge];
    [self.spinner startAnimating];
    [self.playerContainer addSubview:self.spinner];

    // Toast overlay (with mini tactile meter bar for brightness/volume/seek)
    self.hudBox = [[UIView alloc] init];
    self.hudBox.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.80f];
    self.hudBox.layer.cornerRadius = 8.0f;
    self.hudBox.layer.borderWidth = 1.0f;
    self.hudBox.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.20f].CGColor;
    self.hudBox.alpha = 0.0f;
    [self.playerContainer addSubview:self.hudBox];

    self.toastLabel = [[UILabel alloc] init];
    self.toastLabel.backgroundColor = [UIColor clearColor];
    self.toastLabel.textColor = [UIColor whiteColor];
    self.toastLabel.font = [SBTheme boldFont:13.0f];
    self.toastLabel.textAlignment = NSTextAlignmentCenter;
    [self.hudBox addSubview:self.toastLabel];

    self.hudMeter = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
    self.hudMeter.progressTintColor = [SBTheme accentPinkColor];
    self.hudMeter.hidden = YES;
    [self.hudBox addSubview:self.hudMeter];

    // Top bar
    self.topBar = [[UIView alloc] init];
    self.topBar.backgroundColor = [UIColor colorWithWhite:0.06f alpha:0.76f];
    [self.playerContainer addSubview:self.topBar];

    UIButton *backBtn = [SBTheme glossyButtonWithTitle:@"← 返回" tint:[UIColor colorWithWhite:0.30f alpha:1.0f]];
    backBtn.tag = 900;
    backBtn.titleLabel.font = [SBTheme boldFont:12.0f];
    [backBtn addTarget:self action:@selector(exitFullscreenOrPop) forControlEvents:UIControlEventTouchUpInside];
    [self.topBar addSubview:backBtn];

    self.pTitleLabel = [[UILabel alloc] init];
    self.pTitleLabel.backgroundColor = [UIColor clearColor];
    self.pTitleLabel.textColor = [UIColor whiteColor];
    self.pTitleLabel.font = [SBTheme boldFont:13.5f];
    self.pTitleLabel.text = self.summary[@"title"] ?: @"";
    [self.topBar addSubview:self.pTitleLabel];

    UIButton *sendDmBtn = [SBTheme glossyButtonWithTitle:@"发弹幕" tint:[SBTheme accentPinkColor]];
    sendDmBtn.tag = 901;
    sendDmBtn.titleLabel.font = [SBTheme boldFont:12.0f];
    [sendDmBtn addTarget:self action:@selector(sendDanmakuTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.topBar addSubview:sendDmBtn];

    UIButton *dmCfgBtn = [SBTheme glossyButtonWithTitle:@"弹幕设置" tint:[UIColor colorWithWhite:0.35f alpha:1.0f]];
    dmCfgBtn.tag = 902;
    dmCfgBtn.titleLabel.font = [SBTheme boldFont:12.0f];
    [dmCfgBtn addTarget:self action:@selector(toggleDanmakuPanel) forControlEvents:UIControlEventTouchUpInside];
    [self.topBar addSubview:dmCfgBtn];

    // Bottom bar
    self.bottomBar = [[UIView alloc] init];
    self.bottomBar.backgroundColor = [UIColor colorWithWhite:0.06f alpha:0.80f];
    [self.playerContainer addSubview:self.bottomBar];

    self.slider = [[UISlider alloc] init];
    self.slider.minimumTrackTintColor = [SBTheme accentPinkColor];
    [self.slider addTarget:self action:@selector(sliderDown) forControlEvents:UIControlEventTouchDown];
    [self.slider addTarget:self action:@selector(sliderChanged) forControlEvents:UIControlEventValueChanged];
    [self.slider addTarget:self action:@selector(sliderUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self.bottomBar addSubview:self.slider];

    self.playBtn = [SBTheme glossyButtonWithTitle:@"暂停" tint:[SBTheme accentBlueColor]];
    self.playBtn.titleLabel.font = [SBTheme boldFont:12.0f];
    [self.playBtn addTarget:self action:@selector(togglePlayPause) forControlEvents:UIControlEventTouchUpInside];
    [self.bottomBar addSubview:self.playBtn];

    self.timeLabel = [[UILabel alloc] init];
    self.timeLabel.backgroundColor = [UIColor clearColor];
    self.timeLabel.textColor = [UIColor whiteColor];
    self.timeLabel.font = [SBTheme bodyFont:11.5f];
    self.timeLabel.text = @"00:00 / 00:00";
    [self.bottomBar addSubview:self.timeLabel];

    self.dmToggleBtn = [SBTheme glossyButtonWithTitle:st.danmakuEnabled ? @"弹:开" : @"弹:关"
                                                 tint:st.danmakuEnabled ? [SBTheme accentPinkColor] : [UIColor colorWithWhite:0.35f alpha:1.0f]];
    self.dmToggleBtn.titleLabel.font = [SBTheme boldFont:11.5f];
    [self.dmToggleBtn addTarget:self action:@selector(toggleDanmaku) forControlEvents:UIControlEventTouchUpInside];
    [self.bottomBar addSubview:self.dmToggleBtn];

    self.speedBtn = [SBTheme glossyButtonWithTitle:@"1.0x" tint:[UIColor colorWithWhite:0.35f alpha:1.0f]];
    self.speedBtn.titleLabel.font = [SBTheme boldFont:11.5f];
    [self.speedBtn addTarget:self action:@selector(pickSpeed) forControlEvents:UIControlEventTouchUpInside];
    [self.bottomBar addSubview:self.speedBtn];

    self.qualityBtn = [SBTheme glossyButtonWithTitle:self.activeOfflineId.length ? @"已缓存" : [SBSettings labelForQuality:self.currentQn]
                                                tint:[UIColor colorWithWhite:0.35f alpha:1.0f]];
    self.qualityBtn.titleLabel.font = [SBTheme boldFont:11.5f];
    [self.qualityBtn addTarget:self action:@selector(pickQuality) forControlEvents:UIControlEventTouchUpInside];
    [self.bottomBar addSubview:self.qualityBtn];

    self.fullBtn = [SBTheme glossyButtonWithTitle:@"全屏" tint:[SBTheme accentBlueColor]];
    self.fullBtn.titleLabel.font = [SBTheme boldFont:11.5f];
    [self.fullBtn addTarget:self action:@selector(toggleFullscreen) forControlEvents:UIControlEventTouchUpInside];
    [self.bottomBar addSubview:self.fullBtn];
}

- (void)buildDanmakuPanel {
    SBSettings *st = [SBSettings shared];
    self.dmPanel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 236)];
    self.dmPanel.backgroundColor = [UIColor colorWithRed:0.10f green:0.11f blue:0.14f alpha:0.93f];
    self.dmPanel.layer.cornerRadius = 10.0f;
    self.dmPanel.layer.borderWidth = 1.0f;
    self.dmPanel.layer.borderColor = [UIColor colorWithWhite:1.0f alpha:0.25f].CGColor;
    self.dmPanel.hidden = YES;
    [self.playerContainer addSubview:self.dmPanel];

    UILabel *hdr = [[UILabel alloc] initWithFrame:CGRectMake(16, 10, 180, 24)];
    hdr.backgroundColor = [UIColor clearColor];
    hdr.textColor = [UIColor whiteColor];
    hdr.font = [SBTheme boldFont:15.5f];
    hdr.text = @"弹幕设置（实时生效）";
    [self.dmPanel addSubview:hdr];

    self.dmPanelSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(236, 8, 68, 28)];
    self.dmPanelSwitch.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    self.dmPanelSwitch.on = st.danmakuEnabled;
    [self.dmPanelSwitch addTarget:self action:@selector(dmPanelChanged) forControlEvents:UIControlEventValueChanged];
    [self.dmPanel addSubview:self.dmPanelSwitch];

    // Size slider (14 - 32 pt!)
    self.dmSizeLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, 46, 280, 18)];
    self.dmSizeLbl.backgroundColor = [UIColor clearColor];
    self.dmSizeLbl.textColor = [UIColor colorWithWhite:0.92f alpha:1.0f];
    self.dmSizeLbl.font = [SBTheme bodyFont:13.0f];
    [self.dmPanel addSubview:self.dmSizeLbl];

    self.dmSizeSlider = [[UISlider alloc] initWithFrame:CGRectMake(16, 66, 288, 24)];
    self.dmSizeSlider.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.dmSizeSlider.minimumValue = 14.0f;
    self.dmSizeSlider.maximumValue = 32.0f;
    self.dmSizeSlider.value = st.danmakuFontSize;
    self.dmSizeSlider.minimumTrackTintColor = [SBTheme accentPinkColor];
    [self.dmSizeSlider addTarget:self action:@selector(dmPanelChanged) forControlEvents:UIControlEventValueChanged];
    [self.dmPanel addSubview:self.dmSizeSlider];

    // Alpha slider
    self.dmAlphaLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, 96, 280, 18)];
    self.dmAlphaLbl.backgroundColor = [UIColor clearColor];
    self.dmAlphaLbl.textColor = [UIColor colorWithWhite:0.92f alpha:1.0f];
    self.dmAlphaLbl.font = [SBTheme bodyFont:13.0f];
    [self.dmPanel addSubview:self.dmAlphaLbl];

    self.dmAlphaSlider = [[UISlider alloc] initWithFrame:CGRectMake(16, 116, 288, 24)];
    self.dmAlphaSlider.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.dmAlphaSlider.minimumValue = 0.30f;
    self.dmAlphaSlider.maximumValue = 1.00f;
    self.dmAlphaSlider.value = st.danmakuAlpha;
    self.dmAlphaSlider.minimumTrackTintColor = [SBTheme accentBlueColor];
    [self.dmAlphaSlider addTarget:self action:@selector(dmPanelChanged) forControlEvents:UIControlEventValueChanged];
    [self.dmPanel addSubview:self.dmAlphaSlider];

    // Max lines slider
    self.dmLinesLbl = [[UILabel alloc] initWithFrame:CGRectMake(16, 146, 280, 18)];
    self.dmLinesLbl.backgroundColor = [UIColor clearColor];
    self.dmLinesLbl.textColor = [UIColor colorWithWhite:0.92f alpha:1.0f];
    self.dmLinesLbl.font = [SBTheme bodyFont:13.0f];
    [self.dmPanel addSubview:self.dmLinesLbl];

    self.dmLinesSlider = [[UISlider alloc] initWithFrame:CGRectMake(16, 166, 288, 24)];
    self.dmLinesSlider.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.dmLinesSlider.minimumValue = 2.0f;
    self.dmLinesSlider.maximumValue = 10.0f;
    self.dmLinesSlider.value = (float)st.danmakuMaxLines;
    self.dmLinesSlider.minimumTrackTintColor = [SBTheme badgeGreenColor];
    [self.dmLinesSlider addTarget:self action:@selector(dmPanelChanged) forControlEvents:UIControlEventValueChanged];
    [self.dmPanel addSubview:self.dmLinesSlider];

    UIButton *doneBtn = [SBTheme glossyButtonWithTitle:@"完成" tint:[SBTheme accentPinkColor]];
    doneBtn.frame = CGRectMake(16, 196, 288, 30);
    doneBtn.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [doneBtn addTarget:self action:@selector(toggleDanmakuPanel) forControlEvents:UIControlEventTouchUpInside];
    [self.dmPanel addSubview:doneBtn];

    [self refreshDmPanelLabels];
}

- (void)refreshDmPanelLabels {
    SBSettings *st = [SBSettings shared];
    self.dmSizeLbl.text = [NSString stringWithFormat:@"弹幕字号（大小）：%.0f pt", st.danmakuFontSize];
    self.dmAlphaLbl.text = [NSString stringWithFormat:@"不透明度：%d%%", (int)roundf(st.danmakuAlpha * 100)];
    self.dmLinesLbl.text = [NSString stringWithFormat:@"同屏最大行数：%ld 行", (long)st.danmakuMaxLines];
}

- (void)toggleDanmakuPanel {
    BOOL show = self.dmPanel.hidden;
    self.dmPanel.hidden = !show;
    if (show) {
        [self.hideTimer invalidate];
        SBSettings *st = [SBSettings shared];
        self.dmPanelSwitch.on = st.danmakuEnabled;
        self.dmSizeSlider.value = st.danmakuFontSize;
        self.dmAlphaSlider.value = st.danmakuAlpha;
        self.dmLinesSlider.value = (float)st.danmakuMaxLines;
        [self refreshDmPanelLabels];
    } else {
        [self scheduleHideHUD];
    }
}

- (void)dmPanelChanged {
    SBSettings *st = [SBSettings shared];
    st.danmakuEnabled = self.dmPanelSwitch.on;
    st.danmakuFontSize = roundf(self.dmSizeSlider.value);
    st.danmakuAlpha = self.dmAlphaSlider.value;
    st.danmakuMaxLines = (NSInteger)roundf(self.dmLinesSlider.value);
    [st save];

    self.danmakuView.danmakuEnabled = st.danmakuEnabled;
    self.danmakuView.danmakuFontSize = st.danmakuFontSize;
    self.danmakuView.danmakuAlpha = st.danmakuAlpha;
    self.danmakuView.maxLines = st.danmakuMaxLines;
    [self.danmakuView applyVisualPrefs];
    [self.dmToggleBtn setTitle:st.danmakuEnabled ? @"弹:开" : @"弹:关" forState:UIControlStateNormal];
    [self refreshDmPanelLabels];
}

- (void)buildDetailHeader {
    CGFloat w = self.view.bounds.size.width;
    self.headerView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 152.0f)];
    self.headerView.backgroundColor = [UIColor clearColor];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(8, 8, w - 16, 102.0f)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [SBTheme styleCard:card];
    [self.headerView addSubview:card];

    self.titleLbl = [[UILabel alloc] initWithFrame:CGRectMake(12, 8, card.bounds.size.width - 24, 38.0f)];
    self.titleLbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.titleLbl.backgroundColor = [SBTheme cardColor];
    self.titleLbl.font = [SBTheme boldFont:[SBTheme isPad] ? 16.0f : 14.5f];
    self.titleLbl.textColor = [SBTheme primaryTextColor];
    self.titleLbl.numberOfLines = 2;
    self.titleLbl.text = self.summary[@"title"] ?: @"";
    [card addSubview:self.titleLbl];

    self.metaLbl = [[UILabel alloc] initWithFrame:CGRectMake(12, 46, card.bounds.size.width - 24, 18.0f)];
    self.metaLbl.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.metaLbl.backgroundColor = [SBTheme cardColor];
    self.metaLbl.font = [SBTheme bodyFont:12.5f];
    self.metaLbl.textColor = [SBTheme secondaryTextColor];
    self.metaLbl.text = [NSString stringWithFormat:@"UP：%@", self.summary[@"owner"] ?: @""];
    [card addSubview:self.metaLbl];

    // Compact action row: Like / Coin / Fav / Copy BV / Cache Multi-P
    CGFloat ay = 68.0f;
    UIButton *likeBtn = [SBTheme glossyButtonWithTitle:@"点赞" tint:[SBTheme accentBlueColor]];
    likeBtn.frame = CGRectMake(10, ay, 52, 26);
    likeBtn.titleLabel.font = [SBTheme boldFont:12.0f];
    [likeBtn addTarget:self action:@selector(likeTapped) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:likeBtn];

    UIButton *coinBtn = [SBTheme glossyButtonWithTitle:@"投币" tint:[UIColor colorWithRed:0.86f green:0.55f blue:0.15f alpha:1.0f]];
    coinBtn.frame = CGRectMake(68, ay, 52, 26);
    coinBtn.titleLabel.font = [SBTheme boldFont:12.0f];
    [coinBtn addTarget:self action:@selector(coinTapped) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:coinBtn];

    UIButton *favBtn = [SBTheme glossyButtonWithTitle:@"收藏" tint:[UIColor colorWithWhite:0.42f alpha:1.0f]];
    favBtn.frame = CGRectMake(126, ay, 52, 26);
    favBtn.titleLabel.font = [SBTheme boldFont:12.0f];
    [favBtn addTarget:self action:@selector(favTapped) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:favBtn];

    UIButton *copyBtn = [SBTheme glossyButtonWithTitle:@"复制BV" tint:[UIColor colorWithWhite:0.52f alpha:1.0f]];
    copyBtn.frame = CGRectMake(184, ay, 58, 26);
    copyBtn.titleLabel.font = [SBTheme boldFont:11.5f];
    [copyBtn addTarget:self action:@selector(copyBVTapped) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:copyBtn];

    self.cacheBtn = [SBTheme glossyButtonWithTitle:@"↓ 缓存分P" tint:[SBTheme badgeGreenColor]];
    self.cacheBtn.frame = CGRectMake(card.bounds.size.width - 92, ay, 82, 26);
    self.cacheBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    self.cacheBtn.titleLabel.font = [SBTheme boldFont:12.0f];
    [self.cacheBtn addTarget:self action:@selector(cacheTapped) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:self.cacheBtn];

    self.seg = [[UISegmentedControl alloc] initWithItems:@[@"选集 / 简介", @"评论", @"相关推荐"]];
    self.seg.frame = CGRectMake(12, 116.0f, w - 24, 30.0f);
    self.seg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.seg.segmentedControlStyle = UISegmentedControlStyleBar;
    self.seg.tintColor = [UIColor colorWithRed:0.62f green:0.24f blue:0.38f alpha:1.0f];
    self.seg.selectedSegmentIndex = 0;
    [self.seg addTarget:self action:@selector(segChanged) forControlEvents:UIControlEventValueChanged];
    [self.headerView addSubview:self.seg];

    self.tableView.tableHeaderView = self.headerView;
}

- (void)refreshCachedFlagsOnly {
    NSString *bv = self.detail[@"bvid"] ?: self.summary[@"bvid"] ?: @"";
    if (!bv.length) return;
    [[SBCoreClient shared] getPath:[NSString stringWithFormat:@"/api/video/view?bvid=%@", [SBCoreClient urlEncode:bv]]
                        completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (!ok) return;
        [self.cachedMap removeAllObjects];
        for (NSDictionary *c in json[@"cached"]) {
            if (c[@"cid"]) self.cachedMap[c[@"cid"]] = c;
        }
        [self.tableView reloadData];
    }];
}

- (void)loadDetail {
    NSString *bv = self.summary[@"bvid"] ?: @"";
    unsigned long long aid = [self.summary[@"aid"] unsignedLongLongValue];
    NSString *path = bv.length
        ? [NSString stringWithFormat:@"/api/video/view?bvid=%@", [SBCoreClient urlEncode:bv]]
        : [NSString stringWithFormat:@"/api/video/view?aid=%llu", aid];

    [[SBCoreClient shared] getPath:path completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (!ok) {
            self.metaLbl.text = [NSString stringWithFormat:@"详情加载失败：%@", err ?: @"网络错误"];
            return;
        }
        self.detail = json;
        self.title = json[@"bvid"] ?: @"视频播放";
        self.titleLbl.text = json[@"title"] ?: @"";
        self.pTitleLabel.text = json[@"title"] ?: @"";
        self.pages = [json[@"pages"] isKindOfClass:[NSArray class]] ? json[@"pages"] : @[];
        [self.cachedMap removeAllObjects];
        for (NSDictionary *c in json[@"cached"]) {
            if (c[@"cid"]) self.cachedMap[c[@"cid"]] = c;
        }
        NSDictionary *stat = json[@"stat"] ?: @{};
        self.metaLbl.text = [NSString stringWithFormat:@"UP：%@  ·  %luP  ·  播放 %@  ·  弹幕 %@  ·  评论 %@",
                             json[@"owner"][@"name"] ?: @"",
                             (unsigned long)self.pages.count,
                             [SBTheme formatCount:[stat[@"view"] longLongValue]],
                             [SBTheme formatCount:[stat[@"danmaku"] longLongValue]],
                             [SBTheme formatCount:[stat[@"reply"] longLongValue]]];
        [self.tableView reloadData];

        // Auto-play immediately upon entering the video page (true Bilibili UX!)
        if (!self.hasAutoStarted && self.pages.count > 0) {
            self.hasAutoStarted = YES;
            NSDictionary *first = self.pages[0];
            unsigned long long cid = [first[@"cid"] unsignedLongLongValue];
            NSInteger resume = [json[@"resume_sec"] integerValue];
            NSDictionary *cached = self.cachedMap[@(cid)];
            NSString *offline = (cached && [cached[@"status"] isEqualToString:@"done"]) ? cached[@"id"] : nil;
            [self switchToCid:cid part:[first[@"page"] integerValue] partTitle:first[@"part"] offlineId:offline resumeSec:resume];
        }
    }];
}

- (void)switchToCid:(unsigned long long)cid part:(NSInteger)part partTitle:(NSString *)partTitle offlineId:(NSString *)offlineId resumeSec:(NSInteger)resume {
    self.activeCid = cid;
    self.activePart = MAX(1, part);
    self.activePartTitle = partTitle ?: @"";
    self.activeOfflineId = offlineId;
    self.pendingResumeSec = resume;

    NSString *baseT = self.detail[@"title"] ?: self.summary[@"title"] ?: @"";
    self.pTitleLabel.text = (self.activePartTitle.length && self.activePart > 1)
        ? [NSString stringWithFormat:@"P%ld %@ — %@", (long)self.activePart, self.activePartTitle, baseT]
        : baseT;

    [self loadDanmakuForCid:cid];
    [self startStreamWithQn:self.currentQn];
}

- (void)loadDanmakuForCid:(unsigned long long)cid {
    NSString *bv = self.detail[@"bvid"] ?: self.summary[@"bvid"] ?: @"";
    NSString *path = [NSString stringWithFormat:@"/api/danmaku?bvid=%@&cid=%llu&max=2000",
                      [SBCoreClient urlEncode:bv], cid];
    [[SBCoreClient shared] getPath:path completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (ok && [json[@"items"] isKindOfClass:[NSArray class]]) {
            [self.danmakuView loadItems:json[@"items"]];
            [self showToast:[NSString stringWithFormat:@"已加载 %ld 条弹幕", (long)[json[@"count"] integerValue]]];
        }
    }];
}

- (void)startStreamWithQn:(NSInteger)qn {
    [self.spinner startAnimating];
    if (self.activeOfflineId.length > 0) {
        NSString *localURL = [NSString stringWithFormat:@"%@/cache/video/%@", SBCoreBaseURL, self.activeOfflineId];
        [self.qualityBtn setTitle:@"已缓存" forState:UIControlStateNormal];
        [self attachStreamURL:localURL];
        [self showToast:@"正在离线播放（已缓存）"];
        return;
    }
    NSString *bv = self.detail[@"bvid"] ?: self.summary[@"bvid"] ?: @"";
    NSString *mode = [SBSettings shared].streamMode ?: @"auto";
    NSString *path = [NSString stringWithFormat:@"/api/video/playurl?bvid=%@&cid=%llu&qn=%ld&mode=%@",
                      [SBCoreClient urlEncode:bv], self.activeCid, (long)qn, mode];
    [[SBCoreClient shared] getPath:path completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (!ok) {
            [self.spinner stopAnimating];
            [self showToast:[NSString stringWithFormat:@"播放失败：%@", err ?: @"网络错误"]];
            return;
        }
        self.availableQualities = json[@"qualities"];
        self.currentQn = [json[@"actual_qn"] integerValue];
        NSString *label = json[@"actual_label"] ?: [SBSettings labelForQuality:self.currentQn];
        [self.qualityBtn setTitle:label forState:UIControlStateNormal];
        if ([json[@"degraded"] boolValue]) {
            [self showToast:[NSString stringWithFormat:@"已降级至 %@（可能需登录或限流）", label]];
        } else {
            NSString *fmt = [json[@"format"] isEqualToString:@"hls"] ? @"HLS" : @"MP4";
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
        // GPU handles 60fps danmaku motion now; 0.15s timer only spawns new danmaku & updates clock!
        self.uiTimer = [NSTimer scheduledTimerWithTimeInterval:0.15 target:self selector:@selector(onTick) userInfo:nil repeats:YES];
    }
    if (!self.reportTimer) {
        self.reportTimer = [NSTimer scheduledTimerWithTimeInterval:15.0 target:self selector:@selector(reportHistory) userInfo:nil repeats:YES];
    }
    [self scheduleHideHUD];
}

- (void)onTick {
    if (!self.player || self.isRotating) return;
    AVPlayerItem *item = self.player.currentItem;
    if (!item) return;

    if (item.status == AVPlayerItemStatusReadyToPlay) {
        [self.spinner stopAnimating];
    } else if (item.status == AVPlayerItemStatusFailed) {
        [self.spinner stopAnimating];
        [self showToast:[NSString stringWithFormat:@"播放出错：%@", item.error.localizedDescription ?: @"解码失败"]];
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

    [self.danmakuView updatePlaybackTime:cur playing:(self.player.rate > 0.01f)];
}

- (void)showToast:(NSString *)msg {
    [self showHudText:msg meter:-1.0f tint:nil autoHide:YES];
}

- (void)showHudText:(NSString *)msg meter:(float)val tint:(UIColor *)tint autoHide:(BOOL)autoHide {
    self.toastLabel.text = msg;
    BOOL hasMeter = (val >= 0.0f);
    self.hudMeter.hidden = !hasMeter;
    if (hasMeter) {
        self.hudMeter.progress = MAX(0.0f, MIN(1.0f, val));
        self.hudMeter.progressTintColor = tint ?: [SBTheme accentPinkColor];
    }
    CGFloat pw = self.playerContainer.bounds.size.width;
    CGFloat tw = MIN(310.0f, pw - 24.0f);
    self.hudBox.frame = CGRectMake(floorf((pw - tw) * 0.5f), 48.0f, tw, hasMeter ? 44.0f : 32.0f);
    self.toastLabel.frame = CGRectMake(8.0f, 3.0f, tw - 16.0f, 26.0f);
    self.hudMeter.frame = CGRectMake(14.0f, 30.0f, tw - 28.0f, 9.0f);
    self.hudBox.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.80f];

    [UIView animateWithDuration:0.12 animations:^{ self.hudBox.alpha = 1.0f; }];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideToast) object:nil];
    if (autoHide) {
        [self performSelector:@selector(hideToast) withObject:nil afterDelay:1.8];
    }
}

- (void)hideToast {
    [UIView animateWithDuration:0.22 animations:^{ self.hudBox.alpha = 0.0f; }];
}

- (void)scheduleHideHUD {
    [self.hideTimer invalidate];
    if (!self.dmPanel.hidden) return;
    self.hideTimer = [NSTimer scheduledTimerWithTimeInterval:4.5 target:self selector:@selector(autoHideHUD) userInfo:nil repeats:NO];
}

- (void)autoHideHUD {
    if (self.player.rate > 0.01f && !self.seeking && self.dmPanel.hidden) {
        self.controlsVisible = NO;
        [UIView animateWithDuration:0.2 animations:^{
            self.topBar.alpha = 0.0f;
            self.bottomBar.alpha = 0.0f;
        }];
    }
}

- (void)toggleControls {
    if (!self.dmPanel.hidden) {
        [self toggleDanmakuPanel];
        return;
    }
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
        [self.danmakuView setPlaying:NO rate:self.currentRate];
        [self.playBtn setTitle:@"播放" forState:UIControlStateNormal];
        [self.hideTimer invalidate];
    } else {
        [self.player play];
        self.player.rate = self.currentRate;
        [self.danmakuView setPlaying:YES rate:self.currentRate];
        [self.playBtn setTitle:@"暂停" forState:UIControlStateNormal];
        [self scheduleHideHUD];
    }
}

- (void)toggleFullscreen {
    self.manualFullscreen = !self.manualFullscreen;
    [self layoutForCurrentModeAnimated:YES];
}

- (void)exitFullscreenOrPop {
    if (self.manualFullscreen) {
        self.manualFullscreen = NO;
        [self layoutForCurrentModeAnimated:YES];
    } else {
        [self.navigationController popViewControllerAnimated:YES];
    }
}

- (void)sliderDown { self.seeking = YES; [self.hideTimer invalidate]; }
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

- (void)applyPlaybackRate:(float)rate {
    self.currentRate = rate;
    if (self.player && self.player.rate > 0.01f) {
        self.player.rate = rate;
    }
    [self.danmakuView setPlaying:(self.player && self.player.rate > 0.01f) rate:rate];
    NSString *lbl = self.speedLocked2x ? @"2.0x锁" : [NSString stringWithFormat:@"%.2gx", rate];
    [self.speedBtn setTitle:lbl forState:UIControlStateNormal];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)lp {
    if (!self.player || !self.dmPanel.hidden) return;
    CGPoint pt = [lp locationInView:self.playerContainer];
    CGFloat w = self.playerContainer.bounds.size.width;
    CGFloat h = self.playerContainer.bounds.size.height;

    if (lp.state == UIGestureRecognizerStateBegan) {
        // Trigger cleanly on left or right side regions (35% each side)
        if (pt.x > w * 0.35f && pt.x < w * 0.65f) return;
        self.longPressActive = YES;
        self.longPressWillToggleLock = NO;
        self.longPressStartPt = pt;
        self.panMode = 0;

        if (!self.speedLocked2x) {
            self.rateBeforeHold = self.currentRate;
            if (self.player.rate <= 0.01f) [self.player play];
            self.player.rate = 2.0f;
            [self.danmakuView setPlaying:YES rate:2.0f];
            [self showHudText:@"» 2.0x 临时倍速 · 上滑到顶锁定" meter:-1.0f tint:nil autoHide:NO];
        } else {
            [self showHudText:@"» 已锁定 2.0x · 上滑到顶解除锁定" meter:-1.0f tint:nil autoHide:NO];
        }
    } else if (lp.state == UIGestureRecognizerStateChanged) {
        if (!self.longPressActive) return;
        CGFloat draggedUp = self.longPressStartPt.y - pt.y;
        BOOL hitTop = (pt.y <= MAX(48.0f, h * 0.22f)) || (draggedUp >= 72.0f);
        if (hitTop != self.longPressWillToggleLock) {
            self.longPressWillToggleLock = hitTop;
            if (!self.speedLocked2x) {
                [self showHudText:hitTop ? @"▲ 松手锁定 2.0x 倍速" : @"» 2.0x 临时倍速 · 上滑到顶锁定"
                            meter:-1.0f tint:nil autoHide:NO];
                self.hudBox.backgroundColor = hitTop
                    ? [UIColor colorWithRed:0.86f green:0.25f blue:0.46f alpha:0.92f]
                    : [UIColor colorWithWhite:0.0f alpha:0.80f];
            } else {
                [self showHudText:hitTop ? @"▲ 松手解除 2.0x 锁定" : @"» 已锁定 2.0x · 上滑到顶解除锁定"
                            meter:-1.0f tint:nil autoHide:NO];
                self.hudBox.backgroundColor = hitTop
                    ? [UIColor colorWithRed:0.18f green:0.48f blue:0.78f alpha:0.92f]
                    : [UIColor colorWithWhite:0.0f alpha:0.80f];
            }
        }
    } else if (lp.state == UIGestureRecognizerStateEnded || lp.state == UIGestureRecognizerStateCancelled || lp.state == UIGestureRecognizerStateFailed) {
        if (!self.longPressActive) return;
        self.longPressActive = NO;
        BOOL doToggle = self.longPressWillToggleLock;
        self.longPressWillToggleLock = NO;

        if (doToggle) {
            if (!self.speedLocked2x) {
                self.rateBeforeLock = (self.rateBeforeHold > 0.1f && self.rateBeforeHold < 1.95f) ? self.rateBeforeHold : 1.0f;
                self.speedLocked2x = YES;
                [self applyPlaybackRate:2.0f];
                [self showToast:@"已锁定 2.0x（再次长按侧面并上滑取消）"];
            } else {
                self.speedLocked2x = NO;
                float restore = (self.rateBeforeLock > 0.1f) ? self.rateBeforeLock : 1.0f;
                [self applyPlaybackRate:restore];
                [self showToast:[NSString stringWithFormat:@"已解除 2.0x 锁定（恢复 %.2gx）", restore]];
            }
        } else {
            if (!self.speedLocked2x) {
                [self applyPlaybackRate:(self.rateBeforeHold > 0.1f) ? self.rateBeforeHold : 1.0f];
                [self hideToast];
            } else {
                [self hideToast];
            }
        }
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    if (!self.dmPanel.hidden || self.longPressActive) return;
    CGPoint loc = [pan locationInView:self.playerContainer];
    CGPoint trans = [pan translationInView:self.playerContainer];
    CGFloat w = self.playerContainer.bounds.size.width;
    CGFloat h = self.playerContainer.bounds.size.height;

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
            float maxDur = MAX(1.0f, self.slider.maximumValue);
            NSTimeInterval target = MAX(0, MIN(maxDur, self.panStartVal + (trans.x / MAX(100, w)) * 120.0));
            [self showHudText:[NSString stringWithFormat:@"⇄ 跳转 %@ / %@", [SBTheme formatDuration:(NSInteger)target], [SBTheme formatDuration:(NSInteger)maxDur]]
                        meter:(float)(target / maxDur)
                         tint:[SBTheme accentBlueColor]
                     autoHide:NO];
            self.slider.value = (float)target;
        } else if (self.panMode == 2) {
            CGFloat br = MAX(0.05f, MIN(1.0f, self.panStartVal - trans.y / MAX(90, h * 0.85f)));
            [UIScreen mainScreen].brightness = br;
            [self showHudText:[NSString stringWithFormat:@"☀ 亮度 %d%%", (int)roundf(br * 100)]
                        meter:(float)br
                         tint:[UIColor colorWithRed:1.0f green:0.84f blue:0.25f alpha:1.0f]
                     autoHide:NO];
        } else if (self.panMode == 3) {
            float v = MAX(0.0f, MIN(1.0f, self.panStartVal - trans.y / MAX(90, h * 0.85f)));
            [MPMusicPlayerController applicationMusicPlayer].volume = v;
            [self showHudText:[NSString stringWithFormat:@"♪ 音量 %d%%", (int)roundf(v * 100)]
                        meter:v
                         tint:[SBTheme accentPinkColor]
                     autoHide:NO];
        }
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        if (self.panMode == 1) {
            NSTimeInterval t = self.slider.value;
            [self.player seekToTime:CMTimeMake((int64_t)(t * 1000), 1000)];
            [self.danmakuView seekToTime:t];
        }
        [self hideToast];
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
    UIActionSheet *as = [[UIActionSheet alloc] initWithTitle:@"播放倍速" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil otherButtonTitles:@"0.75x", @"1.0x", @"1.25x", @"1.5x", @"2.0x", nil];
    as.tag = 1;
    [as showInView:self.view];
}

- (void)pickQuality {
    if (self.activeOfflineId.length > 0) {
        [self showToast:@"当前为离线缓存视频"];
        return;
    }
    UIActionSheet *as = [[UIActionSheet alloc] initWithTitle:@"切换清晰度" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil otherButtonTitles:nil];
    if (self.availableQualities.count > 0) {
        for (NSDictionary *q in self.availableQualities) [as addButtonWithTitle:q[@"label"] ?: @"清晰度"];
    } else {
        [as addButtonWithTitle:@"1080P"];
        [as addButtonWithTitle:@"720P"];
        [as addButtonWithTitle:@"360P"];
    }
    as.tag = 2;
    [as showInView:self.view];
}

- (void)sendDanmakuTapped {
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"发送弹幕" message:@"发送前请确认已登录账号" delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"发送", nil];
    av.alertViewStyle = UIAlertViewStylePlainTextInput;
    av.tag = 101;
    [av textFieldAtIndex:0].placeholder = @"说点什么吧…";
    [av show];
}

- (void)reportHistory {
    if (!self.player || self.activeCid == 0) return;
    NSTimeInterval cur = CMTimeGetSeconds(self.player.currentTime);
    if (isnan(cur) || cur < 2.0) return;
    SBSettings *st = [SBSettings shared];
    NSDictionary *meta = self.detail ?: self.summary;
    NSString *owner = [meta[@"owner"] isKindOfClass:[NSDictionary class]] ? meta[@"owner"][@"name"] : meta[@"owner"];
    NSDictionary *payload = @{
        @"bvid": meta[@"bvid"] ?: @"",
        @"aid": meta[@"aid"] ?: @(0),
        @"cid": @(self.activeCid),
        @"part": @(self.activePart),
        @"part_title": self.activePartTitle ?: @"",
        @"title": meta[@"title"] ?: @"",
        @"cover": meta[@"cover"] ?: @"",
        @"owner": owner ?: @"",
        @"duration": meta[@"duration"] ?: @(0),
        @"progress_sec": @((NSInteger)cur),
        @"incognito": @(st.incognitoMode),
        @"sync_cloud": @(st.autoSyncCloudHistory)
    };
    [[SBCoreClient shared] postPath:@"/api/history/report" jsonBody:payload completion:nil];
}

- (void)teardownPlayer {
    [self reportHistory];
    [self.uiTimer invalidate]; self.uiTimer = nil;
    [self.hideTimer invalidate]; self.hideTimer = nil;
    [self.reportTimer invalidate]; self.reportTimer = nil;
    [self.player pause];
    self.player = nil;
}

- (void)segChanged {
    if (self.seg.selectedSegmentIndex == 1 && !self.replies) {
        unsigned long long aid = [self.detail[@"aid"] unsignedLongLongValue] ?: [self.summary[@"aid"] unsignedLongLongValue];
        [[SBCoreClient shared] getPath:[NSString stringWithFormat:@"/api/replies?aid=%llu&pn=1&sort=2", aid]
                            completion:^(BOOL ok, NSDictionary *json, NSString *err) {
            if (ok) { self.replies = json[@"items"]; [self.tableView reloadData]; }
        }];
    } else if (self.seg.selectedSegmentIndex == 2 && !self.related) {
        NSString *bv = self.detail[@"bvid"] ?: self.summary[@"bvid"] ?: @"";
        [[SBCoreClient shared] getPath:[NSString stringWithFormat:@"/api/video/related?bvid=%@", [SBCoreClient urlEncode:bv]]
                            completion:^(BOOL ok, NSDictionary *json, NSString *err) {
            if (ok) { self.related = json[@"items"]; [self.tableView reloadData]; }
        }];
    }
    [self.tableView reloadData];
}

- (void)showMsg:(NSString *)title msg:(NSString *)msg {
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:title message:msg delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
    [av show];
}

- (void)copyBVTapped {
    NSString *bv = self.detail[@"bvid"] ?: self.summary[@"bvid"] ?: @"";
    if (!bv.length) return;
    [UIPasteboard generalPasteboard].string = bv;
    [self showToast:[NSString stringWithFormat:@"已复制 %@", bv]];
}

- (void)cacheTapped {
    if (!self.detail || self.pages.count == 0) return;
    SBCacheSelectViewController *cvc = [[SBCacheSelectViewController alloc] initWithVideoDetail:self.detail];
    [self.navigationController pushViewController:cvc animated:YES];
}

- (void)likeTapped {
    unsigned long long aid = [self.detail[@"aid"] unsignedLongLongValue];
    [[SBCoreClient shared] postPath:@"/api/video/like" jsonBody:@{@"aid": @(aid), @"like": @YES}
                         completion:^(BOOL ok, NSDictionary *j, NSString *err) {
        [self showMsg:ok ? @"已点赞" : @"操作失败" msg:ok ? @"谢谢支持 UP 主！" : (err ?: @"请先登录")];
    }];
}

- (void)coinTapped {
    unsigned long long aid = [self.detail[@"aid"] unsignedLongLongValue];
    [[SBCoreClient shared] postPath:@"/api/video/coin" jsonBody:@{@"aid": @(aid), @"num": @(1)}
                         completion:^(BOOL ok, NSDictionary *j, NSString *err) {
        [self showMsg:ok ? @"已投 1 币" : @"投币失败" msg:ok ? @"感谢投币！" : (err ?: @"请先登录")];
    }];
}

- (void)favTapped {
    [[SBCoreClient shared] getPath:@"/api/fav/folders" completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (!ok) { [self showMsg:@"收藏失败" msg:err ?: @"请先登录"]; return; }
        self.favFolders = json[@"items"];
        if (self.favFolders.count == 0) { [self showMsg:@"提示" msg:@"没有可用收藏夹"]; return; }
        UIActionSheet *as = [[UIActionSheet alloc] initWithTitle:@"添加到收藏夹" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil otherButtonTitles:nil];
        for (NSDictionary *f in self.favFolders) [as addButtonWithTitle:f[@"title"] ?: @""];
        as.tag = 50;
        [as showInView:self.view];
    }];
}

- (void)actionSheet:(UIActionSheet *)as clickedButtonAtIndex:(NSInteger)idx {
    if (idx == as.cancelButtonIndex) return;
    NSInteger pos = idx - 1;
    if (as.tag == 1) {
        float rates[] = {0.75f, 1.0f, 1.25f, 1.5f, 2.0f};
        if (pos >= 0 && pos < 5) {
            self.speedLocked2x = NO;
            [self applyPlaybackRate:rates[pos]];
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
        [self startStreamWithQn:targetQn];
    } else if (as.tag == 50 && pos >= 0 && pos < (NSInteger)self.favFolders.count) {
        NSDictionary *folder = self.favFolders[pos];
        unsigned long long aid = [self.detail[@"aid"] unsignedLongLongValue];
        [[SBCoreClient shared] postPath:@"/api/fav/add" jsonBody:@{@"aid": @(aid), @"media_id": folder[@"id"] ?: @(0)}
                             completion:^(BOOL ok, NSDictionary *j, NSString *err) {
            [self showMsg:ok ? @"已收藏" : @"收藏失败" msg:ok ? (folder[@"title"] ?: @"") : (err ?: @"失败")];
        }];
    }
}

- (void)alertView:(UIAlertView *)av clickedButtonAtIndex:(NSInteger)idx {
    if (idx != 1) return;
    NSString *msg = [av textFieldAtIndex:0].text ?: @"";
    if (!msg.length) return;
    unsigned long long aid = [self.detail[@"aid"] unsignedLongLongValue];
    if (av.tag == 101) {
        NSTimeInterval cur = CMTimeGetSeconds(self.player.currentTime);
        if (isnan(cur) || cur < 0) cur = 0;
        NSDictionary *payload = @{
            @"aid": @(aid),
            @"cid": @(self.activeCid),
            @"msg": msg,
            @"progress_ms": @((long long)(cur * 1000)),
            @"color": @(0xffffff),
            @"mode": @(1)
        };
        [[SBCoreClient shared] postPath:@"/api/danmaku/send" jsonBody:payload completion:^(BOOL ok, NSDictionary *j, NSString *err) {
            if (ok) {
                [self.danmakuView insertLocalDanmakuText:msg color:0xffffff mode:1 atTime:cur];
                [self showToast:@"弹幕已发送"];
            } else {
                [self showToast:[NSString stringWithFormat:@"发送失败：%@", err ?: @"未登录"]];
            }
        }];
    } else {
        [[SBCoreClient shared] postPath:@"/api/replies/add" jsonBody:@{@"aid": @(aid), @"msg": msg}
                             completion:^(BOOL ok, NSDictionary *j, NSString *err) {
            if (ok) { self.replies = nil; [self segChanged]; }
            else [self showMsg:@"评论失败" msg:err ?: @"请先登录"];
        }];
    }
}

// ---- TableView ----
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (self.seg.selectedSegmentIndex == 0) return (NSInteger)self.pages.count + 1;
    if (self.seg.selectedSegmentIndex == 1) return (NSInteger)self.replies.count + 1;
    return (NSInteger)self.related.count;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.seg.selectedSegmentIndex == 2) return [SBVideoCell preferredHeight];
    if (self.seg.selectedSegmentIndex == 0 && ip.row == 0) return 68.0f;
    if (self.seg.selectedSegmentIndex == 1 && ip.row > 0) return 76.0f;
    return 48.0f;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.seg.selectedSegmentIndex == 0) {
        if (ip.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.textLabel.text = self.detail[@"desc"] ?: @"暂无简介";
            cell.textLabel.font = [SBTheme bodyFont:13.0f];
            cell.textLabel.numberOfLines = 3;
            cell.textLabel.textColor = [SBTheme secondaryTextColor];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        NSDictionary *p = self.pages[ip.row - 1];
        unsigned long long cid = [p[@"cid"] unsignedLongLongValue];
        BOOL isPlaying = (cid == self.activeCid);
        BOOL isCached = [self.cachedMap[@(cid)][@"status"] isEqualToString:@"done"];
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.textLabel.text = [NSString stringWithFormat:@"%@P%ld  %@", isPlaying ? @"▶ " : @"", (long)[p[@"page"] integerValue], p[@"part"] ?: @""];
        cell.textLabel.font = [SBTheme boldFont:14.0f];
        cell.textLabel.textColor = isPlaying ? [SBTheme accentPinkColor] : [SBTheme primaryTextColor];
        cell.detailTextLabel.text = isCached
            ? [NSString stringWithFormat:@"%@ · 已缓存（离线可看）", [SBTheme formatDuration:[p[@"duration"] integerValue]]]
            : [SBTheme formatDuration:[p[@"duration"] integerValue]];
        cell.detailTextLabel.font = [SBTheme bodyFont:12.0f];
        cell.detailTextLabel.textColor = isCached ? [SBTheme badgeGreenColor] : [SBTheme secondaryTextColor];
        return cell;
    }
    if (self.seg.selectedSegmentIndex == 1) {
        if (ip.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.textLabel.text = @"＋ 发表评论";
            cell.textLabel.textColor = [SBTheme accentPinkColor];
            cell.textLabel.font = [SBTheme boldFont:14.5f];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            return cell;
        }
        NSDictionary *r = self.replies[ip.row - 1];
        NSInteger rc = [r[@"rcount"] integerValue];
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.textLabel.text = rc > 0
            ? [NSString stringWithFormat:@"%@   赞 %@  ·  %ld 条回复", r[@"uname"] ?: @"", r[@"like"] ?: @(0), (long)rc]
            : [NSString stringWithFormat:@"%@   赞 %@", r[@"uname"] ?: @"", r[@"like"] ?: @(0)];
        cell.textLabel.font = [SBTheme boldFont:13.0f];
        cell.textLabel.textColor = [SBTheme accentBlueColor];
        cell.detailTextLabel.text = r[@"message"] ?: @"";
        cell.detailTextLabel.numberOfLines = 3;
        cell.detailTextLabel.font = [SBTheme bodyFont:13.5f];
        cell.detailTextLabel.textColor = [SBTheme primaryTextColor];
        cell.accessoryType = (rc > 0) ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        return cell;
    }
    SBVideoCell *cell = [tv dequeueReusableCellWithIdentifier:@"RelCell"];
    if (!cell) cell = [[SBVideoCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"RelCell"];
    [cell configureWithDict:self.related[ip.row]];
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.seg.selectedSegmentIndex == 0 && ip.row > 0) {
        NSDictionary *p = self.pages[ip.row - 1];
        unsigned long long cid = [p[@"cid"] unsignedLongLongValue];
        NSDictionary *cached = self.cachedMap[@(cid)];
        NSString *offline = (cached && [cached[@"status"] isEqualToString:@"done"]) ? cached[@"id"] : nil;
        [self switchToCid:cid part:[p[@"page"] integerValue] partTitle:p[@"part"] offlineId:offline resumeSec:0];
        [self.tableView reloadData];
    } else if (self.seg.selectedSegmentIndex == 1) {
        if (ip.row == 0) {
            UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"发表评论" message:nil delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"发送", nil];
            av.alertViewStyle = UIAlertViewStylePlainTextInput;
            av.tag = 102;
            [av show];
        } else {
            NSDictionary *r = self.replies[ip.row - 1];
            unsigned long long rpid = [r[@"rpid"] unsignedLongLongValue];
            unsigned long long aid = [self.detail[@"aid"] unsignedLongLongValue];
            if ([r[@"rcount"] integerValue] > 0) {
                NSString *path = [NSString stringWithFormat:@"/api/replies/sub?aid=%llu&root=%llu&pn=1", aid, rpid];
                [[SBCoreClient shared] getPath:path completion:^(BOOL ok, NSDictionary *json, NSString *err) {
                    if (!ok) { [self showMsg:@"加载回复失败" msg:err ?: @"网络错误"]; return; }
                    NSArray *subs = json[@"items"];
                    NSMutableString *buf = [NSMutableString string];
                    for (NSDictionary *sr in subs) [buf appendFormat:@"• %@: %@\n", sr[@"uname"] ?: @"", sr[@"message"] ?: @""];
                    [self showMsg:[NSString stringWithFormat:@"%@ 的回复", r[@"uname"] ?: @""] msg:buf.length ? buf : @"暂无更多回复"];
                }];
            }
        }
    } else if (self.seg.selectedSegmentIndex == 2) {
        [self teardownPlayer];
        SBDetailViewController *vc = [[SBDetailViewController alloc] initWithSummary:self.related[ip.row]];
        [self.navigationController pushViewController:vc animated:YES];
    }
}

@end
