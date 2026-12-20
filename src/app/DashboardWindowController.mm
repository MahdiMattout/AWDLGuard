#import "DashboardWindowController.h"
#import "DashboardTabs.h"

#include "netusage.hpp"

static NSToolbarItemIdentifier const kTabsItem = @"tabs";
static const NSUInteger kSlowEvery = 5;  // HISTORY / EVENTS / GAMES every 5th status update
static const NSUInteger kNetTop = 40;    // rows in the network table

@implementation DashboardWindowController {
    AGRequest _request;
    void (^_command)(NSString *);
    NSTabViewController *_tabs;
    NSSegmentedControl *_switcher;
    OverviewTab *_overview;
    LatencyTab *_latency;
    PingSavedTab *_saved;
    AppsTab *_apps;
    ActivityTab *_activity;
    NSUInteger _ticks;
    NSString *_lastPhase;
    NSTimer *_netTimer;
    BOOL _netInFlight;
    dispatch_queue_t _netQueue;
}

- (instancetype)initWithRequest:(AGRequest)request command:(void (^)(NSString *))command {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 900, 640)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                        NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                                backing:NSBackingStoreBuffered
                                                  defer:YES];
    if (!(self = [super initWithWindow:w])) return nil;
    _request = [request copy];
    _command = [command copy];
    _netQueue = dispatch_queue_create("awdlguard.nettop", DISPATCH_QUEUE_SERIAL);

    _overview = [OverviewTab new];
    _latency = [LatencyTab new];
    _saved = [PingSavedTab new];
    _apps = [AppsTab new];
    _activity = [ActivityTab new];
    __weak DashboardWindowController *weakSelf = self;
    _overview.onGuardChanged = ^(BOOL on) { command(on ? @"GUARD ON" : @"GUARD OFF"); };
    _overview.onShowTab = ^(NSInteger i) { [weakSelf selectTab:i]; };
    _saved.onCommand = ^(NSString *cmd) { command(cmd); };

    _tabs = [NSTabViewController new];
    _tabs.tabStyle = NSTabViewControllerTabStyleUnspecified;
    _tabs.transitionOptions = NSViewControllerTransitionNone;
    NSArray *titles = @[ @"Overview", @"Latency", @"Ping Saved", @"Apps", @"Activity" ];
    NSArray *controllers = @[ _overview, _latency, _saved, _apps, _activity ];
    for (NSUInteger i = 0; i < titles.count; ++i) {
        NSTabViewItem *item = [NSTabViewItem tabViewItemWithViewController:controllers[i]];
        item.label = titles[i];
        [_tabs addTabViewItem:item];
    }

    _switcher = [NSSegmentedControl segmentedControlWithLabels:titles
                                                  trackingMode:NSSegmentSwitchTrackingSelectOne
                                                        target:self
                                                        action:@selector(switcherChanged:)];
    _switcher.selectedSegment = 0;
    _switcher.segmentDistribution = NSSegmentDistributionFillEqually;

    w.title = @"AWDLGuard";
    w.releasedWhenClosed = NO;
    w.delegate = self;
    w.contentViewController = _tabs;
    w.contentMinSize = NSMakeSize(820, 600);
    [w setContentSize:NSMakeSize(900, 640)];
    w.toolbarStyle = NSWindowToolbarStyleUnified;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"AWDLGuardDashboard"];
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.centeredItemIdentifier = kTabsItem;
    toolbar.allowsUserCustomization = NO;
    w.toolbar = toolbar;
    w.frameAutosaveName = @"AWDLGuardDashboard";
    if (![w setFrameUsingName:w.frameAutosaveName]) [w center];
    return self;
}

#pragma mark - Toolbar

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return @[ NSToolbarFlexibleSpaceItemIdentifier, kTabsItem, NSToolbarFlexibleSpaceItemIdentifier ];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar
        itemForItemIdentifier:(NSToolbarItemIdentifier)ident
    willBeInsertedIntoToolbar:(BOOL)flag {
    if (![ident isEqualToString:kTabsItem]) return nil;
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:ident];
    item.view = _switcher;
    item.label = @"View";
    return item;
}

