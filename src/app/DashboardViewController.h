#import <Cocoa/Cocoa.h>

#import "HelperManager.h"

NS_ASSUME_NONNULL_BEGIN

@interface DashboardViewController : NSViewController
@property (nonatomic, copy, nullable) void (^onGuardChanged)(BOOL enabled);
@property (nonatomic, copy, nullable) void (^onTargetChanged)(NSString *host);
@property (nonatomic, copy, nullable) void (^onInstallHelper)(void);
@property (nonatomic, copy, nullable) void (^onUninstallHelper)(void);
@property (nonatomic, copy, nullable) void (^onOpenDashboard)(void);

// nil means the daemon could not be reached.
- (void)updateWithStatus:(nullable NSDictionary *)status;
- (void)setHelperState:(AGHelperState)state daemonVersion:(NSString *)daemonVersion;
@end

NS_ASSUME_NONNULL_END
