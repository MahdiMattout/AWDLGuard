#import "AGTable.h"
#import "AGUI.h"
#import "DashboardTabs.h"

static NSString *Describe(NSString *reason) {
    if ([reason isEqualToString:@"interface event"]) return @"Something turned AWDL on; switched it off right away";
    if ([reason isEqualToString:@"periodic check"]) return @"Found AWDL on during the 2-second check; switched it off";
    if ([reason isEqualToString:@"startup"]) return @"AWDL was on when the helper started; switched it off";
    if ([reason isEqualToString:@"guard enabled"]) return @"Block AWDL was switched on";
    if ([reason isEqualToString:@"A/B test"]) return @"A/B test: blocked phase started";
    if ([reason hasPrefix:@"A/B test"]) return [NSString stringWithFormat:@"%@: switched AWDL off", reason];
    return reason;
}

@implementation ActivityTab {
    NSTextField *_today, *_total, *_last;
    AGTable *_table;
}

- (void)loadView {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 860, 600)];
    NSStackView *stack = AGTabStack(root);

    NSStackView *stats = AGStack(@[ AGStat(@"Blocked today", &_today), AGStat(@"Blocked since the helper started", &_total),
                                    AGStat(@"Last blocked", &_last) ],
                                 NSUserInterfaceLayoutOrientationHorizontal, 10);
    stats.distribution = NSStackViewDistributionFillEqually;
    AGAddFull(stack, stats);

    [stack addArrangedSubview:AGSectionTitle(@"AWDL re-enables blocked", @"newest first")];
    _table = [[AGTable alloc] initWithColumns:@[ @[ @"time", @"Time", @170, @NO ], @[ @"what", @"What happened", @560, @NO ] ]];
    _table.emptyText = @"Nothing blocked yet.";
    AGAddFull(stack, _table.view);
    [_table.view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [_table.view.heightAnchor constraintGreaterThanOrEqualToConstant:150].active = YES;

    AGAddFull(stack, AGWrapping(@"macOS turns AWDL back on whenever something asks for it: AirDrop, AirPlay, Handoff, "
                                @"Sidecar, Universal Control, or just browsing for nearby devices. Each row is one of "
                                @"those times; AWDLGuard switched it off again before it could disturb your connection.",
                                11, NSColor.secondaryLabelColor));
    self.view = root;
    [self updateEvents:nil];
}

- (void)updateEvents:(NSDictionary *)ev {
    (void)self.view;
    if (!ev) {
        _today.stringValue = _total.stringValue = _last.stringValue = @"—";
        _table.rows = @[];
        return;
    }
    _today.stringValue = [NSString stringWithFormat:@"%@", ev[@"today"]];
    _total.stringValue = [NSString stringWithFormat:@"%@", ev[@"total"]];
    NSArray *events = ev[@"events"];
    NSDictionary *latest = events.lastObject;
    _last.stringValue = latest ? AGAgo(NSDate.date.timeIntervalSince1970 - [latest[@"t"] doubleValue]) : @"Never";

    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *e in events.reverseObjectEnumerator)
        [rows addObject:@{ @"time" : AGClock([e[@"t"] doubleValue]), @"what" : Describe(e[@"reason"] ?: @"") }];
    _table.rows = rows;
}

@end
