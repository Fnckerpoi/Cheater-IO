#import "DashboardTransport586.h"
#include <assert.h>

#if TARGET_OS_IPHONE
#error "Offline dashboard fixture must only run on macOS"
#endif

static NSData *Frame(NSUInteger n) { return [NSMutableData dataWithLength:n]; }

static void Bind(id plugin, NSString *device) {
    TIODashboard586ObserveCall(plugin, @"rayneonet_sendMessage", @{@"businessId": @15, @"deviceId": device});
}

static void Receipt(NSNumber *business, NSString *device, id payload) {
    TIODashboard586ObserveEvent(@{@"eventType": @"messageReceived", @"message":
        @{@"businessId": business, @"deviceId": device, @"payload": payload}});
}

#if defined(CHEATER_OTA586)
id TIOOTA586TransactionLock(void) { return NSObject.class; }
static void Background(dispatch_block_t work) {
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        work();
        dispatch_semaphore_signal(ready);
    });
    assert(dispatch_semaphore_wait(ready, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC)) == 0);
}
static BOOL Blocked;
static NSUInteger Epoch;
BOOL TIOOTA586DashboardBlocked(void) { return Blocked; }
NSUInteger TIOOTA586DashboardEpoch(void) { return Epoch; }

@interface TIODashboard586Query : NSObject
+ (NSData *)frame:(uint32_t)sequence;
@end
@implementation TIODashboard586Query
+ (NSData *)frame:(uint32_t)sequence { return [NSData dataWithBytes:&sequence length:sizeof(sequence)]; }
@end

#if defined(TEST_FLUTTER)
@interface FlutterStandardTypedData : NSObject
@end
@implementation FlutterStandardTypedData
+ (id)typedDataWithBytes:(NSData *)bytes { return @{@"data": bytes}; }
@end
@interface FlutterMethodCall : NSObject
@end
@implementation FlutterMethodCall
+ (id)methodCallWithMethodName:(NSString *)name arguments:(NSDictionary *)args {
    assert([name isEqual:@"rayneonet_sendMessage"]);
    return args;
}
@end
#endif

@interface TestPlugin : NSObject
@property (nonatomic) int sends;
@property (nonatomic) BOOL throwsAfterReply;
@property (nonatomic, copy) void (^reply)(id);
@end
@implementation TestPlugin
- (void)handleMethodCall:(NSDictionary *)args result:(void (^)(id))reply {
    assert([args[@"businessId"] isEqual:@15] && [args[@"deviceId"] isEqual:@"A"]);
    assert([args[@"payload"][@"data"] isEqual:[TIODashboard586Query frame:7]]);
    // The real bridge also sees the outgoing call. Check from another queue
    // that a host waiting for route lookup does not deadlock.
    Background(^{
        assert(TIODashboard586Dispatching());
        assert(TIODashboard586CurrentRoute(@"A"));
    });
    if (self.throwsAfterReply) {
        reply(@YES);
        [NSException raise:NSInternalInconsistencyException format:@"fixture"];
    }
    Bind(self, @"A");
    self.sends++;
    self.reply = reply;
}
@end

