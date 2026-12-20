#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Sends a command to the daemon; `done` runs on the main queue with the parsed reply (nil if unreachable).
typedef void (^AGRequest)(NSString *command, void (^done)(NSDictionary *_Nullable reply));

// The desktop dashboard: Overview, Latency, Ping Saved, Apps and Activity tabs.
@interface DashboardWindowController : NSWindowController <NSWindowDelegate, NSToolbarDelegate>

// `request` is for queries (HISTORY, EVENTS, ...); `command` for actions whose
// STATUS reply should reach the whole app (GUARD ON, ABTEST START n, ...).
- (instancetype)initWithRequest:(AGRequest)request command:(void (^)(NSString *command))command;

- (void)present;                                          // show and bring to front (with a Dock icon)
- (void)updateWithStatus:(nullable NSDictionary *)status;  // the app's 1-second STATUS poll
- (void)selectTab:(NSInteger)index;
@property (nonatomic, readonly, getter=isVisible) BOOL visible;

@end

NS_ASSUME_NONNULL_END
