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
