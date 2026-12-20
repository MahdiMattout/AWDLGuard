#import "AppDelegate.h"
#import "DashboardViewController.h"
#import "HelperManager.h"

#include "ipc.hpp"

#include <string>

static NSDictionary *ParseStatus(const std::optional<std::string> &resp) {
    if (!resp) return nil;
    NSData *data = [NSData dataWithBytes:resp->data() length:resp->size()];
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}

@implementation AppDelegate {
    NSStatusItem *_item;
    NSPopover *_popover;
    DashboardViewController *_dashboard;
    NSTimer *_timer;
    dispatch_queue_t _ipcQueue;
    BOOL _pollInFlight;
    BOOL _promptedThisLaunch;  // the install/update alert is shown at most once per launch
    BOOL _helperBusy;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _ipcQueue = dispatch_queue_create("awdlguard.ipc", DISPATCH_QUEUE_SERIAL);

    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _item.button.target = self;
    _item.button.action = @selector(togglePopover:);
    _item.button.imagePosition = NSImageLeading;
    _item.button.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];

    _dashboard = [DashboardViewController new];
    __weak AppDelegate *weakSelf = self;
    _dashboard.onGuardChanged = ^(BOOL on) { [weakSelf send:on ? @"GUARD ON" : @"GUARD OFF"]; };
    _dashboard.onTargetChanged = ^(NSString *host) { [weakSelf send:[@"TARGET " stringByAppendingString:host]]; };
    _dashboard.onInstallHelper = ^{ [weakSelf installHelper]; };
    _dashboard.onUninstallHelper = ^{ [weakSelf confirmUninstallHelper]; };

    _popover = [NSPopover new];
    _popover.behavior = NSPopoverBehaviorTransient;
    _popover.animates = NO;
    _popover.contentViewController = _dashboard;

    [self apply:nil];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(poll) userInfo:nil repeats:YES];
    _timer.tolerance = 0.2;
    [self poll];
}

- (void)togglePopover:(id)sender {
    if (_popover.shown) {
        [_popover performClose:sender];
    } else {
        [_popover showRelativeToRect:_item.button.bounds ofView:_item.button preferredEdge:NSRectEdgeMinY];
        [_popover.contentViewController.view.window makeKeyWindow];
    }
}

#pragma mark - Daemon I/O

- (void)poll {
    if (_pollInFlight) return;
    _pollInFlight = YES;
    dispatch_async(_ipcQueue, ^{
        NSDictionary *st = ParseStatus(ipc::request("STATUS", ipc::socket_path()));
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_pollInFlight = NO;
            [self apply:st];
            [self promptForHelperIfNeeded:st];
        });
    });
}

- (void)send:(NSString *)command {
    const std::string cmd = command.UTF8String;
    dispatch_async(_ipcQueue, ^{
        NSDictionary *st = ParseStatus(ipc::request(cmd, ipc::socket_path()));
        dispatch_async(dispatch_get_main_queue(), ^{ [self apply:st]; });
    });
}

- (void)apply:(NSDictionary *)st {
    [_dashboard updateWithStatus:st];
    [_dashboard setHelperState:[HelperManager stateForStatus:st] daemonVersion:st[@"version"] ?: @""];
    [self updateStatusItem:st];
}

#pragma mark - Helper install / update / removal

- (void)promptForHelperIfNeeded:(NSDictionary *)st {
    if (_promptedThisLaunch || _helperBusy) return;
    _promptedThisLaunch = YES;
    const AGHelperState state = [HelperManager stateForStatus:st];
    if (state == AGHelperStateReady) return;

    NSAlert *alert = [NSAlert new];
    if (HelperManager.runningFromDiskImage) {
        alert.messageText = @"Move AWDLGuard to Applications";
        alert.informativeText = @"Drag AWDLGuard from the disk image into your Applications folder, "
                                @"then open it from there. It will offer to install its helper.";
        [alert addButtonWithTitle:@"OK"];
        [self presentAlert:alert];
        return;
    }
    if (state == AGHelperStateOutdated) {
        alert.messageText = @"Update the AWDLGuard helper?";
        alert.informativeText = [NSString stringWithFormat:
            @"The background helper (%@) doesn't match this version of the app (%@). "
            @"Updating needs your administrator password.",
            [st[@"version"] length] ? st[@"version"] : @"0.1", HelperManager.appVersion];
        [alert addButtonWithTitle:@"Update Helper"];
    } else {
        alert.messageText = @"Install the AWDLGuard helper?";
        alert.informativeText = @"AWDLGuard needs a small background helper that runs as root to keep AWDL "
                                @"(awdl0) turned off. Installing it needs your administrator password.\n\n"
                                @"While the helper runs, AirDrop, AirPlay to Mac, Sidecar and Universal Control "
                                @"are unavailable. You can switch the guard off at any time.";
        [alert addButtonWithTitle:@"Install Helper"];
    }
    [alert addButtonWithTitle:@"Not Now"];
    if ([self presentAlert:alert] == NSAlertFirstButtonReturn) [self installHelper];
}

- (NSModalResponse)presentAlert:(NSAlert *)alert {
    [NSApp activateIgnoringOtherApps:YES];
    return [alert runModal];
}

- (void)installHelper {
    if (_helperBusy) return;
    _helperBusy = YES;
    [_popover performClose:nil];
    [NSApp activateIgnoringOtherApps:YES];
    NSError *err = nil;
    const BOOL ok = [HelperManager installHelper:&err];
    _helperBusy = NO;
    if (!ok && err) [self showFailure:@"Couldn't install the helper" error:err];
    [self poll];
}

- (void)confirmUninstallHelper {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Uninstall the AWDLGuard helper?";
    alert.informativeText = @"The background helper and its settings are removed and AWDL is turned back on. "
                            @"The app stays; drag it to the Trash to remove it completely.";
    [alert addButtonWithTitle:@"Uninstall"];
    [alert addButtonWithTitle:@"Cancel"];
    alert.buttons.firstObject.hasDestructiveAction = YES;
    if ([self presentAlert:alert] != NSAlertFirstButtonReturn) return;

    _helperBusy = YES;
    NSError *err = nil;
    const BOOL ok = [HelperManager uninstallHelper:&err];
    _helperBusy = NO;
    if (!ok && err) [self showFailure:@"Couldn't uninstall the helper" error:err];
    [self poll];
}

- (void)showFailure:(NSString *)title error:(NSError *)err {
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = title;
    alert.informativeText = err.localizedDescription;
    [self presentAlert:alert];
}

- (void)updateStatusItem:(NSDictionary *)st {
    NSString *symbol;
    NSString *title = @"";
    if (!st) {
        symbol = @"exclamationmark.triangle";
    } else {
        const BOOL guard = [st[@"guard"] boolValue];
        const BOOL awdlUp = [st[@"awdl"] isEqualToString:@"up"];
        symbol = (guard && !awdlUp) ? @"antenna.radiowaves.left.and.right.slash" : @"antenna.radiowaves.left.and.right";
        const double last = [st[@"stats"][@"last"] doubleValue];
        if (last >= 0) title = [NSString stringWithFormat:@" %.0f ms", last];
        else if ([st[@"samples"] count] > 0) title = @" lost";
    }
    NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:@"AWDLGuard"];
    [img setTemplate:YES];
    _item.button.image = img;
    _item.button.title = title;
}

@end
