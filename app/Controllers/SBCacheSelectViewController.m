#import "SBCacheSelectViewController.h"
#import "../Theme/SBTheme.h"
#import "../Services/SBCoreClient.h"
#import "../Services/SBSettings.h"

@interface SBCacheSelectViewController ()
@property (nonatomic, strong) NSDictionary *detail;
@property (nonatomic, strong) NSArray *pages;
@property (nonatomic, strong) NSMutableSet *cachedCids;
@property (nonatomic, strong) NSMutableSet *selectedIdx;
@property (nonatomic, assign) NSInteger chosenQn;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIButton *qnBtn;
@property (nonatomic, strong) UIButton *startBtn;
@end

@implementation SBCacheSelectViewController

- (instancetype)initWithVideoDetail:(NSDictionary *)detail {
    self = [super init];
    if (self) {
        _detail = detail;
        _pages = [detail[@"pages"] isKindOfClass:[NSArray class]] ? detail[@"pages"] : @[];
        _cachedCids = [NSMutableSet set];
        _selectedIdx = [NSMutableSet set];
        _chosenQn = [SBSettings shared].defaultQuality;
        NSArray *cached = detail[@"cached"];
        if ([cached isKindOfClass:[NSArray class]]) {
            for (NSDictionary *c in cached) {
                if (c[@"cid"]) [_cachedCids addObject:c[@"cid"]];
            }
        }
        if (_pages.count == 1) {
            [_selectedIdx addObject:@(0)];
        }
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [NSString stringWithFormat:@"缓存分P（共 %lu 集）", (unsigned long)self.pages.count];
    self.view.backgroundColor = [SBTheme pinstripeColor];

    // Top batch toolbar
    UIView *topBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 44.0f)];
    topBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    topBar.backgroundColor = [UIColor colorWithWhite:0.93f alpha:1.0f];
    topBar.layer.borderWidth = 0.5f;
    topBar.layer.borderColor = [SBTheme cardBorderColor].CGColor;
    [self.view addSubview:topBar];

    UIButton *allBtn = [SBTheme glossyButtonWithTitle:@"全选" tint:[SBTheme accentBlueColor]];
    allBtn.frame = CGRectMake(8, 6, 56, 32);
    [allBtn addTarget:self action:@selector(selectAll) forControlEvents:UIControlEventTouchUpInside];
    [topBar addSubview:allBtn];

    UIButton *invBtn = [SBTheme glossyButtonWithTitle:@"反选" tint:[UIColor colorWithWhite:0.48f alpha:1.0f]];
    invBtn.frame = CGRectMake(70, 6, 56, 32);
    [invBtn addTarget:self action:@selector(invertSel) forControlEvents:UIControlEventTouchUpInside];
    [topBar addSubview:invBtn];

    UIButton *uncBtn = [SBTheme glossyButtonWithTitle:@"仅未缓存" tint:[SBTheme badgeGreenColor]];
    uncBtn.frame = CGRectMake(132, 6, 78, 32);
    [uncBtn addTarget:self action:@selector(selectUncached) forControlEvents:UIControlEventTouchUpInside];
    [topBar addSubview:uncBtn];

    self.qnBtn = [SBTheme glossyButtonWithTitle:[NSString stringWithFormat:@"清晰度:%@", [SBSettings labelForQuality:self.chosenQn]]
                                           tint:[SBTheme accentPinkColor]];
    self.qnBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    self.qnBtn.frame = CGRectMake(self.view.bounds.size.width - 104, 6, 96, 32);
    [self.qnBtn addTarget:self action:@selector(pickQuality) forControlEvents:UIControlEventTouchUpInside];
    [topBar addSubview:self.qnBtn];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, 44, self.view.bounds.size.width, self.view.bounds.size.height - 100)
                                                  style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.backgroundColor = [SBTheme pinstripeColor];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    [self.view addSubview:self.tableView];

    UIView *botBar = [[UIView alloc] initWithFrame:CGRectMake(0, self.view.bounds.size.height - 56, self.view.bounds.size.width, 56)];
    botBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    botBar.backgroundColor = [UIColor colorWithWhite:0.18f alpha:0.96f];
    [self.view addSubview:botBar];

    self.startBtn = [SBTheme glossyButtonWithTitle:@"开始缓存（已选 0 集）" tint:[SBTheme accentPinkColor]];
    self.startBtn.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.startBtn.frame = CGRectMake(14, 10, self.view.bounds.size.width - 28, 36);
    [self.startBtn addTarget:self action:@selector(submitCache) forControlEvents:UIControlEventTouchUpInside];
    [botBar addSubview:self.startBtn];

    [self updateSubmitTitle];
}

- (void)updateSubmitTitle {
    [self.startBtn setTitle:[NSString stringWithFormat:@"开始缓存（已选 %lu 集 · 含弹幕封面）", (unsigned long)self.selectedIdx.count]
                   forState:UIControlStateNormal];
}

- (void)selectAll {
    for (NSInteger i = 0; i < (NSInteger)self.pages.count; i++) [self.selectedIdx addObject:@(i)];
    [self.tableView reloadData];
    [self updateSubmitTitle];
}

