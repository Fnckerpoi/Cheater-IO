#import <Foundation/Foundation.h>
#import "ExperimentalOTAFeed586.h"
#import "ExperimentalOTA586.h"
#import <arpa/inet.h>
#import <sys/socket.h>
#import <unistd.h>
#import <CommonCrypto/CommonDigest.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

// Offline macOS tests for the 586 loopback OTA feed. CRLF is built from
// bytes at runtime so this file never needs escape sequences.
static int Failures = 0;
#define CHECK(cond,msg) do{if(!(cond)){Failures++;Say([NSString stringWithFormat:@"FAIL: %@ (line %d)",@(msg),__LINE__]);}}while(0)
static void Say(NSString *s){puts(s.UTF8String);}
static NSString *CRLF(void){unichar b[2]={0x0D,0x0A};return [NSString stringWithCharacters:b length:2];}

static NSString *DigestHex(NSData *d,BOOL md5){
    unsigned char o[CC_SHA256_DIGEST_LENGTH];NSUInteger len=md5?CC_MD5_DIGEST_LENGTH:CC_SHA256_DIGEST_LENGTH;
    if(md5)CC_MD5(d.bytes,(CC_LONG)d.length,o);else CC_SHA256(d.bytes,(CC_LONG)d.length,o);
    NSMutableString *s=[NSMutableString new];for(NSUInteger i=0;i<len;i++)[s appendFormat:@"%02x",o[i]];return s;
}

// Raw HTTP/1.1 exchange against 127.0.0.1:port; reads until EOF (the feed
// always closes after one reply). Returns the body, fills code and headers.
static NSData *Exchange(uint16_t port,NSString *req,NSInteger *code,NSString **headersOut){
    int fd=socket(AF_INET,SOCK_STREAM,0);if(fd<0)return nil;
    struct timeval tv={5,0};setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&tv,sizeof(tv));
    struct sockaddr_in a={0};a.sin_len=sizeof(a);a.sin_family=AF_INET;a.sin_port=htons(port);a.sin_addr.s_addr=htonl(INADDR_LOOPBACK);
    if(connect(fd,(struct sockaddr *)&a,sizeof(a))){close(fd);return nil;}
    NSData *d=[req dataUsingEncoding:NSUTF8StringEncoding];const char *p=d.bytes;size_t n=d.length;
    while(n){ssize_t k=send(fd,p,MIN(n,65536),0);if(k<=0){close(fd);return nil;}p+=k;n-=(size_t)k;}
    NSMutableData *buf=[NSMutableData new];uint8_t tmp[16384];ssize_t r;
    while((r=recv(fd,tmp,sizeof(tmp),0))>0)[buf appendBytes:tmp length:(NSUInteger)r];
    close(fd);
    NSData *sep=[[CRLF() stringByAppendingString:CRLF()] dataUsingEncoding:NSUTF8StringEncoding];
    NSRange at=[buf rangeOfData:sep options:0 range:NSMakeRange(0,buf.length)];
    if(at.location==NSNotFound)return nil;
    NSString *head=[[NSString alloc]initWithData:[buf subdataWithRange:NSMakeRange(0,at.location)] encoding:NSUTF8StringEncoding];
    if(headersOut)*headersOut=head;
    NSArray *lines=[head componentsSeparatedByString:CRLF()];
    NSString *first=lines.firstObject;
    if(code)*code=[first hasPrefix:@"HTTP/1.1 "]?[[first substringFromIndex:9] integerValue]:0;
    NSData *body=[buf subdataWithRange:NSMakeRange(NSMaxRange(at),buf.length-NSMaxRange(at))];
    for(NSString *line in lines){
        NSString *low=line.lowercaseString;
        if([low hasPrefix:@"content-length:"]){
            NSUInteger cl=(NSUInteger)[[line substringFromIndex:15] integerValue];
            if(body.length>cl)body=[body subdataWithRange:NSMakeRange(0,cl)];
            break;
        }
    }
    return body;
}

