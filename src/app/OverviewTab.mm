#import "AGUI.h"
#import "DashboardTabs.h"
#import "GraphView.h"

NSStackView *AGTabStack(NSView *root) {
    NSStackView *stack = AGStack(@[], NSUserInterfaceLayoutOrientationVertical, 14);
    stack.edgeInsets = NSEdgeInsetsMake(20, 20, 20, 20);
    stack.distribution = NSStackViewDistributionFill;
    AGPin(stack, root, NSEdgeInsetsZero);
    return stack;
}

@implementation OverviewTab {
    NSImageView *_shield;
    NSTextField *_headline, *_subline;
    NSSwitch *_guard;
    NSTextField *_now, *_avg, *_p95, *_jitter, *_loss;
    GraphView *_graph;
    NSTextField *_savedValue, *_savedDetail;
    NSTextField *_games;
}

- (void)loadView {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 860, 600)];
    NSStackView *stack = AGTabStack(root);

    // Status hero.
    _shield = AGSymbol(@"shield", 34, NSColor.secondaryLabelColor);
    _headline = AGLabel(@"—", 22, NSFontWeightBold, NSColor.labelColor);
    _subline = AGLabel(@"", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    _subline.lineBreakMode = NSLineBreakByTruncatingTail;  // may not fit a narrow window
    [_subline setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *texts = AGStack(@[ _headline, _subline ], NSUserInterfaceLayoutOrientationVertical, 2);
    AGExpand(texts, NSLayoutConstraintOrientationHorizontal);
    _guard = [NSSwitch new];
    _guard.target = self;
    _guard.action = @selector(guardToggled:);
    NSTextField *guardLabel = AGLabel(@"Block AWDL", 13, NSFontWeightMedium, NSColor.labelColor);
    NSStackView *hero = AGStack(@[ _shield, texts, guardLabel, _guard ], NSUserInterfaceLayoutOrientationHorizontal, 14);
    AGAddFull(stack, AGCard(hero, 16));

    // Numbers.
    NSStackView *stats = AGStack(@[
        AGStat(@"Ping now", &_now), AGStat(@"Average · 2 min", &_avg), AGStat(@"p95 · 2 min", &_p95),
        AGStat(@"Jitter", &_jitter), AGStat(@"Packet loss", &_loss)
    ], NSUserInterfaceLayoutOrientationHorizontal, 10);
    stats.distribution = NSStackViewDistributionFillEqually;
    AGAddFull(stack, stats);

    // Live graph (takes the spare height).
    _graph = [GraphView new];
    _graph.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *graphStack = AGStack(@[ AGSectionTitle(@"Live latency", @"last 2 minutes · one probe per second") ],
                                      NSUserInterfaceLayoutOrientationVertical, 8);
    graphStack.distribution = NSStackViewDistributionFill;
    AGAddFull(graphStack, _graph);
    [graphStack setHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [_graph.heightAnchor constraintGreaterThanOrEqualToConstant:120].active = YES;
    NSBox *graphCard = AGCard(graphStack, 14);
    AGAddFull(stack, graphCard);

    // Ping saved + games.
    _savedValue = AGMono(@"—", 26, NSFontWeightBold, NSColor.labelColor);
    _savedDetail = AGWrapping(@"", 12, NSColor.secondaryLabelColor);
    NSButton *measure = [NSButton buttonWithTitle:@"Measure…" target:self action:@selector(showPingSaved:)];
    NSStackView *savedStack = AGStack(@[ AGSectionTitle(@"Ping saved", @"latest A/B test, p95"), _savedValue ],
                                      NSUserInterfaceLayoutOrientationVertical, 6);
    AGAddFull(savedStack, _savedDetail);
    [savedStack addArrangedSubview:measure];

    _games = AGWrapping(@"", 13, NSColor.labelColor);
    NSButton *apps = [NSButton buttonWithTitle:@"Apps…" target:self action:@selector(showApps:)];
    NSStackView *gamesStack = AGStack(@[ AGSectionTitle(@"Games & streaming", @"running now") ],
                                      NSUserInterfaceLayoutOrientationVertical, 6);
    AGAddFull(gamesStack, _games);
    [gamesStack addArrangedSubview:apps];

    NSStackView *bottom = AGStack(@[ AGCard(savedStack, 14), AGCard(gamesStack, 14) ],
                                  NSUserInterfaceLayoutOrientationHorizontal, 10);
    bottom.distribution = NSStackViewDistributionFillEqually;
    bottom.alignment = NSLayoutAttributeTop;
    AGAddFull(stack, bottom);
    for (NSView *v in bottom.arrangedSubviews)
        [v.heightAnchor constraintEqualToAnchor:bottom.heightAnchor].active = YES;

    self.view = root;
    [self updateStatus:nil];
    [self updateResults:nil];
}

- (void)guardToggled:(NSSwitch *)sender {
    if (self.onGuardChanged) self.onGuardChanged(sender.state == NSControlStateValueOn);
}

- (void)showPingSaved:(id)sender {
    if (self.onShowTab) self.onShowTab(2);
}

- (void)showApps:(id)sender {
    if (self.onShowTab) self.onShowTab(3);
}

- (void)setShield:(NSString *)symbol color:(NSColor *)color {
    NSImage *img = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    _shield.image = [img imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:34
                                                                                                     weight:NSFontWeightRegular]];
    _shield.contentTintColor = color;
}

- (void)updateStatus:(NSDictionary *)st {
    (void)self.view;
    if (!st) {
        [self setShield:@"exclamationmark.triangle.fill" color:NSColor.systemOrangeColor];
        _headline.stringValue = @"Helper offline";
        _headline.textColor = NSColor.systemOrangeColor;
        _subline.stringValue = @"The background helper isn't responding. Use the menu bar icon to install or update it.";
        _guard.enabled = NO;
        for (NSTextField *f in @[ _now, _avg, _p95, _jitter, _loss ]) f.stringValue = @"—";
        _graph.samples = @[];
        _games.stringValue = @"—";
        return;
    }
    const BOOL guard = [st[@"guard"] boolValue];
    const BOOL up = [st[@"awdl"] isEqualToString:@"up"];
    NSString *phase = st[@"abtest"][@"phase"] ?: @"idle";
    const unsigned long long today = [st[@"blocks_today"] unsignedLongLongValue];
    const unsigned long long total = [st[@"blocks"] unsignedLongLongValue];

    _guard.enabled = YES;
    _guard.state = guard ? NSControlStateValueOn : NSControlStateValueOff;
    if (![phase isEqualToString:@"idle"]) {
        [self setShield:@"stopwatch.fill" color:NSColor.controlAccentColor];
        _headline.stringValue = @"Measuring";
        _headline.textColor = NSColor.labelColor;
        _subline.stringValue = [NSString stringWithFormat:@"A/B test running: AWDL is %@ for this phase, %@ left.",
                                [phase isEqualToString:@"allow"] ? @"allowed" : @"blocked",
                                AGDuration([st[@"abtest"][@"remaining"] longLongValue])];
    } else if (guard && !up) {
        [self setShield:@"checkmark.shield.fill" color:NSColor.systemGreenColor];
        _headline.stringValue = @"Protected";
        _headline.textColor = NSColor.labelColor;
        _subline.stringValue = [NSString stringWithFormat:@"AWDL is off. %llu re-enable%@ blocked today, %llu since the helper started %@ ago.",
                                today, today == 1 ? @"" : @"s", total, AGDuration([st[@"uptime"] longLongValue])];
    } else if (guard) {
        [self setShield:@"exclamationmark.shield.fill" color:NSColor.systemOrangeColor];
        _headline.stringValue = @"AWDL active";
        _headline.textColor = NSColor.systemOrangeColor;
        NSString *err = st[@"error"];
        _subline.stringValue = err.length ? err : @"AWDL is on and will be switched off at the next check.";
    } else {
        [self setShield:@"shield.slash" color:NSColor.secondaryLabelColor];
        _headline.stringValue = @"Guard off";
        _headline.textColor = NSColor.labelColor;
        _subline.stringValue = @"AWDL is allowed. AirDrop, Sidecar and Universal Control work normally.";
    }

    NSDictionary *summary = st[@"summary"];
    _now.stringValue = AGMs(st[@"stats"][@"last"]);
    _avg.stringValue = AGMs(summary[@"avg"]);
    _p95.stringValue = AGMs(summary[@"p95"]);
    _jitter.stringValue = AGMs(summary[@"jitter"]);
    const double loss = [summary[@"loss"] doubleValue];
    _loss.stringValue = summary[@"loss"] == nil || loss < 0 ? @"—" : [NSString stringWithFormat:@"%.0f%%", loss];
    _loss.textColor = loss > 0 ? NSColor.systemRedColor : NSColor.labelColor;
    _graph.samples = st[@"samples"] ?: @[];

    NSArray *games = st[@"games"];
    _games.stringValue = games.count ? [games componentsJoinedByString:@"\n"] : @"Nothing detected right now.";
    _games.textColor = games.count ? NSColor.labelColor : NSColor.secondaryLabelColor;
}

- (void)updateResults:(NSArray<NSDictionary *> *)results {
    (void)self.view;
    NSDictionary *r = results.lastObject;
    if (!r) {
        _savedValue.stringValue = @"—";
        _savedValue.textColor = NSColor.secondaryLabelColor;
        _savedDetail.stringValue = @"Not measured yet. Run an A/B test while your game or stream is open.";
        return;
    }
    NSDictionary *a = r[@"allow"], *b = r[@"block"];
    const double saved = [a[@"p95"] doubleValue] - [b[@"p95"] doubleValue];
    _savedValue.stringValue = saved >= 0.5 ? [NSString stringWithFormat:@"%.0f ms", saved] : @"~0 ms";
    _savedValue.textColor = saved >= 0.5 ? NSColor.systemGreenColor : NSColor.secondaryLabelColor;
    _savedDetail.stringValue = [NSString stringWithFormat:@"p95 %@ → %@ · spikes %@ → %@ · %@",
                                AGMs(a[@"p95"]), AGMs(b[@"p95"]), a[@"spikes"], b[@"spikes"],
                                AGClock([r[@"t"] doubleValue])];
}

@end
