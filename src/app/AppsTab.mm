#import "AGTable.h"
#import "AGUI.h"
#import "DashboardTabs.h"

#include "games.hpp"

#include <libproc.h>

namespace {

// nettop cuts names at 15 characters; proc_name has the longer one.
NSString *FullProcessName(int pid, NSString *fallback) {
    char buf[2 * MAXCOMLEN + 1] = {};
    if (pid > 0 && proc_name(pid, buf, sizeof buf) > 0) return @(buf);
    return fallback;
}

NSString *KindTitle(const std::string &kind) {
    if (kind == "streaming") return @"Streaming";
    if (kind == "launcher") return @"Launcher";
    return @"Game";
}

NSImage *Dot(NSColor *color) {
    NSImage *img = [NSImage imageWithSystemSymbolName:@"circle.fill" accessibilityDescription:nil];
    NSImageSymbolConfiguration *cfg = [[NSImageSymbolConfiguration configurationWithPointSize:8 weight:NSFontWeightRegular]
        configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[ color ]]];
    return [img imageWithSymbolConfiguration:cfg];
}

}  // namespace

@implementation AppsTab {
    AGTable *_games, *_net;
    NSTextField *_featuresState;
    NSMutableDictionary<NSString *, NSImage *> *_iconCache;
}

- (void)loadView {
    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 860, 600)];
    NSStackView *stack = AGTabStack(root);
    _iconCache = [NSMutableDictionary dictionary];

    [stack addArrangedSubview:AGSectionTitle(@"Games & streaming", @"latency is measured while each one runs")];
    _games = [[AGTable alloc] initWithColumns:@[
        @[ @"name", @"Name", @180, @NO, @YES ], @[ @"kind", @"Kind", @80, @NO ], @[ @"start", @"Started", @150, @NO ],
        @[ @"dur", @"Duration", @80, @YES ], @[ @"avg", @"Avg", @64, @YES ], @[ @"p95", @"p95", @64, @YES ],
        @[ @"spikes", @"Spikes", @56, @YES ], @[ @"blocks", @"AWDL blocked", @90, @YES ],
    ]];
    _games.emptyText = @"No games or streaming apps seen yet. GeForce NOW, League of Legends, TFT, Steam, Roblox, "
                       @"Moonlight, Parsec and others are detected automatically.";
    AGAddFull(stack, _games.view);
    [_games.view.heightAnchor constraintEqualToConstant:150].active = YES;

    [stack addArrangedSubview:AGSectionTitle(@"Network usage", @"all apps, live, refreshed every few seconds")];
    _net = [[AGTable alloc] initWithColumns:@[
        @[ @"app", @"App", @240, @NO, @YES ], @[ @"kind", @"Kind", @90, @NO ], @[ @"pid", @"PID", @60, @YES ],
        @[ @"down", @"Download", @100, @YES ], @[ @"up", @"Upload", @100, @YES ],
    ]];
    _net.emptyText = @"Measuring…";
    AGAddFull(stack, _net.view);
    [_net.view.heightAnchor constraintGreaterThanOrEqualToConstant:120].active = YES;
    [_net.view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];

    // Apple features that need AWDL.
    _featuresState = AGLabel(@"", 11, NSFontWeightMedium, NSColor.secondaryLabelColor);
    NSStackView *featuresTitle = AGStack(@[ AGLabel(@"Apple features that need AWDL", 13, NSFontWeightSemibold,
                                                    NSColor.labelColor), _featuresState ],
                                         NSUserInterfaceLayoutOrientationHorizontal, 8);
    featuresTitle.alignment = NSLayoutAttributeFirstBaseline;
    featuresTitle.distribution = NSStackViewDistributionGravityAreas;
    [stack addArrangedSubview:featuresTitle];
    NSMutableArray<NSView *> *chips = [NSMutableArray array];
    for (NSArray *f in @[
             @[ @"dot.radiowaves.left.and.right", @"AirDrop" ], @[ @"airplayvideo", @"AirPlay to Mac" ],
             @[ @"ipad.landscape", @"Sidecar" ], @[ @"keyboard", @"Universal Control" ],
             @[ @"web.camera", @"Continuity Camera" ], @[ @"iphone", @"iPhone Mirroring" ]
         ]) {
        NSStackView *chip = AGStack(@[ AGSymbol(f[0], 14, NSColor.secondaryLabelColor),
                                       AGLabel(f[1], 12, NSFontWeightRegular, NSColor.labelColor) ],
                                    NSUserInterfaceLayoutOrientationHorizontal, 6);
        [chips addObject:AGCard(chip, 8)];
    }
    // Two rows of three equal chips, so they fit the narrowest window.
    for (NSUInteger row = 0; row < 2; ++row) {
        NSStackView *chipRow = AGStack([chips subarrayWithRange:NSMakeRange(row * 3, 3)],
                                       NSUserInterfaceLayoutOrientationHorizontal, 8);
        chipRow.distribution = NSStackViewDistributionFillEqually;
        AGAddFull(stack, chipRow);
    }

    self.view = root;
    [self updateStatus:nil];
}

