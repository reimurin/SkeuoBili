#import "SBSearchViewController.h"
#import "SBDetailViewController.h"
#import "../Views/SBVideoCell.h"
#import "../Theme/SBTheme.h"
#import "../Services/SBCoreClient.h"
#import "../Services/SBSettings.h"

@interface SBSearchViewController ()
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSMutableArray *results;
@property (nonatomic, copy) NSString *lastKeyword;
@property (nonatomic, assign) NSInteger page;
@property (nonatomic, assign) NSInteger totalPages;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL showingHistory;
@end

@implementation SBSearchViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"搜索";
    self.view.backgroundColor = [SBTheme pinstripeColor];
    self.results = [NSMutableArray array];
    self.showingHistory = YES;

    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44.0f)];
    self.searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.searchBar.placeholder = @"搜索视频 / 输入 BV 号或 av 号直达";
    self.searchBar.tintColor = [UIColor colorWithRed:0.62f green:0.24f blue:0.38f alpha:1.0f];
    self.searchBar.delegate = self;
    [self.view addSubview:self.searchBar];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, 44.0f, self.view.bounds.size.width, self.view.bounds.size.height - 44.0f)
                                                  style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.backgroundColor = [SBTheme pinstripeColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.view addSubview:self.tableView];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.showingHistory) [self.tableView reloadData];
}

- (void)searchBarTextDidBeginEditing:(UISearchBar *)sb {
    [sb setShowsCancelButton:YES animated:YES];
}

- (void)searchBarCancelButtonClicked:(UISearchBar *)sb {
    [sb setShowsCancelButton:NO animated:YES];
    [sb resignFirstResponder];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)sb {
    [sb setShowsCancelButton:NO animated:YES];
    [sb resignFirstResponder];
    [self runSearch:sb.text page:1 reset:YES];
}

- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)txt {
    if (!txt.length) {
        self.showingHistory = YES;
        self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
        [self.tableView reloadData];
    }
}

- (void)runSearch:(NSString *)kw page:(NSInteger)pn reset:(BOOL)reset {
    NSString *trimmed = [kw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) return;
    if (self.loading) return;
    self.loading = YES;
    self.showingHistory = NO;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.lastKeyword = trimmed;
    [[SBSettings shared] addSearchKeyword:trimmed];

    NSString *path = [NSString stringWithFormat:@"/api/search?kw=%@&pn=%ld",
                      [SBCoreClient urlEncode:trimmed], (long)pn];
    [[SBCoreClient shared] getPath:path completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        self.loading = NO;
        if (!ok) {
            UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"搜索失败" message:(err ?: @"网络错误") delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [av show];
            return;
        }
        if (reset) [self.results removeAllObjects];
        NSArray *list = json[@"items"];
        if ([list isKindOfClass:[NSArray class]]) {
            [self.results addObjectsFromArray:list];
        }
        self.page = pn;
        self.totalPages = [json[@"num_pages"] integerValue];
        [self.tableView reloadData];

        if ([json[@"direct"] boolValue] && self.results.count == 1) {
            SBDetailViewController *vc = [[SBDetailViewController alloc] initWithSummary:self.results[0]];
            vc.hidesBottomBarWhenPushed = YES;
            [self.navigationController pushViewController:vc animated:YES];
        }
    }];
}

- (void)clearHistoryTapped {
    [[SBSettings shared] clearSearchHistory];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    if (self.showingHistory) {
        NSInteger cnt = (NSInteger)[SBSettings shared].searchHistory.count;
        return cnt > 0 ? cnt + 1 : 0;
    }
    return (NSInteger)self.results.count;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return self.showingHistory ? 44.0f : [SBVideoCell preferredHeight];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (self.showingHistory) {
        static NSString *hid = @"HistCell";
        UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:hid];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:hid];
        }
        NSArray *h = [SBSettings shared].searchHistory;
        if (ip.row < (NSInteger)h.count) {
            cell.textLabel.text = h[ip.row];
            cell.textLabel.textColor = [SBTheme primaryTextColor];
            cell.textLabel.textAlignment = NSTextAlignmentLeft;
            cell.textLabel.font = [SBTheme bodyFont:14.5f];
        } else {
            cell.textLabel.text = @"清空搜索历史";
            cell.textLabel.textColor = [SBTheme accentPinkColor];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.font = [SBTheme boldFont:13.5f];
        }
        return cell;
    }
    static NSString *vid = @"SBVideoCell";
    SBVideoCell *cell = [tv dequeueReusableCellWithIdentifier:vid];
    if (!cell) cell = [[SBVideoCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:vid];
    [cell configureWithDict:self.results[ip.row]];
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    [self.searchBar resignFirstResponder];
    if (self.showingHistory) {
        NSArray *h = [SBSettings shared].searchHistory;
        if (ip.row < (NSInteger)h.count) {
            NSString *kw = h[ip.row];
            self.searchBar.text = kw;
            [self runSearch:kw page:1 reset:YES];
        } else {
            [self clearHistoryTapped];
        }
        return;
    }
    NSDictionary *item = self.results[ip.row];
    SBDetailViewController *vc = [[SBDetailViewController alloc] initWithSummary:item];
    vc.hidesBottomBarWhenPushed = YES;
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)scrollViewDidScroll:(UIScrollView *)sv {
    if (self.showingHistory || self.loading || self.page >= self.totalPages || self.results.count == 0) return;
    if (sv.contentOffset.y + sv.bounds.size.height > sv.contentSize.height - 200.0f) {
        [self runSearch:self.lastKeyword page:self.page + 1 reset:NO];
    }
}

@end
