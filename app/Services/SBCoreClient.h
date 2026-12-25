#import <Foundation/Foundation.h>

extern NSString *const SBCoreBaseURL;
extern const int SBCorePort;

typedef void (^SBJSONCallback)(BOOL ok, NSDictionary *json, NSString *errorMsg);

@interface SBCoreClient : NSObject

+ (instancetype)shared;

- (BOOL)ensureCoreStarted;
- (void)stopCore;

- (void)getPath:(NSString *)path completion:(SBJSONCallback)completion;
- (void)postPath:(NSString *)path jsonBody:(id)obj completion:(SBJSONCallback)completion;
- (void)postPath:(NSString *)path rawBody:(NSString *)raw completion:(SBJSONCallback)completion;
- (void)fetchRawData:(NSString *)path completion:(void (^)(NSData *data))completion;

+ (NSString *)urlEncode:(NSString *)str;
+ (NSString *)coverProxyURL:(NSString *)rawURL;

@end
