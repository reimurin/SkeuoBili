#import "AppDelegate.h"
#import "Theme/SBTheme.h"
#import "Services/SBCoreClient.h"
#import "Controllers/SBHomeViewController.h"
#import "Controllers/SBSearchViewController.h"
#import "Controllers/SBCacheViewController.h"
#import "Controllers/SBHistoryViewController.h"
#import "Controllers/SBMeViewController.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    [[SBCoreClient shared] ensureCoreStarted];

    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    [SBTheme applyGlobalAppearance];

    SBHomeViewController *homeVC = [[SBHomeViewController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *homeNav = [[UINavigationController alloc] initWithRootViewController:homeVC];
    homeNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"首页" image:[UIImage imageNamed:@"tab_home.png"] tag:0];

    SBSearchViewController *searchVC = [[SBSearchViewController alloc] init];
    UINavigationController *searchNav = [[UINavigationController alloc] initWithRootViewController:searchVC];
    searchNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"搜索" image:[UIImage imageNamed:@"tab_search.png"] tag:1];

    SBCacheViewController *cacheVC = [[SBCacheViewController alloc] initWithStyle:UITableViewStyleGrouped];
    UINavigationController *cacheNav = [[UINavigationController alloc] initWithRootViewController:cacheVC];
    cacheNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"缓存" image:[UIImage imageNamed:@"tab_cache.png"] tag:2];

    SBHistoryViewController *histVC = [[SBHistoryViewController alloc] initWithStyle:UITableViewStylePlain];
    UINavigationController *histNav = [[UINavigationController alloc] initWithRootViewController:histVC];
    histNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"历史" image:[UIImage imageNamed:@"tab_history.png"] tag:3];

    SBMeViewController *meVC = [[SBMeViewController alloc] initWithStyle:UITableViewStyleGrouped];
    UINavigationController *meNav = [[UINavigationController alloc] initWithRootViewController:meVC];
    meNav.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"我的" image:[UIImage imageNamed:@"tab_me.png"] tag:4];

    self.tabBarController = [[UITabBarController alloc] init];
    self.tabBarController.viewControllers = @[homeNav, searchNav, cacheNav, histNav, meNav];

    self.window.rootViewController = self.tabBarController;
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)applicationWillTerminate:(UIApplication *)application {
    [[SBCoreClient shared] stopCore];
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        [[SBCoreClient shared] ensureCoreStarted];
    });
}

@end
