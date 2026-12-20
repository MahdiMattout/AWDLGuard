#import "HistoryGraphView.h"

#include <cmath>

@implementation HistoryGraphView

- (void)setBuckets:(NSArray<NSDictionary *> *)buckets {
    _buckets = [buckets copy];
    self.needsDisplay = YES;
}

- (void)setSpan:(NSTimeInterval)span {
    _span = span;
    self.needsDisplay = YES;
}

- (void)setEnd:(NSTimeInterval)end {
    _end = end;
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    const NSRect b = self.bounds;
    NSDictionary *small = @{
        NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName : NSColor.secondaryLabelColor
    };

    const double span = self.span > 0 ? self.span : 3600;
    const double end = self.end > 0 ? self.end : NSDate.date.timeIntervalSince1970;
    const double start = end - span;

    NSMutableArray<NSDictionary *> *shown = [NSMutableArray array];
    double top = 0;
    for (NSDictionary *m in self.buckets) {
        const double t = [m[@"t"] doubleValue];
        if (t + 60 <= start || t > end) continue;
        [shown addObject:m];
        top = MAX(top, MAX([m[@"p95"] doubleValue], [m[@"avg"] doubleValue]));
    }
    top = MAX(50.0, std::ceil(top * 1.15 / 10.0) * 10.0);

    const NSRect plot = NSMakeRect(NSMinX(b) + 44, NSMinY(b) + 20, NSWidth(b) - 52, NSHeight(b) - 32);
    auto xFor = [&](double t) { return NSMinX(plot) + (CGFloat)((t - start) / span) * NSWidth(plot); };
    auto yFor = [&](double v) { return NSMinY(plot) + (CGFloat)(MIN(MAX(v, 0), top) / top) * NSHeight(plot); };

    // Grid with labels.
    const CGFloat dash[] = {2, 3};
    for (int i = 0; i <= 4; ++i) {
        const double v = top * i / 4;
        NSBezierPath *g = [NSBezierPath bezierPath];
        [g moveToPoint:NSMakePoint(NSMinX(plot), yFor(v))];
        [g lineToPoint:NSMakePoint(NSMaxX(plot), yFor(v))];
        if (i > 0) [g setLineDash:dash count:2 phase:0];
        [NSColor.separatorColor setStroke];
        [g stroke];
        NSString *label = [NSString stringWithFormat:@"%.0f", v];
        const NSSize sz = [label sizeWithAttributes:small];
        [label drawAtPoint:NSMakePoint(NSMinX(plot) - sz.width - 6, yFor(v) - sz.height / 2) withAttributes:small];
    }
    [@"ms" drawAtPoint:NSMakePoint(NSMinX(b) + 4, NSMaxY(plot) + 1) withAttributes:small];

    // Time labels.
    NSDateFormatter *fmt = [NSDateFormatter new];
    fmt.dateFormat = span > 6 * 3600 ? @"HH:mm" : @"HH:mm";
    for (int i = 0; i <= 4; ++i) {
        const double t = start + span * i / 4;
        NSString *label = i == 4 ? @"now" : [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
        const NSSize sz = [label sizeWithAttributes:small];
        CGFloat x = xFor(t) - sz.width / 2;
        x = MIN(MAX(x, NSMinX(plot)), NSMaxX(plot) - sz.width);
        [label drawAtPoint:NSMakePoint(x, NSMinY(b) + 3) withAttributes:small];
    }

    if (shown.count == 0) {
        NSString *msg = @"No data for this period yet";
        NSDictionary *a = @{
            NSFontAttributeName : [NSFont systemFontOfSize:12],
            NSForegroundColorAttributeName : NSColor.secondaryLabelColor
        };
        const NSSize sz = [msg sizeWithAttributes:a];
        [msg drawAtPoint:NSMakePoint(NSMidX(plot) - sz.width / 2, NSMidY(plot) - sz.height / 2) withAttributes:a];
        return;
    }

    // Contiguous runs of minutes with data (a gap > 1 minute breaks the line).
    NSMutableArray<NSArray<NSDictionary *> *> *runs = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *run = [NSMutableArray array];
    double prevT = -1;
    for (NSDictionary *m in shown) {
        const double t = [m[@"t"] doubleValue];
        const bool hasData = [m[@"avg"] doubleValue] >= 0;
        if (!hasData || (prevT >= 0 && t - prevT > 61)) {
            if (run.count) [runs addObject:run];
            run = [NSMutableArray array];
        }
        if (hasData) [run addObject:m];
        prevT = t;
    }
    if (run.count) [runs addObject:run];

    NSColor *accent = NSColor.controlAccentColor;
    for (NSArray<NSDictionary *> *r in runs) {
        // p95 band: avg forward, p95 backward.
        NSBezierPath *band = [NSBezierPath bezierPath];
        for (NSUInteger i = 0; i < r.count; ++i) {
            const NSPoint p = NSMakePoint(xFor([r[i][@"t"] doubleValue] + 30), yFor([r[i][@"avg"] doubleValue]));
            if (i == 0) [band moveToPoint:p]; else [band lineToPoint:p];
        }
        for (NSInteger i = (NSInteger)r.count - 1; i >= 0; --i) {
            const NSDictionary *m = r[(NSUInteger)i];
            [band lineToPoint:NSMakePoint(xFor([m[@"t"] doubleValue] + 30), yFor([m[@"p95"] doubleValue]))];
        }
        [band closePath];
        [[accent colorWithAlphaComponent:0.18] setFill];
        [band fill];

        NSBezierPath *line = [NSBezierPath bezierPath];
        line.lineWidth = 1.5;
        line.lineJoinStyle = NSLineJoinStyleRound;
        for (NSUInteger i = 0; i < r.count; ++i) {
            const NSPoint p = NSMakePoint(xFor([r[i][@"t"] doubleValue] + 30), yFor([r[i][@"avg"] doubleValue]));
            if (i == 0) [line moveToPoint:p]; else [line lineToPoint:p];
        }
        if (r.count == 1) {
            const NSPoint p = line.currentPoint;
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(p.x - 2, p.y - 2, 4, 4)] fill];
        }
        [accent setStroke];
        [line stroke];
    }

    // Loss bars and spike dots.
    const CGFloat minuteWidth = MAX(1.5, NSWidth(plot) * 60 / span - 1);
    for (NSDictionary *m in shown) {
        const double t = [m[@"t"] doubleValue];
        const double loss = [m[@"loss"] doubleValue];
        if (loss > 0) {
            const CGFloat h = MAX(3, (CGFloat)(loss / 100.0) * NSHeight(plot));
            [[NSColor.systemRedColor colorWithAlphaComponent:0.55] setFill];
            NSRectFill(NSMakeRect(xFor(t + 30) - minuteWidth / 2, NSMinY(plot), minuteWidth, h));
        }
        if ([m[@"spikes"] intValue] > 0) {
            [NSColor.systemOrangeColor setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(xFor(t + 30) - 2.5, NSMaxY(plot) - 2.5, 5, 5)] fill];
        }
    }
}

@end
