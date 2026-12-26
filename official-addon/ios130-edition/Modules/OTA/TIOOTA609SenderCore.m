#import "TIOOTA609SenderCore.h"
#import <CommonCrypto/CommonDigest.h>
#include <CoreFoundation/CoreFoundation.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

static BOOL Varint(NSData *data, NSUInteger *at, uint64_t *value) {
    const uint8_t *bytes=data.bytes; *value=0;
    for (NSUInteger i=0;i<5;i++) { if (*at>=data.length) return NO; uint8_t b=bytes[(*at)++]; if (i==4 && (b&0xf0)) return NO; *value|=(uint64_t)(b&0x7f)<<(i*7); if (!(b&0x80)) return i==0 || b!=0; } return NO;
}
static void PutVarint(NSMutableData *out, uint64_t value) { while (value>=128) { uint8_t b=(uint8_t)(value|128); [out appendBytes:&b length:1]; value>>=7; } uint8_t b=(uint8_t)value; [out appendBytes:&b length:1]; }
static void Field(NSMutableData *out, uint8_t tag, NSData *data) { uint8_t key=(uint8_t)((tag<<3)|2); [out appendBytes:&key length:1]; PutVarint(out,data.length); [out appendData:data]; }
NSData *TIOOTA609EncodeFrame(NSUInteger type, id json, NSData *binary) {
    if (!type || type>UINT32_MAX || (![json isKindOfClass:NSDictionary.class] && ![json isKindOfClass:NSArray.class]) || binary.length>65536) return nil;
    if (![NSJSONSerialization isValidJSONObject:json]) return nil;
    NSData *body=[NSJSONSerialization dataWithJSONObject:json options:0 error:NULL]; if (!body) return nil;
    NSMutableData *out=[NSMutableData data]; uint8_t versionKey=8,version=1,typeKey=16; [out appendBytes:&versionKey length:1]; [out appendBytes:&version length:1]; [out appendBytes:&typeKey length:1]; PutVarint(out,type); Field(out,3,body); if (binary.length) Field(out,4,binary); return out.length <= 65536 ? out : nil;
}
NSDictionary *TIOOTA609DecodeFrame(NSData *data) {
    if (![data isKindOfClass:NSData.class] || data.length<4 || data.length>65536) return nil; NSUInteger at=0; uint64_t version=0,type=0; NSData *jsonData=nil,*binary=nil; unsigned seen=0;
    while (at<data.length) { uint64_t key,v; if (!Varint(data,&at,&key)) return nil; unsigned tag=(unsigned)(key>>3),wire=(unsigned)(key&7); if (tag<1||tag>6||wire>2||(seen&(1u<<tag))) return nil; seen|=1u<<tag; if (tag==3||tag==4) { if(wire!=2||!Varint(data,&at,&v)||v>data.length-at)return nil; NSData *part=[data subdataWithRange:NSMakeRange(at,(NSUInteger)v)]; if(tag==3)jsonData=part;else binary=part;at+=(NSUInteger)v; } else { if(wire!=0||!Varint(data,&at,&v))return nil; if(tag==1)version=v;else if(tag==2)type=v;else if(tag==6&&v)return nil; } }
    if(version!=1||!type)return nil; id json=jsonData?[NSJSONSerialization JSONObjectWithData:jsonData options:0 error:NULL]:@{}; if(![json isKindOfClass:NSDictionary.class]&&![json isKindOfClass:NSArray.class])return nil; return @{@"type":@(type),@"json":json,@"binary":binary?:[NSData data]};
}
static const NSUInteger MaxSlice = 51200;
static const NSUInteger MaxRetries = 2;
static NSString * const ManifestName = @"OtaFileInfo.json";
static NSString * const OTAVersion = @"Strix OS 1.0.8.22";

static BOOL Integer(id value, NSUInteger expected) {
    return [value isKindOfClass:NSNumber.class] &&
           CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID() &&
           !CFNumberIsFloatType((__bridge CFNumberRef)value) && [value isEqual:@(expected)];
}

