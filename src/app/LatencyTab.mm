#import "AGUI.h"
#import "DashboardTabs.h"
#import "GraphView.h"
#import "HistoryGraphView.h"

@implementation LatencyTab {
    NSSegmentedControl *_range;
    GraphView *_live;
    HistoryGraphView *_history;
    NSTextField *_title, *_caption;
    NSTextField *_avg, *_p50, *_p95, *_max, *_jitter, *_loss, *_spikes;
    NSDictionary *_status, *_historyReply;
}

- (void)loadView {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 860, 600)];
    NSStackView *stack = AGTabStack(root);

    _range = [NSSegmentedControl segmentedControlWithLabels:@[ @"2 minutes", @"1 hour", @"24 hours" ]
                                               trackingMode:NSSegmentSwitchTrackingSelectOne
                                                     target:self
                                                     action:@selector(rangeChanged:)];
    _range.selectedSegment = 1;
    _title = AGLabel(@"", 13, NSFontWeightSemibold, NSColor.labelColor);
    AGExpand(_title, NSLayoutConstraintOrientationHorizontal);
    AGAddFull(stack, AGStack(@[ _title, _range ], NSUserInterfaceLayoutOrientationHorizontal, 10));

    _live = [GraphView new];
    _history = [HistoryGraphView new];
    NSView *graphs = [NSView new];
    graphs.translatesAutoresizingMaskIntoConstraints = NO;
    AGPin(_live, graphs, NSEdgeInsetsZero);
    AGPin(_history, graphs, NSEdgeInsetsZero);
    [graphs.heightAnchor constraintGreaterThanOrEqualToConstant:200].active = YES;
    NSBox *card = AGCard(graphs, 12);
    AGAddFull(stack, card);

    NSStackView *stats = AGStack(@[
        AGStat(@"Average", &_avg), AGStat(@"Median", &_p50), AGStat(@"p95", &_p95), AGStat(@"Max", &_max),
        AGStat(@"Jitter", &_jitter), AGStat(@"Loss", &_loss), AGStat(@"Spikes", &_spikes)
    ], NSUserInterfaceLayoutOrientationHorizontal, 8);
    stats.distribution = NSStackViewDistributionFillEqually;
    for (NSTextField *f in @[ _avg, _p50, _p95, _max, _jitter, _loss, _spikes ])
        f.font = [NSFont monospacedDigitSystemFontOfSize:17 weight:NSFontWeightSemibold];
    AGAddFull(stack, stats);

    _caption = AGWrapping(@"", 11, NSColor.secondaryLabelColor);
    AGAddFull(stack, _caption);

    self.view = root;
    [self apply];
}

- (void)rangeChanged:(id)sender {
    [self apply];
}

- (void)updateStatus:(NSDictionary *)status {
    _status = status;
    if (_range.selectedSegment == 0) [self apply];
    else [self applyCaption];
}

- (void)updateHistory:(NSDictionary *)history {
    _historyReply = history;
    if (_range.selectedSegment != 0) [self apply];
}

- (void)applyCaption {
    NSString *target = _status[@"target"] ?: @"your ping target";
    _caption.stringValue = [NSString stringWithFormat:
        @"Pinging %@ once a second. p95: 95%% of probes were at least this fast. A spike is a probe more than 30 ms "
        @"above the median; AWDL's channel hopping typically shows up as regular spikes. The shaded band reaches the "
        @"p95 of each minute, red bars are lost probes and orange dots mark minutes with spikes.", target];
}

- (void)apply {
    (void)self.view;
    const NSInteger mode = _range.selectedSegment;
    _live.hidden = mode != 0;
    _history.hidden = mode == 0;
    NSDictionary *summary;
    if (mode == 0) {
        _title.stringValue = @"Last 2 minutes";
        _live.samples = _status[@"samples"] ?: @[];
        summary = _status[@"summary"];
    } else {
        const BOOL hour = mode == 1;
        _title.stringValue = hour ? @"Last hour, per minute" : @"Last 24 hours, per minute";
        _history.span = hour ? 3600 : 86400;
        _history.end = NSDate.date.timeIntervalSince1970;
        _history.buckets = _historyReply[@"minutes"] ?: @[];
        summary = _historyReply[hour ? @"last_hour" : @"last_day"];
    }
    _avg.stringValue = AGMs(summary[@"avg"]);
    _p50.stringValue = AGMs(summary[@"p50"]);
    _p95.stringValue = AGMs(summary[@"p95"]);
    _max.stringValue = AGMs(summary[@"max"]);
    _jitter.stringValue = AGMs(summary[@"jitter"]);
    const double loss = summary ? [summary[@"loss"] doubleValue] : -1;
    _loss.stringValue = loss < 0 ? @"—" : [NSString stringWithFormat:@"%.1f%%", loss];
    _loss.textColor = loss > 0 ? NSColor.systemRedColor : NSColor.labelColor;
    _spikes.stringValue = summary ? [NSString stringWithFormat:@"%@", summary[@"spikes"]] : @"—";
    [self applyCaption];
}

@end
