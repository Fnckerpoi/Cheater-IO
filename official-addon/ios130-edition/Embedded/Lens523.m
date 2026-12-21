#import "Lens523.h"
#import "ExperimentalOTAFlash586.h"
#import "ExperimentalOTAFeed586.h"
#import "DashboardTransport586.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSTimeInterval Now(void) { return NSProcessInfo.processInfo.systemUptime; }
static void (*OriginalCall)(id, SEL, id, id);
static void (*OriginalEvent)(id, SEL, NSString *, NSData *, id);

@interface TIOLens523 ()
@property (weak) id plugin;
@property (copy) NSDictionary *route, *preview, *finish;
@property (copy) NSString *pending;
@property TIOSubtitleTrial *trial;
@property NSTimer *timer;
@property NSTimeInterval sampleDeadline, textDeadline;
@property BOOL acknowledged;
@end

static NSData *Bytes(id value) {
    if ([value isKindOfClass:NSData.class]) return value;
    if (![value isKindOfClass:NSClassFromString(@"FlutterStandardTypedData")]) return nil;
    id bytes = [value valueForKey:@"data"];
    return [bytes isKindOfClass:NSData.class] ? bytes : nil;
}

@implementation TIOLens523
+ (instancetype)shared {
    static TIOLens523 *lens;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lens = [TIOLens523 new]; });
    return lens;
}

- (void)observe:(id)plugin args:(NSDictionary *)args {
    if (![args isKindOfClass:NSDictionary.class] || ![args[@"businessId"] isEqual:@19]) return;
    if (self.trial.active) { [self stop]; self.finish = nil; return; }
    if (Now() >= self.sampleDeadline) { self.finish = nil; return; }
    NSDictionary *frame = TIOSubtitleEnvelope(Bytes(args[@"payload"]));
    NSDictionary *json = frame[@"json"];
    NSString *sid = json[@"sid"], *device = args[@"deviceId"];
    if (![device isKindOfClass:NSString.class] || !device.length ||
        ![sid isKindOfClass:NSString.class] || !sid.length) return;
    if ([frame[@"type"] isEqual:@7] && [json[@"scope"] isEqual:@"temporary"] &&
        [json[@"config"] isKindOfClass:NSDictionary.class] && [json[@"config"][@"is_display"] isEqual:@YES] &&
        (!json[@"force"] || [json[@"force"] isEqual:@NO])) {
        self.plugin = plugin;
        NSMutableDictionary *route = [args mutableCopy];
        [route removeObjectForKey:@"payload"];
        self.route = route;
        self.preview = @{@"scope": @"temporary", @"sid": sid, @"config": json[@"config"], @"force": @NO};
        self.acknowledged = NO; self.finish = nil;
    } else if ([frame[@"type"] isEqual:@3] && self.acknowledged && plugin == self.plugin &&
               [device isEqual:self.route[@"deviceId"]]) {
        self.finish = TIOSubtitleStopContract(json, self.preview[@"sid"]);
        self.sampleDeadline = 0;
    } else if ([frame[@"type"] isEqual:@1]) {
        self.preview = nil; self.acknowledged = NO; self.finish = nil;
    }
}

- (void)receive:(NSDictionary *)event {
    if (!self.route || ![event isKindOfClass:NSDictionary.class]) return;
    NSString *kind = event[@"eventType"];
    if (![kind isKindOfClass:NSString.class]) return;
    if (![kind isEqual:@"messageReceived"]) {
        if ([kind.lowercaseString containsString:@"connect"]) {
            [self stop]; self.route = nil; self.finish = nil; self.sampleDeadline = 0;
        }
        return;
    }
    NSDictionary *message = event[@"message"];
    if (![message isKindOfClass:NSDictionary.class] || ![message[@"businessId"] isEqual:@19] ||
        ![message[@"deviceId"] isEqual:self.route[@"deviceId"]]) return;
    NSDictionary *frame = TIOSubtitleEnvelope(Bytes(message[@"payload"]));
    if (!frame) return;
    if ([frame[@"type"] isEqual:@4]) { self.finish = nil; self.acknowledged = NO; }
    if (Now() < self.sampleDeadline && [frame[@"type"] isEqual:@8] &&
        [frame[@"json"][@"sid"] isEqual:self.preview[@"sid"]]) {
        id code = frame[@"json"][@"code"];
        self.acknowledged = [code isKindOfClass:NSNumber.class] &&
            CFGetTypeID((__bridge CFTypeRef)code) != CFBooleanGetTypeID() &&
            ([code isEqual:@1] || [code isEqual:@2]);
    }
    [self.trial receive:frame now:Now()];
}

