#import "SBCacheViewController.h"
#import "SBDetailViewController.h"
#import "../Theme/SBTheme.h"
#import "../Services/SBCoreClient.h"

@interface SBCacheViewController ()
@property (nonatomic, strong) NSMutableArray *activeTasks;
@property (nonatomic, strong) NSMutableArray *doneTasks;
@property (nonatomic, strong) UILabel *spaceLabel;
@property (nonatomic, strong) NSTimer *pollTimer;
@end

@implementation SBCacheViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"离线缓存";
    self.activeTasks = [NSMutableArray array];
    self.doneTasks = [NSMutableArray array];
    self.tableView.backgroundColor = [SBTheme pinstripeColor];
    self.tableView.backgroundView = nil;

    self.spaceLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 36.0f)];
    self.spaceLabel.backgroundColor = [UIColor colorWithWhite:0.18f alpha:0.95f];
    self.spaceLabel.textColor = [UIColor whiteColor];
    self.spaceLabel.font = [SBTheme boldFont:12.0f];
    self.spaceLabel.textAlignment = NSTextAlignmentCenter;
    self.spaceLabel.text = @"正在读取缓存空间…";
    self.tableView.tableHeaderView = self.spaceLabel;

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"刷新"
                                                                              style:UIBarButtonItemStyleBordered
                                                                             target:self
                                                                             action:@selector(reloadList)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadList];
    self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:1.5
                                                      target:self
                                                    selector:@selector(reloadList)
                                                    userInfo:nil
                                                     repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.pollTimer invalidate];
    self.pollTimer = nil;
}

