#import "ExperimentalOTA586.h"
#import "ExperimentalOTAFlash586.h"
#import "ExperimentalOTAFeed586.h"
#import "DashboardTransport586.h"
@interface TIODashboard586Query : NSObject
@end
@implementation TIODashboard586Query
+ (NSData *)frame:(uint32_t)sequence { abort(); }
+ (uint32_t)recoverySequence:(NSData *)data {
    const uint8_t *bytes = data.bytes; return data.length == 2 && !bytes[1] ? bytes[0] : 0;
}
+ (NSInteger)recoveryReply:(NSData *)data expected:(uint32_t)sequence {
    const uint8_t *bytes = data.bytes;
    return data.length != 2 || bytes[0] != sequence ? 0 : bytes[1] == 1 ? 1 : -1;
}
@end
#include <assert.h>
#include <sys/stat.h>

// Exercise the production probe binding with local stand-ins for Flutter.
@interface FlutterStandardTypedData : NSObject
@end
@implementation FlutterStandardTypedData
+ (NSData *)typedDataWithBytes:(NSData *)data { return data; }
@end
@interface FlutterMethodCall : NSObject
@end
@implementation FlutterMethodCall
+ (NSDictionary *)methodCallWithMethodName:(NSString *)name arguments:(NSDictionary *)arguments { return arguments; }
@end
static BOOL failNext;
static void (^delayed)(id);
static BOOL holdNext;
@interface TestPlugin : NSObject
@end
@implementation TestPlugin
- (void)handleMethodCall:(NSDictionary *)args result:(void (^)(id))result {
    assert(!TIOOTA586ObserveCall(self, @"rayneonet_sendMessage", args, NULL));
    if (holdNext) { delayed = [result copy]; holdNext = NO; return; }
    result(@{@"success":failNext ? @NO : @YES}); failNext = NO;
}
@end

static TestPlugin *plugin;
static NSDictionary *version;
static NSDictionary *prefs;
static NSString *const dev = @"test-glasses";
static BOOL Blocked(NSString *device, NSUInteger t, NSDictionary *body) {
    NSData *data = body ? [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL] : nil;
    TIOOTA586Receipt receipt = nil;
    BOOL blocked = TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
        @{@"businessId":@9,@"deviceId":device,@"payload":TIOOTA586EncodeFrame(t,data,nil)}, &receipt);
    if (receipt) receipt(@YES);
    return blocked;
}
static void Reply(NSString *device, NSUInteger t, NSDictionary *body) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
    TIOOTA586ObserveEvent(@{@"eventType":@"messageReceived",@"message":
        @{@"deviceId":device,@"businessId":@9,@"payload":TIOOTA586EncodeFrame(t,data,nil)}});
}
static void TaggedVersion(NSDictionary *info, uint8_t sequence, uint8_t mode) {
    NSData *body = [NSJSONSerialization dataWithJSONObject:info options:0 error:NULL];
    NSMutableData *frame = [TIOOTA586EncodeFrame(1,body,nil) mutableCopy];
    const uint8_t metadata[] = {40,sequence,48,mode};
    [frame appendBytes:metadata length:sizeof metadata];
    assert(!TIOOTA586DecodeFrame(frame));
    TIOOTA586ObserveEvent(@{@"eventType":@"messageReceived",@"message":
        @{@"deviceId":dev,@"businessId":@9,@"payload":frame}});
}
static NSUInteger TaggedCount(void) {
    NSNumber *count = TIOOTA586GuardStatus()[@"taggedHostReplies"];
    assert([count isKindOfClass:NSNumber.class]);
    return count.unsignedIntegerValue;
}
static void DelayedHostVersion(void) {
    NSUInteger before = TaggedCount();
    TaggedVersion(version,0,0);
    assert(TaggedCount() == before + 1);
}
static NSTimeInterval now = 20;
static void Advance(NSTimeInterval seconds) {
    now += seconds; TIOOTA586TestSetUptime(now);
}
static void State(NSString *device, NSString *state) {
    TIOOTA586ObserveEvent(@{@"eventType":@"bleStateChange",@"device":@{@"id":device},@"newState":state});
}
static void Reconnect(void) {
    State(dev, @"disconnected");
    Advance(1);
    State(dev, @"clientReady");
    assert(!Blocked(dev, 1, nil));
    assert([TIOOTA586Status()[@"preflightNeedsReconnect"] isEqual:@NO]);
}
static void Begin(void) {
    Reconnect();
    for (NSNumber *type in @[@1,@2,@11]) assert(TIOOTA586SendProbe(type.unsignedIntegerValue, dev));
}
static void Finish(void) {
    Reply(dev,1,version); Reply(dev,2,@{@"BatteryLevel":@50}); Reply(dev,11,@{@"Result":@YES});
}
static BOOL Authorize(void) {
    NSDictionary *s = TIOOTA586Status();
    return TIOOTA586Authorize(TIOOTA586CandidateName(),dev,[s[@"feed"][@"preparation"] unsignedIntegerValue],
                              [s[@"probeGeneration"] unsignedIntegerValue],NULL);
}
static void CheckMarker(NSURL *store) {
    NSURL *file = [store URLByAppendingPathComponent:@"transfer.pending"];
    struct stat st;
    assert(lstat(file.fileSystemRepresentation, &st) == 0);
    assert(S_ISREG(st.st_mode) && st.st_size == 0);
}

