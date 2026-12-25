#import "SBLoginViewController.h"
#import "../Views/SBQRCodeView.h"
#import "../Theme/SBTheme.h"
#import "../Services/SBCoreClient.h"

@interface SBLoginViewController ()
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) SBQRCodeView *qrView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *refreshBtn;
@property (nonatomic, strong) UIButton *cookieBtn;
@property (nonatomic, copy) NSString *qrKey;
@property (nonatomic, strong) NSTimer *pollTimer;
@end

@implementation SBLoginViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"登录哔哩哔哩";
    self.view.backgroundColor = [SBTheme darkLinenColor];

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"取消"
                                                                             style:UIBarButtonItemStyleBordered
                                                                            target:self
                                                                            action:@selector(closeTapped)];

    self.card = [[UIView alloc] init];
    [SBTheme styleCard:self.card];
    [self.view addSubview:self.card];

    self.qrView = [[SBQRCodeView alloc] init];
    [self.card addSubview:self.qrView];

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.backgroundColor = [UIColor clearColor];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.numberOfLines = 2;
    self.statusLabel.font = [SBTheme bodyFont:13.5f];
    self.statusLabel.textColor = [SBTheme primaryTextColor];
    self.statusLabel.text = @"正在生成登录二维码…";
    [self.card addSubview:self.statusLabel];

    self.refreshBtn = [SBTheme glossyButtonWithTitle:@"刷新二维码" tint:[SBTheme accentBlueColor]];
    [self.refreshBtn addTarget:self action:@selector(generateQR) forControlEvents:UIControlEventTouchUpInside];
    [self.card addSubview:self.refreshBtn];

    self.cookieBtn = [SBTheme glossyButtonWithTitle:@"手动导入 Cookie 登录" tint:[UIColor colorWithWhite:0.42f alpha:1.0f]];
    [self.cookieBtn addTarget:self action:@selector(cookieTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.card addSubview:self.cookieBtn];

    [self generateQR];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;
    CGFloat cw = MIN(340.0f, w - 32.0f);
    CGFloat ch = MIN(420.0f, h - 32.0f);
    self.card.frame = CGRectMake(floorf((w - cw) * 0.5f), floorf((h - ch) * 0.5f), cw, ch);

    CGFloat qrSz = MIN(220.0f, cw - 60.0f);
    self.qrView.frame = CGRectMake(floorf((cw - qrSz) * 0.5f), 22.0f, qrSz, qrSz);
    self.statusLabel.frame = CGRectMake(16.0f, CGRectGetMaxY(self.qrView.frame) + 12.0f, cw - 32.0f, 40.0f);
    self.refreshBtn.frame = CGRectMake(24.0f, CGRectGetMaxY(self.statusLabel.frame) + 10.0f, cw - 48.0f, 36.0f);
    self.cookieBtn.frame = CGRectMake(24.0f, CGRectGetMaxY(self.refreshBtn.frame) + 10.0f, cw - 48.0f, 36.0f);
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.pollTimer invalidate];
    self.pollTimer = nil;
}

- (void)closeTapped {
    [self.pollTimer invalidate];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)generateQR {
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    self.statusLabel.text = @"正在获取二维码…";
    [[SBCoreClient shared] getPath:@"/api/login/qr" completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (!ok) {
            self.statusLabel.text = [NSString stringWithFormat:@"获取失败：%@", err ?: @"网络错误"];
            return;
        }
        self.qrKey = json[@"qrcode_key"];
        self.qrView.matrixRows = json[@"matrix"];
        self.statusLabel.text = @"请用手机哔哩哔哩 App 扫码登录\n登录后可同步历史记录并解锁 1080P";
        self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                          target:self
                                                        selector:@selector(pollQR)
                                                        userInfo:nil
                                                         repeats:YES];
    }];
}

- (void)pollQR {
    if (!self.qrKey.length) return;
    NSString *path = [NSString stringWithFormat:@"/api/login/poll?key=%@", [SBCoreClient urlEncode:self.qrKey]];
    [[SBCoreClient shared] getPath:path completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (!ok) return;
        NSInteger st = [json[@"status"] integerValue];
        if (st == 0) {
            [self.pollTimer invalidate];
            self.pollTimer = nil;
            self.statusLabel.text = @"登录成功！";
            if (self.onLoginSuccess) self.onLoginSuccess(json[@"account"]);
            [self dismissViewControllerAnimated:YES completion:nil];
        } else if (st == 86090) {
            self.statusLabel.text = @"已扫码，请在手机上点击确认登录";
        } else if (st == 86038) {
            [self.pollTimer invalidate];
            self.pollTimer = nil;
            self.statusLabel.text = @"二维码已过期，请点击刷新";
        }
    }];
}

- (void)cookieTapped {
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"导入 Cookie"
                                                 message:@"粘贴包含 SESSDATA、bili_jct、DedeUserID 的完整 Cookie 字符串"
                                                delegate:self
                                       cancelButtonTitle:@"取消"
                                       otherButtonTitles:@"登录", nil];
    av.alertViewStyle = UIAlertViewStylePlainTextInput;
    [av textFieldAtIndex:0].placeholder = @"SESSDATA=...; bili_jct=...;";
    [av show];
}

- (void)alertView:(UIAlertView *)av clickedButtonAtIndex:(NSInteger)idx {
    if (idx != 1) return;
    NSString *cookie = [av textFieldAtIndex:0].text ?: @"";
    if (!cookie.length) return;
    self.statusLabel.text = @"正在验证 Cookie…";
    [[SBCoreClient shared] postPath:@"/api/login/cookie" rawBody:cookie completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (ok && [json[@"logged_in"] boolValue]) {
            if (self.onLoginSuccess) self.onLoginSuccess(json);
            [self dismissViewControllerAnimated:YES completion:nil];
        } else {
            self.statusLabel.text = [NSString stringWithFormat:@"Cookie 无效：%@", err ?: @"未登录"];
        }
    }];
}

@end