- (void)reloadList {
    [[SBCoreClient shared] getPath:@"/api/cache/list" completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (!ok) return;
        [self.activeTasks removeAllObjects];
        [self.doneTasks removeAllObjects];
        NSArray *tasks = json[@"tasks"];
        if ([tasks isKindOfClass:[NSArray class]]) {
            for (NSDictionary *t in tasks) {
                if ([t[@"status"] isEqualToString:@"done"]) [self.doneTasks addObject:t];
                else [self.activeTasks addObject:t];
            }
        }
        unsigned long long media = [json[@"media_bytes"] unsignedLongLongValue];
        unsigned long long covers = [json[@"covers_bytes"] unsignedLongLongValue];
        unsigned long long freeB = [json[@"free_bytes"] unsignedLongLongValue];
        BOOL low = [json[@"low_space"] boolValue];
        self.spaceLabel.text = [NSString stringWithFormat:@"已缓存 %@ · 封面 %@ · 剩余 %@%@",
                                [SBTheme formatBytes:media],
                                [SBTheme formatBytes:covers],
                                [SBTheme formatBytes:freeB],
                                low ? @" ⚠空间不足" : @""];
        self.spaceLabel.textColor = low ? [UIColor colorWithRed:1.0f green:0.55f blue:0.45f alpha:1.0f] : [UIColor whiteColor];
        [self.tableView reloadData];
    }];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return 2;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return [NSString stringWithFormat:@"正在缓存 / 队列（%lu）", (unsigned long)self.activeTasks.count];
    return [NSString stringWithFormat:@"已缓存可离线观看（%lu）", (unsigned long)self.doneTasks.count];
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 1 && self.activeTasks.count == 0 && self.doneTasks.count == 0) {
        return @"暂无缓存任务。可在视频详情页点击「缓存分P」多选下载（自动保存视频、封面与弹幕）。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return (s == 0) ? (NSInteger)self.activeTasks.count : (NSInteger)self.doneTasks.count;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return 66.0f;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"CacheRow";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    }
    NSDictionary *t = (ip.section == 0) ? self.activeTasks[ip.row] : self.doneTasks[ip.row];
    NSString *pt = t[@"part_title"] ?: @"";
    NSInteger pno = [t[@"part"] integerValue];
    cell.textLabel.text = pt.length ? [NSString stringWithFormat:@"P%ld %@ — %@", (long)pno, pt, t[@"title"] ?: @""] : (t[@"title"] ?: @"");
    cell.textLabel.font = [SBTheme boldFont:13.5f];

    if (ip.section == 0) {
        NSString *st = t[@"status"] ?: @"";
        unsigned long long dl = [t[@"downloaded_bytes"] unsignedLongLongValue];
        unsigned long long tot = [t[@"total_bytes"] unsignedLongLongValue];
        unsigned long long spd = [t[@"speed_bps"] unsignedLongLongValue];
        if ([st isEqualToString:@"downloading"]) {
            int pct = (tot > 0) ? (int)MIN(100ULL, (dl * 100ULL) / tot) : 0;
            cell.detailTextLabel.text = [NSString stringWithFormat:@"下载中 %d%% · %@ / %@ · %@/s（点击暂停）",
                                         pct, [SBTheme formatBytes:dl], [SBTheme formatBytes:tot], [SBTheme formatBytes:spd]];
            cell.detailTextLabel.textColor = [SBTheme accentBlueColor];
        } else if ([st isEqualToString:@"muxing"]) {
            cell.detailTextLabel.text = @"正在本机封装 MP4（请稍候）…";
            cell.detailTextLabel.textColor = [SBTheme accentPinkColor];
        } else if ([st isEqualToString:@"paused"]) {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"已暂停（已下 %@ · 点击继续）", [SBTheme formatBytes:dl]];
            cell.detailTextLabel.textColor = [SBTheme secondaryTextColor];
        } else if ([st isEqualToString:@"failed"]) {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"失败：%@（点击重试）", t[@"error"] ?: @"未知"];
            cell.detailTextLabel.textColor = [UIColor redColor];
        } else {
            cell.detailTextLabel.text = @"排队等待中…（点击暂停）";
            cell.detailTextLabel.textColor = [SBTheme secondaryTextColor];
        }
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else {
        NSString *lbl = t[@"actual_label"] ?: @"";
        unsigned long long fsz = [t[@"file_size"] unsignedLongLongValue];
        BOOL dm = [t[@"has_danmaku"] boolValue];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ · %@ · 点此离线播放",
                                     lbl.length ? lbl : @"MP4",
                                     [SBTheme formatBytes:fsz],
                                     dm ? @"含离线弹幕" : @"无弹幕"];
        cell.detailTextLabel.textColor = [SBTheme badgeGreenColor];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        NSDictionary *t = self.activeTasks[ip.row];
        NSString *st = t[@"status"] ?: @"";
        NSString *tid = [SBCoreClient urlEncode:t[@"id"] ?: @""];
        if ([st isEqualToString:@"downloading"] || [st isEqualToString:@"queued"]) {
            [[SBCoreClient shared] getPath:[NSString stringWithFormat:@"/api/cache/pause?id=%@", tid] completion:^(BOOL ok, NSDictionary *j, NSString *e) {
                [self reloadList];
            }];
        } else if ([st isEqualToString:@"paused"] || [st isEqualToString:@"failed"]) {
            [[SBCoreClient shared] getPath:[NSString stringWithFormat:@"/api/cache/resume?id=%@", tid] completion:^(BOOL ok, NSDictionary *j, NSString *e) {
                [self reloadList];
            }];
        }
    } else {
        NSDictionary *t = self.doneTasks[ip.row];
        SBDetailViewController *vc = [[SBDetailViewController alloc] initWithOfflineTask:t];
        vc.hidesBottomBarWhenPushed = YES;
        [self.navigationController pushViewController:vc animated:YES];
    }
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete) return;
    NSDictionary *t = (ip.section == 0) ? self.activeTasks[ip.row] : self.doneTasks[ip.row];
    NSString *tid = [SBCoreClient urlEncode:t[@"id"] ?: @""];
    [[SBCoreClient shared] getPath:[NSString stringWithFormat:@"/api/cache/delete?id=%@", tid] completion:^(BOOL ok, NSDictionary *j, NSString *e) {
        [self reloadList];
    }];
}

@end
