#import "AppDelegate.h"
#import "DashboardViewController.h"
#import "DashboardWindowController.h"
#import "HelperManager.h"

#include "ipc.hpp"

#include <string>

static NSDictionary *ParseStatus(const std::optional<std::string> &resp) {
    if (!resp) return nil;
    NSData *data = [NSData dataWithBytes:resp->data() length:resp->size()];
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [obj isKindOfClass:NSDictionary.class] ? obj : nil;
}

// Shown in the Dock (while the dashboard is open), the About panel and alerts.
static NSImage *AppIcon(void) {
    return [NSImage imageWithSize:NSMakeSize(512, 512) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 40, 40) xRadius:100 yRadius:100];
        NSGradient *g = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:0.13 green:0.45 blue:0.95 alpha:1]
                                                      endingColor:[NSColor colorWithSRGBRed:0.05 green:0.75 blue:0.65 alpha:1]];
        [g drawInBezierPath:bg angle:-60];
        NSImageSymbolConfiguration *cfg = [[NSImageSymbolConfiguration configurationWithPointSize:230 weight:NSFontWeightSemibold]
            configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[ NSColor.whiteColor ]]];
        NSImage *sym = [[NSImage imageWithSystemSymbolName:@"antenna.radiowaves.left.and.right.slash"
                                  accessibilityDescription:nil] imageWithSymbolConfiguration:cfg];
        const NSSize s = sym.size;
        [sym drawInRect:NSMakeRect(NSMidX(r) - s.width / 2, NSMidY(r) - s.height / 2, s.width, s.height)];
        return YES;
    }];
}

// Only visible while the dashboard window is open (the app is a menu bar app otherwise).
static NSMenu *MainMenu(void) {
    NSMenu *bar = [NSMenu new];

    NSMenu *app = [[NSMenu alloc] initWithTitle:@"AWDLGuard"];
    [app addItemWithTitle:@"About AWDLGuard" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"Hide AWDLGuard" action:@selector(hide:) keyEquivalent:@"h"];
    [app addItemWithTitle:@"Quit AWDLGuard" action:@selector(terminate:) keyEquivalent:@"q"];
    [bar addItemWithTitle:@"" action:nil keyEquivalent:@""].submenu = app;

    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [bar addItemWithTitle:@"Edit" action:nil keyEquivalent:@""].submenu = edit;

    NSMenu *view = [[NSMenu alloc] initWithTitle:@"View"];
    NSArray *tabs = @[ @"Overview", @"Latency", @"Ping Saved", @"Apps", @"Activity" ];
    for (NSUInteger i = 0; i < tabs.count; ++i) {
        NSMenuItem *item = [view addItemWithTitle:tabs[i] action:@selector(selectDashboardTab:)
                                    keyEquivalent:[NSString stringWithFormat:@"%lu", (unsigned long)i + 1]];
        item.tag = (NSInteger)i;
    }
    [bar addItemWithTitle:@"View" action:nil keyEquivalent:@""].submenu = view;

    NSMenu *window = [[NSMenu alloc] initWithTitle:@"Window"];
    [window addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [window addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    [bar addItemWithTitle:@"Window" action:nil keyEquivalent:@""].submenu = window;
    NSApp.windowsMenu = window;
    return bar;
}

@implementation AppDelegate {
    NSStatusItem *_item;
    NSPopover *_popover;
    DashboardViewController *_dashboard;
    DashboardWindowController *_window;
    NSTimer *_timer;
    dispatch_queue_t _ipcQueue;
    BOOL _pollInFlight;
    BOOL _promptedThisLaunch;  // the install/update alert is shown at most once per launch
    BOOL _helperBusy;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _ipcQueue = dispatch_queue_create("awdlguard.ipc", DISPATCH_QUEUE_SERIAL);
    NSApp.applicationIconImage = AppIcon();
    NSApp.mainMenu = MainMenu();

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
    _dashboard.onOpenDashboard = ^{ [weakSelf showDashboard:nil]; };

    _popover = [NSPopover new];
    _popover.behavior = NSPopoverBehaviorTransient;
    _popover.animates = NO;
    _popover.contentViewController = _dashboard;

    [self apply:nil];
    // `open AWDLGuard.app --args -OpenDashboardAtLaunch YES` (or the defaults key) opens the window right away.
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"OpenDashboardAtLaunch"]) [self showDashboard:nil];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(poll) userInfo:nil repeats:YES];
    _timer.tolerance = 0.2;
    [self poll];
}

// Opening the app again (Finder, Spotlight, Dock) shows the dashboard window.
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
    [self showDashboard:nil];
    return NO;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
    return NO;  // the menu bar item stays
}

- (IBAction)showDashboard:(id)sender {
    [_popover performClose:nil];
    if (!_window) {
        __weak AppDelegate *weakSelf = self;
        _window = [[DashboardWindowController alloc]
            initWithRequest:^(NSString *command, void (^done)(NSDictionary *)) { [weakSelf request:command done:done]; }
                    command:^(NSString *command) { [weakSelf send:command]; }];
    }
    [_window present];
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

- (void)request:(NSString *)command done:(void (^)(NSDictionary *))done {
    const std::string cmd = command.UTF8String;
    dispatch_async(_ipcQueue, ^{
        NSDictionary *reply = ParseStatus(ipc::request(cmd, ipc::socket_path()));
        dispatch_async(dispatch_get_main_queue(), ^{ done(reply); });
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
    [_window updateWithStatus:st];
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