- (void)invertSel {
    for (NSInteger i = 0; i < (NSInteger)self.pages.count; i++) {
        NSNumber *k = @(i);
        if ([self.selectedIdx containsObject:k]) [self.selectedIdx removeObject:k];
        else [self.selectedIdx addObject:k];
    }
    [self.tableView reloadData];
    [self updateSubmitTitle];
}

- (void)selectUncached {
    [self.selectedIdx removeAllObjects];
    for (NSInteger i = 0; i < (NSInteger)self.pages.count; i++) {
        NSDictionary *p = self.pages[i];
        if (![self.cachedCids containsObject:p[@"cid"]]) {
            [self.selectedIdx addObject:@(i)];
        }
    }
    [self.tableView reloadData];
    [self updateSubmitTitle];
}

- (void)pickQuality {
    UIActionSheet *as = [[UIActionSheet alloc] initWithTitle:@"选择缓存清晰度"
                                                    delegate:self
                                           cancelButtonTitle:@"取消"
                                      destructiveButtonTitle:nil
                                           otherButtonTitles:@"1080P（自动合流 MP4）", @"720P", @"360P", nil];
    [as showInView:self.view];
}

- (void)actionSheet:(UIActionSheet *)as clickedButtonAtIndex:(NSInteger)idx {
    if (idx == as.cancelButtonIndex) return;
    NSInteger vals[] = {80, 64, 16};
    NSInteger pos = idx - 1;
    if (pos >= 0 && pos < 3) {
        self.chosenQn = vals[pos];
        [self.qnBtn setTitle:[NSString stringWithFormat:@"清晰度:%@", [SBSettings labelForQuality:self.chosenQn]]
                    forState:UIControlStateNormal];
    }
}

- (void)submitCache {
    if (self.selectedIdx.count == 0) {
        UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"提示" message:@"请先勾选至少一个分P。" delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [av show];
        return;
    }
    NSArray *sorted = [[self.selectedIdx allObjects] sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray *reqs = [NSMutableArray array];
    for (NSNumber *num in sorted) {
        NSDictionary *p = self.pages[num.integerValue];
        [reqs addObject:@{
            @"bvid": self.detail[@"bvid"] ?: @"",
            @"aid": self.detail[@"aid"] ?: @(0),
            @"cid": p[@"cid"] ?: @(0),
            @"part": p[@"page"] ?: @(num.integerValue + 1),
            @"part_title": p[@"part"] ?: @"",
            @"title": self.detail[@"title"] ?: @"",
            @"owner": self.detail[@"owner"][@"name"] ?: @"",
            @"cover": self.detail[@"cover"] ?: @"",
            @"duration": p[@"duration"] ?: @(0),
            @"qn": @(self.chosenQn)
        }];
    }
    self.startBtn.enabled = NO;
    [[SBCoreClient shared] postPath:@"/api/cache/add" jsonBody:reqs completion:^(BOOL ok, NSDictionary *json, NSString *err) {
        self.startBtn.enabled = YES;
        if (!ok) {
            UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"添加失败" message:(err ?: @"未知错误") delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
            [av show];
            return;
        }
        NSString *msg = [NSString stringWithFormat:@"已加入 %ld 个缓存任务（可到“缓存”标签查看进度与断网播放）。", (long)[json[@"added"] integerValue]];
        UIAlertView *av = [[UIAlertView alloc] initWithTitle:@"已加入缓存队列" message:msg delegate:nil cancelButtonTitle:@"好" otherButtonTitles:nil];
        [av show];
        [self.navigationController popViewControllerAnimated:YES];
    }];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.pages.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    static NSString *cid = @"CachePickCell";
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:cid];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
    NSDictionary *p = self.pages[ip.row];
    NSInteger pageNo = [p[@"page"] integerValue];
    NSString *pt = p[@"part"] ?: @"";
    BOOL isCached = [self.cachedCids containsObject:p[@"cid"]];
    cell.textLabel.text = [NSString stringWithFormat:@"P%ld  %@", (long)pageNo, pt];
    cell.textLabel.font = [SBTheme boldFont:14.0f];
    cell.detailTextLabel.text = isCached
        ? [NSString stringWithFormat:@"时长 %@ · 已在缓存列表", [SBTheme formatDuration:[p[@"duration"] integerValue]]]
        : [NSString stringWithFormat:@"时长 %@", [SBTheme formatDuration:[p[@"duration"] integerValue]]];
    cell.detailTextLabel.textColor = isCached ? [SBTheme badgeGreenColor] : [SBTheme secondaryTextColor];
    cell.accessoryType = [self.selectedIdx containsObject:@(ip.row)]
        ? UITableViewCellAccessoryCheckmark
        : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSNumber *k = @(ip.row);
    if ([self.selectedIdx containsObject:k]) [self.selectedIdx removeObject:k];
    else [self.selectedIdx addObject:k];
    [tv reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
    [self updateSubmitTitle];
}

@end
