#import <Foundation/Foundation.h>
// 586 experimental OTA flash gate. Port of ios107-edition/ExperimentalOTAFlash.h
// (unified iOS v2 principle): the official host drives all business-9 transfer
// frames; this plugin only runs a loopback update feed, byte-verifies every
// outgoing frame against the staged candidate. Release requires a fresh idle
// readback and R3 capabilities, neither of which attests to a particular ZIP.

#if defined(CHEATER_OTA586_TEST_HOOKS) && TARGET_OS_IPHONE
#error "CHEATER_OTA586_TEST_HOOKS is forbidden on iOS device/simulator builds"
#endif

// Frame codec: tag 1 version must be 1, tag 2 type nonzero, tags 3/4
// length-delimited, tag 6 must be zero, no duplicates, 4..65536 bytes.
NSDictionary *TIOOTA586DecodeFrame(NSData *data);
NSData *TIOOTA586EncodeFrame(NSUInteger type, NSData *json, NSData *binary);

BOOL TIOOTA586AutoUpdateDisabled(NSDictionary *preferences);

typedef void (^TIOOTA586Receipt)(id result);
@interface TIOOTA586Gate : NSObject
// Stage the pinned payload directory and open the 900 s arm window.
- (BOOL)prepareDirectory:(NSURL *)directory device:(NSString *)device uptime:(NSTimeInterval)now error:(NSError **)error;
- (BOOL)check:(NSData *)payload device:(NSString *)device uptime:(NSTimeInterval)now receipt:(TIOOTA586Receipt *)receipt;
#if !TARGET_OS_IPHONE
- (BOOL)allows:(NSData *)payload device:(NSString *)device uptime:(NSTimeInterval)now;
#endif
- (NSDictionary *)status;
- (NSUInteger)currentStage;
- (NSString *)authorizedDevice;
- (BOOL)cancel;
- (BOOL)releaseDevice:(NSString *)device uptime:(NSTimeInterval)now error:(NSError **)error;
- (void)observeEvent:(NSDictionary *)event uptime:(NSTimeInterval)now;
- (NSUUID *)requestReadback:(NSUInteger)type device:(NSString *)device uptime:(NSTimeInterval)now;
- (void)readbackResult:(NSUUID *)token type:(NSUInteger)type accepted:(BOOL)ok;
- (BOOL)transferIdleConfirmedAt:(NSTimeInterval)now;
- (BOOL)freshBoot:(NSTimeInterval)now;
- (BOOL)recoveryAllowed:(NSString *)device uptime:(NSTimeInterval)now;
- (BOOL)isArmed;
- (BOOL)isStarted;
@end

// Build and runtime host gates: experimental flash builds stay gated (fail-closed)
// even if Info.plist is mismatched; protected/authorize/feed additionally require
// exact Info.plist markers, Runner LC_UUID and patched App.framework routes.
id TIOOTA586TransactionLock(void);
BOOL TIOOTA586Build(void);
BOOL TIOOTA586HostMatches(NSDictionary *infoDictionary);
BOOL TIOOTA586RuntimeHostVerified(void);
BOOL TIOOTA586Protected(void);
NSUInteger TIOOTA586CurrentStage(void);
NSURL *TIOOTA586ActiveStoreDirectory(void);

// Hook-side verdicts, called from Lens523's method/event interceptors.
BOOL TIOOTA586FileCallBlocked(NSString *method, NSUInteger stage);
BOOL TIOOTA586ObserveCall(id plugin, NSString *method, NSDictionary *args, TIOOTA586Receipt *receipt);
void TIOOTA586ObserveEvent(NSDictionary *event);
BOOL TIOOTA586IsEmptyVersionQuery(NSData *payload);

// Transport-hook readiness (set once Lens523 has installed the interceptors).
void TIOOTA586RecordTransportHookReady(void);
NSDictionary *TIOOTA586GuardStatus(void);

// Payload directory verification (pinned T10813-CROWN-R3-layout1 members).
NSDictionary<NSString *, NSData *> *TIOOTA586CheckPayloadsDirectory(NSURL *directory, NSError **error);
NSDictionary *TIOOTA586PayloadsDirectoryReport(NSURL *directory, NSError **error);
NSArray<NSString *> *TIOOTA586InspectOTARootEntries(NSURL *otaRootDirectory);
NSURL *TIOOTA586PayloadsDirectory(void);

BOOL TIOOTA586Authorize(NSString *confirmation, NSString *device, NSUInteger preparation, NSUInteger probes, NSError **error);
BOOL TIOOTA586DashboardBlocked(void);
NSUInteger TIOOTA586DashboardEpoch(void);
BOOL TIOOTA586Cancel(void);
BOOL TIOOTA586Release(NSString *device, NSTimeInterval now, NSError **error);
BOOL TIOOTA586SendProbe(NSUInteger type, NSString *device);
BOOL TIOOTA586FreshBoot(NSTimeInterval now);
// Auto-update interlock evidence: local preferences or a recent line written by the
// official firmware page itself ("AutoFirmwarePage: load autoUpdate=false").
NSDictionary *TIOOTA586AutomaticUpdateEvidence(void);
BOOL TIOOTA586AutomaticUpdateOff(void);
BOOL TIOOTA586RecoveryAllowed(NSString *device, NSTimeInterval now);
NSDictionary *TIOOTA586Status(void);
// Provided by ExperimentalOTAFeed586.m: {bootstrapEligible, running, healthPassed, ...}.
NSDictionary *TIOOTA586FeedStatus(void);

#if defined(CHEATER_OTA586_TEST_HOOKS) && !TARGET_OS_IPHONE
void TIOOTA586TestBeforeAuthorizeCommit(dispatch_block_t hook);
void TIOOTA586TestResetAll(void);
void TIOOTA586TestConfigureHost(NSDictionary *info, BOOL imageMatches, BOOL routeMatches);
void TIOOTA586TestSetUptime(NSTimeInterval uptime);
void TIOOTA586TestSetPreferences(NSDictionary *preferences);
void TIOOTA586TestSetDirectories(NSURL *storeDirectory, NSURL *payloadsDirectory);
void TIOOTA586TestSetAppLogRoot(NSURL *appLogRoot);
#endif
