#import "Style.h"
#import "Timeline.h"

@interface PUMetricButton : PUButton
@property(nonatomic) PUTimeline *timeline;
@end

@interface PUChart : NSView
@property(nonatomic) PUTimeline *timeline;
@property(nonatomic, copy) void (^selectionChanged)(void);
@property(nonatomic, readonly) NSRect plot;
- (void)refresh:(BOOL)animated;
@end

void PUMiniTrace(PUTimeline *timeline, NSRect graph, NSColor *color, double high,
                 double (^series)(NSUInteger index));
NSImage *PUStatusTrace(PUHistory *history);
