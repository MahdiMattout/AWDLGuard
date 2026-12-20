#import "AppDelegate.h"
#import "DashboardViewController.h"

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
    BOOL _hasStatus;  // NO until the first reply; keeps a command error visible for a moment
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
    [self updateStatusItem:st];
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
