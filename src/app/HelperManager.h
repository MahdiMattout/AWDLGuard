#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, AGHelperState) {
    AGHelperStateNotInstalled,
    AGHelperStateNotRunning,
    AGHelperStateOutdated,
    AGHelperStateReady,
};

// Installs, updates and removes the root daemon that ships inside the app
// bundle (Contents/Resources/helper), using the macOS admin password prompt.
@interface HelperManager : NSObject

+ (NSString *)appVersion;

// status is the daemon's STATUS reply, or nil if it could not be reached.
+ (AGHelperState)stateForStatus:(nullable NSDictionary *)status;

// YES while the app runs from the disk image (or Gatekeeper's translocation).
+ (BOOL)runningFromDiskImage;

// Each shows the admin prompt and blocks until the script finishes.
// Return NO with *error nil when the user cancelled the prompt.
+ (BOOL)installHelper:(NSError *_Nullable *_Nullable)error;
+ (BOOL)uninstallHelper:(NSError *_Nullable *_Nullable)error;

@end

NS_ASSUME_NONNULL_END
