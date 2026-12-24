#import "Monitor.h"

@interface PUTimeline : NSObject
@property(nonatomic, readonly) PUHistory *live;
@property(nonatomic, readonly) PUHistory *history;
@property(nonatomic, readonly) PUFrame *frame;
@property(nonatomic, readonly) BOOL inspecting, locked;
@property(nonatomic, readonly) double start, end, cursor;
@property(nonatomic, readonly) NSUInteger peak, index;
@property(nonatomic) double range;
@property(nonatomic) PUMetric metric;
- (void)inspect:(double)time target:(double)value radius:(double)radius lock:(BOOL)lock;
- (void)selectPeak;
- (void)step:(NSInteger)amount;
- (void)goLive;
@end