static void CheckSavedGrant(NSURL *store, BOOL expected) {
    NSURL *file = [store URLByAppendingPathComponent:@"preparation-status.json"];
    NSTimeInterval until = NSProcessInfo.processInfo.systemUptime + 6;
    do {
        NSData *data = [NSData dataWithContentsOfURL:file];
        NSDictionary *s = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        if ([s[@"flashAuthorized"] isEqual:@(expected)] && [s[@"feed"][@"armed"] boolValue]) return;
        [NSThread sleepForTimeInterval:0.05];
    } while (NSProcessInfo.processInfo.systemUptime < until);
    assert(0 && "authorization report stale");
}
static void Denied(void) {
    assert(!Authorize()); assert(TIOOTA586CurrentStage() == 0);
}

static void NewReadbackConnection(void) {
    Advance(60);
    assert(!TIOOTA586SendProbe(1,dev));
    Reply(dev,1,version); assert(!TIOOTA586FreshBoot(now));
    TIOOTA586ObserveEvent(@{@"eventType":@"bleStateChange",@"device":@{@"id":dev},@"newState":@"disconnected"});
    Advance(1);
    TIOOTA586ObserveEvent(@{@"eventType":@"bleStateChange",@"device":@{@"id":dev},@"newState":@"clientReady"});
    Advance(3);
    assert(TIOOTA586SendProbe(1,dev)); assert(TIOOTA586SendProbe(11,dev));
}

// Exercise the actual hook verdict and deferred host callback, with no BLE.
// The Swift parser is tested with real envelopes in DashboardWireTests.
static NSData *ConfigFrame(uint8_t seq, uint8_t kind) {
    const uint8_t bytes[] = {seq,kind};
    return [NSData dataWithBytes:bytes length:2];
}
static TIOOTA586Receipt QueryConfig(NSString *target, uint8_t seq) {
    TIOOTA586Receipt result = nil;
    assert(!TIOOTA586ObserveCall(plugin,@"rayneonet_sendMessage",
        @{@"businessId":@15,@"deviceId":target,@"payload":ConfigFrame(seq,0)},&result));
    return result;
}
static void ConfigReply(NSString *target, uint8_t seq, uint8_t kind) {
    TIOOTA586ObserveEvent(@{@"eventType":@"messageReceived",@"message":
        @{@"businessId":@15,@"deviceId":target,@"payload":ConfigFrame(seq,kind)}});
}
static void NextIdleRound(void) {
    NewReadbackConnection(); Advance(1); Reply(dev,1,version); Reply(dev,11,@{@"Result":@YES});
    assert([TIOOTA586Status()[@"transferIdleConfirmed"] boolValue] && !TIOOTA586FreshBoot(now));
}

