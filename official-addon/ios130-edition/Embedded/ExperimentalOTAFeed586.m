#if defined(CHEATER_OTA586)
#import "DashboardTransport586.h"
#endif
#import "ExperimentalOTAFeed586.h"

#import "ExperimentalOTAFlash586.h"
#import "ExperimentalOTA586.h"
#import <TargetConditionals.h>
#import <CommonCrypto/CommonDigest.h>
#if TARGET_OS_IPHONE
#import <UIKit/UIKit.h>
#endif
#include <arpa/inet.h>
#include <sys/socket.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <poll.h>
#include <math.h>

#ifndef CHEATER_OTA586_FEED
#define CHEATER_OTA586_FEED 0
#endif
#if TARGET_OS_IPHONE && CHEATER_OTA586 && CHEATER_OTA586_FLASH && CHEATER_OTA586_FEED
// Detect accidental use of a standard build in the experimental packager.
__attribute__((used,visibility("default"))) const unsigned char TIOOTA586ExperimentalBuild = 1;
#endif
static NSError *Feed586Error(NSString *message){return [NSError errorWithDomain:@"TIOOTA586.Feed" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];}
static NSArray<NSString *> *QueryPaths(void){return @[@"/g/xxxxxxxA78p2M",@"/g/xxxxxxxxxxCCXhB"];}
static NSString *QueryKind(NSString *target){
    NSURLComponents *u=[NSURLComponents componentsWithString:[@"http://127.0.0.1" stringByAppendingString:[target stringByReplacingOccurrencesOfString:@"+" withString:@"%20"]]];
    NSMutableDictionary *params=[NSMutableDictionary new];
    for(NSURLQueryItem *item in u.queryItems){if(params[item.name])return @"invalid";params[item.name]=item.value?:@"";}
    if([params[@"packageType"] isEqual:@"firmware"]&&[params[@"packageName"] isEqual:@"strix OS"]&&[params[@"glassesType"] isEqual:@"S3"]&&[params[@"deviceType"] isEqual:@"iOS"]&&[@[@"01.00.08.0013"] containsObject:params[@"versionCode"]])return @"firmware";
    if([params[@"packageType"] isEqual:@"app"])return @"app";
    return @"unknown";
}
static BOOL SendAll(int fd,NSData *data){const uint8_t *p=data.bytes;NSUInteger n=data.length;while(n){ssize_t k=send(fd,p,MIN(n,65536),0);if(k<0&&errno==EINTR)continue;if(k<=0)return NO;p+=k;n-=(NSUInteger)k;}return YES;}
static BOOL ReplyHeaders(int fd, NSInteger status, NSData *body, NSString *mime, NSDictionary *extra) {
    NSMutableString *h=[NSMutableString stringWithFormat:@"HTTP/1.1 %ld %@\r\nContent-Length: %lu\r\nContent-Type: %@\r\nCache-Control: no-store\r\nConnection: close\r\nX-Content-Type-Options: nosniff\r\n",(long)status,status==200?@"OK":status==206?@"Partial Content":@"Rejected",(unsigned long)body.length,mime];
    for(NSString *key in extra)[h appendFormat:@"%@: %@\r\n",key,extra[key]];
    [h appendString:@"\r\n"];
    return SendAll(fd,[h dataUsingEncoding:NSUTF8StringEncoding]);
}
static NSString *ArchiveMD5(NSData *data) {
    unsigned char bytes[CC_MD5_DIGEST_LENGTH];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CC_MD5(data.bytes,(CC_LONG)data.length,bytes);
#pragma clang diagnostic pop
    NSMutableString *digest=[NSMutableString new];for(NSUInteger i=0;i<sizeof(bytes);i++)[digest appendFormat:@"%02x",bytes[i]];
    return digest;
}
@implementation TIOOTA586Feed {
    dispatch_queue_t _queue;
    dispatch_source_t _listener;
    int _listenerFD, _activeFD;
    NSUInteger _heads, _fullResponses, _partialResponses, _failedResponses, _sentBytes;
    NSUInteger _expiredResponses, _cancelledResponses;
    BOOL _reportQueued;
    uint16_t _port;
    NSData *_archive;
    NSString *_token, *_md5;
    NSString *_healthNonce;
    NSTimeInterval _deadline;
    NSUInteger _queries, _downloads, _rejected, _preparation;
    NSUInteger _firmwareQueries, _appQueries, _unknownQueries;
}
- (instancetype)init{if((self=[super init])){_queue=dispatch_queue_create("io.cheaterio.ota586.loopback",DISPATCH_QUEUE_SERIAL);_listenerFD=_activeFD=-1;_healthNonce=NSUUID.UUID.UUIDString;}return self;}
- (uint16_t)port{@synchronized(self){return _port;}}
- (BOOL)startOnPort:(uint16_t)port error:(NSError **)error{
    @synchronized(self){
        if(_listener){if(error)*error=Feed586Error(@"本机服务已启动，未替换监听器。");return NO;}
        int fd=socket(AF_INET,SOCK_STREAM,0);if(fd<0){if(error)*error=Feed586Error(@"创建本机监听器失败。");return NO;}
        // Rebind after a previous process has left accepted connections in
        // TIME_WAIT. This is NOT SO_REUSEPORT: an active listener is exclusive.
        int reuse=1;
        if(setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,&reuse,sizeof(reuse))){close(fd);if(error)*error=Feed586Error(@"设置本机端口重启选项失败。");return NO;}
        struct sockaddr_in addr={0};addr.sin_len=sizeof(addr);addr.sin_family=AF_INET;addr.sin_port=htons(port);addr.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
        // No SO_REUSEPORT: never share the endpoint with another process.
        if(bind(fd,(struct sockaddr *)&addr,sizeof(addr))||listen(fd,4)||fcntl(fd,F_SETFL,O_NONBLOCK)<0){int code=errno;close(fd);if(error)*error=[NSError errorWithDomain:@"TIOOTA586.Feed.Socket" code:code userInfo:@{NSLocalizedDescriptionKey:@"本机来源端口暂不可用；会重试，未改用其他地址或远程服务。"}];return NO;}
        socklen_t size=sizeof(addr);if(getsockname(fd,(struct sockaddr *)&addr,&size)){close(fd);return NO;}
        _port=ntohs(addr.sin_port);_listenerFD=fd;_listener=dispatch_source_create(DISPATCH_SOURCE_TYPE_READ,fd,0,_queue);
        __weak typeof(self) weakSelf=self;
        dispatch_source_set_event_handler(_listener,^{
            struct sockaddr_in peer={0};socklen_t count=sizeof(peer);int client=accept(fd,(struct sockaddr *)&peer,&count);
            if(client<0){int code=errno;if(code!=EAGAIN&&code!=EWOULDBLOCK&&code!=EINTR){[weakSelf stop];TIOOTA586RefreshFeedReport();}return;}
            @autoreleasepool{int one=1;setsockopt(client,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one));
                struct timeval timeout={2,0};setsockopt(client,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));setsockopt(client,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
                fcntl(client,F_SETFL,fcntl(client,F_GETFL)&~O_NONBLOCK);
                if(peer.sin_addr.s_addr==htonl(INADDR_LOOPBACK))[weakSelf handleClient:client];
                close(client);
            }
        });
        dispatch_source_set_cancel_handler(_listener,^{close(fd);});dispatch_resume(_listener);return YES;
    }
}
- (BOOL)armArchive:(NSURL *)url lifetime:(NSTimeInterval)seconds error:(NSError **)error{
#if !CHEATER_OTA586_FEED
    (void)url;(void)seconds;if(error)*error=Feed586Error(@"实验构建尚未启用本机更新源。");return NO;
#else
#if TARGET_OS_IPHONE
    if(!TIOOTA586Protected()){if(error)*error=Feed586Error(@"未确认发送保护，拒绝提供实验包。");return NO;}
#endif
    if(!isfinite(seconds)||seconds<=0||seconds>900){if(error)*error=Feed586Error(@"授权有效期必须在 0 至 900 秒之间。");return NO;}
    // Serve the exact bytes read and verified through the no-follow descriptor.
    NSData *data = TIOOTA586Read(url,error);
    return data && [self commitArchive:data digest:ArchiveMD5(data) lifetime:seconds error:error];
#endif
}
- (BOOL)commitArchive:(NSData *)data digest:(NSString *)digest lifetime:(NSTimeInterval)seconds error:(NSError **)error {
    @synchronized (self) {
        [self expireLocked];
        if (!_listener || _archive || !data || !digest) {
            if (error) *error = Feed586Error(@"服务未就绪或已有准备，请先撤销。");
            return NO;
        }
        _preparation++;
        _archive=data;_md5=digest;_token=[NSUUID.UUID.UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""];
        _deadline = NSProcessInfo.processInfo.systemUptime + seconds;
        _heads = _downloads = _fullResponses = _partialResponses = 0;
        _failedResponses = _sentBytes = _expiredResponses = _cancelledResponses = 0;
        NSUInteger batch = _preparation;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ceil(seconds * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            TIOOTA586Feed *feed = weakSelf;
            @synchronized (feed) {
                if (feed && feed->_preparation == batch) [feed expireLocked];
            }
        });
        return YES;
    }
}
- (void)endGrantLocked:(BOOL)expired {
    if (!_archive) return;
    if (_activeFD >= 0) {
        shutdown(_activeFD, SHUT_RDWR); // The serial listener owns close().
        if (expired) _expiredResponses++; else _cancelledResponses++;
        _activeFD = -1;
    }
    _archive = nil; _token = nil; _md5 = nil; _deadline = 0;
}
- (void)publishReport {
    @synchronized (self) { _reportQueued = NO; }
    TIOOTA586RefreshFeedReport();
}
- (void)queueReportLocked {
    // Coalesce expiry and request completion. Never take the process lock under self.
    if (_reportQueued) return;
    _reportQueued = YES;
    dispatch_async(_queue, ^{ [self publishReport]; });
}
- (void)expireLocked {
    if (_archive && NSProcessInfo.processInfo.systemUptime >= _deadline) {
        [self endGrantLocked:YES];
        [self queueReportLocked];
    }
}
- (void)disarm { @synchronized (self) { [self endGrantLocked:NO]; } }
- (BOOL)canSendLocked:(int)fd batch:(NSUInteger)batch {
    if (_preparation != batch || _activeFD != fd || !_archive) return NO;
    [self expireLocked];
    return _archive != nil;
}
- (void)sendArchive:(NSData *)data client:(int)fd preparation:(NSUInteger)batch partial:(BOOL)partial headers:(BOOL)ok {
    int flags = fcntl(fd, F_GETFL);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK)) ok = NO;
    NSUInteger offset = 0;
    NSTimeInterval last = NSProcessInfo.processInfo.systemUptime;
    while (ok) {
        @synchronized (self) {
            if (![self canSendLocked:fd batch:batch]) return;
            // Nonblocking send is serialized with disarm. Never wait for the peer under the lock.
            ssize_t n = send(fd, (const uint8_t *)data.bytes + offset, MIN(data.length-offset,65536), 0);
            if (n > 0) {
                offset += n; _sentBytes += n;
                if (offset == data.length) {
                    if (partial) _partialResponses++; else _fullResponses++;
                    _activeFD = -1;
                    return;
                }
                last = NSProcessInfo.processInfo.systemUptime;
                continue;
            }
            if (n == 0 || (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR)) break;
        }
        if (NSProcessInfo.processInfo.systemUptime - last >= 2) break;
        struct pollfd p = {fd, POLLOUT, 0};
        if (poll(&p, 1, 40) < 0 && errno != EINTR) break;
    }
    @synchronized (self) {
        if ([self canSendLocked:fd batch:batch]) { _failedResponses++; _activeFD = -1; }
    }
}
- (void)stop{@synchronized(self){[self disarm];if(_listener){dispatch_source_cancel(_listener);_listener=nil;}_listenerFD=-1;_port=0;}}
- (void)dealloc{if(_listener)dispatch_source_cancel(_listener);}
- (BOOL)checkHealth{
    uint16_t port=self.port;if(!port)return NO;
    int fd=socket(AF_INET,SOCK_STREAM,0);if(fd<0)return NO;
    struct timeval timeout={2,0};setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
    int one=1;setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof(one));
    struct sockaddr_in a={0};a.sin_len=sizeof(a);a.sin_family=AF_INET;a.sin_port=htons(port);a.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
    if(connect(fd,(struct sockaddr *)&a,sizeof(a))){close(fd);return NO;}
    NSData *request=[[NSString stringWithFormat:@"GET /__tio_health HTTP/1.1\r\nHost: 127.0.0.1:%u\r\n\r\n",port] dataUsingEncoding:NSASCIIStringEncoding];
    if(!SendAll(fd,request)){close(fd);return NO;}
    NSMutableData *data=[NSMutableData new];uint8_t bytes[512];ssize_t n=0;NSTimeInterval until=NSProcessInfo.processInfo.systemUptime+3;
    while(data.length<2048&&NSProcessInfo.processInfo.systemUptime<until&&(n=recv(fd,bytes,MIN(sizeof(bytes),2048-data.length),0))>0)[data appendBytes:bytes length:(NSUInteger)n];
    close(fd);if(n!=0)return NO;
    NSData *sep=[@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];NSRange at=[data rangeOfData:sep options:0 range:NSMakeRange(0,data.length)];if(at.location==NSNotFound)return NO;
    NSString *header=[[NSString alloc]initWithData:[data subdataWithRange:NSMakeRange(0,at.location)] encoding:NSASCIIStringEncoding];
    NSDictionary *body=[NSJSONSerialization JSONObjectWithData:[data subdataWithRange:NSMakeRange(NSMaxRange(at),data.length-NSMaxRange(at))] options:0 error:nil];
    return [header hasPrefix:@"HTTP/1.1 200 "]&&[body isKindOfClass:NSDictionary.class]&&[body[@"instance"] isEqual:_healthNonce]&&[body[@"alive"] isEqual:@YES];
}
- (NSDictionary *)status{@synchronized(self){[self expireLocked];
    // iOS 27 returned a false SO_ACCEPTCONN result on a working listener.
    // Never use that platform-dependent flag to restart/disarm a live source.
    // Lifecycle ownership is local; real availability is the HTTP health probe.
    BOOL live=_listener!=nil&&_listenerFD>=0;
    return @{@"running":@(live),@"port":@(_port),@"preparation":@(_preparation),@"armed":@((BOOL)(_archive!=nil)),@"remainingSeconds":@(_archive?MAX(0,ceil(_deadline-NSProcessInfo.processInfo.systemUptime)):0),@"queryCount":@(_queries),@"firmwareQueries":@(_firmwareQueries),@"appQueries":@(_appQueries),@"unknownQueries":@(_unknownQueries),@"downloadRequests":@(_downloads), @"headRequests":@(_heads),
             @"completeResponses":@(_fullResponses), @"rangeResponses":@(_partialResponses),
             @"failedResponses":@(_failedResponses), @"sentBodyBytes":@(_sentBytes),
             @"cancelledResponses":@(_cancelledResponses), @"expiredResponses":@(_expiredResponses),
             @"sending":@((BOOL)(_activeFD >= 0)),@"rejectedCount":@(_rejected),@"armingCompiledIn":@(CHEATER_OTA586_FEED),@"runtimeValidated":@NO};}}
