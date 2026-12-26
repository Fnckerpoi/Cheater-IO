#import "TIOOTA609SenderCore.h"
#import <CommonCrypto/CommonDigest.h>
#include <assert.h>

static NSArray *Fixture(NSURL *directory) {
    NSMutableArray *manifest = [NSMutableArray array];
    for (NSUInteger index = 0; index < 23; index++) {
        NSString *name = [NSString stringWithFormat:@"file-%lu.bin", (unsigned long)index];
        NSUInteger size = index == 0 ? 51201 : index == 1 ? 51200 : 1;
        NSData *data = [NSMutableData dataWithLength:size];
        assert([data writeToURL:[directory URLByAppendingPathComponent:name] atomically:YES]);
        unsigned char bytes[CC_MD5_DIGEST_LENGTH];
        CC_MD5(data.bytes, (CC_LONG)data.length, bytes);
        NSMutableString *digest = [NSMutableString string];
        for (NSUInteger i = 0; i < sizeof(bytes); i++) [digest appendFormat:@"%02x", bytes[i]];
        [manifest addObject:@{@"Name": name, @"Size": @(size), @"Md5": digest,
                              @"BurnMode": @1, @"BurnAddr": @"0", @"BurnPath": @""}];
    }
    return manifest;
}

static NSDictionary *Submit(TIOOTA609SenderCore *sender) {
    NSDictionary *ticket = [sender nextSubmission][@"correlation"];
    assert(ticket);
    assert([sender hostSubmitted:ticket accepted:YES]);
    assert(![sender nextSubmission]);
    return ticket;
}

int main(void) {
    @autoreleasepool {
        NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        NSFileManager *manager = NSFileManager.defaultManager;
        assert([manager createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:NULL]);
        NSArray *manifest = Fixture(directory);
        NSURL *manifestURL = [directory URLByAppendingPathComponent:@"OtaFileInfo.json"];
        assert([[NSJSONSerialization dataWithJSONObject:manifest options:0 error:NULL] writeToURL:manifestURL atomically:YES]);
        NSArray *frames = TIOOTA609BuildFrames(directory, NULL);
        assert(frames.count == 27);
        assert([frames[2][@"json"] isEqual:manifest]);
        assert([frames[3][@"binary"] length] == 51200 && [frames[4][@"binary"] length] == 1);
        assert([frames[5][@"binary"] length] == 51200);
        assert([frames[4][@"json"][@"Start"] isEqual:@51200]);
        assert(!TIOOTA609EncodeFrame(7, @{}, [NSMutableData dataWithLength:65536]));
        assert([TIOOTA609DecodeFrame(TIOOTA609EncodeFrame(6, manifest, nil))[@"json"] isEqual:manifest]);
        NSMutableArray *badManifest = [manifest mutableCopy];
        badManifest[0] = badManifest[1];
        assert([[NSJSONSerialization dataWithJSONObject:badManifest options:0 error:NULL] writeToURL:manifestURL atomically:YES]);
        assert(!TIOOTA609BuildFrames(directory, NULL));
        assert([manager removeItemAtURL:directory error:NULL]);

        __block NSTimeInterval now = 0;
        TIOOTA609SenderCore *(^senderFactory)(NSArray *) = ^(NSArray *plan) {
            return [[TIOOTA609SenderCore alloc] initWithFrames:plan device:@"test-device-123456"
                                                     timeout:5 clock:^{ return now; }];
        };
        NSMutableArray *badFrames = [frames mutableCopy];
        [badFrames exchangeObjectAtIndex:3 withObjectAtIndex:4];
        assert(!senderFactory(badFrames));
        badFrames = [frames mutableCopy];
        NSMutableDictionary *badControl = [frames[0] mutableCopy];
        badControl[@"json"] = @{@"Mode": @2.0};
        badFrames[0] = badControl;
        assert(!senderFactory(badFrames));
        TIOOTA609SenderCore *sender = senderFactory(frames);
        NSDictionary *ticket = [sender nextSubmission][@"correlation"];
        assert(![sender receiveDeviceReceipt:ticket accepted:YES]);
        assert([sender hostSubmitted:ticket accepted:YES]);
        assert([sender.status[@"frameIndex"] isEqual:@0]);
        NSMutableDictionary *wrong = [ticket mutableCopy];
        for (NSString *key in ticket) {
            wrong[key] = @"unexpected";
            assert(![sender receiveDeviceReceipt:wrong accepted:YES]);
            wrong[key] = ticket[key];
        }
        wrong[@"frameIndex"] = @NO;
        assert(![sender receiveDeviceReceipt:wrong accepted:YES]);
        assert([sender receiveDeviceReceipt:ticket accepted:YES]);
        for (NSUInteger index = 1; index < 4; index++) {
            ticket = Submit(sender);
            assert([sender receiveDeviceReceipt:ticket accepted:YES]);
        }
        NSDictionary *expired = Submit(sender);
        assert(![sender receiveDeviceReceipt:ticket accepted:YES]);
        now = 5;
        assert(![sender receiveDeviceReceipt:expired accepted:YES]);
        ticket = Submit(sender);
        assert([ticket[@"attempt"] isEqual:@2]);
        assert(![sender receiveDeviceReceipt:expired accepted:YES]);
        assert([sender receiveDeviceReceipt:ticket accepted:YES]);
        for (NSUInteger index = 5; index < frames.count; index++) {
            assert([sender receiveDeviceReceipt:Submit(sender) accepted:YES]);
        }
        assert([sender.status[@"state"] isEqual:@"COMPLETE"]);
        assert([sender.status[@"transferSent"] boolValue]);
        assert(![sender.status[@"authorizedForInstall"] boolValue]);
        assert(![sender nextSubmission]);

        sender = senderFactory(frames);
        for (NSUInteger attempt = 1; attempt <= 3; attempt++) {
            ticket = Submit(sender);
            assert([ticket[@"attempt"] isEqual:@(attempt)]);
            now += 5;
            [sender pollTimeout];
        }
        assert([sender.status[@"failure"] isEqual:@"TIMEOUT"] && ![sender nextSubmission]);
        sender = senderFactory(frames);
        for (NSUInteger attempt = 1; attempt <= 3; attempt++) {
            assert([sender receiveDeviceReceipt:Submit(sender) accepted:NO]);
        }
        assert([sender.status[@"failure"] isEqual:@"DEVICE_REJECTED"] && ![sender nextSubmission]);
        sender = senderFactory(frames);
        ticket = Submit(sender);
        [sender disconnect];
        assert(![sender receiveDeviceReceipt:ticket accepted:YES]);
        assert([sender.status[@"failure"] isEqual:@"DISCONNECTED"] && ![sender nextSubmission]);
        sender = senderFactory(frames);
        [sender observeDevice:@"different"];
        assert([sender.status[@"failure"] isEqual:@"DEVICE_CHANGED"] && ![sender nextSubmission]);
        sender = senderFactory(frames);
        [sender cancel];
        assert([sender.status[@"state"] isEqual:@"CANCELLED"] && ![sender nextSubmission]);
        sender = senderFactory(frames);
        ticket = [sender nextSubmission][@"correlation"];
        assert(![sender hostSubmitted:ticket accepted:NO]);
        assert([sender.status[@"failure"] isEqual:@"HOST_SUBMISSION_FAILED"] && ![sender nextSubmission]);
        puts("PASS: 609 plan, slice coverage, codec, correlated receipts and failure closure");
    }
    return 0;
}
