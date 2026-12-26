#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSData * _Nullable TIOOTA609EncodeFrame(NSUInteger type, id json, NSData * _Nullable binary);
FOUNDATION_EXPORT NSDictionary * _Nullable TIOOTA609DecodeFrame(NSData *data);
FOUNDATION_EXPORT NSArray<NSDictionary *> * _Nullable TIOOTA609BuildFrames(NSURL *directory, NSError **error);

// Drive this offline core from a single serial event loop. The submission ticket
// is local metadata and does not form part of the business-9 frame.
@interface TIOOTA609SenderCore : NSObject
- (nullable instancetype)initWithFrames:(NSArray<NSDictionary *> *)frames
                                 device:(NSString *)device
                                timeout:(NSTimeInterval)timeout
                                  clock:(NSTimeInterval (^)(void))clock;
- (nullable NSDictionary *)nextSubmission;
- (BOOL)hostSubmitted:(NSDictionary *)correlation accepted:(BOOL)accepted;
- (BOOL)receiveDeviceReceipt:(NSDictionary *)correlation accepted:(BOOL)accepted;
- (void)pollTimeout;
- (void)disconnect;
- (void)observeDevice:(NSString *)device;
- (void)cancel;
- (NSDictionary *)status;
@end

NS_ASSUME_NONNULL_END
