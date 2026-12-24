#import "Timeline.h"
#import <AppKit/AppKit.h>

@interface PUCoreView : NSView
@property(nonatomic, readonly) NSUInteger selectedCore;
- (instancetype)initWithTimeline:(PUTimeline *)timeline;
- (void)refresh;
@end

@interface PUGPUView : NSView
- (instancetype)initWithTimeline:(PUTimeline *)timeline;
- (void)refresh;
@end