// Observe the previous V2 bridge contract; the experimental OTA gate runs on
// every bridged call first (YES = blocked). Always forward the original event
// exactly once.
static void ObserveCall(id plugin, SEL selector, id call, id result) {
    NSString *method = nil;
    NSDictionary *arguments = nil;
    @try {
        id name = [call valueForKey:@"method"];
        method = [name isKindOfClass:NSString.class] ? name : nil;
        id args = [call valueForKey:@"arguments"];
        arguments = [args isKindOfClass:NSDictionary.class] ? args : nil;
    } @catch (NSException *ignored) {}
    TIOOTA586Receipt receipt = nil;
    if (TIOOTA586ObserveCall(plugin, method, arguments, result ? &receipt : NULL)) {
        if (result) {
            @try { ((void (^)(id))result)(@{@"success": @NO,
                                           @"message": @"Turbo IO transfer gate: not authorized or packet mismatch"}); }
            @catch (NSException *ignored) {}
        }
        return;
    }
    TIODashboard586ObserveCall(plugin, method, arguments);
    @try {
        if ([NSThread isMainThread] && [method isEqual:@"rayneonet_sendMessage"])
            [TIOLens523.shared observe:plugin args:arguments];
    } @catch (NSException *ignored) {}
    if (receipt) {
        void (^forward)(id) = result;
        result = ^(id value) {
            receipt(value);
            forward(value);
        };
    }
    OriginalCall(plugin, selector, call, result);
}

static void ObserveEvent(id engine, SEL selector, NSString *channel, NSData *bytes, id reply) {
    @try {
        if ([channel isKindOfClass:NSString.class] && [channel.lowercaseString containsString:@"rayneonet"] &&
            [bytes isKindOfClass:NSData.class] && bytes.length <= 262144) {
            Class cls = NSClassFromString(@"FlutterStandardMethodCodec");
            id codec = ((id(*)(id,SEL))objc_msgSend)(cls, NSSelectorFromString(@"sharedInstance"));
            id event = ((id(*)(id,SEL,id))objc_msgSend)(codec, NSSelectorFromString(@"decodeEnvelope:"), bytes);
            if ([event isKindOfClass:NSDictionary.class]) {
                // A later start must see this event even while the UI queue is blocked.
                TIOOTA586ObserveEvent(event);
                TIODashboard586ObserveEvent(event);
                dispatch_async(dispatch_get_main_queue(), ^{
                    [TIOLens523.shared receive:event];
                });
            }
        }
    } @catch (NSException *ignored) {}
    OriginalEvent(engine, selector, channel, bytes, reply);
}

static BOOL Matches(Method method, unsigned count) {
    if (!method || method_getNumberOfArguments(method) != count) return NO;
    char type[32];
    method_getReturnType(method, type, sizeof type);
    if (type[0] != 'v') return NO;
    for (unsigned i = 2; i < count; i++) {
        method_getArgumentType(method, i, type, sizeof type);
        if (type[0] != '@') return NO;
    }
    return YES;
}

static BOOL InstallBridgeImpl(void) {
    if (OriginalCall && OriginalEvent) return YES;
    Method call = class_getInstanceMethod(NSClassFromString(@"rayneo_venus_sdk_plugin.RayneoNetPluginBridge"),
                                          NSSelectorFromString(@"handleMethodCall:result:"));
    Method event = class_getInstanceMethod(NSClassFromString(@"FlutterEngine"),
                                           NSSelectorFromString(@"sendOnChannel:message:binaryReply:"));
    if (!Matches(call, 4) || !Matches(event, 5)) return NO;
    OriginalCall = (void *)method_getImplementation(call);
    OriginalEvent = (void *)method_getImplementation(event);
    method_setImplementation(call, (IMP)ObserveCall);
    method_setImplementation(event, (IMP)ObserveEvent);
    return YES;
}

void TIOLens523InstallBridgeHooks(void) {
    if (!InstallBridgeImpl()) return;
    TIOOTA586RecordTransportHookReady();
    TIOOTA586FeedBootstrapIfMarked();
}

- (BOOL)observePreview {
    if (self.trial.active) return NO;
    if (!InstallBridgeImpl()) return NO;
    self.sampleDeadline = Now() + 120;
    self.route = nil; self.preview = nil; self.finish = nil; self.acknowledged = NO;
    return YES;
}