static NSString *Request(NSString *firstLine,uint16_t port,NSString *extraHeaders){
    NSMutableString *m=[NSMutableString stringWithFormat:@"%@%@Host: 127.0.0.1:%u%@",firstLine,CRLF(),port,CRLF()];
    if(extraHeaders.length){[m appendFormat:@"%@%@",extraHeaders,CRLF()];}
    [m appendString:CRLF()];return m;
}

static NSString *FirmwareQuery(uint16_t port,NSString *path,NSString *version){
    NSString *q=[NSString stringWithFormat:@"GET %@?packageType=firmware&packageName=strix%%20OS&glassesType=S3&deviceType=iOS&versionCode=%@ HTTP/1.1",path,version];
    return Request(q,port,nil);
}

static NSString *RangeRequest(NSString *path,uint16_t port,NSString *range){
    NSString *first=[NSString stringWithFormat:@"GET %@ HTTP/1.1",path];
    NSString *extra=range?[NSString stringWithFormat:@"Range: bytes=%@",range]:nil;
    return Request(first,port,extra);
}

static void TestArchiveImport(NSURL *source,NSData *original){
    NSFileManager *fm=NSFileManager.defaultManager;
    NSURL *directory=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
        [@"feed586-import-" stringByAppendingString:NSUUID.UUID.UUIDString]] isDirectory:YES];
    NSError *error=nil;
    CHECK([fm createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:&error],"create isolated import directory");
    NSURL *stored=TIOOTA586StoredArchiveURL(directory);
    CHECK(TIOOTA586Import(source,directory,&error),"verified candidate imports");
    CHECK([stored.lastPathComponent isEqual:[TIOOTA586ArchiveSHA() stringByAppendingString:@".zip"]],"stored name is pinned digest");
    CHECK([TIOOTA586Read(stored,nil) isEqualToData:original],"stored candidate matches original");
    CHECK([NSJSONSerialization isValidJSONObject:TIOOTA586ArchiveReport(stored,nil)],"archive report is JSON serializable");
    CHECK(TIOOTA586Import(source,directory,nil),"reimport is idempotent");
    NSDictionary *attributes=[fm attributesOfItemAtPath:stored.path error:nil];
    CHECK(([attributes[NSFilePosixPermissions] unsignedShortValue]&0777)==0600,"stored candidate has private permissions");
    NSURL *link=[directory URLByAppendingPathComponent:@"source-link.zip"];
    CHECK(symlink(source.path.fileSystemRepresentation,link.path.fileSystemRepresentation)==0,"create source symlink");
    CHECK(!TIOOTA586Read(link,nil),"source symlink is rejected");
    NSMutableData *tampered=[original mutableCopy];uint8_t altered=((const uint8_t *)original.bytes)[0]^1;
    [tampered replaceBytesInRange:NSMakeRange(0,1) withBytes:&altered];
    CHECK([tampered writeToURL:stored atomically:YES],"create corrupt stored candidate");
    CHECK(!TIOOTA586Import(source,directory,nil),"corrupt existing candidate is not overwritten");
    CHECK([[NSData dataWithContentsOfURL:stored] isEqualToData:tampered],"refused import leaves existing data intact");
    CHECK([fm removeItemAtURL:stored error:nil],"remove isolated corrupt fixture");
    CHECK(symlink(source.path.fileSystemRepresentation,stored.path.fileSystemRepresentation)==0,"create target symlink");
    CHECK(!TIOOTA586Import(source,directory,nil),"target symlink is rejected");
    CHECK([fm removeItemAtURL:directory error:nil],"remove isolated import fixtures");
}

static void CheckEmpty(NSDictionary *s) {
    for (NSString *key in @[@"downloadRequests", @"headRequests", @"completeResponses", @"rangeResponses",
                             @"failedResponses", @"sentBodyBytes", @"cancelledResponses", @"expiredResponses", @"sending"])
        CHECK([s[key] isEqual:@0], "empty batch has no download activity");
}

