#import "SBSettingsViewController.h"
#import "../Theme/SBTheme.h"
#import "../Services/SBSettings.h"
#import "../Services/SBCoreClient.h"
#import "../Services/SBImageLoader.h"

@interface SBSettingsViewController () <UIAlertViewDelegate>
@property (nonatomic, assign) NSInteger versionTapCount;
@end

@implementation SBSettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"设置";
    self.tableView.backgroundColor = [SBTheme pinstripeColor];
    self.tableView.backgroundView = nil;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return [SBSettings shared].showAdvancedSettings ? 5 : 4;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    switch (s) {
        case 0: return @"播放、显示与字体";
        case 1: return @"弹幕默认参数（针对 A5 低内存优化）";
        case 2: return @"隐私与省流";
        case 3: return @"存储与关于";
        case 4: return @"高级（实验性）";
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 4) {
        return @"默认留空即使用官方 api.bilibili.com。仅在自建反代或镜像时填写（以 https:// 或 http:// 开头）。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    switch (s) {
        case 0: return 3;
        case 1: return 4;
        case 2: return 3;
        case 3: return 2;
        case 4: return 2;
        default: return 0;
    }
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    SBSettings *st = [SBSettings shared];

    cell.textLabel.font = [SBTheme boldFont:15.0f];
    cell.detailTextLabel.font = [SBTheme bodyFont:13.5f];

    if (ip.section == 0) {
        if (ip.row == 0) {
            cell.textLabel.text = @"默认清晰度";
            cell.detailTextLabel.text = [SBSettings labelForQuality:st.defaultQuality];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (ip.row == 1) {
            cell.textLabel.text = @"播放流模式";
            cell.detailTextLabel.text = [st.streamMode isEqualToString:@"mp4"] ? @"MP4 单流（最稳）" : @"自动 HLS/DASH（支持 1080P）";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.text = @"界面字体大小";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%d%%", (int)roundf(st.uiFontScale * 100)];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (ip.section == 1) {
        if (ip.row == 0) {
            cell.textLabel.text = @"默认开启弹幕";
            UISwitch *sw = [[UISwitch alloc] init];
            sw.on = st.danmakuEnabled;
            sw.tag = 100;
            [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (ip.row == 1) {
            cell.textLabel.text = @"弹幕透明度";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%d%%", (int)(st.danmakuAlpha * 100)];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (ip.row == 2) {
            cell.textLabel.text = @"弹幕字号（大小）";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f pt", st.danmakuFontSize];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.text = @"同屏最大行数";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld 行", (long)st.danmakuMaxLines];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else if (ip.section == 2) {
        UISwitch *sw = [[UISwitch alloc] init];
        [sw addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        if (ip.row == 0) {
            cell.textLabel.text = @"无图模式（省内存/流量）";
            sw.on = st.noImageMode;
            sw.tag = 200;
        } else if (ip.row == 1) {
            cell.textLabel.text = @"无痕播放（不记录历史）";
            sw.on = st.incognitoMode;
            sw.tag = 201;
        } else {
            cell.textLabel.text = @"自动同步历史到云端";
            sw.on = st.autoSyncCloudHistory;
            sw.tag = 202;
        }
    } else if (ip.section == 3) {
        if (ip.row == 0) {
            cell.textLabel.text = @"清空封面与图片缓存";
            cell.textLabel.textColor = [SBTheme accentPinkColor];
        } else {
            cell.textLabel.text = @"SkeuoBili 哔哩经典";
            cell.detailTextLabel.text = @"v0.2.6 (ARMv7 iOS 6)";
            cell.selectionStyle = UITableViewCellSelectionStyleGray;
        }
    } else {
        if (ip.row == 0) {
            cell.textLabel.text = @"自定义 API 根地址";
            cell.detailTextLabel.text = st.customApiBase.length ? st.customApiBase : @"默认（空）";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            cell.textLabel.text = @"隐藏高级选项";
            cell.textLabel.textColor = [SBTheme secondaryTextColor];
        }
    }
    return cell;
}

- (void)switchChanged:(UISwitch *)sw {
    SBSettings *st = [SBSettings shared];
    if (sw.tag == 100) st.danmakuEnabled = sw.on;
    else if (sw.tag == 200) st.noImageMode = sw.on;
    else if (sw.tag == 201) st.incognitoMode = sw.on;
    else if (sw.tag == 202) st.autoSyncCloudHistory = sw.on;
    [st save];
}

- (void)showSheetTag:(NSInteger)tag title:(NSString *)title options:(NSArray *)opts {
    UIActionSheet *as = [[UIActionSheet alloc] initWithTitle:title
                                                    delegate:self
                                           cancelButtonTitle:@"取消"
                                      destructiveButtonTitle:nil
                                           otherButtonTitles:nil];
    for (NSString *o in opts) [as addButtonWithTitle:o];
    as.tag = tag;
    [as showInView:self.view];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    SBSettings *st = [SBSettings shared];

    if (ip.section == 0 && ip.row == 0) {
        [self showSheetTag:10 title:@"选择默认清晰度" options:@[@"1080P（推荐，DASH 合流）", @"720P（省流流畅）", @"360P（极省流量）"]];
    } else if (ip.section == 0 && ip.row == 1) {
        [self showSheetTag:11 title:@"选择播放流模式" options:@[@"自动 HLS/DASH（解锁 1080P）", @"MP4 单流（最稳，通常 720P）"]];
    } else if (ip.section == 0 && ip.row == 2) {
        [self showSheetTag:12 title:@"界面字体大小（实时生效）" options:@[@"90%（紧凑）", @"100%（标准）", @"115%（推荐）", @"125%（大号）", @"140%（特大）"]];
    } else if (ip.section == 1 && ip.row == 1) {
        [self showSheetTag:21 title:@"弹幕透明度" options:@[@"50%", @"70%", @"88%", @"100%"]];
    } else if (ip.section == 1 && ip.row == 2) {
        [self showSheetTag:22 title:@"弹幕字号（大小）" options:@[@"16 pt（偏小）", @"18 pt（适中）", @"22 pt（推荐）", @"26 pt（较大）", @"30 pt（超大）"]];
    } else if (ip.section == 1 && ip.row == 3) {
        [self showSheetTag:23 title:@"同屏最大行数（越小越流畅）" options:@[@"3 行", @"5 行", @"6 行（推荐）", @"8 行"]];
    } else if (ip.section == 3 && ip.row == 0) {
        [[SBImageLoader shared] clearMemoryCache];
        [[SBCoreClient shared] getPath:@"/api/cache/clear_covers" completion:^(BOOL ok, NSDictionary *json, NSString *err) {
            UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"已清理" message:@"封面与内存图片缓存已清空。" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [av show];
        }];
    } else if (ip.section == 3 && ip.row == 1) {
        // Hidden unlock: tap version row 5 times to reveal Advanced settings
        self.versionTapCount++;
        if (self.versionTapCount >= 5) {
            self.versionTapCount = 0;
            st.showAdvancedSettings = !st.showAdvancedSettings;
            [st save];
            [self.tableView reloadData];
            UIAlertView *av = [[UIAlertView alloc] initWithTitle:st.showAdvancedSettings ? @"已显示高级设置" : @"已隐藏高级设置"
                                                         message:st.showAdvancedSettings ? @"可在下方设置自定义 API 根地址（默认留空）。" : @"连续点击版本号 5 次可再次显示。"
                                                        delegate:nil
                                               cancelButtonTitle:@"好"
                                               otherButtonTitles:nil];
            [av show];
        }
    } else if (ip.section == 4 && ip.row == 0) {
        UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"自定义 API 根地址"
                                                     message:@"留空则使用官方默认 api.bilibili.com"
                                                    delegate:self
                                           cancelButtonTitle:@"取消"
                                           otherButtonTitles:@"保存", @"清空默认", nil];
        av.alertViewStyle = UIAlertViewStylePlainTextInput;
        av.tag = 301;
        UITextField *tf = [av textFieldAtIndex:0];
        tf.placeholder = @"https://your-mirror.example.com";
        tf.text = st.customApiBase ?: @"";
        tf.keyboardType = UIKeyboardTypeURL;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        [av show];
    } else if (ip.section == 4 && ip.row == 1) {
        st.showAdvancedSettings = NO;
        [st save];
        [self.tableView reloadData];
    }
}

- (void)alertView:(UIAlertView *)av clickedButtonAtIndex:(NSInteger)idx {
    if (av.tag != 301 || idx == av.cancelButtonIndex) return;
    NSString *val = (idx == 2) ? @"" : ([av textFieldAtIndex:0].text ?: @"");
    [[SBCoreClient shared] postPath:@"/api/config/api_base" rawBody:val completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (!ok) {
            UIAlertView *errAv = [[UIAlertView alloc] initWithTitle:@"设置失败" message:(err ?: @"格式错误") delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [errAv show];
            return;
        }
        [SBSettings shared].customApiBase = json[@"api_base"] ?: @"";
        [[SBSettings shared] save];
        [self.tableView reloadData];
    }];
}

- (void)actionSheet:(UIActionSheet *)as clickedButtonAtIndex:(NSInteger)idx {
    if (idx == as.cancelButtonIndex) return;
    SBSettings *st = [SBSettings shared];
    NSInteger pos = idx - 1;
    if (as.tag == 10) {
        NSInteger vals[] = {80, 64, 16};
        if (pos >= 0 && pos < 3) st.defaultQuality = vals[pos];
    } else if (as.tag == 11) {
        st.streamMode = (pos == 1) ? @"mp4" : @"auto";
    } else if (as.tag == 12) {
        float vals[] = {0.90f, 1.00f, 1.15f, 1.25f, 1.40f};
        if (pos >= 0 && pos < 5) {
            st.uiFontScale = vals[pos];
            [st save];
            [[NSNotificationCenter defaultCenter] postNotificationName:SBFontScaleDidChangeNotification object:nil];
        }
    } else if (as.tag == 21) {
        float vals[] = {0.5f, 0.7f, 0.88f, 1.0f};
        if (pos >= 0 && pos < 4) st.danmakuAlpha = vals[pos];
    } else if (as.tag == 22) {
        float vals[] = {16.0f, 18.0f, 22.0f, 26.0f, 30.0f};
        if (pos >= 0 && pos < 5) st.danmakuFontSize = vals[pos];
    } else if (as.tag == 23) {
        NSInteger vals[] = {3, 5, 6, 8};
        if (pos >= 0 && pos < 4) st.danmakuMaxLines = vals[pos];
    }
    [st save];
    [self.tableView reloadData];
}

@end
