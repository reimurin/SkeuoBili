#import "SBCoreClient.h"
#include <arpa/inet.h>
#include <netinet/in.h>
#include <signal.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

extern char **environ;

const int SBCorePort = 19190;
NSString *const SBCoreBaseURL = @"http://127.0.0.1:19190";

@interface SBCoreClient ()
@property (nonatomic, assign) pid_t childPid;
@end

@implementation SBCoreClient

+ (instancetype)shared {
    static SBCoreClient *c = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        c = [[SBCoreClient alloc] init];
    });
    return c;
}

- (BOOL)pingSync {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return NO;
    struct timeval tv = {0, 400000};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(SBCorePort);
    inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr);
    BOOL ok = (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0);
    if (ok) {
        const char *req = "GET /health HTTP/1.1\r\nHost: 127.0.0.1:19190\r\nConnection: close\r\n\r\n";
        send(fd, req, strlen(req), 0);
        char buf[256];
        ssize_t n = recv(fd, buf, sizeof(buf) - 1, 0);
        if (n <= 0) ok = NO;
    }
    close(fd);
    return ok;
}

- (BOOL)ensureCoreStarted {
    if ([self pingSync]) return YES;

    NSString *corePath = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"skeuobili-core"];
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:corePath]) {
        NSLog(@"[SBCoreClient] missing core binary at %@", corePath);
        return NO;
    }

    char *argv[] = {
        (char *)[corePath fileSystemRepresentation],
        (char *)"--port",
        (char *)"19190",
        (char *)"--data-dir",
        (char *)"/var/mobile/Library/Preferences/SkeuoBili",
        (char *)"--cache-dir",
        (char *)"/var/mobile/Library/Caches/SkeuoBili",
        (char *)"--watch-parent",
        NULL
    };
    pid_t pid = 0;
    int rc = posix_spawn(&pid, argv[0], NULL, NULL, argv, environ);
    if (rc == 0) {
        self.childPid = pid;
        for (int i = 0; i < 20; i++) {
            usleep(100000);
            if ([self pingSync]) return YES;
        }
    }
    NSLog(@"[SBCoreClient] failed to spawn core rc=%d", rc);
    return NO;
}

- (void)stopCore {
    if (self.childPid > 0) {
        kill(self.childPid, SIGTERM);
        self.childPid = 0;
    }
}

+ (NSString *)urlEncode:(NSString *)str {
    if (!str.length) return @"";
    CFStringRef enc = CFURLCreateStringByAddingPercentEscapes(
        kCFAllocatorDefault,
        (__bridge CFStringRef)str,
        NULL,
        CFSTR("!*'();:@&=+$,/?%#[] "),
        kCFStringEncodingUTF8
    );
    return (__bridge_transfer NSString *)enc ?: @"";
}

+ (NSString *)coverProxyURL:(NSString *)rawURL {
    if (!rawURL.length) return @"";
    return [NSString stringWithFormat:@"/api/cover?url=%@", [self urlEncode:rawURL]];
}

- (NSData *)sendSyncMethod:(NSString *)method path:(NSString *)path body:(NSData *)body outStatus:(NSInteger *)outStatus outError:(NSString **)outErr {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        if (outErr) *outErr = @"socket 失败";
        return nil;
    }
    struct timeval tv = {20, 0};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(SBCorePort);
    inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr);

    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        if (outErr) *outErr = @"本地核心未启动";
        return nil;
    }

    NSUInteger bodyLen = body ? body.length : 0;
    NSString *head = [NSString stringWithFormat:
                      @"%@ %@ HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: %lu\r\nConnection: close\r\n\r\n",
                      method, path, SBCorePort, (unsigned long)bodyLen];
    NSData *headData = [head dataUsingEncoding:NSUTF8StringEncoding];
    send(fd, headData.bytes, headData.length, 0);
    if (bodyLen > 0) {
        const uint8_t *p = (const uint8_t *)body.bytes;
        NSUInteger sent = 0;
        while (sent < bodyLen) {
            ssize_t s = send(fd, p + sent, bodyLen - sent, 0);
            if (s <= 0) break;
            sent += (NSUInteger)s;
        }
    }

    NSMutableData *resp = [NSMutableData data];
    char buf[8192];
    ssize_t n;
    while ((n = recv(fd, buf, sizeof(buf), 0)) > 0) {
        [resp appendBytes:buf length:(NSUInteger)n];
    }
    close(fd);

    const char *sep = "\r\n\r\n";
    NSData *sepData = [NSData dataWithBytes:sep length:4];
    NSRange r = [resp rangeOfData:sepData options:0 range:NSMakeRange(0, resp.length)];
    if (r.location == NSNotFound) {
        if (outErr) *outErr = @"无效响应";
        return nil;
    }
    NSData *hdrData = [resp subdataWithRange:NSMakeRange(0, r.location)];
    NSString *hdrStr = [[NSString alloc] initWithData:hdrData encoding:NSUTF8StringEncoding];
    NSArray *parts = [hdrStr componentsSeparatedByString:@" "];
    if (outStatus && parts.count >= 2) {
        *outStatus = [parts[1] integerValue];
    }
    NSUInteger bodyStart = r.location + 4;
    if (bodyStart >= resp.length) return [NSData data];
    return [resp subdataWithRange:NSMakeRange(bodyStart, resp.length - bodyStart)];
}

- (void)dispatchMethod:(NSString *)method path:(NSString *)path body:(NSData *)body completion:(SBJSONCallback)completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSInteger status = 0;
        NSString *err = nil;
        NSData *bodyData = [self sendSyncMethod:method path:path body:body outStatus:&status outError:&err];
        if (!bodyData && err) {
            [self ensureCoreStarted];
            err = nil;
            bodyData = [self sendSyncMethod:method path:path body:body outStatus:&status outError:&err];
        }
        NSDictionary *parsed = nil;
        BOOL ok = NO;
        if (bodyData.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:bodyData options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                parsed = (NSDictionary *)obj;
                ok = (status >= 200 && status < 300) && ([parsed[@"ok"] boolValue]);
                if (!ok && !err) err = parsed[@"error"] ?: @"请求失败";
            } else {
                if (!err) err = @"JSON 解析失败";
            }
        } else if (!err) {
            err = @"空响应";
        }
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(ok, parsed, ok ? nil : err);
            });
        }
    });
}

- (void)getPath:(NSString *)path completion:(SBJSONCallback)completion {
    [self dispatchMethod:@"GET" path:path body:nil completion:completion];
}

- (void)postPath:(NSString *)path jsonBody:(id)obj completion:(SBJSONCallback)completion {
    NSData *data = obj ? [NSJSONSerialization dataWithJSONObject:obj options:0 error:nil] : nil;
    [self dispatchMethod:@"POST" path:path body:data completion:completion];
}

- (void)postPath:(NSString *)path rawBody:(NSString *)raw completion:(SBJSONCallback)completion {
    NSData *data = raw ? [raw dataUsingEncoding:NSUTF8StringEncoding] : nil;
    [self dispatchMethod:@"POST" path:path body:data completion:completion];
}

- (void)fetchRawData:(NSString *)path completion:(void (^)(NSData *data))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        NSInteger status = 0;
        NSData *data = [self sendSyncMethod:@"GET" path:path body:nil outStatus:&status outError:nil];
        if (status != 200) data = nil;
        if (completion) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(data);
            });
        }
    });
}

@end
