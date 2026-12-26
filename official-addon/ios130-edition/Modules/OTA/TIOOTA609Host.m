#import "TIOOTA609Observer.h"
#import "../../Compatibility/609/TIOOTA609Compatibility.h"
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>

static void (*HostCall)(id, SEL, id, id);
static void (*HostEvent)(id, SEL, NSString *, NSData *, id);
static TIOOTA609Observer *Observer;

static NSTimeInterval Now(void) {
    return NSProcessInfo.processInfo.systemUptime;
}

static id ReadProperty(id object, NSString *key) {
    @try { return [object valueForKey:key]; }
    @catch (NSException *ignored) { return nil; }
}

static NSDictionary *NormalizePayload(NSDictionary *arguments) {
    id payload = arguments[@"payload"];
    Class typedData = NSClassFromString(@"FlutterStandardTypedData");
    if (![payload isKindOfClass:typedData]) return arguments;
    NSMutableDictionary *copy = [arguments mutableCopy];
    copy[@"payload"] = ReadProperty(payload, @"data");
    return copy;
}

static void RecordObservation(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("io.turboio.ota609.observation", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(queue, ^{
        NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                              inDomains:NSUserDomainMask].firstObject;
        NSURL *directory = [support URLByAppendingPathComponent:@"TurboIOPrivateAddon/OTA609" isDirectory:YES];
        if (!directory) return;
        NSError *error = nil;
        NSData *data = [NSJSONSerialization dataWithJSONObject:[Observer snapshotAt:Now()] options:0 error:&error];
        NSURL *file = [directory URLByAppendingPathComponent:@"observation.json"];
        if (!data || ![NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES
                  attributes:@{NSFilePosixPermissions: @0700} error:&error] ||
            ![data writeToURL:file options:NSDataWritingAtomic error:&error]) {
            os_log_error(OS_LOG_DEFAULT, "OTA609 observation could not be archived");
        }
    });
}

static void ObserveCall(id plugin, SEL selector, id call, id callback) {
    NSString *method = ReadProperty(call, @"method");
    id raw = ReadProperty(call, @"arguments");
    NSDictionary *args = [raw isKindOfClass:NSDictionary.class] ? raw : nil;
    NSUUID *request = nil;
    if (![method isKindOfClass:NSString.class]) {
        HostCall(plugin, selector, call, callback);
        return;
    }
    // Only the observer sees normalized bytes. The host gets its original Flutter object.
    BOOL blocked = [Observer blocksMethod:method arguments:NormalizePayload(args) plugin:plugin
                                   uptime:Now() request:&request];
    NSString *lower = method.lowercaseString;
    BOOL connectionCall = [lower hasPrefix:@"rayneonet_"] && ([lower containsString:@"disconnect"] ||
        [lower containsString:@"unbind"] || [lower containsString:@"unpair"]);
    if (blocked || request || connectionCall || ([method isEqual:@"rayneonet_sendMessage"] &&
        [args[@"businessId"] isEqual:@9])) RecordObservation();
    void (^result)(id) = callback;
    if (blocked) {
        if (result) result(@{@"success": @NO, @"message": @"OTA609 observation: outbound call blocked"});
        return;
    }
    if (request) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(TIOOTA609ReplyWindow * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ RecordObservation(); });
        if (result) callback = [^(id value) {
            [Observer hostResult:value request:request uptime:Now()];
            RecordObservation();
            result(value);
        } copy];
    }
    HostCall(plugin, selector, call, callback);
}

static void ObserveEvent(id engine, SEL selector, NSString *channel, NSData *bytes, id reply) {
    @try {
        if ([channel isKindOfClass:NSString.class] && [channel.lowercaseString containsString:@"rayneonet"] &&
            [bytes isKindOfClass:NSData.class] && bytes.length <= 262144) {
            Class codecClass = NSClassFromString(@"FlutterStandardMethodCodec");
            id codec = ((id (*)(id, SEL))objc_msgSend)(codecClass, NSSelectorFromString(@"sharedInstance"));
            id event = ((id (*)(id, SEL, id))objc_msgSend)(codec, NSSelectorFromString(@"decodeEnvelope:"), bytes);
            if ([event isKindOfClass:NSDictionary.class]) {
                id message = event[@"message"];
                if ([message isKindOfClass:NSDictionary.class]) {
                    NSMutableDictionary *copy = [event mutableCopy];
                    copy[@"message"] = NormalizePayload(message);
                    event = copy;
                }
                if ([Observer observeEvent:event uptime:Now()]) RecordObservation();
            }
        }
    } @catch (NSException *ignored) {
        os_log_error(OS_LOG_DEFAULT, "OTA609 event could not be decoded");
    }
    HostEvent(engine, selector, channel, bytes, reply);
}

