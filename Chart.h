#import "Style.h"
#import "Timeline.h"

@interface PUMetricButton : PUButton
@property(nonatomic) PUTimeline *timeline;
@end

@interface PUChart : NSView
@property(nonatomic) PUTimeline *timeline;
@property(nonatomic, readonly) NSRect plot;
- (void)refresh:(BOOL)animated;
@end

static inline NSImage *PUStatusTrace(PUHistory *history) { return (__bridge NSImage *)pulse_status_trace(PURef(history)); }
