#import "TIOOTA609Observer.h"
#include <assert.h>

static NSString *const Device = @"private-device-abcdef";
static NSString *const Other = @"private-device-123456";

static NSData *Frame(uint8_t type, NSDictionary *body) {
    uint8_t header[] = {8, 1, 16, type};
    NSMutableData *packet = [NSMutableData dataWithBytes:header length:sizeof header];
    if (body) {
        NSData *json = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
        assert(json.length < 128);
        const uint8_t field[] = {26, (uint8_t)json.length};
        [packet appendBytes:field length:sizeof field];
        [packet appendData:json];
    }
    return packet;
}

static BOOL Send(TIOOTA609Observer *observer, id plugin, NSString *device, id business,
                 NSData *frame, NSTimeInterval now, NSUUID **request) {
    return [observer blocksMethod:@"rayneonet_sendMessage"
                        arguments:@{@"businessId": business, @"deviceId": device, @"payload": frame}
                           plugin:plugin uptime:now request:request];
}

static NSDictionary *Event(id device, id business, NSData *frame) {
    NSMutableDictionary *message = [@{@"businessId": business, @"payload": frame} mutableCopy];
    message[@"deviceId"] = device;
    return @{@"eventType": @"messageReceived", @"message": message};
}

static NSDictionary *Row(TIOOTA609Observer *observer, NSUInteger type, NSTimeInterval now) {
    for (NSDictionary *row in [observer snapshotAt:now][@"reads"]) {
        if ([row[@"type"] isEqual:@(type)]) return row;
    }
    return nil;
}

static void MatchedReads(void) {
    TIOOTA609Observer *observer = [TIOOTA609Observer new];
    NSObject *plugin = [NSObject new];
    NSUUID *request;
    assert(!Send(observer, plugin, Device, @9, Frame(3, @{@"OtaSize": @11539869}), 1, &request) && request);
    [observer hostResult:@{@"success": @YES} request:request uptime:1.1];
    assert([Row(observer, 3, 1.2)[@"state"] isEqual:@"pending"]);
    assert(!Row(observer, 3, 1.2)[@"deviceReply"]);

    NSData *capacity = Frame(3, @{@"Result": @YES, @"unverifiedSize": @12345});
    assert(![observer observeEvent:Event(Device, @8, capacity) uptime:1.3]);
    assert([observer observeEvent:Event(nil, @9, capacity) uptime:1.4]);
    assert([observer observeEvent:Event(Other, @9, capacity) uptime:1.5]);
    assert([observer observeEvent:Event(Device, @9, Frame(3, @{@"Result": @1})) uptime:1.6]);
    assert(!Row(observer, 3, 1.6)[@"deviceReply"]);
    assert([observer observeEvent:Event(Device, @9, capacity) uptime:2]);
    assert([Row(observer, 3, 2)[@"deviceReply"] isEqual:@{@"Result": @YES}]);
    assert([Row(observer, 3, 2)[@"requestID"] isEqual:request.UUIDString]);
    assert([observer observeEvent:Event(Device, @9, Frame(3, @{@"Result": @NO})) uptime:2.1]);
    assert([Row(observer, 3, 2.1)[@"deviceReply"] isEqual:@{@"Result": @YES}]);

    assert(!Send(observer, plugin, Device, @9, Frame(2, nil), 3, &request) && request);
    NSMutableData *battery = [Frame(2, @{@"BatteryLevel": @89}) mutableCopy];
    const uint8_t suffix[] = {40, 0, 48, 0};
    [battery appendBytes:suffix length:sizeof suffix];
    assert([observer observeEvent:Event(Device, @9, battery) uptime:3.1]);
    assert(!Row(observer, 2, 3.1)[@"deviceReply"]);
    [observer hostResult:@YES request:request uptime:3.2];
    assert([Row(observer, 2, 3.2)[@"deviceReply"] isEqual:@{@"battery": @89}]);

    assert(!Send(observer, plugin, Device, @9, Frame(11, nil), 4, &request) && request);
    [observer hostResult:@YES request:request uptime:4];
    [observer observeEvent:Event(Device, @9, Frame(11, @{@"Result": @NO})) uptime:4.1];
    assert([Row(observer, 11, 4.1)[@"deviceReply"] isEqual:@{@"Result": @NO}]);

    assert(!Send(observer, plugin, Device, @9, Frame(1, nil), 5, &request) && request);
    [observer hostResult:@YES request:request uptime:5];
    [observer observeEvent:Event(Device, @9, Frame(1, @{@"OsVersion": @"Strix OS 1.0.8.22",
        @"OtaValidationState": @"idle", @"OtaValidationConfirmed": @YES, @"Serial": @"private-secret"})) uptime:5.1];
    NSDictionary *version = @{@"baseMatchesCandidate": @YES, @"validationIdle": @YES, @"confirmed": @YES};
    assert([Row(observer, 1, 5.1)[@"deviceReply"] isEqual:version]);
    NSDictionary *report = [observer snapshotAt:5.2];
    assert([report[@"deviceSuffix"] isEqual:@"abcdef"] && [report[@"unassociatedReplies"] isEqual:@3]);
    assert([report[@"unknownFrames"] isEqual:@1] && [report[@"reads"] count] == 4);
    assert([report[@"transferSent"] isEqual:@NO] && [report[@"authorizedForInstall"] isEqual:@NO]);
    NSString *encoded = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:report options:0 error:nil]
                                              encoding:NSUTF8StringEncoding];
    assert(![encoded containsString:Device] && ![encoded containsString:@"private-secret"] &&
           ![encoded containsString:@"unverifiedSize"]);
}

