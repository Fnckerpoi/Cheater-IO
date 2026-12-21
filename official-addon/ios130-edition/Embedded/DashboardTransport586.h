#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Only experimental 586 builds can bind a route. A token identifies exactly
// one observed plugin, device and OTA epoch. No installation or write API.
BOOL TIODashboard586Enabled(void);
/// True only during host invocation. Check under TIOOTA586TransactionLock() before preparing.
BOOL TIODashboard586Dispatching(void);

/// Both callbacks run on the main thread. An invalidation refers only to the
/// retired token, even when the same device has already reconnected.
void TIODashboard586SetHandlers(void (^ _Nullable receive)(NSString *device, NSUUID *route, NSData *payload),
                                void (^ _Nullable invalidate)(NSUUID *route));

void TIODashboard586ObserveCall(id _Nullable plugin, NSString *method, NSDictionary *arguments);
void TIODashboard586ObserveEvent(NSDictionary *event);

/// nil if there is no live outbound route to this device or OTA intervened.
NSUUID * _Nullable TIODashboard586CurrentRoute(NSString *device);

/// Returns one live business-15 device/token pair, optionally requiring inbound activity on that token.
NSUUID * _Nullable TIODashboard586ProbeRoute(BOOL requireInbound, NSString * _Nullable * _Nonnull device);

/// Passive structural categories only. Never used for session or ownership decisions.
BOOL TIODashboard586RecordShape(NSUUID *route, NSDictionary<NSString *, NSNumber *> *fields);
NSDictionary<NSString *, NSNumber *> *TIODashboard586Shape(NSUUID * _Nullable route);

/// Main thread only. NO means dispatch did not start. Otherwise done reports
/// explicit host acceptance, independently of a matching device receipt.
BOOL TIODashboard586SendQuery(uint32_t sequence, NSString *device, NSUUID *route, void (^done)(BOOL ok));

NS_ASSUME_NONNULL_END