- (void)handleClient:(int)fd{
    // Headers and query may contain account/device identifiers. Never log or persist them.
    NSMutableData *request=[NSMutableData new];NSData *end=[@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];NSTimeInterval until=NSProcessInfo.processInfo.systemUptime+2;
    while(request.length<16384&&NSProcessInfo.processInfo.systemUptime<until){uint8_t bytes[2048];ssize_t n=recv(fd,bytes,MIN(sizeof(bytes),16384-request.length),0);if(n<=0)break;[request appendBytes:bytes length:(NSUInteger)n];if([request rangeOfData:end options:0 range:NSMakeRange(0,request.length)].location!=NSNotFound)break;}
    NSString *text=[[NSString alloc]initWithData:request encoding:NSUTF8StringEncoding];NSRange terminator=[text rangeOfString:@"\r\n\r\n"];
    NSArray *lines=text&&terminator.location!=NSNotFound?[[text substringToIndex:terminator.location] componentsSeparatedByString:@"\r\n"]:@[];
    NSArray *first=lines.count?[lines[0] componentsSeparatedByString:@" "]:@[];
    NSMutableDictionary *headers=[NSMutableDictionary new];BOOL valid=first.count==3&&[first[2] isEqual:@"HTTP/1.1"];
    for(NSUInteger i=1;i<lines.count;i++){NSString *line=lines[i];NSRange colon=[line rangeOfString:@":"];if(colon.location==NSNotFound||colon.location==0){valid=NO;break;}NSString *name=[[line substringToIndex:colon.location] lowercaseString];if(headers[name])valid=NO;headers[name]=[[line substringFromIndex:colon.location+1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];}
    NSString *method=first.count?first[0]:@"",*target=first.count>1?first[1]:@"";
    BOOL head=[method isEqual:@"HEAD"]; NSUInteger batch = 0;
    NSDictionary *response=nil;NSData *body=nil;NSString *mime=@"application/json";NSInteger code=200;NSDictionary *extra=@{};
    @synchronized(self){[self expireLocked];
        if(!valid||![headers[@"host"] isEqual:[NSString stringWithFormat:@"127.0.0.1:%u",_port]]||headers[@"transfer-encoding"]||(headers[@"content-length"]&&![headers[@"content-length"] isEqual:@"0"]))code=400;
        else if(![method isEqual:@"GET"]&&!head)code=405;
        else if([target isEqual:@"/__tio_health"])response=@{@"alive":@YES,@"instance":_healthNonce};
        else if([QueryPaths() containsObject:[[target componentsSeparatedByString:@"?"] firstObject]]){
            _queries++;id data=NSNull.null;
            NSString *kind=QueryKind(target);if([kind isEqual:@"firmware"])_firmwareQueries++;else if([kind isEqual:@"app"])_appQueries++;else _unknownQueries++;
            if(_archive&&[kind isEqual:@"firmware"])data=@{@"taskName":@"T10813-CROWN-R3 PRIVATE EXPERIMENT",@"appName":@"Strix OS",@"packageName":@"Strix OS",@"versionName":@"0100080013",@"versionCode":@100080013,@"upgradeType":@1,@"userScope":@0,@"updateDesc":@"PRIVATE EXPERIMENT: T10813 base with AP dashboard patch, other payloads unchanged. Runtime unverified.",@"appIcon":@"",@"apkSize":@(_archive.length),@"apkMd5":_md5,@"downloadUrl":[NSString stringWithFormat:@"http://127.0.0.1:%u/p/%@/T10813-CROWN-R3-layout1.zip",_port,_token]};
            response=@{@"error_code":@1000,@"error_msg":@"success",@"data":data};
        }else if(_archive&&[target isEqual:[NSString stringWithFormat:@"/p/%@/T10813-CROWN-R3-layout1.zip",_token]]){
            body=_archive;mime=@"application/zip";extra=@{@"Accept-Ranges":@"bytes"};
            NSString *range=headers[@"range"];
            if(range){
                NSRegularExpression *regex=[NSRegularExpression regularExpressionWithPattern:@"^bytes=([0-9]{1,10})-([0-9]{0,10})$" options:0 error:nil];NSTextCheckingResult *match=[regex firstMatchInString:range options:0 range:NSMakeRange(0,range.length)];
                if(!match)code=416;
                else{NSUInteger from=[[range substringWithRange:[match rangeAtIndex:1]] longLongValue];NSString *last=[range substringWithRange:[match rangeAtIndex:2]];NSUInteger to=last.length?(NSUInteger)last.longLongValue:body.length-1;
                    if(from>=body.length||to<from)code=416;
                    else{to=MIN(to,body.length-1);extra=@{@"Accept-Ranges":@"bytes",@"Content-Range":[NSString stringWithFormat:@"bytes %lu-%lu/%lu",(unsigned long)from,(unsigned long)to,(unsigned long)body.length]};body=[body subdataWithRange:NSMakeRange(from,to-from+1)];code=206;}
                }
                if(code==416)extra=@{@"Content-Range":[NSString stringWithFormat:@"bytes */%lu",(unsigned long)_archive.length]};
            }
            if (code < 300) {
                if (head) _heads++;
                else { batch = _preparation; _activeFD = fd; _downloads++; }
            }
        }else code=404;
        if(code>=400){_rejected++;body=[NSData data];}
    }
    if(response)body=[NSJSONSerialization dataWithJSONObject:response options:0 error:nil];
    BOOL sentHeaders = ReplyHeaders(fd, code, body ?: [NSData data], mime, extra);
    if (batch) [self sendArchive:body client:fd preparation:batch partial:code==206 headers:sentHeaders];
    else if (sentHeaders && !head) SendAll(fd,body);
    @synchronized (self) {
        if (!batch || batch == _preparation) [self queueReportLocked];
    }
}
@end

static TIOOTA586Feed *SharedFeed;
static NSString *BootstrapFailure;
static BOOL BootstrapEligible;
static NSUInteger StartAttempts;
static NSInteger StartErrorCode;
static NSString *LaunchID;
static BOOL HealthPending,HealthPassed;
static NSUInteger HealthRevision;
static NSInteger ReportError;
static NSTimeInterval LastReport;
static NSTimeInterval HealthCheckedAt;
static uint16_t FeedPort=18794;
static void ScheduleHealthCheck(void) {
    TIOOTA586Feed *feed; NSUInteger revision;
    @synchronized (NSProcessInfo.processInfo) {
        if (HealthPending || !BootstrapEligible || ![SharedFeed.status[@"running"] boolValue]) return;
        HealthPending = YES; feed = SharedFeed; revision = ++HealthRevision;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{BOOL ok=[feed checkHealth];
        @synchronized (NSProcessInfo.processInfo) {
            if (SharedFeed == feed && revision == HealthRevision) {
                HealthPassed = ok; HealthCheckedAt = NSDate.date.timeIntervalSince1970; HealthPending = NO;
            }
        }

        TIOOTA586RefreshFeedReport();
    });
}
// Only the local listener is recovered. Never restore a download grant or a
// flash grant; neither is stored in preferences or inferred from old reports.
static BOOL EnsureFeedListening(void){
    @synchronized(TIOOTA586TransactionLock()) {
        NSUInteger stage=TIOOTA586CurrentStage();
        @synchronized(NSProcessInfo.processInfo){
            if(!BootstrapEligible)return NO;
            if([SharedFeed.status[@"running"] boolValue])return YES;
            if(stage!=0){BootstrapFailure=@"已有授权或升级会话，未重建来源";return NO;}
            if(SharedFeed)[SharedFeed stop];else SharedFeed=[TIOOTA586Feed new];
            HealthPassed=NO;HealthCheckedAt=0;StartAttempts++;NSError *error=nil;BOOL ok=[SharedFeed startOnPort:FeedPort error:&error];
            BootstrapFailure=ok?nil:error.localizedDescription;StartErrorCode=ok?0:error.code;return ok;
        }
    }
}
NSDictionary *TIOOTA586FeedStatus(void){
    @synchronized(NSProcessInfo.processInfo){NSMutableDictionary *s=[(SharedFeed.status?:@{@"running":@NO,@"armed":@NO,@"armingCompiledIn":@NO}) mutableCopy];
        s[@"reportError"]=@(ReportError);s[@"lastReportAt"]=@(LastReport);
        s[@"bootstrapEligible"]=@(BootstrapEligible);s[@"startAttempts"]=@(StartAttempts);s[@"startErrorCode"]=@(StartErrorCode);
        s[@"reason"]=BootstrapFailure?:@"";s[@"launchID"]=LaunchID?:@"";s[@"processIdentifier"]=@(NSProcessInfo.processInfo.processIdentifier);s[@"healthPassed"]=@(HealthPassed);s[@"healthCheckedAt"]=@(HealthCheckedAt);return s;}
}
static NSUInteger PreparationEpoch;
static BOOL Inactive;
static BOOL Preparing;
BOOL TIOOTA586FeedPreparing(void) {
    @synchronized (TIOOTA586TransactionLock()) { return Preparing; }
}

NSUInteger TIOOTA586PreparationEpoch(void) {
    @synchronized (TIOOTA586TransactionLock()) { return PreparationEpoch; }
}

BOOL TIOOTA586PrepareIfCurrent(NSUInteger epoch, NSError **error) {
    TIOOTA586Feed *feed;
    @synchronized (TIOOTA586TransactionLock()) {
#if defined(CHEATER_OTA586)
        if (TIODashboard586Dispatching()) {
            if (error) *error = Feed586Error(@"看板正在提交查询，请稍后重试。");
            return NO;
        }
#endif
        if (epoch != PreparationEpoch || Inactive || Preparing || TIOOTA586CurrentStage() != 0) {
            if (error) *error = Feed586Error(@"准备已取消或已有授权，请返回前台后重新检查。");
            return NO;
        }
        if ([SharedFeed.status[@"armed"] boolValue]) {
            if (error) *error = Feed586Error(@"已准备只下载，请先撤销再重新准备。");
            return NO;
        }
        epoch = ++PreparationEpoch;
        TIOOTA586RefreshFeedReport();
        if (!TIOOTA586Protected() || !EnsureFeedListening()) {
            if (error) *error = Feed586Error(@"发送保护或本机更新源未就绪。");
            return NO;
        }
        @synchronized (NSProcessInfo.processInfo) {
            Preparing = YES; feed = SharedFeed; HealthRevision++; HealthPending = NO; HealthPassed = NO;
        }
    }
    // Do not block UI cancellation, status polling or device events on a socket.
    BOOL healthy = [feed checkHealth];
    NSURL *archive = TIOOTA586StoredArchiveURL(TIOOTA586ActiveStoreDirectory());
    NSData *data = healthy ? TIOOTA586Read(archive, error) : nil;
    NSString *digest = data ? ArchiveMD5(data) : nil;
    @synchronized (TIOOTA586TransactionLock()) {
        if (epoch == PreparationEpoch) Preparing = NO;
        if (epoch != PreparationEpoch || Inactive || feed != SharedFeed ||
            TIOOTA586CurrentStage() != 0 || !TIOOTA586Protected()) {
            if (error) *error = Feed586Error(@"准备已撤销或设备状态发生变化。");
            return NO;
        }
        @synchronized (NSProcessInfo.processInfo) {
            HealthPassed = healthy; HealthCheckedAt = NSDate.date.timeIntervalSince1970;
        }
        TIOOTA586RefreshFeedReport();
        if (!healthy) {
            if (error) *error = Feed586Error(@"本机更新源健康检查失败，未开放下载。");
            return NO;
        }
        return data && [feed commitArchive:data digest:digest lifetime:900 error:error];
    }
}

BOOL TIOOTA586BeginFeedPreparation(NSError **error) {
    return TIOOTA586PrepareIfCurrent(TIOOTA586PreparationEpoch(), error);
}

void TIOOTA586FeedDisarm(void) {
    @synchronized (TIOOTA586TransactionLock()) {
        if (TIOOTA586CurrentStage() != 0) return;
        PreparationEpoch++; Preparing = NO;
        [SharedFeed disarm];
    }
    TIOOTA586RefreshFeedReport();
}
static NSDictionary *NumericFields(NSDictionary *source, NSArray *keys) {
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    for (NSString *key in keys) if ([source[key] isKindOfClass:NSNumber.class]) fields[key] = source[key];
    return fields;
}

NSDictionary *TIOOTA586BuildFeedReport(NSURL *storeDirectory, NSURL *payloadsDirectory) {
    NSURL *zip = TIOOTA586StoredArchiveURL(storeDirectory);
    NSDictionary *archive = zip ? TIOOTA586ArchiveReport(zip,NULL) : nil;
    NSDictionary *payloads = payloadsDirectory ? TIOOTA586PayloadsDirectoryReport(payloadsDirectory,NULL) : nil;
    NSDictionary *state = TIOOTA586Status();
    NSDictionary *gate = NumericFields(state, @[@"stage",@"authorized",@"started",@"versionMatched",@"manifestMatched",
        @"validatedSlices",@"validatedSliceBytes",@"payloadBytes",@"automaticUpdateDisabled",@"autoPreflightReady",@"preflightNeedsReconnect",
        @"transferIdleConfirmed",@"r3CapabilityConfirmed",@"candidateVerificationPending",
        @"canReadBack",@"freshBoot",@"pendingHost",@"unresolvedTransfer",@"runtimeValidated"]);
    NSMutableDictionary *guard = [NumericFields(state[@"guard"], @[@"flashBuild",@"hostVerified",@"transportHookReady",@"blockedCalls",@"versionReadCalls",@"taggedHostReplies",
        @"blockedVersionSequence",@"blockedVersionMode",@"blockedVersionContent",@"blockedOther",@"blockedCapacityRequests"]) mutableCopy];
    // Only aggregate categories generated by CountRejectedFrame, never a message or device ID.
    guard[@"blockedVersionSequenceBuckets"] = state[@"guard"][@"blockedVersionSequenceBuckets"] ?: @{};
#if defined(CHEATER_OTA586)
    NSString *device = nil;
    guard[@"dashboardRoute"] = @(TIODashboard586ProbeRoute(NO, &device) != nil);
    NSUUID *inbound = TIODashboard586ProbeRoute(YES, &device);
    guard[@"dashboardInbound"] = @(inbound != nil);
    guard[@"dashboardObservedConfig"] = TIODashboard586Shape(inbound);
#endif
    NSDictionary *feed = NumericFields(state[@"feed"], @[@"running",@"armed",@"bootstrapEligible",@"healthPassed",@"healthCheckedAt",
        @"remainingSeconds",@"preparation",@"queryCount",@"firmwareQueries",@"appQueries",@"unknownQueries",@"downloadRequests",@"headRequests",
        @"completeResponses",@"rangeResponses",@"failedResponses",@"sentBodyBytes",@"cancelledResponses",@"expiredResponses",
        @"sending",@"startErrorCode",@"startAttempts",@"rejectedCount"]);
    return @{@"build":@"APP586-OTA-PHONE-14", @"timestamp":@(NSDate.date.timeIntervalSince1970),
             @"processIdentifier":@(NSProcessInfo.processInfo.processIdentifier), @"launchID":state[@"feed"][@"launchID"] ?: @"",
             @"feed":feed, @"guard":guard, @"flashGate":gate, @"flashAuthorized":@([gate[@"authorized"] boolValue]),
             @"archive":archive ?: @{@"integrityPassed":@NO}, @"payloadsDirectory":payloads ?: @{@"integrityPassed":@NO},
             @"transferSessionBound":@NO, @"runtimeValidated":@NO};
}

#if TARGET_OS_IPHONE || defined(CHEATER_OTA586_TEST_HOOKS)
static NSInteger WriteStatus(NSURL *dir, NSDictionary *report) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *error = nil;
    if (!dir.isFileURL || ![fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&error] ||
        ![dir setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:&error]) return error.code ?: -1;
    if (![NSJSONSerialization isValidJSONObject:report]) return -2;
    NSData *data = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:&error];
    NSURL *file = [dir URLByAppendingPathComponent:@"preparation-status.json"];
    NSDataWritingOptions options = NSDataWritingAtomic;
