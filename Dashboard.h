#import "Chart.h"

@interface PUDashboard : NSView
@property(nonatomic, readonly) PUTimeline *timeline;
@property(nonatomic, readonly) PUChart *chart;
@property(nonatomic) BOOL pinned;
@property(nonatomic, copy) void (^showMenu)(NSView *);
- (instancetype)initWithTimeline:(PUTimeline *)timeline;
- (NSSize)sizeForAvailableHeight:(CGFloat)height;
- (void)refresh:(BOOL)animated;
- (void)showNotice:(NSString *)message;
- (void)goLive;
- (void)dismissInspection;
- (BOOL)handleKey:(NSEvent *)event;
@end
