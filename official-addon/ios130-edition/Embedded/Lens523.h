#import <Foundation/Foundation.h>
#import "SubtitleHUDCore.h"

@interface TIOLens523 : NSObject
@property (copy) void (^onClosing)(void);
+ (instancetype)shared;
- (BOOL)observePreview;
- (BOOL)start;
- (void)display:(NSString *)text;
- (void)stop;
- (void)confirmIdle;
- (NSString *)status;
- (BOOL)canStart;
@end

// Installs the shared bridge hooks once and arms the experimental OTA
// transport gate + local firmware feed when this build enables them.
void TIOLens523InstallBridgeHooks(void);
