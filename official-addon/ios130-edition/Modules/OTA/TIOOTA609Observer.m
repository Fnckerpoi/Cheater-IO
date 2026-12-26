#import "TIOOTA609Observer.h"
#import "TIOOTAFrameCodec.h"
#import "../../Compatibility/609/TIOOTA609Compatibility.h"

const NSTimeInterval TIOOTA609ReplyWindow = 6;

@interface TIOOTA609Read : NSObject
@property NSUUID *token;
@property NSNumber *type;
@property NSTimeInterval deadline;
@property NSString *state;
@property NSString *hostResult;
@property NSDictionary *reply;
@end
@implementation TIOOTA609Read
@end

static BOOL IsBoolean(id value) {
    return [value isKindOfClass:NSNumber.class] &&
        CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

static BOOL IsInteger(id value) {
    return [value isKindOfClass:NSNumber.class] && !IsBoolean(value) &&
        !CFNumberIsFloatType((__bridge CFNumberRef)value);
}

static NSString *DeviceID(id value) {
    if (![value isKindOfClass:NSString.class] || ![value length] || [value length] > 200) return nil;
    return value;
}

static NSString *DeviceSuffix(NSString *device) {
    if (device.length <= 6) return @"";
    NSString *suffix = [[device substringFromIndex:device.length - 6] lowercaseString];
    NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"];
    return [suffix rangeOfCharacterFromSet:hex.invertedSet].location == NSNotFound ? suffix : @"";
}

static BOOL ReadType(NSNumber *type) {
    return [@[@1, @2, @3, @11] containsObject:type ?: @0];
}

static BOOL ReadRequest(NSDictionary *frame) {
    NSNumber *type = frame[@"type"];
    NSDictionary *body = frame[@"json"];
    if (!ReadType(type) || [frame[@"binary"] length] || ![body isKindOfClass:NSDictionary.class]) return NO;
    if (![type isEqual:@3]) return body.count == 0;
    id size = body[@"OtaSize"];
    return body.count == 1 && IsInteger(size) && [size isEqual:@(TIOOTA609CandidateBytes())];
}

static NSDictionary *ReadReply(NSDictionary *frame) {
    NSNumber *type = frame[@"type"];
    NSDictionary *body = frame[@"json"];
    if (!ReadType(type) || [frame[@"binary"] length] || ![body isKindOfClass:NSDictionary.class]) return nil;
    if ([type isEqual:@1]) {
        id version = body[@"OsVersion"];
        if (![version isKindOfClass:NSString.class] || ![version length] || [version length] > 128) return nil;
        NSString *base = [@"Strix OS " stringByAppendingString:TIOOTA609BaseLabel()];
        NSMutableDictionary *reply = [@{@"baseMatchesCandidate": @([version isEqual:base])} mutableCopy];
        if ([body[@"OtaValidationState"] isEqual:@"idle"]) reply[@"validationIdle"] = @YES;
        if (IsBoolean(body[@"OtaValidationConfirmed"])) reply[@"confirmed"] = body[@"OtaValidationConfirmed"];
        return [reply copy];
    }
    if ([type isEqual:@2]) {
        id battery = body[@"BatteryLevel"];
        if (!IsInteger(battery) || [battery compare:@0] == NSOrderedAscending ||
            [battery compare:@100] == NSOrderedDescending) return nil;
        return @{@"battery": battery};
    }
    id result = body[@"Result"];
    return IsBoolean(result) ? @{@"Result": result} : nil;
}

@implementation TIOOTA609Observer {
    NSString *_device;
    __weak id _plugin;
    NSUUID *_session;
    NSDate *_startedAt;
    NSString *_state;
    NSMutableDictionary<NSNumber *, TIOOTA609Read *> *_reads;
    NSMutableDictionary<NSString *, NSMutableSet<NSNumber *> *> *_seenReads;
    NSUInteger _blocked, _unknown, _unassociated;
}

- (instancetype)init {
    if ((self = [super init])) {
        _reads = [NSMutableDictionary new];
        _seenReads = [NSMutableDictionary new];
        _state = @"waitingForDevice";
    }
    return self;
}

- (void)expireAt:(NSTimeInterval)now {
    for (TIOOTA609Read *read in _reads.allValues) {
        if ([read.state isEqual:@"pending"] && now >= read.deadline) {
            read.state = @"timedOut";
            read.reply = nil;
        }
    }
}

- (void)endSession:(NSString *)reason {
    for (TIOOTA609Read *read in _reads.allValues) {
        if ([read.state isEqual:@"pending"]) {
            read.state = reason;
            read.reply = nil;
        }
    }
    _state = reason;
    _plugin = nil;
}

- (BOOL)blocksMethod:(NSString *)method arguments:(NSDictionary *)arguments plugin:(id)plugin
              uptime:(NSTimeInterval)now request:(NSUUID **)request {
    *request = nil;
    @synchronized (self) {
        NSString *lower = method.lowercaseString;
        if (![lower hasPrefix:@"rayneonet_"]) return NO;
        [self expireAt:now];
        NSString *device = DeviceID(arguments[@"deviceId"]);
        if ([lower containsString:@"disconnect"] || [lower containsString:@"unbind"] ||
            [lower containsString:@"unpair"]) {
            if (!device || [device isEqual:_device]) [self endSession:@"disconnected"];
            return NO;
        }
        if (![method isEqual:@"rayneonet_sendMessage"]) {
            BOOL blocked = [lower containsString:@"sendfile"] || [lower containsString:@"ota"] ||
                [lower containsString:@"upgrade"];
            if (blocked) _blocked++;
            return blocked;
        }
        id business = arguments[@"businessId"];
        if (IsInteger(business) && ![business isEqual:@9]) return NO;
        NSDictionary *frame = TIOOTADecodeFrame(arguments[@"payload"], YES);
        if (!IsInteger(business) || !device || !plugin || !ReadRequest(frame)) {
            _blocked++;
            return YES;
        }
        if (![_state isEqual:@"observing"] || ![device isEqual:_device] || plugin != _plugin) {
            [self endSession:@"routeChanged"];
            _device = [device copy];
            _plugin = plugin;
            _session = NSUUID.UUID;
            _startedAt = NSDate.date;
            _state = @"observing";
            [_reads removeAllObjects];
        }
        NSNumber *type = frame[@"type"];
        NSMutableSet *seen = _seenReads[device];
        if (!seen && _seenReads.count < 16) {
            seen = [NSMutableSet new];
            _seenReads[device] = seen;
        }
        if (!seen || [seen containsObject:type]) {
            // There is no verified wire request ID. A repeat can make both replies ambiguous.
            TIOOTA609Read *earlier = _reads[type];
            if ([earlier.state isEqual:@"pending"]) {
                earlier.state = @"ambiguous";
                earlier.reply = nil;
            }
            _unassociated++;
            return NO;
        }
        [seen addObject:type];
        TIOOTA609Read *read = [TIOOTA609Read new];
        read.token = NSUUID.UUID;
        read.type = type;
        read.deadline = now + TIOOTA609ReplyWindow;
        read.state = @"pending";
        read.hostResult = @"pending";
        _reads[type] = read;
        *request = read.token;
        return NO;
    }
}

- (void)hostResult:(id)result request:(NSUUID *)request uptime:(NSTimeInterval)now {
    @synchronized (self) {
        [self expireAt:now];
        for (TIOOTA609Read *read in _reads.allValues) {
            if (![read.token isEqual:request] || ![read.state isEqual:@"pending"] ||
                ![read.hostResult isEqual:@"pending"]) continue;
            id success = [result isKindOfClass:NSDictionary.class] ? result[@"success"] : result;
            if (!IsBoolean(success) || ![success boolValue]) {
                read.hostResult = IsBoolean(success) ? @"rejected" : @"unknown";
                read.state = @"hostUnconfirmed";
                read.reply = nil;
            } else {
                read.hostResult = @"accepted";
                if (read.reply) read.state = @"matched";
            }
            break;
        }
    }
}

- (BOOL)observeEvent:(NSDictionary *)event uptime:(NSTimeInterval)now {
    @synchronized (self) {
        if ([event[@"eventType"] isEqual:@"bleStateChange"]) {
            id peer = event[@"device"];
            NSString *device = [peer isKindOfClass:NSDictionary.class] ? DeviceID(peer[@"id"]) : nil;
            id state = event[@"newState"];
            if (![_state isEqual:@"observing"] || !device || ![state isKindOfClass:NSString.class]) return NO;
            BOOL ready = [state isEqual:@"clientReady"];
            BOOL sameDevice = [device isEqual:_device];
            if (ready == sameDevice) return NO;
            [self endSession:ready ? @"routeChanged" : @"disconnected"];
            return YES;
        }
        if (![event[@"eventType"] isEqual:@"messageReceived"]) return NO;
        id message = event[@"message"];
        if (![message isKindOfClass:NSDictionary.class] || !IsInteger(message[@"businessId"]) ||
            ![message[@"businessId"] isEqual:@9]) return NO;
        [self expireAt:now];
        NSDictionary *frame = TIOOTADecodeFrame(message[@"payload"], YES);
        NSDictionary *reply = ReadReply(frame);
        if (!reply) {
            _unknown++;
            return YES;
        }
        TIOOTA609Read *read = _reads[frame[@"type"]];
        if (!_plugin || ![DeviceID(message[@"deviceId"]) isEqual:_device] ||
            ![read.state isEqual:@"pending"] || read.reply) {
            _unassociated++;
            return YES;
        }
        read.reply = reply;
        if ([read.hostResult isEqual:@"accepted"]) read.state = @"matched";
        return YES;
    }
}

- (NSDictionary *)snapshotAt:(NSTimeInterval)now {
    @synchronized (self) {
        [self expireAt:now];
        NSMutableArray *reads = [NSMutableArray new];
        for (NSNumber *type in [_reads.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            TIOOTA609Read *read = _reads[type];
            NSMutableDictionary *row = [@{@"type": type, @"requestID": read.token.UUIDString,
                @"hostResult": read.hostResult, @"state": read.state} mutableCopy];
            if ([type isEqual:@3]) row[@"otaSize"] = @(TIOOTA609CandidateBytes());
            if ([read.state isEqual:@"matched"]) row[@"deviceReply"] = read.reply;
            [reads addObject:[row copy]];
        }
        return @{@"schema": @"ota609-observation-v1", @"sessionID": _session.UUIDString ?: @"",
            @"startedAt": _startedAt ? @(_startedAt.timeIntervalSince1970) : NSNull.null,
            @"deviceSuffix": DeviceSuffix(_device), @"candidateSHA256": TIOOTA609CandidateSHA256(),
            @"hostAuditSHA256": @"2abc3d3b68a6f853c8fc428b6d89489b17c37b387900decb4fff39d8f005c880",
            @"hostAppFrameworkSHA256": @"8b59a005631ccc3616819eacd7a066ddf0063be860308e310019ae3378352afd",
            @"state": _state, @"reads": [reads copy], @"blockedCalls": @(_blocked),
            @"unknownFrames": @(_unknown), @"unassociatedReplies": @(_unassociated),
            @"transferSent": @NO, @"authorizedForInstall": @NO};
    }
}
@end