- (void)updateStatus:(NSDictionary *)st {
    (void)self.view;
    NSString *awdl = st[@"awdl"];
    if ([awdl isEqualToString:@"down"]) {
        _featuresState.stringValue = @"Paused while AWDL is blocked · switch Block AWDL off when you need them";
        _featuresState.textColor = NSColor.systemOrangeColor;
    } else if ([awdl isEqualToString:@"up"]) {
        _featuresState.stringValue = @"Available right now";
        _featuresState.textColor = NSColor.systemGreenColor;
    } else {
        _featuresState.stringValue = @"";
    }
}

- (void)updateGames:(NSDictionary *)g {
    (void)self.view;
    const double now = NSDate.date.timeIntervalSince1970;
    NSMutableArray *rows = [NSMutableArray array];
    auto add = ^(NSDictionary *s, BOOL active) {
        NSDictionary *m = s[@"summary"];
        const double start = [s[@"start"] doubleValue];
        const double end = active ? now : [s[@"end"] doubleValue];
        [rows addObject:@{
            @"_icon" : Dot(active ? NSColor.systemGreenColor : NSColor.tertiaryLabelColor),
            @"name" : s[@"name"] ?: @"?",
            @"kind" : KindTitle([s[@"kind"] ?: @"game" UTF8String]),
            @"start" : active ? [NSString stringWithFormat:@"%@ · playing", AGClock(start)] : AGClock(start),
            @"_color.start" : active ? NSColor.systemGreenColor : NSColor.labelColor,
            @"dur" : AGDuration((long long)(end - start)),
            @"avg" : AGMs(m[@"avg"]),
            @"p95" : AGMs(m[@"p95"]),
            @"spikes" : [NSString stringWithFormat:@"%@", m[@"spikes"] ?: @"—"],
            @"blocks" : [NSString stringWithFormat:@"%@", s[@"blocks"] ?: @"0"],
        }];
    };
    for (NSDictionary *s in g[@"active"]) add(s, YES);
    for (NSDictionary *s in [g[@"sessions"] reverseObjectEnumerator]) add(s, NO);
    _games.rows = rows;
}

- (NSImage *)iconForApp:(NSRunningApplication *)app process:(NSString *)process {
    NSString *key = app.bundleURL.path ?: process;
    NSImage *icon = _iconCache[key];
    if (icon) return icon;
    if (app.icon) {
        icon = [app.icon copy];
        icon.size = NSMakeSize(16, 16);
    } else {
        icon = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil];
    }
    _iconCache[key] = icon;
    return icon;
}

- (void)updateNetUsage:(NSArray<NSDictionary *> *)rows {
    (void)self.view;
    if (!rows) {
        _net.emptyText = @"Couldn't read network usage (nettop failed).";
        _net.rows = @[];
        return;
    }
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *r in rows) {
        const int pid = [r[@"pid"] intValue];
        NSString *process = FullProcessName(pid, r[@"process"]);
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        // Note: a message to nil returns 0, which is NSApplicationActivationPolicyRegular.
        NSString *kind = app && app.activationPolicy == NSApplicationActivationPolicyRegular ? @"App" : @"Background";
        if (auto game = awdl::game_for_process(process.UTF8String)) kind = KindTitle(awdl::game_kind(*game).value_or("game"));
        [out addObject:@{
            @"_icon" : [self iconForApp:app process:process],
            @"app" : app.localizedName ?: process,
            @"kind" : kind,
            @"_color.kind" : [kind isEqualToString:@"Background"] ? NSColor.secondaryLabelColor : NSColor.labelColor,
            @"pid" : [NSString stringWithFormat:@"%d", pid],
            @"down" : AGRate([r[@"in"] doubleValue]),
            @"up" : AGRate([r[@"out"] doubleValue]),
        }];
    }
    _net.emptyText = @"No network traffic right now.";
    _net.rows = out;
}

@end