static BOOL Matches(id value, NSString *pattern) {
    return [value isKindOfClass:NSString.class] &&
           [value rangeOfString:pattern options:NSRegularExpressionSearch].location != NSNotFound;
}

static BOOL ValidRow(id row) {
    if (![row isKindOfClass:NSDictionary.class]) return NO;
    NSString *name = row[@"Name"];
    NSNumber *size = row[@"Size"];
    return Matches(name, @"\\A[A-Za-z0-9_.-]+\\z") &&
           ![@[@".", @"..", ManifestName] containsObject:name] &&
           [size isKindOfClass:NSNumber.class] && [size compare:@0] == NSOrderedDescending &&
           Integer(size, size.unsignedIntegerValue) && Matches(row[@"Md5"], @"\\A[0-9a-f]{32}\\z");
}

static NSString *DigestString(const unsigned char digest[CC_MD5_DIGEST_LENGTH]) {
    NSMutableString *result = [NSMutableString stringWithCapacity:32];
    for (NSUInteger index = 0; index < CC_MD5_DIGEST_LENGTH; index++) {
        [result appendFormat:@"%02x", digest[index]];
    }
    return result;
}

static BOOL ValidFrames(NSArray<NSDictionary *> *frames) {
    if (frames.count < 4) return NO;
    NSArray *controls = @[@{@"Mode": @2}, @{@"OtaVersion": OTAVersion}];
    for (NSUInteger index = 0; index < 3; index++) {
        NSDictionary *frame = frames[index];
        if (![frame isKindOfClass:NSDictionary.class] || !Integer(frame[@"type"], index + 4) ||
            ![frame[@"binary"] isKindOfClass:NSData.class] || [frame[@"binary"] length] ||
            (index < 2 && ![frame[@"json"] isEqual:controls[index]])) return NO;
    }
    if (!Integer(frames[0][@"json"][@"Mode"], 2)) return NO;
    NSArray *manifest = frames[2][@"json"];
    if (![manifest isKindOfClass:NSArray.class] || manifest.count != 23) return NO;
    NSMutableSet *names = [NSMutableSet set];
    NSUInteger index = 3;
    for (NSDictionary *row in manifest) {
        if (!ValidRow(row) || [names containsObject:row[@"Name"]]) return NO;
        [names addObject:row[@"Name"]];
        NSUInteger offset = 0, length = [row[@"Size"] unsignedIntegerValue];
        CC_MD5_CTX context;
        CC_MD5_Init(&context);
        while (offset < length) {
            if (index == frames.count) return NO;
            NSDictionary *frame = frames[index++];
            if (![frame isKindOfClass:NSDictionary.class]) return NO;
            NSData *binary = frame[@"binary"];
            NSDictionary *json = frame[@"json"];
            if (![binary isKindOfClass:NSData.class] || ![json isKindOfClass:NSDictionary.class] ||
                !Integer(frame[@"type"], 7) || !binary.length || binary.length > MIN(MaxSlice, length - offset) ||
                ![json[@"Name"] isEqual:row[@"Name"]] || !Integer(json[@"Start"], offset) ||
                !Integer(json[@"Size"], binary.length) || json.count != 3) return NO;
            CC_MD5_Update(&context, binary.bytes, (CC_LONG)binary.length);
            offset += binary.length;
        }
        unsigned char digest[CC_MD5_DIGEST_LENGTH];
        CC_MD5_Final(digest, &context);
        if (![DigestString(digest) isEqual:row[@"Md5"]]) return NO;
    }
    return index == frames.count;
}

static NSArray *RejectPlan(NSError **error) {
    if (error) *error = [NSError errorWithDomain:@"TurboIO.OTA609Sender" code:1
                                      userInfo:@{NSLocalizedDescriptionKey: @"Invalid 609 manifest or slice coverage"}];
    return nil;
}

