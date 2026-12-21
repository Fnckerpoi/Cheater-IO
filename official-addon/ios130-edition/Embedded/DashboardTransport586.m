#import "DashboardTransport586.h"
#import <objc/message.h>

#if defined(CHEATER_OTA586)
#import "ExperimentalOTAFlash586.h"
#if TARGET_OS_IPHONE
#import "TurboAssistant-Swift.h"
#else
// The standalone macOS fixture injects this encoder and both OTA functions.
@interface TIODashboard586Query : NSObject
+ (NSData *)frame:(uint32_t)sequence;
@end
#endif

@interface TIODashboard586Route : NSObject
@property (nonatomic, weak) id plugin;
@property (nonatomic, copy) NSString *device;
@property (nonatomic, strong) NSUUID *token;
@property (nonatomic) NSUInteger epoch;
@property (nonatomic) BOOL inbound;
@property (nonatomic, copy) NSDictionary *shape;
@end
@implementation TIODashboard586Route
@end

static void (^ReceiveBlock)(NSString *, NSUUID *, NSData *);
static void (^InvalidateBlock)(NSUUID *);
static TIODashboard586Route *Route;
static BOOL Dispatching;

BOOL TIODashboard586Dispatching(void) {
    @synchronized (TIOOTA586TransactionLock()) { return Dispatching; }
}

static NSString *ValidDevice(id value) {
    if (![value isKindOfClass:NSString.class]) return nil;
    NSString *device = value;
    return device.length && device.length <= 200 ? [device copy] : nil;
}

static BOOL DashboardBusiness(id value) {
    return [value isKindOfClass:NSNumber.class] && [value isEqualToNumber:@15];
}

static NSData *FrameBytes(id raw) {
    @try {
        id data = [raw isKindOfClass:NSData.class] ? raw : [raw valueForKey:@"data"];
        if ([data isKindOfClass:NSData.class] && [data length] && [data length] <= 8192) return [data copy];
    } @catch (NSException *ignored) {}
    return nil;
}

// Called under the route lock. Never call out to the host, OTA or Swift here.
static void Retire(void) {
    NSUUID *old = Route.token;
    Route = nil;
    void (^invalidate)(NSUUID *) = InvalidateBlock;
    if (old && invalidate) dispatch_async(dispatch_get_main_queue(), ^{ invalidate(old); });
}

// An unidentified disconnect must still invalidate the current connection.
static void RetireDevice(NSString *device) {
    @synchronized (TIODashboard586Route.class) {
        if (!device || [Route.device isEqualToString:device]) Retire();
    }
}

static TIODashboard586Route *Current(NSString *device) {
    device = ValidDevice(device);
    if (!device) return nil;
    TIODashboard586Route *candidate;
    @synchronized (TIODashboard586Route.class) { candidate = Route; }
    if (!candidate || ![candidate.device isEqualToString:device]) return nil;
    BOOL usable = candidate.plugin && !TIOOTA586DashboardBlocked() && candidate.epoch == TIOOTA586DashboardEpoch();
    @synchronized (TIODashboard586Route.class) {
        if (Route != candidate) return nil;
        if (!usable) Retire();
        return Route;
    }
}

BOOL TIODashboard586Enabled(void) { return YES; }

void TIODashboard586SetHandlers(void (^receive)(NSString *, NSUUID *, NSData *),
                                void (^invalidate)(NSUUID *)) {
    @synchronized (TIODashboard586Route.class) {
        if (ReceiveBlock || InvalidateBlock) Retire();
        ReceiveBlock = [receive copy];
        InvalidateBlock = [invalidate copy];
    }
}