static void ReplayTransfer(NSURL *directory, BOOL rejectLast) {
    NSDictionary *files = TIOOTA586CheckPayloadsDirectory(directory, NULL);
    NSData *manifest = files[@"OtaFileInfo.json"];
    NSArray *rows = [NSJSONSerialization JSONObjectWithData:manifest options:0 error:NULL];
    assert(rows.count == 23);
    assert(!Blocked(dev,5,@{@"OtaVersion":version[@"OsVersion"]}));
    TIOOTA586Receipt callback = nil;
    assert(!TIOOTA586ObserveCall(plugin,@"rayneonet_sendMessage",
        @{@"businessId":@9,@"deviceId":dev,@"payload":TIOOTA586EncodeFrame(6,manifest,nil)},&callback));
    assert(callback && ![TIOOTA586Status()[@"manifestMatched"] boolValue]);
    callback(@{@"success":@YES});
    NSUInteger bytes = 0;
    for (NSDictionary *row in rows) {
        NSString *name = row[@"Name"]; NSData *file = files[name];
        for (NSUInteger at = 0; at < file.length; at += 51200) { @autoreleasepool {
            NSUInteger length = MIN((NSUInteger)51200, file.length - at);
            NSData *part = [file subdataWithRange:NSMakeRange(at,length)];
            NSDictionary *body = @{@"Name":name,@"Start":@(at),@"Size":@(length)};
            NSData *json = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
            assert(!TIOOTA586ObserveCall(plugin,@"rayneonet_sendMessage",
                @{@"businessId":@9,@"deviceId":dev,@"payload":TIOOTA586EncodeFrame(7,json,part)},&callback));
            assert(callback && [TIOOTA586Status()[@"validatedSliceBytes"] unsignedIntegerValue] == bytes);
            BOOL reject = rejectLast && row == rows.lastObject && at + length == file.length;
            callback(@{@"success":reject ? @NO : @YES}); callback(@YES);
            if (!reject) bytes += length;
            assert([TIOOTA586Status()[@"validatedSliceBytes"] unsignedIntegerValue] == bytes);
        }}
    }
    assert(([TIOOTA586Status()[@"payloadBytes"] unsignedIntegerValue] == bytes) == !rejectLast);
    Advance(65);
    TIOOTA586ObserveEvent(@{@"eventType":@"bleStateChange",@"device":@{@"id":dev},@"newState":@"disconnected"});
    Advance(1);
    TIOOTA586ObserveEvent(@{@"eventType":@"bleStateChange",@"device":@{@"id":dev},@"newState":@"clientReady"});
    Advance(3);
    assert(TIOOTA586RecoveryAllowed(dev,now) == !rejectLast);
    assert(TIOOTA586Status()[@"canReadBack"] == (__bridge id)(rejectLast ? kCFBooleanFalse : kCFBooleanTrue));
    if (rejectLast) {
        assert(TIOOTA586CurrentStage() == 3 && !TIOOTA586Release(dev,now,NULL));
        return;
    }
    failNext = YES; assert(!TIOOTA586SendProbe(1,dev));
    Advance(1); Finish(); assert(!TIOOTA586FreshBoot(now));
    NewReadbackConnection();
    Advance(1); Reply(dev,1,version); assert(!TIOOTA586FreshBoot(now));
    NewReadbackConnection();
    Advance(1); Reply(dev,11,@{@"Result":@YES}); assert(!TIOOTA586FreshBoot(now));
    assert(!QueryConfig(dev,10)); // Reserve any earlier sequence before the idle receipt.
    Reply(dev,1,version);
    assert([TIOOTA586Status()[@"transferIdleConfirmed"] boolValue]);
    assert(!TIOOTA586FreshBoot(now) && !TIOOTA586Release(dev,now,NULL));
    assert([TIOOTA586Status()[@"candidateVerificationPending"] boolValue]);
    assert(!QueryConfig(dev,10)); // A pre-idle query may have a late reply.
    assert(!TIOOTA586Release(dev,now,NULL));
    NextIdleRound();
    assert(!QueryConfig(@"other",11) && !QueryConfig(dev,0));
    TIOOTA586Receipt first = QueryConfig(dev,11); assert(first); first(@YES);
    Advance(1); ConfigReply(dev,11,2); ConfigReply(dev,11,1); // Stock, then conflicting R3.
    assert(!TIOOTA586Release(dev,now,NULL));
    NextIdleRound();
    TIOOTA586Receipt late = QueryConfig(dev,12); assert(late);
    Advance(7); ConfigReply(dev,12,1); late(@YES);
    assert(!TIOOTA586Release(dev,now,NULL));
    NextIdleRound();
    TIOOTA586Receipt refused = QueryConfig(dev,13); assert(refused);
    Advance(1); ConfigReply(dev,13,1); refused(@NO); refused(@YES);
    assert(!TIOOTA586Release(dev,now,NULL));
    NextIdleRound();
    assert(!QueryConfig(dev,13)); // No reuse of an earlier round’s sequence.
    NextIdleRound();
    TIOOTA586Receipt accepted = QueryConfig(dev,14); assert(accepted);
    Advance(1); ConfigReply(@"other",14,1); ConfigReply(dev,13,1); late(@YES);
    assert(!TIOOTA586FreshBoot(now));
    ConfigReply(dev,14,1); assert(!TIOOTA586FreshBoot(now));
    accepted(@YES); assert(TIOOTA586FreshBoot(now));
    accepted(@NO); assert(TIOOTA586FreshBoot(now)); // A consumed receipt cannot revoke a valid result.
    assert(!QueryConfig(dev,15)); // A later host query is idempotently ignored after R3 capability proof.
    assert([TIOOTA586Status()[@"r3CapabilityConfirmed"] boolValue]);
    assert(![TIOOTA586Status()[@"runtimeValidated"] boolValue]);
    assert(!TIOOTA586Release(@"other",now,NULL));
    // Simulate a missing marker, then a path that cannot be unlinked as a file.
    NSURL *store = TIOOTA586ActiveStoreDirectory();
    NSURL *marker = [store URLByAppendingPathComponent:@"transfer.pending"];
    NSURL *saved = [store URLByAppendingPathComponent:@"marker-backup"];
    NSFileManager *fs = NSFileManager.defaultManager;
    CheckMarker(store);
    assert([fs moveItemAtURL:marker toURL:saved error:NULL]);
    for (int fault = 0; fault < 2; fault++) {
        if (fault) assert([fs createDirectoryAtURL:marker withIntermediateDirectories:NO attributes:nil error:NULL]);
        NSError *err = nil;
        assert(!TIOOTA586Release(dev,now,&err) && err);
        assert(TIOOTA586CurrentStage() == 2 && TIOOTA586DashboardBlocked());
        assert(TIOOTA586FreshBoot(now) && TIOOTA586RecoveryAllowed(dev,now));
        assert(!TIOOTA586Cancel());
    }
    assert([fs removeItemAtURL:marker error:NULL]);
    assert([fs moveItemAtURL:saved toURL:marker error:NULL]);
    assert(TIOOTA586Release(dev,now,NULL));
    assert(!TIOOTA586Release(dev,now,NULL) && ![fs fileExistsAtPath:marker.path]);
    assert(TIOOTA586CurrentStage() == 0 && !TIOOTA586DashboardBlocked());
}

