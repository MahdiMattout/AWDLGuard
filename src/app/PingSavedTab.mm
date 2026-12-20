#import "AGTable.h"
#import "AGUI.h"
#import "DashboardTabs.h"

#include <cmath>

namespace {

struct Metric {
    NSString *title;
    NSString *key;
    enum Kind { Ms, Percent, Count } kind;
};

const Metric kMetrics[] = {
    {@"Average", @"avg", Metric::Ms},    {@"Median", @"p50", Metric::Ms},        {@"p95", @"p95", Metric::Ms},
    {@"Max", @"max", Metric::Ms},        {@"Jitter", @"jitter", Metric::Ms},     {@"Packet loss", @"loss", Metric::Percent},
    {@"Spikes", @"spikes", Metric::Count},
};
const NSUInteger kMetricCount = sizeof kMetrics / sizeof kMetrics[0];

NSString *Value(const Metric &m, NSDictionary *summary) {
    id v = summary[m.key];
    if (!v) return @"—";
    switch (m.kind) {
        case Metric::Ms: return AGMs(v);
        case Metric::Percent: return [v doubleValue] < 0 ? @"—" : [NSString stringWithFormat:@"%.1f%%", [v doubleValue]];
        case Metric::Count: return [NSString stringWithFormat:@"%@", v];
    }
    return @"—";
}

// allow - block: positive means blocking AWDL helped.
NSString *Saved(const Metric &m, NSDictionary *a, NSDictionary *b, NSColor *__strong *color) {
    const double x = [a[m.key] doubleValue], y = [b[m.key] doubleValue];
    if (!a[m.key] || !b[m.key] || (m.kind != Metric::Count && (x < 0 || y < 0))) {
        *color = NSColor.secondaryLabelColor;
        return @"—";
    }
    const double d = x - y;
    const double noise = m.kind == Metric::Count ? 0.5 : m.kind == Metric::Percent ? 0.05 : 0.5;
    *color = d > noise ? NSColor.systemGreenColor : d < -noise ? NSColor.systemOrangeColor : NSColor.secondaryLabelColor;
    switch (m.kind) {
        case Metric::Ms: return AGSaved(d);
        case Metric::Percent:
            return std::fabs(d) < noise ? @"no change"
                                        : [NSString stringWithFormat:@"%.1f pts %@", std::fabs(d), d > 0 ? @"less" : @"more"];
        case Metric::Count:
            return std::fabs(d) < noise ? @"no change"
                                        : [NSString stringWithFormat:@"%.0f %@", std::fabs(d), d > 0 ? @"fewer" : @"more"];
    }
    return @"—";
}

}  // namespace

@implementation PingSavedTab {
    NSPopUpButton *_length;
    NSButton *_run, *_cancel;
    NSProgressIndicator *_progress;
    NSTextField *_phase;
    NSTextField *_headline;
    NSTextField *_cells[kMetricCount][3];
    AGTable *_table;
    BOOL _online;
}