void TIODashboard586ObserveCall(id plugin, NSString *method, NSDictionary *arguments) {
    if (![method isKindOfClass:NSString.class]) return;
    NSString *name = method.lowercaseString;
    if ([name containsString:@"disconnect"] || [name containsString:@"unbind"] || [name containsString:@"unpair"]) {
        RetireDevice([arguments isKindOfClass:NSDictionary.class] ? ValidDevice(arguments[@"deviceId"]) : nil);
        return;
    }
    if (![method isEqualToString:@"rayneonet_sendMessage"] || ![arguments isKindOfClass:NSDictionary.class] ||
        !DashboardBusiness(arguments[@"businessId"])) return;
    NSString *device = ValidDevice(arguments[@"deviceId"]);
    NSUInteger epoch = TIOOTA586DashboardEpoch();
    BOOL usable = device && [plugin respondsToSelector:NSSelectorFromString(@"handleMethodCall:result:")] &&
                  !TIOOTA586DashboardBlocked() && epoch == TIOOTA586DashboardEpoch();
    @synchronized (TIODashboard586Route.class) {
        if (usable && Route.plugin == plugin && [Route.device isEqualToString:device] && Route.epoch == epoch) return;
        Retire();
        if (!usable) return;
        Route = [TIODashboard586Route new];
        Route.plugin = plugin;
        Route.device = device;
        Route.epoch = epoch;
        Route.token = NSUUID.UUID;
    }
}

void TIODashboard586ObserveEvent(NSDictionary *event) {
    if (![event isKindOfClass:NSDictionary.class]) return;
    NSString *type = event[@"eventType"];
    if ([type isEqual:@"bleStateChange"]) {
        NSDictionary *info = event[@"device"];
        NSString *device = [info isKindOfClass:NSDictionary.class] ? ValidDevice(info[@"id"]) : nil;
        id state = event[@"newState"];
        if (![@[@"disconnected", @"connectFail", @"interrupted", @"connectTimeOut", @"authFailed",
                @"authInterrupt", @"clientReady"] containsObject:state]) return;
        RetireDevice(device);
        return;
    }
    if (![type isEqual:@"messageReceived"]) return;
    NSDictionary *message = event[@"message"];
    if (![message isKindOfClass:NSDictionary.class] || !DashboardBusiness(message[@"businessId"])) return;
    NSString *device = ValidDevice(message[@"deviceId"]);
    TIODashboard586Route *route = Current(device);
    if (!route) return;
    NSData *payload = FrameBytes(message[@"payload"]);
    if (!payload) return;
    void (^deliver)(NSString *, NSUUID *, NSData *);
    @synchronized (TIODashboard586Route.class) {
        if (Route != route) return;
        route.inbound = YES;
        deliver = ReceiveBlock;
    }
    if (!deliver) return;
    NSUUID *token = route.token;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([TIODashboard586CurrentRoute(device) isEqual:token]) deliver(device, token, payload);
    });
}

BOOL TIODashboard586RecordShape(NSUUID *token, NSDictionary *fields) {
    NSMutableDictionary *summary = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"value", @"version", @"code", @"payload", @"data", @"flag", @"widgets", @"rows"]) {
        NSNumber *field = fields[key];
        NSUInteger limit = [@[@"value", @"version", @"code"] containsObject:key] ? 3 : 1;
        if (![field isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)field) == CFBooleanGetTypeID() ||
            CFNumberIsFloatType((__bridge CFNumberRef)field) || field.unsignedIntegerValue > limit) return NO;
        summary[key] = @(field.unsignedIntegerValue);
    }
    @synchronized (TIODashboard586Route.class) {
        if (!Route.inbound || ![Route.token isEqual:token] || [Route.shape isEqual:summary]) return NO;
        Route.shape = summary;
        return YES;
    }
}

NSDictionary *TIODashboard586Shape(NSUUID *token) {
    @synchronized (TIODashboard586Route.class) {
        return [Route.token isEqual:token] && Route.shape ? Route.shape : @{};
    }
}

NSUUID *TIODashboard586CurrentRoute(NSString *device) { return Current(device).token; }

