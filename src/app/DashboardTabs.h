#import <Cocoa/Cocoa.h>

// The dashboard window's tabs. Each takes the daemon's JSON replies as they
// arrive (nil = the helper could not be reached).

NS_ASSUME_NONNULL_BEGIN

@interface OverviewTab : NSViewController
@property (nonatomic, copy, nullable) void (^onGuardChanged)(BOOL enabled);
@property (nonatomic, copy, nullable) void (^onShowTab)(NSInteger index);
- (void)updateStatus:(nullable NSDictionary *)status;
- (void)updateResults:(nullable NSArray<NSDictionary *> *)results;  // ABTEST RESULTS, oldest first
@end

@interface LatencyTab : NSViewController
- (void)updateStatus:(nullable NSDictionary *)status;
- (void)updateHistory:(nullable NSDictionary *)history;  // HISTORY reply
@end

@interface PingSavedTab : NSViewController
@property (nonatomic, copy, nullable) void (^onCommand)(NSString *command);
- (void)updateStatus:(nullable NSDictionary *)status;
- (void)updateResults:(nullable NSArray<NSDictionary *> *)results;
@end

@interface AppsTab : NSViewController
- (void)updateStatus:(nullable NSDictionary *)status;
- (void)updateGames:(nullable NSDictionary *)games;                  // GAMES reply
- (void)updateNetUsage:(nullable NSArray<NSDictionary *> *)rows;    // {process, pid, in, out}, bytes per second
@end

@interface ActivityTab : NSViewController
- (void)updateEvents:(nullable NSDictionary *)events;  // EVENTS reply
@end

// Lays out a tab: a vertical stack with standard margins filling the view.
NSStackView *AGTabStack(NSView *root);

NS_ASSUME_NONNULL_END