static void Drain(void) {
    __block BOOL reached = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ reached = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (!reached && deadline.timeIntervalSinceNow > 0) {
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    assert(reached);
}

static void State(NSString *device, NSString *state) {
    TIODashboard586ObserveEvent(@{@"eventType": @"bleStateChange", @"device": @{@"id": device}, @"newState": state});
}

#if defined(TEST_FLUTTER)
static void CheckHost(TestPlugin *plugin, id result, BOOL expected, void (^change)(void)) {
    NSUUID *route = TIODashboard586CurrentRoute(@"A");
    int previous = plugin.sends;
    __block int completions = 0;
    assert(TIODashboard586SendQuery(7, @"A", route, ^(BOOL ok) {
        assert(NSThread.isMainThread && ok == expected);
        completions++;
    }));
    assert(!TIODashboard586Dispatching());
    assert(plugin.sends == previous + 1);
    plugin.reply(result);
    plugin.reply(@YES);
    if (change) change();
    Drain();
    assert(completions == 1);
}
#endif
#endif

int main(void) {
    @autoreleasepool {
        assert(!TIODashboard586Dispatching());
        NSString *device = nil;
        __block int deliveries = 0;
        __block NSUUID *invalidated;
        TIODashboard586SetHandlers(^(NSString *device, NSUUID *route, NSData *payload) {
            assert(NSThread.isMainThread);
            assert([TIODashboard586CurrentRoute(device) isEqual:route]);
            assert([device isEqual:@"A"] && payload.length == 9);
            deliveries++;
        }, ^(NSUUID *token) {
            assert(NSThread.isMainThread);
            invalidated = token;
        });
        void (^unexpected)(BOOL) = ^(BOOL ok) { assert(0); };
#if defined(CHEATER_OTA586)
        assert(TIODashboard586Enabled());
        TestPlugin *first = [TestPlugin new], *second = [TestPlugin new];
        TIODashboard586ObserveCall(first, @"rayneonet_sendMessage", @{@"businessId": @9, @"deviceId": @"A"});
        Receipt(@15, @"A", Frame(9));
        assert(!TIODashboard586ProbeRoute(NO, &device) && !device);
        Bind(nil, @"A");
        Receipt(@15, @"A", Frame(9));
        assert(!TIODashboard586CurrentRoute(@"A") && !deliveries);
        Bind(first, @"A");
        NSUUID *original = TIODashboard586CurrentRoute(@"A");
        assert([TIODashboard586ProbeRoute(NO, &device) isEqual:original] && [device isEqual:@"A"]);
        Receipt(@15, @"B", Frame(9));
        Receipt(@9, @"A", Frame(9));
        Receipt(@15, @"A", Frame(0));
        assert(!TIODashboard586ProbeRoute(YES, &device) && !device);
        Receipt(@15, @"A", Frame(9));
        Background(^{
            NSMutableData *bytes = [NSMutableData dataWithLength:9];
            Receipt(@15, @"A", @{@"data": bytes});
            bytes.length = 0;
        });
        assert([TIODashboard586ProbeRoute(YES, &device) isEqual:original] && [device isEqual:@"A"]);
        NSDictionary *shape = @{@"value":@0,@"version":@1,@"code":@2,@"payload":@1,
                                @"data":@1,@"flag":@0,@"widgets":@1,@"rows":@0,@"private":@"ignored"};
        assert(!TIODashboard586RecordShape(original,@{}));
        assert(TIODashboard586RecordShape(original,shape));
        assert(!TIODashboard586RecordShape(original,shape));
        assert(TIODashboard586Shape(original).count == 8 && !TIODashboard586Shape(original)[@"private"]);
        NSMutableDictionary *badShape = [shape mutableCopy]; badShape[@"code"] = @999;
        assert(!TIODashboard586RecordShape(original,badShape));
        for (NSNumber *invalid in @[@YES,@0.5,@2,@(-1)]) {
            badShape = [shape mutableCopy]; badShape[@"rows"] = invalid;
            assert(!TIODashboard586RecordShape(original,badShape));
        }
        assert(!deliveries);
        Drain();
        Receipt(@15, @"B", Frame(9));
        Receipt(@9, @"A", Frame(9));
        Receipt(@15.5, @"A", Frame(9));
        Receipt(@15, @"", Frame(9));
        Receipt(@15, [@"" stringByPaddingToLength:201 withString:@"x" startingAtIndex:0], Frame(9));
        Receipt(@15, @"A", Frame(0));
        Receipt(@15, @"A", Frame(8193));
        Receipt(@15, @"A", @"not-data");
        TIODashboard586ObserveEvent(@{@"eventType": @"messageReceived", @"message": @"not-dict"});
        State(@"B", @"disconnected");
        TIODashboard586ObserveCall(second, @"rayneonet_sendFile", @{@"businessId": @15, @"deviceId": @"B"});
        TIODashboard586ObserveCall(second, @"rayneonet_sendMessage", @{@"businessId": @9, @"deviceId": @"B"});
        Drain();
        assert(deliveries == 2 && [TIODashboard586CurrentRoute(@"A") isEqual:original]);
        assert(!TIODashboard586SendQuery(7, @"B", original, unexpected));
        assert(!TIODashboard586SendQuery(0, @"A", original, unexpected));
        Bind(first, @"B");
        assert(!TIODashboard586Shape(original).count && !TIODashboard586RecordShape(original,shape));
        assert(!TIODashboard586ProbeRoute(YES, &device) && !device);
        assert(TIODashboard586ProbeRoute(NO, &device) && [device isEqual:@"B"]);
        Receipt(@15, @"A", Frame(9));
        assert(!TIODashboard586CurrentRoute(@"A") && TIODashboard586CurrentRoute(@"B") && deliveries == 2);
        Drain();
        assert([invalidated isEqual:original]);
        Bind(first, @"A");
        NSUUID *old = TIODashboard586CurrentRoute(@"A");
        Bind(second, @"A");
        assert(![old isEqual:TIODashboard586CurrentRoute(@"A")]);
        assert(!TIODashboard586SendQuery(7, @"A", old, unexpected));
        for (NSString *state in @[@"disconnected", @"clientReady", @"authFailed"]) {
            Bind(second, @"A");
            State(@"A", state);
            Receipt(@15, @"A", Frame(9));
            assert(!TIODashboard586CurrentRoute(@"A") && deliveries == 2);
        }
        Bind(second, @"A");
        TIODashboard586ObserveCall(second, @"rayneonet_unpair", @{});
        assert(!TIODashboard586CurrentRoute(@"A"));
        @autoreleasepool {
            TestPlugin *temporary = [TestPlugin new];
            Bind(temporary, @"A");
            assert(TIODashboard586CurrentRoute(@"A"));
        }
        assert(!TIODashboard586CurrentRoute(@"A"));
        Bind(second, @"A");
        Epoch++;
        assert(!TIODashboard586ProbeRoute(NO, &device) && !device);
        assert(!TIODashboard586CurrentRoute(@"A"));
        Bind(second, @"A");
        old = TIODashboard586CurrentRoute(@"A");
        Blocked = YES;
        assert(!TIODashboard586ProbeRoute(NO, &device) && !device);
        assert(!TIODashboard586SendQuery(7, @"A", old, unexpected));
        Bind(first, @"A");
        Blocked = NO;
        assert(!TIODashboard586CurrentRoute(@"A"));
        Bind(second, @"A");
        old = TIODashboard586CurrentRoute(@"A");
        Background(^{
            Receipt(@15, @"A", Frame(9));
            State(@"A", @"disconnected");
        });
        assert(!TIODashboard586CurrentRoute(@"A"));
        Bind(second, @"A");
        Drain();
        assert(deliveries == 2 && [invalidated isEqual:old]);
        Background(^{ Receipt(@15, @"A", Frame(9)); });
        Epoch++;
        Drain();
        assert(deliveries == 2 && !TIODashboard586CurrentRoute(@"A"));
        Bind(second, @"A");
        assert(!first.sends && !second.sends);
#if defined(TEST_FLUTTER)
        second.throwsAfterReply = YES;
        assert(!TIODashboard586SendQuery(7, @"A", TIODashboard586CurrentRoute(@"A"), unexpected));
        assert(!TIODashboard586Dispatching());
        Drain();
        second.throwsAfterReply = NO;
        for (NSString *method in @[@"rayneonet_disconnect", @"rayneonet_unbind", @"rayneonet_unpair"]) {
            NSUUID *token = TIODashboard586CurrentRoute(@"A");
            int before = deliveries;
            CheckHost(second, @YES, YES, ^{
                Background(^{
                    Receipt(@15, @"A", Frame(9));
                    TIODashboard586ObserveCall(second, method, @{@"deviceId": @"B"});
                });
                assert([TIODashboard586CurrentRoute(@"A") isEqual:token]);
            });
            assert(deliveries == before + 1 && ![invalidated isEqual:token]);
            for (NSDictionary *args in @[@{@"deviceId": @"A"}, @{}, @{@"deviceId": NSNull.null}, @{@"deviceId": @""}]) {
                CheckHost(second, @YES, NO, ^{ TIODashboard586ObserveCall(second, method, args); });
                assert(!TIODashboard586CurrentRoute(@"A"));
                Bind(second, @"A");
            }
        }
        CheckHost(second, @YES, YES, nil);
        CheckHost(second, @{@"success": @YES}, YES, nil);
        CheckHost(second, nil, NO, nil);
        for (id value in @[@NO, @1, @"true", @{}, @{@"success": @NO}, @{@"success": @1}, NSNull.null, [NSObject new]])
            CheckHost(second, value, NO, nil);
        CheckHost(second, @YES, NO, ^{ Bind(first, @"A"); });
        CheckHost(first, @YES, NO, ^{ State(@"A", @"clientReady"); });
        Bind(first, @"A");
        CheckHost(first, @YES, NO, ^{ Epoch++; });
#else
        assert(!TIODashboard586SendQuery(7, @"A", TIODashboard586CurrentRoute(@"A"), unexpected));
        assert(!second.sends);
#endif
        Bind(second, @"A");
        int deliveredBeforeRemoval = deliveries;
        TIODashboard586SetHandlers(nil, nil);
        Receipt(@15, @"A", Frame(9));
        Drain();
        assert(deliveries == deliveredBeforeRemoval);
#else
        assert(!TIODashboard586Enabled());
        Bind([NSObject new], @"A");
        Receipt(@15, @"A", Frame(9));
        assert(!TIODashboard586ProbeRoute(NO, &device) && !device);
        assert(deliveries == 0 && !invalidated && !TIODashboard586CurrentRoute(@"A"));
        assert(!TIODashboard586SendQuery(7, @"A", NSUUID.UUID, unexpected));
#endif
        puts("dashboard586-transport: PASS");
    }
    return 0;
}
