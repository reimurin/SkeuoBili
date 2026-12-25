#import "SBHomeViewController.h"
#import "SBDetailViewController.h"
#import "../Views/SBVideoCell.h"
#import "../Theme/SBTheme.h"
#import "../Services/SBCoreClient.h"
#import "../Services/SBSettings.h"

@interface SBHomeViewController ()
@property (nonatomic, strong) UISegmentedControl *seg;
@property (nonatomic, strong) NSMutableArray *items;
@property (nonatomic, assign) NSInteger page;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL noMore;
@property (nonatomic, strong) UILabel *footerLabel;
@end

@implementation SBHomeViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.items = [NSMutableArray array];
    self.page = 1;

    self.view.backgroundColor = [SBTheme pinstripeColor];
    self.tableView.backgroundColor = [SBTheme pinstripeColor];
    self.tableView.backgroundView = nil;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;

    self.seg = [[UISegmentedControl alloc] initWithItems:@[@"推荐", @"热门", @"科技", @"动画", @"音乐"]];
    self.seg.segmentedControlStyle = UISegmentedControlStyleBar;
    self.seg.selectedSegmentIndex = 0;
    self.seg.tintColor = [UIColor colorWithRed:0.62f green:0.24f blue:0.38f alpha:1.0f];
    self.seg.frame = CGRectMake(0, 0, [SBTheme isPad] ? 420.0f : 296.0f, 30.0f);
    [self.seg addTarget:self action:@selector(tabChanged) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = self.seg;

    UIRefreshControl *rc = [[UIRefreshControl alloc] init];
    rc.tintColor = [SBTheme accentPinkColor];
    [rc addTarget:self action:@selector(refreshData) forControlEvents:UIControlEventValueChanged];
    self.refreshControl = rc;

    self.footerLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44.0f)];
    self.footerLabel.backgroundColor = [UIColor clearColor];
    self.footerLabel.textAlignment = NSTextAlignmentCenter;
    self.footerLabel.textColor = [SBTheme secondaryTextColor];
    self.footerLabel.font = [SBTheme bodyFont:12.5f];
    self.footerLabel.text = @"正在加载…";
    self.tableView.tableFooterView = self.footerLabel;

    [self loadPage:1 reset:YES];
    [[NSNotificationCenter defaultCenter] addObserver:self.tableView
                                             selector:@selector(reloadData)
                                                 name:SBFontScaleDidChangeNotification
                                               object:nil];
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)o {
    return [SBTheme isPad] ? YES : (o != UIInterfaceOrientationPortraitUpsideDown);
}

- (void)tabChanged {
    [self.tableView setContentOffset:CGPointZero animated:NO];
    [self loadPage:1 reset:YES];
    [[NSNotificationCenter defaultCenter] addObserver:self.tableView
                                             selector:@selector(reloadData)
                                                 name:SBFontScaleDidChangeNotification
                                               object:nil];
}

- (void)refreshData {
    [self loadPage:1 reset:YES];
    [[NSNotificationCenter defaultCenter] addObserver:self.tableView
                                             selector:@selector(reloadData)
                                                 name:SBFontScaleDidChangeNotification
                                               object:nil];
}

- (NSString *)endpointForPage:(NSInteger)pn {
    switch (self.seg.selectedSegmentIndex) {
        case 0: return [NSString stringWithFormat:@"/api/feed/recommend?pn=%ld&ps=18", (long)pn];
        case 1: return [NSString stringWithFormat:@"/api/feed/popular?pn=%ld&ps=20", (long)pn];
        case 2: return [NSString stringWithFormat:@"/api/feed/region?rid=188&pn=%ld&ps=18", (long)pn];
        case 3: return [NSString stringWithFormat:@"/api/feed/region?rid=1&pn=%ld&ps=18", (long)pn];
        case 4: return [NSString stringWithFormat:@"/api/feed/region?rid=3&pn=%ld&ps=18", (long)pn];
        default: return [NSString stringWithFormat:@"/api/feed/popular?pn=%ld&ps=20", (long)pn];
    }
}

- (void)loadPage:(NSInteger)pn reset:(BOOL)reset {
    if (self.loading) return;
    self.loading = YES;
    if (reset) {
        self.noMore = NO;
        self.footerLabel.text = @"正在加载…";
    }
    NSInteger reqSeg = self.seg.selectedSegmentIndex;
    [[SBCoreClient shared] getPath:[self endpointForPage:pn] completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        self.loading = NO;
        [self.refreshControl endRefreshing];
        if (reqSeg != self.seg.selectedSegmentIndex) return;
        if (!ok) {
            self.footerLabel.text = [NSString stringWithFormat:@"加载失败：%@（下拉重试）", err ?: @"网络错误"];
            return;
        }
        NSArray *list = json[@"items"];
        if (reset) [self.items removeAllObjects];
        if ([list isKindOfClass:[NSArray class]] && list.count > 0) {
            [self.items addObjectsFromArray:list];
            self.page = pn;
            self.noMore = [json[@"no_more"] boolValue];
            self.footerLabel.text = self.noMore ? @"没有更多了" : @"上拉加载更多";
        } else {
            self.noMore = YES;
            self.footerLabel.text = reset ? @"暂无内容" : @"没有更多了";
        }
        [self.tableView reloadData];
    }];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.items.count;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return [SBVideoCell preferredHeight];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"SBVideoCell";
    SBVideoCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) cell = [[SBVideoCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cid];
    if (ip.row < (NSInteger)self.items.count) {
        [cell configureWithDict:self.items[ip.row]];
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.row >= (NSInteger)self.items.count) return;
    NSDictionary *item = self.items[ip.row];
    SBDetailViewController *vc = [[SBDetailViewController alloc] initWithSummary:item];
    vc.hidesBottomBarWhenPushed = YES;
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)scrollViewDidScroll:(UIScrollView *)sv {
    if (self.loading || self.noMore || self.items.count == 0) return;
    if (sv.contentOffset.y + sv.bounds.size.height > sv.contentSize.height - 200.0f) {
        [self loadPage:self.page + 1 reset:NO];
    }
}

@end