@interface TIOOTA586Feed (ReportTest)
- (void)publishReport;
- (void)expireLocked;
@end
// Re-enter at the next expiry check, where a split final send used to lose completion.
@interface CompletionProbe : TIOOTA586Feed
@property(atomic) BOOL split;
@end
@implementation CompletionProbe {
    BOOL _checking;
}
- (void)expireLocked {
    [super expireLocked];
    if (_checking) return;
    _checking = YES;
    NSDictionary *s = self.status;
    _checking = NO;
    if (![s[@"sending"] boolValue]) return;
    NSUInteger n = [s[@"downloadRequests"] unsignedIntegerValue];
    NSUInteger bytes = [s[@"sentBodyBytes"] unsignedIntegerValue];
    if ((n == 1 && bytes == TIOOTA586ArchiveBytes()) ||
        (n == 3 && bytes == TIOOTA586ArchiveBytes()+1025)) self.split = YES;
}
@end

@interface ReportProbe : TIOOTA586Feed
@property(nonatomic,strong) dispatch_semaphore_t refreshed;
@end
@implementation ReportProbe
- (void)publishReport {
    [super publishReport];
    if ([self.status[@"armed"] isEqual:@NO]) dispatch_semaphore_signal(self.refreshed);
}
@end

static void TestIdleExpiry(NSURL *zip) {
    ReportProbe *feed = [ReportProbe new];
    feed.refreshed = dispatch_semaphore_create(0);
    CHECK([feed startOnPort:0 error:NULL], "start idle feed");
    CHECK([feed armArchive:zip lifetime:0.15 error:NULL], "prepare idle feed");
    CHECK(!dispatch_semaphore_wait(feed.refreshed, dispatch_time(DISPATCH_TIME_NOW, 3*NSEC_PER_SEC)),
          "idle expiry refreshes without polling");
    CheckEmpty(feed.status);
    CHECK([feed.status[@"armed"] isEqual:@NO], "idle expiry persists");
    CHECK(dispatch_semaphore_wait(feed.refreshed, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC/5)),
          "status re-entry does not repeat expiry refresh");
    [feed stop];
}

// Force backpressure before revoking the grant. Kernel-buffered bytes may
// still arrive, but the server must stop before sending the entire archive.
static void SlowClient(TIOOTA586Feed *feed, NSURL *zip, BOOL expire) {
    NSInteger code = 0;
    uint16_t port = feed.port;
    CHECK([feed armArchive:zip lifetime:expire ? 0.65 : 20 error:NULL], "arm for slow client");
    CheckEmpty(feed.status);
    NSData *task = Exchange(port,FirmwareQuery(port,@"/g/xxxxxxxA78p2M",@"01.00.08.0013"),&code,NULL);
    NSString *url = [NSJSONSerialization JSONObjectWithData:task options:0 error:NULL][@"data"][@"downloadUrl"];
    NSString *path = [NSURL URLWithString:url].path;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) { CHECK(NO, "open slow client"); return; }
    int capacity = 8192;
    struct timeval timeout = {3,0};
    setsockopt(fd,SOL_SOCKET,SO_RCVBUF,&capacity,sizeof capacity);
    setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof timeout);
    struct sockaddr_in addr = {0};
    addr.sin_len = sizeof addr; addr.sin_family = AF_INET; addr.sin_port = htons(port);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (connect(fd,(struct sockaddr *)&addr,sizeof addr)) { close(fd); CHECK(NO,"connect slow client"); return; }
    NSData *request = [RangeRequest(path,port,nil) dataUsingEncoding:NSASCIIStringEncoding];
    CHECK(send(fd,request.bytes,request.length,0) == request.length,"send slow request");
    uint8_t buf[8192];
    CHECK(recv(fd,buf,1,0)==1,"response started");
    NSDictionary *active = feed.status;
    if (![active[@"sending"] boolValue]) Say(active.description);
    CHECK([active[@"sending"] boolValue],"archive response is in flight");
    if (expire) [NSThread sleepForTimeInterval:0.9];
    else {
        [feed disarm];
        CHECK([feed.status[@"cancelledResponses"] isEqual:@1], "old batch records cancellation");
        CHECK([feed armArchive:zip lifetime:20 error:NULL],"new preparation after cancellation");
        CHECK([feed.status[@"preparation"] unsignedIntegerValue] == [active[@"preparation"] unsignedIntegerValue]+1,
              "new batch advances once");
        CheckEmpty(feed.status);
    }
    NSUInteger received = 1; ssize_t n;
    while ((n=recv(fd,buf,sizeof buf,0))>0) received += n;
    CHECK(n==0 || errno==ECONNRESET,"revoked response closed without a read timeout");
    close(fd);
    CHECK(received < TIOOTA586ArchiveBytes(),"in-flight archive was truncated");
    if (expire) {
        NSDictionary *s = feed.status;
        CHECK([s[@"expiredResponses"] isEqual:@1] && [s[@"cancelledResponses"] isEqual:@0] &&
              [s[@"failedResponses"] isEqual:@0] && [s[@"completeResponses"] isEqual:@0] &&
              [s[@"sending"] isEqual:@NO], "expiry is the only terminal result");
    }
    Exchange(port,RangeRequest(path,port,nil),&code,NULL);
    CHECK(code==404,"old download URL rejected");
    if (!expire) CheckEmpty(feed.status); // Serial listener has drained the old sender.
    [feed disarm];
}

