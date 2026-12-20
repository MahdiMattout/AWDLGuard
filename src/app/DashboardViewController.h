#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface DashboardViewController : NSViewController
@property (nonatomic, copy, nullable) void (^onGuardChanged)(BOOL enabled);
@property (nonatomic, copy, nullable) void (^onTargetChanged)(NSString *host);

// nil means the daemon could not be reached.
- (void)updateWithStatus:(nullable NSDictionary *)status;
@end

NS_ASSUME_NONNULL_END
