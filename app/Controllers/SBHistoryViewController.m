#import "SBHistoryViewController.h"
#import "SBDetailViewController.h"
#import "../Views/SBVideoCell.h"
#import "../Theme/SBTheme.h"
#import "../Services/SBCoreClient.h"
#import "../Services/SBSettings.h"

@interface SBHistoryViewController ()
@property (nonatomic, strong) UISegmentedControl *seg;
@property (nonatomic, strong) NSMutableArray *items;
@property (nonatomic, strong) UILabel *infoLabel;
@end

@implementation SBHistoryViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.items = [NSMutableArray array];
    self.tableView.backgroundColor = [SBTheme pinstripeColor];
    self.tableView.backgroundView = nil;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;

    self.seg = [[UISegmentedControl alloc] initWithItems:@[@"本机历史", @"云端同步历史"]];
    self.seg.segmentedControlStyle = UISegmentedControlStyleBar;
    self.seg.selectedSegmentIndex = 0;
    self.seg.tintColor = [UIColor colorWithRed:0.62f green:0.24f blue:0.38f alpha:1.0f];
    [self.seg addTarget:self action:@selector(reloadHistory) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = self.seg;

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空"
                                                                              style:UIBarButtonItemStyleBordered
                                                                             target:self
                                                                             action:@selector(clearLocal)];

    self.infoLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 32.0f)];
    self.infoLabel.backgroundColor = [UIColor clearColor];
    self.infoLabel.textAlignment = NSTextAlignmentCenter;
    self.infoLabel.font = [SBTheme bodyFont:12.0f];
    self.infoLabel.textColor = [SBTheme secondaryTextColor];
    self.tableView.tableHeaderView = self.infoLabel;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadHistory];
}

- (void)reloadHistory {
    BOOL cloud = (self.seg.selectedSegmentIndex == 1);
    self.navigationItem.rightBarButtonItem.enabled = !cloud;
    self.infoLabel.text = [SBSettings shared].incognitoMode
        ? @"当前为无痕播放模式（不会记录新历史）"
        : (cloud ? @"显示 B 站账号云端历史" : @"精确记录本地观看进度，点击可续播");

    NSString *path = cloud ? @"/api/history/cloud" : @"/api/history/local";
    [[SBCoreClient shared] getPath:path completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        [self.items removeAllObjects];
        if (!ok) {
            self.infoLabel.text = cloud ? @"请先在“我的”中登录账号以查看云端历史" : (err ?: @"读取失败");
            [self.tableView reloadData];
            return;
        }
        NSArray *list = json[@"items"];
        if ([list isKindOfClass:[NSArray class]]) [self.items addObjectsFromArray:list];
        if (self.items.count == 0) {
            self.infoLabel.text = cloud ? @"云端暂无观看记录" : @"本地暂无观看记录";
        }
        [self.tableView reloadData];
    }];
}

- (void)clearLocal {
    [[SBCoreClient shared] getPath:@"/api/history/clear" completion:^(BOOL ok, NSDictionary *j, NSString *e) {
        [self reloadHistory];
    }];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return (NSInteger)self.items.count;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return [SBVideoCell preferredHeight];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"HistVideoCell";
    SBVideoCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) cell = [[SBVideoCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
    [cell configureWithDict:self.items[ip.row]];
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *item = self.items[ip.row];
    SBDetailViewController *vc = [[SBDetailViewController alloc] initWithSummary:item];
    vc.hidesBottomBarWhenPushed = YES;
    [self.navigationController pushViewController:vc animated:YES];
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    return (self.seg.selectedSegmentIndex == 0);
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete) return;
    NSDictionary *it = self.items[ip.row];
    NSString *bv = [SBCoreClient urlEncode:it[@"bvid"] ?: @""];
    [[SBCoreClient shared] getPath:[NSString stringWithFormat:@"/api/history/delete?bvid=%@", bv] completion:^(BOOL ok, NSDictionary *j, NSString *e) {
        [self reloadHistory];
    }];
}

@end