static void GateAndFailures(void) {
    TIOOTA609Observer *observer = [TIOOTA609Observer new];
    NSObject *plugin = [NSObject new];
    NSUUID *request;
    for (uint8_t type = 4; type <= 10; type++) {
        assert(Send(observer, plugin, Device, @9, Frame(type, nil), 1, &request) && !request);
    }
    assert(Send(observer, plugin, Device, @9, Frame(3, @{@"OtaSize": @11539868}), 1, &request));
    assert(Send(observer, plugin, Device, @9, Frame(3, @{@"OtaSize": @11539869.5}), 1, &request));
    assert(Send(observer, plugin, Device, @9.5, Frame(1, nil), 1, &request));
    assert(Send(observer, plugin, @"", @9, Frame(1, nil), 1, &request));
    assert([observer blocksMethod:@"rayneonet_sendFile" arguments:nil plugin:plugin uptime:1 request:&request]);
    assert(!Send(observer, plugin, Device, @22, Frame(4, nil), 1, &request) && !request);
    assert(![[observer snapshotAt:1][@"reads"] count]);

    assert(!Send(observer, plugin, Device, @9, Frame(2, nil), 2, &request) && request);
    [observer observeEvent:Event(Device, @9, Frame(2, @{@"BatteryLevel": @89})) uptime:2.5];
    [observer hostResult:@NO request:request uptime:2.6];
    assert([Row(observer, 2, 2.6)[@"state"] isEqual:@"hostUnconfirmed"]);
    assert(!Row(observer, 2, 2.6)[@"deviceReply"]);

    assert(!Send(observer, plugin, Device, @9, Frame(1, nil), 3, &request) && request);
    [observer hostResult:@YES request:request uptime:3.1];
    [observer observeEvent:Event(Device, @9, Frame(4, @{@"Result": @YES})) uptime:3.2];
    [observer observeEvent:Event(Device, @9, Frame(1, @{@"OsVersion": @"unknown"}))
                       uptime:3 + TIOOTA609ReplyWindow];
    assert([Row(observer, 1, 10)[@"state"] isEqual:@"timedOut"]);
    assert(!Send(observer, plugin, Device, @9, Frame(1, nil), 10, &request) && !request);
    assert([Row(observer, 1, 10)[@"state"] isEqual:@"timedOut"]);

    assert(!Send(observer, plugin, Device, @9, Frame(11, nil), 11, &request) && request);
    assert(!Send(observer, plugin, Device, @9, Frame(11, nil), 12, &request) && !request);
    [observer observeEvent:Event(Device, @9, Frame(11, @{@"Result": @YES})) uptime:13];
    assert([Row(observer, 11, 13)[@"state"] isEqual:@"ambiguous"]);
}

static void Sessions(void) {
    TIOOTA609Observer *observer = [TIOOTA609Observer new];
    NSObject *plugin = [NSObject new];
    NSData *query = Frame(2, nil);
    NSData *answer = Frame(2, @{@"BatteryLevel": @89});
    NSUUID *request;
    assert(!Send(observer, plugin, Device, @9, query, 1, &request) && request);
    NSUUID *stale = request;
    NSString *firstSession = [observer snapshotAt:1][@"sessionID"];
    assert(([observer observeEvent:@{@"eventType": @"bleStateChange", @"newState": @"disconnected",
                                    @"device": @{@"id": Device}} uptime:1.1]));
    assert([Row(observer, 2, 1.1)[@"state"] isEqual:@"disconnected"]);
    [observer observeEvent:Event(Device, @9, answer) uptime:1.2];
    assert(!Row(observer, 2, 1.2)[@"deviceReply"]);
    assert(!Send(observer, plugin, Other, @9, query, 2, &request) && request);
    assert(![[observer snapshotAt:2][@"sessionID"] isEqual:firstSession]);
    [observer hostResult:@YES request:stale uptime:2.1];
    [observer observeEvent:Event(Device, @9, answer) uptime:2.2];
    assert([Row(observer, 2, 2.2)[@"hostResult"] isEqual:@"pending"]);
    [observer hostResult:@YES request:request uptime:2.3];
    [observer observeEvent:Event(Other, @9, answer) uptime:2.4];
    assert([Row(observer, 2, 2.4)[@"state"] isEqual:@"matched"]);
    assert(!Send(observer, plugin, Device, @9, query, 3, &request) && !request);
    [observer observeEvent:Event(Device, @9, answer) uptime:3.1];
    assert(!Row(observer, 2, 3.1));
}

int main(void) {
    @autoreleasepool {
        MatchedReads();
        GateAndFailures();
        Sessions();
        puts("OTA609 observation and fault paths passed");
    }
}
