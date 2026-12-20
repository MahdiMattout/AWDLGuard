#import <Cocoa/Cocoa.h>

// Rolling latency graph. Samples are milliseconds; negative values are lost
// probes and are drawn as red ticks.
@interface GraphView : NSView
@property (nonatomic, copy) NSArray<NSNumber *> *samples;
@end