NSUUID *TIODashboard586ProbeRoute(BOOL requireInbound, NSString **device) {
    *device = nil;
    NSString *target;
    @synchronized (TIODashboard586Route.class) { target = Route.device; }
    TIODashboard586Route *route = Current(target);
    @synchronized (TIODashboard586Route.class) {
        if (!route || Route != route || (requireInbound && !route.inbound)) return nil;
        *device = route.device;
        return route.token;
    }
}

BOOL TIODashboard586SendQuery(uint32_t sequence, NSString *device, NSUUID *token, void (^done)(BOOL)) {
    if (!NSThread.isMainThread || !sequence || !done) return NO;
    TIODashboard586Route *route = Current(device);
    id plugin = route.plugin;
    if (!plugin || ![route.token isEqual:token]) return NO;
    BOOL reserved = NO;
    __block BOOL finished = NO;
    @try {
        Class typed = NSClassFromString(@"FlutterStandardTypedData"), method = NSClassFromString(@"FlutterMethodCall");
        SEL wrap = NSSelectorFromString(@"typedDataWithBytes:"), make = NSSelectorFromString(@"methodCallWithMethodName:arguments:");
        if (![typed respondsToSelector:wrap] || ![method respondsToSelector:make]) return NO;
        NSData *payload = [TIODashboard586Query frame:sequence];
        if (!payload.length || payload.length > 8192) return NO;
        id wrapped = ((id (*)(id, SEL, id))objc_msgSend)(typed, wrap, payload);
        if (!wrapped) return NO;
        id call = ((id (*)(id, SEL, id, id))objc_msgSend)(method, make, @"rayneonet_sendMessage",
            @{@"businessId": @15, @"deviceId": route.device, @"payload": wrapped});
        if (!call) return NO;
        @synchronized (TIOOTA586TransactionLock()) {
            if (Dispatching) return NO;
            BOOL usable = !TIOOTA586DashboardBlocked() && route.epoch == TIOOTA586DashboardEpoch();
            @synchronized (TIODashboard586Route.class) {
                if (Route != route) return NO;
                if (!usable) { Retire(); return NO; }
                Dispatching = reserved = YES;
            }
        }

        // Flutter may reenter ObserveCall, switch routes or finish on another queue.
        ((void (*)(id, SEL, id, void (^)(id)))objc_msgSend)(plugin, NSSelectorFromString(@"handleMethodCall:result:"), call, ^(id result) {
            id success = [result isKindOfClass:NSDictionary.class] ? result[@"success"] : result;
            BOOL accepted = success == (__bridge id)kCFBooleanTrue;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (finished) return;
                finished = YES;
                done(accepted && Current(route.device) == route);
            });
        });
        return YES;
    } @catch (NSException *ignored) {
        finished = YES;
        return NO;
    } @finally {
        if (reserved) {
            @synchronized (TIOOTA586TransactionLock()) { Dispatching = NO; }
        }
    }
}

#else
BOOL TIODashboard586Enabled(void) { return NO; }
BOOL TIODashboard586RecordShape(NSUUID *token, NSDictionary *fields) { return NO; }
NSDictionary *TIODashboard586Shape(NSUUID *token) { return @{}; }
BOOL TIODashboard586Dispatching(void) { return NO; }
void TIODashboard586SetHandlers(void (^receive)(NSString *, NSUUID *, NSData *), void (^invalidate)(NSUUID *)) {}
void TIODashboard586ObserveCall(id plugin, NSString *method, NSDictionary *arguments) {}
void TIODashboard586ObserveEvent(NSDictionary *event) {}
NSUUID *TIODashboard586CurrentRoute(NSString *device) { return nil; }
NSUUID *TIODashboard586ProbeRoute(BOOL requireInbound, NSString **device) { *device = nil; return nil; }
BOOL TIODashboard586SendQuery(uint32_t sequence, NSString *device, NSUUID *route, void (^done)(BOOL)) { return NO; }
#endif
