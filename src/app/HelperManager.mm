#import "HelperManager.h"

#include "helper.hpp"

static NSString *const kLaunchdPlist = @"/Library/LaunchDaemons/local.awdlguard.daemon.plist";

@implementation HelperManager

+ (NSString *)appVersion {
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"";
}

+ (AGHelperState)stateForStatus:(NSDictionary *)status {
    NSString *daemonVersion = [status[@"version"] isKindOfClass:NSString.class] ? status[@"version"] : @"";
    const bool plist = [NSFileManager.defaultManager fileExistsAtPath:kLaunchdPlist];
    switch (awdl::helper_state(status != nil, daemonVersion.UTF8String, self.appVersion.UTF8String, plist)) {
        case awdl::HelperState::Ready: return AGHelperStateReady;
        case awdl::HelperState::Outdated: return AGHelperStateOutdated;
        case awdl::HelperState::NotRunning: return AGHelperStateNotRunning;
        case awdl::HelperState::NotInstalled: return AGHelperStateNotInstalled;
    }
    return AGHelperStateNotInstalled;
}

+ (BOOL)runningFromDiskImage {
    return awdl::running_from_disk_image(NSBundle.mainBundle.bundlePath.UTF8String);
}

+ (BOOL)runScript:(const char *)script prompt:(const char *)prompt error:(NSError **)error {
    if (error) *error = nil;
    const std::string command = awdl::helper_shell_command(NSBundle.mainBundle.bundlePath.UTF8String, script);
    const std::string source = "do shell script " + awdl::applescript_quote(command) + " with prompt " +
                               awdl::applescript_quote(prompt) + " with administrator privileges";

    NSAppleScript *as = [[NSAppleScript alloc] initWithSource:@(source.c_str())];
    NSDictionary *info = nil;
    if ([as executeAndReturnError:&info]) return YES;

    const NSInteger code = [info[NSAppleScriptErrorNumber] integerValue];
    if (code == -128) return NO;  // user pressed Cancel
    if (error) {
        NSString *msg = info[NSAppleScriptErrorMessage] ?: @"The helper script failed.";
        *error = [NSError errorWithDomain:@"AWDLGuard" code:code userInfo:@{NSLocalizedDescriptionKey : msg}];
    }
    return NO;
}

+ (BOOL)installHelper:(NSError **)error {
    return [self runScript:"install-helper.sh"
                    prompt:"AWDLGuard wants to install its background helper, which keeps AWDL turned off."
                     error:error];
}

+ (BOOL)uninstallHelper:(NSError **)error {
    return [self runScript:"uninstall-helper.sh"
                    prompt:"AWDLGuard wants to remove its background helper and turn AWDL back on."
                     error:error];
}

@end
