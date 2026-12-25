#import "SBMeViewController.h"
#import "SBLoginViewController.h"
#import "SBSettingsViewController.h"
#import "SBDetailViewController.h"
#import "../Views/SBVideoCell.h"
#import "../Theme/SBTheme.h"
#import "../Services/SBCoreClient.h"
#import "../Services/SBImageLoader.h"

@interface SBFavListViewController : UITableViewController
- (instancetype)initWithFolder:(NSDictionary *)folder;
@end

@interface SBFavListViewController ()
@property (nonatomic, strong) NSDictionary *folder;
@property (nonatomic, strong) NSMutableArray *items;
@property (nonatomic, assign) NSInteger page;
@property (nonatomic, assign) BOOL hasMore;
@property (nonatomic, assign) BOOL loading;
@end

@implementation SBFavListViewController
- (instancetype)initWithFolder:(NSDictionary *)folder {
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) { _folder = folder; _items = [NSMutableArray array]; }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.folder[@"title"] ?: @"收藏夹";
    self.tableView.backgroundColor = [SBTheme pinstripeColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    [self loadPage:1];
}
- (void)loadPage:(NSInteger)pn {
    if (self.loading) return;
    self.loading = YES;
    NSString *path = [NSString stringWithFormat:@"/api/fav/list?media_id=%@&pn=%ld", self.folder[@"id"], (long)pn];
    [[SBCoreClient shared] getPath:path completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        self.loading = NO;
        if (!ok) return;
        NSArray *list = json[@"items"];
        if ([list isKindOfClass:[NSArray class]]) [self.items addObjectsFromArray:list];
        self.page = pn;
        self.hasMore = [json[@"has_more"] boolValue];
        [self.tableView reloadData];
    }];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)self.items.count; }
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip { return [SBVideoCell preferredHeight]; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    SBVideoCell *cell = [tv dequeueReusableCellWithIdentifier:@"FavCell"];
    if (!cell) cell = [[SBVideoCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"FavCell"];
    [cell configureWithDict:self.items[ip.row]];
    return cell;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    SBDetailViewController *vc = [[SBDetailViewController alloc] initWithSummary:self.items[ip.row]];
    vc.hidesBottomBarWhenPushed = YES;
    [self.navigationController pushViewController:vc animated:YES];
}
- (void)scrollViewDidScroll:(UIScrollView *)sv {
    if (!self.loading && self.hasMore && sv.contentOffset.y + sv.bounds.size.height > sv.contentSize.height - 200) {
        [self loadPage:self.page + 1];
    }
}
@end

@interface SBMeViewController ()
@property (nonatomic, strong) NSDictionary *account;
@property (nonatomic, strong) NSArray *favFolders;
@end

@implementation SBMeViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"我的";
    self.tableView.backgroundColor = [SBTheme pinstripeColor];
    self.tableView.backgroundView = nil;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"设置"
                                                                              style:UIBarButtonItemStyleBordered
                                                                             target:self
                                                                             action:@selector(openSettings)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshAccount];
}

- (void)refreshAccount {
    [[SBCoreClient shared] getPath:@"/api/account/refresh" completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (ok) {
            self.account = json;
            if ([json[@"logged_in"] boolValue]) {
                [self loadFavFolders];
            } else {
                self.favFolders = @[];
            }
            [self.tableView reloadData];
        }
    }];
}

- (void)loadFavFolders {
    [[SBCoreClient shared] getPath:@"/api/fav/folders" completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        if (ok && [json[@"items"] isKindOfClass:[NSArray class]]) {
            self.favFolders = json[@"items"];
            [self.tableView reloadData];
        }
    }];
}

- (void)openSettings {
    SBSettingsViewController *vc = [[SBSettingsViewController alloc] initWithStyle:UITableViewStyleGrouped];
    vc.hidesBottomBarWhenPushed = YES;
    [self.navigationController pushViewController:vc animated:YES];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv {
    return [self.account[@"logged_in"] boolValue] ? 3 : 2;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    BOOL loggedIn = [self.account[@"logged_in"] boolValue];
    if (s == 0) return @"账号";
    if (loggedIn && s == 1) return @"我的收藏夹";
    return @"应用";
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    BOOL loggedIn = [self.account[@"logged_in"] boolValue];
    if (s == 0) return loggedIn ? 2 : 1;
    if (loggedIn && s == 1) return MAX(1, (NSInteger)self.favFolders.count);
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    BOOL loggedIn = [self.account[@"logged_in"] boolValue];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (ip.section == 0) {
        if (!loggedIn) {
            cell.textLabel.text = @"扫码 / Cookie 登录哔哩哔哩";
            cell.detailTextLabel.text = @"登录后可同步历史记录、收藏夹、发弹幕与评论";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (ip.row == 0) {
            cell.textLabel.text = self.account[@"uname"] ?: @"已登录";
            BOOL vip = ([self.account[@"vip_status"] integerValue] == 1);
            cell.detailTextLabel.text = [NSString stringWithFormat:@"UID: %@ %@", self.account[@"mid"] ?: @"", vip ? @"· 大会员" : @""];
            cell.imageView.contentMode = UIViewContentModeScaleAspectFill;
            cell.imageView.clipsToBounds = YES;
            cell.imageView.layer.cornerRadius = 6.0f;
            [[SBImageLoader shared] loadImageURL:self.account[@"face"] intoImageView:cell.imageView targetSize:CGSizeMake(40, 40)];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = @"退出登录（同步清除本地历史）";
            cell.textLabel.textColor = [UIColor redColor];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
        }
    } else if (loggedIn && ip.section == 1) {
        if (self.favFolders.count == 0) {
            cell.textLabel.text = @"暂无收藏夹";
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            NSDictionary *f = self.favFolders[ip.row];
            cell.textLabel.text = f[@"title"] ?: @"";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ 个视频", f[@"count"] ?: @(0)];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    } else {
        cell.textLabel.text = @"播放、弹幕与缓存设置";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    BOOL loggedIn = [self.account[@"logged_in"] boolValue];
    if (ip.section == 0) {
        if (!loggedIn) {
            SBLoginViewController *lvc = [[SBLoginViewController alloc] init];
            lvc.onLoginSuccess = ^(NSDictionary *acc) { [self refreshAccount]; };
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:lvc];
            if ([SBTheme isPad]) nav.modalPresentationStyle = UIModalPresentationFormSheet;
            [self presentViewController:nav animated:YES completion:nil];
        } else if (ip.row == 1) {
            [[SBCoreClient shared] getPath:@"/api/logout" completion:^(BOOL ok, NSDictionary *j, NSString *e) {
                [self refreshAccount];
            }];
        }
    } else if (loggedIn && ip.section == 1) {
        if (ip.row < (NSInteger)self.favFolders.count) {
            SBFavListViewController *fvc = [[SBFavListViewController alloc] initWithFolder:self.favFolders[ip.row]];
            fvc.hidesBottomBarWhenPushed = YES;
            [self.navigationController pushViewController:fvc animated:YES];
        }
    } else {
        [self openSettings];
    }
}

@end
