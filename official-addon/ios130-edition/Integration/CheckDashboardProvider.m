#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "TurboAssistant-Swift.h"

// Compile-only contract check. The stub never grants access or submits any frames.
@interface ContractProvider : NSObject <TIODashboardProvider>
@end
@implementation ContractProvider
- (NSUUID *)dashboardGrantWithBackgroundSensorOnly:(BOOL)sensorOnly { return nil; }
- (TIODashboardInstallations *)approvedInstallationsFor:(NSUUID *)grant { return nil; }
- (TIODashboardInstallations *)observedInstallationsOn:(NSUUID *)connection { return nil; }
- (BOOL)submitDashboardFrame:(NSData *)frame connection:(NSUUID *)link grant:(NSUUID *)grant
                 transaction:(NSUUID *)tx reply:(void (^)(NSUUID *, NSUUID *, NSData *))reply { return NO; }
- (void)cancelDashboardTransaction:(NSUUID *)tx {}
@end

void verifyHostContract(TIOHost523 *host, ContractProvider *provider) {
    NSUUID *token = [host startDashboardWithProvider:provider backgroundSensorOnly:NO reserveMS:50];
    if (token) {
        NSDictionary<NSString *, NSNumber *> *receipts = [host dashboardReceipts:token];
        (void)receipts;
        [host cancelDashboard:token];
    }
}