- (BOOL)send:(NSUInteger)type json:(NSDictionary *)json {
    id plugin = self.plugin;
    if (!plugin || !self.route || !OriginalCall || !NSThread.isMainThread) return NO;
    if (type != 3 && UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return NO;
    NSData *packet = TIOSubtitlePacket(type, json);
    if (!packet) return NO;
    @try {
        Class typed = NSClassFromString(@"FlutterStandardTypedData"), call = NSClassFromString(@"FlutterMethodCall");
        SEL wrap = NSSelectorFromString(@"typedDataWithBytes:"), make = NSSelectorFromString(@"methodCallWithMethodName:arguments:");
        if (![typed respondsToSelector:wrap] || ![call respondsToSelector:make]) return NO;
        NSMutableDictionary *args = [self.route mutableCopy];
        args[@"payload"] = ((id(*)(id,SEL,id))objc_msgSend)(typed, wrap, packet);
        id message = ((id(*)(id,SEL,id,id))objc_msgSend)(call, make, @"rayneonet_sendMessage", args);
        if (!message || !args[@"payload"]) return NO;
        if (type == 5) self.textDeadline = Now() + 8;
        NSString *sid = json[@"sid"];
        OriginalCall(plugin, NSSelectorFromString(@"handleMethodCall:result:"), message, [^(id result) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (![self.trial.sid isEqual:sid]) return;
                if (type == 5) self.textDeadline = 0;
                if ([result isEqual:@NO] || [NSStringFromClass([result class]) containsString:@"FlutterError"] ||
                    ([result isKindOfClass:NSDictionary.class] && [result[@"success"] isEqual:@NO])) [self stop];
            });
        } copy]);
        return YES;
    } @catch (NSException *ignored) { return NO; }
}

- (BOOL)canStart { return self.finish && self.plugin && self.route && !self.trial.active; }
- (BOOL)start {
    if (![self canStart]) return NO;
    self.trial = [TIOSubtitleTrial new];
    __weak typeof(self) weak = self;
    self.trial.send = ^BOOL(NSUInteger type, NSDictionary *json) { return [weak send:type json:json]; };
    self.trial.changed = ^{
        if (![weak.trial.phase isEqual:@"stopping"]) return;
        weak.pending = nil; weak.textDeadline = 0;
        // Defer to avoid mutating the Swift caption route inside its own send.
        void (^close)(void) = weak.onClosing;
        if (close) dispatch_async(dispatch_get_main_queue(), close);
    };
    BOOL ok = [self.trial startLiveCaptionWithPreview:self.preview stop:self.finish now:Now()];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) { [weak tick]; }];
    return ok;
}

- (void)tick {
    NSTimeInterval now = Now();
    [self.trial tick:now];
    if (self.textDeadline && now >= self.textDeadline) [self stop];
    if ([self.trial.phase isEqual:@"uncertain"]) { [self.timer invalidate]; self.timer = nil; }
    if (!self.textDeadline && self.pending && [self.trial sendNavigationText:self.pending now:now]) self.pending = nil;
}

- (void)display:(NSString *)text {
    if (!text) { [self stop]; return; }
    if (![self.trial.phase isEqual:@"ready"] && ![self.trial.phase isEqual:@"starting"]) return;
    while ([text lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 384) {
        text = [text substringToIndex:[text rangeOfComposedCharacterSequenceAtIndex:text.length-1].location];
    }
    self.pending = text;
}

- (void)stop {
    self.pending = nil; self.textDeadline = 0;
    [self.trial stop:@"Turbo IO 字幕结束" now:Now()];
}

- (NSString *)status {
    if ([self.trial.phase isEqual:@"ready"]) return @"临时字幕已就绪，显示效果请看镜片";
    if ([self.trial.phase isEqual:@"starting"]) return @"等待镜片回执";
    if (self.trial.active) return @"已请求退出，请确认镜片已清空";
    if (self.canStart) return @"预览配置已就绪";
    return Now() < self.sampleDeadline ? @"请在两分钟内预览并退出官方字幕" : @"镜片未连接，手机功能可用";
}

- (void)confirmIdle {
    if (![self.trial.phase isEqual:@"stopping"] && ![self.trial.phase isEqual:@"uncertain"]) return;
    [self.timer invalidate]; self.timer = nil; self.trial = nil;
    self.pending = nil; self.textDeadline = 0;
}
@end