NSArray<NSDictionary *> *TIOOTA609BuildFrames(NSURL *directory, NSError **error) {
    if (!directory.isFileURL) return RejectPlan(error);
    NSArray<NSURL *> *entries = [NSFileManager.defaultManager contentsOfDirectoryAtURL:directory
        includingPropertiesForKeys:@[NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey] options:0 error:error];
    if (!entries) return nil;
    if (entries.count != 24) return RejectPlan(error);
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    for (NSURL *entry in entries) {
        NSNumber *regular = nil, *symlink = nil;
        if (![entry getResourceValue:&regular forKey:NSURLIsRegularFileKey error:error] ||
            ![entry getResourceValue:&symlink forKey:NSURLIsSymbolicLinkKey error:error]) return nil;
        if (!regular.boolValue || symlink.boolValue) return RejectPlan(error);
        files[entry.lastPathComponent] = entry;
    }
    if (!files[ManifestName]) return RejectPlan(error);
    NSData *manifestData = [NSData dataWithContentsOfURL:files[ManifestName] options:0 error:error];
    if (!manifestData) return nil;
    NSArray *manifest = [NSJSONSerialization JSONObjectWithData:manifestData options:0 error:error];
    if (!manifest) return nil;
    if (![manifest isKindOfClass:NSArray.class] || manifest.count != 23) return RejectPlan(error);
    NSData *empty = [NSData data];
    NSMutableArray *frames = [NSMutableArray arrayWithArray:@[
        @{@"type": @4, @"json": @{@"Mode": @2}, @"binary": empty},
        @{@"type": @5, @"json": @{@"OtaVersion": OTAVersion}, @"binary": empty},
        @{@"type": @6, @"json": manifest, @"binary": empty}]];
    for (NSDictionary *row in manifest) {
        if (!ValidRow(row) || !files[row[@"Name"]]) return RejectPlan(error);
        NSData *file = [NSData dataWithContentsOfURL:files[row[@"Name"]] options:0 error:error];
        if (!file) return nil;
        if (!Integer(row[@"Size"], file.length)) return RejectPlan(error);
        [files removeObjectForKey:row[@"Name"]];
        for (NSUInteger offset = 0; offset < file.length; offset += MaxSlice) {
            NSUInteger size = MIN(MaxSlice, file.length - offset);
            [frames addObject:@{@"type": @7, @"binary": [file subdataWithRange:NSMakeRange(offset, size)],
                                @"json": @{@"Name": row[@"Name"], @"Start": @(offset), @"Size": @(size)}}];
        }
    }
    if (!ValidFrames(frames) || !TIOOTA609EncodeFrame(6, manifest, empty)) return RejectPlan(error);
    return [frames copy];
}

@implementation TIOOTA609SenderCore {
    NSArray<NSDictionary *> *_frames;
    NSString *_device, *_sessionID, *_state, *_failure;
    NSTimeInterval (^_clock)(void);
    NSTimeInterval _timeout, _deadline;
    NSDictionary *_pending;
    NSUInteger _index, _attempt, _sent, _ignored;
    BOOL _submitted;
}

- (instancetype)initWithFrames:(NSArray<NSDictionary *> *)frames device:(NSString *)device
                        timeout:(NSTimeInterval)timeout clock:(NSTimeInterval (^)(void))clock {
    if (!(self = [super init])) return nil;
    if (!device.length || !clock || !isfinite(timeout) || timeout <= 0 || !ValidFrames(frames)) return nil;
    NSMutableArray *snapshot = [NSMutableArray arrayWithCapacity:frames.count];
    for (NSDictionary *frame in frames) {
        NSData *encoded = TIOOTA609EncodeFrame([frame[@"type"] unsignedIntegerValue], frame[@"json"], frame[@"binary"]);
        NSDictionary *decoded = encoded ? TIOOTA609DecodeFrame(encoded) : nil;
        if (!decoded) return nil;
        [snapshot addObject:decoded];
    }
    _frames = [snapshot copy];
    _device = [device copy];
    _sessionID = NSUUID.UUID.UUIDString;
    _clock = [clock copy];
    _timeout = timeout;
    _state = @"READY";
    return self;
}

