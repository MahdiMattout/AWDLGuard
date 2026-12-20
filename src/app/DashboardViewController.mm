#import "DashboardViewController.h"
#import "GraphView.h"
#import "HelperManager.h"

#import <ServiceManagement/ServiceManagement.h>

static const CGFloat kWidth = 340;
static const CGFloat kPad = 14;

static NSTextField *Label(NSString *text, NSFont *font, NSColor *color) {
    NSTextField *l = [NSTextField labelWithString:text];
    l.font = font;
    l.textColor = color;
    return l;
}

static NSString *Ms(NSNumber *n) {
    const double v = n.doubleValue;
    return v < 0 ? @"—" : [NSString stringWithFormat:(v < 10 ? @"%.1f ms" : @"%.0f ms"), v];
}

static NSString *Ago(NSTimeInterval secs) {
    if (secs < 60) return [NSString stringWithFormat:@"%.0fs ago", secs];
    if (secs < 3600) return [NSString stringWithFormat:@"%.0fm ago", secs / 60];
    if (secs < 86400) return [NSString stringWithFormat:@"%.0fh ago", secs / 3600];
    return [NSString stringWithFormat:@"%.0fd ago", secs / 86400];
}

@implementation DashboardViewController {
    NSStackView *_stack;
    NSTextField *_pill;
    NSSwitch *_guardSwitch;
    NSTextField *_awdlValue;
    NSTextField *_blocksValue;
    NSTextField *_uptimeValue;
    GraphView *_graph;
    NSTextField *_statLast, *_statAvg, *_statJitter, *_statMax, *_statLoss;
    NSTextField *_targetField;
    NSTextField *_errorLabel;
    NSButton *_loginCheckbox;
    NSView *_banner;
    NSTextField *_bannerText;
    NSButton *_bannerButton;
    NSButton *_moreButton;
}

#pragma mark - Layout