static BOOL Matches(Method method, unsigned arguments) {
    if (!method || method_getNumberOfArguments(method) != arguments) return NO;
    char type[32];
    method_getReturnType(method, type, sizeof type);
    if (type[0] != 'v') return NO;
    for (unsigned i = 2; i < arguments; i++) {
        method_getArgumentType(method, i, type, sizeof type);
        if (type[0] != '@') return NO;
    }
    return YES;
}

static BOOL ImageUUIDMatches(const struct mach_header *image, uint32_t fileType, NSString *expected) {
    if (!image || image->magic != MH_MAGIC_64 || image->filetype != fileType ||
        image->ncmds > 1024 || image->sizeofcmds > 1024 * 1024) return NO;
    const uint8_t *command = (const uint8_t *)image + sizeof(struct mach_header_64);
    const uint8_t *end = command + image->sizeofcmds;
    for (uint32_t i = 0; i < image->ncmds; i++) {
        if ((size_t)(end - command) < sizeof(struct load_command)) return NO;
        const struct load_command *header = (const void *)command;
        if (header->cmdsize < sizeof(*header) || header->cmdsize % 8 ||
            header->cmdsize > (size_t)(end - command)) return NO;
        if (header->cmd == LC_UUID) {
            if (header->cmdsize != sizeof(struct uuid_command)) return NO;
            const struct uuid_command *uuid = (const void *)command;
            return [[[NSUUID alloc] initWithUUIDBytes:uuid->uuid].UUIDString isEqual:expected];
        }
        command += header->cmdsize;
    }
    return NO;
}

static BOOL AuditedHostMatches(void) {
    NSBundle *bundle = NSBundle.mainBundle;
    NSDictionary *info = bundle.infoDictionary;
    if (!TIOOTA609HostMatches(info) || ![[info[@"CFBundleVersion"] description] isEqual:@"609"]) return NO;
    NSString *runner = bundle.executablePath.stringByResolvingSymlinksInPath;
    NSString *app = [[bundle.privateFrameworksPath stringByAppendingPathComponent:@"App.framework/App"]
                    stringByResolvingSymlinksInPath];
    BOOL runnerMatches = NO, appMatches = NO;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *imageName = _dyld_get_image_name(i);
        if (!imageName) continue;
        NSString *path = [NSString stringWithUTF8String:imageName].stringByResolvingSymlinksInPath;
        if ([path isEqual:runner]) runnerMatches = ImageUUIDMatches(_dyld_get_image_header(i), MH_EXECUTE,
            @"AFDFD9CB-5BF4-3835-97B4-6F56F9B6AA20");
        if ([path isEqual:app]) appMatches = ImageUUIDMatches(_dyld_get_image_header(i), MH_DYLIB,
            @"70E8E694-BD43-3A7D-B02D-B1EBF0D183BA");
    }
    return runnerMatches && appMatches;
}

BOOL TIOOTA609InstallObservationHooks(void) {
    if (!NSThread.isMainThread || !AuditedHostMatches()) return NO;
    if (Observer) return YES;
    Method call = class_getInstanceMethod(NSClassFromString(@"rayneo_venus_sdk_plugin.RayneoNetPluginBridge"),
                                          NSSelectorFromString(@"handleMethodCall:result:"));
    Method event = class_getInstanceMethod(NSClassFromString(@"FlutterEngine"),
                                           NSSelectorFromString(@"sendOnChannel:message:binaryReply:"));
    if (!Matches(call, 4) || !Matches(event, 5)) return NO;
    Observer = [TIOOTA609Observer new];
    HostCall = (void *)method_getImplementation(call);
    HostEvent = (void *)method_getImplementation(event);
    method_setImplementation(call, (IMP)ObserveCall);
    method_setImplementation(event, (IMP)ObserveEvent);
    RecordObservation();
    return YES;
}

__attribute__((constructor)) static void StartObservation(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!TIOOTA609InstallObservationHooks())
            os_log_error(OS_LOG_DEFAULT, "OTA609 observation hooks unavailable");
    });
}