- (void)loadView {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 860, 600)];
    NSStackView *stack = AGTabStack(root);

    [stack addArrangedSubview:AGLabel(@"How much ping does blocking AWDL save?", 17, NSFontWeightSemibold,
                                      NSColor.labelColor)];
    AGAddFull(stack, AGWrapping(@"The test pings your target with AWDL allowed for one phase, then with AWDL blocked for "
                                @"an equally long phase, and compares the two. Run it while your game or stream is "
                                @"open: AWDL's channel hopping hurts most when Wi-Fi is busy. AirDrop, Sidecar and "
                                @"Universal Control may wake AWDL during the first phase.",
                                12, NSColor.secondaryLabelColor));

    _length = [NSPopUpButton new];
    for (NSArray *opt in @[ @[ @"15 seconds", @15 ], @[ @"30 seconds", @30 ], @[ @"1 minute", @60 ], @[ @"2 minutes", @120 ] ]) {
        [_length addItemWithTitle:opt[0]];
        _length.lastItem.tag = [opt[1] integerValue];
    }
    [_length selectItemWithTag:30];
    _run = [NSButton buttonWithTitle:@"Run Test" target:self action:@selector(runTest:)];
    _run.keyEquivalent = @"\r";
    _cancel = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancelTest:)];
    _progress = [NSProgressIndicator new];
    _progress.style = NSProgressIndicatorStyleBar;
    _progress.indeterminate = NO;
    _progress.minValue = 0;
    _progress.maxValue = 1;
    AGExpand(_progress, NSLayoutConstraintOrientationHorizontal);
    _phase = AGMono(@"", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    NSStackView *controls = AGStack(@[ AGLabel(@"Each phase:", 13, NSFontWeightRegular, NSColor.labelColor), _length,
                                       _run, _cancel, _progress, _phase ],
                                    NSUserInterfaceLayoutOrientationHorizontal, 10);
    AGAddFull(stack, controls);

    // Comparison grid.
    _headline = AGWrapping(@"", 14, NSColor.labelColor);
    _headline.font = [NSFont systemFontOfSize:14 weight:NSFontWeightMedium];
    NSMutableArray<NSArray<NSView *> *> *rows = [NSMutableArray array];
    [rows addObject:@[
        AGLabel(@"", 12, NSFontWeightRegular, NSColor.labelColor),
        AGLabel(@"AWDL allowed", 12, NSFontWeightSemibold, NSColor.secondaryLabelColor),
        AGLabel(@"AWDL blocked", 12, NSFontWeightSemibold, NSColor.secondaryLabelColor),
        AGLabel(@"Saved by blocking", 12, NSFontWeightSemibold, NSColor.secondaryLabelColor),
    ]];
    for (NSUInteger i = 0; i < kMetricCount; ++i) {
        NSMutableArray<NSView *> *r = [NSMutableArray arrayWithObject:AGLabel(kMetrics[i].title, 13, NSFontWeightRegular,
                                                                              NSColor.labelColor)];
        for (int c = 0; c < 3; ++c) {
            _cells[i][c] = AGMono(@"—", 13, c == 2 ? NSFontWeightSemibold : NSFontWeightRegular, NSColor.labelColor);
            [r addObject:_cells[i][c]];
        }
        [rows addObject:r];
    }
    NSGridView *grid = [NSGridView gridViewWithViews:rows];
    grid.rowSpacing = 6;
    grid.columnSpacing = 24;
    for (NSInteger c = 1; c < 4; ++c) [grid columnAtIndex:c].xPlacement = NSGridCellPlacementTrailing;
    [grid columnAtIndex:0].width = 110;
    [grid columnAtIndex:3].width = 150;
    NSStackView *result = AGStack(@[ AGSectionTitle(@"Latest result", nil) ], NSUserInterfaceLayoutOrientationVertical, 10);
    AGAddFull(result, _headline);
    [result addArrangedSubview:grid];
    AGAddFull(stack, AGCard(result, 16));

    // History.
    [stack addArrangedSubview:AGSectionTitle(@"Previous tests", @"newest first")];
    _table = [[AGTable alloc] initWithColumns:@[
        @[ @"when", @"When", @180, @NO ], @[ @"len", @"Each phase", @80, @YES ],
        @[ @"a95", @"p95 allowed", @90, @YES ], @[ @"b95", @"p95 blocked", @90, @YES ],
        @[ @"saved", @"Saved (p95)", @100, @YES ], @[ @"spikes", @"Spikes allowed → blocked", @170, @YES ],
    ]];
    _table.emptyText = @"No tests yet.";
    AGAddFull(stack, _table.view);
    [_table.view.heightAnchor constraintGreaterThanOrEqualToConstant:90].active = YES;

    self.view = root;
    [self updateStatus:nil];
    [self updateResults:nil];
}

- (void)runTest:(id)sender {
    if (self.onCommand) self.onCommand([NSString stringWithFormat:@"ABTEST START %ld", (long)_length.selectedTag]);
}

- (void)cancelTest:(id)sender {
    if (self.onCommand) self.onCommand(@"ABTEST CANCEL");
}