int main(int argc,char **argv){
    @autoreleasepool{
        if(argc<2){Say(@"usage: feed586 <candidate.zip>");return 2;}
        NSString *zipPath=[NSString stringWithUTF8String:argv[1]];
        NSData *zip=[NSData dataWithContentsOfFile:zipPath];
        CHECK(zip.length==11382975,"candidate zip is the 11,382,975-byte layout1 archive");
        NSString *zipMD5=DigestHex(zip,YES),*zipSHA=DigestHex(zip,NO);
        TestArchiveImport([NSURL fileURLWithPath:zipPath],zip);
        uint16_t port=19791;
        CompletionProbe *feed = [CompletionProbe new];
        NSError *error=nil;

        // Lifecycle: start, duplicate start refused, status shape.
        CHECK([feed startOnPort:port error:&error],"feed listener starts");
        CHECK(feed.status[@"running"]&&[feed.status[@"running"] boolValue],"status reports running");
        CHECK([feed.status[@"port"] unsignedShortValue]==port,"status reports the bound port");
        CHECK(feed.status[@"armingCompiledIn"]&&[feed.status[@"armingCompiledIn"] boolValue],"feed arming compiled in");
        CHECK(![feed startOnPort:port error:nil],"duplicate start refused");

        // Health endpoint (the gate checkHealth validates the same shape).
        NSInteger code=0;NSString *headers=nil;
        NSData *body=Exchange(port,Request(@"GET /__tio_health HTTP/1.1",port,nil),&code,&headers);
        CHECK(code==200,"health answers 200");
        NSDictionary *health=[NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
        CHECK([health isKindOfClass:NSDictionary.class]&&[health[@"alive"] isEqual:@YES],"health body alive=YES");

        // Arm with the real candidate; tampered archive must be refused.
        CHECK([feed armArchive:[NSURL fileURLWithPath:zipPath] lifetime:900 error:&error],"arm with real candidate");
        CHECK(feed.status[@"armed"]&&[feed.status[@"armed"] boolValue],"status armed");
        CHECK([feed.status[@"remainingSeconds"] doubleValue]>800,"arm lifetime ~900s");
        NSMutableData *tm=[zip mutableCopy];uint8_t flip=0x5A;[tm replaceBytesInRange:NSMakeRange(tm.length/2,1) withBytes:&flip length:1];
        NSString *tPath=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"feed586-tampered-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        [tm writeToFile:tPath atomically:YES];
        CHECK(![feed armArchive:[NSURL fileURLWithPath:tPath] lifetime:900 error:nil],"tampered archive refused");
        [[NSFileManager defaultManager] removeItemAtPath:tPath error:nil];

        // Firmware query: exact task JSON the official host expects.
        body=Exchange(port,FirmwareQuery(port,@"/g/xxxxxxxA78p2M",@"01.00.08.0013"),&code,&headers);
        CHECK(code==200,"firmware query answers 200");
        NSDictionary *task=[NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
        CHECK([task[@"error_code"] isEqual:@1000],"task error_code 1000");
        NSDictionary *data=task[@"data"];
        CHECK([data isKindOfClass:NSDictionary.class],"task data present");
        CHECK([data[@"apkSize"] isEqual:@(zip.length)],"apkSize equals archive bytes");
        CHECK([data[@"apkMd5"] isEqual:zipMD5],"apkMd5 equals archive MD5");
        CHECK([data[@"versionName"] isEqual:@"0100080013"]&&[data[@"versionCode"] isEqual:@100080013],"version fields pinned");
        CHECK([data[@"upgradeType"] isEqual:@1]&&[data[@"userScope"] isEqual:@0],"upgrade type/scope pinned");
        NSString *du=data[@"downloadUrl"];
        CHECK(([du isKindOfClass:NSString.class]&&[du hasPrefix:[NSString stringWithFormat:@"http://127.0.0.1:%u/p/",port]]),"downloadUrl is loopback token path");
        CHECK([du hasSuffix:@"/T10813-CROWN-R3-layout1.zip"],"downloadUrl names the candidate");
        CHECK([data[@"taskName"] length]>0&&[data[@"updateDesc"] length]>0,"task name/desc present");

        // Second query path behaves identically; wrong version is unknown.
        body=Exchange(port,FirmwareQuery(port,@"/g/xxxxxxxxxxCCXhB",@"01.00.08.0013"),&code,nil);
        NSDictionary *task2=[NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
        CHECK(code==200&&[task2[@"data"] isKindOfClass:NSDictionary.class],"second query path serves the task");
        body=Exchange(port,FirmwareQuery(port,@"/g/xxxxxxxA78p2M",@"01.00.08.0014"),&code,nil);
        NSDictionary *task3=[NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
        CHECK(code==200&&task3[@"data"]==NSNull.null,"wrong versionCode yields no task");

        // Extract token; full download is byte-identical to the candidate.
        NSArray *parts=[NSURL URLWithString:du].path.pathComponents;
        CHECK(parts.count==4&&[parts[1] isEqual:@"p"],"downloadUrl path shape /p/<token>/<name>");
        NSString *token=parts[2],*path=[NSURL URLWithString:du].path;
        body=Exchange(port,Request([NSString stringWithFormat:@"GET %@ HTTP/1.1",path],port,nil),&code,&headers);
        CHECK(code==200,"full download answers 200");
        CHECK(body.length==zip.length,"full download length matches");
        CHECK([DigestHex(body,NO) isEqual:zipSHA],"full download is byte-identical (SHA256)");
        CHECK([headers containsString:@"Content-Type: application/zip"],"download content type");
        CHECK([headers containsString:@"Accept-Ranges: bytes"],"download advertises ranges");

        // Range requests: first chunk, last byte, out-of-range, malformed.
        body=Exchange(port,RangeRequest(path,port,@"0-1023"),&code,&headers);
        CHECK(code==206,"open range start answers 206");
        CHECK([headers containsString:@"Content-Range: bytes 0-1023/11382975"],"open range Content-Range");
        CHECK(body.length==1024&&memcmp(body.bytes,zip.bytes,1024)==0,"open range bytes match");
        body=Exchange(port,RangeRequest(path,port,@"11382974-"),&code,&headers);
        CHECK(code==206&&body.length==1&&((uint8_t*)body.bytes)[0]==((uint8_t*)zip.bytes)[zip.length-1],"suffix range returns last byte");
        body=Exchange(port,RangeRequest(path,port,@"11382975-"),&code,&headers);
        CHECK(code==416&&[headers containsString:@"Content-Range: bytes */11382975"],"out-of-range start answers 416");
        body=Exchange(port,RangeRequest(path,port,@"abc"),&code,&headers);
        CHECK(code==416,"malformed range answers 416");

        // HEAD, wrong token, wrong method, wrong Host.
        body=Exchange(port,Request([NSString stringWithFormat:@"HEAD %@ HTTP/1.1",path],port,nil),&code,&headers);
        CHECK((code==200&&body.length==0&&[headers containsString:[NSString stringWithFormat:@"Content-Length: %lu",(unsigned long)zip.length]]),"HEAD returns headers only");
        NSUInteger rejectedBefore=[feed.status[@"rejectedCount"] unsignedIntegerValue];
        body=Exchange(port,Request([NSString stringWithFormat:@"GET /p/%@00/T10813-CROWN-R3-layout1.zip HTTP/1.1",[token stringByAppendingString:@"00"]],port,nil),&code,nil);
        CHECK(code==404,"wrong token path answers 404");
        CHECK([feed.status[@"rejectedCount"] unsignedIntegerValue]==rejectedBefore+1,"404 counted as rejected");
        body=Exchange(port,Request([NSString stringWithFormat:@"POST %@ HTTP/1.1",path],port,@"Content-Length: 0"),&code,nil);
        CHECK(code==405,"POST answers 405");
        body=Exchange(port,[Request([NSString stringWithFormat:@"GET %@ HTTP/1.1",path],port,nil) stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"Host: 127.0.0.1:%u",port] withString:@"Host: 127.0.0.1:19792"],&code,nil);
        CHECK(code==400,"mismatched Host header answers 400");

        CHECK(!feed.split, "last body byte and completion are committed together");
        NSDictionary *done = feed.status;
        CHECK(![feed armArchive:[NSURL fileURLWithPath:zipPath] lifetime:20 error:NULL], "duplicate arm refused");
        CHECK([feed.status[@"preparation"] isEqual:done[@"preparation"]], "failed arm preserves batch");
        CHECK([feed.status[@"downloadRequests"] isEqual:@3] && [feed.status[@"sending"] isEqual:@NO], "three GETs finished");
        CHECK([feed.status[@"headRequests"] unsignedIntegerValue]==1,"HEAD counted separately");
        CHECK([feed.status[@"completeResponses"] unsignedIntegerValue]==1,"complete GET counted");
        CHECK([feed.status[@"rangeResponses"] unsignedIntegerValue]==2,"range GET counted");
        CHECK([feed.status[@"sentBodyBytes"] unsignedIntegerValue]==zip.length+1025,"sent body byte total");

        // Disarm: queries stop serving, downloads 404, status clears.
        [feed disarm];
        CHECK(![feed.status[@"armed"] boolValue],"disarm clears armed flag");
        body=Exchange(port,FirmwareQuery(port,@"/g/xxxxxxxA78p2M",@"01.00.08.0013"),&code,nil);
        CHECK(code==200&&[NSJSONSerialization JSONObjectWithData:body options:0 error:nil][@"data"]==NSNull.null,"disarmed query has no task");
        body=Exchange(port,Request([NSString stringWithFormat:@"GET %@ HTTP/1.1",path],port,nil),&code,nil);
        CHECK(code==404,"disarmed download answers 404");

        // Lifetime expiry: a 1s arm stops serving after the deadline.
        CHECK([feed armArchive:[NSURL fileURLWithPath:zipPath] lifetime:1 error:nil],"short arm succeeds");
        CheckEmpty(feed.status);
        [NSThread sleepForTimeInterval:1.4];
        body=Exchange(port,FirmwareQuery(port,@"/g/xxxxxxxA78p2M",@"01.00.08.0013"),&code,nil);
        CHECK(code==200&&[NSJSONSerialization JSONObjectWithData:body options:0 error:nil][@"data"]==NSNull.null,"expired arm serves no task");

        TestIdleExpiry([NSURL fileURLWithPath:zipPath]);
        SlowClient(feed,[NSURL fileURLWithPath:zipPath],NO);
        SlowClient(feed,[NSURL fileURLWithPath:zipPath],YES);

        // Stop closes the listener; arming afterwards fails closed.
        [feed stop];
        CHECK(![feed.status[@"running"] boolValue],"stop closes listener");
        CHECK(![feed armArchive:[NSURL fileURLWithPath:zipPath] lifetime:900 error:nil],"arm without listener refused");

        if(Failures){Say([NSString stringWithFormat:@"feed586: FAIL (%d)",Failures]);return 1;}
        Say(@"feed586: PASS");return 0;
    }
}