- (NSStackView *)row:(NSString *)name value:(NSView *)value {
    NSTextField *l = Label(name, [NSFont systemFontOfSize:12], NSColor.secondaryLabelColor);
    [l setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *r = [NSStackView stackViewWithViews:@[ l, value ]];
    r.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    return r;
}

- (NSStackView *)statColumn:(NSString *)caption value:(NSTextField *__strong *)out {
    NSTextField *v = Label(@"—", [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightSemibold],
                           NSColor.labelColor);
    NSTextField *c = Label(caption, [NSFont systemFontOfSize:10], NSColor.secondaryLabelColor);
    NSStackView *col = [NSStackView stackViewWithViews:@[ v, c ]];
    col.orientation = NSUserInterfaceLayoutOrientationVertical;
    col.spacing = 1;
    *out = v;
    return col;
}

- (void)addFullWidth:(NSView *)v {
    // Horizontal rows must stretch their low-hugging first view so the last
    // view sits on the right edge (the default gravity distribution doesn't).
    if ([v isKindOfClass:NSStackView.class]) {
        NSStackView *sv = (NSStackView *)v;
        if (sv.orientation == NSUserInterfaceLayoutOrientationHorizontal &&
            sv.distribution == NSStackViewDistributionGravityAreas)
            sv.distribution = NSStackViewDistributionFill;
    }
    [_stack addArrangedSubview:v];
    [v.widthAnchor constraintEqualToConstant:kWidth - 2 * kPad].active = YES;
}

- (void)loadView {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kWidth, 420)];
    _stack = [NSStackView new];
    _stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _stack.alignment = NSLayoutAttributeLeading;
    _stack.spacing = 10;
    _stack.edgeInsets = NSEdgeInsetsMake(kPad, kPad, kPad, kPad);
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:_stack];
    [NSLayoutConstraint activateConstraints:@[
        [_stack.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [_stack.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [_stack.topAnchor constraintEqualToAnchor:root.topAnchor],
        [_stack.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [root.widthAnchor constraintEqualToConstant:kWidth],
    ]];

    // Header
    NSTextField *title = Label(@"AWDLGuard", [NSFont boldSystemFontOfSize:15], NSColor.labelColor);
    [title setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    _pill = Label(@"…", [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold], NSColor.secondaryLabelColor);
    NSStackView *header = [NSStackView stackViewWithViews:@[ title, _pill ]];
    [self addFullWidth:header];

    // Helper banner (hidden while the helper is installed and current)
    _bannerText = [NSTextField wrappingLabelWithString:@""];
    _bannerText.font = [NSFont systemFontOfSize:12];
    _bannerButton = [NSButton buttonWithTitle:@"Install Helper…" target:self action:@selector(installHelper:)];
    _bannerButton.bezelColor = NSColor.controlAccentColor;
    _bannerButton.keyEquivalent = @"\r";
    NSStackView *bannerStack = [NSStackView stackViewWithViews:@[ _bannerText, _bannerButton ]];
    bannerStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    bannerStack.alignment = NSLayoutAttributeLeading;
    bannerStack.spacing = 8;
    bannerStack.edgeInsets = NSEdgeInsetsMake(10, 10, 10, 10);
    bannerStack.wantsLayer = YES;
    bannerStack.layer.cornerRadius = 8;
    bannerStack.layer.backgroundColor = [NSColor.systemOrangeColor colorWithAlphaComponent:0.15].CGColor;
    _banner = bannerStack;
    [self addFullWidth:_banner];
    [_bannerText.widthAnchor constraintEqualToConstant:kWidth - 2 * kPad - 20].active = YES;
    _banner.hidden = YES;

    // Guard + state rows
    _guardSwitch = [NSSwitch new];
    _guardSwitch.controlSize = NSControlSizeSmall;
    _guardSwitch.target = self;
    _guardSwitch.action = @selector(guardToggled:);
    [self addFullWidth:[self row:@"Block AWDL" value:_guardSwitch]];

    _awdlValue = Label(@"—", [NSFont systemFontOfSize:12 weight:NSFontWeightMedium], NSColor.labelColor);
    [self addFullWidth:[self row:@"awdl0 interface" value:_awdlValue]];

    _blocksValue = Label(@"—", [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium], NSColor.labelColor);
    [self addFullWidth:[self row:@"Re-enables blocked" value:_blocksValue]];

    _uptimeValue = Label(@"—", [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular],
                         NSColor.secondaryLabelColor);
    [self addFullWidth:[self row:@"Daemon uptime" value:_uptimeValue]];

    NSBox *sep = [NSBox new];
    sep.boxType = NSBoxSeparator;
    [self addFullWidth:sep];

    // Latency
    NSTextField *latTitle = Label(@"Latency (last 2 min)", [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold],
                                  NSColor.labelColor);
    [_stack addArrangedSubview:latTitle];

    _graph = [GraphView new];
    [self addFullWidth:_graph];
    [_graph.heightAnchor constraintEqualToConstant:110].active = YES;

    NSStackView *stats = [NSStackView stackViewWithViews:@[
        [self statColumn:@"now" value:&_statLast],
        [self statColumn:@"avg 1m" value:&_statAvg],
        [self statColumn:@"jitter" value:&_statJitter],
        [self statColumn:@"max 1m" value:&_statMax],
        [self statColumn:@"loss" value:&_statLoss],
    ]];
    stats.distribution = NSStackViewDistributionFillEqually;
    [self addFullWidth:stats];

    // Target
    _targetField = [NSTextField textFieldWithString:@""];
    _targetField.placeholderString = @"1.1.1.1";
    _targetField.controlSize = NSControlSizeSmall;
    _targetField.font = [NSFont systemFontOfSize:12];
    _targetField.target = self;
    _targetField.action = @selector(targetSubmitted:);
    [_targetField setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSButton *setBtn = [NSButton buttonWithTitle:@"Set" target:self action:@selector(targetSubmitted:)];
    setBtn.controlSize = NSControlSizeSmall;
    NSTextField *targetLabel = Label(@"Ping", [NSFont systemFontOfSize:12], NSColor.secondaryLabelColor);
    NSStackView *targetRow = [NSStackView stackViewWithViews:@[ targetLabel, _targetField, setBtn ]];
    [self addFullWidth:targetRow];

    _errorLabel = [NSTextField wrappingLabelWithString:@""];
    _errorLabel.font = [NSFont systemFontOfSize:11];
    _errorLabel.textColor = NSColor.systemOrangeColor;
    _errorLabel.hidden = YES;
    [self addFullWidth:_errorLabel];

    NSBox *sep2 = [NSBox new];
    sep2.boxType = NSBoxSeparator;
    [self addFullWidth:sep2];

    // Footer
    _loginCheckbox = [NSButton checkboxWithTitle:@"Open at login" target:self action:@selector(loginToggled:)];
    _loginCheckbox.font = [NSFont systemFontOfSize:12];
    [_loginCheckbox setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    _moreButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"ellipsis.circle"
                                                      accessibilityDescription:@"More"]
                                     target:self
                                     action:@selector(showMoreMenu:)];
    _moreButton.bordered = NO;
    NSButton *dashboard = [NSButton buttonWithTitle:@"Open Dashboard"
                                              image:[NSImage imageWithSystemSymbolName:@"macwindow"
                                                              accessibilityDescription:nil]
                                             target:self
                                             action:@selector(openDashboard:)];
    dashboard.controlSize = NSControlSizeSmall;
    dashboard.font = [NSFont systemFontOfSize:11];
    [self addFullWidth:[NSStackView stackViewWithViews:@[ _loginCheckbox, dashboard, _moreButton ]]];

    self.view = root;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self.view layoutSubtreeIfNeeded];
    self.preferredContentSize = self.view.fittingSize;
}

- (void)viewWillAppear {
    [super viewWillAppear];
    _loginCheckbox.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled ? NSControlStateValueOn
                                                                                           : NSControlStateValueOff;
}

#pragma mark - Actions

- (void)guardToggled:(NSSwitch *)sender {
    if (self.onGuardChanged) self.onGuardChanged(sender.state == NSControlStateValueOn);
}

- (void)targetSubmitted:(id)sender {
    NSString *host = [_targetField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (host.length && self.onTargetChanged) self.onTargetChanged(host);
    [self.view.window makeFirstResponder:nil];
}

- (void)installHelper:(id)sender {
    if (self.onInstallHelper) self.onInstallHelper();
}

- (void)openDashboard:(id)sender {
    if (self.onOpenDashboard) self.onOpenDashboard();
}

- (void)uninstallHelper:(id)sender {
    if (self.onUninstallHelper) self.onUninstallHelper();
}

- (void)showMoreMenu:(NSButton *)sender {
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"Open Dashboard" action:@selector(openDashboard:) keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Reinstall Helper…" action:@selector(installHelper:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Uninstall Helper…" action:@selector(uninstallHelper:) keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    NSString *about = [NSString stringWithFormat:@"AWDLGuard %@", HelperManager.appVersion];
    [menu addItemWithTitle:about action:nil keyEquivalent:@""].enabled = NO;
    [menu addItemWithTitle:@"Quit AWDLGuard" action:@selector(terminate:) keyEquivalent:@"q"].target = NSApp;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(sender.bounds) + 4) inView:sender];
}

- (void)setHelperState:(AGHelperState)state daemonVersion:(NSString *)daemonVersion {
    (void)self.view;
    NSString *text = nil;
    NSString *button = nil;
    if (HelperManager.runningFromDiskImage && state != AGHelperStateReady) {
        text = @"Drag AWDLGuard into your Applications folder, then open it from there to install the helper.";
    } else if (state == AGHelperStateNotInstalled) {
        text = @"The AWDLGuard helper isn't installed. It runs in the background as root and keeps AWDL turned off.";
        button = @"Install Helper…";
    } else if (state == AGHelperStateNotRunning) {
        text = @"The helper is installed but not running.";
        button = @"Restart Helper…";
    } else if (state == AGHelperStateOutdated) {
        text = [NSString stringWithFormat:@"The helper (%@) doesn't match this app (%@).",
                                          daemonVersion.length ? daemonVersion : @"0.1", HelperManager.appVersion];
        button = @"Update Helper…";
    }
    const BOOL wasHidden = _banner.hidden;
    _banner.hidden = text == nil;
    _bannerText.stringValue = text ?: @"";
    _bannerButton.hidden = button == nil;
    if (button) _bannerButton.title = button;
    if (wasHidden != _banner.hidden) [self relayout];
}

- (void)relayout {
    [self.view layoutSubtreeIfNeeded];
    self.preferredContentSize = self.view.fittingSize;
}

- (void)loginToggled:(NSButton *)sender {
    NSError *err = nil;
    if (sender.state == NSControlStateValueOn) [SMAppService.mainAppService registerAndReturnError:&err];
    else [SMAppService.mainAppService unregisterAndReturnError:&err];
    if (err) {
        sender.state = sender.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
        [self showError:[NSString stringWithFormat:@"Open at login: %@", err.localizedDescription]];
    }
}

#pragma mark - Updates

- (void)showError:(NSString *)msg {
    const BOOL wasHidden = _errorLabel.hidden;
    _errorLabel.stringValue = msg ?: @"";
    _errorLabel.hidden = msg.length == 0;
    if (wasHidden != _errorLabel.hidden || !_errorLabel.hidden) [self relayout];
}

- (void)updateWithStatus:(NSDictionary *)st {
    (void)self.view;  // make sure the view is loaded

    if (!st) {
        _pill.stringValue = @"HELPER OFFLINE";
        _pill.textColor = NSColor.systemOrangeColor;
        _guardSwitch.enabled = NO;
        _awdlValue.stringValue = @"—";
        _blocksValue.stringValue = @"—";
        _uptimeValue.stringValue = @"—";
        for (NSTextField *f in @[ _statLast, _statAvg, _statJitter, _statMax, _statLoss ]) f.stringValue = @"—";
        _graph.samples = @[];
        [self showError:nil];
        return;
    }

    const BOOL guard = [st[@"guard"] boolValue];
    NSString *awdl = st[@"awdl"];

    _guardSwitch.enabled = YES;
    _guardSwitch.state = guard ? NSControlStateValueOn : NSControlStateValueOff;

    if (!guard) {
        _pill.stringValue = @"OFF";
        _pill.textColor = NSColor.secondaryLabelColor;
    } else if ([awdl isEqualToString:@"up"]) {
        _pill.stringValue = @"AWDL ACTIVE";
        _pill.textColor = NSColor.systemOrangeColor;
    } else {
        _pill.stringValue = @"PROTECTED";
        _pill.textColor = NSColor.systemGreenColor;
    }

    if ([awdl isEqualToString:@"up"]) {
        _awdlValue.stringValue = @"Up";
        _awdlValue.textColor = guard ? NSColor.systemOrangeColor : NSColor.labelColor;
    } else if ([awdl isEqualToString:@"down"]) {
        _awdlValue.stringValue = @"Down";
        _awdlValue.textColor = NSColor.systemGreenColor;
    } else {
        _awdlValue.stringValue = @"Not present";
        _awdlValue.textColor = NSColor.secondaryLabelColor;
    }

    const unsigned long long blocks = [st[@"blocks"] unsignedLongLongValue];
    const double lastBlock = [st[@"last_block"] doubleValue];
    _blocksValue.stringValue = lastBlock > 0
        ? [NSString stringWithFormat:@"%llu · last %@", blocks, Ago(NSDate.date.timeIntervalSince1970 - lastBlock)]
        : [NSString stringWithFormat:@"%llu", blocks];

    const long long up = [st[@"uptime"] longLongValue];
    _uptimeValue.stringValue = [NSString stringWithFormat:@"%lldh %02lldm %02llds", up / 3600, (up / 60) % 60, up % 60];

    NSDictionary *stats = st[@"stats"];
    _statLast.stringValue = Ms(stats[@"last"]);
    _statAvg.stringValue = Ms(stats[@"avg"]);
    _statJitter.stringValue = Ms(stats[@"jitter"]);
    _statMax.stringValue = Ms(stats[@"max"]);
    const double loss = [stats[@"loss"] doubleValue];
    _statLoss.stringValue = loss < 0 ? @"—" : [NSString stringWithFormat:@"%.0f%%", loss];
    _statLoss.textColor = loss > 0 ? NSColor.systemRedColor : NSColor.labelColor;

    _graph.samples = st[@"samples"];

    // Don't overwrite the field while the user is typing in it.
    if (_targetField.currentEditor == nil) _targetField.stringValue = st[@"target"] ?: @"";

    NSString *cmdErr = st[@"command_error"];
    NSString *err = st[@"error"];
    [self showError:cmdErr.length ? cmdErr : err];
}

@end