- (void)switcherChanged:(NSSegmentedControl *)sender {
    [self selectTab:sender.selectedSegment];
}

- (void)selectTab:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_tabs.tabViewItems.count) return;
    _tabs.selectedTabViewItemIndex = index;
    _switcher.selectedSegment = index;
    if (_tabs.tabViewItems[(NSUInteger)index].viewController == _apps) [self sampleNetUsage];
}

// View menu: Overview ⌘1 … Activity ⌘5 (tag = tab index).
- (IBAction)selectDashboardTab:(NSMenuItem *)sender {
    [self selectTab:sender.tag];
}

#pragma mark - Showing and hiding

- (BOOL)isVisible {
    return self.window.isVisible;
}

- (void)present {
    NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    [self refreshAll];
    if (!_netTimer) {
        _netTimer = [NSTimer scheduledTimerWithTimeInterval:3 target:self selector:@selector(sampleNetUsage)
                                                   userInfo:nil repeats:YES];
        _netTimer.tolerance = 0.5;
    }
}

- (void)windowWillClose:(NSNotification *)note {
    [_netTimer invalidate];
    _netTimer = nil;
    // Back to a menu bar app: no Dock icon, no menu bar while the window is closed.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.window.isVisible) NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    });
}

#pragma mark - Data

- (void)updateWithStatus:(NSDictionary *)st {
    if (!self.isVisible) return;
    [_overview updateStatus:st];
    [_latency updateStatus:st];
    [_saved updateStatus:st];
    [_apps updateStatus:st];

    // Fetch the new result as soon as an A/B test finishes.
    NSString *phase = st[@"abtest"][@"phase"];
    if (_lastPhase && ![_lastPhase isEqualToString:@"idle"] && [phase isEqualToString:@"idle"]) [self refreshResults];
    _lastPhase = phase;

    if (++_ticks % kSlowEvery == 0) [self refreshSlow];
}

- (void)refreshAll {
    [self refreshSlow];
    [self refreshResults];
    [self sampleNetUsage];
}

- (void)refreshSlow {
    [self query:@"HISTORY" apply:^(DashboardWindowController *me, NSDictionary *r) { [me->_latency updateHistory:r]; }];
    [self query:@"EVENTS" apply:^(DashboardWindowController *me, NSDictionary *r) { [me->_activity updateEvents:r]; }];
    [self query:@"GAMES" apply:^(DashboardWindowController *me, NSDictionary *r) { [me->_apps updateGames:r]; }];
}

- (void)refreshResults {
    [self query:@"ABTEST RESULTS" apply:^(DashboardWindowController *me, NSDictionary *r) {
        [me->_overview updateResults:r[@"results"]];
        [me->_saved updateResults:r[@"results"]];
    }];
}

// Runs a query and hands the reply (nil unless "ok") to `apply` on the main queue.
- (void)query:(NSString *)command apply:(void (^)(DashboardWindowController *me, NSDictionary *_Nullable reply))apply {
    __weak DashboardWindowController *weakSelf = self;
    _request(command, ^(NSDictionary *reply) {
        DashboardWindowController *me = weakSelf;
        if (me) apply(me, [reply[@"ok"] boolValue] ? reply : nil);
    });
}

- (void)sampleNetUsage {
    if (_netInFlight || !self.isVisible || _tabs.selectedTabViewItemIndex != 3) return;
    _netInFlight = YES;
    dispatch_async(_netQueue, ^{
        const auto sample = awdl::sample_net_usage(1);
        NSMutableArray *rows = nil;
        if (sample) {
            rows = [NSMutableArray array];
            for (const auto &u : awdl::aggregate_by_process(*sample)) {
                if (rows.count >= kNetTop) break;
                [rows addObject:@{
                    @"process" : @(u.process.c_str()) ?: @"?",
                    @"pid" : @(u.pid),
                    @"in" : @(u.bytes_in),
                    @"out" : @(u.bytes_out),
                }];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_netInFlight = NO;
            [self->_apps updateNetUsage:rows];
        });
    });
}

@end