static NSString *LogStamp(NSDate *date) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    f.timeZone = NSTimeZone.localTimeZone;
    return [f stringFromDate:date];
}
static NSString *LogDay(NSDate *date) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd";
    f.timeZone = NSTimeZone.localTimeZone;
    return [f stringFromDate:date];
}
static void WriteAutoUpdateLog(NSURL *root, NSDate *at, NSString *value) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *day = [root URLByAppendingPathComponent:LogDay(at)];
    [fm createDirectoryAtURL:day withIntermediateDirectories:YES attributes:nil error:NULL];
    NSURL *file = [day URLByAppendingPathComponent:@"2026-12-20-08.log"];
    NSString *line = [NSString stringWithFormat:@"[INFO][%@][pid=1] | AutoFirmwarePage: load autoUpdate=%@",
                      LogStamp(at), value];
    [fm removeItemAtURL:file error:NULL];
    assert([line writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
}
static void CheckAutoUpdateEvidence(void) {
    NSURL *root = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"cheater586-applog"]];
    [NSFileManager.defaultManager removeItemAtURL:root error:NULL];
    TIOOTA586TestSetPreferences(@{});
    TIOOTA586TestSetAppLogRoot(root);
    assert(!TIOOTA586AutomaticUpdateOff());
    assert([TIOOTA586AutomaticUpdateEvidence()[@"source"] isEqual:@"none"]);
    WriteAutoUpdateLog(root, NSDate.date, @"true");
    assert(!TIOOTA586AutomaticUpdateOff());
    assert([TIOOTA586AutomaticUpdateEvidence()[@"logValue"] isEqual:@"true"]);
    WriteAutoUpdateLog(root, [NSDate dateWithTimeIntervalSinceNow:-3600], @"false");
    assert(!TIOOTA586AutomaticUpdateOff());
    WriteAutoUpdateLog(root, [NSDate dateWithTimeIntervalSinceNow:60], @"false");
    assert(!TIOOTA586AutomaticUpdateOff());
    WriteAutoUpdateLog(root, [NSDate dateWithTimeIntervalSinceNow:-30], @"false");
    assert(TIOOTA586AutomaticUpdateOff());
    NSDictionary *seen = TIOOTA586AutomaticUpdateEvidence();
    assert([seen[@"source"] isEqual:@"officialLog"] && [seen[@"logFresh"] boolValue]);
    TIOOTA586TestSetAppLogRoot(nil);
    TIOOTA586TestSetPreferences(@{@"test_ota_firmware_auto_update":@NO});
    assert(TIOOTA586AutomaticUpdateOff());
}
int main(int argc, const char **argv) { @autoreleasepool {
    assert(argc == 4 || argc == 5);
    NSURL *zip = [NSURL fileURLWithPath:@(argv[1])], *store = [NSURL fileURLWithPath:@(argv[2])];
    NSURL *dir = [NSURL fileURLWithPath:@(argv[3])];
    plugin = [TestPlugin new];
    version = @{@"OsVersion":@"Strix OS 1.0.8.13",@"OtaValidationConfirmed":@YES,
                @"OtaValidationState":@"idle",@"PackageTypes":@[@"files"]};
    prefs = @{@"test_ota_firmware_auto_update":@NO};
    NSDictionary *info = @{@"CFBundleIdentifier":@"com.duriea.CheaterIO",@"CFBundleShortVersionString":@"1.1.1",
                           @"CFBundleVersion":@"586",@"TIOExperimentalOTAQueryRouting":@"ios111-586-loopback-flash-gated"};
    TIOOTA586TestResetAll(); TIOOTA586TestResetFeed(0); TIOOTA586TestSetUptime(20);
    CheckAutoUpdateEvidence();
    TIOOTA586TestSetDirectories(store,dir); TIOOTA586TestSetPreferences(prefs);
    assert(TIOOTA586Build() && !TIOOTA586Protected());
    assert(Blocked(dev,4,@{@"Mode":@2}));
    assert(TIOOTA586ObserveCall(plugin,@"rayneonet_sendFile",@{},NULL));
    TIOOTA586TestConfigureHost(info, YES, NO); TIOOTA586TestBootstrapFeedNow();
    assert(![TIOOTA586FeedStatus()[@"running"] boolValue]);
    TIOOTA586TestConfigureHost(info, YES, YES); TIOOTA586TestBootstrapFeedNow();
    assert(!TIOOTA586BeginFeedPreparation(NULL));
    TIOOTA586RecordTransportHookReady();
    assert(!TIOOTA586BeginFeedPreparation(NULL));
    if (argc == 4) {
        TIODashboard586ObserveCall(plugin,@"rayneonet_sendMessage",@{@"businessId":@15,@"deviceId":dev});
        NSUUID *route = TIODashboard586CurrentRoute(dev);
        assert(route);
        TIODashboard586ObserveEvent(@{@"eventType":@"messageReceived",@"message":
            @{@"businessId":@15,@"deviceId":dev,@"payload":[NSMutableData dataWithLength:4]}});
        NSDictionary *fields = @{@"value":@0,@"version":@1,@"code":@1,@"payload":@1,
                                 @"data":@1,@"widgets":@1,@"rows":@0,@"flag":@0};
        assert(TIODashboard586RecordShape(route,fields));
        assert([TIOOTA586BuildFeedReport(store,dir)[@"guard"][@"dashboardObservedConfig"] isEqual:fields]);
        TIODashboard586ObserveCall(plugin,@"rayneonet_disconnect",@{@"deviceId":dev});
        assert([TIOOTA586BuildFeedReport(store,dir)[@"guard"][@"dashboardObservedConfig"] isEqual:@{}]);
    }
    // The official host adds a sequence on a read-only version query.
    const uint8_t withSequence[] = {8,1,16,1,40,17,48,1};
    const uint8_t plainSequence[] = {8,1,16,1,40,1};
    const uint8_t explicitEmpty[] = {8,1,16,1,26,2,123,125,40,128,1,48,0};
    NSData *query = [NSData dataWithBytes:withSequence length:sizeof withSequence];
    TIOOTA586TestConfigureHost(info, YES, NO);
    assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":query}, NULL));
    TIOOTA586TestConfigureHost(info, YES, YES);
    const uint8_t zeroMode[] = {8,1,16,1,40,0,48,0};
    NSData *hostQuery = [NSData dataWithBytes:zeroMode length:sizeof zeroMode];
    for (NSData *read in @[hostQuery, query, [NSData dataWithBytes:plainSequence length:sizeof plainSequence],
                           [NSData dataWithBytes:explicitEmpty length:sizeof explicitEmpty]]) {
        assert(!TIOOTA586DecodeFrame(read)); // never promoted to a preflight reply
        TIOOTA586Receipt receipt = nil;
        assert(!TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":read}, &receipt));
        assert(!receipt && !TIOOTA586CurrentStage() && ![TIOOTA586Status()[@"autoPreflightReady"] boolValue]);
    }
    const uint8_t extraField[] = {8,1,16,1,40,17,48,2};
    const uint8_t otherMode[] = {8,1,16,1,48,1};
    const uint8_t emptyObject[] = {8,1,16,1,26,2,123,125,48,1};
    const uint8_t shortFrame[] = {8,1,16};
    const uint8_t binaryField[] = {8,1,16,1,34,1,0};
    const uint8_t oversize[129] = {8,1,16,1};
    const uint8_t truncated[] = {8,1,16,1,26,12,0};
    const uint8_t malformed[] = {8,1,16,1,40,255};
    const uint8_t repeated[] = {8,1,16,1,40,1,40,2};
    const uint8_t duplicate[] = {8,1,16,1,16,4};
    for (NSData *raw in @[[NSData dataWithBytes:extraField length:sizeof extraField],
                          [NSData dataWithBytes:otherMode length:sizeof otherMode],
                          [NSData dataWithBytes:emptyObject length:sizeof emptyObject],
                          [NSData dataWithBytes:shortFrame length:sizeof shortFrame],
                          [NSData dataWithBytes:binaryField length:sizeof binaryField],
                          [NSData dataWithBytes:oversize length:sizeof oversize],
                          [NSData dataWithBytes:truncated length:sizeof truncated],
                          [NSData dataWithBytes:malformed length:sizeof malformed],
                          [NSData dataWithBytes:repeated length:sizeof repeated],
                          [NSData dataWithBytes:duplicate length:sizeof duplicate]]) {
        TIOOTA586Receipt receipt = nil;
        assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":raw}, &receipt));
        assert(!receipt);
    }
    assert(Blocked(dev,1,@{@"sensitive":@"private-fault-body"}));
    assert(!Blocked(dev,1,nil));
    NSDictionary *guard = TIOOTA586BuildFeedReport(store, dir)[@"guard"];
    assert([guard[@"blockedCalls"] unsignedIntegerValue] == 11);
    assert([guard[@"versionReadCalls"] unsignedIntegerValue] == 5);
    assert([guard[@"blockedVersionSequence"] unsignedIntegerValue] == 1);
    assert([guard[@"blockedVersionMode"] unsignedIntegerValue] == 2);
    assert([guard[@"blockedVersionContent"] unsignedIntegerValue] == 2);
    assert([guard[@"blockedOther"] unsignedIntegerValue] == 6);
    assert(![guard.description containsString:@"private-fault-body"]);
    const uint8_t seqPayload[] = {8,1,16,1,26,2,91,93,40,1};
    const uint8_t seqBinary[] = {8,1,16,1,34,1,65,40,1};
    const uint8_t repeatedMode[] = {8,1,16,1,40,1,48,1,48,1};
    const uint8_t seqZero[] = {8,1,16,1,40,0};
    const uint8_t wrongZeroMode[] = {8,1,16,1,40,0,48,1};
    for (NSData *bad in @[[NSData dataWithBytes:seqPayload length:sizeof seqPayload],
                          [NSData dataWithBytes:seqBinary length:sizeof seqBinary],
                          [NSData dataWithBytes:repeatedMode length:sizeof repeatedMode],
                          [NSData dataWithBytes:wrongZeroMode length:sizeof wrongZeroMode],
                          [NSData dataWithBytes:seqZero length:sizeof seqZero]]) {
        assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":bad}, NULL));
    }
    for (uint8_t type = 2; type <= 11; type++) {
        NSMutableData *other = [query mutableCopy]; ((uint8_t *)other.mutableBytes)[3] = type;
        assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":other}, NULL));
    }
    const uint8_t reordered[] = {8,1,16,1,48,1,40,0};
    assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
        @{@"businessId":@9,@"deviceId":dev,@"payload":[NSData dataWithBytes:reordered length:sizeof reordered]}, NULL));
    assert(TIOOTA586ObserveCall(nil, @"rayneonet_sendMessage",
        @{@"businessId":@9,@"deviceId":dev,@"payload":query}, NULL));
    NSDictionary *groups = TIOOTA586BuildFeedReport(store,dir)[@"guard"][@"blockedVersionSequenceBuckets"];
    assert([groups[@"nonzero/m2/ordered/shape"] isEqual:@1]);
    assert([groups[@"zero/absent/ordered/shape"] isEqual:@1]);
    assert([groups[@"zero/m1/unordered/shape"] isEqual:@1]);
    assert([groups[@"nonzero/m1/ordered/noPlugin"] isEqual:@1]);
    assert(TIOOTA586Import(zip,store,NULL));
    assert(!TIOOTA586DashboardBlocked());
    NSUInteger queued = TIOOTA586PreparationEpoch();
    assert(TIOOTA586Cancel());
    assert(!TIOOTA586PrepareIfCurrent(queued,NULL));
    assert(![TIOOTA586FeedStatus()[@"armed"] boolValue]);
    assert(TIOOTA586BeginFeedPreparation(NULL));
    assert(!TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
        @{@"businessId":@9,@"deviceId":dev,@"payload":query}, NULL));
    assert(!TIOOTA586CurrentStage() && ![TIOOTA586Status()[@"autoPreflightReady"] boolValue]);
    assert(![TIOOTA586Status()[@"candidateVerificationPending"] boolValue]);
     // The exact NAND precondition may pass through before arming,
     // while the start command remains blocked and no install grant appears.
     assert([TIOOTA586GuardStatus()[@"blockedCapacityRequests"] isEqual:@0]);
     assert(!Blocked(dev,3,@{@"OtaSize":@11382975})); assert(Blocked(dev,4,@{@"Mode":@2}));
     assert([TIOOTA586GuardStatus()[@"blockedCapacityRequests"] isEqual:@0]);
    NSMutableData *taggedSize = [TIOOTA586EncodeFrame(3,[NSJSONSerialization dataWithJSONObject:@{@"OtaSize":@11382975} options:0 error:NULL],nil) mutableCopy];
    const uint8_t tags[] = {40,0,48,0};
    [taggedSize appendBytes:tags length:sizeof tags];
    assert(TIOOTA586ObserveCall(plugin,@"rayneonet_sendMessage",
        @{@"businessId":@9,@"deviceId":dev,@"payload":taggedSize},NULL));
     assert([TIOOTA586BuildFeedReport(store, dir)[@"guard"][@"blockedCapacityRequests"] isEqual:@1]);
    assert(!TIOOTA586CurrentStage() && ![TIOOTA586Status()[@"unresolvedTransfer"] boolValue]);
    // An uncorrelated host read and a preflight must not share the same BLE session.
    assert([TIOOTA586Status()[@"preflightNeedsReconnect"] boolValue]);
    assert(!TIOOTA586SendProbe(1,dev));
    Reply(dev,1,version);
    assert(![TIOOTA586Status()[@"autoPreflightReady"] boolValue]);
    State(dev,@"disconnected"); Advance(1); State(dev,@"clientReady");
    // The reconnecting host immediately reads the version again. Reserve this cycle for probes.
    assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
        @{@"businessId":@9,@"deviceId":dev,@"payload":hostQuery}, NULL));
    assert(![TIOOTA586Status()[@"preflightNeedsReconnect"] boolValue]);
    assert([TIOOTA586Status()[@"capturedDevice"] isEqual:dev]);
    groups = TIOOTA586BuildFeedReport(store,dir)[@"guard"][@"blockedVersionSequenceBuckets"];
    assert([groups[@"zero/m0/ordered/reserved"] isEqual:@1]);
    if (argc == 4) {
        // A cancelled reservation must not block a read in the next preparation.
        NSUInteger reservedEpoch = TIOOTA586PreparationEpoch();
        assert(TIOOTA586Cancel());
        assert(![TIOOTA586FeedStatus()[@"armed"] boolValue]);
        assert(TIOOTA586BeginFeedPreparation(NULL));
        assert(TIOOTA586PreparationEpoch() != reservedEpoch);
        assert(!TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":hostQuery}, NULL));
        assert([TIOOTA586Status()[@"preflightNeedsReconnect"] isEqual:@YES]);
        assert(!TIOOTA586SendProbe(1,dev));
        State(dev,@"disconnected"); Advance(1); State(dev,@"clientReady");
        assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":hostQuery}, NULL));
        groups = TIOOTA586BuildFeedReport(store,dir)[@"guard"][@"blockedVersionSequenceBuckets"];
        assert([groups[@"zero/m0/ordered/reserved"] isEqual:@2]);
    }
    if (argc == 5) {
        NSString *scenario = @(argv[4]);
        BOOL invalidPending = [scenario isEqual:@"invalid-tag-pending"];
        BOOL invalidSending = [scenario isEqual:@"invalid-tag-sending"];
        int age = atoi(argv[4]);
        Begin(); Finish(); assert(Authorize());
        assert(!Blocked(dev,3,@{@"OtaSize":@11382975}));
         assert([TIOOTA586GuardStatus()[@"blockedCapacityRequests"] isEqual:@1]);
        if (age == -3 || invalidPending || invalidSending) {
            TIOOTA586Receipt retained = nil;
            NSData *start = [NSJSONSerialization dataWithJSONObject:@{@"Mode":@2} options:0 error:NULL];
            assert(!TIOOTA586ObserveCall(plugin,@"rayneonet_sendMessage",
                @{@"businessId":@9,@"deviceId":dev,@"payload":TIOOTA586EncodeFrame(4,start,nil)},&retained));
            assert(retained && TIOOTA586CurrentStage() == 4);
            if (invalidPending || invalidSending) {
                if (invalidSending) { retained(@YES); assert(TIOOTA586CurrentStage() == 2); }
                NSUInteger before = TaggedCount();
                TaggedVersion(version,0,1);
                assert(TaggedCount() == before && TIOOTA586CurrentStage() == 3);
                assert([TIOOTA586Status()[@"pendingHost"] isEqual:@NO]);
                if (invalidPending) retained(@YES); // Late acceptance cannot reopen the gate.
                assert(Blocked(dev,5,@{@"OtaVersion":version[@"OsVersion"]}));
                assert(TIOOTA586CurrentStage() == 3);
                CheckMarker(store);
                return 0;
            }
            DelayedHostVersion();
            assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":query}, NULL));
            assert(TIOOTA586CurrentStage() == 4);
            for (NSString *state in @[@"disconnected", @"clientReady"]) {
                TIOOTA586ObserveEvent(@{@"eventType":@"bleStateChange",@"device":@{@"id":@"other"},@"newState":state});
                assert(TIOOTA586CurrentStage() == 4);
            }
        } else if (age < 0) {
            assert(!Blocked(dev,4,@{@"Mode":@2}));
            DelayedHostVersion();
            assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":query}, NULL));
            assert(TIOOTA586CurrentStage() == 2);
            ReplayTransfer(dir, age == -1);
            if (age == -2) return 0;
        } else {
            Advance(age);
            assert(Blocked(dev,4,@{@"Mode":@2}) == (age > 120));
            assert(TIOOTA586CurrentStage() == (age > 120 ? 0 : 2));
        }
        if (age == 119 || age == -1 || age == -3) {
            CheckMarker(store);
            TIOOTA586TestResetAll(); TIOOTA586TestResetFeed(0);
            CheckMarker(store);
            TIOOTA586TestSetDirectories(store,dir); TIOOTA586TestSetPreferences(prefs);
            TIOOTA586TestConfigureHost(info, YES, YES); TIOOTA586TestBootstrapFeedNow();
            TIOOTA586RecordTransportHookReady();
            assert([TIOOTA586Status()[@"unresolvedTransfer"] boolValue]);
            assert([TIOOTA586Status()[@"candidateVerificationPending"] boolValue]);
            assert(TIOOTA586DashboardBlocked());
            assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":query}, NULL));
            assert(TIOOTA586BeginFeedPreparation(NULL)); Begin(); Finish(); Denied();
            assert(Blocked(dev,4,@{@"Mode":@2}));
        }
        return 0;
    }
    // Fail after dispatching all three probes on a fresh connection.
    assert(TIOOTA586SendProbe(1,dev)); assert(TIOOTA586SendProbe(2,dev));
    failNext = YES; assert(!TIOOTA586SendProbe(11,dev)); assert(!failNext);
    Advance(16);
    assert([TIOOTA586Status()[@"preflightNeedsReconnect"] isEqual:@YES]);
    assert(!TIOOTA586SendProbe(1,dev));
    Finish(); Denied();
    assert(![TIOOTA586Status()[@"autoPreflightReady"] boolValue]);
    State(dev,@"interrupted"); Advance(1); State(dev,@"clientReady");
    assert(!Blocked(dev,1,nil)); assert(!TIOOTA586SendProbe(1,dev));
    State(dev,@"disconnected"); Advance(1); State(@"other",@"clientReady");
    assert(!Blocked(dev,1,nil)); assert(!TIOOTA586SendProbe(1,dev));
    Begin();
    assert(!TIOOTA586SendProbe(1,dev)); // No overlapping request window.
    Finish(); Denied();
    assert(![TIOOTA586Status()[@"autoPreflightReady"] boolValue]);
    Advance(15); assert(!TIOOTA586SendProbe(1,dev));
    Begin(); Finish(); assert(Authorize());
    Advance(121); assert([TIOOTA586Status()[@"stage"] integerValue] == 0);
    assert(Blocked(dev,4,@{@"Mode":@2})); Denied();
    Begin(); Finish();
    TIOOTA586TestBeforeAuthorizeCommit(^{ assert(TIOOTA586Cancel()); });
    Denied(); assert(![TIOOTA586FeedStatus()[@"armed"] boolValue]);
    assert(TIOOTA586BeginFeedPreparation(NULL));
    Advance(16); assert(!TIOOTA586SendProbe(1,dev));
    NSDictionary *report = TIOOTA586BuildFeedReport(store, dir);
    assert([report[@"archive"][@"integrityPassed"] boolValue] && [report[@"payloadsDirectory"][@"integrityPassed"] boolValue]);
    assert([report[@"feed"][@"armed"] boolValue] && ![report[@"flashAuthorized"] boolValue]);
    assert(TIOOTA586DashboardBlocked());
    assert(TIOOTA586DashboardEpoch() != queued);
    NSData *json = [NSJSONSerialization dataWithJSONObject:report options:0 error:NULL];
    NSString *text = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    for (NSString *privateValue in @[dev,store.path,dir.path,@"capturedDevice",@"downloadUrl",@"otaRootEntries"])
        assert(![text containsString:privateValue]);
    Denied(); Begin(); Reply(dev,1,version); Reply(dev,2,@{@"BatteryLevel":@60});
    Reply(@"other",11,@{@"Result":@YES}); Denied();
    Begin(); Finish(); assert([TIOOTA586Status()[@"autoPreflightReady"] boolValue]);
    NSDictionary *before = TIOOTA586Status();
    NSUInteger batch = [before[@"feed"][@"preparation"] unsignedIntegerValue];
    NSUInteger probes = [before[@"probeGeneration"] unsignedIntegerValue];
    assert(!TIOOTA586Authorize(@"T10813-CROWN2-R2",dev,batch,probes,NULL));
    assert(!TIOOTA586Authorize(TIOOTA586CandidateName(),@"other",batch,probes,NULL));
    assert(!TIOOTA586BeginFeedPreparation(NULL));
    assert([TIOOTA586FeedStatus()[@"preparation"] unsignedIntegerValue] == batch);
    // Cancel after a snapshot has been captured, before its bytes are written.
    dispatch_semaphore_t cancelled = dispatch_semaphore_create(0);
    TIOOTA586TestBeforeReportWrite(^{
        assert(TIOOTA586Cancel());
        dispatch_semaphore_signal(cancelled);
    });
    TIOOTA586RefreshFeedReport();
    assert(!dispatch_semaphore_wait(cancelled,dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC)));
    NSURL *reportFile = [store URLByAppendingPathComponent:@"preparation-status.json"];
    NSDictionary *saved = nil;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 6;
    do {
        [NSThread sleepForTimeInterval:0.05];
        NSData *bytes = [NSData dataWithContentsOfURL:reportFile];
        saved = bytes ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL] : nil;
        if ([saved[@"feed"][@"armed"] isEqual:@NO] && [saved[@"feed"][@"preparation"] isEqual:@(batch)]) break;
    } while (NSProcessInfo.processInfo.systemUptime < deadline);
    assert([saved[@"feed"][@"armed"] isEqual:@NO]);
    assert([saved[@"feed"][@"preparation"] isEqual:@(batch)]);
    assert([saved[@"launchID"] isEqual:TIOOTA586FeedStatus()[@"launchID"]]);
    assert(![saved.description containsString:@"private-fault-body"]);
    assert([saved[@"guard"][@"blockedVersionMode"] unsignedIntegerValue] == 2);
    assert([saved[@"guard"][@"blockedVersionSequenceBuckets"][@"zero/absent/ordered/shape"] isEqual:@1]);
    assert([TIOOTA586FeedStatus()[@"reportError"] integerValue] == 0);
    assert([TIOOTA586FeedStatus()[@"lastReportAt"] doubleValue] > 0);
    assert(!TIOOTA586DashboardBlocked());
    assert(TIOOTA586BeginFeedPreparation(NULL)); Denied();
    Begin(); Finish();
    assert(!TIOOTA586Authorize(TIOOTA586CandidateName(),dev,batch,probes,NULL));
    NSUInteger current = [TIOOTA586FeedStatus()[@"preparation"] unsignedIntegerValue];
    assert(!TIOOTA586Authorize(TIOOTA586CandidateName(),dev,current,probes,NULL));
    Begin(); Finish(); assert(!Blocked(@"other",1,nil)); assert(!Blocked(dev,1,nil)); Denied();
    Advance(16); assert(!TIOOTA586SendProbe(1,dev));
    Begin(); Finish(); TIOOTA586ObserveEvent(@{@"eventType":@"bleStateChange",@"device":@{@"id":dev},@"newState":@"disconnected"}); Denied();
    Begin(); Advance(16); Finish(); Denied();
    assert([TIOOTA586Status()[@"preflightNeedsReconnect"] isEqual:@YES]);
    assert(!TIOOTA586SendProbe(1,dev)); Finish(); Denied();
    Begin(); Finish(); Advance(121); Denied();
    Begin(); Finish(); assert(!TIOOTA586SendProbe(2,dev)); Denied();
    for (id low in @[@49,@101,@YES,@50.2]) { Begin(); Finish(); Reply(dev,2,@{@"BatteryLevel":low}); Denied(); }
    Begin(); Finish(); Reply(dev,11,@{@"Result":@1}); Denied();
    Reconnect(); failNext = YES; assert(!TIOOTA586SendProbe(1,dev)); assert(!failNext); Finish(); Denied();
    holdNext = YES; Begin(); Finish(); Denied(); Begin(); Finish(); delayed(@NO); delayed = nil;
    assert([TIOOTA586Status()[@"autoPreflightReady"] boolValue]);
    assert([TIOOTA586Status()[@"preflightNeedsReconnect"] isEqual:@NO]);
    TIOOTA586TestSetPreferences(@{}); Denied(); TIOOTA586TestSetPreferences(prefs);
    NSURL *extra = [dir URLByAppendingPathComponent:@"unexpected"];
    assert([[NSData data] writeToURL:extra atomically:YES]); Denied();
    assert([NSFileManager.defaultManager removeItemAtURL:extra error:NULL]);
    // Unknown metadata or an unhealthy version cannot be silently ignored.
    for (int variant = 0; variant < 3; variant++) {
        Begin(); Finish(); assert([TIOOTA586Status()[@"autoPreflightReady"] boolValue]);
        NSUInteger before = TaggedCount();
        NSMutableDictionary *payload = [version mutableCopy];
        if (variant == 2) payload[@"OtaValidationConfirmed"] = @NO;
        TaggedVersion(payload,variant == 0,variant == 1);
        assert(TaggedCount() == before);
        assert(![TIOOTA586Status()[@"autoPreflightReady"] boolValue]);
        Denied();
        Begin(); Finish(); assert(Authorize());
        assert(TIOOTA586CurrentStage() == 1);
        TaggedVersion(payload,variant == 0,variant == 1);
        assert(TaggedCount() == before && TIOOTA586CurrentStage() == 0);
        assert(Blocked(dev,4,@{@"Mode":@2}));
    }
    // A blocked empty version query cannot interrupt preflight, authorization or transfer.
    Begin();
    DelayedHostVersion();
    assert([TIOOTA586BuildFeedReport(store,dir)[@"guard"][@"taggedHostReplies"] isEqual:@(TaggedCount())]);
    Reply(dev,2,@{@"BatteryLevel":@50}); Reply(dev,11,@{@"Result":@YES});
    assert(![TIOOTA586Status()[@"autoPreflightReady"] boolValue]);
    assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":query}, NULL));
    Finish(); assert(Authorize());
    DelayedHostVersion();
    assert(TIOOTA586ObserveCall(plugin, @"rayneonet_sendMessage",
            @{@"businessId":@9,@"deviceId":dev,@"payload":query}, NULL));
    assert(TIOOTA586CurrentStage() == 1);
    assert(TIOOTA586Cancel()); assert(TIOOTA586BeginFeedPreparation(NULL));
    // A valid preflight cannot survive a late state change before host start.
    Begin(); Finish(); assert(Authorize());
    CheckSavedGrant(store, YES);
    Reply(dev,2,@{@"BatteryLevel":@49}); assert(Blocked(dev,4,@{@"Mode":@2})); Denied();
    CheckSavedGrant(store, NO);
    Begin(); Finish(); assert(Authorize());
    assert(Blocked(dev,3,@{@"OtaSize":@1}));
    assert(Blocked(dev,4,@{@"Mode":@2})); Denied();
    Begin(); Finish(); assert(Authorize());
    TIOOTA586TestSetPreferences(@{@"test_ota_firmware_auto_update":@YES});
    assert(Blocked(dev,4,@{@"Mode":@2})); TIOOTA586TestSetPreferences(prefs); Denied();
    Begin(); Finish(); assert(Authorize());
    assert(Blocked(@"other",4,@{@"Mode":@2})); assert(Blocked(dev,4,@{@"Mode":@2})); Denied();
    Begin(); Finish(); assert(Authorize());
    Advance(900); assert(TIOOTA586CurrentStage() == 0); Denied();
    Begin(); Finish(); assert(Authorize()); assert(TIOOTA586CurrentStage() == 1);
    assert(!TIOOTA586BeginFeedPreparation(NULL)); assert(!Authorize());
    assert(TIOOTA586Cancel()); assert(![TIOOTA586FeedStatus()[@"armed"] boolValue]); Denied();
    assert(TIOOTA586BeginFeedPreparation(NULL)); Begin(); Finish();
    assert([[NSData data] writeToURL:TIOOTA586StoredArchiveURL(store) atomically:YES]); Denied();
    assert(TIOOTA586Cancel());
    assert(!TIOOTA586BeginFeedPreparation(NULL)); assert(![TIOOTA586FeedStatus()[@"armed"] boolValue]);
    TIOOTA586TestResetFeed(0);
    return 0;
} }
