#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// Per-minute latency graph: the average as a line, the band up to p95 shaded,
// loss as red bars from the bottom and spikes as orange dots along the top.
@interface HistoryGraphView : NSView
@property (nonatomic, copy) NSArray<NSDictionary *> *buckets;  // HISTORY "minutes": t, n, lost, avg, p95, spikes
@property (nonatomic) NSTimeInterval span;                     // seconds shown
@property (nonatomic) NSTimeInterval end;                      // epoch seconds at the right edge
@end

NS_ASSUME_NONNULL_END
