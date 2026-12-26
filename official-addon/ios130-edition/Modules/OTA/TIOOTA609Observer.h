#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TIOOTA609Observer : NSObject
// The token identifies a local host invocation. It is never put on the wire.
- (BOOL)blocksMethod:(NSString *)method
           arguments:(nullable NSDictionary *)arguments
              plugin:(id)plugin
              uptime:(NSTimeInterval)now
             request:(NSUUID * _Nullable * _Nonnull)request;
- (void)hostResult:(nullable id)result request:(NSUUID *)request uptime:(NSTimeInterval)now;
- (BOOL)observeEvent:(NSDictionary *)event uptime:(NSTimeInterval)now;
- (NSDictionary *)snapshotAt:(NSTimeInterval)now;
@end

FOUNDATION_EXPORT const NSTimeInterval TIOOTA609ReplyWindow;
FOUNDATION_EXPORT BOOL TIOOTA609InstallObservationHooks(void);

NS_ASSUME_NONNULL_END