#if TARGET_OS_IPHONE
    options |= NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication;
#endif
    if (!data || ![data writeToURL:file options:options error:&error] ||
        ![fm setAttributes:@{NSFilePosixPermissions:@0600} ofItemAtPath:file.path error:&error]) return error.code ?: -3;
    return 0;
}
#endif

#if defined(CHEATER_OTA586_TEST_HOOKS) && !TARGET_OS_IPHONE
static dispatch_block_t BeforeWrite;
void TIOOTA586TestBeforeReportWrite(dispatch_block_t hook) {
    @synchronized (NSProcessInfo.processInfo) { BeforeWrite = [hook copy]; }
}
#endif

void TIOOTA586RefreshFeedReport(void) {
#if TARGET_OS_IPHONE || defined(CHEATER_OTA586_TEST_HOOKS)
    static BOOL pending, dirty;
    @synchronized (NSProcessInfo.processInfo) {
        if (!BootstrapEligible && !BootstrapFailure) return;
        if (pending) { dirty = YES; return; }
        pending = YES;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{ @autoreleasepool {
        @synchronized (NSProcessInfo.processInfo) { dirty = NO; }
        NSURL *dir = TIOOTA586ActiveStoreDirectory();
        NSDictionary *report = TIOOTA586BuildFeedReport(dir,TIOOTA586PayloadsDirectory());
#if defined(CHEATER_OTA586_TEST_HOOKS)
        dispatch_block_t hook;
        @synchronized (NSProcessInfo.processInfo) { hook = BeforeWrite; BeforeWrite = nil; }
        if (hook) hook();
#endif
        NSInteger code = WriteStatus(dir,report);
        BOOL again;
        @synchronized (NSProcessInfo.processInfo) {
            ReportError = code;
            if (!code) LastReport = NSDate.date.timeIntervalSince1970;
            pending = NO; again = dirty;
        }
        if (again) TIOOTA586RefreshFeedReport();
    }});
#endif
}
static void BootstrapFeed(void){
    LaunchID=NSUUID.UUID.UUIDString;
    if(!TIOOTA586Build())return;
    if(!TIOOTA586RuntimeHostVerified()) {
        @synchronized(NSProcessInfo.processInfo){BootstrapFailure=@"1.1.1 实验来源宿主版本、镜像或路由标记不匹配";}
        TIOOTA586RefreshFeedReport();return;
    }
    @synchronized(NSProcessInfo.processInfo){BootstrapEligible=YES;BootstrapFailure=nil;}
    EnsureFeedListening();ScheduleHealthCheck();TIOOTA586RefreshFeedReport();
}
void TIOOTA586FeedBootstrapIfMarked(void){
    static dispatch_once_t once;
    dispatch_once(&once,^{
        BootstrapFeed();
        if(!BootstrapEligible)return;
#if TARGET_OS_IPHONE
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){
            @synchronized (TIOOTA586TransactionLock()) { Inactive = NO; }
            EnsureFeedListening(); ScheduleHealthCheck(); TIOOTA586RefreshFeedReport();
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n){
            @synchronized (TIOOTA586TransactionLock()) {
                Inactive = YES;
                // A prepared, stage-0 download may briefly background while the
                // user toggles the paired glasses link in Settings or Control
                // Center. Keep only that local, expiring download grant so the
                // BLE disconnect/clientReady pair can be observed. Never retain
                // an authorization, transfer, or in-flight flash session.
                BOOL keepPrepared = TIOOTA586CurrentStage() == 0 &&
                    !TIOOTA586FeedPreparing() &&
                    [SharedFeed.status[@"armed"] boolValue];
                if (!keepPrepared) TIOOTA586Cancel();
            }
        }];
#endif
        // Bounded startup retries cover an old, pre-fix process's TIME_WAIT too.
        // All checks and retries keep both grants closed.
        for(NSNumber *delay in @[@2,@5,@10,@20,@40,@65,@95,@130])dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
#if TARGET_OS_IPHONE
            if(UIApplication.sharedApplication.applicationState!=UIApplicationStateActive)return;
#endif
            if(![SharedFeed.status[@"running"] boolValue]){EnsureFeedListening();ScheduleHealthCheck();TIOOTA586RefreshFeedReport();}
        });
        // Never arm on startup; a separate user action is required.
    });
}
#if defined(CHEATER_OTA586_TEST_HOOKS) && !TARGET_OS_IPHONE
void TIOOTA586TestResetFeed(uint16_t port){
    @synchronized(TIOOTA586TransactionLock()) {
        @synchronized(NSProcessInfo.processInfo){
            PreparationEpoch++; HealthRevision++; Inactive = Preparing = NO; ReportError = 0; LastReport = 0;
            [SharedFeed stop];SharedFeed=nil;BootstrapEligible=NO;BootstrapFailure=nil;
            StartAttempts=0;StartErrorCode=0;LaunchID=nil;HealthPending=NO;HealthPassed=NO;HealthCheckedAt=0;FeedPort=port;
        }
    }
}
void TIOOTA586TestBootstrapFeedNow(void){BootstrapFeed();}
#endif
