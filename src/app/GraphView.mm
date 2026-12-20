#import "GraphView.h"

#include <cmath>

static const NSUInteger kCapacity = 120;  // matches the daemon's report size

@implementation GraphView

- (void)setSamples:(NSArray<NSNumber *> *)samples {
    _samples = [samples copy];
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    const NSRect b = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:b xRadius:6 yRadius:6];
    [[NSColor.quaternaryLabelColor colorWithAlphaComponent:0.25] setFill];
    [bg fill];

    NSDictionary *small = @{
        NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName : NSColor.secondaryLabelColor
    };

    NSArray<NSNumber *> *s = self.samples;
    if (s.count < 2) {
        NSString *msg = @"Waiting for samples…";
        const NSSize sz = [msg sizeWithAttributes:small];
        [msg drawAtPoint:NSMakePoint(NSMidX(b) - sz.width / 2, NSMidY(b) - sz.height / 2) withAttributes:small];
        return;
    }

    double maxv = 0, sum = 0;
    NSUInteger ok = 0;
    for (NSNumber *n in s) {
        const double v = n.doubleValue;
        if (v >= 0) { maxv = MAX(maxv, v); sum += v; ++ok; }
    }
    const double top = MAX(50.0, std::ceil(maxv * 1.2 / 10.0) * 10.0);
    const double avg = ok ? sum / ok : -1;

    const NSRect plot = NSInsetRect(b, 6, 8);
    const CGFloat dx = plot.size.width / (kCapacity - 1);
    auto yFor = [&](double v) { return plot.origin.y + (CGFloat)(MIN(v, top) / top) * plot.size.height; };

    // Midline grid.
    NSBezierPath *grid = [NSBezierPath bezierPath];
    [grid moveToPoint:NSMakePoint(NSMinX(plot), yFor(top / 2))];
    [grid lineToPoint:NSMakePoint(NSMaxX(plot), yFor(top / 2))];
    const CGFloat dash[] = {2, 3};
    [grid setLineDash:dash count:2 phase:0];
    [NSColor.separatorColor setStroke];
    [grid stroke];

    // Average line.
    if (avg >= 0) {
        NSBezierPath *avgLine = [NSBezierPath bezierPath];
        [avgLine moveToPoint:NSMakePoint(NSMinX(plot), yFor(avg))];
        [avgLine lineToPoint:NSMakePoint(NSMaxX(plot), yFor(avg))];
        [[NSColor.systemGreenColor colorWithAlphaComponent:0.6] setStroke];
        avgLine.lineWidth = 1;
        [avgLine stroke];
    }

    // Latency line, newest sample at the right edge; breaks across lost probes.
    NSBezierPath *line = [NSBezierPath bezierPath];
    line.lineWidth = 1.5;
    line.lineJoinStyle = NSLineJoinStyleRound;
    BOOL pen = NO;
    const NSUInteger n = s.count;
    for (NSUInteger i = 0; i < n; ++i) {
        const CGFloat x = NSMaxX(plot) - (CGFloat)(n - 1 - i) * dx;
        const double v = s[i].doubleValue;
        if (v < 0) {
            NSBezierPath *tick = [NSBezierPath bezierPath];
            [tick moveToPoint:NSMakePoint(x, NSMinY(plot))];
            [tick lineToPoint:NSMakePoint(x, NSMaxY(plot))];
            [[NSColor.systemRedColor colorWithAlphaComponent:0.6] setStroke];
            [tick stroke];
            pen = NO;
            continue;
        }
        const NSPoint p = NSMakePoint(x, yFor(v));
        if (pen) [line lineToPoint:p]; else [line moveToPoint:p];
        pen = YES;
    }
    [NSColor.controlAccentColor setStroke];
    [line stroke];

    [[NSString stringWithFormat:@"%.0f ms", top] drawAtPoint:NSMakePoint(NSMinX(b) + 6, NSMaxY(b) - 13)
                                                withAttributes:small];
    [[NSString stringWithFormat:@"%.0f", top / 2] drawAtPoint:NSMakePoint(NSMinX(b) + 6, yFor(top / 2) + 1)
                                               withAttributes:small];
}

@end