- (void)updateStatus:(NSDictionary *)st {
    (void)self.view;
    _online = st != nil;
    NSDictionary *ab = st[@"abtest"];
    NSString *phase = ab[@"phase"] ?: @"idle";
    const BOOL running = ![phase isEqualToString:@"idle"];
    _run.hidden = running;
    _run.enabled = _online;
    _cancel.hidden = !running;
    _length.enabled = _online && !running;
    _progress.hidden = !running;
    if (running) {
        const double total = 2.0 * [ab[@"seconds"] doubleValue];
        const double left = [ab[@"remaining"] doubleValue];
        _progress.doubleValue = total > 0 ? (total - left) / total : 0;
        _phase.stringValue = [NSString stringWithFormat:@"%@ · %@ left",
                              [phase isEqualToString:@"allow"] ? @"Phase 1 of 2: AWDL allowed" : @"Phase 2 of 2: AWDL blocked",
                              AGDuration((long long)left)];
    } else {
        _phase.stringValue = _online ? @"" : @"Helper offline";
    }
    NSString *err = st[@"command_error"];
    if (err.length) _phase.stringValue = err;
}

- (void)updateResults:(NSArray<NSDictionary *> *)results {
    (void)self.view;
    NSDictionary *latest = results.lastObject;
    NSDictionary *a = latest[@"allow"], *b = latest[@"block"];
    for (NSUInteger i = 0; i < kMetricCount; ++i) {
        _cells[i][0].stringValue = latest ? Value(kMetrics[i], a) : @"—";
        _cells[i][1].stringValue = latest ? Value(kMetrics[i], b) : @"—";
        NSColor *color = NSColor.secondaryLabelColor;
        _cells[i][2].stringValue = latest ? Saved(kMetrics[i], a, b, &color) : @"—";
        _cells[i][2].textColor = color;
    }

    if (!latest) {
        _headline.stringValue = @"No test yet. Pick a length and press Run Test.";
    } else if ([a[@"n"] intValue] - [a[@"lost"] intValue] < 2 || [b[@"n"] intValue] - [b[@"lost"] intValue] < 2) {
        _headline.stringValue = @"The last test didn't collect enough probes. Check the ping target and try again.";
    } else {
        const double p95 = [a[@"p95"] doubleValue] - [b[@"p95"] doubleValue];
        const int spikes = [a[@"spikes"] intValue] - [b[@"spikes"] intValue];
        if (p95 >= 1)
            _headline.stringValue = [NSString stringWithFormat:@"Blocking AWDL cut your p95 ping by %.0f ms%@.", p95,
                                     spikes > 0 ? [NSString stringWithFormat:@" and removed %d spike%@", spikes,
                                                                             spikes == 1 ? @"" : @"s"] : @""];
        else if (spikes > 0)
            _headline.stringValue = [NSString stringWithFormat:@"Blocking AWDL removed %d latency spike%@; p95 stayed about the same.",
                                     spikes, spikes == 1 ? @"" : @"s"];
        else
            _headline.stringValue = @"No measurable difference this time. AWDL may have been idle; try again while gaming or streaming.";
    }

    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *r in results.reverseObjectEnumerator) {
        NSDictionary *ra = r[@"allow"], *rb = r[@"block"];
        const double d = [ra[@"p95"] doubleValue] - [rb[@"p95"] doubleValue];
        [rows addObject:@{
            @"when" : AGClock([r[@"t"] doubleValue]),
            @"len" : AGDuration([r[@"seconds"] longLongValue]),
            @"a95" : AGMs(ra[@"p95"]),
            @"b95" : AGMs(rb[@"p95"]),
            @"saved" : AGSaved(d),
            @"_color.saved" : d >= 0.5 ? NSColor.systemGreenColor : d <= -0.5 ? NSColor.systemOrangeColor
                                                                                : NSColor.secondaryLabelColor,
            @"spikes" : [NSString stringWithFormat:@"%@ → %@", ra[@"spikes"], rb[@"spikes"]],
        }];
    }
    _table.rows = rows;
}

@end
