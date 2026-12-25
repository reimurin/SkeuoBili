#import "SBSettings.h"
#import <UIKit/UIKit.h>

static NSString *const kPrefsPath = @"/var/mobile/Library/Preferences/SkeuoBili/settings.plist";
NSString *const SBFontScaleDidChangeNotification = @"SBFontScaleDidChangeNotification";

@implementation SBSettings

+ (instancetype)shared {
    static SBSettings *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [[SBSettings alloc] init];
    });
    return s;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kPrefsPath];
        _defaultQuality = d[@"defaultQuality"] ? [d[@"defaultQuality"] integerValue] : 80;
        _streamMode = [d[@"streamMode"] isKindOfClass:[NSString class]] ? d[@"streamMode"] : @"auto";
        float defaultUIScale = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 1.15f : 1.08f;
        _uiFontScale = d[@"uiFontScale"] ? [d[@"uiFontScale"] floatValue] : defaultUIScale;
        if (_uiFontScale < 0.85f || _uiFontScale > 1.50f) _uiFontScale = defaultUIScale;
        _danmakuEnabled = d[@"danmakuEnabled"] ? [d[@"danmakuEnabled"] boolValue] : YES;
        _danmakuAlpha = d[@"danmakuAlpha"] ? [d[@"danmakuAlpha"] floatValue] : 0.90f;
        float defaultDMSize = (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) ? 22.0f : 18.0f;
        _danmakuFontSize = d[@"danmakuFontSize"] ? [d[@"danmakuFontSize"] floatValue] : defaultDMSize;
        if (_danmakuFontSize < 14.0f) _danmakuFontSize = defaultDMSize;
        _danmakuMaxLines = d[@"danmakuMaxLines"] ? [d[@"danmakuMaxLines"] integerValue] : 6;
        _noImageMode = d[@"noImageMode"] ? [d[@"noImageMode"] boolValue] : NO;
        _incognitoMode = d[@"incognitoMode"] ? [d[@"incognitoMode"] boolValue] : NO;
        _autoSyncCloudHistory = d[@"autoSyncCloudHistory"] ? [d[@"autoSyncCloudHistory"] boolValue] : YES;
        _showAdvancedSettings = d[@"showAdvancedSettings"] ? [d[@"showAdvancedSettings"] boolValue] : NO;
        _customApiBase = [d[@"customApiBase"] isKindOfClass:[NSString class]] ? d[@"customApiBase"] : @"";
        NSArray *hist = d[@"searchHistory"];
        _searchHistory = [hist isKindOfClass:[NSArray class]] ? [hist mutableCopy] : [NSMutableArray array];
    }
    return self;
}

- (void)addSearchKeyword:(NSString *)kw {
    NSString *trimmed = [kw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) return;
    [self.searchHistory removeObject:trimmed];
    [self.searchHistory insertObject:trimmed atIndex:0];
    while (self.searchHistory.count > 20) {
        [self.searchHistory removeLastObject];
    }
    [self save];
}

- (void)clearSearchHistory {
    [self.searchHistory removeAllObjects];
    [self save];
}

- (void)save {
    NSString *dir = [kPrefsPath stringByDeletingLastPathComponent];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *d = @{
        @"defaultQuality": @(self.defaultQuality),
        @"streamMode": self.streamMode ?: @"auto",
        @"uiFontScale": @(self.uiFontScale),
        @"danmakuEnabled": @(self.danmakuEnabled),
        @"danmakuAlpha": @(self.danmakuAlpha),
        @"danmakuFontSize": @(self.danmakuFontSize),
        @"danmakuMaxLines": @(self.danmakuMaxLines),
        @"noImageMode": @(self.noImageMode),
        @"incognitoMode": @(self.incognitoMode),
        @"autoSyncCloudHistory": @(self.autoSyncCloudHistory),
        @"showAdvancedSettings": @(self.showAdvancedSettings),
        @"customApiBase": self.customApiBase ?: @"",
        @"searchHistory": self.searchHistory ?: @[]
    };
    [d writeToFile:kPrefsPath atomically:YES];
}

+ (NSString *)labelForQuality:(NSInteger)qn {
    switch (qn) {
        case 80: return @"1080P";
        case 64: return @"720P";
        case 16: return @"360P";
        default: return [NSString stringWithFormat:@"%ldP", (long)qn];
    }
}

@end