- (BOOL)isTerminal {
    return _failure != nil || _index == _frames.count;
}

- (NSDictionary *)nextSubmission {
    [self pollTimeout];
    if (self.isTerminal || _pending) return nil;
    NSDictionary *frame = _frames[_index];
    _attempt++;
    _sent++;
    _pending = @{@"sessionID": _sessionID, @"deviceID": _device, @"business": @9,
                 @"frameIndex": @(_index), @"attempt": @(_attempt), @"frameType": frame[@"type"]};
    _deadline = _clock() + _timeout;
    return @{@"correlation": _pending, @"frame": frame};
}

- (BOOL)matchesPending:(NSDictionary *)correlation {
    if (!_pending || ![_pending isEqual:correlation]) return NO;
    for (NSString *key in @[@"business", @"frameIndex", @"attempt", @"frameType"]) {
        if (!Integer(correlation[key], [_pending[key] unsignedIntegerValue])) return NO;
    }
    return YES;
}

- (BOOL)hostSubmitted:(NSDictionary *)correlation accepted:(BOOL)accepted {
    [self pollTimeout];
    if (_submitted || ![self matchesPending:correlation]) return NO;
    if (!accepted) {
        [self finish:@"FAILED" reason:@"HOST_SUBMISSION_FAILED"];
        return NO;
    }
    _submitted = YES;
    return YES;
}

- (BOOL)receiveDeviceReceipt:(NSDictionary *)correlation accepted:(BOOL)accepted {
    [self pollTimeout];
    if (!_submitted || ![self matchesPending:correlation]) {
        _ignored++;
        return NO;
    }
    if (!accepted) {
        [self retryOrFail:@"DEVICE_REJECTED"];
        return YES;
    }
    NSUInteger type = [_pending[@"frameType"] unsignedIntegerValue];
    [self clearPending];
    _attempt = 0;
    _index++;
    _state = _index == _frames.count ? @"COMPLETE" : @[@"STARTED", @"VERSIONED", @"MANIFESTED", @"SENDING"][type - 4];
    return YES;
}

- (void)pollTimeout {
    if (_pending && _clock() >= _deadline) [self retryOrFail:@"TIMEOUT"];
}

- (void)disconnect {
    if (!self.isTerminal) [self finish:@"FAILED" reason:@"DISCONNECTED"];
}

- (void)observeDevice:(NSString *)device {
    if (!self.isTerminal && ![_device isEqual:device]) [self finish:@"FAILED" reason:@"DEVICE_CHANGED"];
}

- (void)cancel {
    if (!self.isTerminal) [self finish:@"CANCELLED" reason:@"CANCELLED"];
}

- (void)clearPending {
    _pending = nil;
    _submitted = NO;
}

- (void)retryOrFail:(NSString *)reason {
    [self clearPending];
    if (_attempt > MaxRetries) [self finish:@"FAILED" reason:reason];
}

- (void)finish:(NSString *)state reason:(NSString *)reason {
    [self clearPending];
    _state = state;
    _failure = reason;
}

- (NSDictionary *)status {
    return @{@"state": _state, @"sessionID": _sessionID, @"failure": _failure ?: NSNull.null,
             @"deviceSuffix": _device.length > 6 ? [_device substringFromIndex:_device.length - 6] : @"",
             @"frameIndex": @(_index), @"frameCount": @(_frames.count), @"framesSent": @(_sent),
             @"retryCount": @(_sent - _index - (_attempt > 0)), @"ignoredReceipts": @(_ignored),
             @"transferSent": @([_state isEqual:@"COMPLETE"]),
             @"authorizedForInstall": @NO};
}
@end
