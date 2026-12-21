#import <Foundation/Foundation.h>
#import <TargetConditionals.h>
// Loopback update feed for the 586 experimental OTA. Port of
// ios107-edition/ExperimentalOTAFeed.m. Serves the verified candidate ZIP to
// the 1.1.1(586) host over 127.0.0.1 only, after route-hash-586.mjs patched
// the host's two update-query routes to point at this feed. Everything fails
// closed when the host image, route patch or feed health does not match.

// Verifies the host binary carries the route-hash-586.mjs patch: the two
// production signApi routes replaced by same-length loopback URLs with the
// original Dart string hash, at the analyzed 1.1.1(586) offsets.
static inline BOOL TIOOTA586RouteFileMatches(NSString *file) {
    if (![file isKindOfClass:NSString.class] || file.length < 1) return NO;
    NSFileHandle *handle=[NSFileHandle fileHandleForReadingAtPath:file];BOOL ok=handle!=nil;
    @try {
        NSArray *offsets=@[@65889952,@50597376];
        NSArray *strings=@[@"http://127.0.0.1:18794/g/xxxxxxxA78p2M",@"http://127.0.0.1:18794/g/xxxxxxxxxxCCXhB"];
        NSArray *hashes=@[@352684455,@555237387];
        for(NSUInteger i=0;i<offsets.count&&ok;i++) {
            NSData *expected=[strings[i] dataUsingEncoding:NSASCIIStringEncoding];
            [handle seekToFileOffset:[offsets[i] unsignedLongLongValue]-12];
            NSData *record=[handle readDataOfLength:12+expected.length];
            if(record.length!=12+expected.length){ok=NO;break;}
            uint32_t hash;uint64_t length;memcpy(&hash,record.bytes,4);memcpy(&length,(const uint8_t *)record.bytes+4,8);
            ok=hash==[hashes[i] unsignedIntValue]&&length==expected.length*2&&
                !memcmp((const uint8_t *)record.bytes+12,expected.bytes,expected.length);
        }
    }@catch(NSException *e){(void)e;ok=NO;}@finally{[handle closeFile];}
    return ok;
}

@interface TIOOTA586Feed : NSObject
@property(nonatomic,readonly)uint16_t port;
@property(nonatomic,readonly)NSDictionary *status;
- (BOOL)startOnPort:(uint16_t)port error:(NSError **)error;
- (BOOL)armArchive:(NSURL *)url lifetime:(NSTimeInterval)seconds error:(NSError **)error;
- (BOOL)checkHealth;
- (void)disarm;
- (void)stop;
@end

// {bootstrapEligible, running, healthPassed, armed, reason, startAttempts, ...}
NSDictionary *TIOOTA586FeedStatus(void);
// Stop serving and drop the armed archive. Never restores anything.
void TIOOTA586FeedDisarm(void);
// protected + gate stage 0 + listener + synchronous health + verified archive + arm(900 s).
BOOL TIOOTA586BeginFeedPreparation(NSError **error);
// Capture before enqueueing work. Cancellation invalidates queued and in-flight preparations.
BOOL TIOOTA586FeedPreparing(void);
NSUInteger TIOOTA586PreparationEpoch(void);
BOOL TIOOTA586PrepareIfCurrent(NSUInteger epoch, NSError **error);
// Build a JSON-serializable preparation status snapshot without raw NSData blobs.
NSDictionary *TIOOTA586BuildFeedReport(NSURL *storeDirectory, NSURL *payloadsDirectory);
// Refresh preparation-status.json asynchronously on device.
void TIOOTA586RefreshFeedReport(void);
// One-shot entry bootstrap: verifies host identity and the patched route
// strings before the listener may ever start. Safe to call repeatedly.
void TIOOTA586FeedBootstrapIfMarked(void);

#if defined(CHEATER_OTA586_TEST_HOOKS) && !TARGET_OS_IPHONE
void TIOOTA586TestResetFeed(uint16_t port);
void TIOOTA586TestBootstrapFeedNow(void);
void TIOOTA586TestBeforeReportWrite(dispatch_block_t hook);
#endif
